const test = require('node:test');
const assert = require('node:assert/strict');
const { createReorderAgent } = require('./reorderAgent');

test('reorderAgent calculates target stock, respects incoming stock, and allocates budget', () => {
  const agent = createReorderAgent();
  const result = agent.run({
    shopBudget: 5000,
    incomingByProduct: new Map([['sugar', 5]]),
    items: [
      {
        inventoryId: 'shop-1_sugar',
        productId: 'sugar',
        productName: 'Sugar',
        unit: 'bag',
        currentStock: 10,
        forecastDailyDemand: 4,
        leadTimeDays: 2,
        coverageDays: 5,
        safetyStock: 2, // target = 4*(2+5)+2 = 30, rawNeed = 30-10-5 = 15
        supplierMoq: 5,
        supplierAvailableStock: 20,
        unitPrice: 200, // 15 * 200 = 3000 -> remaining budget = 2000
      },
      {
        inventoryId: 'shop-1_oil',
        productId: 'oil',
        productName: 'Oil',
        unit: 'bottle',
        currentStock: 2,
        forecastDailyDemand: 2,
        leadTimeDays: 2,
        coverageDays: 5,
        safetyStock: 2, // target = 2*7+2 = 16, rawNeed = 14
        supplierMoq: 2,
        supplierAvailableStock: 50,
        unitPrice: 500, // remaining budget 2000 -> max affordable = 4
      },
    ],
  });

  assert.equal(result.recommendations[0].recommendedQuantity, 15);
  assert.equal(result.recommendations[1].recommendedQuantity, 4);
  assert.ok(result.recommendations[1].constraintsApplied.includes('budget_capped'));
  assert.equal(result.remainingBudget, 0);
});
