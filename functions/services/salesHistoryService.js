const DAY_MS = 24 * 60 * 60 * 1000;

// Uses the existing sales index (ownerUid, createdAt descending).
async function loadRecentSales(db, shopUid, { days = 21, now = new Date() } = {}) {
  const since = new Date(now.getTime() - (days + 1) * DAY_MS);
  const snapshot = await db
    .collection('sales')
    .where('ownerUid', '==', shopUid)
    .where('createdAt', '>=', since)
    .orderBy('createdAt', 'desc')
    .get();
  return snapshot.docs.map((doc) => doc.data() || {});
}

module.exports = { loadRecentSales };
