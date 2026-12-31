const DEFAULT_MODEL = 'gemini-3.5-flash-lite';

function buildDeterministicExplanation(item) {
  const confidence = item.forecastConfidence || 'low';
  const supplier = item.selectedSupplierName || 'selected wholesaler';
  const verb = item.ownerEdited ? 'You chose' : 'Recommended';
  return (
    `${item.productName}: current stock ${item.currentStock} ${item.unit} ` +
    `(incoming ${item.incomingQuantity || 0}) is at/below reorder point ${item.reorderPoint} ` +
    `with ${item.forecastDailyDemand}/day demand (${confidence} confidence). ` +
    `${verb} ${item.recommendedQuantity} ${item.unit} from ${supplier}.` +
    (item.selectionExplanation ? ` Supplier choice: ${item.selectionExplanation}.` : '')
  );
}

function numbersIn(value) {
  return (String(value).replace(/(\d),(?=\d{3})/g, '$1').match(/\d+(?:\.\d+)?/g) || []).map(Number);
}

// Rejects AI text that contains a number which is not in the verified data.
function usesOnlyKnownNumbers(explanation, item) {
  const known = numbersIn(JSON.stringify(item));
  return numbersIn(explanation).every((number) =>
    known.some((value) => value === number || Number(value.toFixed(1)) === number || Math.round(value) === number),
  );
}

async function generateProposalExplanations({
  items = [],
  apiKey = process.env.GEMINI_API_KEY,
  fetchImpl = fetch,
  model = process.env.GEMINI_MODEL || DEFAULT_MODEL,
} = {}) {
  const fallbackMap = new Map(
    items.map((item) => [item.inventoryId, buildDeterministicExplanation(item)]),
  );

  if (!apiKey || !items.length) {
    return fallbackMap;
  }

  try {
    const groundedItems = items.map((item) => ({
      inventoryId: item.inventoryId,
      productName: item.productName,
      unit: item.unit,
      currentStock: item.currentStock,
      incomingQuantity: item.incomingQuantity || 0,
      reorderPoint: item.reorderPoint,
      forecastDailyDemand: item.forecastDailyDemand,
      forecastConfidence: item.forecastConfidence,
      recommendedQuantity: item.recommendedQuantity,
      selectedSupplierName: item.selectedSupplierName,
      unitPrice: item.unitPrice,
      estimatedDeliveryDays: item.estimatedDeliveryDays,
      supplierRanking: item.selectionExplanation,
    }));
    const groundedById = new Map(groundedItems.map((item) => [item.inventoryId, item]));

    const response = await fetchImpl(
      `https://generativelanguage.googleapis.com/v1beta/models/${encodeURIComponent(model)}:generateContent`,
      {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          'x-goog-api-key': apiKey,
        },
        body: JSON.stringify({
          contents: [{
            parts: [{
              text: [
                'Write a concise 1-2 sentence explanation for each replenishment item.',
                'Say why it is needed and why this wholesaler was ranked first.',
                'Use ONLY the exact numbers, product names, and supplier names provided below.',
                'Do NOT invent prices, stock levels, or calculations.',
                'Return JSON only: {"explanations":[{"inventoryId":"...","explanation":"..."}]}.',
                `Items: ${JSON.stringify(groundedItems)}`,
              ].join('\n'),
            }],
          }],
          generationConfig: { responseMimeType: 'application/json' },
        }),
      },
    );

    if (!response.ok) return fallbackMap;
    const result = await response.json();
    const text = result.candidates?.[0]?.content?.parts?.map((p) => p.text || '').join('').trim();
    if (!text) return fallbackMap;
    const parsed = JSON.parse(text.replace(/^```(?:json)?\s*|\s*```$/gi, '').trim());
    if (!Array.isArray(parsed?.explanations)) return fallbackMap;

    for (const entry of parsed.explanations) {
      if (
        typeof entry?.inventoryId === 'string' &&
        typeof entry?.explanation === 'string' &&
        entry.explanation.trim() &&
        fallbackMap.has(entry.inventoryId) &&
        usesOnlyKnownNumbers(entry.explanation, groundedById.get(entry.inventoryId))
      ) {
        fallbackMap.set(entry.inventoryId, entry.explanation.trim());
      }
    }
  } catch {
    // Fall back to deterministic explanations without blocking replenishment
  }

  return fallbackMap;
}

async function answerProposalQuestion({
  proposal,
  question,
  apiKey = process.env.GEMINI_API_KEY,
  fetchImpl = fetch,
  model = process.env.GEMINI_MODEL || DEFAULT_MODEL,
} = {}) {
  if (!question || typeof question !== 'string' || !question.trim()) {
    throw new Error('A non-empty question is required.');
  }
  if (!apiKey) {
    return (
      `Proposal v${proposal.version} (${proposal.status}) has ${proposal.items?.length || 0} ` +
      `item(s) totaling ${proposal.totalCost}.`
    );
  }

  const response = await fetchImpl(
    `https://generativelanguage.googleapis.com/v1beta/models/${encodeURIComponent(model)}:generateContent`,
    {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        'x-goog-api-key': apiKey,
      },
      body: JSON.stringify({
        contents: [{
          parts: [{
            text: [
              'Answer the shop owner question using ONLY the verified proposal data below.',
              'If the answer is not in the data, say so clearly.',
              `Proposal: ${JSON.stringify(proposal)}`,
              `Question: ${question.trim()}`,
            ].join('\n'),
          }],
        }],
      }),
    },
  );

  if (!response.ok) {
    throw new Error(`Gemini request failed (HTTP ${response.status}).`);
  }
  const result = await response.json();
  const text = result.candidates?.[0]?.content?.parts?.map((p) => p.text || '').join('').trim();
  return text || 'No answer could be generated from the proposal data.';
}

module.exports = {
  answerProposalQuestion,
  buildDeterministicExplanation,
  generateProposalExplanations,
  usesOnlyKnownNumbers,
};
