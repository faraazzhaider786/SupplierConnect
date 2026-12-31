// Small per-user limit for routes that call Gemini. It is kept in memory, so
// each running server instance counts separately.
function createRateLimit({ limit = 20, windowMs = 60 * 1000, now = Date.now } = {}) {
  const hits = new Map();
  return function rateLimit(req, res, next) {
    const current = now();
    if (hits.size > 5000) hits.clear();
    const recent = (hits.get(req.uid) || []).filter((time) => current - time < windowMs);
    if (recent.length >= limit) {
      hits.set(req.uid, recent);
      return res.status(429).json({ error: 'Too many requests. Wait a minute and try again.' });
    }
    recent.push(current);
    hits.set(req.uid, recent);
    return next();
  };
}

module.exports = { createRateLimit };
