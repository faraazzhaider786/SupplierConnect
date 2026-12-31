const test = require('node:test');
const assert = require('node:assert/strict');
const { createProposalService, groupItemsBySupplier } = require('./proposalService');
const { createFakeDb } = require('../testing/fakeDb');

test('groupItemsBySupplier groups items and computes supplier subtotals', () => {
  const groups = groupItemsBySupplier([
    { inventoryId: 'i1', selectedSupplierUid: 's1', selectedSupplierName: 'Capital Grocery', recommendedQuantity: 10, unitPrice: 100 },
    { inventoryId: 'i2', selectedSupplierUid: 's2', selectedSupplierName: 'City Wholesale', recommendedQuantity: 5, unitPrice: 200 },
    { inventoryId: 'i3', selectedSupplierUid: 's1', selectedSupplierName: 'Capital Grocery', recommendedQuantity: 2, unitPrice: 500 },
  ]);

  assert.equal(groups.length, 2);
  assert.equal(groups[0].supplierName, 'Capital Grocery');
  assert.equal(groups[0].subtotal, 2000);
  assert.equal(groups[1].subtotal, 1000);
});

test('upsertPendingProposal consolidates into existing pending proposal and increments version on change', async () => {
  const { db, documents } = createFakeDb();
  const service = createProposalService(db);

  const first = await service.upsertPendingProposal({
    shopUid: 'shop-1',
    items: [
      {
        inventoryId: 'shop-1_sugar',
        productId: 'sugar',
        productName: 'Sugar',
        recommendedQuantity: 10,
        selectedSupplierUid: 'sup-1',
        selectedSupplierName: 'Capital Grocery',
        unitPrice: 100,
        supplierComparisons: [
          { supplierUid: 'sup-1', supplierName: 'Capital Grocery', productId: 'p1', unitPrice: 100, leadTimeDays: 2 },
          { supplierUid: 'sup-2', supplierName: 'City Wholesale', productId: 'p2', unitPrice: 110, leadTimeDays: 1 },
        ],
      },
    ],
  });

  assert.equal(first.version, 1);
  assert.equal(first.totalCost, 1000);

  const second = await service.upsertPendingProposal({
    shopUid: 'shop-1',
    items: [
      {
        inventoryId: 'shop-1_rice',
        productId: 'rice',
        productName: 'Rice',
        recommendedQuantity: 5,
        selectedSupplierUid: 'sup-2',
        selectedSupplierName: 'City Wholesale',
        unitPrice: 200,
      },
    ],
  });

  assert.equal(second.proposalId, first.proposalId);
  assert.equal(second.consolidated, true);
  assert.equal(second.version, 2);
  assert.equal(second.totalCost, 2000);
  assert.equal(
    [...documents.keys()].filter((k) => k.startsWith('reorderProposals/')).length,
    1,
  );

  // Editing quantity & switching supplier increments version to 3
  const edited = await service.updateProposalItems({
    shopUid: 'shop-1',
    proposalId: first.proposalId,
    updates: [
      {
        inventoryId: 'shop-1_sugar',
        recommendedQuantity: 20,
        selectedSupplierUid: 'sup-2',
      },
    ],
  });
  assert.equal(edited.version, 3);
  assert.equal(edited.totalCost, 20 * 110 + 5 * 200);
});
