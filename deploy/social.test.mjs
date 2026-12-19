import test from 'node:test';
import assert from 'node:assert/strict';

import {
  createEventHub,
  createSocialStore,
  renderShareHtml,
} from './social.mjs';

const A = 'user-aaaaaa';
const B = 'user-bbbbbb';
const C = 'user-cccccc';

const PROFILES = {
  [A]: { id: A, username: 'alice', nickname: 'Alice', avatar: 'https://img.test/a.png', bio: 'A' },
  [B]: { id: B, username: 'bob', nickname: 'Bob', avatar: '', bio: 'B' },
  [C]: { id: C, username: 'carol', nickname: 'Carol', avatar: '', bio: 'C' },
};

function setup(options = {}) {
  const calls = [];
  const clock = { value: 1_700_000_000_000 };
  const store = createSocialStore(':memory:', {
    now: () => clock.value,
    publicBaseUrl: 'https://player.test',
    fetchUsers: async (ids) => {
      calls.push([...ids]);
      return ids.map((id) => PROFILES[id]).filter(Boolean);
    },
    ...options,
  });
  return { store, clock, calls };
}

const song = (overrides = {}) => ({
  id: 123,
  nm: '夜曲',
  ar: '周杰伦',
  al: '十一月的萧邦',
  pc: 'https://img.test/cover.jpg',
  source: 'netease',
  ...overrides,
});

test('share stores full data but filters hidden fields on public read', async () => {
  const { store } = setup();
  const share = await store.createShare(A, {
    song: song(),
    platform: '网易云音乐',
    message: '听听这首',
    options: { showSharer: false, cover: false, album: true, lyric: true, progress: true },
    lyricSnippet: '一群嗜血的蚂蚁',
    progress: { positionMs: 42000, durationMs: 240000 },
  });
  assert.match(share.token, /^[A-Za-z0-9_-]{22}$/);
  assert.equal(share.url, `https://player.test/s/${share.token}`);
  assert.equal(share.song.pc, undefined);
  assert.equal(share.song.al, '十一月的萧邦');
  assert.equal(share.sharer, null);
  assert.equal(share.lyricSnippet, '一群嗜血的蚂蚁');
  assert.equal(share.progress.positionMs, 42000);

  const publicShare = await store.getShare(share.token);
  assert.equal(publicShare.token, share.token);
  assert.equal(publicShare.song.pc, undefined);
  assert.equal(publicShare.sharer, null);
  assert.equal(publicShare.owned, false);

  const asOwner = await store.getShare(share.token, { viewerId: A });
  assert.equal(asOwner.owned, true);
  assert.equal(asOwner.sharer, null);
  await assert.rejects(() => store.revokeShare(share.token, B), (error) => error.status === 403);
  await store.revokeShare(share.token, A);
  await assert.rejects(() => store.getShare(share.token), (error) => error.status === 410);
});

test('messages, unread cursor, idempotent retry and participant checks', async () => {
  const { store } = setup();
  const sent = await store.sendMessage(A, { to: B, kind: 'text', body: 'hello', clientId: 'c1' });
  assert.equal(sent.message.text, 'hello');
  assert.equal(sent.message.owned, true);
  const conversation = sent.conversation.id;

  const retry = await store.sendMessage(A, { to: B, kind: 'text', body: 'hello', clientId: 'c1' });
  assert.equal(retry.duplicate, true);
  assert.equal(retry.message.id, sent.message.id);

  const bobView = await store.listConversations(B);
  assert.equal(bobView.length, 1);
  assert.equal(bobView[0].unread, 1);
  assert.equal(bobView[0].peer.nickname, 'Alice');

  const messages = await store.listMessages(B, conversation);
  assert.equal(messages.messages.length, 1);
  assert.equal(messages.messages[0].owned, false);

  await assert.rejects(
    () => store.listMessages(C, conversation),
    (error) => error.status === 403,
  );

  const read = await store.markRead(B, conversation, sent.message.seq);
  assert.equal(read.unread, 0);
  const after = await store.listMessages(B, conversation, { afterSeq: sent.message.seq });
  assert.equal(after.messages.length, 0);

  const deleted = await store.deleteMessage(A, sent.message.id);
  assert.equal(deleted.message.deleted, true);
  const afterDelete = await store.listMessages(B, conversation);
  assert.equal(afterDelete.messages[0].text, '');
  assert.equal(afterDelete.messages[0].deleted, true);
});

test('song messages create a share card and revoke it on withdraw', async () => {
  const { store } = setup();
  const sent = await store.sendMessage(A, {
    to: B,
    kind: 'song',
    body: '分享给你',
    song: song(),
    platform: '网易云音乐',
  });
  assert.equal(sent.message.kind, 'song');
  assert.equal(sent.message.song.nm, '夜曲');
  assert.match(sent.message.shareToken, /^[A-Za-z0-9_-]{22}$/);
  const card = await store.getShare(sent.message.shareToken);
  assert.equal(card.sharer, null);
  assert.equal(card.song.al, '十一月的萧邦');

  await store.deleteMessage(A, sent.message.id);
  await assert.rejects(
    () => store.getShare(sent.message.shareToken),
    (error) => error.status === 410,
  );
});

