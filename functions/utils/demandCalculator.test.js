const test = require('node:test');
const assert = require('node:assert/strict');
const {
  buildDailyDemandSeries,
  computeWeightedMovingAverage,
} = require('./demandCalculator');

test('computeWeightedMovingAverage applies 0.5 / 0.3 / 0.2 weights across recent, previous, older buckets', () => {
  // 9 days total: 3 older (avg 2), 3 previous (avg 4), 3 recent (avg 10)
  // Expected: 10*0.5 + 4*0.3 + 2*0.2 = 5 + 1.2 + 0.4 = 6.6
  const dailySeries = [
    { dateKey: '2026-12-01', quantity: 2, excludedDueToStockout: false },
    { dateKey: '2026-12-02', quantity: 2, excludedDueToStockout: false },
    { dateKey: '2026-12-03', quantity: 2, excludedDueToStockout: false },
    { dateKey: '2026-12-04', quantity: 4, excludedDueToStockout: false },
    { dateKey: '2026-12-05', quantity: 4, excludedDueToStockout: false },
    { dateKey: '2026-12-06', quantity: 4, excludedDueToStockout: false },
    { dateKey: '2026-12-07', quantity: 10, excludedDueToStockout: false },
    { dateKey: '2026-12-08', quantity: 10, excludedDueToStockout: false },
    { dateKey: '2026-12-09', quantity: 10, excludedDueToStockout: false },
  ];

  const result = computeWeightedMovingAverage({ dailySeries });
  assert.equal(result.forecastDailyDemand, 6.6);
  assert.equal(result.forecastMethod, 'weighted_moving_average');
  assert.equal(result.historicalDaysUsed, 9);
  assert.equal(result.forecastConfidence, 'medium');
});

test('stockout zero-sale days are excluded from demand averages', () => {
  const now = new Date('2026-12-09T12:00:00Z');
  const salesDocs = [
    {
      createdAt: new Date('2026-12-07T10:00:00Z'),
      items: [{ inventoryId: 'shop-1_sugar', productId: 'sugar', quantity: 6 }],
    },
    {
      createdAt: new Date('2026-12-08T10:00:00Z'),
      items: [{ inventoryId: 'shop-1_sugar', productId: 'sugar', quantity: 6 }],
    },
    {
      createdAt: new Date('2026-12-09T10:00:00Z'),
      items: [{ inventoryId: 'shop-1_sugar', productId: 'sugar', quantity: 6 }],
    },
  ];
  const stockoutDates = new Set(['2026-12-04', '2026-12-05', '2026-12-06']);

  const series = buildDailyDemandSeries({
    salesDocs,
    stockoutDates,
    inventoryId: 'shop-1_sugar',
    productId: 'sugar',
    windowDays: 6,
    now,
  });
  const result = computeWeightedMovingAverage({ dailySeries: series });

  assert.equal(result.stockoutDaysExcluded, 3);
  assert.equal(result.historicalDaysUsed, 3);
  assert.equal(result.forecastDailyDemand, 6);
});

test('insufficient sales history uses fallbackDailyDemand and marks confidence as low', () => {
  const result = computeWeightedMovingAverage({
    dailySeries: [
      { dateKey: '2026-12-08', quantity: 5, excludedDueToStockout: false },
    ],
    minDaysForForecast: 3,
    fallbackDailyDemand: 2.5,
  });

  assert.equal(result.forecastDailyDemand, 2.5);
  assert.equal(result.forecastMethod, 'fallback_insufficient_history');
  assert.equal(result.forecastConfidence, 'low');
});
