const test = require('node:test');
const assert = require('node:assert/strict');
const { createForecastService } = require('./forecastService');
const { createFakeDb } = require('../testing/fakeDb');

test('forecastService persists productForecasts and updates inventory forecast fields', async () => {
  const now = new Date('2026-12-10T12:00:00Z');
  const sales = {};
  for (let i = 0; i < 15; i++) {
    const date = new Date(now.getTime() - i * 24 * 60 * 60 * 1000);
    sales[`sales/s-${i}`] = {
      ownerUid: 'shop-1',
      createdAt: date,
      items: [{ inventoryId: 'shop-1_rice', productId: 'rice', quantity: 4 }],
    };
  }

  const { db, documents } = createFakeDb({
    'inventory/shop-1_rice': {
      ownerUid: 'shop-1',
      productId: 'rice',
      name: 'Rice',
      quantity: 3,
    },
    ...sales,
  });

  const generate = createForecastService(db);
  const results = await generate({
    shopUid: 'shop-1',
    inventoryItems: [
      { inventoryId: 'shop-1_rice', productId: 'rice', name: 'Rice' },
    ],
    windowDays: 15,
    now,
  });

  assert.equal(results.length, 1);
  assert.equal(results[0].forecastDailyDemand, 4);
  assert.equal(results[0].forecastConfidence, 'high');
  assert.equal(documents.get('productForecasts/shop-1_rice').forecastDailyDemand, 4);
  assert.equal(documents.get('inventory/shop-1_rice').forecastDailyDemand, 4);
  assert.equal(documents.get('inventory/shop-1_rice').forecastConfidence, 'high');
});