test('blocks and dm policy are enforced', async () => {
  const { store } = setup();
  await store.setBlock(A, B, true);
  await assert.rejects(
    () => store.sendMessage(A, { to: B, body: 'hi' }),
    (error) => error.status === 403,
  );
  await assert.rejects(
    () => store.sendMessage(B, { to: A, body: 'hi' }),
    (error) => error.status === 403,
  );
  await assert.rejects(
    () => store.follow(B, A, true),
    (error) => error.status === 403,
  );
  await store.setBlock(A, B, false);

  await store.setPreferences(B, { dmPolicy: 'following' });
  await assert.rejects(
    () => store.sendMessage(C, { to: B, body: 'new chat' }),
    (error) => error.status === 403,
  );
  await store.follow(B, C, true);
  const allowed = await store.sendMessage(C, { to: B, body: 'now allowed' });
  assert.equal(allowed.message.text, 'now allowed');
});

test('follow, followers and feed', async () => {
  const { store } = setup();
  const result = await store.follow(A, B, true);
  assert.equal(result.following, true);
  assert.equal(result.followers, 1);
  assert.equal(result.followingCount, 0);
  const profile = await store.getProfile(B, A);
  assert.equal(profile.isFollowing, true);
  assert.equal(profile.followers, 1);

  const followers = await store.listFollows(B, 'followers');
  assert.deepEqual(followers.map((user) => user.id), [A]);

  await store.createShare(B, { song: song(), platform: '酷狗音乐' });
  const feed = await store.feed(A);
  assert.equal(feed.length, 1);
  assert.equal(feed[0].sharer.nickname, 'Bob');

  await assert.rejects(
    () => store.follow(A, A, true),
    (error) => error.status === 400,
  );
});

test('profile cache batches and expires', async () => {
  const { store, clock, calls } = setup();
  await store.getProfile(A, B);
  await store.getProfile(B);
  assert.equal(calls.length, 1);
  clock.value += 6 * 60 * 1000;
  await store.getProfile(A);
  assert.equal(calls.length, 2);
});

test('message rate limit is persisted in sqlite', async () => {
  const { store } = setup();
  for (let index = 0; index < 20; index += 1) {
    await store.sendMessage(A, { to: B, body: `message ${index}`, clientId: `c${index}` });
  }
  await assert.rejects(
    () => store.sendMessage(A, { to: B, body: 'too many', clientId: 'c21' }),
    (error) => error.status === 429,
  );
});

test('event hub sends frames, limits connections and cleans up', () => {
  const hub = createEventHub({ maxPerUser: 1, heartbeatMs: 1000, lifetimeMs: 10000 });
  const writes = [];
  const first = {
    write: (frame) => { writes.push(frame); return true; },
    end: () => { first.ended = true; },
  };
  const second = {
    write: (frame) => { writes.push(frame); return true; },
    end: () => { second.ended = true; },
  };
  const one = hub.subscribe('user-aaaaaa', first);
  const two = hub.subscribe('user-aaaaaa', second);
  assert.equal(first.ended, true);
  assert.equal(hub.connectionCount('user-aaaaaa'), 1);
  assert.equal(hub.publish('user-aaaaaa', 'message', { text: 'hi' }), 1);
  assert.ok(writes.some((frame) => frame.includes('event: message')));
  one.close();
  two.close();
  assert.equal(hub.connectionCount('user-aaaaaa'), 0);
  hub.closeAll();
});

test('share HTML escapes user content and hides options', async () => {
  const { store } = setup();
  const share = await store.createShare(A, {
    song: song({ nm: '</script><script>alert(1)</script>', pc: 'https://img.test/a.jpg' }),
    platform: '网易云音乐',
    message: '<img src=x onerror=alert(1)>',
    options: { showSharer: true },
  });
  const template = '<title><!--SHARE_TITLE--></title><!--SHARE_META--><script id="share-data"><!--SHARE_DATA--></script>';
  const html = renderShareHtml(template, share);
  assert.ok(html.includes('&lt;/script&gt;'));
  assert.ok(html.includes('&lt;img src=x onerror=alert(1)&gt;'));
  assert.ok(html.includes('\\u003c/script\\u003e'));
  assert.ok(!html.includes('</script><script>alert(1)'));
  assert.ok(html.includes('al:android:package'));
  assert.ok(html.includes('og:image'));

  const hidden = await store.createShare(A, {
    song: song(),
    platform: '网易云音乐',
    options: { cover: false, showSharer: false },
  });
  const hiddenHtml = renderShareHtml(template, hidden);
  assert.ok(!hiddenHtml.includes('og:image'));
  assert.ok(!hiddenHtml.includes('Alice'));

  const revoked = renderShareHtml(template, { ...share, revoked: true });
  assert.ok(revoked.includes('noindex'));
  assert.ok(revoked.includes('revoked'));
});

