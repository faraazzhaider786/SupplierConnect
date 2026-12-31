function normalizeName(value) {
  return typeof value === 'string'
    ? value.trim().replace(/\s+/g, ' ').toLowerCase()
    : '';
}

const { ORDER_STATUS, normalizeOrderStatus } = require('../utils/orderStatus');

const MIN_RATED_ORDERS = 3;

// Share of finished orders the wholesaler completed. It comes from order
// history only, so a wholesaler cannot set its own score.
function calculateReliability(orders) {
  let completed = 0;
  let rejected = 0;
  for (const order of orders) {
    const status = normalizeOrderStatus(order.status);
    if ([ORDER_STATUS.DELIVERED, ORDER_STATUS.PARTIALLY_RECEIVED, ORDER_STATUS.RECEIVED].includes(status)) {
      completed += 1;
    } else if (
      status === ORDER_STATUS.REJECTED ||
      (status === ORDER_STATUS.CANCELLED &&
        (order.cancelledBy === 'wholesaler' || order.closedShort === true))
    ) {
      rejected += 1;
    }
  }
  const finished = completed + rejected;
  return finished >= MIN_RATED_ORDERS
    ? Math.round((completed / finished) * 100)
    : null;
}

function createSupplierService(db) {
  // [cache] is shared by all products of one agent run, so the catalogue and
  // each wholesaler are read from the database only once.
  return async function getCandidatesForProduct({
    productId,
    productName,
    unit,
  }, cache = {}) {
    cache.products ??= db
      .collection('products')
      .where('available', '==', true)
      .get();
    cache.suppliers ??= new Map();
    const productsSnap = await cache.products;

    const targetName = normalizeName(productName);
    const matchingDocs = productsSnap.docs.filter((doc) => {
      const data = doc.data() || {};
      if (productId && doc.id === productId) return true;
      if (targetName && normalizeName(data.name) === targetName) return true;
      return false;
    });

    const supplierUids = [
      ...new Set(matchingDocs.map((doc) => doc.data()?.ownerUid).filter(Boolean)),
    ];

    const supplierProfiles = new Map();
    const reliabilityByUid = new Map();
    await Promise.all(
      supplierUids.map(async (uid) => {
        if (!cache.suppliers.has(uid)) {
          cache.suppliers.set(uid, Promise.all([
            db.collection('users').doc(uid).get(),
            db.collection('orders').where('supplierUid', '==', uid).limit(300).get(),
          ]));
        }
        const [userDoc, orders] = await cache.suppliers.get(uid);
        reliabilityByUid.set(uid, calculateReliability(orders.docs.map((doc) => doc.data() || {})));
        if (userDoc.exists) {
          supplierProfiles.set(uid, userDoc.data() || {});
        }
      }),
    );

    return matchingDocs.map((doc) => {
      const data = doc.data() || {};
      const supplierProfile = supplierProfiles.get(data.ownerUid) || {};
      return {
        supplierUid: data.ownerUid,
        supplierName:
          supplierProfile.businessName ||
          data.ownerName ||
          supplierProfile.name ||
          'Wholesaler',
        productId: doc.id,
        productName: data.name || productName || doc.id,
        unit: data.unit || unit || 'unit',
        unitPrice: data.price,
        availableStock: data.stock,
        minimumOrder: data.minimumOrder,
        leadTimeDays: data.leadTimeDays,
        available: data.available === true,
        reliabilityScore: reliabilityByUid.get(data.ownerUid) ?? null,
        deliveryCharge:
          typeof supplierProfile.deliveryCharge === 'number'
            ? supplierProfile.deliveryCharge
            : null,
        serviceCities: Array.isArray(supplierProfile.serviceCities)
          ? supplierProfile.serviceCities
          : null,
      };
    });
  };
}

module.exports = { calculateReliability, createSupplierService };
