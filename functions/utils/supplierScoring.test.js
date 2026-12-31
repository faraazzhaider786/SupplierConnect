const test = require('node:test');
const assert = require('node:assert/strict');
const {
  filterEligibleSuppliers,
  scoreEligibleSuppliers,
} = require('./supplierScoring');

test('filterEligibleSuppliers excludes unavailable, below-MOQ, unit-mismatched, and out-of-area suppliers', () => {
  const { eligible, excluded } = filterEligibleSuppliers({
    requiredQuantity: 10,
    productUnit: 'bag',
    shopCity: 'Lahore',
    candidates: [
      { supplierUid: 's1', available: true, unitPrice: 5000, availableStock: 20, minimumOrder: 5, unit: 'bag', serviceCities: ['Lahore'] },
      { supplierUid: 's2', available: false, unitPrice: 4800, availableStock: 20, minimumOrder: 5, unit: 'bag' },
      { supplierUid: 's3', available: true, unitPrice: 4800, availableStock: 3, minimumOrder: 5, unit: 'bag' },
      { supplierUid: 's4', available: true, unitPrice: 4800, availableStock: 20, minimumOrder: 5, unit: 'kg' },
      { supplierUid: 's5', available: true, unitPrice: 4800, availableStock: 20, minimumOrder: 5, unit: 'bag', serviceCities: ['Karachi'] },
    ],
  });

  assert.equal(eligible.length, 1);
  assert.equal(eligible[0].supplierUid, 's1');
  assert.deepEqual(
    excluded.map((e) => e.exclusionReason),
    ['unavailable', 'below_moq', 'unit_mismatch', 'outside_service_area'],
  );
});

test('scoreEligibleSuppliers normalizes 0-100 scores and applies 0.40/0.25/0.20/0.15 weights', () => {
  const { eligible } = filterEligibleSuppliers({
    requiredQuantity: 10,
    productUnit: 'bag',
    candidates: [
      {
        supplierUid: 'cheap-slow',
        supplierName: 'Capital Grocery',
        available: true,
        unitPrice: 100,
        availableStock: 10,
        minimumOrder: 1,
        leadTimeDays: 5,
        reliabilityScore: 80,
        deliveryCharge: 0,
        unit: 'bag',
      },
      {
        supplierUid: 'mid-fast',
        supplierName: 'City Wholesale',
        available: true,
        unitPrice: 110,
        availableStock: 10,
        minimumOrder: 1,
        leadTimeDays: 1,
        reliabilityScore: 95,
        deliveryCharge: 0,
        unit: 'bag',
      },
    ],
  });

  const ranked = scoreEligibleSuppliers({ eligible, requiredQuantity: 10 });
  assert.equal(ranked.length, 2);
  // cheap-slow: price=100(40) + delivery=0(0) + reliability=80(16) + avail=100(15) = 71
  // mid-fast: price=0(0) + delivery=100(25) + reliability=95(19) + avail=100(15) = 59
  assert.equal(ranked[0].supplierUid, 'cheap-slow');
  assert.equal(ranked[0].scores.total, 71);
  assert.equal(ranked[1].scores.total, 59);
  assert.ok(ranked[0].selectionExplanation.includes('Rank #1'));
});

test('missing supplier reliability, leadTime, or deliveryCharge is flagged rather than invented', () => {
  const { eligible } = filterEligibleSuppliers({
    requiredQuantity: 5,
    candidates: [
      {
        supplierUid: 'incomplete',
        available: true,
        unitPrice: 200,
        availableStock: 10,
        minimumOrder: 1,
      },
    ],
  });

  assert.deepEqual(eligible[0].dataFlags, [
    'missing_reliability_score',
    'missing_lead_time',
    'missing_delivery_charge',
  ]);
});
