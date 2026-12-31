const { FieldValue } = require('firebase-admin/firestore');
const { HttpError } = require('../utils/httpError');
const {
  ORDER_STATUS,
  RECEIVABLE_STATUSES,
  normalizeOrderStatus,
} = require('../utils/orderStatus');
const { findInventoryMatch } = require('../utils/productMatching');
const { deliveryChargeOf, readCustomerCredit } = require('./orderService');
const { addNotification } = require('./notificationService');

const roundMoney = (value) => Number(Math.max(0, value).toFixed(2));

// What an order that is being closed is short of, and what that is worth. The
// delivery charge is still due unless nothing arrived at all.
function readShortfall(order, orderItems, receivedByProduct) {
  const missing = new Map();
  const arriving = new Map(receivedByProduct);
  let amount = 0;
  let received = 0;
  for (const item of orderItems) {
    const before = Number.isSafeInteger(item.receivedQuantity) ? item.receivedQuantity : 0;
    const open = Math.max(0, (Number.isSafeInteger(item.quantity) ? item.quantity : 0) - before);
    const now = Math.min(open, arriving.get(item.productId) || 0);
    arriving.set(item.productId, (arriving.get(item.productId) || 0) - now);
    received += before + now;
    if (open > now) {
      missing.set(item.productId, (missing.get(item.productId) || 0) + open - now);
      amount += (open - now) * (Number(item.unitPrice) || 0);
    }
  }
  const nothingReceived = received === 0;
  return {
    missing,
    nothingReceived,
    amount: nothingReceived ? Number(order.total) || 0 : roundMoney(amount),
  };
}

