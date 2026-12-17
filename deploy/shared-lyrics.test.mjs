import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { createLyricStore, installSharedLyrics } from './shared-lyrics.mjs';

const alice = { id: 'alice', username: 'Alice' }, bob = { id: 'bob', username: 'Bob' };
const video = 'BV1d4411N7zD';
const status = (code) => (error) => error.status === code;

test('latest correction wins and withdrawing returns to the previous one', () => {
  const store = createLyricStore(':memory:');
  assert.equal(store.get(video, null), null);
  store.save({ video, lyric: '[00:43.40]故事的小黄花' }, alice);
  const second = store.save({ video: `${video}_p1`, lyric: '[43400,3000](43400,500,0)故', translation: '[00:43.40]flower' }, bob);
  assert.equal(second.userName, 'Bob');
  assert.equal(store.get(video, bob).owned, true);
  assert.equal(store.get(video, null).owned, false);
  assert.equal(store.get(`${video}_p2`, null), null);
  assert.throws(() => store.withdraw(video, alice), status(403));
  assert.equal(store.withdraw(video, bob).userName, 'Alice');
  assert.equal(store.withdraw(video, alice), null);
  assert.throws(() => store.withdraw(video, alice), status(404));
  store.close();
});

test('rejects anonymous writes, bad ids and text that is not timed lyrics', () => {
  const store = createLyricStore(':memory:');
  const lyric = '[00:01.00]a';
  assert.throws(() => store.save({ video, lyric }, null), status(401));
  assert.throws(() => store.save({ video: '../x', lyric }, alice), status(400));
  for (const bad of [null, '', 'hello', '[00:01.00]a\nplain', '[00:01.00]a\u0000', `[00:01.00]${'字'.repeat(40000)}`]) {
    assert.throws(() => store.save({ video, lyric: bad }, alice), status(400));
  }
  assert.equal(store.get(video, null), null);
  store.close();
});

test('keeps a bounded history and limits writes', () => {
  let time = 1;
  const store = createLyricStore(':memory:', { now: () => time });
  for (let i = 0; i < 25; i++) store.save({ video, lyric: `[00:01.00]v${i}` }, alice);
  const version = store.get(video, null).version;
  assert.equal(store.save({ video, lyric: '[00:01.00]v24' }, bob).version, version);
  for (let i = 0; i < 19; i++) store.withdraw(video, alice);
  assert.equal(store.withdraw(video, alice), null);
  for (let i = 0; i < 15; i++) store.save({ video, lyric: `[00:01.00]w${i}` }, alice);
  assert.throws(() => store.save({ video, lyric: '[00:01.00]x' }, alice), status(429));
  time += 3600 * 1000 + 1;
  store.save({ video, lyric: '[00:01.00]x' }, alice);
  store.close();
});

test('lyrics synced to an account are only visible to that account', () => {
  const store = createLyricStore(':memory:');
  const lyric = '[00:01.00]mine';
  assert.throws(() => store.saveMine({ video, lyric }, null), status(401));
  store.saveMine({ video, lyric: '[00:01.00]old' }, alice);
  assert.equal(store.saveMine({ video: `${video}_p1`, lyric }, alice).lyric, lyric);
  assert.equal(store.mine(video, bob), null);
  assert.equal(store.mine(video, null), null);
  assert.equal(store.get(video, bob), null);
  store.save({ video, lyric: '[00:01.00]shared' }, bob);
  assert.equal(store.mine(video, alice).lyric, lyric);
  store.save({ video, lyric: '[00:01.00]shared' }, alice);
  assert.equal(store.mine(video, alice), null);
  store.saveMine({ video, lyric }, alice);
  assert.equal(store.removeMine(video, alice), null);
  assert.equal(store.mine(video, alice), null);
  assert.equal(store.get(video, null).lyric, '[00:01.00]shared');
  store.close();
});

test('routes only accept bearer tokens for writes', () => {
  const dir = mkdtempSync(join(tmpdir(), 'lyrics-')); const routes = new Map();
  const add = (method) => (path, ...h) => routes.set(`${method} ${path}`, h.at(-1));
  const store = installSharedLyrics({ get: add('GET'), put: add('PUT'), delete: add('DELETE') }, {
    dataRoot: dir, jsonParser: () => {},
    resolveUser: (req) => (req.headers?.authorization === 'Bearer ok' || req.session ? { user: alice } : null),
  });
  const call = (route, token) => {
    const out = { code: 200 };
    const res = { set: () => res, status: (c) => { out.code = c; return res; }, json: (b) => { out.body = b; } };
    routes.get(route)({ headers: { authorization: token }, session: {}, get: () => token, query: { video }, body: { video, lyric: '[00:01.00]a' } }, res);
    return out;
  };
  try {
    assert.equal(call('PUT /social/lyrics', '').code, 401);
    assert.equal(call('PUT /social/lyrics', 'Bearer ok').body.lyric.owned, true);
    assert.equal(call('GET /social/lyrics', '').body.lyric.lyric, '[00:01.00]a');
    assert.equal(call('PUT /social/lyrics/mine', '').code, 401);
    assert.equal(call('PUT /social/lyrics/mine', 'Bearer ok').body.mine.lyric, '[00:01.00]a');
    assert.equal(call('GET /social/lyrics', '').body.mine, null);
    assert.equal(call('GET /social/lyrics', 'Bearer ok').body.mine.lyric, '[00:01.00]a');
    assert.equal(call('DELETE /social/lyrics/mine', 'Bearer ok').body.mine, null);
    assert.equal(call('DELETE /social/lyrics', 'Bearer ok').body.lyric, null);
  } finally { store.close(); rmSync(dir, { recursive: true, force: true }); }
});
