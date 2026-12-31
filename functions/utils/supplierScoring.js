const DEFAULT_SUPPLIER_WEIGHTS = Object.freeze({
  price: 0.40,
  delivery: 0.25,
  reliability: 0.20,
  availability: 0.15,
});

function normalizeText(value) {
  return typeof value === 'string' ? value.trim().toLowerCase() : '';
}

function collectDataFlags(candidate) {
  const flags = [];
  if (typeof candidate.reliabilityScore !== 'number' || !Number.isFinite(candidate.reliabilityScore)) {
    flags.push('missing_reliability_score');
  }
  if (typeof candidate.leadTimeDays !== 'number' || !Number.isFinite(candidate.leadTimeDays)) {
    flags.push('missing_lead_time');
  }
  if (typeof candidate.deliveryCharge !== 'number' || !Number.isFinite(candidate.deliveryCharge)) {
    flags.push('missing_delivery_charge');
  }
  return flags;
}

function filterEligibleSuppliers({
  candidates = [],
  requiredQuantity = 1,
  productUnit = null,
  shopCity = null,
} = {}) {
  const eligible = [];
  const excluded = [];
  const expectedUnit = normalizeText(productUnit);
  const normalizedShopCity = normalizeText(shopCity);

  for (const candidate of candidates) {
    if (candidate.available !== true) {
      excluded.push({ ...candidate, exclusionReason: 'unavailable' });
      continue;
    }
    if (typeof candidate.unitPrice !== 'number' || !Number.isFinite(candidate.unitPrice) || candidate.unitPrice <= 0) {
      excluded.push({ ...candidate, exclusionReason: 'invalid_price' });
      continue;
    }
    if (expectedUnit && candidate.unit && normalizeText(candidate.unit) !== expectedUnit) {
      excluded.push({ ...candidate, exclusionReason: 'unit_mismatch' });
      continue;
    }
    const stock = typeof candidate.availableStock === 'number' && Number.isFinite(candidate.availableStock)
      ? candidate.availableStock
      : 0;
    if (stock <= 0) {
      excluded.push({ ...candidate, exclusionReason: 'out_of_stock' });
      continue;
    }
    const moq = typeof candidate.minimumOrder === 'number' && Number.isFinite(candidate.minimumOrder) && candidate.minimumOrder >= 1
      ? candidate.minimumOrder
      : 1;
    if (stock < moq) {
      excluded.push({ ...candidate, exclusionReason: 'below_moq' });
      continue;
    }
    if (Array.isArray(candidate.serviceCities) && candidate.serviceCities.length > 0 && normalizedShopCity) {
      const servesCity = candidate.serviceCities.some((city) => normalizeText(city) === normalizedShopCity);
      if (!servesCity) {
        excluded.push({ ...candidate, exclusionReason: 'outside_service_area' });
        continue;
      }
    }

    const fulfillableQuantity = Math.min(stock, Math.max(moq, requiredQuantity));
    eligible.push({
      ...candidate,
      availableStock: stock,
      minimumOrder: moq,
      fulfillableQuantity,
      dataFlags: collectDataFlags(candidate),
    });
  }

  return { eligible, excluded };
}

function inverseMinMaxScore(value, minValue, maxValue) {
  if (maxValue <= minValue) return 100;
  return Number((((maxValue - value) / (maxValue - minValue)) * 100).toFixed(2));
}

function scoreEligibleSuppliers({
  eligible = [],
  requiredQuantity = 1,
  weights = DEFAULT_SUPPLIER_WEIGHTS,
} = {}) {
  if (!eligible.length) return [];

  const wPrice = typeof weights?.price === 'number' ? weights.price : DEFAULT_SUPPLIER_WEIGHTS.price;
  const wDelivery = typeof weights?.delivery === 'number' ? weights.delivery : DEFAULT_SUPPLIER_WEIGHTS.delivery;
  const wReliability = typeof weights?.reliability === 'number' ? weights.reliability : DEFAULT_SUPPLIER_WEIGHTS.reliability;
  const wAvailability = typeof weights?.availability === 'number' ? weights.availability : DEFAULT_SUPPLIER_WEIGHTS.availability;

  const enriched = eligible.map((candidate) => {
    const deliveryCharge =
      typeof candidate.deliveryCharge === 'number' && Number.isFinite(candidate.deliveryCharge) && candidate.deliveryCharge >= 0
        ? candidate.deliveryCharge
        : 0;
    const qty = Math.max(1, candidate.fulfillableQuantity || requiredQuantity || 1);
    const effectiveUnitCost = candidate.unitPrice + deliveryCharge / qty;
    const leadTimeDays =
      typeof candidate.leadTimeDays === 'number' && Number.isFinite(candidate.leadTimeDays) && candidate.leadTimeDays >= 0
        ? candidate.leadTimeDays
        : 2;
    const hasReliability =
      typeof candidate.reliabilityScore === 'number' && Number.isFinite(candidate.reliabilityScore);
    const reliabilityScore = hasReliability
      ? Math.max(0, Math.min(100, candidate.reliabilityScore))
      : 50; // Neutral fallback when missing, explicitly flagged in dataFlags

    const availabilityScore = Number(
      Math.min(100, (candidate.availableStock / Math.max(1, requiredQuantity)) * 100).toFixed(2),
    );

    return {
      ...candidate,
      deliveryCharge,
      effectiveUnitCost: Number(effectiveUnitCost.toFixed(2)),
      leadTimeDays,
      reliabilityScore,
      availabilityScore,
    };
  });

  const minCost = Math.min(...enriched.map((c) => c.effectiveUnitCost));
  const maxCost = Math.max(...enriched.map((c) => c.effectiveUnitCost));
  const minLead = Math.min(...enriched.map((c) => c.leadTimeDays));
  const maxLead = Math.max(...enriched.map((c) => c.leadTimeDays));

  const scored = enriched.map((candidate) => {
    const priceScore = inverseMinMaxScore(candidate.effectiveUnitCost, minCost, maxCost);
    const deliveryScore = inverseMinMaxScore(candidate.leadTimeDays, minLead, maxLead);
    const totalScore = Number(
      (
        priceScore * wPrice +
        deliveryScore * wDelivery +
        candidate.reliabilityScore * wReliability +
        candidate.availabilityScore * wAvailability
      ).toFixed(2),
    );

    return {
      ...candidate,
      scores: {
        price: priceScore,
        delivery: deliveryScore,
        reliability: candidate.reliabilityScore,
        availability: candidate.availabilityScore,
        total: totalScore,
      },
    };
  });

  scored.sort((a, b) => {
    if (b.scores.total !== a.scores.total) return b.scores.total - a.scores.total;
    if (a.effectiveUnitCost !== b.effectiveUnitCost) return a.effectiveUnitCost - b.effectiveUnitCost;
    return a.leadTimeDays - b.leadTimeDays;
  });

  return scored.map((entry, index) => ({
    ...entry,
    rank: index + 1,
    selectionExplanation:
      `Rank #${index + 1} (${entry.scores.total}/100): ` +
      `unit price ${entry.unitPrice}, ${entry.leadTimeDays}d delivery, ` +
      `${entry.dataFlags.includes('missing_reliability_score') ? 'reliability not rated yet' : `reliability ${entry.reliabilityScore}/100`}, ` +
      `stock ${entry.availableStock}` +
      (entry.dataFlags.length > 0 ? ` [flags: ${entry.dataFlags.join(', ')}]` : ''),
  }));
}

module.exports = {
  DEFAULT_SUPPLIER_WEIGHTS,
  filterEligibleSuppliers,
  scoreEligibleSuppliers,
};
