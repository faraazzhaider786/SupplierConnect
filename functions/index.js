require('dotenv').config();

const cors = require('cors');
const express = require('express');
const admin = require('firebase-admin');
const { waitUntil } = require('@vercel/functions');
const { onRequest } = require('firebase-functions/v2/https');
const { onDocumentCreated } = require('firebase-functions/v2/firestore');
const { defineSecret } = require('firebase-functions/params');
const { FieldValue } = require('firebase-admin/firestore');
const { requireMember, requireShopOwner } = require('./middleware/requireShopOwner');
const { createRateLimit } = require('./middleware/rateLimit');
const { extractSales, findProductMatches } = require('./services/voiceSales');
const { createSalesService } = require('./services/sales');
const { createReplenishmentQueueService } = require('./services/replenishmentQueueService');
const { createReplenishmentOrchestrator } = require('./agents/replenishmentOrchestrator');
const { createAgentRouter } = require('./routes/agentRoutes');
const { createPurchaseRouter } = require('./routes/purchaseRoutes');
const { createOrderRouter, createWholesalerRouter } = require('./routes/orderRoutes');
const { createInventoryRouter } = require('./routes/inventoryRoutes');
const { HttpError } = require('./utils/httpError');

// Outside Google's servers (for example on Vercel) there are no built-in
// Firebase credentials, so they come from an environment variable.
if (!admin.apps.length) {
  const serviceAccount = process.env.FIREBASE_SERVICE_ACCOUNT;
  admin.initializeApp(
    serviceAccount
      ? { credential: admin.credential.cert(JSON.parse(serviceAccount)) }
      : undefined,
  );
}

const geminiApiKey = defineSecret('GEMINI_API_KEY');
const db = admin.firestore();
const app = express();
const limitAi = createRateLimit();
const confirmSale = createSalesService(db);
const evaluateAndEnqueueReplenishment = createReplenishmentQueueService(db);
const orchestrator = createReplenishmentOrchestrator(db);

app.disable('x-powered-by');
app.use(cors({ origin: true }));
app.use(express.json({ limit: '64kb' }));

// An encoded slash in an ID would point at a different database path.
app.use((req, res, next) =>
  /%2f/i.test(req.path) ? res.status(400).json({ error: 'The ID is not valid.' }) : next());

app.get('/health', (_req, res) => res.json({ status: 'ok' }));

app.post('/sales/voice/preview', requireShopOwner, limitAi, async (req, res) => {
  const transcript = req.body?.transcript;
  if (typeof transcript !== 'string' || !transcript.trim() || transcript.length > 2000) {
    return res.status(400).json({ error: 'Transcript must contain 1 to 2000 characters.' });
  }

  try {
    const inventorySnapshot = await db.collection('inventory')
      .where('ownerUid', '==', req.shopUid)
      .get();
    const products = inventorySnapshot.docs.map((doc) => {
      const data = doc.data();
      return {
        inventoryId: doc.id,
        productId: data.productId || (
          doc.id.startsWith(`${req.shopUid}_`)
            ? doc.id.slice(`${req.shopUid}_`.length)
            : doc.id
        ),
        name: data.name || data.productName || '',
        aliases: Array.isArray(data.aliases) ? data.aliases : [],
        quantity: Number.isSafeInteger(data.quantity) ? data.quantity : 0,
        retailPrice: Number.isFinite(data.retailPrice) && data.retailPrice > 0
          ? data.retailPrice
          : null,
      };
    }).filter((product) => product.name);

    const extracted = await extractSales(
      transcript,
      products.map((product) => product.name),
      { apiKey: process.env.GEMINI_API_KEY },
    );
    const items = extracted.map((item) => {
      const matches = findProductMatches(item.name, products);
      const match = matches.length === 1 ? matches[0] : null;
      return {
        spokenName: item.name,
        quantity: item.quantity,
        quantityNote: item.quantityNote,
        candidates: match
          ? []
          : matches.map((product) => ({ inventoryId: product.inventoryId, name: product.name })),
        matchedProductId: match?.productId || null,
        matchedProductName: match?.name || null,
        matchedInventoryId: match?.inventoryId || null,
        unitPrice: match?.retailPrice ?? null,
        enoughStock: match ? match.quantity >= item.quantity : false,
      };
    });
    return res.json({ items });
  } catch (error) {
    console.error('Voice sales preview failed:', error.message);
    return res.status(502).json({
      error: error.message.startsWith('GEMINI_API_KEY')
        ? 'The AI service is not set up on the server. Use New Sale for now.'
        : 'The AI service could not read this sale. Try again or use New Sale.',
    });
  }
});

