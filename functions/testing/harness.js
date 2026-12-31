// Runs the real API over HTTP. With the Firebase emulators it uses real
// sign-in tokens, real transactions and the real security rules. Without them
// it uses the in-memory database, and tests that need rules are skipped.
const fs = require('node:fs');
const path = require('node:path');
const Module = require('node:module');

const PROJECT = 'supplierconnect-ead23';
const onEmulator = Boolean(process.env.FIRESTORE_EMULATOR_HOST && process.env.FIREBASE_AUTH_EMULATOR_HOST);
const RESULTS = path.join(__dirname, '..', '..', 'test_results');
const realFetch = global.fetch;

async function createHarness(suite) {
  let db;
  const tokens = new Map();
  const gemini = { mode: 'ok', text: '{"items":[]}', calls: 0, prompts: [] };
  const admin = require('firebase-admin');
  if (onEmulator) {
    admin.initializeApp({ projectId: PROJECT });
    db = admin.firestore();
    // Each suite starts empty, so one suite's data cannot change another's.
    await realFetch(
      `http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${PROJECT}/databases/(default)/documents`,
      { method: 'DELETE' },
    );
  } else {
    const { createFakeDb } = require('./fakeDb');
    db = createFakeDb().db;
    const fakeAdmin = {
      apps: [{}],
      firestore: () => db,
      auth: () => ({
        verifyIdToken: async (token) => {
          if (!token.startsWith('valid-')) throw Object.assign(new Error('bad token'), { code: 'auth/argument-error' });
          return { uid: token.slice(6) };
        },
      }),
    };
    const load = Module._load;
    Module._load = function loadFake(request, ...rest) {
      return request === 'firebase-admin' ? fakeAdmin : load.call(this, request, ...rest);
    };
  }
  process.env.GEMINI_API_KEY = 'test-key';
  delete process.env.FUNCTIONS_EMULATOR;
  delete process.env.VERCEL;
  global.fetch = async (url, options) => {
    if (!String(url).includes('generativelanguage')) return realFetch(url, options);
    gemini.calls += 1;
    gemini.prompts.push(options.body);
    if (gemini.mode === 'offline') throw new TypeError('fetch failed');
    if (gemini.mode === 'error') return new Response('{"error":{"message":"overloaded"}}', { status: 503 });
    return new Response(JSON.stringify({ candidates: [{ content: { parts: [{ text: gemini.text }] } }] }));
  };
  const { app } = require('../index');
  const server = await new Promise((resolve) => {
    const started = app.listen(0, '127.0.0.1', () => resolve(started));
  });
  const baseUrl = `http://127.0.0.1:${server.address().port}`;

  async function user(uid, profile) {
    if (onEmulator) {
      const email = `${uid}@${suite}.test`;
      const response = await realFetch(
        `http://${process.env.FIREBASE_AUTH_EMULATOR_HOST}/identitytoolkit.googleapis.com/v1/accounts:signUp?key=test`,
        { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ email, password: 'Testing123', returnSecureToken: true }) },
      );
      const account = await response.json();
      tokens.set(uid, { token: account.idToken, id: account.localId, email });
    } else {
      tokens.set(uid, { token: `valid-${uid}`, id: uid, email: `${uid}@${suite}.test` });
    }
    const { id, email } = tokens.get(uid);
    if (profile) await db.collection('users').doc(id).set({ uid: id, email, ...profile });
    return id;
  }

  const records = [];
  return {
    db, gemini, baseUrl, onEmulator, user, app,
    id: (uid) => tokens.get(uid).id,
    token: (uid) => tokens.get(uid).token,
    raw: (route, options) => realFetch(baseUrl + route, options),
    async api(uid, method, route, body) {
      const response = await realFetch(baseUrl + route, {
        method,
        headers: { authorization: `Bearer ${tokens.get(uid).token}`, 'content-type': 'application/json' },
        body: body === undefined ? undefined : JSON.stringify(body),
      });
      return { status: response.status, body: await response.json().catch(() => ({})) };
    },
    // Talks to the database directly, as a modified app would.
    async direct(uid, method, documentPath, fields, mask) {
      const query = mask ? `?${mask.map((name) => `updateMask.fieldPaths=${name}`).join('&')}` : '';
      const response = await realFetch(
        `http://${process.env.FIRESTORE_EMULATOR_HOST}/v1/projects/${PROJECT}/databases/(default)/documents/${documentPath}${query}`,
        {
          method,
          headers: { 'content-type': 'application/json', ...(uid ? { authorization: `Bearer ${tokens.get(uid).token}` } : {}) },
          body: fields ? JSON.stringify({ fields: toFirestore(fields) }) : undefined,
        },
      );
      return response.status;
    },
    async get(documentPath) {
      const [collection, id] = documentPath.split('/');
      const snapshot = await db.collection(collection).doc(id).get();
      return snapshot.exists ? snapshot.data() : null;
    },
    async count(collection, field, value) {
      return (await db.collection(collection).where(field, '==', value).get()).docs.length;
    },
    // Records one test case for the report, and still fails the test run.
    async record(id, area, title, expected, action) {
      const started = performance.now();
      const entry = { id, area, title, expected };
      try {
        entry.actual = String(await action());
        entry.result = 'Pass';
      } catch (error) {
        entry.actual = error.message.split('\n')[0];
        entry.result = 'Fail';
        throw error;
      } finally {
        entry.ms = Math.round(performance.now() - started);
        records.push(entry);
      }
    },
    close() {
      server.closeAllConnections();
      server.close();
      global.fetch = realFetch;
      fs.mkdirSync(RESULTS, { recursive: true });
      fs.writeFileSync(path.join(RESULTS, `${suite}.json`), JSON.stringify({
        suite, ranAt: new Date().toISOString(), node: process.version,
        database: onEmulator ? 'Firebase emulators (Auth and Firestore)' : 'in-memory database', records,
      }, null, 2));
    },
  };
}

function toFirestore(fields) {
  const convert = (value) => {
    if (value === null) return { nullValue: null };
    if (typeof value === 'boolean') return { booleanValue: value };
    if (typeof value === 'number') return Number.isInteger(value) ? { integerValue: String(value) } : { doubleValue: value };
    if (Array.isArray(value)) return { arrayValue: { values: value.map(convert) } };
    if (typeof value === 'object') return { mapValue: { fields: toFirestore(value) } };
    return { stringValue: String(value) };
  };
  return Object.fromEntries(Object.entries(fields).map(([key, value]) => [key, convert(value)]));
}

const percentile = (values, share) => {
  const sorted = [...values].sort((a, b) => a - b);
  return Number(sorted[Math.min(sorted.length - 1, Math.floor(sorted.length * share))].toFixed(1));
};

module.exports = { createHarness, onEmulator, percentile, RESULTS };
