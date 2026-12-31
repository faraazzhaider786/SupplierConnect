// Deploys the API to Vercel. Run it with deploy_vercel.bat.
// Secrets are sent straight from your files to your Vercel project and are
// never printed.
const fs = require('fs');
const os = require('os');
const path = require('path');
const readline = require('readline');
const { spawnSync } = require('child_process');

const PROJECT = 'supplier-connect-api-fh786';
const URL = `https://${PROJECT}.vercel.app`;
const functionsDir = path.join(__dirname, '..');

function fail(message) {
  console.error(`\nSTOPPED: ${message}`);
  process.exit(1);
}

function vercel(args, { input, allowFail } = {}) {
  const result = spawnSync(`npx --yes vercel@latest ${args}`, {
    cwd: functionsDir,
    shell: true,
    input,
    stdio: [input === undefined ? 'inherit' : 'pipe', 'inherit', 'inherit'],
  });
  if (result.status !== 0 && !allowFail) fail(`"vercel ${args}" did not work.`);
  return result.status === 0;
}

function ask(question) {
  const rl = readline.createInterface({ input: process.stdin, output: process.stdout });
  return new Promise((resolve) => rl.question(question, (answer) => {
    rl.close();
    resolve(answer.trim().replace(/^"|"$/g, ''));
  }));
}

function readEnvFile() {
  const file = path.join(functionsDir, '.env');
  if (!fs.existsSync(file)) fail('functions\\.env is missing.');
  return require('dotenv').parse(fs.readFileSync(file));
}

async function readServiceAccount() {
  const downloads = path.join(os.homedir(), 'Downloads');
  const found = (fs.existsSync(downloads) ? fs.readdirSync(downloads) : [])
    .filter((name) => /^supplierconnect-ead23-firebase-adminsdk-.*\.json$/.test(name))
    .map((name) => path.join(downloads, name))
    .sort((a, b) => fs.statSync(b).mtimeMs - fs.statSync(a).mtimeMs);
  const file = found[0] || await ask(
    'No service account key found in Downloads.\n' +
    'Firebase console > Project settings > Service accounts > Generate new private key.\n' +
    'Then paste the full path of that .json file here: ',
  );
  if (!file || !fs.existsSync(file)) fail('Service account key file not found.');
  const key = JSON.parse(fs.readFileSync(file, 'utf8'));
  if (key.project_id !== 'supplierconnect-ead23' || !key.private_key) {
    fail('That file is not a service account key for supplierconnect-ead23.');
  }
  return JSON.stringify(key);
}

async function main() {
  const env = readEnvFile();
  if (!env.GEMINI_API_KEY) fail('GEMINI_API_KEY is empty in functions\\.env.');
  const serviceAccount = await readServiceAccount();

  console.log('\n[1/4] Signing in to Vercel');
  if (!vercel('whoami', { allowFail: true })) vercel('login');

  console.log('\n[2/4] Preparing the Vercel project');
  vercel(`project add ${PROJECT}`, { allowFail: true }); // Fails if it exists.
  vercel(`link --yes --project ${PROJECT}`);

  console.log('\n[3/4] Saving your keys in Vercel');
  const values = {
    GEMINI_API_KEY: env.GEMINI_API_KEY,
    GEMINI_MODEL: env.GEMINI_MODEL,
    FIREBASE_SERVICE_ACCOUNT: serviceAccount,
  };
  for (const [name, value] of Object.entries(values)) {
    if (value) vercel(`env add ${name} production --force`, { input: value });
  }

  console.log('\n[4/4] Deploying');
  vercel('deploy --prod --yes');

  console.log(`\nChecking ${URL}/health`);
  const response = await fetch(`${URL}/health`).catch(() => null);
  const body = response && response.ok ? await response.json().catch(() => null) : null;
  if (body?.status !== 'ok') {
    fail(`The API did not answer at ${URL}. Send a screenshot of this window.`);
  }
  console.log(`\nBackend is live: ${URL}`);
}

main().catch((error) => fail(error.message));
