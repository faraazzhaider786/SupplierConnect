const test = require('node:test');
const assert = require('node:assert/strict');
const { Timestamp } = require('firebase-admin/firestore');
const { buildDemoData, countByCollection } = require('./seedDemoData');
const { createFakeDb } = require('../testing/fakeDb');
const { createReplenishmentOrchestrator } = require('../agents/replenishmentOrchestrator');

const { documents, accounts } = buildDemoData();
const all = (name) => [...documents.entries()]
  .filter(([key]) => key.startsWith(`${name}/`)).map(([key, value]) => ({ id: key.split('/')[1], ...value }));

test('demo data covers every collection and order status, and is repeatable', () => {
  const counts = countByCollection(documents);
  for (const name of ['users', 'products', 'orders', 'inventory', 'inventory_ledger', 'sales', 'customers', 'customer_payments', 'notifications']) {
    assert.ok(counts[name] > 0, name);
  }
  assert.ok(documents.size < 15000, 'fits in the free daily write limit');
  assert.equal(accounts.length, 8);
  const now = new Date();
  assert.deepEqual(buildDemoData({ now }).documents, buildDemoData({ now }).documents);
});

test('stock ledger adds up to the current stock and never goes below zero', () => {
  const byItem = new Map();
  for (const entry of all('inventory_ledger')) {
    assert.equal(entry.stockBefore + entry.quantity, entry.stockAfter);
    assert.ok(entry.stockAfter >= 0);
    byItem.set(entry.inventoryId, (byItem.get(entry.inventoryId) || 0) + entry.quantity);
  }
  for (const item of all('inventory')) assert.equal(item.quantity, byItem.get(item.id), item.name);
});

test('sales, wholesaler accounts and payments agree with each other', () => {
  for (const sale of all('sales')) {
    assert.equal(sale.total, sale.items.reduce((sum, item) => sum + item.quantity * item.unitPrice, 0));
    assert.ok(sale.createdAt <= new Date());
  }
  for (const customer of all('customers')) {
    assert.equal(customer.customerType, 'wholesale');
    const bought = all('orders').filter((order) => order.supplierUid === customer.ownerUid && order.buyerUid === customer.buyerUid && order.stockDeducted)
      .reduce((sum, order) => sum + order.total, 0);
    const paid = all('customer_payments').filter((entry) => entry.customerId === customer.id).reduce((sum, entry) => sum + entry.amount, 0);
    assert.equal(customer.totalPurchases, bought, customer.id);
    assert.equal(customer.totalPaid, paid);
  }
});

test('the AI agent makes a sensible proposal from the demo data for every shop', async () => {
  const stored = Object.fromEntries([...documents].map(([key, value]) => [key, Object.fromEntries(
    Object.entries(value).map(([name, entry]) => [name, entry instanceof Date ? Timestamp.fromDate(entry) : entry]),
  )]));
  const { db } = createFakeDb(stored);
  for (const account of accounts.filter((entry) => entry.role === 'Shop Owner')) {
    const { proposal } = await createReplenishmentOrchestrator(db)({ shopUid: account.id, trigger: 'manual_run', apiKey: '' });
    assert.ok(proposal.items.length >= 3, `${account.businessName}: ${proposal.items.length}`);
    assert.ok(proposal.items.length <= 12, `${account.businessName}: ${proposal.items.length}`);
    assert.ok(proposal.items.some((item) => item.supplierComparisons.length > 1));
    assert.ok(proposal.items.some((item) => item.forecastConfidence === 'high'));
  }
});