const follow = async (store, a, b) => store.follow(a, b, true);

test('listening and history follow each person\'s privacy setting, mutual by default', async () => {
  const { store, clock } = setup();
  await store.reportListening(A, { song: song(), platform: '网易云音乐', positionMs: 1000, durationMs: 200000 });
  await follow(store, B, A);
  assert.deepEqual(await store.friendsListening(B), [], '只有 B 关注 A，默认看不到');
  let profile = await store.getProfile(A, B);
  assert.equal(profile.listeningHidden, true);
  assert.deepEqual(profile.recentSongs, []);
  await follow(store, A, B);
  const [entry] = await store.friendsListening(B);
  assert.equal(entry.user.id, A);
  assert.equal(entry.song.nm, '夜曲');
  assert.equal(entry.positionMs, 1000);
  profile = await store.getProfile(A, B);
  assert.equal(profile.followsYou, true);
  assert.equal(profile.recentSongs[0].count, 1);
  assert.equal((await store.getProfile(A, '')).listeningHidden, true, '没登录的人看不到');
  assert.equal((await store.getProfile(A, C)).listeningHidden, true);

  await store.setPreferences(A, { listening: 'everyone' });
  assert.equal((await store.getProfile(A, C)).recentSongs.length, 1);
  assert.equal((await store.getPreferences(A)).dmPolicy, 'everyone', '只改给出的项');
  await store.setPreferences(A, { listening: 'none' });
  assert.deepEqual(await store.friendsListening(B), []);
  assert.equal((await store.getProfile(A, A)).recentSongs.length, 1, '自己总能看到');
  await assert.rejects(store.setPreferences(A, { listening: 'friends' }), /公开范围/);

  await store.setPreferences(A, { listening: 'mutual' });
  clock.value += 4 * 60 * 1000;
  assert.deepEqual(await store.friendsListening(B), [], '太久没报告就不算在听');
  await store.stopListening(A);
  assert.equal((await store.getProfile(A, B)).listening, null);
});

test('plays count a song again only after a new song or a long gap', async () => {
  const { store, clock } = setup();
  const report = (s) => store.reportListening(A, { song: s, positionMs: 0, durationMs: 1000 });
  await report(song());
  clock.value += 90 * 1000;
  await report(song());
  await report(song({ id: 456, nm: '晴天' }));
  clock.value += 40 * 60 * 1000;
  await report(song({ id: 456, nm: '晴天' }));
  const profile = await store.getProfile(A, A);
  assert.deepEqual(profile.topSongs.map((p) => [p.song.nm, p.count]), [['晴天', 2], ['夜曲', 1]]);
  assert.equal(profile.recentSongs[0].song.nm, '晴天');
});

test('timeline mixes shares, favorites and comments of people I follow', async () => {
  const comments = new Map([['c1', { author: A, content: '好听', deleted: 0 }]]);
  const { store, clock } = setup({ findComment: (id) => comments.get(id) || null });
  await follow(store, B, A);
  await follow(store, A, B);
  await store.createShare(A, { song: song(), platform: '网易云音乐' });
  clock.value += 1000;
  await store.recordActivity(A, { kind: 'favorite', song: song({ id: 9, nm: '稻香' }) });
  clock.value += 1000;
  await store.recordActivity(A, { kind: 'comment', song: song(), ref: 'c1' });
  await assert.rejects(store.recordActivity(B, { kind: 'comment', song: song(), ref: 'c1' }), /评论不存在/, '不能冒用别人的评论');
  let items = await store.timeline(B);
  assert.deepEqual(items.map((item) => item.type), ['comment', 'favorite', 'share']);
  assert.equal(items[0].text, '好听');
  assert.equal(items[1].song.nm, '稻香');

  comments.get('c1').deleted = 1;
  await store.recordActivity(A, { kind: 'favorite', song: song({ id: 9, nm: '稻香' }), removed: true });
  items = await store.timeline(B);
  assert.deepEqual(items.map((item) => item.type), ['share'], '删了评论、取消收藏后不再显示');

  await store.recordActivity(A, { kind: 'favorite', song: song({ id: 10, nm: '七里香' }) });
  await store.setPreferences(A, { activity: 'none' });
  assert.deepEqual((await store.timeline(B)).map((item) => item.type), ['share'], '关掉动态后收藏不显示');
  assert.deepEqual((await store.getProfile(A, B)).activities, []);
  await store.setBlock(B, A, true);
  assert.deepEqual(await store.timeline(B), []);
});
