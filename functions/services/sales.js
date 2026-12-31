const { createHash } = require('node:crypto');
const { FieldValue } = require('firebase-admin/firestore');

const { HttpError } = require('../utils/httpError');

const SOURCES = new Set(['manual', 'voice']);

function normalizeItems(items) {
  if (!Array.isArray(items) || items.length === 0 || items.length > 50) {
    throw new Error('Choose between 1 and 50 sale items.');
  }

  const quantities = new Map();
  for (const item of items) {
    if (
      typeof item?.inventoryId !== 'string' ||
      !item.inventoryId.trim() ||
      item.inventoryId.includes('/') ||
      !Number.isSafeInteger(item.quantity) ||
      item.quantity <= 0
    ) {
      throw new Error('Each item needs an inventory product and a positive whole-number quantity.');
    }

    const inventoryId = item.inventoryId.trim();
    let unit = null;
    if (item.unit != null) {
      if (typeof item.unit !== 'string' || !item.unit.trim() || item.unit.trim().length > 32) {
        throw new Error('Sale unit must be a non-empty string.');
      }
      unit = item.unit.trim();
    }
    let packageSize = null;
    if (item.packageSize != null) {
      if (typeof item.packageSize !== 'number' || !Number.isFinite(item.packageSize) || item.packageSize <= 0) {
        throw new Error('Package size must be a positive number.');
      }
      packageSize = item.packageSize;
    }

    const existing = quantities.get(inventoryId);
    if (existing) {
      existing.quantity += item.quantity;
      if (!Number.isSafeInteger(existing.quantity)) {
        throw new Error('The combined item quantity is too large.');
      }
      if (item.unitPrice != null && item.unitPrice !== existing.unitPrice) {
        throw new Error('A product cannot have multiple prices in one sale.');
      }
      if (unit != null && existing.unit != null && unit.toLowerCase() !== existing.unit.toLowerCase()) {
        throw new Error('A product cannot have multiple units in one sale.');
      }
      if (unit != null && existing.unit == null) {
        existing.unit = unit;
      }
      if (packageSize != null && existing.packageSize != null && packageSize !== existing.packageSize) {
        throw new Error('A product cannot have multiple package sizes in one sale.');
      }
      if (packageSize != null && existing.packageSize == null) {
        existing.packageSize = packageSize;
      }
    } else {
      if (
        item.unitPrice != null &&
        (typeof item.unitPrice !== 'number' ||
          !Number.isFinite(item.unitPrice) ||
          item.unitPrice <= 0)
      ) {
        throw new Error('Sale prices must be positive numbers.');
      }
      quantities.set(inventoryId, {
        quantity: item.quantity,
        unitPrice: item.unitPrice,
        unit,
        packageSize,
      });
    }
  }
  return quantities;
}

