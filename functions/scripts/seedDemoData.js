// Fills the database with realistic Pakistani test data: wholesalers, kiryana
// shops, products, stock, five weeks of sales, orders, payments and
// notifications. Prices are approximate and people, shops and phone numbers are
// invented.
//
//   node scripts/seedDemoData.js            shows what would be written
//   node scripts/seedDemoData.js --apply    writes it (safe to run again)
//   node scripts/seedDemoData.js --remove   deletes only what this script made
//
// Every document carries demoSeed: 'demo_v1'. Nothing else is touched.
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { createHash, randomBytes } = require('node:crypto');

const PROJECT_ID = 'supplierconnect-ead23';
const SEED = 'demo_v1';
const DAYS = 35;
const DAY_MS = 24 * 60 * 60 * 1000;

const WHOLESALERS = [
  ['w-bismillah', 'Bismillah Traders', 'Muhammad Arshad', 'Grocery wholesaler', 'Punjab', 'Rawalpindi', 'Raja Bazaar', 'Shop 14, Ganj Mandi Road', 300],
  ['w-capital', 'Capital Wholesale Mart', 'Imran Qureshi', 'General wholesaler', 'Islamabad Capital Territory', 'Islamabad', 'I-9 Markaz', 'Plot 22, Industrial Area', 250],
  ['w-almakkah', 'Al Makkah Distributors', 'Haji Saleem', 'Grocery wholesaler', 'Punjab', 'Lahore', 'Akbari Mandi', 'Godown 7, Circular Road', 500],
  ['w-pakdairy', 'Pak Dairy and Beverages', 'Usman Tariq', 'General wholesaler', 'Punjab', 'Rawalpindi', 'Sadiqabad', 'Main Road, near Rehmanabad Metro', 200],
];

const SHOPS = [
  ['s-madina', 'Madina Kiryana Store', 'Ahmed Raza', 'Islamabad Capital Territory', 'Islamabad', 'G-10 Markaz', 'Shop 5, Street 48', 1.2, 60000],
  ['s-shaheen', 'Shaheen General Store', 'Bilal Hussain', 'Punjab', 'Rawalpindi', 'Satellite Town', 'Block C, Commercial Market', 1, null],
  ['s-rehman', 'Rehman Super Store', 'Abdul Rehman', 'Punjab', 'Lahore', 'Model Town', 'Shop 3, C Block Market', 1.5, 120000],
  ['s-khyber', 'Khyber Kiryana', 'Zahid Khan', 'Khyber Pakhtunkhwa', 'Peshawar', 'Saddar', 'Fakhr-e-Alam Road', 0.8, null],
];

// name, brand, category, unit, wholesale price, retail price, units sold a day
const PRODUCTS = {
  atta: ['Sunridge Chakki Atta 10 kg', 'Sunridge', 'Grocery', 'bag', 1380, 1480, 3],
  rice: ['Guard Basmati Rice 5 kg', 'Guard', 'Grocery', 'bag', 1950, 2150, 1.5],
  sugar: ['Sugar 1 kg', 'Local', 'Grocery', 'packet', 142, 155, 9],
  oil: ['Dalda Cooking Oil 1 litre', 'Dalda', 'Grocery', 'pouch', 545, 580, 5],
  ghee: ['Sufi Banaspati Ghee 1 kg', 'Sufi', 'Grocery', 'pouch', 530, 565, 3],
  chana: ['Daal Chana 1 kg', 'Local', 'Grocery', 'packet', 290, 330, 3],
  masoor: ['Daal Masoor 1 kg', 'Local', 'Grocery', 'packet', 275, 315, 2.5],
  salt: ['National Iodised Salt 800 g', 'National', 'Grocery', 'packet', 58, 70, 3],
  chilli: ['Shan Red Chilli Powder 100 g', 'Shan', 'Grocery', 'packet', 165, 190, 2],
  tea: ['Tapal Danedar 430 g', 'Tapal', 'Beverages', 'packet', 860, 930, 2],
  lipton: ['Lipton Yellow Label 430 g', 'Lipton', 'Beverages', 'packet', 905, 980, 1.2],
  milk: ['Olpers Milk 1 litre', 'Olpers', 'Dairy', 'pack', 345, 370, 8],
  milkpak: ['Nestle Milkpak 1 litre', 'Nestle', 'Dairy', 'pack', 350, 375, 6],
  yogurt: ['Nestle Yogurt 400 g', 'Nestle', 'Dairy', 'cup', 165, 185, 3],
  cola: ['Coca-Cola 1.5 litre', 'Coca-Cola', 'Beverages', 'bottle', 185, 210, 5],
  water: ['Nestle Pure Life 1.5 litre', 'Nestle', 'Beverages', 'bottle', 88, 110, 5],
  roohafza: ['Rooh Afza 800 ml', 'Hamdard', 'Beverages', 'bottle', 430, 480, 0.8],
  biscuit: ['Sooper Biscuit Family Pack', 'Peek Freans', 'Snacks', 'pack', 98, 115, 6],
  noodles: ['Knorr Chicken Noodles', 'Knorr', 'Snacks', 'pack', 52, 65, 7],
  lays: ['Lays Masala 40 g', 'Lays', 'Snacks', 'pack', 82, 100, 7],
  soap: ['Lux Soap 130 g', 'Lux', 'Household', 'bar', 142, 165, 3],
  surf: ['Surf Excel 1 kg', 'Surf Excel', 'Household', 'packet', 590, 650, 1.5],
  dishbar: ['Lemon Max Dishwash Bar', 'Lemon Max', 'Household', 'bar', 78, 95, 3],
  tooth: ['Colgate Toothpaste 100 g', 'Colgate', 'Household', 'tube', 210, 245, 1.2],
};

