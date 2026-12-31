const test = require('node:test');
const assert = require('node:assert/strict');
const {
  calculateReorderPoint,
  calculateTargetStock,
  checkReorderCondition,
  optimizeOrderQuantity,
  resolveEffectiveDailyDemand,
} = require('./reorderCalculator');

test('calculateReorderPoint computes (averageDailyDemand * leadTimeDays) + safetyStock', () => {
  const rop = calculateReorderPoint({
    averageDailyDemand: 4.5,
    leadTimeDays: 3,
    safetyStock: 5,
  });
  // 4.5 * 3 + 5 = 18.5 -> ceil = 19
  assert.equal(rop, 19);
});

test('calculateReorderPoint respects minStock floor when higher than formula ROP', () => {
  const rop = calculateReorderPoint({
    averageDailyDemand: 1,
    leadTimeDays: 2,
    safetyStock: 0,
    minStock: 10,
  });
  assert.equal(rop, 10);
});

test('resolveEffectiveDailyDemand follows priority: averageDailyDemand -> forecastDailyDemand -> fallbackDailyDemand -> 0', () => {
  assert.equal(resolveEffectiveDailyDemand({ averageDailyDemand: 5, forecastDailyDemand: 3, fallbackDailyDemand: 1 }), 5);
  assert.equal(resolveEffectiveDailyDemand({ forecastDailyDemand: 3, fallbackDailyDemand: 1 }), 3);
  assert.equal(resolveEffectiveDailyDemand({ fallbackDailyDemand: 1.5 }), 1.5);
  assert.equal(resolveEffectiveDailyDemand({}), 0);
});

test('checkReorderCondition accounts for incomingQuantity before triggering', () => {
  const above = checkReorderCondition({
    currentStock: 8,
    incomingQuantity: 10,
    reorderPoint: 15,
  });
  assert.equal(above.effectiveStock, 18);
  assert.equal(above.needsReplenishment, false);

  const atOrBelow = checkReorderCondition({
    currentStock: 5,
    incomingQuantity: 10,
    reorderPoint: 15,
  });
  assert.equal(atOrBelow.effectiveStock, 15);
  assert.equal(atOrBelow.needsReplenishment, true);
});

test('calculateTargetStock computes Forecast * (LeadTime + CoverageDays) + SafetyStock', () => {
  const target = calculateTargetStock({
    forecastDailyDemand: 5,
    leadTimeDays: 3,
    coverageDays: 7,
    safetyStock: 4,
  });
  // 5 * (3 + 7) + 4 = 54
  assert.equal(target, 54);
});

test('optimizeOrderQuantity enforces MOQ, package multiple, supplier stock, capacity, and budget', () => {
  const roundedRes = optimizeOrderQuantity({
    targetStock: 10,
    currentStock: 7,
    incomingQuantity: 0,
    orderMultiple: 5,
    supplierMoq: 1,
  });
  assert.equal(roundedRes.recommendedQuantity, 5);
  assert.ok(roundedRes.constraintsApplied.includes('unit_rounded'));

  const moqRes = optimizeOrderQuantity({
    targetStock: 10,
    currentStock: 7,
    incomingQuantity: 0,
    supplierMoq: 5,
    orderMultiple: 1,
  });
  assert.equal(moqRes.recommendedQuantity, 5);
  assert.ok(moqRes.constraintsApplied.includes('moq_adjusted'));

  const capRes = optimizeOrderQuantity({
    targetStock: 50,
    currentStock: 10,
    incomingQuantity: 5,
    maxStorageCapacity: 30,
    supplierMoq: 5,
  });
  // capacityRoom = 30 - 10 - 5 = 15
  assert.equal(capRes.recommendedQuantity, 15);
  assert.ok(capRes.constraintsApplied.includes('capacity_capped'));

  const infeasibleRes = optimizeOrderQuantity({
    targetStock: 20,
    currentStock: 2,
    supplierMoq: 10,
    supplierAvailableStock: 6,
  });
  assert.equal(infeasibleRes.feasible, false);
  assert.equal(infeasibleRes.infeasibilityReason, 'constrained_below_moq');
  assert.equal(infeasibleRes.recommendedQuantity, 0);
});
