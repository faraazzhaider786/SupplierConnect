const { FieldValue } = require('firebase-admin/firestore');

function createRecordMovement(db, transaction, uid, inventoryByProductId) {
  return (productId, movementType, quantity, reason) => {
    if (movementType !== 'sale_out' || !Number.isSafeInteger(quantity) || quantity <= 0) {
      throw new Error('Invalid stock movement.');
    }

    const inventory = inventoryByProductId.get(productId);
    if (!inventory?.data || inventory.data.ownerUid !== uid) {
      throw new Error(`Inventory product ${productId} was not found for this shop.`);
    }
    if (!Number.isSafeInteger(inventory.data.quantity) || inventory.data.quantity < quantity) {
      throw new Error(`Not enough stock for ${inventory.data.name || productId}.`);
    }

    transaction.update(inventory.ref, {
      quantity: inventory.data.quantity - quantity,
      updatedAt: FieldValue.serverTimestamp(),
    });

    const ledgerRef = db.collection('inventory_ledger').doc();
    transaction.set(ledgerRef, {
      ownerUid: uid,
      inventoryId: inventory.ref.id,
      type: reason,
      movementType,
      quantity: -quantity,
      createdAt: FieldValue.serverTimestamp(),
    });
  };
}

module.exports = { createRecordMovement };
