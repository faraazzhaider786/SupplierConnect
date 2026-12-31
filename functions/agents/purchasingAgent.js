const { createPurchaseOrderService } = require('../services/purchaseOrderService');

function createPurchasingAgent(db, options = {}) {
  const poService = createPurchaseOrderService(db, options);

  return {
    name: 'PurchasingAgent',
    approveAndExecute(params) {
      return poService.approveAndExecuteProposal(params);
    },
    confirmDelivery(params) {
      return poService.confirmOrderDelivery(params);
    },
  };
}

module.exports = { createPurchasingAgent };
