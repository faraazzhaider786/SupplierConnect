const test = require('node:test');
const assert = require('node:assert/strict');
const { createSupplierSelectionAgent } = require('./supplierSelectionAgent');

test('supplierSelectionAgent ranks candidates and returns recommended supplier with explanation', async () => {
  const agent = createSupplierSelectionAgent({});
  const result = await agent.run({
    shopCity: 'Lahore',
    items: [
      {
        inventoryId: 'shop-1_sugar',
        productId: 'sugar',
        productName: 'Sugar',
        unit: 'bag',
        recommendedQuantity: 20,
        candidates: [
          {
            supplierUid: 'sup-a',
            supplierName: 'Capital Grocery',
            available: true,
            unitPrice: 6800,
            availableStock: 50,
            minimumOrder: 5,
            leadTimeDays: 2,
            reliabilityScore: 92,
            deliveryCharge: 500,
            unit: 'bag',
          },
          {
            supplierUid: 'sup-b',
            supplierName: 'Metro Cash',
            available: true,
            unitPrice: 7200,
            availableStock: 10,
            minimumOrder: 5,
            leadTimeDays: 4,
            reliabilityScore: 70,
            deliveryCharge: 1000,
            unit: 'bag',
          },
        ],
      },
    ],
  });

  assert.equal(result.selections.length, 1);
  assert.equal(result.selections[0].recommendedSupplier.supplierUid, 'sup-a');
  assert.equal(result.selections[0].alternatives.length, 2);
  assert.ok(result.selections[0].selectionExplanation.includes('Rank #1'));
});
