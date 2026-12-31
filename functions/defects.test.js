// One regression test for each defect found during testing. The IDs match the
// defect log in the testing report. Each test failed before its fix.
const test = require('node:test');
const assert = require('node:assert/strict');
const { createFakeDb } = require('./testing/fakeDb');
const { createInventoryService } = require('./services/inventoryService');
const { createOrderService } = require('./services/orderService');
const { createPurchaseOrderService } = require('./services/purchaseOrderService');
const { createSalesService } = require('./services/sales');
const { createSupplierService } = require('./services/supplierService');
const { getIncomingQuantitiesForShop } = require('./services/replenishmentQueueService');

function setup(extra = {}) {
  const { db, documents } = createFakeDb({
    'users/shop': { role: 'Shop Owner', name: 'Ali', businessName: 'Ali Store' },
    'users/sup': { role: 'Wholesaler', businessName: 'City Wholesale', deliveryCharge: 200 },
    'products/sugar': { ownerUid: 'sup', name: 'Sugar', unit: 'kg', price: 100, stock: 50, minimumOrder: 1, available: true },
    'inventory/shop_a': { ownerUid: 'shop', productId: 'a', name: 'Sugar', unit: 'kg', quantity: 10, retailPrice: 120 },
    'inventory/shop_b': { ownerUid: 'shop', productId: 'b', name: 'Oil', unit: 'litre', quantity: 10, retailPrice: 600 },
    'customers/cust': { ownerUid: 'shop', customerType: 'retail', businessName: 'Bilal', totalPurchases: 0, totalPaid: 0 },
    ...extra,
  });
  return {
    db,
    doc: (key) => documents.get(key),
    all: (name) => [...documents.entries()].filter(([key]) => key.startsWith(`${name}/`)).map(([, value]) => value),
    inventory: createInventoryService(db),
    orders: createOrderService(db),
    purchases: createPurchaseOrderService(db),
    sell: createSalesService(db),
  };
}

async function placeAndMove(app, statuses, orderId = 'o1') {
  await app.orders.placeOrder({
    shopUid: 'shop', orderId, supplierUid: 'sup', deliveryAddress: 'Street 1', buyerBusinessName: 'Ali Store',
    items: [{ productId: 'sugar', quantity: 10, unitPrice: 100 }],
  });
  for (const status of statuses) await app.orders.changeStatus({ uid: 'sup', orderId, status });
}

test('D01 the same request ID on another product is still applied', async () => {
  const app = setup();
  const adjust = (inventoryId) => app.inventory.adjustStock({
    shopUid: 'shop', inventoryId, id: 'req_-1', change: -1, movementType: 'damaged',
  });
  await adjust('shop_a');
  const second = await adjust('shop_b');
  assert.equal(second.duplicate, false);
  assert.equal(app.doc('inventory/shop_b').quantity, 9);
  assert.equal((await adjust('shop_a')).duplicate, true, 'a real retry is still recognised');
  assert.equal(app.doc('inventory/shop_a').quantity, 9);
});

test('D02 a short delivery is billed only for what arrived', async () => {
  const app = setup();
  await placeAndMove(app, ['Confirmed', 'Dispatched']);
  assert.equal(app.doc('customers/sup_shop').totalPurchases, 1200);
  await app.purchases.confirmOrderDelivery({
    shopUid: 'shop', orderId: 'o1', closeOrder: true,
    receivedItems: [{ productId: 'sugar', receivedQuantity: 4 }],
  });
  const order = app.doc('orders/o1');
  assert.equal(order.status, 'Received');
  assert.equal(order.orderedTotal, 1200);
  assert.equal(order.total, 600); // 4 x 100 + 200 delivery
  assert.equal(order.shortfallAmount, 600);
  assert.equal(app.doc('customers/sup_shop').totalPurchases, 600);
  assert.equal(app.doc('products/sugar').stock, 46);
});

test('D02 closing after an earlier partial receipt counts both receipts', async () => {
  const app = setup();
  await placeAndMove(app, ['Confirmed', 'Dispatched', 'Delivered']);
  const receive = (receivedQuantity, closeOrder) => app.purchases.confirmOrderDelivery({
    shopUid: 'shop', orderId: 'o1', closeOrder, receivedItems: [{ productId: 'sugar', receivedQuantity }],
  });
  await receive(6, false);
  assert.equal(app.doc('customers/sup_shop').totalPurchases, 1200, 'nothing changes while more can arrive');
  await receive(1, true);
  assert.equal(app.doc('orders/o1').total, 900);
  assert.equal(app.doc('customers/sup_shop').totalPurchases, 900);
  assert.equal(app.doc('products/sugar').stock, 43);
});

