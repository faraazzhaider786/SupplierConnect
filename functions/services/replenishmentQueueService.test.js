const test = require('node:test');
const assert = require('node:assert/strict');
const { createReplenishmentQueueService } = require('./replenishmentQueueService');
const { createFakeDb } = require('../testing/fakeDb');

test('does not enqueue a replenishment job when stock + incoming exceeds ROP', async () => {
  const { db, documents } = createFakeDb({
    'orders/ord-1': {
      buyerUid: 'shop-1',
      status: 'Confirmed',
      items: [{ productId: 'sugar', quantity: 20 }],
    },
  });
  const evaluate = createReplenishmentQueueService(db);

  const result = await evaluate({
    shopUid: 'shop-1',
    saleId: 'sale-1',
    affectedProducts: [
      {
        inventoryId: 'shop-1_sugar',
        productId: 'sugar',
        productName: 'Sugar',
        unit: 'bag',
        currentStock: 5,
        inventoryData: {
          averageDailyDemand: 4,
          leadTimeDays: 3,
          safetyStock: 5, // ROP = 17, effective = 5 + 20 = 25 > 17
        },
      },
    ],
  });

  assert.equal(result.enqueued, false);
  assert.equal(result.triggeredProducts.length, 0);
  assert.equal(
    [...documents.keys()].filter((k) => k.startsWith('replenishmentJobs/')).length,
    0,
  );
});

test('enqueues a replenishment job for affected products at or below ROP and prevents duplicate jobs', async () => {
  const { db, documents } = createFakeDb({});
  const evaluate = createReplenishmentQueueService(db);

  const payload = {
    shopUid: 'shop-1',
    saleId: 'sale-2',
    affectedProducts: [
      {
        inventoryId: 'shop-1_sugar',
        productId: 'sugar',
        productName: 'Sugar',
        unit: 'bag',
        currentStock: 4,
        inventoryData: {
          averageDailyDemand: 3,
          leadTimeDays: 2,
          safetyStock: 2, // ROP = 8
        },
      },
      {
        inventoryId: 'shop-1_rice',
        productId: 'rice',
        productName: 'Rice',
        unit: 'bag',
        currentStock: 30,
        inventoryData: {
          averageDailyDemand: 2,
          leadTimeDays: 2,
          safetyStock: 2, // ROP = 6 (sufficient)
        },
      },
    ],
  };

  const first = await evaluate(payload);
  assert.equal(first.enqueued, true);
  assert.equal(first.duplicate, false);
  assert.equal(first.jobId, 'shop-1_sale-2');
  assert.equal(first.triggeredProducts.length, 1);
  assert.equal(first.triggeredProducts[0].productId, 'sugar');

  // Repeated event delivery for the same saleId must not create a duplicate job
  const second = await evaluate(payload);
  assert.equal(second.enqueued, false);
  assert.equal(second.duplicate, true);
  assert.equal(
    [...documents.keys()].filter((k) => k.startsWith('replenishmentJobs/')).length,
    1,
  );
});

test('merges rapid consecutive sales into the existing queued job for the same shop', async () => {
  const { db, documents } = createFakeDb({});
  const evaluate = createReplenishmentQueueService(db);

  await evaluate({
    shopUid: 'shop-1',
    saleId: 'sale-a',
    affectedProducts: [
      {
        inventoryId: 'shop-1_sugar',
        productId: 'sugar',
        productName: 'Sugar',
        unit: 'bag',
        currentStock: 2,
        inventoryData: { minStock: 5 },
      },
    ],
  });

  const second = await evaluate({
    shopUid: 'shop-1',
    saleId: 'sale-b',
    affectedProducts: [
      {
        inventoryId: 'shop-1_oil',
        productId: 'oil',
        productName: 'Cooking Oil',
        unit: 'bottle',
        currentStock: 1,
        inventoryData: { minStock: 4 },
      },
    ],
  });

  assert.equal(second.enqueued, true);
  assert.equal(second.merged, true);
  assert.equal(second.jobId, 'shop-1_sale-a');
  const job = documents.get('replenishmentJobs/shop-1_sale-a');
  assert.equal(job.triggeredProducts.length, 2);
  assert.deepEqual(job.processedSaleIds, ['sale-a', 'sale-b']);
});
