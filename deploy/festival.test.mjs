import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, rmSync, utimesSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

import { createMidnightVideo, installFestival } from './festival.mjs';

test('time comes with the offset of single-zone countries and the midnight video', () => {
  let route;
  installFestival({ get: (path, handler) => { route = { path, handler }; } }, { videoFile: '/nonexistent/festival.json', now: () => 1_800_000_000_000 });
  assert.equal(route.path, '/festival/time');
  const ask = (country) => {
    const answer = { headers: {} };
    route.handler(
      { get: (name) => (name === 'CF-IPCountry' ? country : undefined) },
      { set: (name, value) => { answer.headers[name] = value; }, json: (body) => { answer.body = body; } },
    );
    return answer;
  };
  const { body, headers } = ask('CN');
  assert.deepEqual(body, {
    code: 0,
    now: 1_800_000_000_000,
    offset: 480,
    video: { bvid: 'BV1ad4y1V7wb', title: '恭喜发财', artist: '刘德华', at: 25400 },
  });
  assert.equal(headers['Cache-Control'], 'no-store');
  assert.deepEqual(['GB', 'IN', 'US', 'XX', 'T1', undefined].map((country) => ask(country).body.offset), [0, 330, null, null, null, null]);
});

test('the midnight video can be changed or removed on the server without a restart', () => {
  const dir = mkdtempSync(join(tmpdir(), 'festival-'));
  const file = join(dir, 'festival.json');
  let stamp = 1_700_000_000;
  const write = (text) => {
    writeFileSync(file, text);
    utimesSync(file, ++stamp, stamp);
  };
  try {
    const video = createMidnightVideo(file);
    assert.equal(video().bvid, 'BV1ad4y1V7wb');
    write(JSON.stringify({ video: { bvid: 'BV1Z26nYYEdj', title: ' 恭喜发财 ', artist: '刘德华', at: 1000, extra: 1 } }));
    assert.deepEqual(video(), { bvid: 'BV1Z26nYYEdj', title: '恭喜发财', artist: '刘德华', at: 1000 });
    write('{"video": null}');
    assert.equal(video(), null);
    for (const bad of ['{', '{}', '{"video": {"bvid": "x", "title": "a", "artist": "b", "at": 1}}', '{"video": {"bvid": "BV1Z26nYYEdj", "title": "a", "artist": "b", "at": -1}}']) {
      write(bad);
      assert.equal(video().bvid, 'BV1ad4y1V7wb', bad);
    }
    rmSync(file);
    assert.equal(video().bvid, 'BV1ad4y1V7wb');
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
