const express = require('express');
const { createOrderService, deliveryChargeOf } = require('../services/orderService');
const { HttpError, sendError } = require('../utils/httpError');

function createOrderRouter(db, { requireMember, requireShopOwner }) {
  const router = express.Router();
  const orders = createOrderService(db);

  router.post('/', requireShopOwner, async (req, res) => {
    try {
      const result = await orders.placeOrder({ ...req.body, shopUid: req.shopUid });
      return res.json({ ok: true, ...result });
    } catch (error) {
      return sendError(res, error, 'Could not place the order.');
    }
  });

  router.post('/:id/status', requireMember, async (req, res) => {
    try {
      const result = await orders.changeStatus({
        uid: req.uid,
        orderId: req.params.id,
        status: req.body?.status,
      });
      return res.json({ ok: true, ...result });
    } catch (error) {
      return sendError(res, error, 'Could not update the order.');
    }
  });

  return router;
}

// Business details a shop needs before ordering. Email is never included.
function createWholesalerRouter(db, { requireShopOwner }) {
  const router = express.Router();
  router.get('/:uid', requireShopOwner, async (req, res) => {
    try {
      const snapshot = await db.collection('users').doc(req.params.uid).get();
      const profile = snapshot.exists ? snapshot.data() : null;
      if (profile?.role !== 'Wholesaler') throw new HttpError(404, 'Wholesaler not found.');
      return res.json({
        wholesaler: {
          uid: req.params.uid,
          businessName: profile.businessName || profile.name || 'Wholesaler',
          ownerName: profile.name || '',
          businessType: profile.businessType || '',
          phoneNumber: profile.phoneNumber || '',
          address: profile.address || {},
          deliveryCharge: deliveryChargeOf(profile),
        },
      });
    } catch (error) {
      return sendError(res, error, 'Could not load the wholesaler.');
    }
  });
  return router;
}

module.exports = { createOrderRouter, createWholesalerRouter };
