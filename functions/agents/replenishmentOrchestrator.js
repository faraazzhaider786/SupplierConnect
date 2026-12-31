const { FieldValue } = require('firebase-admin/firestore');
const { createDemandForecastAgent } = require('./demandForecastAgent');
const { createReorderAgent } = require('./reorderAgent');
const { createSupplierSelectionAgent } = require('./supplierSelectionAgent');
const { createProposalService } = require('../services/proposalService');
const { getIncomingQuantitiesForShop } = require('../services/replenishmentQueueService');
const { generateProposalExplanations } = require('../services/proposalExplanationService');
const { buildNotification } = require('../services/notificationService');
const { calculateReorderPoint, checkReorderCondition } = require('../utils/reorderCalculator');

function createReplenishmentOrchestrator(db, options = {}) {
  const forecastAgent = createDemandForecastAgent(db);
  const reorderAgent = createReorderAgent();
  const supplierAgent = createSupplierSelectionAgent(db);
  const proposalService = createProposalService(db);

  return async function runReplenishmentWorkflow({
    shopUid,
    trigger = 'sale_confirmed',
    jobId = null,
    apiKey = options.apiKey || process.env.GEMINI_API_KEY,
  }) {
    const startedAt = FieldValue.serverTimestamp();
    const runRef = db.collection('agentRuns').doc();

    try {
      const [userDoc, inventorySnap] = await Promise.all([
        db.collection('users').doc(shopUid).get(),
        db.collection('inventory').where('ownerUid', '==', shopUid).get(),
      ]);

      const shopProfile = userDoc.exists ? userDoc.data() || {} : {};
      const shopCity = shopProfile.address?.city || null;
      const shopBudget =
        typeof shopProfile.replenishmentBudget === 'number' &&
        Number.isFinite(shopProfile.replenishmentBudget)
          ? shopProfile.replenishmentBudget
          : null;

      const inventoryItems = inventorySnap.docs.map((doc) => {
        const data = doc.data() || {};
        const productId =
          data.productId ||
          (doc.id.startsWith(`${shopUid}_`) ? doc.id.slice(`${shopUid}_`.length) : doc.id);
        return {
          inventoryId: doc.id,
          productId,
          productName: data.name || data.productName || productId,
          unit: data.unit || 'unit',
          quantity: Number.isSafeInteger(data.quantity) ? data.quantity : 0,
          leadTimeDays: data.leadTimeDays,
          safetyStock: data.safetyStock,
          minStock: data.minStock,
          coverageDays: data.coverageDays,
          orderMultiple: data.orderMultiple,
          maxStorageCapacity: data.maxStorageCapacity,
          fallbackDailyDemand: data.fallbackDailyDemand,
          createdAt: data.createdAt || null,
        };
      });

      if (inventoryItems.length === 0) {
        const emptyRun = {
          shopUid,
          trigger,
          jobId,
          affectedProducts: [],
          result: { proposalCreated: false, reason: 'no_inventory' },
          errors: [],
          startedAt,
          completedAt: FieldValue.serverTimestamp(),
        };
        await runRef.set(emptyRun);
        return { runId: runRef.id, proposal: null };
      }

      const incomingByProduct = await getIncomingQuantitiesForShop(
        db,
        shopUid,
        inventoryItems.map((i) => i.productId),
      );

      const { forecasts } = await forecastAgent.run({
        shopUid,
        inventoryItems,
      });
      const forecastByInventory = new Map(forecasts.map((f) => [f.inventoryId, f]));

      const itemsNeedingReplenishment = [];
      for (const item of inventoryItems) {
        const forecast = forecastByInventory.get(item.inventoryId);
        const forecastDailyDemand = forecast ? forecast.forecastDailyDemand : 0;
        const reorderPoint = calculateReorderPoint({
          averageDailyDemand: forecastDailyDemand,
          leadTimeDays: item.leadTimeDays,
          safetyStock: item.safetyStock,
          minStock: item.minStock,
        });
        const incomingQuantity = incomingByProduct.get(item.productId) || 0;
        const check = checkReorderCondition({
          currentStock: item.quantity,
          incomingQuantity,
          reorderPoint,
        });

        if (check.needsReplenishment) {
          itemsNeedingReplenishment.push({
            ...item,
            currentStock: item.quantity,
            incomingQuantity,
            forecastDailyDemand,
            forecastConfidence: forecast?.forecastConfidence || 'low',
            reorderPoint,
          });
        }
      }

      if (itemsNeedingReplenishment.length === 0) {
        await proposalService.closePendingProposal(shopUid, 'stock_sufficient');
        await runRef.set({
          shopUid,
          trigger,
          jobId,
          affectedProducts: [],
          result: { proposalCreated: false, reason: 'stock_sufficient' },
          errors: [],
          startedAt,
          completedAt: FieldValue.serverTimestamp(),
        });
        return { runId: runRef.id, proposal: null };
      }

      // First pass: how much the shop needs, before any wholesaler limits.
      const { recommendations } = reorderAgent.run({
        items: itemsNeedingReplenishment,
        incomingByProduct,
      });

      const { selections } = await supplierAgent.run({
        items: recommendations,
        shopCity,
      });
      const selectionByInventory = new Map(selections.map((s) => [s.inventoryId, s]));

      // Second pass: final quantity from the real price, minimum order, stock,
      // delivery charge, storage limit and remaining budget. If the best
      // wholesaler cannot meet every limit, the next one is tried.
      const proposalItems = [];
      const diagnostics = [];
      const chargedSuppliers = new Set();
      let remainingBudget = shopBudget;
      for (const rec of recommendations) {
        const sourceItem = itemsNeedingReplenishment.find(
          (i) => i.inventoryId === rec.inventoryId,
        );
        if (rec.rawNeed <= 0 || !rec.feasible) {
          diagnostics.push({
            inventoryId: rec.inventoryId,
            productName: rec.productName,
            reason: rec.rawNeed > 0
              ? rec.infeasibilityReason
              : 'no_demand_data',
          });
          continue;
        }
        const selection = selectionByInventory.get(rec.inventoryId);
        const ranked = selection?.alternatives || [];
        if (ranked.length === 0) {
          diagnostics.push({
            inventoryId: rec.inventoryId,
            productName: rec.productName,
            reason: 'no_eligible_supplier',
            excludedSuppliers: (selection?.excludedSuppliers || []).map((e) => ({
              supplierUid: e.supplierUid || null,
              supplierName: e.supplierName || '',
              exclusionReason: e.exclusionReason,
            })),
          });
          continue;
        }

        let best = null;
        let finalRec = null;
        let failure = null;
        for (const candidate of ranked) {
          const deliveryDue = chargedSuppliers.has(candidate.supplierUid)
            ? 0
            : candidate.deliveryCharge || 0;
          const [attempt] = reorderAgent.run({
            items: [{
              ...sourceItem,
              supplierMoq: candidate.minimumOrder,
              supplierAvailableStock: candidate.availableStock,
              unitPrice: candidate.unitPrice,
            }],
            incomingByProduct,
            shopBudget: remainingBudget == null
              ? null
              : Math.max(0, remainingBudget - deliveryDue),
          }).recommendations;
          if (attempt.feasible && attempt.recommendedQuantity > 0) {
            best = candidate;
            finalRec = attempt;
            if (remainingBudget != null) {
              remainingBudget = Math.max(
                0,
                remainingBudget - deliveryDue - attempt.recommendedQuantity * candidate.unitPrice,
              );
            }
            chargedSuppliers.add(candidate.supplierUid);
            break;
          }
          failure ??= attempt.constraintsApplied.includes('budget_capped')
            ? 'insufficient_budget'
            : attempt.constraintsApplied.includes('capacity_capped')
              ? 'storage_limit_below_minimum_order'
              : attempt.infeasibilityReason;
        }
        if (!best) {
          diagnostics.push({
            inventoryId: rec.inventoryId,
            productName: rec.productName,
            reason: failure || 'zero_recommended_quantity',
          });
          continue;
        }

        proposalItems.push({
          inventoryId: rec.inventoryId,
          productId: rec.productId,
          productName: rec.productName,
          unit: rec.unit,
          currentStock: rec.currentStock,
          incomingQuantity: rec.incomingQuantity,
          forecastDailyDemand: rec.forecastDailyDemand,
          forecastConfidence: sourceItem.forecastConfidence,
          reorderPoint: rec.reorderPoint,
          recommendedQuantity: finalRec.recommendedQuantity,
          constraintsApplied: finalRec.constraintsApplied,
          selectedSupplierUid: best.supplierUid,
          selectedSupplierName: best.supplierName,
          selectedSupplierProductId: best.productId,
          unitPrice: best.unitPrice,
          deliveryCharge: best.deliveryCharge || 0,
          estimatedDeliveryDays: best.leadTimeDays,
          lineTotal: Number((finalRec.recommendedQuantity * best.unitPrice).toFixed(2)),
          supplierComparisons: ranked.map((alt) => ({
            supplierUid: alt.supplierUid,
            supplierName: alt.supplierName,
            productId: alt.productId,
            unitPrice: alt.unitPrice,
            deliveryCharge: alt.deliveryCharge || 0,
            leadTimeDays: alt.leadTimeDays,
            availableStock: alt.availableStock,
            minimumOrder: alt.minimumOrder,
            totalScore: alt.scores.total,
            dataFlags: alt.dataFlags,
            selectionExplanation: alt.selectionExplanation,
          })),
          dataFlags: best.dataFlags || [],
          selectionExplanation: best.selectionExplanation,
        });
      }

      if (proposalItems.length === 0) {
        await proposalService.closePendingProposal(shopUid, 'no_feasible_items');
        await runRef.set({
          shopUid,
          trigger,
          jobId,
          affectedProducts: itemsNeedingReplenishment.map((i) => i.inventoryId),
          diagnostics,
          result: { proposalCreated: false, reason: 'no_eligible_suppliers_or_infeasible' },
          errors: [],
          startedAt,
          completedAt: FieldValue.serverTimestamp(),
        });
        return { runId: runRef.id, proposal: null, diagnostics };
      }

      const explanations = await generateProposalExplanations({
        items: proposalItems,
        apiKey,
      });
      for (const item of proposalItems) {
        item.explanation = explanations.get(item.inventoryId) || item.selectionExplanation;
      }

      const proposalResult = await proposalService.upsertPendingProposal({
        shopUid,
        items: proposalItems,
        replaceItems: true,
      });
      if (proposalResult.changed) {
        await db.collection('notifications').doc(`proposal_${proposalResult.proposalId}_v${proposalResult.version}`).set(
          buildNotification({
            recipientUid: shopUid,
            type: 'proposal_ready',
            title: 'Purchase proposal ready',
            body: `${proposalResult.items.length} product(s), total Rs. ${proposalResult.totalCost}. Waiting for your approval.`,
            proposalId: proposalResult.proposalId,
          }),
        );
      }

      await runRef.set({
        shopUid,
        trigger,
        jobId,
        affectedProducts: proposalItems.map((i) => i.inventoryId),
        diagnostics,
        result: {
          proposalCreated: true,
          proposalId: proposalResult.proposalId,
          version: proposalResult.version,
          consolidated: proposalResult.consolidated,
          totalCost: proposalResult.totalCost,
        },
        errors: [],
        startedAt,
        completedAt: FieldValue.serverTimestamp(),
      });

      return { runId: runRef.id, proposal: proposalResult, diagnostics };
    } catch (error) {
      await runRef.set({
        shopUid,
        trigger,
        jobId,
        result: { proposalCreated: false },
        errors: [error.message || 'Unknown orchestrator error'],
        startedAt,
        completedAt: FieldValue.serverTimestamp(),
      });
      throw error;
    }
  };
}

module.exports = { createReplenishmentOrchestrator };