// What each wholesaler sells: product, price factor, minimum order, lead time.
const CATALOGUE = {
  'w-bismillah': [['atta', 1, 5, 1], ['rice', 1, 3, 1], ['sugar', 1, 10, 1], ['oil', 1.01, 6, 1], ['ghee', 1, 6, 1], ['chana', 1, 5, 1], ['masoor', 1, 5, 1], ['salt', 1, 10, 1], ['chilli', 1.02, 6, 1], ['tea', 1.01, 4, 1]],
  'w-capital': [['atta', 1.02, 3, 1], ['sugar', 1.03, 5, 1], ['oil', 1, 6, 1], ['tea', 1, 4, 1], ['lipton', 1, 4, 1], ['biscuit', 1, 12, 1], ['noodles', 1, 12, 1], ['lays', 1, 12, 1], ['soap', 1, 6, 1], ['surf', 1, 4, 1], ['dishbar', 1, 12, 1], ['tooth', 1, 6, 1]],
  'w-almakkah': [['atta', 0.97, 10, 3], ['rice', 0.96, 5, 3], ['sugar', 0.98, 25, 3], ['oil', 0.98, 12, 3], ['ghee', 0.97, 12, 3], ['chana', 0.96, 10, 3], ['masoor', 0.96, 10, 3], ['salt', 0.97, 20, 3], ['chilli', 0.98, 12, 3], ['soap', 0.98, 12, 3], ['surf', 0.98, 6, 3]],
  'w-pakdairy': [['milk', 1, 12, 1], ['milkpak', 1, 12, 1], ['yogurt', 1, 6, 1], ['cola', 1, 6, 1], ['water', 1, 12, 1], ['roohafza', 1, 3, 2], ['lays', 1.01, 6, 1]],
};

const LOW_AT_END = ['sugar', 'milk', 'oil', 'tea'];

// The same input always gives the same data, so running twice changes nothing.
function randomFor(seed) {
  let state = createHash('sha256').update(seed).digest().readUInt32LE(0);
  return () => {
    state = (state + 0x6D2B79F5) >>> 0;
    let value = Math.imul(state ^ (state >>> 15), 1 | state);
    value = (value + Math.imul(value ^ (value >>> 7), 61 | value)) ^ value;
    return ((value ^ (value >>> 14)) >>> 0) / 4294967296;
  };
}

const money = (value) => Number(value.toFixed(2));
const phone = (index) => `+92300000${String(index).padStart(4, '0')}`;
const emailOf = (id) => `${id.slice(2)}@supplierconnect.test`;

// Pakistan time: hour is 0 to 23 on the day that is [daysAgo] days back.
function at(now, daysAgo, hour, minute = 0) {
  const local = new Date(now.getTime() + 5 * 3600000 - daysAgo * DAY_MS);
  const day = Date.UTC(local.getUTCFullYear(), local.getUTCMonth(), local.getUTCDate());
  const time = new Date(day + (hour - 5) * 3600000 + minute * 60000);
  return time > now ? new Date(now.getTime() - 60000) : time;
}

