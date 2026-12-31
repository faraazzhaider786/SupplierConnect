// Reliability tests: lost replies, double taps, simultaneous users and an AI
// service that is down.
const test = require('node:test');
const assert = require('node:assert/strict');
const { createHarness, onEmulator } = require('../harness');

let h;
test.before(async () => {
  h = await createHarness('reliability');
  await h.user('sup', { role: 'Wholesaler', businessName: 'Supplier', deliveryCharge: 0 });
  for (let index = 0; index < 5; index += 1) await h.user(`shop${index}`, { role: 'Shop Owner', name: `Owner ${index}`, businessName: `Shop ${index}` });
});
test.after(() => h.close());
const step = (id, area, title, expected, action, skip = false) =>
  test(`${id} ${title}`, { skip }, () => h.record(id, area, title, expected, action));
const item = (id, quantity, extra = {}) => h.db.collection('inventory').doc(id).set({
  ownerUid: h.id('shop0'), productId: id, name: id, unit: 'kg', quantity, retailPrice: 100, minStock: 5, fallbackDailyDemand: 2, ...extra,
});
const product = (id, stock) => h.db.collection('products').doc(id).set({
  ownerUid: h.id('sup'), ownerName: 'Supplier', name: id, unit: 'kg', price: 50, stock, minimumOrder: 1, leadTimeDays: 1, available: true,
});
const sale = (saleId, inventoryId, quantity) => h.api('shop0', 'POST', '/sales/confirm', { saleId, source: 'manual', items: [{ inventoryId, quantity, unitPrice: 100 }] });
const order = (uid, orderId, productId, quantity) => h.api(uid, 'POST', '/orders', {
  orderId, supplierUid: h.id('sup'), deliveryAddress: 'x', buyerBusinessName: uid, items: [{ productId, quantity, unitPrice: 50 }],
});

