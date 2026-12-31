const test = require('node:test');
const assert = require('node:assert/strict');
const { extractSales, matchProduct } = require('./voiceSales');

test('extractSales parses JSON and flags a quantity that was not spoken', async () => {
  const items = await extractSales('rice and two oil', ['Rice', 'Oil'], {
    apiKey: 'test-key',
    fetchImpl: async () => ({
      ok: true,
      json: async () => ({
        candidates: [{
          content: {
            parts: [{ text: '```json\n{"items":[{"name":"rice"},{"name":"oil","quantity":2}]}\n```' }],
          },
        }],
      }),
    }),
  });

  assert.deepEqual(items, [
    { name: 'rice', quantity: 1, quantityNote: 'No quantity was heard.' },
    { name: 'oil', quantity: 2, quantityNote: null },
  ]);
});

test('extractSales flags an unusable quantity instead of dropping the sale', async () => {
  const [item] = await extractSales('rice', ['Rice'], {
      apiKey: 'test-key',
      fetchImpl: async () => ({
        ok: true,
        json: async () => ({
          candidates: [{
            content: { parts: [{ text: '{"items":[{"name":"rice","quantity":0.5}]}' }] },
          }],
        }),
      }),
    });
  assert.equal(item.quantity, 1);
  assert.match(item.quantityNote, /0\.5/);
});

test('extractSales reports Gemini API rejection details without exposing the key', async () => {
  await assert.rejects(
    extractSales('rice', ['Rice'], {
      apiKey: 'private-test-key',
      fetchImpl: async (_url, options) => {
        assert.equal(options.headers['x-goog-api-key'], 'private-test-key');
        return {
          ok: false,
          status: 400,
          json: async () => ({
            error: { message: 'API key not valid. Please pass a valid API key.' },
          }),
        };
      },
    }),
    (error) => {
      assert.match(error.message, /HTTP 400\): API key not valid/);
      assert.doesNotMatch(error.message, /private-test-key/);
      return true;
    },
  );
});

test('matchProduct checks exact names, aliases, then partial names', () => {
  const products = [
    { productId: 'basmati', name: 'Premium Basmati Rice', aliases: ['long grain'] },
    { productId: 'oil', name: 'Cooking Oil', aliases: ['oil'] },
  ];

  assert.equal(matchProduct(' OIL ', products).productId, 'oil');
  assert.equal(matchProduct('grain', products).productId, 'basmati');
  assert.equal(matchProduct('unknown item', products), null);
});