test('D02 an order of which nothing arrived is cancelled and costs nothing', async () => {
  const app = setup();
  await placeAndMove(app, ['Confirmed', 'Dispatched']);
  await app.purchases.confirmOrderDelivery({
    shopUid: 'shop', orderId: 'o1', closeOrder: true, receivedItems: [{ productId: 'sugar', receivedQuantity: 0 }],
  });
  assert.equal(app.doc('orders/o1').status, 'Cancelled');
  assert.equal(app.doc('orders/o1').total, 0);
  assert.equal(app.doc('customers/sup_shop').totalPurchases, 0);
  assert.equal(app.doc('products/sugar').stock, 50);
});

for (const [uid, from] of [['shop', ['Confirmed']], ['sup', ['Confirmed']], ['sup', ['Confirmed', 'Preparing']]]) {
  test(`D03 ${uid} can cancel an order that is ${from.at(-1)}, and everything is undone`, async () => {
    const app = setup();
    await placeAndMove(app, from);
    assert.equal(app.doc('products/sugar').stock, 40);
    assert.equal((await getIncomingQuantitiesForShop(app.db, 'shop', ['a'])).get('a'), 10);
    await app.orders.changeStatus({ uid, orderId: 'o1', status: 'Cancelled' });
    assert.equal(app.doc('products/sugar').stock, 50);
    assert.equal(app.doc('customers/sup_shop').totalPurchases, 0);
    assert.equal((await getIncomingQuantitiesForShop(app.db, 'shop', ['a'])).size, 0);
    const again = await app.orders.changeStatus({ uid, orderId: 'o1', status: 'Cancelled' });
    assert.equal(again.duplicate, true);
    assert.equal(app.doc('products/sugar').stock, 50);
  });
}

test('D03 a dispatched order cannot be cancelled, and a shop cannot cancel one being prepared', async () => {
  const app = setup();
  await placeAndMove(app, ['Confirmed', 'Preparing']);
  await assert.rejects(app.orders.changeStatus({ uid: 'shop', orderId: 'o1', status: 'Cancelled' }), /cannot be changed/);
  await app.orders.changeStatus({ uid: 'sup', orderId: 'o1', status: 'Dispatched' });
  await assert.rejects(app.orders.changeStatus({ uid: 'sup', orderId: 'o1', status: 'Cancelled' }), /cannot be changed/);
});

test('D04 a shop sale is a cash sale: a customer sent with it is ignored', async () => {
  const app = setup();
  await app.sell({
    shopUid: 'shop', saleId: 's1', source: 'manual', customerId: 'cust',
    items: [{ inventoryId: 'shop_a', quantity: 2, unitPrice: 120 }],
  });
  assert.equal(app.doc('customers/cust').totalPurchases, 0);
  assert.equal(app.doc('sales/s1').customerName, undefined);
  assert.equal(app.doc('inventory/shop_a').quantity, 8);
});

test('D05 one agent run reads the wholesaler catalogue once, not once per product', async () => {
  const app = setup();
  let catalogueReads = 0;
  const db = {
    ...app.db,
    collection: (name) => {
      if (name === 'products') catalogueReads += 1;
      return app.db.collection(name);
    },
  };
  const { createSupplierSelectionAgent } = require('./agents/supplierSelectionAgent');
  const items = Array.from({ length: 10 }, (_, index) => ({
    inventoryId: `i${index}`, productId: `p${index}`, productName: 'Sugar', unit: 'kg', recommendedQuantity: 1,
  }));
  const { selections } = await createSupplierSelectionAgent(db).run({ items });
  assert.equal(selections.every((entry) => entry.recommendedSupplier.supplierUid === 'sup'), true);
  assert.equal(catalogueReads, 1);
  assert.equal((await createSupplierService(app.db)({ productName: 'Sugar' })).length, 1);
});

test('D06 a repeated receipt request does not add the stock twice', async () => {
  const app = setup();
  await placeAndMove(app, ['Confirmed', 'Dispatched']);
  const receive = (requestId, receivedQuantity) => app.purchases.confirmOrderDelivery({
    shopUid: 'shop', orderId: 'o1', requestId, receivedItems: [{ productId: 'sugar', receivedQuantity }],
  });
  await receive('r1', 4);
  const retry = await receive('r1', 4);
  assert.equal(retry.duplicate, true);
  assert.equal(app.doc('inventory/shop_a').quantity, 14);
  await receive('r2', 6);
  assert.equal((await receive('r2', 6)).status, 'Received', 'also after the order is complete');
  assert.equal(app.doc('inventory/shop_a').quantity, 20);
});
