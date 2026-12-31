const {
  calculateReorderPoint,
  calculateTargetStock,
  optimizeOrderQuantity,
  resolveEffectiveDailyDemand,
} = require('../utils/reorderCalculator');

function createReorderAgent() {
  return {
    name: 'ReorderAgent',
    run({
      items = [],
      incomingByProduct = new Map(),
      shopBudget = null,
    } = {}) {
      let remainingBudget =
        typeof shopBudget === 'number' && Number.isFinite(shopBudget) && shopBudget >= 0
          ? shopBudget
          : null;

      const recommendations = items.map((item) => {
        const forecastDailyDemand =
          typeof item.forecastDailyDemand === 'number' && Number.isFinite(item.forecastDailyDemand)
            ? item.forecastDailyDemand
            : resolveEffectiveDailyDemand(item);
        const leadTimeDays =
          typeof item.leadTimeDays === 'number' && Number.isFinite(item.leadTimeDays)
            ? item.leadTimeDays
            : 2;
        const coverageDays =
          typeof item.coverageDays === 'number' && Number.isFinite(item.coverageDays)
            ? item.coverageDays
            : 7;
        const safetyStock =
          typeof item.safetyStock === 'number' && Number.isFinite(item.safetyStock)
            ? item.safetyStock
            : 0;
        const minStock =
          typeof item.minStock === 'number' && Number.isFinite(item.minStock)
            ? item.minStock
            : 0;

        const reorderPoint = calculateReorderPoint({
          averageDailyDemand: forecastDailyDemand,
          leadTimeDays,
          safetyStock,
          minStock,
        });
        const targetStock = calculateTargetStock({
          forecastDailyDemand,
          leadTimeDays,
          coverageDays,
          safetyStock,
          minStock,
        });

        const currentStock =
          typeof item.currentStock === 'number'
            ? item.currentStock
            : typeof item.quantity === 'number'
              ? item.quantity
              : 0;
        const incomingQuantity = incomingByProduct.get(item.productId) || item.incomingQuantity || 0;

        const optimization = optimizeOrderQuantity({
          targetStock,
          currentStock,
          incomingQuantity,
          orderMultiple: item.orderMultiple || 1,
          supplierMoq: item.supplierMoq || 1,
          supplierAvailableStock:
            item.supplierAvailableStock != null ? item.supplierAvailableStock : Infinity,
          maxStorageCapacity: item.maxStorageCapacity ?? null,
          unitPrice: item.unitPrice ?? null,
          remainingBudget,
        });

        if (
          remainingBudget != null &&
          typeof item.unitPrice === 'number' &&
          item.unitPrice > 0 &&
          optimization.recommendedQuantity > 0
        ) {
          remainingBudget = Math.max(
            0,
            remainingBudget - optimization.recommendedQuantity * item.unitPrice,
          );
        }

        return {
          inventoryId: item.inventoryId || item.id,
          productId: item.productId,
          productName: item.productName || item.name || item.productId,
          unit: item.unit || 'unit',
          forecastDailyDemand,
          reorderPoint,
          ...optimization,
        };
      });

      return {
        agent: 'ReorderAgent',
        recommendations,
        remainingBudget,
      };
    },
  };
}

module.exports = { createReorderAgent };
