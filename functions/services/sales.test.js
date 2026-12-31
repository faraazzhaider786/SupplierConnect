const test = require('node:test');
const assert = require('node:assert/strict');
const { createSalesService } = require('./sales');
const { createFakeDb } = require('../testing/fakeDb');

test('confirmed sale atomically records stock, ledger, sale, and sales statistics', async () => {
  const { db, documents } = createFakeDb({
    'inventory/shop-1_rice': {
      ownerUid: 'shop-1',
      productId: 'rice',
      name: 'Rice',
      unit: 'kg',
      quantity: 10,
      retailPrice: 12,
    },
  });
  const confirmSale = createSalesService(db);

  const result = await confirmSale({
    shopUid: 'shop-1',
    saleId: 'sale-1',
    source: 'manual',
    items: [{ inventoryId: 'shop-1_rice', quantity: 3, unitPrice: 15 }],
  });

  assert.equal(result.duplicate, false);
  assert.equal(result.total, 45);
  assert.equal(documents.get('inventory/shop-1_rice').quantity, 7);
  assert.equal(documents.get('inventory/shop-1_rice').totalUnitsSold, 3);
  assert.equal(documents.get('inventory/shop-1_rice').salesCount, 1);
  const sale = documents.get('sales/sale-1');
  assert.equal(sale.ownerUid, 'shop-1');
  assert.equal(sale.source, 'manual');
  assert.equal(sale.items[0].lineTotal, 45);
  assert.equal(documents.get('inventory_ledger/inventory_ledger-1').saleId, 'sale-1');
  assert.equal(documents.get('inventory_ledger/inventory_ledger-1').quantity, -3);
});

test('retry with the same sale ID and payload does not deduct stock twice', async () => {
  const { db, documents } = createFakeDb({
    'inventory/shop-1_rice': {
      ownerUid: 'shop-1',
      name: 'Rice',
      quantity: 10,
      retailPrice: 12,
    },
  });
  const confirmSale = createSalesService(db);
  const request = {
    shopUid: 'shop-1',
    saleId: 'retry-safe',
    source: 'voice',
    items: [{ inventoryId: 'shop-1_rice', quantity: 2, unitPrice: 12 }],
  };

  await confirmSale(request);
  const retryResult = await confirmSale(request);

  assert.equal(retryResult.duplicate, true);
  assert.equal(documents.get('inventory/shop-1_rice').quantity, 8);
  assert.equal(
    [...documents.keys()].filter((key) => key.startsWith('inventory_ledger/'))
      .length,
    1,
  );
});

test('reusing a sale ID with a different payload is rejected', async () => {
  const { db } = createFakeDb({
    'inventory/shop-1_rice': {
      ownerUid: 'shop-1',
      name: 'Rice',
      quantity: 10,
      retailPrice: 12,
    },
  });
  const confirmSale = createSalesService(db);
  await confirmSale({
    shopUid: 'shop-1',
    saleId: 'reused',
    source: 'voice',
    items: [{ inventoryId: 'shop-1_rice', quantity: 2, unitPrice: 12 }],
  });

  await assert.rejects(
    confirmSale({
      shopUid: 'shop-1',
      saleId: 'reused',
      source: 'voice',
      items: [{ inventoryId: 'shop-1_rice', quantity: 3, unitPrice: 12 }],
    }),
    /already been used/,
  );
});

test('invalid unit quantities and insufficient stock write nothing', async () => {
  const { db, documents } = createFakeDb({
    'inventory/shop-1_rice': {
      ownerUid: 'shop-1',
      name: 'Rice',
      quantity: 1,
    },
  });
  const confirmSale = createSalesService(db);
  await assert.rejects(
    confirmSale({
      shopUid: 'shop-1',
      saleId: 'fractional',
      source: 'voice',
      items: [{ inventoryId: 'shop-1_rice', quantity: 0.5, unitPrice: 12 }],
    }),
    /positive whole-number/,
  );
  await assert.rejects(
    confirmSale({
      shopUid: 'shop-1',
      saleId: 'out-of-stock',
      source: 'voice',
      items: [{ inventoryId: 'shop-1_rice', quantity: 2, unitPrice: 12 }],
    }),
    /Not enough stock/,
  );
  assert.equal(documents.get('inventory/shop-1_rice').quantity, 1);
  assert.equal(documents.has('sales/out-of-stock'), false);
});

test('unit and packageSize matching succeeds and records audit fields', async () => {
  const { db, documents } = createFakeDb({
    'inventory/shop-1_sugar': {
      ownerUid: 'shop-1',
      productId: 'sugar',
      name: 'Sugar',
      unit: 'bag',
      packageSize: 50,
      quantity: 12,
      retailPrice: 7000,
    },
  });
  const confirmSale = createSalesService(db);

  const result = await confirmSale({
    shopUid: 'shop-1',
    saleId: 'unit-match-1',
    source: 'manual',
    items: [
      {
        inventoryId: 'shop-1_sugar',
        quantity: 2,
        unitPrice: 7000,
        unit: 'Bag',
        packageSize: 50,
      },
    ],
  });

  assert.equal(result.duplicate, false);
  assert.equal(result.total, 14000);
  const sale = documents.get('sales/unit-match-1');
  assert.equal(sale.items[0].unit, 'bag');
  assert.equal(sale.items[0].packageSize, 50);
  const ledger = documents.get('inventory_ledger/inventory_ledger-1');
  assert.equal(ledger.stockBefore, 12);
  assert.equal(ledger.stockAfter, 10);
  assert.equal(ledger.unit, 'bag');
});

test('mismatched unit or packageSize is rejected without modifying inventory', async () => {
  const { db, documents } = createFakeDb({
    'inventory/shop-1_sugar': {
      ownerUid: 'shop-1',
      productId: 'sugar',
      name: 'Sugar',
      unit: 'bag',
      packageSize: 50,
      quantity: 12,
      retailPrice: 7000,
    },
  });
  const confirmSale = createSalesService(db);

  await assert.rejects(
    confirmSale({
      shopUid: 'shop-1',
      saleId: 'unit-mismatch-1',
      source: 'manual',
      items: [
        {
          inventoryId: 'shop-1_sugar',
          quantity: 2,
          unitPrice: 7000,
          unit: 'kg',
        },
      ],
    }),
    /Unit mismatch/,
  );

  await assert.rejects(
    confirmSale({
      shopUid: 'shop-1',
      saleId: 'pkg-mismatch-1',
      source: 'manual',
      items: [
        {
          inventoryId: 'shop-1_sugar',
          quantity: 2,
          unitPrice: 7000,
          unit: 'bag',
          packageSize: 10,
        },
      ],
    }),
    /Package size mismatch/,
  );

  assert.equal(documents.get('inventory/shop-1_sugar').quantity, 12);
  assert.equal(documents.has('sales/unit-mismatch-1'), false);
  assert.equal(documents.has('sales/pkg-mismatch-1'), false);
});
