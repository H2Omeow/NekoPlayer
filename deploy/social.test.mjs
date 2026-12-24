import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { DatabaseSync } from 'node:sqlite';

import {
  createEventHub,
  createSocialStore,
  installSocial,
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
  assert.deepEqual(followers.users.map((user) => user.id), [A]);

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

  await store.setPreferences(A, { history: 'everyone' });
  profile = await store.getProfile(A, C);
  assert.equal(profile.recentSongs.length, 1);
  assert.equal(profile.listening, null, '正在听单独设置，没跟着放开');
  assert.equal((await store.getPreferences(A)).dmPolicy, 'everyone', '只改给出的项');
  await store.setPreferences(A, { listening: 'none' });
  assert.deepEqual(await store.friendsListening(B), []);
  assert.equal((await store.getProfile(A, C)).recentSongs.length, 1, '听歌记录没跟着关掉');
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

test('1.8.3 clients still control both halves of the settings that were split', async () => {
  const { store } = setup();
  // 1.8.3 总是三项一起交
  let prefs = await store.setPreferences(A, { dmPolicy: 'everyone', listening: 'none', activity: 'mutual' });
  assert.deepEqual([prefs.listening, prefs.history, prefs.favorites, prefs.comments], ['none', 'none', 'mutual', 'mutual']);
  prefs = await store.setPreferences(A, { dmPolicy: 'everyone', listening: 'none', activity: 'everyone' });
  assert.deepEqual([prefs.favorites, prefs.comments, prefs.activity], ['everyone', 'everyone', 'everyone']);

  // 新客户端单独改过一项后，旧客户端只改私信，不能把细分的设置抹平
  await store.setPreferences(A, { comments: 'none' });
  await store.setPreferences(A, { history: 'followers' });
  prefs = await store.getPreferences(A);
  assert.equal(prefs.activity, 'none', '两项不一样时报严的');
  prefs = await store.setPreferences(A, { dmPolicy: 'following', listening: prefs.listening, activity: prefs.activity });
  assert.deepEqual(
    [prefs.dmPolicy, prefs.listening, prefs.history, prefs.favorites, prefs.comments],
    ['following', 'none', 'followers', 'everyone', 'none'],
  );
  await assert.rejects(store.setPreferences(A, { playlists: 'friends' }), /公开范围/);
  await assert.rejects(store.setPreferences(A, { listening: 'none', activity: 'x' }), /公开范围/);
});

test('the New Year frame goes to everyone who shows up on those days and stays theirs', async () => {
  const { store, clock } = setup();
  const visit = (user, date) => {
    clock.value = date;
    store.grantFrames(user);
  };
  visit(C, Date.UTC(2026, 11, 30, 11, 59));
  visit(C, Date.UTC(2027, 0, 4, 12));
  assert.deepEqual((await store.getPreferences(C)).frames, [], '不在那几天里不送');
  assert.equal(store.takeNewFrame(C), '');

  visit(A, Date.UTC(2026, 11, 31));
  let prefs = await store.getPreferences(A);
  assert.deepEqual([prefs.frame, prefs.frames], ['newyear2027', ['newyear2027']], '送了就戴上');
  assert.equal(store.takeNewFrame(A), 'newyear2027');
  assert.equal(store.takeNewFrame(A), '', '只告诉一次');
  assert.equal((await store.getProfile(A, B)).frame, 'newyear2027', '别人也看得到');

  // 摘下以后再来，不会又给戴上；改别的设置也不影响它
  prefs = await store.setPreferences(A, { frame: '' });
  assert.deepEqual([prefs.frame, prefs.frames], ['', ['newyear2027']]);
  visit(A, Date.UTC(2027, 0, 2));
  await store.setPreferences(A, { dmPolicy: 'following' });
  assert.equal((await store.getProfile(A, B)).frame, '');
  // 过了那几天照样能戴
  clock.value = Date.UTC(2027, 5, 1);
  await store.setPreferences(A, { frame: 'newyear2027' });
  assert.equal((await store.getPreferences(A)).frame, 'newyear2027');

  await assert.rejects(store.setPreferences(B, { frame: 'newyear2027' }), /还没有这个头像框/);
  await assert.rejects(store.setPreferences(A, { frame: 'spring' }), /还没有这个头像框/);
  await assert.rejects(store.setPreferences(A, { frame: null }), /还没有这个头像框/);
});

test('settings saved before the split carry over when the database is upgraded', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'social-'));
  const file = join(dir, 'social.sqlite');
  try {
    const old = new DatabaseSync(file);
    old.exec(`
      CREATE TABLE social_prefs (user TEXT PRIMARY KEY, dm_policy TEXT NOT NULL DEFAULT 'everyone', updated INTEGER NOT NULL,
        listening TEXT NOT NULL DEFAULT 'mutual', activity TEXT NOT NULL DEFAULT 'mutual');
      INSERT INTO social_prefs VALUES('${A}','following',1,'none','everyone');
      CREATE TABLE listening (user TEXT PRIMARY KEY, song_key TEXT NOT NULL, song TEXT NOT NULL, platform TEXT NOT NULL DEFAULT '',
        position_ms INTEGER NOT NULL DEFAULT 0, duration_ms INTEGER NOT NULL DEFAULT 0, started INTEGER NOT NULL, updated INTEGER NOT NULL);
    `);
    old.close();
    for (let round = 0; round < 2; round += 1) {
      const store = createSocialStore(file, { fetchUsers: async () => [] });
      const prefs = await store.getPreferences(A);
      assert.deepEqual(
        [prefs.dmPolicy, prefs.listening, prefs.history, prefs.favorites, prefs.comments, prefs.playlists],
        ['following', 'none', round ? 'everyone' : 'none', 'everyone', 'everyone', 'mutual'],
      );
      // 再打开一次不能把后来改的又盖回去
      await store.setPreferences(A, { history: 'everyone' });
      store.close();
    }
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test('follow lists page, mark relations and leave out blocked people', async () => {
  const { store, clock } = setup();
  await follow(store, A, C);
  clock.value += 1000;
  await follow(store, B, C);
  await follow(store, C, A);
  let page = await store.listFollows(C, 'followers', { viewerId: A, limit: 1 });
  assert.deepEqual([page.users.map((user) => user.id), page.more], [[B], true], '新的在前');
  page = await store.listFollows(C, 'followers', { viewerId: A, limit: 1, offset: 1 });
  assert.deepEqual([page.users[0].id, page.users[0].isSelf, page.more], [A, true, false]);
  const [me] = (await store.listFollows(A, 'following', { viewerId: B })).users;
  assert.deepEqual([me.id, me.isFollowing, me.followsYou], [C, true, false]);

  await store.setBlock(A, B, true);
  assert.deepEqual((await store.listFollows(C, 'followers', { viewerId: A })).users.map((user) => user.id), [A]);
  assert.deepEqual(await store.listFollows(A, 'following', { viewerId: B }), { users: [], more: false });
});

test('blocking drops follows both ways and a follow is announced once a day', async () => {
  const { store, clock } = setup();
  assert.equal((await store.follow(A, B, true)).notify, true);
  assert.equal((await store.follow(A, B, true)).notify, false, '本来就关注着');
  await store.follow(A, B, false);
  assert.equal((await store.follow(A, B, true)).notify, false, '取消再关注不重复提醒');
  await store.follow(B, A, true);
  await store.setBlock(B, A, true);
  const profile = await store.getProfile(B, A);
  assert.deepEqual([profile.isFollowing, profile.followsYou, profile.blocked, profile.blockedByMe], [false, false, true, false]);
  assert.equal((await store.getProfile(A, B)).blockedByMe, true);
  assert.equal((await store.follow(A, B, false)).following, false, '被拉黑后仍然可以取消关注');
  await store.setBlock(B, A, false);
  clock.value += 25 * 3600 * 1000;
  assert.equal((await store.follow(A, B, true)).notify, true);
});

test('opening a chat neither gets around the message policy nor shows up in lists', async () => {
  const { store, clock } = setup();
  await store.setPreferences(B, { dmPolicy: 'following' });
  const opened = await store.openConversation(A, B);
  assert.match(opened.id, /^[a-f0-9]{32}$/);
  await assert.rejects(store.sendMessage(A, { to: B, body: 'hi' }), /只接受关注对象/);
  assert.deepEqual(await store.listConversations(A), []);

  await store.sendMessage(B, { to: A, body: '你好' });
  clock.value += 1000;
  await store.sendMessage(A, { to: B, body: '对方先说过话，可以回' });
  const [before] = await store.listConversations(B);
  clock.value += 1000;
  await store.openConversation(B, A);
  assert.equal((await store.listConversations(B))[0].updatedAt, before.updatedAt, '点开不算有新消息');
});

test('songs sent in private messages do not push signed shares out', async () => {
  const { store, clock } = setup();
  await follow(store, A, B);
  await store.createShare(B, { song: song(), platform: '网易云音乐' });
  for (let index = 0; index < 35; index += 1) {
    clock.value += 61 * 1000;
    await store.sendMessage(B, { to: C, kind: 'song', song: song({ id: 1000 + index }) });
  }
  assert.equal((await store.feed(A)).length, 1);
  assert.equal((await store.listUserShares(B, A)).length, 1);
});

test('a pause is not another play, and old plays are pruned', async () => {
  const { store, clock } = setup();
  const report = (s) => store.reportListening(A, { song: s, positionMs: 0, durationMs: 1000 });
  await report(song());
  await store.stopListening(A);
  assert.equal((await store.getProfile(A, A)).listening, null);
  clock.value += 30 * 1000;
  await report(song());
  const profile = await store.getProfile(A, A);
  assert.equal(profile.listening.song.nm, '夜曲');
  assert.equal(profile.topSongs[0].count, 1);
  for (let index = 1; index <= 1250; index += 1) {
    clock.value += 60 * 1000;
    await report(song({ id: index, nm: `歌${index}` }));
  }
  assert.equal((await store.getProfile(A, A)).recentSongs[0].song.nm, '歌1250');
});

const publish = (store, user, id, songs, extra = {}) => store.publishPlaylist(user, id, { name: '通勤', songs, ...extra });

test('public playlists: publish, update, visibility and removal', async () => {
  const { store, clock } = setup();
  const songs = [song(), { source: 'local', nm: '本机文件' }, { nm: '' }, song({ id: 5, nm: '晴天' })];
  const mine = await publish(store, A, 'local-1', songs);
  assert.deepEqual([mine.count, mine.cover, mine.localId, mine.owned], [2, 'https://img.test/cover.jpg', 'local-1', true]);
  clock.value += 1000;
  assert.equal((await publish(store, A, 'local-1', songs)).updatedAt, mine.updatedAt, '内容没变不更新');
  const renamed = await publish(store, A, 'local-1', songs, { name: '下班' });
  assert.deepEqual([renamed.id, renamed.name, renamed.createdAt, renamed.updatedAt], [mine.id, '下班', mine.createdAt, clock.value]);
  await assert.rejects(publish(store, A, 'local-2', [{ source: 'local', nm: 'x' }]), /没有可以公开的歌曲/);
  // 已经公开的清空了，就不该再让人看到原来那些歌
  assert.equal((await publish(store, A, 'local-1', [])).count, 0);
  assert.deepEqual((await store.getPlaylist(mine.id, A)).songs, []);
  await publish(store, A, 'local-1', songs, { name: '下班' });

  // 默认只给互相关注的人看
  await assert.rejects(store.getPlaylist(mine.id, B), (error) => error.status === 404);
  assert.deepEqual((await store.getProfile(A, B)).playlists, []);
  assert.equal((await store.getProfile(A, B)).playlistsHidden, true);
  await follow(store, B, A);
  await follow(store, A, B);
  const seen = await store.getPlaylist(mine.id, B);
  assert.deepEqual(seen.songs.map((s) => s.nm), ['夜曲', '晴天']);
  assert.deepEqual([seen.owned, 'localId' in seen, seen.owner.nickname], [false, false, 'Alice']);
  assert.equal((await store.getProfile(A, B)).playlists[0].name, '下班');

  assert.deepEqual(await store.timeline(B), [], '旧客户端不认识这种动态');
  const [item] = await store.timeline(B, { playlists: '1' });
  assert.deepEqual([item.type, item.playlist.id, item.user.id, 'songs' in item.playlist], ['playlist', mine.id, A, false]);

  await store.setPreferences(A, { playlists: 'everyone' });
  assert.equal((await store.getPlaylist(mine.id)).name, '下班');
  await store.setPreferences(A, { playlists: 'none' });
  await assert.rejects(store.getPlaylist(mine.id, B), /没有公开/);
  assert.equal((await store.getPlaylist(mine.id, A)).name, '下班', '自己总能看到');
  await store.unpublishPlaylist(A, 'local-1');
  assert.deepEqual(await store.myPlaylists(A), []);
  await assert.rejects(store.getPlaylist('../../etc', A), (error) => error.status === 404);
});

test('public playlists are limited in number and size', async () => {
  const { store, clock } = setup();
  for (let index = 0; index < 20; index += 1) {
    clock.value += 5000;
    await publish(store, A, `p${index}`, [song()]);
  }
  clock.value += 60 * 1000;
  await assert.rejects(publish(store, A, 'p20', [song()]), /最多公开 20 个歌单/);
  const many = Array.from({ length: 1200 }, (_, index) => song({ id: index + 1 }));
  assert.equal((await publish(store, A, 'p0', many)).count, 1000);
  const heavy = Array.from({ length: 300 }, (_, index) => song({ id: index + 1, pluginData: { blob: 'x'.repeat(8000) } }));
  await assert.rejects(publish(store, A, 'p0', heavy), (error) => error.status === 413);
});

test('share page keeps song names that look like replacement patterns', async () => {
  const { store } = setup();
  const share = await store.createShare(A, { song: song({ nm: "A$&B$'C" }), platform: '网易云音乐' });
  const html = renderShareHtml('<title><!--SHARE_TITLE--></title><!--SHARE_META--><script><!--SHARE_DATA--></script>', share);
  assert.ok(html.includes('<title>A$&amp;B$&#39;C - 周杰伦</title>'));
  assert.ok(html.includes('"nm":"A$\\u0026B$\'C"'));
});

/** 只实现 installSocial 用到的那一点 express。 */
async function call(routes, method, path, { user = null, body, query = {} } = {}) {
  for (const [verb, pattern, handlers] of routes) {
    if (verb !== method) continue;
    const names = [];
    const match = new RegExp(`^${pattern.replace(/:(\w+)/g, (_, name) => (names.push(name), '([^/]+)'))}$`).exec(path);
    if (!match) continue;
    const req = { user, body, query, params: Object.fromEntries(names.map((name, i) => [name, match[i + 1]])), headers: {}, ip: '1.1.1.1' };
    return new Promise((resolve, reject) => {
      const res = {
        statusCode: 200,
        set() {},
        status(code) { res.statusCode = code; return res; },
        json(value) { resolve({ status: res.statusCode, ...value }); },
      };
      req.res = res;
      const run = (index) => (error) => (error ? reject(error) : handlers[index](req, res, run(index + 1)));
      run(0)();
    });
  }
  throw new Error(`没有这个接口：${method} ${path}`);
}

test('routes: follow lists need a login, playlists have their own size limit', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'social-'));
  const routes = [];
  const app = Object.fromEntries(['get', 'post', 'put', 'delete'].map((verb) => [
    verb, (pattern, ...handlers) => routes.push([verb, pattern, handlers]),
  ]));
  const social = installSocial(app, {
    dataRoot: dir,
    resolveUser: (req) => (req.user ? { user: { id: req.user } } : null),
    fetchImpl: async (url) => ({
      ok: true,
      json: async () => ({ code: 0, users: url.searchParams.get('ids').split(',').map((id) => PROFILES[id]).filter(Boolean) }),
    }),
    playlistParser: (req, res, next) => next(req.body?.huge ? Object.assign(new Error('too large'), { status: 413 }) : undefined),
  });
  try {
    assert.equal((await call(routes, 'get', `/social/users/${A}/followers`)).status, 401);
    const followed = await call(routes, 'post', `/social/users/${A}/follow`, { user: B, body: { following: true } });
    assert.deepEqual([followed.following, 'notify' in followed], [true, false]);
    const list = await call(routes, 'get', `/social/users/${A}/followers`, { user: B, query: { limit: '5' } });
    assert.deepEqual([list.users.map((user) => user.id), list.more], [[B], false]);

    const put = (body) => call(routes, 'put', '/social/playlists/mine/abc', { user: A, body });
    const { playlist } = await put({ name: '歌单', songs: [song()] });
    assert.equal((await put({ huge: true })).status, 413);
    assert.equal((await call(routes, 'get', '/social/playlists/mine', { user: A })).playlists.length, 1);
    assert.equal((await call(routes, 'get', `/social/playlists/${playlist.id}`, { user: B })).status, 404);
    assert.equal((await call(routes, 'get', `/social/playlists/${playlist.id}`, { user: A })).playlist.songs.length, 1);
    assert.equal((await call(routes, 'delete', '/social/playlists/mine/abc', { user: A })).removed, true);
  } finally {
    social.hub.closeAll();
    social.store.close();
    rmSync(dir, { recursive: true, force: true });
  }
});
