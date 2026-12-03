import test from 'node:test';
import assert from 'node:assert/strict';
import { createRecommendationServer, validateRequest, validateSelection } from './ai_recommendation_server.mjs';

const payload = {
  candidates: [
    { id: 'wikipedia-ja-1', name: '庭園', prefecture: '東京都', theme: 'nature', description: '都内の庭園' },
    { id: 'wikipedia-ja-2', name: '神社', prefecture: '東京都', theme: 'culture', description: '都内の神社' },
  ],
  saved: [{ name: '公園', theme: 'nature', status: 'wantToGo', favorite: true, weight: 7 }],
  limit: 2,
};

test('候補外IDと重複を拒否する', () => {
  assert.equal(validateRequest(payload).candidates.length, 2);
  assert.throws(() => validateSelection(
    { recommendations: [{ id: 'wikipedia-ja-999', reason: '架空' }] },
    payload.candidates, 1));
  assert.throws(() => validateSelection(
    { recommendations: [
      { id: 'wikipedia-ja-1', reason: '自然' },
      { id: 'wikipedia-ja-1', reason: '重複' },
    ] }, payload.candidates, 2));
});

test('Responses APIには保存メモを含まず、候補ID限定で問い合わせる', async () => {
  let providerBody;
  const server = createRecommendationServer({
    apiKey: 'test-only',
    model: 'test-model',
    fetcher: async (_url, options) => {
      providerBody = JSON.parse(options.body);
      return new Response(JSON.stringify({
        output: [{ content: [{ type: 'output_text', text: JSON.stringify({
          recommendations: [
            { id: 'wikipedia-ja-2', reason: '文化も楽しめる' },
            { id: 'wikipedia-ja-1', reason: '自然の好みに合う' },
          ],
        }) }] }],
      }), { status: 200 });
    },
  });
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  try {
    const response = await fetch(`http://127.0.0.1:${server.address().port}/recommend`, {
      method: 'POST',
      body: JSON.stringify(payload),
    });
    assert.equal(response.status, 200);
    assert.equal((await response.json()).recommendations[0].id, 'wikipedia-ja-2');
    assert.equal(providerBody.store, false);
    assert.deepEqual(
      providerBody.text.format.schema.properties.recommendations.items.properties.id.enum,
      ['wikipedia-ja-1', 'wikipedia-ja-2']);
  } finally {
    await new Promise((resolve) => server.close(resolve));
  }
});
