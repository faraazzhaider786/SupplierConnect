const admin = require('firebase-admin');
const { Timestamp } = require('firebase-admin/firestore');

const PROJECT_ID =
  process.env.GCLOUD_PROJECT ||
  process.env.GOOGLE_CLOUD_PROJECT ||
  'supplierconnect-ead23';
const COLLECTION = 'forecast_test_sales';
const SEED_SOURCE = 'al_amdina_forecast_seed_v1';
const SHOP_NAMES = [
  'Al Amdina',
  'al amdina',
  'Al Amdina Store',
  'al amdina store',
  'AL AMDINA STORE',
];
const DAY_FACTORS = [0.8, 1, 1.2, 0.9, 1.1, 1.4, 1];
const DAY_MS = 24 * 60 * 60 * 1000;

function stableHash(value) {
  let hash = 0;
  for (const character of value) {
    hash = (hash * 31 + character.charCodeAt(0)) >>> 0;
  }
  return hash;
}

function productIdFor(shopUid, document) {
  const data = document.data();
  if (typeof data.productId === 'string' && data.productId.trim()) {
    return data.productId.trim();
  }
  return document.id.startsWith(`${shopUid}_`)
    ? document.id.slice(`${shopUid}_`.length)
    : document.id;
}

function buildDailySales(shopUid, products, now = new Date()) {
  const todayUtc = Date.UTC(
    now.getUTCFullYear(),
    now.getUTCMonth(),
    now.getUTCDate(),
  );

  return DAY_FACTORS.map((factor, dayIndex) => {
    const date = new Date(todayUtc - (DAY_FACTORS.length - dayIndex) * DAY_MS);
    date.setUTCHours(12, 0, 0, 0);
    const dateKey = date.toISOString().slice(0, 10);
    const items = products.map((product) => {
      const baseQuantity = 1 + (stableHash(product.productId) % 5);
      return {
        productId: product.productId,
        productName: product.name,
        unit: product.unit,
        quantity: Math.max(1, Math.round(baseQuantity * factor)),
      };
    });

    return {
      id: `al_amdina_forecast_seed_v1_${dateKey}`,
      data: {
        ownerUid: shopUid,
        items,
        createdAt: Timestamp.fromDate(date),
        isTestData: true,
        seedSource: SEED_SOURCE,
      },
    };
  });
}

async function findShop(db) {
  const matches = await db
    .collection('users')
    .where('businessName', 'in', SHOP_NAMES)
    .select('businessName', 'role')
    .get();
  const shops = matches.docs.filter(
    (document) => document.data().role === 'Shop Owner',
  );
  if (shops.length !== 1) {
    throw new Error(
      shops.length === 0
        ? 'Could not find one Shop Owner named Al Amdina. No data was written.'
        : 'More than one Shop Owner matches Al Amdina. No data was written.',
    );
  }
  return shops[0];
}

async function loadProducts(db, shopUid) {
  const snapshot = await db
    .collection('inventory')
    .where('ownerUid', '==', shopUid)
    .get();
  const products = snapshot.docs.map((document) => {
    const data = document.data();
    const productId = productIdFor(shopUid, document);
    return {
      productId,
      name:
        (typeof data.name === 'string' && data.name.trim()) ||
        (typeof data.productName === 'string' && data.productName.trim()) ||
        productId,
      unit:
        (typeof data.unit === 'string' && data.unit.trim()) || 'unit',
    };
  });
  if (products.length === 0) {
    throw new Error('Al Amdina has no inventory products to seed.');
  }
  if (new Set(products.map((product) => product.productId)).size !== products.length) {
    throw new Error('Al Amdina has duplicate inventory product IDs. No data was written.');
  }
  return products;
}

async function seed(db, shopUid, dailySales) {
  const references = dailySales.map(({ id }) =>
    db.collection(COLLECTION).doc(`${shopUid}_${id}`),
  );
  return db.runTransaction(async (transaction) => {
    const snapshots = [];
    for (const reference of references) {
      snapshots.push(await transaction.get(reference));
    }

    for (const snapshot of snapshots) {
      if (
        snapshot.exists &&
        snapshot.data().seedSource !== SEED_SOURCE
      ) {
        throw new Error(
          `Refusing to overwrite existing document ${snapshot.id}. No data was written.`,
        );
      }
    }

    let created = 0;
    for (let index = 0; index < references.length; index++) {
      if (snapshots[index].exists) continue;
      transaction.create(references[index], dailySales[index].data);
      created++;
    }
    return created;
  });
}

async function main() {
  admin.initializeApp({ projectId: PROJECT_ID });
  const db = admin.firestore();
  const shop = await findShop(db);
  const products = await loadProducts(db, shop.id);
  const dailySales = buildDailySales(shop.id, products);
  const dates = dailySales.map(({ id }) => id.slice(-10));

  console.log(
    JSON.stringify({
      projectId: PROJECT_ID,
      shop: shop.data().businessName,
      collection: COLLECTION,
      products: products.length,
      dailyRecords: dailySales.length,
      dates: `${dates[0]} to ${dates[dates.length - 1]}`,
      quantitiesAreSynthetic: true,
    }, null, 2),
  );

  if (!process.argv.includes('--apply')) {
    console.log('Preview only. Re-run with --apply to write the labeled fixtures.');
    return;
  }

  const created = await seed(db, shop.id, dailySales);
  console.log(
    `Created ${created} forecast test records; existing records from this seed were left unchanged.`,
  );
}

if (require.main === module) {
  main().catch((error) => {
    console.error('Forecast test-data seeding failed:', error.message);
    process.exitCode = 1;
  });
}

module.exports = { buildDailySales };
