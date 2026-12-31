// Performance tests: response times with the demo data loaded. The limits are
// the targets stated in the testing report.
const test = require('node:test');
const assert = require('node:assert/strict');
const { Timestamp } = require('firebase-admin/firestore');
const { createHarness, percentile } = require('../harness');
const { buildDemoData } = require('../../scripts/seedDemoData');

let h;
let shop;
test.before(async () => {
  h = await createHarness('performance');
  const ids = new Map();
  for (const account of buildDemoData().accounts) ids.set(account.id, await h.user(account.id, null));
  shop = ids.get('s-madina');
  const { documents } = buildDemoData({ uidOf: (id) => ids.get(id) });
  const entries = [...documents.entries()];
  for (let start = 0; start < entries.length; start += 400) {
    const batch = h.db.batch();
    for (const [key, data] of entries.slice(start, start + 400)) {
      const [collection, id] = key.split('/');
      batch.set(h.db.collection(collection).doc(id), Object.fromEntries(
        Object.entries(data).map(([name, value]) => [name, value instanceof Date ? Timestamp.fromDate(value) : value]),
      ));
    }
    await batch.commit();
  }
});
test.after(() => h.close());

function measure(id, title, { total, users, limit, warmUp = false }, send) {
  test(`${id} ${title}`, () => h.record(id, 'Load', `${title}: ${total} requests, ${users} at a time${warmUp ? ', connections open' : ''}`, `No errors, 95% within ${limit} ms`, async () => {
    // Opens the connections first, as they are in a running server.
    if (warmUp) await Promise.all(Array.from({ length: users }, () => send(0)));
    const times = [];
    const failed = [];
    let next = 0;
    const started = performance.now();
    await Promise.all(Array.from({ length: users }, async () => {
      while (next < total) {
        const index = next;
        next += 1;
        const begin = performance.now();
        const response = await send(index);
        times.push(performance.now() - begin);
        if (response.status !== 200) failed.push(`${response.status} ${response.body?.error || ''}`);
      }
    }));
    const perSecond = Math.round(total / ((performance.now() - started) / 1000));
    const p95 = percentile(times, 0.95);
    assert.equal(failed.length, 0, failed[0]);
    assert.ok(p95 <= limit, `95% took up to ${p95} ms`);
    return `average ${(times.reduce((a, b) => a + b, 0) / total).toFixed(1)} ms, 95% ${p95} ms, slowest ${percentile(times, 1)} ms, ${perSecond} per second, 0 errors`;
  }));
}

const line = (key, quantity) => [{ inventoryId: `${shop}_local_demo_${key}`, quantity, unitPrice: 100 }];
measure('PERF-01', 'Health check', { total: 500, users: 50, limit: 200 }, async () => ({ status: (await h.raw('/health')).status }));
measure('PERF-02', 'Load wholesaler details', { total: 300, users: 30, limit: 500, warmUp: true }, () => h.api('s-madina', 'GET', `/wholesalers/${h.id('w-capital')}`));
measure('PERF-03', 'Load purchase orders', { total: 300, users: 30, limit: 800, warmUp: true }, () => h.api('s-madina', 'GET', '/purchases/orders'));
measure('PERF-04', 'Save a sale', { total: 60, users: 1, limit: 1000 }, (index) =>
  h.api('s-madina', 'POST', '/sales/confirm', { saleId: `perf${index}`, source: 'manual', items: line('salt', 1) }).then(async (response) => {
    if (response.status === 409) {
      await h.api('s-madina', 'POST', `/inventory/${shop}_local_demo_salt/adjust`, { id: `fill${index}`, change: 100, movementType: 'adjustment', reason: 'test' });
      return h.api('s-madina', 'POST', '/sales/confirm', { saleId: `perf${index}b`, source: 'manual', items: line('salt', 1) });
    }
    return response;
  }));
measure('PERF-05', 'Place an order', { total: 60, users: 5, limit: 1500 }, (index) =>
  h.api('s-shaheen', 'POST', '/orders', {
    orderId: `perf-order${index}`, supplierUid: h.id('w-pakdairy'), deliveryAddress: 'x', buyerBusinessName: 'Shaheen',
    items: [{ productId: 'demo_w-pakdairy_milk', quantity: 12, unitPrice: 345 }],
  }));
measure('PERF-06', 'Full AI restocking run (24 products, 5 weeks of sales)', { total: 10, users: 1, limit: 5000 }, () => h.api('s-madina', 'POST', '/agent/replenishment/run', {}));