function buildDemoData({ now = new Date(), uidOf = (id) => id } = {}) {
  const documents = new Map();
  const put = (collection, id, data) =>
    documents.set(`${collection}/${id}`, { ...data, demoSeed: SEED });
  const accounts = [];

  WHOLESALERS.forEach(([id, businessName, name, businessType, province, city, area, street, deliveryCharge], index) => {
    accounts.push({ id, email: emailOf(id), name, businessName, role: 'Wholesaler' });
    put('users', uidOf(id), {
      uid: uidOf(id), name, email: emailOf(id), phoneNumber: phone(100 + index), role: 'Wholesaler',
      businessName, businessType, deliveryCharge, address: { province, city, area, street },
      createdAt: at(now, DAYS + 20, 11), updatedAt: at(now, DAYS + 20, 11),
    });
  });
  SHOPS.forEach(([id, businessName, name, province, city, area, street, , budget], index) => {
    accounts.push({ id, email: emailOf(id), name, businessName, role: 'Shop Owner' });
    put('users', uidOf(id), {
      uid: uidOf(id), name, email: emailOf(id), phoneNumber: phone(200 + index), role: 'Shop Owner',
      businessName, businessType: 'Kiryana store', address: { province, city, area, street },
      ...(budget ? { replenishmentBudget: budget } : {}),
      createdAt: at(now, DAYS + 10, 11), updatedAt: at(now, DAYS + 10, 11),
    });
  });

  const products = new Map();
  for (const [wholesaler, entries] of Object.entries(CATALOGUE)) {
    const random = randomFor(`stock-${wholesaler}`);
    const ownerName = WHOLESALERS.find(([id]) => id === wholesaler)[1];
    for (const [key, factor, minimumOrder, leadTimeDays] of entries) {
      const [name, brand, category, unit, price] = PRODUCTS[key];
      products.set(`${wholesaler}/${key}`, {
        id: `demo_${wholesaler}_${key}`, wholesaler, key,
        data: {
          ownerUid: uidOf(wholesaler), ownerName, name, brand, category, unit,
          description: `${name} by ${brand}. Sold per ${unit}.`,
          price: Math.round(price * factor), stock: 150 + Math.floor(random() * 350),
          minimumOrder, leadTimeDays, available: true,
          createdAt: at(now, DAYS + 15, 12), updatedAt: at(now, 1, 12),
        },
      });
    }
  }

  const wholesale = new Map();
  const orderPlan = [
    // days ago, wholesaler, products and quantities, final status
    [32, 'w-bismillah', [['atta', 20], ['sugar', 60], ['chana', 20]], 'Received'],
    [27, 'w-pakdairy', [['milk', 48], ['cola', 24], ['water', 24]], 'Received'],
    [21, 'w-capital', [['tea', 8], ['biscuit', 36], ['lays', 24]], 'Received'],
    [15, 'w-bismillah', [['ghee', 12], ['salt', 20]], 'Received'],
    [9, 'w-almakkah', [['rice', 10], ['surf', 6]], 'Rejected'],
    [4, 'w-capital', [['noodles', 24], ['soap', 12]], 'Dispatched'],
    [1, 'w-almakkah', [['masoor', 20]], 'Confirmed'],
    [0, 'w-pakdairy', [['yogurt', 12]], 'New'],
  ];

  SHOPS.forEach(([shop, businessName, ownerName, province, city, area, street, size], shopIndex) => {
    const uid = uidOf(shop);
    const random = randomFor(`sales-${shop}`);
    const stock = new Map();
    const events = [];
    const orders = orderPlan.map(([daysAgo, wholesaler, lines, status], index) => {
      const days = daysAgo === 0 ? 0 : Math.max(0, daysAgo - (shopIndex % 2));
      const items = lines.map(([key, quantity]) => {
        const product = products.get(`${wholesaler}/${key}`);
        return {
          productId: product.id, inventoryId: `${uid}_local_demo_${key}`, inventoryProductId: `local_demo_${key}`,
          productName: product.data.name, unit: product.data.unit, quantity,
          receivedQuantity: status === 'Received' ? quantity : 0,
          unitPrice: product.data.price, lineTotal: money(quantity * product.data.price),
          leadTimeDays: product.data.leadTimeDays,
        };
      });
      return { id: `demo_${shop}_order${index + 1}`, days, wholesaler, items, status };
    });

    // Plan the sales first, so opening stock always covers them.
    const planned = [];
    const need = new Map();
    for (let day = DAYS - 1; day >= 0; day -= 1) {
      const localDay = new Date(now.getTime() + 5 * 3600000 - day * DAY_MS).getUTCDay();
      const busy = localDay === 5 || localDay === 0 ? 1.3 : 1;
      const lines = [];
      for (const key of Object.keys(PRODUCTS)) {
        const expected = PRODUCTS[key][6] * size * busy * (0.6 + random() * 0.8);
        const quantity = Math.floor(expected) + (random() < expected % 1 ? 1 : 0);
        if (quantity > 0) lines.push([key, quantity]);
        need.set(key, (need.get(key) || 0) + quantity);
      }
      const bills = 3 + Math.floor(random() * 2);
      const perBill = Array.from({ length: bills }, () => []);
      for (const line of lines) perBill[Math.floor(random() * bills)].push(line);
      perBill.forEach((bill, index) => {
        if (bill.length > 0) planned.push({ day, index, bill, hour: 9 + index * 3, minute: Math.floor(random() * 59) });
      });
    }
    const arriving = new Map();
    for (const order of orders.filter((entry) => entry.status === 'Received')) {
      for (const item of order.items) {
        const key = item.inventoryId.split('_local_demo_')[1];
        arriving.set(key, (arriving.get(key) || 0) + item.quantity);
      }
    }

    const ledger = (id, key, type, movementType, change, time, extra = {}) => {
      const before = stock.get(key);
      stock.set(key, before + change);
      put('inventory_ledger', `demo_${shop}_${id}`, {
        ownerUid: uid, inventoryId: `${uid}_local_demo_${key}`, type, movementType, quantity: change,
        stockBefore: before, stockAfter: before + change, unit: PRODUCTS[key][3], createdAt: time, ...extra,
      });
    };

    const opening = at(now, DAYS, 8);
    for (const key of Object.keys(PRODUCTS)) {
      const daily = PRODUCTS[key][6] * size;
      const left = LOW_AT_END.includes(key) ? Math.max(1, Math.round(daily * 0.8)) : Math.ceil(daily * 8) + 4;
      const start = Math.max(0, (need.get(key) || 0) + left - (arriving.get(key) || 0));
      stock.set(key, 0);
      // A delivery can come later than the sales it covers, so keep a reserve.
      ledger(`open_${key}`, key, 'Opening stock', 'opening_stock', start, opening);
    }

    for (const sale of planned) events.push({ time: at(now, sale.day, sale.hour, sale.minute), sale });
    for (const order of orders.filter((entry) => entry.status === 'Received')) {
      events.push({ time: at(now, order.days - 1, 8, 30), order });
    }
    events.sort((left, right) => left.time - right.time);

    const sold = new Map();
    let saleNumber = 0;
    for (const { time, sale, order } of events) {
      if (order) {
        order.items.forEach((item, index) => {
          const key = item.inventoryId.split('_local_demo_')[1];
          ledger(`${order.id}_${index}`, key, 'Order received', 'order_received', item.quantity, time, { orderId: order.id });
        });
        continue;
      }
      saleNumber += 1;
      const saleId = `demo_${shop}_sale${saleNumber}`;
      const items = [];
      for (const [key, wanted] of sale.bill) {
        const quantity = Math.min(wanted, stock.get(key));
        if (quantity <= 0) continue;
        const [productName, , , unit, cost, price] = PRODUCTS[key];
        items.push({
          inventoryId: `${uid}_local_demo_${key}`, productId: `local_demo_${key}`, productName, unit,
          quantity, unitPrice: price, lineTotal: quantity * price, unitCost: cost,
        });
        ledger(`sale${saleNumber}_${key}`, key, sale.index === 1 ? 'voice sale' : 'Sale', 'sale_out', -quantity, time, { saleId });
        const totals = sold.get(key) || { units: 0, count: 0 };
        sold.set(key, { units: totals.units + quantity, count: totals.count + 1, last: time });
      }
      if (items.length === 0) continue;
      const total = items.reduce((sum, item) => sum + item.lineTotal, 0);
      put('sales', saleId, {
        ownerUid: uid, idempotencyKey: saleId, payloadHash: `${SEED}-${saleId}`,
        source: sale.index === 1 ? 'voice' : 'manual', items, total,
        createdAt: time,
      });
    }

    for (const key of Object.keys(PRODUCTS)) {
      const [name, , , unit, cost, price, daily] = PRODUCTS[key];
      const totals = sold.get(key) || { units: 0, count: 0 };
      put('inventory', `${uid}_local_demo_${key}`, {
        ownerUid: uid, productId: `local_demo_${key}`, name, unit, quantity: stock.get(key),
        costPrice: cost, retailPrice: price, leadTimeDays: 2, minStock: Math.ceil(daily),
        safetyStock: Math.ceil(daily * size), fallbackDailyDemand: daily,
        totalUnitsSold: totals.units, salesCount: totals.count, ...(totals.last ? { lastSoldAt: totals.last } : {}),
        createdAt: opening, updatedAt: totals.last || opening,
      });
    }

    for (const order of orders) {
      const [, supplierName, , , , , , , deliveryCharge] = WHOLESALERS.find(([id]) => id === order.wholesaler);
      const supplierUid = uidOf(order.wholesaler);
      const placed = at(now, order.days, 10, 5 + shopIndex);
      const updated = order.status === 'Received' ? at(now, order.days - 1, 8, 30) : at(now, order.days, 13);
      const itemsTotal = money(order.items.reduce((sum, item) => sum + item.lineTotal, 0));
      const total = money(itemsTotal + deliveryCharge);
      const accepted = !['New', 'Rejected'].includes(order.status);
      put('orders', order.id, {
        buyerUid: uid, buyerName: ownerName, buyerBusinessName: businessName, buyerPhoneNumber: phone(200 + shopIndex),
        supplierUid, supplierName, items: order.items, itemsTotal, deliveryCharge, total,
        status: order.status, stockDeducted: accepted,
        deliveryAddress: [street, area, city, province].join(', '),
        notes: order.status === 'New' ? 'Please deliver before 12 pm.' : '', createdAt: placed, updatedAt: updated,
      });
      if (accepted) {
        const accountKey = `${order.wholesaler}/${shop}`;
        const account = wholesale.get(accountKey) || { total: 0, last: null };
        wholesale.set(accountKey, {
          ...account, supplierUid, uid, businessName, ownerName, shopIndex,
          total: money(account.total + total),
          ...(!account.last || placed > account.last ? { last: placed, lastOrderId: order.id } : {}),
        });
      }
      put('notifications', `demo_${order.id}_new`, {
        recipientUid: supplierUid, type: 'new_order', title: 'New order',
        body: `${businessName} ordered ${order.items.length} product(s) for Rs. ${total}.`,
        orderId: order.id, read: order.status !== 'New', createdAt: placed,
      });
      if (order.status !== 'New' && order.status !== 'Received') {
        put('notifications', `demo_${order.id}_status`, {
          recipientUid: uid, type: 'order_status', title: `Order ${order.status.toLowerCase()}`,
          body: `${supplierName} changed your order to ${order.status}.`,
          orderId: order.id, read: order.status === 'Rejected', createdAt: updated,
        });
      }
    }
  });

  for (const [key, account] of wholesale) {
    const paid = Math.round((account.total * 0.7) / 500) * 500;
    const id = `${account.supplierUid}_${account.uid}`;
    const paidAt = at(now, 3, 16, account.shopIndex);
    put('customers', id, {
      ownerUid: account.supplierUid, buyerUid: account.uid, customerType: 'wholesale',
      businessName: account.businessName, contactName: account.ownerName, phoneNumber: phone(200 + account.shopIndex),
      lastOrderId: account.lastOrderId, lastOrderAt: account.last, totalPurchases: account.total,
      totalPaid: paid, lastPayment: paid, lastPaymentAt: paidAt, updatedAt: paidAt,
    });
    put('customer_payments', `demo_pay_${key.replace('/', '_')}`, {
      ownerUid: account.supplierUid, buyerUid: account.uid, customerType: 'wholesale', customerId: id,
      amount: paid, method: 'Bank transfer', reference: `TRF-${1000 + account.shopIndex}`, paidAt, createdAt: paidAt,
    });
  }
  for (const product of products.values()) put('products', product.id, product.data);
  return { documents, accounts };
}

