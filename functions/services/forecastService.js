const { FieldValue } = require('firebase-admin/firestore');
const { loadRecentSales } = require('./salesHistoryService');
const {
  DAY_MS,
  buildDailyDemandSeries,
  computeWeightedMovingAverage,
  toDateKey,
} = require('../utils/demandCalculator');

function toMillis(value) {
  if (!value) return null;
  const date = typeof value.toDate === 'function' ? value.toDate() : new Date(value);
  return Number.isNaN(date.getTime()) ? null : date.getTime();
}

// Every day from the moment stock reached zero until new stock arrived.
function extractStockoutDatesByInventory(ledgerDocs = [], now = new Date()) {
  const entriesByInventory = new Map();
  for (const entry of ledgerDocs) {
    const time = toMillis(entry.createdAt);
    if (!entry.inventoryId || time == null) continue;
    if (!entriesByInventory.has(entry.inventoryId)) entriesByInventory.set(entry.inventoryId, []);
    entriesByInventory.get(entry.inventoryId).push({ time, entry });
  }

  const byInventory = new Map();
  for (const [inventoryId, entries] of entriesByInventory) {
    entries.sort((left, right) => left.time - right.time);
    const dates = new Set();
    let emptySince = null;
    const closePeriod = (end, includeLastDay) => {
      const lastKey = toDateKey(new Date(end));
      for (let time = emptySince; ; time += DAY_MS) {
        const key = toDateKey(new Date(time));
        if (key > lastKey || (key === lastKey && !includeLastDay)) break;
        dates.add(key);
      }
      emptySince = null;
    };
    for (const { time, entry } of entries) {
      if (entry.stockAfter === 0) {
        if (emptySince == null) emptySince = time;
      } else if (emptySince != null && (entry.stockAfter > 0 || entry.quantity > 0)) {
        closePeriod(time, false);
      }
    }
    if (emptySince != null) closePeriod(now.getTime(), true);
    if (dates.size > 0) byInventory.set(inventoryId, dates);
  }
  return byInventory;
}

function firstMovementByInventory(ledgerDocs = []) {
  const first = new Map();
  for (const entry of ledgerDocs) {
    const time = toMillis(entry.createdAt);
    if (!entry.inventoryId || time == null) continue;
    if (!first.has(entry.inventoryId) || time < first.get(entry.inventoryId)) {
      first.set(entry.inventoryId, time);
    }
  }
  return first;
}

function createForecastService(db) {
  return async function generateForecastsForShop({
    shopUid,
    inventoryItems = [],
    windowDays = 21,
    weights,
    now = new Date(),
  }) {
    if (!shopUid || !Array.isArray(inventoryItems) || inventoryItems.length === 0) {
      return [];
    }

    const [salesDocs, ledgerSnap] = await Promise.all([
      loadRecentSales(db, shopUid, { days: windowDays, now }),
      db.collection('inventory_ledger').where('ownerUid', '==', shopUid).get(),
    ]);

    const ledgerDocs = ledgerSnap.docs.map((doc) => doc.data() || {});
    const stockoutsByInventory = extractStockoutDatesByInventory(ledgerDocs, now);
    const firstMovements = firstMovementByInventory(ledgerDocs);

    const results = [];
    const batch = db.batch();
    const generatedAt = FieldValue.serverTimestamp();

    for (const item of inventoryItems) {
      const inventoryId = item.inventoryId || item.id;
      const productId = item.productId;
      const stockoutDates = stockoutsByInventory.get(inventoryId) || new Set();

      const dailySeries = buildDailyDemandSeries({
        salesDocs,
        stockoutDates,
        inventoryId,
        productId,
        windowDays,
        startDate: item.createdAt || firstMovements.get(inventoryId) || null,
        now,
      });

      const fallbackDailyDemand =
        typeof item.fallbackDailyDemand === 'number' &&
        Number.isFinite(item.fallbackDailyDemand) &&
        item.fallbackDailyDemand >= 0
          ? item.fallbackDailyDemand
          : 0;

      const forecast = computeWeightedMovingAverage({
        dailySeries,
        weights,
        fallbackDailyDemand,
      });

      const record = {
        shopUid,
        inventoryId,
        productId,
        productName: item.productName || item.name || productId,
        ...forecast,
        generatedAt,
      };

      const forecastRef = db.collection('productForecasts').doc(inventoryId);
      batch.set(forecastRef, record, { merge: true });

      const inventoryRef = db.collection('inventory').doc(inventoryId);
      batch.update(inventoryRef, {
        forecastDailyDemand: forecast.forecastDailyDemand,
        averageDailyDemand: forecast.forecastDailyDemand,
        forecastMethod: forecast.forecastMethod,
        forecastConfidence: forecast.forecastConfidence,
        historicalDaysUsed: forecast.historicalDaysUsed,
        forecastUpdatedAt: generatedAt,
      });

      results.push(record);
    }

    await batch.commit();
    return results;
  };
}

module.exports = {
  createForecastService,
  extractStockoutDatesByInventory,
};
