// System tests: complete user journeys through the real API.
const test = require('node:test');
const assert = require('node:assert/strict');
const { createHarness } = require('../harness');

let h;
const S = {};
test.before(async () => {
  h = await createHarness('system');
  S.shop = await h.user('shop', { role: 'Shop Owner', name: 'Ahmed Raza', businessName: 'Madina Kiryana Store', address: { city: 'Islamabad', street: 'Street 48' } });
  S.w1 = await h.user('w1', { role: 'Wholesaler', name: 'Arshad', businessName: 'Bismillah Traders', deliveryCharge: 300, phoneNumber: '+923000000100' });
  S.w2 = await h.user('w2', { role: 'Wholesaler', name: 'Imran', businessName: 'Capital Wholesale Mart', deliveryCharge: 0 });
  const product = (ownerUid, ownerName, name, price, stock, minimumOrder) => ({
    ownerUid, ownerName, name, unit: 'packet', price, stock, minimumOrder, leadTimeDays: 1, available: true, category: 'Grocery',
  });
  await h.db.collection('products').doc('w1-sugar').set(product(S.w1, 'Bismillah Traders', 'Sugar 1 kg', 142, 500, 10));
  await h.db.collection('products').doc('w2-sugar').set(product(S.w2, 'Capital Wholesale Mart', 'Sugar 1 kg', 160, 500, 5));
  await h.db.collection('products').doc('w1-tea').set(product(S.w1, 'Bismillah Traders', 'Tapal Danedar 430 g', 860, 40, 4));
});
test.after(() => h.close());
const step = (id, area, title, expected, action) => test(`${id} ${title}`, () => h.record(id, area, title, expected, action));
const ok = (response) => { assert.equal(response.status, 200, response.body.error); return response.body; };

