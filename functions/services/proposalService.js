const { createHash } = require('node:crypto');
const { FieldValue, Timestamp } = require('firebase-admin/firestore');
const { buildDeterministicExplanation } = require('./proposalExplanationService');

function groupItemsBySupplier(items = []) {
  const bySupplier = new Map();
  for (const item of items) {
    const supplierUid = item.selectedSupplierUid || 'unassigned';
    if (!bySupplier.has(supplierUid)) {
      bySupplier.set(supplierUid, {
        supplierUid,
        supplierName: item.selectedSupplierName || 'Unassigned Supplier',
        items: [],
        deliveryCharge: 0,
        subtotal: 0,
      });
    }
    const group = bySupplier.get(supplierUid);
    const lineTotal = Number((item.recommendedQuantity * (item.unitPrice || 0)).toFixed(2));
    group.items.push({ ...item, lineTotal });
    group.deliveryCharge = Math.max(group.deliveryCharge, item.deliveryCharge || 0);
    group.subtotal = Number((group.subtotal + lineTotal).toFixed(2));
  }
  return [...bySupplier.values()];
}

function computeProposalTotals(items = []) {
  const normalizedItems = items.map((item) => ({
    ...item,
    lineTotal: Number(((item.recommendedQuantity || 0) * (item.unitPrice || 0)).toFixed(2)),
  }));
  const supplierGroups = groupItemsBySupplier(normalizedItems);
  // One delivery charge for each wholesaler, however many products it supplies.
  const deliveryTotal = Number(
    supplierGroups.reduce((sum, group) => sum + group.deliveryCharge, 0).toFixed(2),
  );
  const totalCost = Number(
    (normalizedItems.reduce((sum, item) => sum + item.lineTotal, 0) + deliveryTotal).toFixed(2),
  );
  return { items: normalizedItems, supplierGroups, deliveryTotal, totalCost };
}

function hashProposalContents(items = []) {
  const canonical = [...items]
    .sort((a, b) => String(a.inventoryId).localeCompare(String(b.inventoryId)))
    .map((item) => ({
      inventoryId: item.inventoryId,
      recommendedQuantity: item.recommendedQuantity,
      selectedSupplierUid: item.selectedSupplierUid,
      unitPrice: item.unitPrice,
      deliveryCharge: item.deliveryCharge || 0,
    }));
  return createHash('sha256').update(JSON.stringify(canonical)).digest('hex');
}

// Keeps what the owner changed, with today's price for the chosen wholesaler.
function keepOwnerEdit(previous, latest) {
  if (previous?.ownerEdited !== true) return latest;
  const supplier = (latest.supplierComparisons || []).find(
    (entry) => entry.supplierUid === previous.selectedSupplierUid,
  );
  if (!supplier) return latest;
  const kept = {
    ...latest,
    ownerEdited: true,
    recommendedQuantity: previous.recommendedQuantity,
    ...selectedSupplierFields(supplier),
  };
  return { ...kept, explanation: buildDeterministicExplanation(kept) };
}

function selectedSupplierFields(supplier) {
  return {
    selectedSupplierUid: supplier.supplierUid,
    selectedSupplierName: supplier.supplierName,
    selectedSupplierProductId: supplier.productId,
    unitPrice: supplier.unitPrice,
    estimatedDeliveryDays: supplier.leadTimeDays ?? 2,
    deliveryCharge: supplier.deliveryCharge || 0,
    selectionExplanation: supplier.selectionExplanation || '',
  };
}

