const { FieldValue } = require('firebase-admin/firestore');
const {
  calculateReorderPoint,
  checkReorderCondition,
  resolveEffectiveDailyDemand,
} = require('../utils/reorderCalculator');
const { INCOMING_STATUSES } = require('../utils/orderStatus');
const {
  buildDailyDemandSeries,
  computeWeightedMovingAverage,
} = require('../utils/demandCalculator');
const { loadRecentSales } = require('./salesHistoryService');
const { addNotification } = require('./notificationService');

const STALE_JOB_MS = 10 * 60 * 1000;

// Latest demand from confirmed sales. The saved forecast or the owner's
// estimate is used only when the product has no recent sales.
function resolveLatestDailyDemand(item, salesDocs, now) {
  const inventory = item.inventoryData || {};
  const forecast = computeWeightedMovingAverage({
    dailySeries: buildDailyDemandSeries({
      salesDocs,
      inventoryId: item.inventoryId,
      productId: item.productId,
      startDate: inventory.createdAt || null,
      now,
    }),
    fallbackDailyDemand: inventory.fallbackDailyDemand,
  });
  return forecast.activeSalesDays > 0
    ? forecast.forecastDailyDemand
    : resolveEffectiveDailyDemand(inventory);
}

async function getIncomingQuantitiesForShop(db, shopUid, productIds) {
  const incomingByProduct = new Map();
  if (!Array.isArray(productIds) || productIds.length === 0) {
    return incomingByProduct;
  }

  const targetIds = new Set(productIds.filter(Boolean));
  if (targetIds.size === 0) return incomingByProduct;

  const snapshot = await db
    .collection('orders')
    .where('buyerUid', '==', shopUid)
    .where('status', 'in', [...INCOMING_STATUSES])
    .get();

  for (const doc of snapshot.docs) {
    const order = doc.data() || {};
    const items = Array.isArray(order.items) ? order.items : [];
    for (const item of items) {
      // The shop's own product ID can differ from the wholesaler's.
      const productId = item?.inventoryProductId || item?.productId || null;
      if (!productId || !targetIds.has(productId)) continue;
      const ordered = Number.isFinite(item.quantity) ? item.quantity : 0;
      const received = Number.isFinite(item.receivedQuantity) ? item.receivedQuantity : 0;
      const remaining = Math.max(0, ordered - received);
      if (remaining > 0) {
        incomingByProduct.set(
          productId,
          (incomingByProduct.get(productId) || 0) + remaining,
        );
      }
    }
  }

  return incomingByProduct;
}

