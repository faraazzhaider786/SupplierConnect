const test = require('node:test');
const assert = require('node:assert/strict');
const { createSalesService } = require('./services/sales');
const { createReplenishmentQueueService } = require('./services/replenishmentQueueService');
const { createReplenishmentOrchestrator } = require('./agents/replenishmentOrchestrator');
const { createOrderService } = require('./services/orderService');
const { createPurchaseOrderService } = require('./services/purchaseOrderService');
const { createFakeDb } = require('./testing/fakeDb');

test('full 14-step end-to-end replenishment lifecycle across multiple wholesalers', async () => {
  const { db, documents } = createFakeDb({
    'users/shop-1': { name: 'Faraz', businessName: 'Al Amdina', role: 'Shop Owner', address: { city: 'Lahore' } },
    'users/sup-1': { role: 'Wholesaler', businessName: 'Capital Grocery', reliabilityScore: 95, deliveryCharge: 200 },
    'users/sup-2': { role: 'Wholesaler', businessName: 'City Wholesale', reliabilityScore: 90, deliveryCharge: 150 },
    'inventory/shop-1_sugar': {
      ownerUid: 'shop-1',
      productId: 'sugar',
      name: 'Sugar',
      unit: 'bag',
      quantity: 12,
      minStock: 10,
      fallbackDailyDemand: 4,
      averageDailyDemand: 4,
      leadTimeDays: 2,
      coverageDays: 5,
      retailPrice: 7200,
    },
    'inventory/shop-1_oil': {
      ownerUid: 'shop-1',
      productId: 'oil',
      name: 'Cooking Oil',
      unit: 'bottle',
      quantity: 8,
      minStock: 8,
      fallbackDailyDemand: 3,
      averageDailyDemand: 3,
      leadTimeDays: 2,
      coverageDays: 5,
      retailPrice: 2800,
    },
    'products/sugar': {
      ownerUid: 'sup-1',
      ownerName: 'Capital Grocery',
      name: 'Sugar',
      unit: 'bag',
      price: 6800,
      stock: 100,
      minimumOrder: 5,
      leadTimeDays: 2,
      available: true,
    },
    'products/oil': {
      ownerUid: 'sup-2',
      ownerName: 'City Wholesale',
      name: 'Cooking Oil',
      unit: 'bottle',
      price: 2500,
      stock: 80,
      minimumOrder: 2,
      leadTimeDays: 1,
      available: true,
    },
  });

  const confirmSale = createSalesService(db);
  const enqueue = createReplenishmentQueueService(db);
  const orchestrator = createReplenishmentOrchestrator(db, { apiKey: '' });
  const notifiedOrders = [];
  const poService = createPurchaseOrderService(db, {
    notifier: async (entry) => notifiedOrders.push(entry.orderId),
  });

  // 1-5: Customer buys Sugar & Oil -> sale confirmed -> inventory updates -> ROP checked -> job enqueued
  const saleRes = await confirmSale({
    shopUid: 'shop-1',
    saleId: 'e2e-sale-1',
    source: 'manual',
    items: [
      { inventoryId: 'shop-1_sugar', quantity: 5, unitPrice: 7200, unit: 'bag' },
      { inventoryId: 'shop-1_oil', quantity: 3, unitPrice: 2800, unit: 'bottle' },
    ],
  });
  assert.equal(documents.get('inventory/shop-1_sugar').quantity, 7);
  assert.equal(documents.get('inventory/shop-1_oil').quantity, 5);

  const queueRes = await enqueue({
    shopUid: 'shop-1',
    saleId: saleRes.saleId,
    affectedProducts: saleRes.affectedProducts,
  });
  assert.equal(queueRes.enqueued, true);
  assert.equal(queueRes.triggeredProducts.length, 2);

  // Duplicate sale & duplicate event delivery do nothing
  const dupSale = await confirmSale({
    shopUid: 'shop-1',
    saleId: 'e2e-sale-1',
    source: 'manual',
    items: [
      { inventoryId: 'shop-1_sugar', quantity: 5, unitPrice: 7200, unit: 'bag' },
      { inventoryId: 'shop-1_oil', quantity: 3, unitPrice: 2800, unit: 'bottle' },
    ],
  });
  assert.equal(dupSale.duplicate, true);
  assert.equal(documents.get('inventory/shop-1_sugar').quantity, 7);

  const dupQueue = await enqueue({
    shopUid: 'shop-1',
    saleId: saleRes.saleId,
    affectedProducts: saleRes.affectedProducts,
  });
  assert.equal(dupQueue.duplicate, true);

  // 6-9: Orchestrator forecasts, optimizes quantities, selects wholesalers, creates ONE consolidated proposal
  const runRes = await orchestrator({
    shopUid: 'shop-1',
    trigger: 'sale_confirmed',
    jobId: queueRes.jobId,
  });
  assert.ok(runRes.proposal);
  assert.equal(runRes.proposal.version, 1);
  assert.equal(runRes.proposal.items.length, 2);
  assert.equal(runRes.proposal.supplierGroups.length, 2);

  // 10-12: Shop owner approves once -> 2 POs created -> 2 wholesaler notifications sent
  const approveRes = await poService.approveAndExecuteProposal({
    shopUid: 'shop-1',
    proposalId: runRes.proposal.proposalId,
    expectedVersion: 1,
  });
  assert.equal(approveRes.purchaseOrderIds.length, 2);
  assert.equal(notifiedOrders.length, 2);

  // The wholesaler accepts and dispatches the AI order
  const orders = createOrderService(db);
  const sugarOrderId = approveRes.purchaseOrderIds.find((id) => id.endsWith('sup-1'));
  assert.equal(documents.get(`orders/${sugarOrderId}`).status, 'New');
  await orders.changeStatus({ uid: 'sup-1', orderId: sugarOrderId, status: 'Confirmed' });
  await orders.changeStatus({ uid: 'sup-1', orderId: sugarOrderId, status: 'Dispatched' });

  // 13-14: Shop owner confirms partial then full delivery -> inventory increases by actual received qty
  const sugarPoId = approveRes.purchaseOrderIds.find((id) => id.endsWith('sup-1'));
  const sugarOrdered = documents.get(`orders/${sugarPoId}`).items[0].quantity;
  const partialQty = Math.floor(sugarOrdered / 2);
  const remainingQty = sugarOrdered - partialQty;

  const partialDelivery = await poService.confirmOrderDelivery({
    shopUid: 'shop-1',
    orderId: sugarPoId,
    receivedItems: [{ productId: 'sugar', receivedQuantity: partialQty }],
  });
  assert.equal(partialDelivery.status, 'Partially Received');
  assert.equal(documents.get('inventory/shop-1_sugar').quantity, 7 + partialQty);

  const finalDelivery = await poService.confirmOrderDelivery({
    shopUid: 'shop-1',
    orderId: sugarPoId,
    receivedItems: [{ productId: 'sugar', receivedQuantity: remainingQty }],
  });
  assert.equal(finalDelivery.status, 'Received');
  assert.equal(documents.get('inventory/shop-1_sugar').quantity, 7 + sugarOrdered);
});

