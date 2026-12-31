// Reads test_results and says whether every test passed.
const fs = require('node:fs');
const path = require('node:path');

const folder = path.join(__dirname, '..', '..', 'test_results');
const read = (name) => (fs.existsSync(path.join(folder, name)) ? fs.readFileSync(path.join(folder, name), 'utf8') : '');
const problems = [];

if (!/^\S+ fail 0\s*$/m.test(read('backend_tests.txt'))) problems.push('Backend unit and integration tests');
if (!read('flutter_analyze.txt').includes('No issues found')) problems.push('Flutter code check');
if (!read('flutter_tests.txt').includes('All tests passed!')) problems.push('Flutter tests');
for (const suite of ['system', 'security', 'reliability', 'performance']) {
  const text = read(`${suite}.json`);
  const failed = text ? JSON.parse(text).records.filter((entry) => entry.result !== 'Pass') : null;
  if (!failed) problems.push(`${suite}: no results`);
  else for (const entry of failed) problems.push(`${entry.id} ${entry.title}: ${entry.actual}`);
}
console.log(problems.length === 0 ? '\nEVERY TEST PASSED.' : `\nNOT PASSED:\n- ${problems.join('\n- ')}`);
process.exitCode = problems.length === 0 ? 0 : 1;