function createProposalService(db) {
  return {
    async upsertPendingProposal({ shopUid, items = [], expiryHours = 48, replaceItems = false }) {
      if (!shopUid) throw new Error('shopUid is required.');
      if (!Array.isArray(items) || items.length === 0) {
        return null;
      }

      const expiresAt = Timestamp.fromDate(
        new Date(Date.now() + expiryHours * 60 * 60 * 1000),
      );

      return db.runTransaction(async (transaction) => {
        const pendingQuery = db
          .collection('reorderProposals')
          .where('shopUid', '==', shopUid)
          .where('status', '==', 'pending_approval')
          .limit(1);
        const pendingSnap = await transaction.get(pendingQuery);
        const now = FieldValue.serverTimestamp();

        if (!pendingSnap.empty) {
          const existingDoc = pendingSnap.docs[0];
          const existing = existingDoc.data() || {};
          const previousByInventory = new Map();
          for (const item of Array.isArray(existing.items) ? existing.items : []) {
            if (item?.inventoryId) previousByInventory.set(item.inventoryId, item);
          }
          // A full agent run lists everything that is needed now, so items that
          // are no longer needed leave the proposal.
          const mergedByInventory = replaceItems ? new Map() : new Map(previousByInventory);
          for (const item of items) {
            if (item?.inventoryId) {
              mergedByInventory.set(
                item.inventoryId,
                keepOwnerEdit(previousByInventory.get(item.inventoryId), item),
              );
            }
          }

          const mergedItems = [...mergedByInventory.values()];
          const { items: normalizedItems, supplierGroups, deliveryTotal, totalCost } =
            computeProposalTotals(mergedItems);
          const contentHash = hashProposalContents(normalizedItems);
          const changed = contentHash !== existing.contentHash;
          const nextVersion = changed ? (existing.version || 1) + 1 : (existing.version || 1);

          transaction.update(existingDoc.ref, {
            items: normalizedItems,
            supplierGroups,
            deliveryTotal,
            totalCost,
            contentHash,
            version: nextVersion,
            expiresAt,
            updatedAt: now,
          });

          return {
            proposalId: existingDoc.id,
            version: nextVersion,
            consolidated: true,
            changed,
            totalCost,
            deliveryTotal,
            items: normalizedItems,
            supplierGroups,
          };
        }

        const { items: normalizedItems, supplierGroups, deliveryTotal, totalCost } =
          computeProposalTotals(items);
        const contentHash = hashProposalContents(normalizedItems);
        const proposalRef = db.collection('reorderProposals').doc();

        transaction.create(proposalRef, {
          shopUid,
          status: 'pending_approval',
          version: 1,
          items: normalizedItems,
          supplierGroups,
          deliveryTotal,
          totalCost,
          contentHash,
          expiresAt,
          createdAt: now,
          updatedAt: now,
        });

        return {
          proposalId: proposalRef.id,
          version: 1,
          consolidated: false,
          changed: true,
          totalCost,
          deliveryTotal,
          items: normalizedItems,
          supplierGroups,
        };
      });
    },

    async closePendingProposal(shopUid, reason) {
      return db.runTransaction(async (transaction) => {
        const pending = await transaction.get(
          db.collection('reorderProposals')
            .where('shopUid', '==', shopUid)
            .where('status', '==', 'pending_approval')
            .limit(1),
        );
        if (pending.empty) return false;
        transaction.update(pending.docs[0].ref, {
          status: 'superseded',
          closedReason: reason,
          updatedAt: FieldValue.serverTimestamp(),
        });
        return true;
      });
    },

    async getProposalsForShop(shopUid) {
      const snapshot = await db
        .collection('reorderProposals')
        .where('shopUid', '==', shopUid)
        .get();
      const time = (proposal) => proposal.createdAt?.toMillis?.() || 0;
      return snapshot.docs
        .map((doc) => ({ id: doc.id, ...doc.data() }))
        .sort((left, right) => time(right) - time(left));
    },

    async getProposalById(shopUid, proposalId) {
      const doc = await db.collection('reorderProposals').doc(proposalId).get();
      if (!doc.exists || doc.data()?.shopUid !== shopUid) {
        return null;
      }
      return { id: doc.id, ...doc.data() };
    },

    async updateProposalItems({ shopUid, proposalId, updates = [] }) {
      if (!Array.isArray(updates) || updates.length === 0) {
        throw new Error('Provide at least one item update.');
      }

      return db.runTransaction(async (transaction) => {
        const ref = db.collection('reorderProposals').doc(proposalId);
        const snap = await transaction.get(ref);
        if (!snap.exists || snap.data()?.shopUid !== shopUid) {
          throw new Error('Proposal not found.');
        }
        const proposal = snap.data();
        if (proposal.status !== 'pending_approval') {
          throw new Error('Only a pending proposal can be edited.');
        }

        const updatesByInventory = new Map();
        for (const update of updates) {
          if (!update?.inventoryId) {
            throw new Error('Each update must specify an inventoryId.');
          }
          updatesByInventory.set(update.inventoryId, update);
        }

        const nextItems = (proposal.items || []).map((item) => {
          const patch = updatesByInventory.get(item.inventoryId);
          if (!patch) return item;

          const updated = { ...item };
          if (patch.recommendedQuantity != null) {
            if (!Number.isSafeInteger(patch.recommendedQuantity) || patch.recommendedQuantity <= 0) {
              throw new Error(`Invalid quantity for ${item.productName}.`);
            }
            updated.recommendedQuantity = patch.recommendedQuantity;
          }

          if (patch.selectedSupplierUid && patch.selectedSupplierUid !== item.selectedSupplierUid) {
            const match = (item.supplierComparisons || []).find(
              (s) => s.supplierUid === patch.selectedSupplierUid,
            );
            if (!match) {
              throw new Error(`Selected supplier is not eligible for ${item.productName}.`);
            }
            Object.assign(updated, selectedSupplierFields(match));
          }

          const chosen = (updated.supplierComparisons || []).find(
            (entry) => entry.supplierUid === updated.selectedSupplierUid,
          );
          if (Number.isFinite(chosen?.minimumOrder) && updated.recommendedQuantity < chosen.minimumOrder) {
            throw new Error(
              `Invalid quantity for ${item.productName}: ${chosen.supplierName} has a minimum order of ${chosen.minimumOrder}.`,
            );
          }
          if (Number.isFinite(chosen?.availableStock) && updated.recommendedQuantity > chosen.availableStock) {
            throw new Error(
              `Invalid quantity for ${item.productName}: ${chosen.supplierName} has ${chosen.availableStock} available.`,
            );
          }
          updated.ownerEdited = true;
          updated.explanation = buildDeterministicExplanation(updated);

          return updated;
        });

        const { items: normalizedItems, supplierGroups, deliveryTotal, totalCost } =
          computeProposalTotals(nextItems);
        const contentHash = hashProposalContents(normalizedItems);
        const changed = contentHash !== proposal.contentHash;
        const nextVersion = changed ? (proposal.version || 1) + 1 : (proposal.version || 1);

        transaction.update(ref, {
          items: normalizedItems,
          supplierGroups,
          deliveryTotal,
          totalCost,
          contentHash,
          version: nextVersion,
          updatedAt: FieldValue.serverTimestamp(),
        });

        return {
          id: proposalId,
          ...proposal,
          items: normalizedItems,
          supplierGroups,
          deliveryTotal,
          totalCost,
          contentHash,
          version: nextVersion,
        };
      });
    },

    async rejectProposal({ shopUid, proposalId, reason = '' }) {
      return db.runTransaction(async (transaction) => {
        const ref = db.collection('reorderProposals').doc(proposalId);
        const snap = await transaction.get(ref);
        if (!snap.exists || snap.data()?.shopUid !== shopUid) {
          throw new Error('Proposal not found.');
        }
        const proposal = snap.data();
        if (proposal.status !== 'pending_approval') {
          throw new Error('Only a pending proposal can be rejected.');
        }
        const now = FieldValue.serverTimestamp();
        transaction.update(ref, {
          status: 'rejected',
          rejectionReason: typeof reason === 'string' ? reason.trim().slice(0, 300) : '',
          rejectedAt: now,
          updatedAt: now,
        });
        return { proposalId, status: 'rejected', version: proposal.version };
      });
    },
  };
}

module.exports = {
  computeProposalTotals,
  createProposalService,
  groupItemsBySupplier,
  hashProposalContents,
};
