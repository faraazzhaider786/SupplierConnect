// Regression tests for the application audit. They call the real API routes
// with an in-memory database, a stand-in for Firebase Auth and no network.
const Module = require('node:module');
const test = require('node:test');
const assert = require('node:assert/strict');
const { Timestamp } = require('firebase-admin/firestore');
const { createFakeDb } = require('./testing/fakeDb');

let state = createFakeDb();
let geminiText = '';
const db = {
  collection: (...args) => state.db.collection(...args),
  batch: () => state.db.batch(),
  runTransaction: (callback) => state.db.runTransaction(callback),
};
const fakeAdmin = {
  apps: [{}],
  firestore: () => db,
  auth: () => ({ verifyIdToken: async (token) => ({ uid: token }) }),
};
const load = Module._load;
Module._load = function loadWithFakeAdmin(request, ...rest) {
  return request === 'firebase-admin' ? fakeAdmin : load.call(this, request, ...rest);
};
delete process.env.FUNCTIONS_EMULATOR;
process.env.GEMINI_API_KEY = '';
const { app } = require('./index');
Module._load = load;

const realFetch = global.fetch;
let server;
let baseUrl;
test.before(async () => {
  global.fetch = async () => new Response(
    JSON.stringify({ candidates: [{ content: { parts: [{ text: geminiText }] } }] }),
  );
  await new Promise((resolve) => {
    server = app.listen(0, resolve);
  });
  baseUrl = `http://127.0.0.1:${server.address().port}`;
});
test.after(() => {
  global.fetch = realFetch;
  server.close();
});

async function call(method, path, body, uid = 'shop') {
  const response = await realFetch(baseUrl + path, {
    method,
    headers: { authorization: `Bearer ${uid}`, 'content-type': 'application/json' },
    body: body && JSON.stringify(body),
  });
  return { status: response.status, body: await response.json() };
}
const doc = (key) => state.documents.get(key);
const all = (collection) =>
  [...state.documents.entries()].filter(([key]) => key.startsWith(`${collection}/`)).map(([, value]) => value);
const daysAgo = (days) => new Date(Date.now() - days * 24 * 60 * 60 * 1000);

const product = (changes) => ({
  ownerUid: 'sup', ownerName: 'City', name: 'Sugar', unit: 'bag', price: 80, stock: 500,
  minimumOrder: 1, leadTimeDays: 2, available: true, ...changes,
});
const stock = (changes) => ({
  ownerUid: 'shop', productId: 'p', name: 'Sugar', unit: 'bag', quantity: 20,
  leadTimeDays: 2, retailPrice: 100, ...changes,
});
const steadySales = () => Object.fromEntries(
  Array.from({ length: 20 }, (_, day) => [`sales/old-${day}`, {
    ownerUid: 'shop', createdAt: daysAgo(day),
    items: [{ inventoryId: 'shop_p', productId: 'p', quantity: 5 }],
  }]),
);
function reset(documents = {}) {
  state = createFakeDb({
    'users/shop': { role: 'Shop Owner', name: 'Ali', businessName: 'Ali Store', address: { city: 'Lahore' } },
    'users/shop2': { role: 'Shop Owner' },
    'users/sup': { role: 'Wholesaler', businessName: 'City Wholesale' },
    ...documents,
  });
}
const order = (changes) => ({
  orderId: 'order-1', supplierUid: 'sup', deliveryAddress: 'Street 1', buyerBusinessName: 'Ali Store',
  items: [{ productId: 'p', quantity: 10, unitPrice: 80 }], expectedTotal: 800, ...changes,
});
const setStatus = (status, uid = 'sup', id = 'order-1') => call('POST', `/orders/${id}/status`, { status }, uid);
const run = () => call('POST', '/agent/replenishment/run', {});