function createSalesService(db) {
  return async function confirmSale({ shopUid, saleId, items, source }) {
    if (
      typeof shopUid !== 'string' ||
      !shopUid ||
      typeof saleId !== 'string' ||
      !/^[A-Za-z0-9_-]{1,128}$/.test(saleId)
    ) {
      throw new Error('A valid shop and sale ID are required.');
    }
    if (!SOURCES.has(source)) throw new Error('Sale source is invalid.');

    const quantities = normalizeItems(items);
    if ([...quantities.values()].some((item) => item.unitPrice == null)) {
      throw new Error('Each sale item needs a sale price.');
    }
    const payloadHash = createHash('sha256')
      .update(JSON.stringify({
        source,
        items: [...quantities.entries()]
          .sort(([left], [right]) => left.localeCompare(right))
          .map(([inventoryId, item]) => ({
            inventoryId,
            quantity: item.quantity,
            unitPrice: item.unitPrice ?? null,
            unit: item.unit ?? null,
            packageSize: item.packageSize ?? null,
          })),
      }))
      .digest('hex');
    const saleRef = db.collection('sales').doc(saleId);

    return db.runTransaction(async (transaction) => {
      const existingSale = await transaction.get(saleRef);
      if (existingSale.exists) {
        const sale = existingSale.data();
        if (
          sale.ownerUid !== shopUid ||
          sale.source !== source ||
          sale.payloadHash !== payloadHash
        ) {
          throw new Error('This sale ID has already been used.');
        }
        return { saleId, duplicate: true, total: sale.total };
      }

      const inventoryById = new Map();
      for (const inventoryId of quantities.keys()) {
        const ref = db.collection('inventory').doc(inventoryId);
        const snapshot = await transaction.get(ref);
        const inventory = snapshot.exists ? snapshot.data() : null;
        if (!inventory || inventory.ownerUid !== shopUid) {
          throw new Error(`Inventory product ${inventoryId} was not found for this shop.`);
        }
        inventoryById.set(inventoryId, { ref, data: inventory });
      }

      const saleItems = [];
      const affectedProducts = [];
      let total = 0;
      const now = FieldValue.serverTimestamp();

      for (const [inventoryId, requested] of quantities) {
        const inventory = inventoryById.get(inventoryId);
        const stock = inventory.data.quantity;
        if (!Number.isSafeInteger(stock) || stock < requested.quantity) {
          throw new Error(`Not enough stock for ${inventory.data.name || inventoryId}.`);
        }
        const totalUnitsSold = (Number.isSafeInteger(inventory.data.totalUnitsSold)
          ? inventory.data.totalUnitsSold
          : 0) + requested.quantity;
        const salesCount = (Number.isSafeInteger(inventory.data.salesCount)
          ? inventory.data.salesCount
          : 0) + 1;
        if (!Number.isSafeInteger(totalUnitsSold) || !Number.isSafeInteger(salesCount)) {
          throw new Error(`Sales statistics for ${inventory.data.name || inventoryId} exceeded the supported range.`);
        }
        const unitPrice = requested.unitPrice;
        if (!Number.isFinite(unitPrice) || unitPrice < 0) {
          throw new Error(`Sale price for ${inventory.data.name || inventoryId} is invalid.`);
        }
        const retailPrice =
          Number.isFinite(inventory.data.retailPrice) && inventory.data.retailPrice > 0
            ? inventory.data.retailPrice
            : null;
        // A voice sale always uses the saved retail price. In a manual sale the
        // owner may give a discount, which is kept on the record.
        if (source === 'voice' && retailPrice !== unitPrice) {
          throw new HttpError(
            409,
            retailPrice == null
              ? `Set a retail price for ${inventory.data.name || inventoryId} first.`
              : `The retail price of ${inventory.data.name || inventoryId} is now Rs. ${retailPrice}. Preview the sale again.`,
          );
        }
        const lineTotal = requested.quantity * unitPrice;
        if (!Number.isFinite(lineTotal) || !Number.isFinite(total + lineTotal)) {
          throw new Error('Sale total is too large.');
        }
        total += lineTotal;

        const inventoryUnit =
          typeof inventory.data.unit === 'string' && inventory.data.unit.trim()
            ? inventory.data.unit.trim()
            : 'unit';
        if (
          requested.unit != null &&
          requested.unit.toLowerCase() !== inventoryUnit.toLowerCase()
        ) {
          throw new Error(
            `Unit mismatch for ${inventory.data.name || inventoryId}: expected ${inventoryUnit}, got ${requested.unit}.`,
          );
        }
        const inventoryPackageSize =
          Number.isFinite(inventory.data.packageSize) && inventory.data.packageSize > 0
            ? inventory.data.packageSize
            : null;
        if (
          requested.packageSize != null &&
          inventoryPackageSize != null &&
          requested.packageSize !== inventoryPackageSize
        ) {
          throw new Error(
            `Package size mismatch for ${inventory.data.name || inventoryId}: expected ${inventoryPackageSize}, got ${requested.packageSize}.`,
          );
        }

        const productId = inventory.data.productId ||
          (inventoryId.startsWith(`${shopUid}_`)
            ? inventoryId.slice(`${shopUid}_`.length)
            : inventoryId);
        const resolvedPackageSize = inventoryPackageSize ?? requested.packageSize;
        saleItems.push({
          inventoryId,
          productId,
          productName: inventory.data.name || inventory.data.productName || productId,
          unit: inventoryUnit,
          ...(resolvedPackageSize != null ? { packageSize: resolvedPackageSize } : {}),
          quantity: requested.quantity,
          unitPrice,
          lineTotal,
          ...(retailPrice != null && retailPrice !== unitPrice ? { retailPrice } : {}),
          ...(Number.isFinite(inventory.data.costPrice) && inventory.data.costPrice > 0
            ? { unitCost: inventory.data.costPrice }
            : {}),
        });

        const updatedStock = stock - requested.quantity;
        transaction.update(inventory.ref, {
          quantity: updatedStock,
          totalUnitsSold,
          salesCount,
          lastSoldAt: now,
          updatedAt: now,
        });

        affectedProducts.push({
          inventoryId,
          productId,
          productName: inventory.data.name || inventory.data.productName || productId,
          unit: inventoryUnit,
          currentStock: updatedStock,
          inventoryData: {
            ...inventory.data,
            quantity: updatedStock,
            totalUnitsSold,
            salesCount,
          },
        });

        const ledgerRef = db.collection('inventory_ledger').doc();
        transaction.set(ledgerRef, {
          ownerUid: shopUid,
          inventoryId,
          saleId,
          type: source === 'voice' ? 'voice sale' : 'Sale',
          movementType: 'sale_out',
          quantity: -requested.quantity,
          stockBefore: stock,
          stockAfter: stock - requested.quantity,
          unit: inventoryUnit,
          createdAt: now,
        });
      }

      transaction.create(saleRef, {
        ownerUid: shopUid,
        idempotencyKey: saleId,
        payloadHash,
        source,
        items: saleItems,
        total,
        createdAt: now,
      });
      return { saleId, duplicate: false, total, affectedProducts };
    });
  };
}

module.exports = { createSalesService, normalizeItems };
