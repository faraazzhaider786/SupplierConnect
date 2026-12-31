const { FieldValue } = require('firebase-admin/firestore');
const { HttpError } = require('../utils/httpError');
const { normalizeProductText } = require('../utils/productMatching');

const ADJUSTMENT_TYPES = Object.freeze({
  damaged: 'Damaged stock',
  adjustment: 'Stock correction',
});

function requestId(value) {
  if (typeof value !== 'string' || !/^[A-Za-z0-9_-]{1,100}$/.test(value)) {
    throw new HttpError(400, 'A valid request ID is required.');
  }
  return value;
}

function optionalNumber(value, label, { integer = false, positive = false } = {}) {
  if (value == null) return null;
  if (
    typeof value !== 'number' ||
    !Number.isFinite(value) ||
    value > 1e9 ||
    (positive ? value <= 0 : value < 0) ||
    (integer && !Number.isSafeInteger(value))
  ) {
    throw new HttpError(
      400,
      `${label} must be ${integer ? 'a whole number' : 'a number'} ${positive ? 'above 0' : 'of 0 or more'}.`,
    );
  }
  return value;
}

function readSettings(input = {}) {
  const settings = {
    retailPrice: optionalNumber(input.retailPrice, 'Retail price', { positive: true }),
    minStock: optionalNumber(input.minStock, 'Minimum stock', { integer: true }),
    safetyStock: optionalNumber(input.safetyStock, 'Safety stock', { integer: true }),
    fallbackDailyDemand: optionalNumber(input.fallbackDailyDemand, 'Estimated daily sales'),
    orderMultiple: optionalNumber(input.orderMultiple, 'Order multiple', { integer: true }),
    maxStorageCapacity: optionalNumber(input.maxStorageCapacity, 'Storage limit', { integer: true }),
  };
  const provided = Object.fromEntries(
    Object.entries(settings).filter(([, value]) => value != null),
  );
  // Zero switches these two limits off.
  for (const key of ['orderMultiple', 'maxStorageCapacity']) {
    if (provided[key] === 0) provided[key] = null;
  }
  return provided;
}

function createInventoryService(db) {
  async function ownedItem(transaction, shopUid, inventoryId) {
    const ref = db.collection('inventory').doc(inventoryId);
    const snapshot = await transaction.get(ref);
    if (!snapshot.exists || snapshot.data().ownerUid !== shopUid) {
      throw new HttpError(404, 'Inventory product not found.');
    }
    return { ref, data: snapshot.data() };
  }

  return {
    async addProduct({ shopUid, id, name, unit, quantity, costPrice, settings }) {
      const localId = `local_${requestId(id)}`;
      const productName = typeof name === 'string' ? name.trim() : '';
      const productUnit = typeof unit === 'string' ? unit.trim() : '';
      if (!productName || productName.length > 120 || !productUnit || productUnit.length > 32) {
        throw new HttpError(400, 'Enter a product name and unit.');
      }
      const opening = optionalNumber(quantity ?? 0, 'Opening stock', { integer: true });
      const cost = optionalNumber(costPrice, 'Purchase cost');
      const cleanSettings = readSettings(settings);
      const inventoryId = `${shopUid}_${localId}`;
      const ref = db.collection('inventory').doc(inventoryId);

      return db.runTransaction(async (transaction) => {
        const snapshot = await transaction.get(ref);
        if (snapshot.exists) return { inventoryId, duplicate: true };
        const existing = await transaction.get(
          db.collection('inventory').where('ownerUid', '==', shopUid),
        );
        const clash = existing.docs.some((doc) => {
          const data = doc.data();
          return (
            normalizeProductText(data.name) === normalizeProductText(productName) &&
            normalizeProductText(data.unit) === normalizeProductText(productUnit)
          );
        });
        if (clash) {
          throw new HttpError(409, `${productName} (${productUnit}) is already in your inventory. Adjust its stock instead.`);
        }
        const now = FieldValue.serverTimestamp();
        transaction.create(ref, {
          ownerUid: shopUid,
          productId: localId,
          name: productName,
          unit: productUnit,
          quantity: opening,
          ...(cost != null ? { costPrice: cost } : {}),
          ...cleanSettings,
          leadTimeDays: 2,
          createdAt: now,
          updatedAt: now,
        });
        if (opening > 0) {
          transaction.create(db.collection('inventory_ledger').doc(`opening_${inventoryId}`), {
            ownerUid: shopUid,
            inventoryId,
            type: 'Opening stock',
            movementType: 'opening_stock',
            quantity: opening,
            stockBefore: 0,
            stockAfter: opening,
            unit: productUnit,
            createdAt: now,
          });
        }
        return { inventoryId, duplicate: false };
      });
    },

    async adjustStock({ shopUid, inventoryId, id, change, movementType, reason }) {
      const ledgerId = `adjust_${inventoryId}_${requestId(id)}`;
      if (!Number.isSafeInteger(change) || change === 0) {
        throw new HttpError(400, 'Enter a whole-number quantity to add or remove.');
      }
      if (!Object.hasOwn(ADJUSTMENT_TYPES, movementType)) {
        throw new HttpError(400, 'Choose damaged stock or stock correction.');
      }
      if (movementType === 'damaged' && change > 0) {
        throw new HttpError(400, 'Damaged stock can only be removed.');
      }
      return db.runTransaction(async (transaction) => {
        const ledgerRef = db.collection('inventory_ledger').doc(ledgerId);
        const previous = await transaction.get(ledgerRef);
        const item = await ownedItem(transaction, shopUid, inventoryId);
        if (previous.exists) return { inventoryId, quantity: item.data.quantity, duplicate: true };
        const stockBefore = Number.isSafeInteger(item.data.quantity) ? item.data.quantity : 0;
        const stockAfter = stockBefore + change;
        if (stockAfter < 0) {
          throw new HttpError(409, `Only ${stockBefore} in stock. Stock cannot go below zero.`);
        }
        const now = FieldValue.serverTimestamp();
        transaction.update(item.ref, { quantity: stockAfter, updatedAt: now });
        transaction.create(ledgerRef, {
          ownerUid: shopUid,
          inventoryId,
          type: ADJUSTMENT_TYPES[movementType],
          movementType,
          reason: typeof reason === 'string' ? reason.trim().slice(0, 200) : '',
          quantity: change,
          stockBefore,
          stockAfter,
          unit: item.data.unit || 'unit',
          createdAt: now,
        });
        return { inventoryId, quantity: stockAfter, duplicate: false };
      });
    },

    async updateSettings({ shopUid, inventoryId, settings }) {
      const cleanSettings = readSettings(settings);
      if (Object.keys(cleanSettings).length === 0) {
        throw new HttpError(400, 'Nothing to update.');
      }
      return db.runTransaction(async (transaction) => {
        const item = await ownedItem(transaction, shopUid, inventoryId);
        transaction.update(item.ref, {
          ...cleanSettings,
          updatedAt: FieldValue.serverTimestamp(),
        });
        return { inventoryId };
      });
    },
  };
}

module.exports = { createInventoryService };