test('normal order: only the received quantity enters inventory', async () => {
  reset({ 'products/p': product() });
  assert.equal((await call('POST', '/orders', order())).status, 200);
  assert.equal((await call('POST', '/orders', order())).body.duplicate, true);
  assert.equal(all('orders').length, 1);
  assert.equal((await call('POST', '/purchases/orders/order-1/receive', { items: [{ productId: 'p', receivedQuantity: 10 }] })).status, 409);

  assert.equal((await setStatus('Confirmed')).status, 200);
  assert.equal(doc('products/p').stock, 490);
  assert.equal(doc('customers/sup_shop').totalPurchases, 800);
  assert.equal((await setStatus('Confirmed')).body.duplicate, true);
  assert.equal(doc('products/p').stock, 490);
  assert.equal(doc('customers/sup_shop').totalPurchases, 800);
  await setStatus('Dispatched');
  await setStatus('Delivered');
  assert.equal(doc('products/p').stock, 490);
  assert.equal(all('inventory').length, 0);

  const short = await call('POST', '/purchases/orders/order-1/receive', { items: [{ productId: 'p', receivedQuantity: 7 }] });
  assert.equal(short.body.status, 'Partially Received');
  assert.equal(doc('inventory/shop_p').quantity, 7);
  const tooMany = await call('POST', '/purchases/orders/order-1/receive', { items: [{ productId: 'p', receivedQuantity: 4 }] });
  assert.equal(tooMany.status, 400);
  const closed = await call('POST', '/purchases/orders/order-1/receive', { items: [{ productId: 'p', receivedQuantity: 0 }], closeOrder: true });
  assert.equal(closed.body.status, 'Received');
  assert.equal(doc('inventory/shop_p').quantity, 7);
  assert.equal(doc('orders/order-1').closedShort, true);
});

test('checkout enforces price, minimum order, combined stock and total', async () => {
  reset({ 'products/p': product({ minimumOrder: 5, stock: 12 }) });
  const attempt = async (items, changes) => (await call('POST', '/orders', order({ items, ...changes }))).body.error;
  assert.match(await attempt([{ productId: 'p', quantity: 10, unitPrice: 1 }]), /price of Sugar changed/);
  assert.match(await attempt([{ productId: 'p', quantity: 2, unitPrice: 80 }]), /minimum order/);
  assert.match(await attempt([{ productId: 'p', quantity: 8, unitPrice: 80 }, { productId: 'p', quantity: 8, unitPrice: 80 }]), /Only 12/);
  assert.match(await attempt([{ productId: 'p', quantity: 10, unitPrice: 80 }], { expectedTotal: 1 }), /total is now/);
  assert.equal(all('orders').length, 0);
});

test('order status follows one sequence and belongs to the right account', async () => {
  reset({ 'products/p': product() });
  await call('POST', '/orders', order());
  assert.equal((await setStatus('Delivered')).status, 409);
  assert.equal((await setStatus('Received', 'shop')).status, 409);
  assert.equal((await setStatus('Confirmed', 'shop')).status, 409);
  assert.equal((await setStatus('Cancelled', 'shop2')).status, 404);
  assert.equal((await setStatus('Cancelled', 'shop')).status, 200);
  assert.equal((await setStatus('Confirmed')).status, 409);
});

test('orders cannot be accepted for more stock than the wholesaler has', async () => {
  reset({ 'products/p': product({ stock: 15 }) });
  await call('POST', '/orders', order());
  await call('POST', '/orders', order({ orderId: 'order-2' }));
  assert.equal((await setStatus('Confirmed')).status, 200);
  assert.equal((await setStatus('Confirmed', 'sup', 'order-2')).status, 409);
  assert.equal(doc('products/p').stock, 5);
});

test('orders saved by the earlier version still work', async () => {
  const items = [{ productId: 'p', inventoryProductId: 'p', productName: 'Sugar', unit: 'bag', quantity: 4, receivedQuantity: 0, unitPrice: 80 }];
  reset({
    'products/p': product(),
    'orders/stuck': { buyerUid: 'shop', supplierUid: 'sup', status: 'pending', total: 320, items },
    'orders/moving': { buyerUid: 'shop', supplierUid: 'sup', status: 'Dispatched', total: 320, items },
  });
  assert.equal((await setStatus('Confirmed', 'sup', 'stuck')).status, 200);
  assert.equal(doc('products/p').stock, 496);
  await setStatus('Delivered', 'sup', 'moving');
  assert.equal(doc('products/p').stock, 492);
  await call('POST', '/purchases/orders/moving/receive', { items: [{ productId: 'p', receivedQuantity: 4 }] });
  assert.equal(doc('inventory/shop_p').quantity, 4);
});

