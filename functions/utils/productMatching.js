function normalizeProductText(value) {
  return typeof value === 'string'
    ? value.trim().replace(/\s+/g, ' ').toLowerCase()
    : '';
}

// Finds the shop's own stock item for a wholesaler product, so buying "Sugar"
// tops up the existing "Sugar" instead of creating a second one.
function findInventoryMatch(inventoryDocs, { shopUid, productId, name, unit }) {
  const direct = inventoryDocs.find(
    (doc) => doc.id === `${shopUid}_${productId}`,
  );
  if (direct) return direct;
  const targetName = normalizeProductText(name);
  const targetUnit = normalizeProductText(unit) || 'unit';
  const matches = inventoryDocs.filter((doc) => {
    const data = doc.data() || {};
    return (
      targetName &&
      normalizeProductText(data.name || data.productName) === targetName &&
      (normalizeProductText(data.unit) || 'unit') === targetUnit
    );
  });
  return matches.length === 1 ? matches[0] : null;
}

module.exports = { findInventoryMatch, normalizeProductText };
