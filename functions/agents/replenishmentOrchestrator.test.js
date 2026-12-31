const test = require('node:test');
const assert = require('node:assert/strict');
const { createReplenishmentOrchestrator } = require('./replenishmentOrchestrator');
const { createFakeDb } = require('../testing/fakeDb');

test('replenishmentOrchestrator generates one consolidated proposal and auditable agentRun', async () => {
  const { db, documents } = createFakeDb({
    'users/shop-1': { role: 'Shop Owner', address: { city: 'Lahore' } },
    'users/sup-1': { role: 'Wholesaler', businessName: 'Capital Grocery', reliabilityScore: 95 },
    'inventory/shop-1_sugar': {
      ownerUid: 'shop-1',
      productId: 'sugar',
      name: 'Sugar',
      unit: 'bag',
      quantity: 2,
      minStock: 10,
      fallbackDailyDemand: 3,
      leadTimeDays: 2,
      coverageDays: 5,
    },
    'products/sugar': {
      ownerUid: 'sup-1',
      ownerName: 'Capital Grocery',
      name: 'Sugar',
      unit: 'bag',
      price: 6800,
      stock: 100,
      minimumOrder: 5,
      leadTimeDays: 2,
      available: true,
    },
  });

  const orchestrator = createReplenishmentOrchestrator(db, { apiKey: '' });
  const result = await orchestrator({
    shopUid: 'shop-1',
    trigger: 'manual_run',
  });

  assert.ok(result.proposal);
  assert.equal(result.proposal.version, 1);
  assert.equal(result.proposal.items.length, 1);
  assert.equal(result.proposal.items[0].selectedSupplierName, 'Capital Grocery');
  assert.equal(result.proposal.items[0].recommendedQuantity, 19); // 3*(2+5)-2 = 19
  assert.equal(result.proposal.totalCost, 19 * 6800);

  const run = documents.get(`agentRuns/${result.runId}`);
  assert.equal(run.trigger, 'manual_run');
  assert.equal(run.result.proposalCreated, true);
});

test('replenishmentOrchestrator bumps quantity to supplier MOQ when supplier has sufficient stock', async () => {
  const { db } = createFakeDb({
    'users/shop-1': { role: 'Shop Owner' },
    'users/sup-1': { role: 'Wholesaler', businessName: 'Capital Grocery' },
    'inventory/shop-1_flour': {
      ownerUid: 'shop-1',
      productId: 'flour',
      name: 'Wheat Flour',
      unit: '1kg',
      quantity: 0,
      minStock: 2,
      fallbackDailyDemand: 1,
      leadTimeDays: 1,
      coverageDays: 1, // target = 2, recommendedQuantity = 2 < supplier MOQ 5
    },
    'products/flour': {
      ownerUid: 'sup-1',
      ownerName: 'Capital Grocery',
      name: 'Wheat Flour',
      unit: '1kg',
      price: 150,
      stock: 50,
      minimumOrder: 5,
      leadTimeDays: 2,
      available: true,
    },
  });

  const orchestrator = createReplenishmentOrchestrator(db, { apiKey: '' });
  const result = await orchestrator({
    shopUid: 'shop-1',
    trigger: 'manual_run',
  });

  assert.ok(result.proposal);
  assert.equal(result.proposal.items[0].recommendedQuantity, 5);
});
