const { FieldValue } = require('firebase-admin/firestore');
const { HttpError } = require('../utils/httpError');
const {
  BUYER_TRANSITIONS,
  ORDER_STATUS,
  SUPPLIER_TRANSITIONS,
  normalizeOrderStatus,
} = require('../utils/orderStatus');
const { findInventoryMatch } = require('../utils/productMatching');
const { addNotification } = require('./notificationService');

const money = (value) => Number(value.toFixed(2));

function text(value, maxLength) {
  return typeof value === 'string' ? value.trim().slice(0, maxLength) : '';
}

function deliveryChargeOf(profile) {
  const charge = profile?.deliveryCharge;
  return typeof charge === 'number' && Number.isFinite(charge) && charge >= 0 ? charge : 0;
}

function readRequestedItems(items) {
  if (!Array.isArray(items) || items.length === 0 || items.length > 50) {
    throw new HttpError(400, 'An order needs between 1 and 50 products.');
  }
  const requested = new Map();
  for (const item of items) {
    if (
      typeof item?.productId !== 'string' ||
      !item.productId ||
      item.productId.includes('/') ||
      !Number.isSafeInteger(item.quantity) ||
      item.quantity <= 0 ||
      typeof item.unitPrice !== 'number' ||
      !Number.isFinite(item.unitPrice)
    ) {
      throw new HttpError(400, 'Each product needs a whole-number quantity and the price you reviewed.');
    }
    const existing = requested.get(item.productId);
    if (existing) {
      existing.quantity += item.quantity;
    } else {
      requested.set(item.productId, { quantity: item.quantity, unitPrice: item.unitPrice });
    }
  }
  return requested;
}

function quantitiesByProduct(items) {
  const quantities = new Map();
  for (const item of Array.isArray(items) ? items : []) {
    if (!item?.productId || !Number.isSafeInteger(item.quantity)) continue;
    quantities.set(item.productId, (quantities.get(item.productId) || 0) + item.quantity);
  }
  return quantities;
}

// The wholesale account after [amount] is taken off, or null when the shop has
// no account yet. Call it before the first write of a transaction.
async function readCustomerCredit(db, transaction, order, amount) {
  if (!(amount > 0) || !order.supplierUid) return null;
  const ref = db.collection('customers').doc(`${order.supplierUid}_${order.buyerUid}`);
  const customer = await transaction.get(ref);
  if (!customer.exists) return null;
  const purchases = Number(customer.data().totalPurchases) || 0;
  return { ref, totalPurchases: Math.max(0, money(purchases - amount)) };
}