function createReplenishmentQueueService(db) {
  return async function evaluateAndEnqueueReplenishment({
    shopUid,
    saleId,
    affectedProducts,
  }) {
    if (!shopUid || !saleId || !Array.isArray(affectedProducts) || affectedProducts.length === 0) {
      return { enqueued: false, duplicate: false, triggeredProducts: [], evaluations: [] };
    }

    const incomingByProduct = await getIncomingQuantitiesForShop(
      db,
      shopUid,
      affectedProducts.map((item) => item.productId),
    );

    const now = new Date();
    const salesDocs = await loadRecentSales(db, shopUid, { now });

    const evaluations = affectedProducts.map((item) => {
      const inv = item.inventoryData || {};
      const averageDailyDemand = resolveLatestDailyDemand(item, salesDocs, now);
      const leadTimeDays =
        typeof inv.leadTimeDays === 'number' && Number.isFinite(inv.leadTimeDays) && inv.leadTimeDays >= 0
          ? inv.leadTimeDays
          : 2;
      const safetyStock =
        typeof inv.safetyStock === 'number' && Number.isFinite(inv.safetyStock) && inv.safetyStock >= 0
          ? inv.safetyStock
          : 0;
      const minStock =
        typeof inv.minStock === 'number' && Number.isFinite(inv.minStock) && inv.minStock >= 0
          ? inv.minStock
          : 0;

      const reorderPoint = calculateReorderPoint({
        averageDailyDemand,
        leadTimeDays,
        safetyStock,
        minStock,
      });
      const incomingQuantity = incomingByProduct.get(item.productId) || 0;
      const condition = checkReorderCondition({
        currentStock: item.currentStock,
        incomingQuantity,
        reorderPoint,
      });

      return {
        inventoryId: item.inventoryId,
        productId: item.productId,
        productName: item.productName,
        unit: item.unit,
        averageDailyDemand,
        leadTimeDays,
        safetyStock,
        ...condition,
      };
    });

    const triggeredProducts = evaluations.filter((entry) => entry.needsReplenishment);
    if (triggeredProducts.length === 0) {
      return {
        enqueued: false,
        duplicate: false,
        triggeredProducts: [],
        evaluations,
      };
    }

    const dedupeKey = `${shopUid}_${saleId}`;
    const saleJobRef = db.collection('replenishmentJobs').doc(dedupeKey);

    const queueResult = await db.runTransaction(async (transaction) => {
      const existingSaleJob = await transaction.get(saleJobRef);
      if (existingSaleJob.exists) {
        return { enqueued: false, duplicate: true, jobId: saleJobRef.id };
      }

      const queuedQuery = db
        .collection('replenishmentJobs')
        .where('shopUid', '==', shopUid)
        .where('status', '==', 'queued')
        .limit(1);
      const queuedSnap = await transaction.get(queuedQuery);

      const timestamp = FieldValue.serverTimestamp();
      const queuedCreatedAt = queuedSnap.empty
        ? null
        : queuedSnap.docs[0].data()?.createdAt;
      const isStale =
        typeof queuedCreatedAt?.toMillis === 'function' &&
        now.getTime() - queuedCreatedAt.toMillis() > STALE_JOB_MS;
      if (isStale) {
        // Its trigger was missed. Close it so it cannot swallow new sales.
        transaction.update(queuedSnap.docs[0].ref, {
          status: 'failed',
          error: 'The job was not picked up in time.',
          updatedAt: timestamp,
        });
      }
      if (!queuedSnap.empty && !isStale) {
        const existingDoc = queuedSnap.docs[0];
        const existingData = existingDoc.data() || {};
        const processedSales = Array.isArray(existingData.processedSaleIds)
          ? existingData.processedSaleIds
          : [];
        if (processedSales.includes(saleId)) {
          return { enqueued: false, duplicate: true, jobId: existingDoc.id };
        }

        const mergedByInventory = new Map();
        for (const existingItem of Array.isArray(existingData.triggeredProducts)
          ? existingData.triggeredProducts
          : []) {
          if (existingItem?.inventoryId) {
            mergedByInventory.set(existingItem.inventoryId, existingItem);
          }
        }
        for (const newItem of triggeredProducts) {
          mergedByInventory.set(newItem.inventoryId, newItem);
        }

        transaction.update(existingDoc.ref, {
          triggeredProducts: [...mergedByInventory.values()],
          processedSaleIds: [...processedSales, saleId],
          updatedAt: timestamp,
        });
        return { enqueued: true, duplicate: false, merged: true, jobId: existingDoc.id };
      }

      transaction.create(saleJobRef, {
        shopUid,
        idempotencyKey: dedupeKey,
        triggerType: 'sale_confirmed',
        triggerSaleId: saleId,
        processedSaleIds: [saleId],
        triggeredProducts,
        status: 'queued',
        createdAt: timestamp,
        updatedAt: timestamp,
      });
      addNotification(db, transaction, {
        recipientUid: shopUid,
        type: 'low_stock',
        title: 'Low stock',
        body: `${triggeredProducts.map((item) => item.productName).join(', ')} reached the reorder point.`,
      });

      return { enqueued: true, duplicate: false, merged: false, jobId: saleJobRef.id };
    });

    return {
      ...queueResult,
      triggeredProducts,
      evaluations,
    };
  };
}

module.exports = {
  createReplenishmentQueueService,
  getIncomingQuantitiesForShop,
};
