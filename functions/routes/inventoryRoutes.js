const express = require('express');
const { createInventoryService } = require('../services/inventoryService');
const { sendError } = require('../utils/httpError');

function createInventoryRouter(db, { requireShopOwner }) {
  const router = express.Router();
  const inventory = createInventoryService(db);
  router.use(requireShopOwner);

  router.post('/', async (req, res) => {
    try {
      const result = await inventory.addProduct({ ...req.body, shopUid: req.shopUid });
      return res.json({ ok: true, ...result });
    } catch (error) {
      return sendError(res, error, 'Could not add the product.');
    }
  });

  router.post('/:id/adjust', async (req, res) => {
    try {
      const result = await inventory.adjustStock({
        ...req.body,
        shopUid: req.shopUid,
        inventoryId: req.params.id,
      });
      return res.json({ ok: true, ...result });
    } catch (error) {
      return sendError(res, error, 'Could not adjust the stock.');
    }
  });

  router.patch('/:id', async (req, res) => {
    try {
      const result = await inventory.updateSettings({
        shopUid: req.shopUid,
        inventoryId: req.params.id,
        settings: req.body,
      });
      return res.json({ ok: true, ...result });
    } catch (error) {
      return sendError(res, error, 'Could not update the product.');
    }
  });

  return router;
}

module.exports = { createInventoryRouter };
