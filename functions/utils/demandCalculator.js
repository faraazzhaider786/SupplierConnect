const DAY_MS = 24 * 60 * 60 * 1000;
// Pakistan is UTC+5 all year, so a sale at 1 am belongs to that local day.
const PAKISTAN_OFFSET_MS = 5 * 60 * 60 * 1000;

const DEFAULT_WEIGHTS = Object.freeze({
  recent: 0.5,
  previous: 0.3,
  older: 0.2,
});

function toDateKey(value) {
  if (!value) return null;
  const date = typeof value.toDate === 'function'
    ? value.toDate()
    : value instanceof Date
      ? value
      : new Date(value);
  if (Number.isNaN(date.getTime())) return null;
  return new Date(date.getTime() + PAKISTAN_OFFSET_MS).toISOString().slice(0, 10);
}

function buildDailyDemandSeries({
  salesDocs = [],
  stockoutDates = new Set(),
  inventoryId,
  productId,
  windowDays = 21,
  startDate = null,
  now = new Date(),
}) {
  const dailyTotals = new Map();
  for (const sale of salesDocs) {
    const dateKey = toDateKey(sale.createdAt);
    if (!dateKey) continue;
    const items = Array.isArray(sale.items) ? sale.items : [];
    for (const item of items) {
      const matchesInventory = inventoryId && item.inventoryId === inventoryId;
      const matchesProduct = productId && item.productId === productId;
      if (!matchesInventory && !matchesProduct) continue;
      const qty = typeof item.quantity === 'number' && Number.isFinite(item.quantity) && item.quantity > 0
        ? item.quantity
        : 0;
      if (qty > 0) {
        dailyTotals.set(dateKey, (dailyTotals.get(dateKey) || 0) + qty);
      }
    }
  }

  const today = Date.parse(`${toDateKey(now)}T00:00:00Z`);
  // Days before the shop stocked the product are not days without demand.
  const firstDay = toDateKey(startDate);

  const series = [];
  for (let offset = windowDays - 1; offset >= 0; offset--) {
    const dateKey = new Date(today - offset * DAY_MS).toISOString().slice(0, 10);
    if (firstDay && dateKey < firstDay) continue;
    const quantity = dailyTotals.get(dateKey) || 0;
    const isStockout = stockoutDates.has(dateKey);
    series.push({
      dateKey,
      quantity,
      excludedDueToStockout: quantity === 0 && isStockout,
    });
  }

  return series;
}

function average(values) {
  if (!values.length) return null;
  const sum = values.reduce((acc, value) => acc + value, 0);
  return sum / values.length;
}

function computeWeightedMovingAverage({
  dailySeries = [],
  weights = DEFAULT_WEIGHTS,
  minDaysForForecast = 3,
  fallbackDailyDemand = 0,
} = {}) {
  const validDays = dailySeries.filter((entry) => !entry.excludedDueToStockout);
  const stockoutDaysExcluded = dailySeries.length - validDays.length;
  const activeSalesDays = validDays.filter((entry) => entry.quantity > 0).length;

  const safeFallback =
    typeof fallbackDailyDemand === 'number' &&
    Number.isFinite(fallbackDailyDemand) &&
    fallbackDailyDemand >= 0
      ? fallbackDailyDemand
      : 0;

  if (validDays.length < minDaysForForecast || activeSalesDays === 0) {
    // Without an estimate from the owner, spread the few known sales over the
    // minimum period instead of treating one good day as normal demand.
    const observed =
      validDays.reduce((sum, entry) => sum + entry.quantity, 0) / minDaysForForecast;
    return {
      forecastDailyDemand: Number((safeFallback > 0 ? safeFallback : observed).toFixed(4)),
      forecastMethod: 'fallback_insufficient_history',
      historicalDaysUsed: validDays.length,
      activeSalesDays,
      stockoutDaysExcluded,
      forecastConfidence: 'low',
      bucketAverages: null,
    };
  }

  const len = dailySeries.length;
  const olderEnd = Math.floor(len / 3);
  const previousEnd = Math.floor((len * 2) / 3);

  const olderValues = dailySeries
    .slice(0, olderEnd)
    .filter((d) => !d.excludedDueToStockout)
    .map((d) => d.quantity);
  const previousValues = dailySeries
    .slice(olderEnd, previousEnd)
    .filter((d) => !d.excludedDueToStockout)
    .map((d) => d.quantity);
  const recentValues = dailySeries
    .slice(previousEnd)
    .filter((d) => !d.excludedDueToStockout)
    .map((d) => d.quantity);

  const overallAverage = average(validDays.map((d) => d.quantity)) ?? 0;
  const recentAvg = average(recentValues) ?? overallAverage;
  const previousAvg = average(previousValues) ?? overallAverage;
  const olderAvg = average(olderValues) ?? overallAverage;

  const wRecent = typeof weights?.recent === 'number' ? weights.recent : DEFAULT_WEIGHTS.recent;
  const wPrev = typeof weights?.previous === 'number' ? weights.previous : DEFAULT_WEIGHTS.previous;
  const wOlder = typeof weights?.older === 'number' ? weights.older : DEFAULT_WEIGHTS.older;

  const weighted = recentAvg * wRecent + previousAvg * wPrev + olderAvg * wOlder;
  const forecastConfidence =
    validDays.length >= 14 && activeSalesDays >= 5
      ? 'high'
      : validDays.length >= 7 && activeSalesDays >= 2
        ? 'medium'
        : 'low';

  return {
    forecastDailyDemand: Number(Math.max(0, weighted).toFixed(4)),
    forecastMethod: 'weighted_moving_average',
    historicalDaysUsed: validDays.length,
    activeSalesDays,
    stockoutDaysExcluded,
    forecastConfidence,
    bucketAverages: {
      recent: Number(recentAvg.toFixed(4)),
      previous: Number(previousAvg.toFixed(4)),
      older: Number(olderAvg.toFixed(4)),
    },
  };
}

module.exports = {
  DAY_MS,
  DEFAULT_WEIGHTS,
  buildDailyDemandSeries,
  computeWeightedMovingAverage,
  toDateKey,
};
