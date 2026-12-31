const express = require('express');
const { createPurchaseOrderService } = require('../services/purchaseOrderService');
const { sendError } = require('../utils/httpError');

function createPurchaseRouter(db, { requireShopOwner }) {
  const router = express.Router();
  const poService = createPurchaseOrderService(db);

  router.use(requireShopOwner);

  router.get('/orders', async (req, res) => {
    try {
      const orders = await poService.getOrdersForShop(req.shopUid);
      return res.json({ orders });
    } catch (error) {
      return res.status(500).json({ error: error.message || 'Could not load purchase orders.' });
    }
  });

  router.get('/orders/:id', async (req, res) => {
    try {
      const order = await poService.getOrderById(req.shopUid, req.params.id);
      if (!order) {
        return res.status(404).json({ error: 'Purchase order not found.' });
      }
      return res.json({ order });
    } catch (error) {
      return res.status(500).json({ error: error.message || 'Could not load purchase order.' });
    }
  });

  router.post('/orders/:id/receive', async (req, res) => {
    try {
      const result = await poService.confirmOrderDelivery({
        shopUid: req.shopUid,
        orderId: req.params.id,
        receivedItems: req.body?.items,
        closeOrder: req.body?.closeOrder === true,
        requestId: req.body?.requestId ?? null,
      });
      return res.json({ ok: true, ...result });
    } catch (error) {
      return sendError(res, error, 'Could not confirm the received stock.');
    }
  });

  return router;
}

module.exports = { createPurchaseRouter };