function countByCollection(documents) {
  const counts = {};
  for (const key of documents.keys()) {
    const name = key.split('/')[0];
    counts[name] = (counts[name] || 0) + 1;
  }
  return counts;
}

function findServiceAccount() {
  if (process.env.FIREBASE_SERVICE_ACCOUNT) return JSON.parse(process.env.FIREBASE_SERVICE_ACCOUNT);
  const downloads = path.join(os.homedir(), 'Downloads');
  const name = (fs.existsSync(downloads) ? fs.readdirSync(downloads) : [])
    .find((entry) => /^supplierconnect-ead23-firebase-adminsdk-.*\.json$/.test(entry));
  if (!name) throw new Error('No Firebase service account key was found in Downloads.');
  return JSON.parse(fs.readFileSync(path.join(downloads, name), 'utf8'));
}

async function commitInBatches(db, entries, write) {
  for (let start = 0; start < entries.length; start += 400) {
    const batch = db.batch();
    for (const entry of entries.slice(start, start + 400)) write(batch, entry);
    await batch.commit();
    console.log(`  ${Math.min(start + 400, entries.length)} of ${entries.length}`);
  }
}

async function main() {
  const apply = process.argv.includes('--apply');
  const remove = process.argv.includes('--remove');
  const preview = buildDemoData();
  console.log('Demo data:', countByCollection(preview.documents), `total ${preview.documents.size}`);
  if (!apply && !remove) {
    console.log('Preview only. Nothing was written. Add --apply to write it.');
    return;
  }

  const admin = require('firebase-admin');
  const emulator = Boolean(process.env.FIRESTORE_EMULATOR_HOST);
  admin.initializeApp(emulator
    ? { projectId: PROJECT_ID }
    : { projectId: PROJECT_ID, credential: admin.credential.cert(findServiceAccount()) });
  const db = admin.firestore();

  if (remove) {
    for (const name of Object.keys(countByCollection(preview.documents))) {
      const found = await db.collection(name).where('demoSeed', '==', SEED).get();
      console.log(`Deleting ${found.size} from ${name}`);
      await commitInBatches(db, found.docs, (batch, doc) => batch.delete(doc.ref));
    }
    for (const account of preview.accounts) {
      const user = await admin.auth().getUserByEmail(account.email).catch(() => null);
      if (user) await admin.auth().deleteUser(user.uid);
    }
    return;
  }

  // One password for all demo accounts. It is made here, saved only on this
  // computer, and ignored by git.
  const file = path.join(__dirname, '..', '..', 'demo_accounts.txt');
  const saved = fs.existsSync(file)
    ? fs.readFileSync(file, 'utf8').match(/^Password: (.+)$/m)?.[1].trim()
    : null;
  const password = saved || `Demo${randomBytes(4).toString('hex')}7`;
  const uids = new Map();
  for (const account of preview.accounts) {
    const existing = await admin.auth().getUserByEmail(account.email).catch((error) => {
      if (error.code === 'auth/user-not-found') return null;
      throw error;
    });
    const details = { password, displayName: account.name };
    const user = existing
      ? await admin.auth().updateUser(existing.uid, details)
      : await admin.auth().createUser({ email: account.email, ...details });
    uids.set(account.id, user.uid);
  }
  const { documents, accounts } = buildDemoData({ uidOf: (id) => uids.get(id) });
  // Left over from an earlier run on another day.
  for (const name of Object.keys(countByCollection(documents))) {
    const found = await db.collection(name).where('demoSeed', '==', SEED).get();
    const stale = found.docs.filter((doc) => !documents.has(`${name}/${doc.id}`));
    if (stale.length > 0) await commitInBatches(db, stale, (batch, doc) => batch.delete(doc.ref));
  }
  console.log('Writing...');
  await commitInBatches(db, [...documents.entries()], (batch, [key, data]) => batch.set(db.doc(key), data));
  fs.writeFileSync(file, [
    'Supplier Connect demo accounts. Test data only.',
    `Password: ${password}`, '',
    ...accounts.map((account) => `${account.role.padEnd(12)} ${account.email.padEnd(38)} ${account.businessName}`), '',
  ].join('\r\n'));
  console.log(`Done. The logins are in ${path.basename(file)}.`);
}

if (require.main === module) {
  main().then(() => process.exit(0)).catch((error) => {
    console.error('FAILED:', error.message);
    process.exit(1);
  });
}

module.exports = { buildDemoData, countByCollection };