test('edge cases: sufficient stock skips job, price/stock change blocks approval, notification failure keeps POs', async () => {
  const { db, documents } = createFakeDb({
    'users/shop-1': { name: 'Faraz', role: 'Shop Owner' },
    'inventory/shop-1_rice': {
      ownerUid: 'shop-1',
      productId: 'rice',
      name: 'Rice',
      unit: 'bag',
      quantity: 50,
      minStock: 5,
      averageDailyDemand: 2,
      retailPrice: 5500,
      leadTimeDays: 2, // ROP = 4, floor 5
    },
    'products/rice': {
      ownerUid: 'sup-1',
      ownerName: 'Capital Grocery',
      name: 'Rice',
      unit: 'bag',
      price: 5000,
      stock: 4, // insufficient for order of 10
      minimumOrder: 1,
      available: true,
    },
    'reorderProposals/prop-edge': {
      shopUid: 'shop-1',
      status: 'pending_approval',
      version: 1,
      items: [
        {
          productId: 'rice',
          productName: 'Rice',
          unit: 'bag',
          recommendedQuantity: 10,
          selectedSupplierUid: 'sup-1',
          selectedSupplierName: 'Capital Grocery',
          selectedSupplierProductId: 'rice',
          unitPrice: 5000,
        },
      ],
    },
    'reorderProposals/prop-notify-fail': {
      shopUid: 'shop-1',
      status: 'pending_approval',
      version: 1,
      items: [
        {
          productId: 'rice',
          productName: 'Rice',
          unit: 'bag',
          recommendedQuantity: 3,
          selectedSupplierUid: 'sup-1',
          selectedSupplierName: 'Capital Grocery',
          selectedSupplierProductId: 'rice',
          unitPrice: 5000,
        },
      ],
    },
  });

  // Sufficient stock -> no replenishment job created
  const confirmSale = createSalesService(db);
  const enqueue = createReplenishmentQueueService(db);
  const sale = await confirmSale({
    shopUid: 'shop-1',
    saleId: 'sufficient-sale',
    source: 'voice',
    items: [{ inventoryId: 'shop-1_rice', quantity: 2, unitPrice: 5500 }],
  });
  const q = await enqueue({
    shopUid: 'shop-1',
    saleId: sale.saleId,
    affectedProducts: sale.affectedProducts,
  });
  assert.equal(q.enqueued, false);

  // Insufficient supplier stock blocks approval
  const failingNotifierService = createPurchaseOrderService(db, {
    notifier: async () => {
      throw new Error('FCM timeout');
    },
  });
  await assert.rejects(
    failingNotifierService.approveAndExecuteProposal({
      shopUid: 'shop-1',
      proposalId: 'prop-edge',
      expectedVersion: 1,
    }),
    /Insufficient supplier stock/,
  );

  // Notification failure marks outbox failed_retryable while PO remains committed
  const partialRes = await failingNotifierService.approveAndExecuteProposal({
    shopUid: 'shop-1',
    proposalId: 'prop-notify-fail',
    expectedVersion: 1,
  });
  assert.equal(partialRes.purchaseOrderIds.length, 1);
  assert.equal(partialRes.notifications[0].status, 'failed_retryable');
  assert.equal(documents.get(`orders/${partialRes.purchaseOrderIds[0]}`).status, 'New');
});
