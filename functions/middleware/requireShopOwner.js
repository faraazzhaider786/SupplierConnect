const admin = require('firebase-admin');

// The user ID comes from the verified token and the role from Firestore.
// Neither is ever read from the request body.
// A role never changes after sign-up (the database rules forbid it), so it is
// remembered for five minutes instead of being read on every request.
const ROLE_TTL_MS = 5 * 60 * 1000;
const knownRoles = new Map();

async function roleOf(uid) {
  const known = knownRoles.get(uid);
  if (known && known.until > Date.now()) return known.role;
  const profile = await admin.firestore().collection('users').doc(uid).get();
  const role = profile.data()?.role;
  if (role) {
    if (knownRoles.size > 5000) knownRoles.clear();
    knownRoles.set(uid, { role, until: Date.now() + ROLE_TTL_MS });
  }
  return role;
}

function requireRole(...roles) {
  return async function checkRole(req, res, next) {
    const authorization = req.get('authorization') || '';
    const match = authorization.match(/^Bearer\s+(.+)$/i);
    if (!match) {
      return res.status(401).json({ error: 'Sign in is required.' });
    }

    try {
      const decoded = await admin.auth().verifyIdToken(match[1]);
      const role = await roleOf(decoded.uid);
      if (!roles.includes(role)) {
        return res.status(403).json({
          error: `This action is available to ${roles.join(' and ')} accounts only.`,
        });
      }
      req.uid = decoded.uid;
      req.role = role;
      if (role === 'Shop Owner') req.shopUid = decoded.uid;
      return next();
    } catch (error) {
      console.error('API authentication failed:', error.message);
      if (process.env.FIREBASE_AUTH_EMULATOR_HOST) {
        return res.status(401).json({
          error:
            'Auth emulator is active on the backend, so production sign-in tokens are rejected. ' +
            'Run "npm run start:functions" (functions-only emulator) or sign in via the Auth emulator.',
        });
      }
      return res.status(401).json({
        error: `Your session is invalid (${error.code || 'auth/invalid-token'}). Sign in again.`,
      });
    }
  };
}

const requireShopOwner = requireRole('Shop Owner');
const requireWholesaler = requireRole('Wholesaler');
const requireMember = requireRole('Shop Owner', 'Wholesaler');

module.exports = { requireMember, requireRole, requireShopOwner, requireWholesaler };
