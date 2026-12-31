const test = require('node:test');
const assert = require('node:assert/strict');
const { createRecordMovement } = require('./recordMovement');

test('recordMovement deducts stock and writes a voice-sale ledger entry', () => {
  const writes = [];
  const inventoryRef = { id: 'shop-rice' };
  const ledgerRef = { id: 'ledger-1' };
  const db = {
    collection(name) {
      assert.equal(name, 'inventory_ledger');
      return { doc: () => ledgerRef };
    },
  };
  const transaction = {
    update: (...args) => writes.push(['update', ...args]),
    set: (...args) => writes.push(['set', ...args]),
  };
  const movement = createRecordMovement(
    db,
    transaction,
    'shop-1',
    new Map([
      ['rice', {
        ref: inventoryRef,
        data: { ownerUid: 'shop-1', name: 'Rice', quantity: 5 },
      }],
    ]),
  );

  movement('rice', 'sale_out', 2, 'voice sale');

  assert.equal(writes[0][0], 'update');
  assert.equal(writes[0][1], inventoryRef);
  assert.equal(writes[0][2].quantity, 3);
  assert.ok(writes[0][2].updatedAt);
  assert.equal(writes[1][0], 'set');
  assert.equal(writes[1][1], ledgerRef);
  assert.equal(writes[1][2].ownerUid, 'shop-1');
  assert.equal(writes[1][2].inventoryId, 'shop-rice');
  assert.equal(writes[1][2].type, 'voice sale');
  assert.equal(writes[1][2].quantity, -2);
  assert.ok(writes[1][2].createdAt);
});

test('recordMovement rejects insufficient stock before writing', () => {
  const transaction = {
    update() {
      assert.fail('Insufficient stock must not create writes.');
    },
    set() {
      assert.fail('Insufficient stock must not create writes.');
    },
  };
  const movement = createRecordMovement(
    { collection: () => ({ doc: () => ({}) }) },
    transaction,
    'shop-1',
    new Map([
      ['rice', {
        ref: { id: 'shop-rice' },
        data: { ownerUid: 'shop-1', name: 'Rice', quantity: 1 },
      }],
    ]),
  );

  assert.throws(
    () => movement('rice', 'sale_out', 2, 'voice sale'),
    /Not enough stock/,
  );
});
