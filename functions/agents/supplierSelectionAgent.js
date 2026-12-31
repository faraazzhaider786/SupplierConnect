const { createSupplierService } = require('../services/supplierService');
const {
  filterEligibleSuppliers,
  scoreEligibleSuppliers,
} = require('../utils/supplierScoring');

function createSupplierSelectionAgent(db) {
  const getCandidates = createSupplierService(db);

  return {
    name: 'SupplierSelectionAgent',
    async run({
      items = [],
      shopCity = null,
      weights,
    } = {}) {
      const selections = [];
      const cache = {};

      for (const item of items) {
        const candidates = Array.isArray(item.candidates)
          ? item.candidates
          : await getCandidates({
              productId: item.productId,
              productName: item.productName,
              unit: item.unit,
            }, cache);

        const requiredQuantity = Math.max(1, item.recommendedQuantity || item.quantity || 1);
        const { eligible, excluded } = filterEligibleSuppliers({
          candidates,
          requiredQuantity,
          productUnit: item.unit,
          shopCity,
        });
        const ranked = scoreEligibleSuppliers({
          eligible,
          requiredQuantity,
          weights,
        });

        selections.push({
          inventoryId: item.inventoryId,
          productId: item.productId,
          productName: item.productName,
          unit: item.unit,
          recommendedSupplier: ranked[0] || null,
          alternatives: ranked,
          excludedSuppliers: excluded,
          selectionExplanation: ranked[0]
            ? ranked[0].selectionExplanation
            : 'No eligible wholesaler found for this product.',
        });
      }

      return {
        agent: 'SupplierSelectionAgent',
        selections,
      };
    },
  };
}

module.exports = { createSupplierSelectionAgent };