test('opening stock, damage and settings are saved once with a ledger entry', async () => {
  reset();
  const body = { id: 'a1', name: 'Sugar', unit: 'bag', quantity: 12, costPrice: 70, settings: { retailPrice: 100, minStock: 5 } };
  const added = await call('POST', '/inventory', body);
  assert.equal((await call('POST', '/inventory', body)).body.duplicate, true);
  const { inventoryId } = added.body;
  assert.equal(doc(`inventory/${inventoryId}`).quantity, 12);
  assert.equal(all('inventory_ledger')[0].movementType, 'opening_stock');
  assert.equal((await call('POST', '/inventory', { ...body, id: 'a2', name: ' sugar ' })).status, 409);

  const damage = { id: 'd1', change: -2, movementType: 'damaged', reason: 'Wet' };
  await call('POST', `/inventory/${inventoryId}/adjust`, damage);
  await call('POST', `/inventory/${inventoryId}/adjust`, damage);
  assert.equal(doc(`inventory/${inventoryId}`).quantity, 10);
  assert.equal(all('inventory_ledger').length, 2);
  assert.equal((await call('POST', `/inventory/${inventoryId}/adjust`, { id: 'd2', change: -50, movementType: 'adjustment' })).status, 409);
  assert.equal((await call('PATCH', `/inventory/${inventoryId}`, { retailPrice: 0 })).status, 400);
  assert.equal((await call('PATCH', `/inventory/${inventoryId}`, { retailPrice: 110 }, 'shop2')).status, 404);
  assert.equal((await call('PATCH', `/inventory/${inventoryId}`, { retailPrice: 110 })).status, 200);
});

test('buying a product already on the shelf tops up the same item', async () => {
  reset({ 'products/p': product(), 'inventory/shop_local_1': stock({ productId: 'local_1', quantity: 3 }) });
  await call('POST', '/orders', order());
  await setStatus('Confirmed');
  await setStatus('Dispatched');
  await call('POST', '/purchases/orders/order-1/receive', { items: [{ productId: 'p', receivedQuantity: 10 }] });
  assert.equal(all('inventory').length, 1);
  assert.equal(doc('inventory/shop_local_1').quantity, 13);
});

test('a sale starts replenishment without an earlier agent run', async () => {
  reset({ 'inventory/shop_p': stock({ quantity: 4 }), 'products/p': product(), ...steadySales() });
  const sale = await call('POST', '/sales/confirm', { saleId: 's1', source: 'manual', items: [{ inventoryId: 'shop_p', quantity: 3, unitPrice: 100 }] });
  assert.equal(sale.body.replenishment.enqueued, true);
  assert.equal(all('notifications')[0].type, 'low_stock');
});

test('a job that was never picked up does not swallow later sales', async () => {
  reset({
    'inventory/shop_p': stock({ quantity: 4, minStock: 10 }),
    'replenishmentJobs/old': { shopUid: 'shop', status: 'queued', createdAt: Timestamp.fromDate(daysAgo(1)) },
  });
  const sale = await call('POST', '/sales/confirm', { saleId: 's1', source: 'manual', items: [{ inventoryId: 'shop_p', quantity: 1, unitPrice: 100 }] });
  assert.equal(sale.body.replenishment.jobId, 'shop_s1');
  assert.equal(doc('replenishmentJobs/old').status, 'failed');
});

test('AI order can be accepted, delivered and received, and is not proposed twice', async () => {
  reset({ 'inventory/shop_p': stock({ quantity: 0 }), 'products/p': product(), ...steadySales() });
  const { proposal } = (await run()).body;
  const approved = await call('POST', `/agent/proposals/${proposal.proposalId}/approve`, { version: 1 });
  const [id] = approved.body.purchaseOrderIds;
  assert.equal(doc(`orders/${id}`).status, 'New');
  assert.equal(doc(`notificationOutbox/${id}`).status, 'in_app_only');
  assert.ok(all('notifications').some((entry) => entry.recipientUid === 'sup' && entry.type === 'new_order'));
  for (const status of ['Confirmed', 'Dispatched', 'Delivered']) {
    assert.equal((await setStatus(status, 'sup', id)).status, 200);
    assert.equal((await run()).body.proposal, null);
  }
  const quantity = proposal.items[0].recommendedQuantity;
  await call('POST', `/purchases/orders/${id}/receive`, { items: [{ productId: 'p', receivedQuantity: quantity }] });
  assert.equal(doc('inventory/shop_p').quantity, quantity);
  assert.equal(doc(`orders/${id}`).status, 'Received');
});

test('budget, storage limit and delivery charge shape the proposal', async () => {
  const base = { 'inventory/shop_p': stock({ quantity: 0 }), 'products/p': product(), ...steadySales() };
  reset({ ...base, 'users/shop': { role: 'Shop Owner', replenishmentBudget: 1000 }, 'users/sup': { role: 'Wholesaler', deliveryCharge: 200 } });
  let result = (await run()).body;
  assert.equal(result.proposal.items[0].recommendedQuantity, 10);
  assert.equal(result.proposal.deliveryTotal, 200);
  assert.equal(result.proposal.totalCost, 1000);
  const approved = await call('POST', `/agent/proposals/${result.proposal.proposalId}/approve`, { version: 1 });
  assert.equal(doc(`orders/${approved.body.purchaseOrderIds[0]}`).total, 1000);

  reset({ ...base, 'users/shop': { role: 'Shop Owner', replenishmentBudget: 50 } });
  result = (await run()).body;
  assert.equal(result.proposal, null);
  assert.equal(result.diagnostics[0].reason, 'insufficient_budget');

  reset({ ...base, 'inventory/shop_p': stock({ quantity: 0, maxStorageCapacity: 10 }), 'products/p': product({ minimumOrder: 50 }) });
  assert.equal((await run()).body.diagnostics[0].reason, 'storage_limit_below_minimum_order');

  reset({ 'inventory/shop_p': stock({ quantity: 0 }), 'products/p': product() });
  assert.equal((await run()).body.diagnostics[0].reason, 'no_demand_data');
});