step('REL-01', 'Lost reply', 'The same sale is sent 5 times', 'Saved once, stock falls once', async () => {
  await item('rice', 50);
  for (let index = 0; index < 5; index += 1) assert.equal((await sale('r1', 'rice', 3)).status, 200);
  assert.equal((await h.get('inventory/rice')).quantity, 47);
  assert.equal(await h.count('sales', 'ownerUid', h.id('shop0')), 1);
  return '1 sale, stock 50 to 47';
});
step('REL-02', 'Lost reply', 'The same order, status change and receipt are each sent twice', 'Each is applied once', async () => {
  await product('atta', 100);
  for (let index = 0; index < 2; index += 1) await order('shop0', 'dup', 'atta', 10);
  for (const status of ['Confirmed', 'Confirmed', 'Dispatched', 'Dispatched']) assert.equal((await h.api('sup', 'POST', '/orders/dup/status', { status })).status, 200);
  for (let index = 0; index < 2; index += 1) assert.equal((await h.api('shop0', 'POST', '/purchases/orders/dup/receive', { requestId: 'q1', items: [{ productId: 'atta', receivedQuantity: 4 }] })).status, 200);
  assert.equal((await h.get('products/atta')).stock, 90);
  assert.equal((await h.get(`inventory/${h.id('shop0')}_atta`)).quantity, 4);
  return 'Wholesaler stock 90, shop stock 4';
});
step('REL-03', 'Simultaneous use', '10 sales of the last 6 units at the same moment', 'Exactly 6 succeed, stock ends at 0 and never below', async () => {
  await item('last', 6);
  const codes = (await Promise.all(Array.from({ length: 10 }, (_, index) => sale(`last${index}`, 'last', 1)))).map((entry) => entry.status);
  const left = (await h.get('inventory/last')).quantity;
  assert.equal(left, 6 - codes.filter((code) => code === 200).length);
  assert.equal(left, 0, codes.join());
  return '6 succeeded, 4 refused, stock 0';
}, !onEmulator);
step('REL-04', 'Simultaneous use', '5 shops order 30 each, wholesaler has 100 and accepts all at once', 'Only 3 can be accepted, stock ends at 10', async () => {
  await product('oil', 100);
  for (let index = 0; index < 5; index += 1) assert.equal((await order(`shop${index}`, `oil${index}`, 'oil', 30)).status, 200);
  const codes = (await Promise.all(Array.from({ length: 5 }, (_, index) => h.api('sup', 'POST', `/orders/oil${index}/status`, { status: 'Confirmed' })))).map((entry) => entry.status);
  assert.equal((await h.get('products/oil')).stock, 10, codes.join());
  assert.equal(codes.filter((code) => code === 200).length, 3);
  return '3 accepted, 2 refused, stock 10';
}, !onEmulator);
step('REL-05', 'Simultaneous use', 'The same sale is sent twice at the same moment (double tap)', 'Saved once', async () => {
  await item('tap', 10);
  await Promise.all([sale('tap1', 'tap', 2), sale('tap1', 'tap', 2)]);
  assert.equal((await h.get('inventory/tap')).quantity, 8);
  return 'Stock 10 to 8';
}, !onEmulator);
for (const [id, mode, label] of [['REL-06', 'error', 'answers with an error'], ['REL-07', 'offline', 'cannot be reached']]) {
  step(id, 'AI service down', `Gemini ${label} during a voice sale`, 'Clear message, no crash, manual sale still works', async () => {
    h.gemini.mode = mode;
    await item(`g${mode}`, 10);
    const voice = await h.api('shop0', 'POST', '/sales/voice/preview', { transcript: 'two rice' });
    assert.equal(voice.status, 502);
    assert.equal((await sale(`g-${mode}`, `g${mode}`, 1)).status, 200);
    h.gemini.mode = 'ok';
    return voice.body.error;
  });
}
step('REL-08', 'AI service down', 'Gemini is down while the restocking agent runs', 'Proposal is still made, with a plain explanation', async () => {
  await product('daal', 100);
  await item('daal', 1);
  h.gemini.mode = 'offline';
  const { status, body } = await h.api('shop0', 'POST', '/agent/replenishment/run', {});
  h.gemini.mode = 'ok';
  assert.equal(status, 200);
  const line = body.proposal.items.find((entry) => entry.inventoryId === 'daal');
  assert.match(line.explanation, /reorder point/);
  return `Proposal made: ${line.recommendedQuantity} kg`;
});
step('REL-09', 'AI service down', 'Gemini invents a number in an explanation', 'The invented text is not shown', async () => {
  h.gemini.text = JSON.stringify({ explanations: [{ inventoryId: 'daal', explanation: 'Order 98765 kg now.' }] });
  const { body } = await h.api('shop0', 'POST', '/agent/replenishment/run', {});
  assert.ok(!JSON.stringify(body.proposal).includes('98765'));
  return 'Replaced by the plain explanation';
});
step('REL-10', 'All or nothing', 'A sale of two items where the second has no stock', 'Nothing is saved, first item unchanged', async () => {
  await item('a1', 5);
  await item('a2', 0);
  const response = await h.api('shop0', 'POST', '/sales/confirm', { saleId: 'two', source: 'manual', items: [{ inventoryId: 'a1', quantity: 1, unitPrice: 100 }, { inventoryId: 'a2', quantity: 1, unitPrice: 100 }] });
  assert.equal(response.status, 409);
  assert.equal((await h.get('inventory/a1')).quantity, 5);
  assert.equal(await h.get('sales/two'), null);
  return 'Refused, stock still 5';
});
step('REL-11', 'Long run', '300 sales one after another', 'All succeed and the stock is exact', async () => {
  await item('soak', 1000);
  for (let index = 0; index < 300; index += 1) assert.equal((await sale(`soak${index}`, 'soak', 1)).status, 200);
  assert.equal((await h.get('inventory/soak')).quantity, 700);
  return '300 of 300 saved, stock 700';
});