function createOrderService(db) {
  return {
    async placeOrder({
      shopUid,
      orderId,
      supplierUid,
      items,
      deliveryAddress,
      notes,
      buyerBusinessName,
      phoneNumber,
      expectedTotal,
    }) {
      if (typeof orderId !== 'string' || !/^[A-Za-z0-9_-]{1,128}$/.test(orderId)) {
        throw new HttpError(400, 'A valid order ID is required.');
      }
      if (typeof supplierUid !== 'string' || !supplierUid || supplierUid.includes('/')) {
        throw new HttpError(400, 'Choose a wholesaler.');
      }
      const address = text(deliveryAddress, 300);
      const businessName = text(buyerBusinessName, 120);
      if (!address || !businessName) {
        throw new HttpError(400, 'Enter a delivery address and shop name.');
      }
      const requested = readRequestedItems(items);
      const orderRef = db.collection('orders').doc(orderId);

      return db.runTransaction(async (transaction) => {
        const existing = await transaction.get(orderRef);
        if (existing.exists) {
          if (existing.data()?.buyerUid !== shopUid) {
            throw new HttpError(409, 'This order ID has already been used.');
          }
          return { orderId, duplicate: true, total: existing.data().total };
        }

        const buyer = (await transaction.get(db.collection('users').doc(shopUid))).data() || {};
        const supplier = (await transaction.get(db.collection('users').doc(supplierUid))).data();
        if (supplier?.role !== 'Wholesaler') {
          throw new HttpError(404, 'This wholesaler was not found.');
        }
        const inventory = await transaction.get(
          db.collection('inventory').where('ownerUid', '==', shopUid),
        );
        const products = new Map();
        for (const productId of requested.keys()) {
          const snapshot = await transaction.get(db.collection('products').doc(productId));
          products.set(productId, snapshot.exists ? snapshot.data() : null);
        }

        let itemsTotal = 0;
        const orderItems = [];
        for (const [productId, request] of requested) {
          const product = products.get(productId);
          if (!product || product.ownerUid !== supplierUid || product.available !== true) {
            throw new HttpError(409, 'A product in your cart is no longer available. Remove it and try again.');
          }
          const price = product.price;
          if (typeof price !== 'number' || !Number.isFinite(price) || price <= 0) {
            throw new HttpError(409, `${product.name} has no valid price.`);
          }
          if (price !== request.unitPrice) {
            throw new HttpError(
              409,
              `The price of ${product.name} changed from Rs. ${request.unitPrice} to Rs. ${price}. Remove it and add it again to accept the new price.`,
            );
          }
          const minimum = Number.isSafeInteger(product.minimumOrder) ? product.minimumOrder : 1;
          if (request.quantity < minimum) {
            throw new HttpError(409, `The minimum order for ${product.name} is ${minimum} ${product.unit || 'units'}.`);
          }
          const stock = Number.isSafeInteger(product.stock) ? product.stock : 0;
          if (request.quantity > stock) {
            throw new HttpError(409, `Only ${stock} ${product.unit || 'units'} of ${product.name} are available.`);
          }
          const lineTotal = money(request.quantity * price);
          itemsTotal = money(itemsTotal + lineTotal);
          const match = findInventoryMatch(inventory.docs, {
            shopUid,
            productId,
            name: product.name,
            unit: product.unit,
          });
          orderItems.push({
            productId,
            inventoryId: match ? match.id : `${shopUid}_${productId}`,
            inventoryProductId: match ? match.data().productId || productId : productId,
            productName: product.name,
            unit: product.unit || 'unit',
            quantity: request.quantity,
            receivedQuantity: 0,
            unitPrice: price,
            lineTotal,
            leadTimeDays: Number.isSafeInteger(product.leadTimeDays) ? product.leadTimeDays : 2,
          });
        }

        const deliveryCharge = deliveryChargeOf(supplier);
        const total = money(itemsTotal + deliveryCharge);
        if (expectedTotal != null && money(Number(expectedTotal)) !== total) {
          throw new HttpError(409, `The order total is now Rs. ${total}. Review the cart and confirm again.`);
        }

        const now = FieldValue.serverTimestamp();
        transaction.create(orderRef, {
          buyerUid: shopUid,
          buyerName: buyer.name || '',
          buyerBusinessName: businessName,
          buyerPhoneNumber: text(phoneNumber, 30) || buyer.phoneNumber || '',
          supplierUid,
          supplierName: supplier.businessName || supplier.name || 'Wholesaler',
          items: orderItems,
          itemsTotal,
          deliveryCharge,
          total,
          status: ORDER_STATUS.NEW,
          stockDeducted: false,
          deliveryAddress: address,
          notes: text(notes, 500),
          createdAt: now,
          updatedAt: now,
        });
        addNotification(db, transaction, {
          recipientUid: supplierUid,
          type: 'new_order',
          title: 'New order',
          body: `${businessName} ordered ${orderItems.length} product(s) for Rs. ${total}.`,
          orderId,
        });
        return { orderId, duplicate: false, total };
      });
    },

    async changeStatus({ uid, orderId, status }) {
      if (!Object.values(ORDER_STATUS).includes(status)) {
        throw new HttpError(400, 'Unknown order status.');
      }
      const orderRef = db.collection('orders').doc(orderId);

      return db.runTransaction(async (transaction) => {
        const snapshot = await transaction.get(orderRef);
        const order = snapshot.exists ? snapshot.data() : null;
        if (!order || (order.supplierUid !== uid && order.buyerUid !== uid)) {
          throw new HttpError(404, 'Order not found.');
        }
        const isSupplier = order.supplierUid === uid;
        const current = normalizeOrderStatus(order.status);
        if (current === status) return { orderId, status, duplicate: true };
        const allowed = (isSupplier ? SUPPLIER_TRANSITIONS : BUYER_TRANSITIONS)[current] || [];
        if (!allowed.includes(status)) {
          throw new HttpError(409, `An order that is ${current} cannot be changed to ${status}.`);
        }

        // Stock leaves the wholesaler once, when the order is accepted. Orders
        // accepted by an earlier version are deducted when they are delivered.
        const deductStock =
          order.stockDeducted !== true &&
          (status === ORDER_STATUS.CONFIRMED || status === ORDER_STATUS.DELIVERED);
        const stockUpdates = [];
        if (deductStock) {
          for (const [productId, quantity] of quantitiesByProduct(order.items)) {
            const ref = db.collection('products').doc(productId);
            const product = await transaction.get(ref);
            const stock = product.exists ? product.data().stock : null;
            if (!Number.isSafeInteger(stock) || stock < quantity) {
              const item = order.items.find((entry) => entry.productId === productId);
              throw new HttpError(
                409,
                `Not enough stock of ${item?.productName || 'a product'}: ${quantity} ordered, ${stock || 0} available.`,
              );
            }
            stockUpdates.push({ ref, stock: stock - quantity });
          }
        }

        // Cancelling an accepted order undoes what accepting it did.
        const undoAcceptance =
          status === ORDER_STATUS.CANCELLED && current !== ORDER_STATUS.NEW;
        let customerCredit = null;
        if (undoAcceptance) {
          if (order.stockDeducted === true) {
            for (const [productId, quantity] of quantitiesByProduct(order.items)) {
              const ref = db.collection('products').doc(productId);
              const product = await transaction.get(ref);
              if (!product.exists) continue;
              stockUpdates.push({ ref, stock: (Number(product.data().stock) || 0) + quantity });
            }
          }
          customerCredit = await readCustomerCredit(db, transaction, order, Number(order.total) || 0);
        }

        const now = FieldValue.serverTimestamp();
        if (customerCredit) {
          transaction.update(customerCredit.ref, {
            totalPurchases: customerCredit.totalPurchases,
            updatedAt: now,
          });
        }
        for (const { ref, stock } of stockUpdates) {
          transaction.update(ref, { stock, updatedAt: now });
        }
        if (status === ORDER_STATUS.CONFIRMED) {
          transaction.set(
            db.collection('customers').doc(`${order.supplierUid}_${order.buyerUid}`),
            {
              ownerUid: order.supplierUid,
              buyerUid: order.buyerUid,
              customerType: 'wholesale',
              businessName: order.buyerBusinessName || order.buyerName || 'Customer',
              contactName: order.buyerName || '',
              phoneNumber: order.buyerPhoneNumber || '',
              lastOrderId: orderId,
              lastOrderAt: order.createdAt || now,
              totalPurchases: FieldValue.increment(Number(order.total) || 0),
              updatedAt: now,
            },
            { merge: true },
          );
        }
        transaction.update(orderRef, {
          status,
          ...(deductStock ? { stockDeducted: true } : {}),
          ...(undoAcceptance ? { stockDeducted: false } : {}),
          ...(status === ORDER_STATUS.CANCELLED
            ? { cancelledBy: isSupplier ? 'wholesaler' : 'shop' }
            : {}),
          updatedAt: now,
        });
        addNotification(db, transaction, {
          recipientUid: isSupplier ? order.buyerUid : order.supplierUid,
          type: 'order_status',
          title: `Order ${status.toLowerCase()}`,
          body: isSupplier
            ? `${order.supplierName || 'The wholesaler'} changed your order to ${status}.`
            : `${order.buyerBusinessName || 'The shop'} cancelled an order.`,
          orderId,
        });
        return { orderId, status, duplicate: false };
      });
    },
  };
}

module.exports = { createOrderService, deliveryChargeOf, readCustomerCredit };