test('a new run keeps owner edits and drops items that are no longer needed', async () => {
  reset({
    'inventory/shop_p': stock({ quantity: 0 }), 'products/p': product(),
    'inventory/shop_r': stock({ productId: 'r', name: 'Rice', quantity: 0, fallbackDailyDemand: 3 }), 'products/r': product({ name: 'Rice' }),
    ...steadySales(),
  });
  const { proposal } = (await run()).body;
  assert.equal(proposal.items.length, 2);
  await call('PATCH', `/agent/proposals/${proposal.proposalId}`, { updates: [{ inventoryId: 'shop_p', recommendedQuantity: 7 }] });
  state.documents.set('products/p', product({ price: 90 }));
  state.documents.set('inventory/shop_r', stock({ productId: 'r', name: 'Rice', quantity: 500 }));
  const next = (await run()).body.proposal;
  assert.deepEqual(next.items.map((item) => [item.productName, item.recommendedQuantity, item.unitPrice]), [['Sugar', 7, 90]]);
  state.documents.set('inventory/shop_p', stock({ quantity: 500 }));
  assert.equal((await run()).body.proposal, null);
  assert.equal(doc(`reorderProposals/${proposal.proposalId}`).status, 'superseded');
});

test('a wholesaler cannot set its own reliability', async () => {
  const history = (uid, status) => Object.fromEntries([1, 2, 3].map((n) => [`orders/${uid}${n}`, { supplierUid: uid, buyerUid: 'x', status }]));
  reset({
    'users/bad': { role: 'Wholesaler', businessName: 'Bad', reliabilityScore: 100 },
    'inventory/shop_p': stock({ quantity: 0 }), 'products/p': product(), 'products/q': product({ ownerUid: 'bad' }),
    ...steadySales(), ...history('sup', 'Received'), ...history('bad', 'Rejected'),
  });
  const [item] = (await run()).body.proposal.items;
  assert.equal(item.selectedSupplierUid, 'sup');
  assert.match(item.supplierComparisons.find((entry) => entry.supplierUid === 'bad').selectionExplanation, /reliability 0\/100/);
});

test('voice preview reports unclear products and quantities, and sales use the saved price', async () => {
  reset({
    'inventory/shop_a': stock({ productId: 'a', name: 'Olive Oil' }),
    'inventory/shop_b': stock({ productId: 'b', name: 'Cooking Oil' }),
    'inventory/shop_p': stock(),
  });
  process.env.GEMINI_API_KEY = 'test';
  geminiText = JSON.stringify({ items: [{ name: 'oil', quantity: 1 }, { name: 'sugar', quantity: 0.5 }] });
  const { items } = (await call('POST', '/sales/voice/preview', { transcript: 'oil and half sugar' })).body;
  process.env.GEMINI_API_KEY = '';
  assert.equal(items[0].matchedProductId, null);
  assert.deepEqual(items[0].candidates.map((entry) => entry.name), ['Olive Oil', 'Cooking Oil']);
  assert.equal(items[1].matchedProductName, 'Sugar');
  assert.match(items[1].quantityNote, /0\.5/);

  const cheap = await call('POST', '/sales/confirm', { saleId: 'v1', source: 'voice', items: [{ inventoryId: 'shop_p', quantity: 1, unitPrice: 1 }] });
  assert.equal(cheap.status, 409);
  assert.equal(doc('inventory/shop_p').quantity, 20);
});

test('shops see business details of a wholesaler but not the email', async () => {
  reset({ 'users/sup': { role: 'Wholesaler', businessName: 'City', email: 'x@y.z', deliveryCharge: 50 } });
  const { body } = await call('GET', '/wholesalers/sup');
  assert.equal(body.wholesaler.deliveryCharge, 50);
  assert.equal(JSON.stringify(body).includes('x@y.z'), false);
  assert.equal((await call('GET', '/wholesalers/shop2')).status, 404);
});
