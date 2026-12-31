const test = require('node:test');
const assert = require('node:assert/strict');
const { createPurchaseOrderService } = require('./purchaseOrderService');
const { createFakeDb } = require('../testing/fakeDb');

test('approveAndExecuteProposal creates one PO per wholesaler, outbox entries, and is idempotent', async () => {
  const { db, documents } = createFakeDb({
    'users/shop-1': { name: 'Ali', businessName: 'Ali Kiryana', phoneNumber: '03001234567' },
    'products/p-sugar': { ownerUid: 'sup-1', ownerName: 'Capital Grocery', price: 6800, stock: 50, minimumOrder: 5, available: true, unit: 'bag' },
    'products/p-oil': { ownerUid: 'sup-2', ownerName: 'City Wholesale', price: 2500, stock: 30, minimumOrder: 2, available: true, unit: 'bottle' },
    'reorderProposals/prop-1': {
      shopUid: 'shop-1',
      status: 'pending_approval',
      version: 2,
      items: [
        {
          inventoryId: 'shop-1_sugar',
          productId: 'sugar',
          productName: 'Sugar',
          unit: 'bag',
          recommendedQuantity: 10,
          selectedSupplierUid: 'sup-1',
          selectedSupplierName: 'Capital Grocery',
          selectedSupplierProductId: 'p-sugar',
          unitPrice: 6800,
        },
        {
          inventoryId: 'shop-1_oil',
          productId: 'oil',
          productName: 'Cooking Oil',
          unit: 'bottle',
          recommendedQuantity: 5,
          selectedSupplierUid: 'sup-2',
          selectedSupplierName: 'City Wholesale',
          selectedSupplierProductId: 'p-oil',
          unitPrice: 2500,
        },
      ],
    },
  });

  const service = createPurchaseOrderService(db, { notifier: async () => {} });
  const res = await service.approveAndExecuteProposal({
    shopUid: 'shop-1',
    proposalId: 'prop-1',
    expectedVersion: 2,
  });

  assert.equal(res.duplicate, false);
  assert.equal(res.purchaseOrderIds.length, 2);
  assert.equal(documents.get('reorderProposals/prop-1').status, 'executed');
  assert.equal(documents.get('orders/prop-1_v2_sup-1').total, 68000);
  assert.equal(documents.get('orders/prop-1_v2_sup-2').total, 12500);
  assert.equal(documents.get('notificationOutbox/prop-1_v2_sup-1').status, 'sent');

  // Retrying approval of the same executed version is idempotent
  const retry = await service.approveAndExecuteProposal({
    shopUid: 'shop-1',
    proposalId: 'prop-1',
    expectedVersion: 2,
  });
  assert.equal(retry.duplicate, true);
  assert.equal(retry.purchaseOrderIds.length, 2);
});

test('approveAndExecuteProposal rejects changed supplier price or version mismatch', async () => {
  const { db } = createFakeDb({
    'users/shop-1': { name: 'Ali' },
    'products/p-sugar': { ownerUid: 'sup-1', price: 7200, stock: 50, minimumOrder: 5, available: true },
    'reorderProposals/prop-1': {
      shopUid: 'shop-1',
      status: 'pending_approval',
      version: 2,
      items: [
        {
          productId: 'sugar',
          productName: 'Sugar',
          recommendedQuantity: 10,
          selectedSupplierUid: 'sup-1',
          selectedSupplierProductId: 'p-sugar',
          unitPrice: 6800,
        },
      ],
    },
  });

  const service = createPurchaseOrderService(db);
  await assert.rejects(
    service.approveAndExecuteProposal({ shopUid: 'shop-1', proposalId: 'prop-1', expectedVersion: 1 }),
    /version mismatch/,
  );
  await assert.rejects(
    service.approveAndExecuteProposal({ shopUid: 'shop-1', proposalId: 'prop-1', expectedVersion: 2 }),
    /price changed/,
  );
});

test('confirmOrderDelivery updates inventory only by actual received quantities and tracks partial delivery', async () => {
  const { db, documents } = createFakeDb({
    'inventory/shop-1_sugar': { ownerUid: 'shop-1', productId: 'sugar', name: 'Sugar', quantity: 2, unit: 'bag' },
    'orders/po-1': {
      buyerUid: 'shop-1',
      status: 'dispatched',
      items: [
        { productId: 'p-sugar', inventoryProductId: 'sugar', productName: 'Sugar', unit: 'bag', quantity: 10, receivedQuantity: 0, unitPrice: 6800 },
      ],
    },
  });

  const service = createPurchaseOrderService(db);
  const partial = await service.confirmOrderDelivery({
    shopUid: 'shop-1',
    orderId: 'po-1',
    receivedItems: [{ productId: 'p-sugar', receivedQuantity: 6 }],
  });

  assert.equal(partial.status, 'Partially Received');
  assert.equal(documents.get('inventory/shop-1_sugar').quantity, 8);

  const full = await service.confirmOrderDelivery({
    shopUid: 'shop-1',
    orderId: 'po-1',
    receivedItems: [{ productId: 'p-sugar', receivedQuantity: 4 }],
  });

  assert.equal(full.status, 'Received');
  assert.equal(documents.get('inventory/shop-1_sugar').quantity, 12);
});