async function handleSaleConfirmation(req, res, source) {
  try {
    const result = await confirmSale({
      shopUid: req.shopUid,
      saleId: req.body?.saleId,
      items: req.body?.items,
      source,
    });
    let replenishment = { enqueued: false, triggeredCount: 0 };
    if (!result.duplicate && Array.isArray(result.affectedProducts) && result.affectedProducts.length > 0) {
      try {
        const queueResult = await evaluateAndEnqueueReplenishment({
          shopUid: req.shopUid,
          saleId: result.saleId,
          affectedProducts: result.affectedProducts,
        });
        replenishment = {
          enqueued: Boolean(queueResult.enqueued),
          jobId: queueResult.jobId || null,
          triggeredCount: queueResult.triggeredProducts?.length || 0,
        };
        if (queueResult.enqueued && queueResult.jobId) {
          runJobHereIfNoTrigger(queueResult.jobId, req.shopUid);
        }
      } catch (queueError) {
        console.error('Replenishment condition check failed:', queueError.message);
      }
    }
    return res.json({
      ok: true,
      saleId: result.saleId,
      duplicate: result.duplicate,
      total: result.total,
      replenishment,
    });
  } catch (error) {
    console.error('Sale confirmation failed:', error.message);
    if (error instanceof HttpError) {
      return res.status(error.status).json({ error: error.message });
    }
    const conflict = error.message.startsWith('Not enough stock') ||
      error.message.includes('was not found') ||
      error.message.includes('already been used');
    const invalid = /Choose between|Each item|combined item|Sale prices|Sale price|Sale total|Sale source|Sale ID|Sale unit|Package size|Unit mismatch|Package size mismatch|multiple units|multiple package|valid shop|Sales statistics/i.test(error.message);
    const status = conflict ? 409 : invalid ? 400 : 500;
    return res.status(status).json({ error: error.message || 'Could not confirm the sale.' });
  }
}

app.post('/sales/confirm', requireShopOwner, async (req, res) =>
  handleSaleConfirmation(req, res, req.body?.source),
);

app.post('/sales/voice/confirm', requireShopOwner, async (req, res) =>
  handleSaleConfirmation(req, res, 'voice'),
);

app.use('/agent', createAgentRouter(db, { orchestrator, requireShopOwner, limitAi }));
app.use('/purchases', createPurchaseRouter(db, { requireShopOwner }));
app.use('/orders', createOrderRouter(db, { requireMember, requireShopOwner }));
app.use('/wholesalers', createWholesalerRouter(db, { requireShopOwner }));
app.use('/inventory', createInventoryRouter(db, { requireShopOwner }));

app.use((error, _req, res, _next) => {
  console.error('API request failed:', error.message);
  const status = error.status >= 400 && error.status < 500 ? error.status : 500;
  return res.status(status).json({ error: 'The request could not be completed.' });
});

exports.api = onRequest({
  secrets: [geminiApiKey],
  cors: true,
}, app);

async function processReplenishmentJob(jobId, shopUid, triggerType = 'sale_confirmed') {
  if (!jobId || !shopUid) return;
  const jobRef = db.collection('replenishmentJobs').doc(jobId);

  const claimed = await db.runTransaction(async (transaction) => {
    const currentSnap = await transaction.get(jobRef);
    const current = currentSnap.data() || {};
    if (current.status !== 'queued') {
      return false;
    }
    transaction.update(jobRef, {
      status: 'processing',
      startedAt: FieldValue.serverTimestamp(),
      updatedAt: FieldValue.serverTimestamp(),
    });
    return true;
  });

  if (!claimed) return;

  try {
    const result = await orchestrator({
      shopUid,
      trigger: triggerType,
      jobId,
      apiKey: process.env.GEMINI_API_KEY,
    });
    await jobRef.update({
      status: 'completed',
      runId: result.runId,
      proposalId: result.proposal?.proposalId || null,
      completedAt: FieldValue.serverTimestamp(),
      updatedAt: FieldValue.serverTimestamp(),
    });
  } catch (error) {
    console.error(`Replenishment job ${jobId} failed:`, error.message);
    await jobRef.update({
      status: 'failed',
      error: error.message || 'Replenishment workflow failed.',
      updatedAt: FieldValue.serverTimestamp(),
    });
  }
}

// On Firebase, onReplenishmentJobCreated picks the job up. Vercel and the
// functions-only emulator have no Firestore trigger, so the API runs it itself.
function runJobHereIfNoTrigger(jobId, shopUid) {
  const onVercel = Boolean(process.env.VERCEL);
  const localWithoutTrigger = process.env.FUNCTIONS_EMULATOR === 'true' &&
    !process.env.FIRESTORE_EMULATOR_HOST;
  if (!onVercel && !localWithoutTrigger) return;

  const work = processReplenishmentJob(jobId, shopUid, 'sale_confirmed')
    .catch((err) => {
      console.error(`Replenishment job ${jobId} failed:`, err.message);
    });
  // Keeps the Vercel function alive after the response has been sent.
  if (onVercel) waitUntil(work);
}

exports.onReplenishmentJobCreated = onDocumentCreated(
  {
    document: 'replenishmentJobs/{jobId}',
    secrets: [geminiApiKey],
  },
  async (event) => {
    const snapshot = event.data;
    if (!snapshot) return;
    const jobData = snapshot.data() || {};
    await processReplenishmentJob(
      snapshot.id,
      jobData.shopUid,
      jobData.triggerType || 'sale_confirmed',
    );
  },
);

exports.app = app;