step('ST-01', 'Inventory', 'Shop adds a product with opening stock 20', 'Product saved, stock 20, one opening entry in the ledger', async () => {
  S.sugar = ok(await h.api('shop', 'POST', '/inventory', { id: 'sugar', name: 'Sugar 1 kg', unit: 'packet', quantity: 20, costPrice: 142, settings: { retailPrice: 155, minStock: 15, fallbackDailyDemand: 9 } })).inventoryId;
  assert.equal((await h.get(`inventory/${S.sugar}`)).quantity, 20);
  assert.equal(await h.count('inventory_ledger', 'inventoryId', S.sugar), 1);
  return 'Stock 20, 1 ledger entry';
});
step('ST-02', 'Inventory', 'Shop adds the same product again', 'Refused with a clear message', async () => {
  const response = await h.api('shop', 'POST', '/inventory', { id: 'again', name: ' sugar 1 KG', unit: 'Packet', quantity: 5 });
  assert.equal(response.status, 409);
  return response.body.error;
});
step('ST-03', 'Inventory', 'Shop records 2 damaged packets', 'Stock falls from 20 to 18', async () => {
  const body = ok(await h.api('shop', 'POST', `/inventory/${S.sugar}/adjust`, { id: 'dmg1', change: -2, movementType: 'damaged' }));
  assert.equal(body.quantity, 18);
  return `Stock ${body.quantity}`;
});
step('ST-04', 'Sales', 'Cash sale of 1 packet at the shelf price', 'Total Rs. 155, stock 17', async () => {
  const body = ok(await h.api('shop', 'POST', '/sales/confirm', { saleId: 'sale1', source: 'manual', items: [{ inventoryId: S.sugar, quantity: 1, unitPrice: 155 }] }));
  assert.equal(body.total, 155);
  assert.equal((await h.get(`inventory/${S.sugar}`)).quantity, 17);
  return 'Total Rs. 155, stock 17';
});
step('ST-05', 'Sales', 'Sale larger than the stock', 'Refused, stock unchanged', async () => {
  const response = await h.api('shop', 'POST', '/sales/confirm', { saleId: 'sale2', source: 'manual', items: [{ inventoryId: S.sugar, quantity: 99, unitPrice: 155 }] });
  assert.equal(response.status, 409);
  assert.equal((await h.get(`inventory/${S.sugar}`)).quantity, 17);
  return response.body.error;
});
step('ST-06', 'Sales', 'The same sale is sent twice (double tap)', 'Saved once, stock 16', async () => {
  const sale = { saleId: 'sale3', source: 'manual', items: [{ inventoryId: S.sugar, quantity: 1, unitPrice: 155 }] };
  ok(await h.api('shop', 'POST', '/sales/confirm', sale));
  ok(await h.api('shop', 'POST', '/sales/confirm', sale));
  assert.equal((await h.get(`inventory/${S.sugar}`)).quantity, 16);
  return 'Stock 16 after two identical requests';
});
step('ST-07', 'Generative AI', 'Voice sale: "do packet cheeni" is read and matched', 'Sugar, quantity 2, price Rs. 155, in stock', async () => {
  h.gemini.text = JSON.stringify({ items: [{ name: 'Sugar 1 kg', quantity: 2 }] });
  const { items } = ok(await h.api('shop', 'POST', '/sales/voice/preview', { transcript: 'do packet cheeni' }));
  assert.deepEqual([items[0].matchedInventoryId, items[0].quantity, items[0].unitPrice, items[0].enoughStock], [S.sugar, 2, 155, true]);
  return `${items[0].matchedProductName}, quantity ${items[0].quantity}, Rs. ${items[0].unitPrice}`;
});
step('ST-08', 'Generative AI', 'Voice sale with no quantity spoken', 'The owner is asked to check the quantity, nothing is guessed', async () => {
  h.gemini.text = JSON.stringify({ items: [{ name: 'Sugar 1 kg', quantity: null }] });
  const { items } = ok(await h.api('shop', 'POST', '/sales/voice/preview', { transcript: 'cheeni' }));
  assert.ok(items[0].quantityNote);
  return items[0].quantityNote;
});
step('ST-09', 'Agentic AI', 'Confirming the voice sale brings stock to the reorder point', 'Stock 14 and a restocking job is started by itself', async () => {
  const body = ok(await h.api('shop', 'POST', '/sales/voice/confirm', { saleId: 'sale4', items: [{ inventoryId: S.sugar, quantity: 2, unitPrice: 155 }] }));
  assert.equal(body.replenishment.enqueued, true);
  assert.equal((await h.get(`inventory/${S.sugar}`)).quantity, 14);
  return 'Stock 14, job queued';
});
step('ST-10', 'Agentic AI', 'Agent forecasts, compares wholesalers and makes a proposal', 'Two wholesalers compared, cheaper one chosen, quantity at or above its minimum order', async () => {
  h.gemini.text = JSON.stringify({ explanations: [] });
  const { proposal } = ok(await h.api('shop', 'POST', '/agent/replenishment/run', {}));
  const [item] = proposal.items;
  assert.equal(item.supplierComparisons.length, 2);
  assert.equal(item.selectedSupplierUid, S.w1);
  assert.ok(item.recommendedQuantity >= 10);
  S.proposal = proposal;
  return `${item.recommendedQuantity} packets from ${item.selectedSupplierName}, total Rs. ${proposal.totalCost}`;
});
step('ST-11', 'Agentic AI', 'Owner changes the proposed quantity to 40', 'New version of the proposal with the new total', async () => {
  const { proposal } = ok(await h.api('shop', 'PATCH', `/agent/proposals/${S.proposal.proposalId}`, { updates: [{ inventoryId: S.sugar, recommendedQuantity: 40 }] }));
  assert.equal(proposal.version, S.proposal.version + 1);
  assert.equal(proposal.totalCost, 40 * 142 + 300);
  S.version = proposal.version;
  return `Version ${proposal.version}, total Rs. ${proposal.totalCost}`;
});
step('ST-12', 'Generative AI', 'Owner asks a question about the proposal', 'An answer based on the proposal data', async () => {
  h.gemini.text = 'Bismillah Traders was chosen because its price is lower.';
  const { answer } = ok(await h.api('shop', 'POST', `/agent/proposals/${S.proposal.proposalId}/ask`, { question: 'Why this wholesaler?' }));
  assert.ok(h.gemini.prompts.at(-1).includes('Bismillah Traders'));
  return answer;
});
step('ST-13', 'Agentic AI', 'Approving an old version of the proposal', 'Refused, no order is made', async () => {
  const response = await h.api('shop', 'POST', `/agent/proposals/${S.proposal.proposalId}/approve`, { version: S.version - 1 });
  assert.equal(response.status, 409);
  assert.equal(await h.count('orders', 'buyerUid', S.shop), 0);
  return 'Refused with 409, 0 orders';
});
step('ST-14', 'Agentic AI', 'Approving the current version', 'One order, and the wholesaler is notified', async () => {
  const body = ok(await h.api('shop', 'POST', `/agent/proposals/${S.proposal.proposalId}/approve`, { version: S.version }));
  assert.equal(body.purchaseOrderIds.length, 1);
  [S.order] = body.purchaseOrderIds;
  assert.equal(await h.count('notifications', 'recipientUid', S.w1), 1);
  return '1 order, 1 notification';
});
step('ST-15', 'Orders', 'Wholesaler accepts, prepares, dispatches and delivers', 'Each step allowed in order, wholesaler stock falls once (500 to 460)', async () => {
  for (const status of ['Confirmed', 'Preparing', 'Dispatched', 'Delivered']) ok(await h.api('w1', 'POST', `/orders/${S.order}/status`, { status }));
  assert.equal((await h.get('products/w1-sugar')).stock, 460);
  return 'Delivered, stock 460';
});
step('ST-16', 'Orders', 'Shop receives 35 of 40 and closes the order', 'Shop stock 49, bill reduced by Rs. 710, 5 packets back at the wholesaler', async () => {
  ok(await h.api('shop', 'POST', `/purchases/orders/${S.order}/receive`, { requestId: 'rec1', closeOrder: true, items: [{ productId: 'w1-sugar', receivedQuantity: 35 }] }));
  const order = await h.get(`orders/${S.order}`);
  assert.equal((await h.get(`inventory/${S.sugar}`)).quantity, 49);
  assert.equal(order.total, 35 * 142 + 300);
  assert.equal((await h.get('products/w1-sugar')).stock, 465);
  assert.equal((await h.get(`customers/${S.w1}_${S.shop}`)).totalPurchases, order.total);
  return `Shop stock 49, bill Rs. ${order.total}, wholesaler stock 465`;
});
step('ST-17', 'Orders', 'Shop places a normal order from the marketplace', 'Order saved as New with delivery charge', async () => {
  const body = ok(await h.api('shop', 'POST', '/orders', { orderId: 'normal1', supplierUid: S.w1, deliveryAddress: 'Street 48', buyerBusinessName: 'Madina Kiryana Store', expectedTotal: 4 * 860 + 300, items: [{ productId: 'w1-tea', quantity: 4, unitPrice: 860 }] }));
  assert.equal((await h.get('orders/normal1')).status, 'New');
  return `New, total Rs. ${body.total}`;
});
step('ST-18', 'Orders', 'Order below the minimum quantity', 'Refused with the minimum shown', async () => {
  const response = await h.api('shop', 'POST', '/orders', { orderId: 'small', supplierUid: S.w1, deliveryAddress: 'Street 48', buyerBusinessName: 'Madina', items: [{ productId: 'w1-tea', quantity: 1, unitPrice: 860 }] });
  assert.equal(response.status, 409);
  return response.body.error;
});
step('ST-19', 'Orders', 'Wholesaler changes the price while it is in the cart', 'Refused, the shop sees the old and new price', async () => {
  await h.db.collection('products').doc('w1-tea').update({ price: 880 });
  const response = await h.api('shop', 'POST', '/orders', { orderId: 'old-price', supplierUid: S.w1, deliveryAddress: 'Street 48', buyerBusinessName: 'Madina', items: [{ productId: 'w1-tea', quantity: 4, unitPrice: 860 }] });
  assert.equal(response.status, 409);
  assert.match(response.body.error, /860.*880/);
  return response.body.error;
});
step('ST-20', 'Orders', 'Shop cancels after the wholesaler accepted', 'Order cancelled, stock and customer account restored', async () => {
  const before = (await h.get(`customers/${S.w1}_${S.shop}`)).totalPurchases;
  ok(await h.api('w1', 'POST', '/orders/normal1/status', { status: 'Confirmed' }));
  assert.equal((await h.get('products/w1-tea')).stock, 36);
  ok(await h.api('shop', 'POST', '/orders/normal1/status', { status: 'Cancelled' }));
  assert.equal((await h.get('products/w1-tea')).stock, 40);
  assert.equal((await h.get(`customers/${S.w1}_${S.shop}`)).totalPurchases, before);
  return 'Cancelled, stock back to 40, balance unchanged';
});
step('ST-21', 'Orders', 'Wholesaler rejects a new order', 'Order Rejected and the shop is notified', async () => {
  ok(await h.api('shop', 'POST', '/orders', { orderId: 'rej', supplierUid: S.w2, deliveryAddress: 'Street 48', buyerBusinessName: 'Madina', items: [{ productId: 'w2-sugar', quantity: 5, unitPrice: 160 }] }));
  ok(await h.api('w2', 'POST', '/orders/rej/status', { status: 'Rejected' }));
  assert.equal((await h.get('orders/rej')).status, 'Rejected');
  assert.equal((await h.get('products/w2-sugar')).stock, 500);
  return 'Rejected, stock unchanged';
});
step('ST-22', 'Agentic AI', 'Agent runs again with enough stock', 'No proposal is made', async () => {
  const body = ok(await h.api('shop', 'POST', '/agent/replenishment/run', {}));
  assert.equal(body.proposal, null);
  return 'No proposal';
});