function createPurchaseOrderService(db, { notifier } = {}) {
  return {
    async approveAndExecuteProposal({
      shopUid,
      proposalId,
      expectedVersion,
    }) {
      if (!shopUid || !proposalId || !Number.isSafeInteger(expectedVersion)) {
        throw new Error('Shop ID, proposal ID, and exact proposal version are required.');
      }

      const proposalRef = db.collection('reorderProposals').doc(proposalId);
      const userRef = db.collection('users').doc(shopUid);

      const txResult = await db.runTransaction(async (transaction) => {
        const proposalSnap = await transaction.get(proposalRef);
        if (!proposalSnap.exists) {
          throw new Error('Proposal not found.');
        }
        const proposal = proposalSnap.data() || {};
        if (proposal.shopUid !== shopUid) {
          throw new Error('You do not own this proposal.');
        }

        if (proposal.status === 'executed' && proposal.approvedVersion === expectedVersion) {
          return {
            duplicate: true,
            proposalId,
            version: proposal.version,
            purchaseOrderIds: proposal.purchaseOrderIds || [],
            outboxEntries: [],
          };
        }

        if (proposal.status !== 'pending_approval') {
          throw new Error(`Proposal cannot be approved in status "${proposal.status}".`);
        }
        if (proposal.version !== expectedVersion) {
          throw new Error(
            `Proposal version mismatch: expected v${proposal.version}, received v${expectedVersion}. Refresh and review the latest version.`,
          );
        }

        const expiresMillis =
          typeof proposal.expiresAt?.toMillis === 'function'
            ? proposal.expiresAt.toMillis()
            : proposal.expiresAt instanceof Date
              ? proposal.expiresAt.getTime()
              : null;
        if (expiresMillis != null && expiresMillis < Date.now()) {
          throw new Error('Proposal has expired. Run replenishment again.');
        }

        const items = Array.isArray(proposal.items) ? proposal.items : [];
        if (items.length === 0) {
          throw new Error('Proposal has no items to order.');
        }

        const userSnap = await transaction.get(userRef);
        const shopProfile = userSnap.exists ? userSnap.data() || {} : {};
        const address = shopProfile.address || {};
        const deliveryAddress = [address.street, address.area, address.city, address.province]
          .filter(Boolean)
          .join(', ') || 'Shop address on file';

        const productSnaps = new Map();
        for (const item of items) {
          const prodId = item.selectedSupplierProductId || item.productId;
          if (!prodId) {
            throw new Error(`Missing supplier product ID for ${item.productName}.`);
          }
          if (!productSnaps.has(prodId)) {
            const snap = await transaction.get(db.collection('products').doc(prodId));
            productSnaps.set(prodId, snap);
          }
        }

        const deliveryCharges = new Map();
        for (const supplierUid of new Set(items.map((item) => item.selectedSupplierUid))) {
          const supplierSnap = await transaction.get(db.collection('users').doc(supplierUid));
          deliveryCharges.set(supplierUid, deliveryChargeOf(supplierSnap.data()));
        }
        for (const item of items) {
          const approvedCharge = item.deliveryCharge || 0;
          const currentCharge = deliveryCharges.get(item.selectedSupplierUid);
          if (approvedCharge !== currentCharge) {
            throw new Error(
              `Supplier price changed: delivery from ${item.selectedSupplierName} is now Rs. ${currentCharge} (was Rs. ${approvedCharge}). Renewed approval is required.`,
            );
          }
        }

        const orderedByProduct = new Map();
        for (const item of items) {
          const prodId = item.selectedSupplierProductId || item.productId;
          orderedByProduct.set(
            prodId,
            (orderedByProduct.get(prodId) || 0) + (item.recommendedQuantity || 0),
          );
        }

        const bySupplier = new Map();
        for (const item of items) {
          const prodId = item.selectedSupplierProductId || item.productId;
          const prodSnap = productSnaps.get(prodId);
          const prod = prodSnap?.exists ? prodSnap.data() : null;
          if (!prod || prod.available !== true || prod.ownerUid !== item.selectedSupplierUid) {
            throw new Error(`Product ${item.productName} is no longer available from ${item.selectedSupplierName}.`);
          }
          if (prod.price !== item.unitPrice) {
            throw new Error(
              `Supplier price changed for ${item.productName} (was ${item.unitPrice}, now ${prod.price}). Renewed approval is required.`,
            );
          }
          const qty = item.recommendedQuantity;
          if (!Number.isSafeInteger(qty) || qty <= 0) {
            throw new Error(`Invalid approved quantity for ${item.productName}.`);
          }
          const moq = Number.isFinite(prod.minimumOrder) ? prod.minimumOrder : 1;
          if (qty < moq) {
            throw new Error(`Approved quantity for ${item.productName} is below supplier MOQ (${moq}).`);
          }
          const availStock = Number.isFinite(prod.stock) ? prod.stock : 0;
          if (availStock < orderedByProduct.get(prodId)) {
            throw new Error(
              `Insufficient supplier stock for ${item.productName} (requested ${qty}, available ${availStock}). Renewed approval is required.`,
            );
          }

          const supplierUid = item.selectedSupplierUid;
          if (!bySupplier.has(supplierUid)) {
            bySupplier.set(supplierUid, {
              supplierUid,
              supplierName: item.selectedSupplierName || prod.ownerName || 'Wholesaler',
              items: [],
              total: 0,
            });
          }
          const group = bySupplier.get(supplierUid);
          const lineTotal = Number((qty * prod.price).toFixed(2));
          group.items.push({
            productId: prodId,
            ...(item.inventoryId ? { inventoryId: item.inventoryId } : {}),
            inventoryProductId: item.productId,
            productName: item.productName,
            unit: item.unit || prod.unit || 'unit',
            quantity: qty,
            receivedQuantity: 0,
            unitPrice: prod.price,
            lineTotal,
            leadTimeDays: Number.isFinite(prod.leadTimeDays) ? prod.leadTimeDays : 2,
          });
          group.total = Number((group.total + lineTotal).toFixed(2));
        }

        const poRefsAndSnaps = new Map();
        for (const [supplierUid, group] of bySupplier.entries()) {
          group.deliveryCharge = deliveryCharges.get(supplierUid);
          group.itemsTotal = group.total;
          group.total = Number((group.itemsTotal + group.deliveryCharge).toFixed(2));
          const poId = `${proposalId}_v${expectedVersion}_${supplierUid}`;
          const poRef = db.collection('orders').doc(poId);
          const outboxRef = db.collection('notificationOutbox').doc(poId);
          const [existingPo, existingOutbox] = await Promise.all([
            transaction.get(poRef),
            transaction.get(outboxRef),
          ]);
          poRefsAndSnaps.set(supplierUid, {
            poId,
            poRef,
            outboxRef,
            existingPo,
            existingOutbox,
          });
        }

        const now = FieldValue.serverTimestamp();
        const purchaseOrderIds = [];
        const outboxEntries = [];

        for (const [supplierUid, group] of bySupplier.entries()) {
          const {
            poId,
            poRef,
            outboxRef,
            existingPo,
            existingOutbox,
          } = poRefsAndSnaps.get(supplierUid);

          if (!existingPo.exists) {
            transaction.create(poRef, {
              buyerUid: shopUid,
              buyerName: shopProfile.name || '',
              buyerBusinessName: shopProfile.businessName || '',
              buyerPhoneNumber: shopProfile.phoneNumber || '',
              supplierUid,
              supplierName: group.supplierName,
              proposalId,
              proposalVersion: expectedVersion,
              items: group.items,
              itemsTotal: group.itemsTotal,
              deliveryCharge: group.deliveryCharge,
              total: group.total,
              status: ORDER_STATUS.NEW,
              stockDeducted: false,
              deliveryAddress,
              notes: `AI Replenishment Proposal ${proposalId} (v${expectedVersion})`,
              createdAt: now,
              updatedAt: now,
            });
            addNotification(db, transaction, {
              recipientUid: supplierUid,
              type: 'new_order',
              title: 'New order',
              body: `${shopProfile.businessName || shopProfile.name || 'A shop'} ordered ${group.items.length} product(s) for Rs. ${group.total}.`,
              orderId: poId,
            });
          }
          purchaseOrderIds.push(poId);

          if (!existingOutbox.exists) {
            const outboxPayload = {
              orderId: poId,
              proposalId,
              shopUid,
              recipientUid: supplierUid,
              recipientName: group.supplierName,
              type: 'purchase_order_created',
              status: 'pending',
              attempts: 0,
              createdAt: now,
              updatedAt: now,
            };
            transaction.create(outboxRef, outboxPayload);
            outboxEntries.push({ ref: outboxRef, ...outboxPayload });
          }
        }

        transaction.update(proposalRef, {
          status: 'executed',
          approvedVersion: expectedVersion,
          purchaseOrderIds,
          approvedAt: now,
          executedAt: now,
          updatedAt: now,
        });

        return {
          duplicate: false,
          proposalId,
          version: expectedVersion,
          purchaseOrderIds,
          outboxEntries,
        };
      });

      const notificationResults = [];
      for (const entry of txResult.outboxEntries) {
        try {
          if (typeof notifier !== 'function') {
            // No push sender is set up. The wholesaler sees the in-app
            // notification created with the order.
            await entry.ref.update({
              status: 'in_app_only',
              updatedAt: FieldValue.serverTimestamp(),
            });
            notificationResults.push({ orderId: entry.orderId, status: 'in_app_only' });
            continue;
          }
          await notifier(entry);
          await entry.ref.update({
            status: 'sent',
            attempts: 1,
            sentAt: FieldValue.serverTimestamp(),
            updatedAt: FieldValue.serverTimestamp(),
          });
          notificationResults.push({ orderId: entry.orderId, status: 'sent' });
        } catch (notifyErr) {
          await entry.ref.update({
            status: 'failed_retryable',
            attempts: 1,
            lastError: notifyErr.message || 'Notification failed',
            updatedAt: FieldValue.serverTimestamp(),
          });
          notificationResults.push({
            orderId: entry.orderId,
            status: 'failed_retryable',
            error: notifyErr.message,
          });
        }
      }

      return {
        duplicate: txResult.duplicate,
        proposalId: txResult.proposalId,
        version: txResult.version,
        purchaseOrderIds: txResult.purchaseOrderIds,
        notifications: notificationResults,
      };
    },

    async getOrdersForShop(shopUid) {
      const snap = await db
        .collection('orders')
        .where('buyerUid', '==', shopUid)
        .get();
      return snap.docs.map((doc) => ({ id: doc.id, ...doc.data() }));
    },

    async getOrderById(shopUid, orderId) {
      const doc = await db.collection('orders').doc(orderId).get();
      if (!doc.exists || doc.data()?.buyerUid !== shopUid) {
        return null;
      }
      return { id: doc.id, ...doc.data() };
    },

    // The only place where purchased stock enters a shop's inventory. Used for
    // both normal and AI orders.
    async confirmOrderDelivery({ shopUid, orderId, receivedItems = [], closeOrder = false, requestId = null }) {
      if (!shopUid || !orderId || !Array.isArray(receivedItems) || receivedItems.length === 0) {
        throw new HttpError(400, 'Order ID and received items are required.');
      }
      if (requestId != null && !/^[A-Za-z0-9_-]{1,100}$/.test(requestId)) {
        throw new HttpError(400, 'A valid request ID is required.');
      }

      const receivedByProduct = new Map();
      for (const entry of receivedItems) {
        if (!entry?.productId || !Number.isSafeInteger(entry.receivedQuantity) || entry.receivedQuantity < 0) {
          throw new HttpError(400, 'Each received quantity must be a whole number of 0 or more.');
        }
        receivedByProduct.set(
          entry.productId,
          (receivedByProduct.get(entry.productId) || 0) + entry.receivedQuantity,
        );
      }
      if (!closeOrder && ![...receivedByProduct.values()].some((quantity) => quantity > 0)) {
        throw new HttpError(400, 'Enter at least one received quantity.');
      }

      const orderRef = db.collection('orders').doc(orderId);
      return db.runTransaction(async (transaction) => {
        const orderSnap = await transaction.get(orderRef);
        const order = orderSnap.exists ? orderSnap.data() || {} : null;
        if (!order || order.buyerUid !== shopUid) {
          throw new HttpError(404, 'Purchase order not found.');
        }
        const status = normalizeOrderStatus(order.status);
        const receiptIds = Array.isArray(order.receiptIds) ? order.receiptIds : [];
        if (requestId && receiptIds.includes(requestId)) {
          return { orderId, status, items: order.items, duplicate: true };
        }
        if (!RECEIVABLE_STATUSES.includes(status)) {
          throw new HttpError(409, `Stock cannot be received while the order is ${status}.`);
        }

        const inventory = await transaction.get(
          db.collection('inventory').where('ownerUid', '==', shopUid),
        );
        const orderItems = Array.isArray(order.items) ? order.items : [];

        // Orders accepted by an earlier version have not left the wholesaler's
        // stock yet if the shop receives them before "Delivered" is pressed.
        const stockChanges = new Map();
        const changeStock = (productId, change) =>
          stockChanges.set(productId, (stockChanges.get(productId) || 0) + change);
        const leavesNow = order.stockDeducted !== true && status === ORDER_STATUS.DISPATCHED;
        if (leavesNow) {
          for (const item of orderItems) changeStock(item.productId, -(item.quantity || 0));
        }

        // When the shop closes an order with items missing, those items go back
        // to the wholesaler's stock and the shop does not owe for them.
        const shortfall = closeOrder
          ? readShortfall(order, orderItems, receivedByProduct)
          : { amount: 0, missing: new Map(), nothingReceived: false };
        if (order.stockDeducted === true || leavesNow) {
          for (const [productId, quantity] of shortfall.missing) changeStock(productId, quantity);
        }
        const supplierStock = [];
        for (const [productId, change] of stockChanges) {
          if (change === 0) continue;
          const ref = db.collection('products').doc(productId);
          const product = await transaction.get(ref);
          if (product.exists) {
            supplierStock.push({
              ref,
              stock: Math.max(0, (Number(product.data().stock) || 0) + change),
            });
          }
        }
        const customerCredit = await readCustomerCredit(db, transaction, order, shortfall.amount);

        const now = FieldValue.serverTimestamp();
        const updatedItems = [];
        const stockByInventory = new Map();
        let allReceived = true;

        for (const item of orderItems) {
          const ordered = Number.isSafeInteger(item.quantity) ? item.quantity : 0;
          const previouslyReceived = Number.isSafeInteger(item.receivedQuantity) ? item.receivedQuantity : 0;
          // An older order can list the same product twice, so fill line by line.
          const entered = receivedByProduct.get(item.productId) || 0;
          const isLastLine = orderItems.findLastIndex((other) => other.productId === item.productId) ===
            orderItems.indexOf(item);
          const delta = isLastLine ? entered : Math.min(entered, ordered - previouslyReceived);
          receivedByProduct.set(item.productId, entered - delta);
          const nextReceived = previouslyReceived + delta;
          if (nextReceived > ordered) {
            throw new HttpError(
              400,
              `${item.productName}: ${nextReceived} received is more than the ${ordered} ordered.`,
            );
          }
          if (nextReceived < ordered) allReceived = false;

          if (delta > 0) {
            const known = item.inventoryId
              ? inventory.docs.find((doc) => doc.id === item.inventoryId)
              : null;
            const inventoryProductId = item.inventoryProductId || item.productId;
            const match = known || findInventoryMatch(inventory.docs, {
              shopUid,
              productId: inventoryProductId,
              name: item.productName,
              unit: item.unit,
            });
            const inventoryId = match ? match.id : `${shopUid}_${inventoryProductId}`;
            const current = match ? match.data() : {};
            const stockBefore = stockByInventory.has(inventoryId)
              ? stockByInventory.get(inventoryId)
              : Number.isSafeInteger(current.quantity) ? current.quantity : 0;
            const stockAfter = stockBefore + delta;
            stockByInventory.set(inventoryId, stockAfter);

            transaction.set(
              db.collection('inventory').doc(inventoryId),
              {
                ownerUid: shopUid,
                productId: current.productId || inventoryProductId,
                name: current.name || item.productName,
                unit: current.unit || item.unit || 'unit',
                quantity: stockAfter,
                costPrice: item.unitPrice,
                leadTimeDays: item.leadTimeDays ?? 2,
                ...(match ? {} : { createdAt: now }),
                updatedAt: now,
              },
              { merge: true },
            );
            transaction.set(db.collection('inventory_ledger').doc(), {
              ownerUid: shopUid,
              inventoryId,
              orderId,
              type: 'Order received',
              movementType: 'order_received',
              quantity: delta,
              stockBefore,
              stockAfter,
              unit: item.unit || 'unit',
              createdAt: now,
            });
          }

          updatedItems.push({ ...item, receivedQuantity: nextReceived });
        }

        if ([...receivedByProduct.values()].some((quantity) => quantity > 0)) {
          throw new HttpError(400, 'A received product is not part of this order.');
        }

        for (const { ref, stock } of supplierStock) {
          transaction.update(ref, { stock, updatedAt: now });
        }
        if (customerCredit) {
          transaction.update(customerCredit.ref, {
            totalPurchases: customerCredit.totalPurchases,
            updatedAt: now,
          });
        }
        const nextStatus = shortfall.nothingReceived
          ? ORDER_STATUS.CANCELLED
          : allReceived || closeOrder
            ? ORDER_STATUS.RECEIVED
            : ORDER_STATUS.PARTIALLY_RECEIVED;
        transaction.update(orderRef, {
          items: updatedItems,
          status: nextStatus,
          stockDeducted: true,
          ...(requestId ? { receiptIds: [...receiptIds, requestId].slice(-50) } : {}),
          ...(closeOrder && !allReceived
            ? {
              closedShort: true,
              orderedTotal: Number(order.total) || 0,
              shortfallAmount: shortfall.amount,
              total: roundMoney((Number(order.total) || 0) - shortfall.amount),
            }
            : {}),
          updatedAt: now,
        });
        if (order.supplierUid) {
          addNotification(db, transaction, {
            recipientUid: order.supplierUid,
            type: 'order_status',
            title: allReceived ? 'Order received' : 'Order received with a shortage',
            body: allReceived
              ? `${order.buyerBusinessName || 'The shop'} received the full order.`
              : `${order.buyerBusinessName || 'The shop'} did not receive every item.${
                closeOrder ? ` Rs. ${shortfall.amount} was taken off the bill and the missing items are back in your stock. Correct your stock if they were lost.` : ' Open the order for quantities.'
              }`,
            orderId,
          });
        }

        return { orderId, status: nextStatus, items: updatedItems };
      });
    },
  };
}

module.exports = { createPurchaseOrderService };
