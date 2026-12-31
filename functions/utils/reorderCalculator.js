function nonNegativeNumber(value, fallback = 0) {
  return typeof value === 'number' && Number.isFinite(value) && value >= 0
    ? value
    : fallback;
}

function resolveEffectiveDailyDemand(inventory = {}) {
  if (
    typeof inventory.averageDailyDemand === 'number' &&
    Number.isFinite(inventory.averageDailyDemand) &&
    inventory.averageDailyDemand >= 0
  ) {
    return inventory.averageDailyDemand;
  }
  if (
    typeof inventory.forecastDailyDemand === 'number' &&
    Number.isFinite(inventory.forecastDailyDemand) &&
    inventory.forecastDailyDemand >= 0
  ) {
    return inventory.forecastDailyDemand;
  }
  if (
    typeof inventory.fallbackDailyDemand === 'number' &&
    Number.isFinite(inventory.fallbackDailyDemand) &&
    inventory.fallbackDailyDemand >= 0
  ) {
    return inventory.fallbackDailyDemand;
  }
  return 0;
}

function calculateReorderPoint({
  averageDailyDemand = 0,
  leadTimeDays = 2,
  safetyStock = 0,
  minStock = 0,
} = {}) {
  const demand = nonNegativeNumber(averageDailyDemand, 0);
  const leadTime = nonNegativeNumber(leadTimeDays, 2);
  const safety = nonNegativeNumber(safetyStock, 0);
  const minimum = nonNegativeNumber(minStock, 0);

  const formulaRop = Math.ceil(demand * leadTime + safety);
  return Math.max(formulaRop, Math.ceil(minimum));
}

function checkReorderCondition({
  currentStock = 0,
  incomingQuantity = 0,
  reorderPoint = 0,
} = {}) {
  const stock = nonNegativeNumber(currentStock, 0);
  const incoming = nonNegativeNumber(incomingQuantity, 0);
  const rop = nonNegativeNumber(reorderPoint, 0);
  const effectiveStock = stock + incoming;

  return {
    currentStock: stock,
    incomingQuantity: incoming,
    effectiveStock,
    reorderPoint: rop,
    needsReplenishment: effectiveStock <= rop,
  };
}

function calculateTargetStock({
  forecastDailyDemand = 0,
  leadTimeDays = 2,
  coverageDays = 7,
  safetyStock = 0,
  minStock = 0,
} = {}) {
  const demand = nonNegativeNumber(forecastDailyDemand, 0);
  const leadTime = nonNegativeNumber(leadTimeDays, 2);
  const coverage = nonNegativeNumber(coverageDays, 7);
  const safety = nonNegativeNumber(safetyStock, 0);
  const minimum = nonNegativeNumber(minStock, 0);

  const formulaTarget = Math.ceil(demand * (leadTime + coverage) + safety);
  return Math.max(formulaTarget, Math.ceil(minimum));
}

function optimizeOrderQuantity({
  targetStock = 0,
  currentStock = 0,
  incomingQuantity = 0,
  orderMultiple = 1,
  supplierMoq = 1,
  supplierAvailableStock = Infinity,
  maxStorageCapacity = null,
  unitPrice = null,
  remainingBudget = null,
} = {}) {
  const target = nonNegativeNumber(targetStock, 0);
  const stock = nonNegativeNumber(currentStock, 0);
  const incoming = nonNegativeNumber(incomingQuantity, 0);
  const multiple =
    typeof orderMultiple === 'number' && Number.isFinite(orderMultiple) && orderMultiple > 1
      ? Math.floor(orderMultiple)
      : 1;
  const moq =
    typeof supplierMoq === 'number' && Number.isFinite(supplierMoq) && supplierMoq >= 1
      ? Math.ceil(supplierMoq)
      : 1;

  const rawNeed = Math.max(0, target - stock - incoming);
  if (rawNeed <= 0) {
    return {
      recommendedQuantity: 0,
      rawNeed: 0,
      targetStock: target,
      currentStock: stock,
      incomingQuantity: incoming,
      constraintsApplied: [],
      feasible: true,
      infeasibilityReason: null,
    };
  }

  const constraintsApplied = [];
  let qty = Math.ceil(rawNeed / multiple) * multiple;
  if (qty !== rawNeed) {
    constraintsApplied.push('unit_rounded');
  }

  if (qty < moq) {
    qty = Math.ceil(moq / multiple) * multiple;
    constraintsApplied.push('moq_adjusted');
  }

  if (
    typeof maxStorageCapacity === 'number' &&
    Number.isFinite(maxStorageCapacity) &&
    maxStorageCapacity >= 0
  ) {
    const capacityRoom = Math.max(0, Math.floor(maxStorageCapacity - stock - incoming));
    if (qty > capacityRoom) {
      qty = Math.floor(capacityRoom / multiple) * multiple;
      constraintsApplied.push('capacity_capped');
    }
  }

  if (
    typeof supplierAvailableStock === 'number' &&
    Number.isFinite(supplierAvailableStock) &&
    supplierAvailableStock >= 0
  ) {
    const available = Math.floor(supplierAvailableStock);
    if (qty > available) {
      qty = Math.floor(available / multiple) * multiple;
      constraintsApplied.push('supplier_stock_capped');
    }
  }

  if (
    typeof remainingBudget === 'number' &&
    Number.isFinite(remainingBudget) &&
    remainingBudget >= 0 &&
    typeof unitPrice === 'number' &&
    Number.isFinite(unitPrice) &&
    unitPrice > 0
  ) {
    const affordable = Math.floor(remainingBudget / unitPrice);
    if (qty > affordable) {
      qty = Math.floor(affordable / multiple) * multiple;
      constraintsApplied.push('budget_capped');
    }
  }

  let feasible = true;
  let infeasibilityReason = null;
  if (qty <= 0) {
    feasible = false;
    infeasibilityReason = constraintsApplied.includes('capacity_capped')
      ? 'no_storage_capacity'
      : constraintsApplied.includes('supplier_stock_capped')
        ? 'no_supplier_stock'
        : constraintsApplied.includes('budget_capped')
          ? 'insufficient_budget'
          : 'zero_quantity';
  } else if (qty < moq) {
    feasible = false;
    infeasibilityReason = 'constrained_below_moq';
    qty = 0;
  }

  return {
    recommendedQuantity: qty,
    rawNeed,
    targetStock: target,
    currentStock: stock,
    incomingQuantity: incoming,
    constraintsApplied,
    feasible,
    infeasibilityReason,
  };
}

module.exports = {
  calculateReorderPoint,
  calculateTargetStock,
  checkReorderCondition,
  optimizeOrderQuantity,
  resolveEffectiveDailyDemand,
};
