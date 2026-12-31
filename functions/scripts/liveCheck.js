// Checks the deployed backend with the demo accounts and writes
// test_results/live.json. It only reads and previews; it saves no sales and
// places no orders. Run populate_database.bat first.
const fs = require('node:fs');
const path = require('node:path');

const root = path.join(__dirname, '..', '..');
const URL_BASE = process.env.API_URL || 'https://supplier-connect-api-fh786.vercel.app';
const records = [];

async function check(id, area, title, expected, action) {
  const entry = { id, area, title, expected };
  const started = performance.now();
  try {
    entry.actual = String(await action());
    entry.result = 'Pass';
  } catch (error) {
    entry.actual = error.message;
    entry.result = 'Fail';
  }
  entry.ms = Math.round(performance.now() - started);
  records.push(entry);
  console.log(`${entry.result.padEnd(5)} ${id} ${title}: ${entry.actual}`);
}
const need = (condition, message) => { if (!condition) throw new Error(message); };

async function signIn(email, password) {
  const options = fs.readFileSync(path.join(root, 'lib', 'firebase_options.dart'), 'utf8');
  const key = options.match(/apiKey:\s*'([^']+)'/)[1];
  const response = await fetch(`https://identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=${key}`, {
    method: 'POST', headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ email, password, returnSecureToken: true }),
  });
  const body = await response.json();
  need(body.idToken, `Sign-in failed: ${body.error?.message}`);
  return body.idToken;
}

async function load(total, users, send) {
  const times = [];
  let errors = 0;
  let next = 0;
  await Promise.all(Array.from({ length: users }, async () => {
    while (next < total) {
      next += 1;
      const begin = performance.now();
      const response = await send();
      await response.arrayBuffer();
      times.push(performance.now() - begin);
      if (!response.ok) errors += 1;
    }
  }));
  times.sort((a, b) => a - b);
  const at = (share) => Math.round(times[Math.min(times.length - 1, Math.floor(times.length * share))]);
  need(errors === 0, `${errors} of ${total} failed`);
  return { p50: at(0.5), p95: at(0.95), text: `half within ${at(0.5)} ms, 95% within ${at(0.95)} ms, slowest ${at(1)} ms, 0 errors` };
}

async function main() {
  const accounts = fs.readFileSync(path.join(root, 'demo_accounts.txt'), 'utf8');
  const password = accounts.match(/^Password: (.+)$/m)[1].trim();
  const shop = await signIn('madina@supplierconnect.test', password);
  const wholesaler = await signIn('capital@supplierconnect.test', password);
  const call = (token, method, route, body) => fetch(URL_BASE + route, {
    method,
    headers: { 'content-type': 'application/json', ...(token ? { authorization: `Bearer ${token}` } : {}) },
    body: body && JSON.stringify(body),
  });

  await check('LIVE-01', 'Availability', 'Backend answers over HTTPS', 'Status ok', async () => {
    const response = await fetch(`${URL_BASE}/health`);
    need((await response.json()).status === 'ok', `HTTP ${response.status}`);
    return 'Status ok';
  });
  await check('LIVE-02', 'Performance', 'Health check: 100 requests, 10 at a time', '95% within 2000 ms, no errors', async () => {
    const result = await load(100, 10, () => fetch(`${URL_BASE}/health`));
    need(result.p95 <= 2000, result.text);
    return result.text;
  });
  await check('LIVE-03', 'Performance', 'Signed-in order list: 50 requests, 5 at a time', '95% within 4000 ms, no errors', async () => {
    const result = await load(50, 5, () => call(shop, 'GET', '/purchases/orders'));
    need(result.p95 <= 4000, result.text);
    return result.text;
  });
  await check('LIVE-04', 'Security', 'Private routes without a token, and shop routes as a wholesaler', '401 and 403', async () => {
    const codes = [(await call(null, 'GET', '/purchases/orders')).status, (await call(wholesaler, 'GET', '/agent/proposals')).status];
    need(codes.join() === '401,403', codes.join());
    return `HTTP ${codes.join(' and ')}`;
  });
  const phrases = [
    ['LIVE-05', 'English', 'two packets of sugar and one cooking oil', { sugar: 2, oil: 1 }],
    ['LIVE-06', 'Roman Urdu', 'teen packet cheeni aur do Olpers doodh', { sugar: 3, milk: 2 }],
    ['LIVE-07', 'Urdu', 'پانچ پیکٹ چینی اور ایک تپال چائے', { sugar: 5, tea: 1 }],
  ];
  for (const [id, language, transcript, wanted] of phrases) {
    await check(id, 'Generative AI', `Real Gemini reads ${language}: "${transcript}"`, Object.entries(wanted).map(([key, count]) => `${key} ${count}`).join(', '), async () => {
      const response = await call(shop, 'POST', '/sales/voice/preview', { transcript });
      const body = await response.json();
      need(response.ok, body.error);
      const found = Object.fromEntries(body.items.map((item) => [String(item.matchedInventoryId).split('_local_demo_')[1], item.quantity]));
      need(Object.entries(wanted).every(([key, count]) => found[key] === count), `Got ${JSON.stringify(body.items.map((item) => [item.spokenName, item.quantity, item.matchedProductName]))}`);
      return body.items.map((item) => `${item.matchedProductName} x ${item.quantity}`).join(', ');
    });
  }
  let proposal;
  await check('LIVE-08', 'Agentic AI', 'Restocking agent runs on the live demo shop', 'A proposal with several products and compared wholesalers', async () => {
    const response = await call(shop, 'POST', '/agent/replenishment/run', {});
    const body = await response.json();
    need(response.ok && body.proposal, body.error || 'No proposal');
    proposal = body.proposal;
    return `${proposal.items.length} products from ${proposal.supplierGroups.length} wholesaler(s), total Rs. ${proposal.totalCost}`;
  });
  await check('LIVE-09', 'Generative AI', 'Owner asks why a wholesaler was chosen', 'An answer from the proposal data', async () => {
    need(proposal, 'No proposal to ask about');
    const response = await call(shop, 'POST', `/agent/proposals/${proposal.proposalId}/ask`, { question: `In one sentence, why was ${proposal.items[0].selectedSupplierName} chosen for ${proposal.items[0].productName}?` });
    const body = await response.json();
    need(response.ok && body.answer.length > 10, body.error || 'Empty answer');
    return body.answer.trim().slice(0, 400);
  });

  fs.mkdirSync(path.join(root, 'test_results'), { recursive: true });
  fs.writeFileSync(path.join(root, 'test_results', 'live.json'), JSON.stringify({ suite: 'live', url: URL_BASE, ranAt: new Date().toISOString(), records }, null, 2));
  process.exitCode = records.some((entry) => entry.result === 'Fail') ? 1 : 0;
}

main().catch((error) => {
  console.error('FAILED:', error.message);
  process.exit(1);
});
