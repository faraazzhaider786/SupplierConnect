const test = require('node:test');
const assert = require('node:assert/strict');
const { buildDailySales } = require('./seedAlAmdinaForecastSales');

test('builds seven labeled daily records for every product', () => {
  const products = [
    { productId: 'rice', name: 'Rice', unit: 'kg' },
    { productId: 'oil', name: 'Oil', unit: 'litre' },
  ];
  const records = buildDailySales(
    'shop-1',
    products,
    new Date('2026-12-27T08:00:00.000Z'),
  );

  assert.equal(records.length, 7);
  assert.deepEqual(
    records.map(({ id }) => id.slice(-10)),
    [
      '2026-12-20',
      '2026-12-21',
      '2026-12-22',
      '2026-12-23',
      '2026-12-24',
      '2026-12-25',
      '2026-12-26',
    ],
  );
  for (const record of records) {
    assert.equal(record.data.isTestData, true);
    assert.equal(record.data.items.length, products.length);
    assert.deepEqual(
      record.data.items.map((item) => item.productId),
      ['rice', 'oil'],
    );
    assert.ok(
      record.data.items.every(
        (item) => Number.isSafeInteger(item.quantity) && item.quantity > 0,
      ),
    );
  }
});
