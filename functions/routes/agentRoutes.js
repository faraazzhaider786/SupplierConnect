const express = require('express');
const { createProposalService } = require('../services/proposalService');
const { answerProposalQuestion } = require('../services/proposalExplanationService');
const { createPurchasingAgent } = require('../agents/purchasingAgent');

function createAgentRouter(db, { orchestrator, requireShopOwner, limitAi = (_req, _res, next) => next() }) {
  const router = express.Router();
  const proposalService = createProposalService(db);
  const purchasingAgent = createPurchasingAgent(db);

  router.use(requireShopOwner);

  router.post('/replenishment/run', limitAi, async (req, res) => {
    try {
      const result = await orchestrator({
        shopUid: req.shopUid,
        trigger: 'manual_run',
      });
      return res.json({ ok: true, ...result });
    } catch (error) {
      console.error('Manual replenishment run failed:', error.message);
      return res.status(500).json({ error: error.message || 'Replenishment run failed.' });
    }
  });

  router.get('/proposals', async (req, res) => {
    try {
      const proposals = await proposalService.getProposalsForShop(req.shopUid);
      return res.json({ proposals });
    } catch (error) {
      return res.status(500).json({ error: error.message || 'Could not load proposals.' });
    }
  });

  router.get('/proposals/:id', async (req, res) => {
    try {
      const proposal = await proposalService.getProposalById(req.shopUid, req.params.id);
      if (!proposal) {
        return res.status(404).json({ error: 'Proposal not found.' });
      }
      return res.json({ proposal });
    } catch (error) {
      return res.status(500).json({ error: error.message || 'Could not load proposal.' });
    }
  });

  router.patch('/proposals/:id', async (req, res) => {
    try {
      const proposal = await proposalService.updateProposalItems({
        shopUid: req.shopUid,
        proposalId: req.params.id,
        updates: req.body?.updates,
      });
      return res.json({ ok: true, proposal });
    } catch (error) {
      const status = error.message.includes('not found')
        ? 404
        : /Only a pending|Provide at least|Invalid quantity|not eligible/i.test(error.message)
          ? 400
          : 500;
      return res.status(status).json({ error: error.message || 'Could not update proposal.' });
    }
  });

  router.post('/proposals/:id/approve', async (req, res) => {
    try {
      const version = req.body?.version;
      if (!Number.isSafeInteger(version) || version < 1) {
        return res.status(400).json({ error: 'Exact proposal version is required to approve.' });
      }
      const result = await purchasingAgent.approveAndExecute({
        shopUid: req.shopUid,
        proposalId: req.params.id,
        expectedVersion: version,
      });
      return res.json({ ok: true, ...result });
    } catch (error) {
      const msg = error.message || '';
      const status = msg.includes('not found')
        ? 404
        : msg.includes('do not own')
          ? 403
          : /version mismatch|price changed|Insufficient supplier stock|cannot be approved|no longer available|expired|below supplier MOQ/i.test(msg)
            ? 409
            : 400;
      return res.status(status).json({ error: msg || 'Could not approve proposal.' });
    }
  });

  router.post('/proposals/:id/reject', async (req, res) => {
    try {
      const result = await proposalService.rejectProposal({
        shopUid: req.shopUid,
        proposalId: req.params.id,
        reason: req.body?.reason,
      });
      return res.json({ ok: true, ...result });
    } catch (error) {
      const status = error.message.includes('not found')
        ? 404
        : error.message.includes('Only a pending')
          ? 400
          : 500;
      return res.status(status).json({ error: error.message || 'Could not reject proposal.' });
    }
  });

  router.post('/proposals/:id/ask', limitAi, async (req, res) => {
    if (typeof req.body?.question === 'string' && req.body.question.length > 500) {
      return res.status(400).json({ error: 'A question can have up to 500 characters.' });
    }
    try {
      const proposal = await proposalService.getProposalById(req.shopUid, req.params.id);
      if (!proposal) {
        return res.status(404).json({ error: 'Proposal not found.' });
      }
      const answer = await answerProposalQuestion({
        proposal,
        question: req.body?.question,
      });
      return res.json({ answer });
    } catch (error) {
      if (error.message.includes('non-empty question')) {
        return res.status(400).json({ error: error.message });
      }
      console.error('Proposal question failed:', error.message);
      return res.status(502).json({ error: 'The AI service could not answer. Try again.' });
    }
  });

  return router;
}

module.exports = { createAgentRouter };
