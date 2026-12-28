import test from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

import { createCommentStore } from './site-comments.mjs';
import { cleanImage } from './social-images.mjs';
import { plainText } from './social-safety.mjs';
import { createSocialStore, installSocial } from './social.mjs';

const A = 'user-aaaaaa';
const B = 'user-bbbbbb';
const C = 'user-cccccc';
const D = 'user-dddddd';
const NEW = 'user-newnew';
const DAY = 24 * 3600 * 1000;
const START = 1_700_000_000_000;
const PEOPLE = Object.fromEntries([[A, 'Alice'], [B, 'Bob'], [C, 'Carol'], [D, 'Dave'], [NEW, 'Newbie']].map(([id, nickname]) => [
  id, { id, username: nickname.toLowerCase(), nickname, avatar: '', bio: '', createdAt: id === NEW ? START - DAY : START - 100 * DAY },
]));

const segment = (marker, body) => {
  const data = Buffer.from(body);
  const head = Buffer.from([0xff, marker, 0, 0]);
  head.writeUInt16BE(data.length + 2, 2);
  return Buffer.concat([head, data]);
};
const sof = (width, height) => segment(0xc0, [8, height >> 8, height & 255, width >> 8, width & 255, 1, 1, 0x11, 0]);
const jpeg = ({ width = 640, height = 480, extra = [] } = {}) => Buffer.concat([
  Buffer.from([0xff, 0xd8]), segment(0xe0, 'JFIF\0'), ...extra, sof(width, height),
  segment(0xda, [1, 1, 0, 0, 63, 0]), Buffer.from([1, 2, 0xff, 0, 3, 0xff, 0xd0, 4, 0xff, 0xd9]),
]);

function setup(options = {}) {
  const clock = { value: START };
  const files = new Map();
  const events = [];
  const store = createSocialStore(':memory:', {
    now: () => clock.value,
    publicBaseUrl: 'https://player.test',
    fetchUsers: async (ids) => ids.map((id) => PEOPLE[id]).filter(Boolean),
    objects: {
      put: async (name, bytes, mime) => { files.set(name, { bytes, mime }); },
      url: (name) => `https://objects.test/${name}`,
      remove: (name) => { files.delete(name); },
    },
    onNotice: (user, notice, unread) => events.push({ user, notice, unread }),
    ...options,
  });
  return { store, community: store.community, clock, files, events };
}
const song = (overrides = {}) => ({ id: 123, nm: '夜曲', ar: '周杰伦', pc: 'https://img.test/cover.jpg', source: 'netease', ...overrides });
const rejects = (promise, status, message) => assert.rejects(promise, (error) => {
  assert.equal(error.status, status, error.stack);
  if (message) assert.match(error.message, message);
  return true;
});
const friends = async (store, ...pairs) => {
  for (const [a, b] of pairs) {
    await store.follow(a, b, true);
    await store.follow(b, a, true);
  }
};

test('图片去掉拍摄信息和附在后面的内容，结构不对的不收', () => {
  const secret = 'GPS-31.2304N';
  const dirty = Buffer.concat([jpeg({ extra: [segment(0xe1, `Exif\0\0${secret}`), segment(0xe2, 'ICC_PROFILE'), segment(0xfe, secret)] }), Buffer.from(secret)]);
  const clean = cleanImage(dirty);
  assert.deepEqual([clean.mime, clean.width, clean.height], ['image/jpeg', 640, 480]);
  assert.ok(!clean.bytes.includes(secret));
  assert.ok(clean.bytes.includes('ICC_PROFILE'));
  assert.deepEqual(cleanImage(jpeg()).bytes, jpeg());

  const chunk = (type, body) => {
    const data = Buffer.from(body);
    const out = Buffer.alloc(12 + data.length);
    out.writeUInt32BE(data.length, 0);
    out.write(type, 4, 'latin1');
    data.copy(out, 8);
    return out;
  };
  const head = Buffer.alloc(13);
  head.writeUInt32BE(100, 0);
  head.writeUInt32BE(50, 4);
  const png = Buffer.concat([Buffer.from('\x89PNG\r\n\x1a\n', 'latin1'), chunk('IHDR', head), chunk('eXIf', secret), chunk('tEXt', secret), chunk('IDAT', 'x'), chunk('IEND', ''), Buffer.from(secret)]);
  const cleaned = cleanImage(png);
  assert.deepEqual([cleaned.mime, cleaned.width, cleaned.height], ['image/png', 100, 50]);
  assert.ok(!cleaned.bytes.includes(secret));

  for (const broken of [Buffer.from('<svg onload=alert(1)>'), jpeg().subarray(0, 30), jpeg({ width: 5000 }), jpeg({ width: 2 }), png.subarray(0, 40), Buffer.alloc(0)]) {
    assert.throws(() => cleanImage(broken), { status: 400 });
  }
  assert.throws(() => cleanImage(Buffer.alloc(3 * 1024 * 1024 + 1)), { status: 413 });
});

test('文字动态：配图配歌、谁能看、删除后图片也没了', async () => {
  const { store, community, files } = setup();
  await friends(store, [A, B]);
  await store.follow(C, A, true);
  const image = await store.images.put(A, jpeg());
  assert.match(image.url, /^https:\/\/player\.test\/social\/images\/[\w-]{24}$/);
  assert.match(store.images.link(image.key), /^https:\/\/objects\.test\/social\/202311\//);

  const post = await community.createPost(A, { text: ' 今天的夜曲 ', images: [image.key], song: song(), platform: '网易云音乐', clientId: 'p1' });
  assert.equal(post.type, 'post');
  assert.equal(post.text, '今天的夜曲');
  assert.deepEqual(post.images.map((item) => [item.width, item.height]), [[640, 480]]);
  assert.equal(post.song.nm, '夜曲');
  assert.deepEqual([post.likes, post.replies, post.liked, post.owned], [0, 0, false, true]);
  // 网不好重发时不会发两条
  assert.equal((await community.createPost(A, { text: '今天的夜曲', clientId: 'p1' })).id, post.id);
  // 一张图只能用一次，也不能拿别人的
  await rejects(community.createPost(A, { text: 'x', images: [image.key] }), 400);
  const other = await store.images.put(B, jpeg());
  await rejects(community.createPost(A, { text: 'x', images: [other.key] }), 400);
  await rejects(community.createPost(A, { text: '  ' }), 400);
  await rejects(community.createPost(A, { song: song({ source: 'local' }) }), 400);

  await community.createPost(A, { text: '只给互关', audience: 'mutual' });
  await community.createPost(A, { text: '只给粉丝', audience: 'followers' });
  const seen = async (user) => (await store.getProfile(A, user)).posts.map((item) => item.text);
  assert.deepEqual(await seen(B), ['只给粉丝', '只给互关', '今天的夜曲']);
  assert.deepEqual(await seen(C), ['只给粉丝', '今天的夜曲']);
  assert.deepEqual(await seen(D), ['今天的夜曲']);
  assert.deepEqual(await seen(''), ['今天的夜曲']);

  await rejects(community.deletePost(B, post.id), 403);
  await community.deletePost(A, post.id);
  await new Promise((resolve) => { setImmediate(resolve); });
  assert.equal(files.size, 1);
  assert.equal(store.images.link(image.key), '');
  await rejects(community.getItem(B, post.id), 404);
});

test('关注动态：新客户端才有文字动态，自己发的也在，能往后翻页', async () => {
  const { store, community, clock } = setup();
  await friends(store, [A, B]);
  const share = await store.createShare(B, { song: song(), platform: '网易云音乐' });
  for (let i = 0; i < 5; i += 1) {
    clock.value += 1000;
    await community.createPost(i % 2 ? A : B, { text: `第${i}条` });
  }
  assert.deepEqual((await store.timeline(A)).map((item) => item.type), ['share']);
  const first = await store.timeline(A, { posts: '1', limit: 3 });
  assert.deepEqual(first.map((item) => item.text), ['第4条', '第3条', '第2条']);
  const next = await store.timeline(A, { posts: '1', limit: 3, before: first.at(-1).createdAt });
  assert.deepEqual(next.map((item) => item.text ?? item.id), ['第1条', '第0条', `s${share.token}`]);
  assert.equal(next[2].likes, 0);
});

test('动态翻页：看不到的不占名额，同一时刻的几条不会被切开', async () => {
  const { store, community, clock } = setup();
  await store.follow(A, B, true);
  const post = (text, audience = 'everyone') => community.createPost(B, { text, audience });
  await post('最早');
  for (let i = 0; i < 9; i += 1) { clock.value += 3600_000; await post(`互关才能看 ${i}`, 'mutual'); }
  clock.value += 3600_000;
  for (const text of ['同时一', '同时二', '同时三']) await post(text);
  const page = (before = 0) => store.timeline(A, { limit: 2, before, posts: '1' });
  const first = await page();
  assert.deepEqual(first.map((item) => item.text), ['同时三', '同时二', '同时一']);
  assert.deepEqual((await page(first.at(-1).createdAt)).map((item) => item.text), ['最早']);
});

test('点赞和回复：数目、引用、通知，看不到的动态不能互动', async () => {
  const { store, community, clock, events } = setup();
  await friends(store, [A, B], [A, C]);
  events.length = 0;
  const post = await community.createPost(A, { text: '大家好' });
  assert.deepEqual(await community.like(B, post.id, true), { liked: true, likes: 1, replies: 0 });
  await community.like(B, post.id, true);
  await community.like(B, post.id, false);
  await community.like(B, post.id, true);
  assert.deepEqual(events.map(({ user, notice, unread }) => [user, notice.kind, notice.actor.nickname, notice.about.text, unread]), [[A, 'like', 'Bob', '大家好', 3]]);
  assert.deepEqual((await community.likers(A, post.id)).map((user) => user.id), [B]);

  const first = await community.reply(B, post.id, { text: '你好', clientId: 'r1' });
  assert.equal((await community.reply(B, post.id, { text: '你好', clientId: 'r1' })).id, first.id);
  const second = await community.reply(C, post.id, { text: '一起听歌', replyTo: first.id });
  assert.equal(second.replyTo.user.nickname, 'Bob');
  assert.equal(second.replyTo.text, '你好');
  // 回复了 B 的回复：B 和动态的主人各收到一条
  assert.deepEqual(events.slice(1).map(({ user, notice }) => [user, notice.kind, notice.text]), [[A, 'reply', '你好'], [B, 'reply', '一起听歌'], [A, 'reply', '一起听歌']]);
  const own = await community.reply(A, post.id, { text: '自己回自己' });
  assert.equal(events.length, 4);

  let page = await community.listReplies(A, post.id, { limit: 2 });
  assert.deepEqual([page.replies.map((item) => item.text), page.more], [['你好', '一起听歌'], true]);
  page = await community.listReplies(A, post.id, { limit: 2, after: page.cursor });
  assert.deepEqual([page.replies.map((item) => item.text), page.more], [['自己回自己'], false]);
  assert.equal((await community.getItem(B, post.id)).replies, 3);

  // 自己的回复、自己动态下面的回复都能删，别人的不行
  await rejects(community.deleteReply(B, second.id), 403);
  await community.deleteReply(A, second.id);
  await community.deleteReply(A, own.id);
  assert.equal((await community.getItem(B, post.id)).replies, 1);

  const inbox = await community.listNotices(A, { limit: 1 });
  assert.deepEqual([inbox.notices.length, inbox.more, inbox.unread], [1, true, 4]);
  const all = await community.listNotices(A);
  // 删掉的回复，通知也收回
  assert.deepEqual(all.notices.map((item) => item.kind), ['reply', 'like', 'follow', 'follow']);
  assert.equal((await community.readNotices(A, all.notices[1].id)).unread, 1);
  assert.equal((await community.readNotices(A, all.notices[0].id)).unread, 0);

  const secret = await community.createPost(A, { text: '互关可见', audience: 'mutual' });
  await rejects(community.like(D, secret.id, true), 404);
  await rejects(community.reply(D, secret.id, { text: 'x' }), 404);
  await rejects(community.like(D, 'zzz', true), 404);

  // 拉黑之后互相看不到，也不再有通知
  await store.setBlock(A, B, true);
  await rejects(community.like(B, post.id, true), 404);
  assert.equal((await community.listReplies(A, post.id)).replies.length, 0);
  // 过一天再点赞才会再说一次
  clock.value += 2 * DAY;
  const before = events.length;
  await community.like(C, post.id, true);
  assert.equal(events.length, before + 1);
});

test('分享、收藏和公开歌单也能点赞回复，不署名的分享不行', async () => {
  const { store, community } = setup();
  await friends(store, [A, B]);
  const share = await store.createShare(A, { song: song(), platform: '网易云音乐', message: '好听' });
  const hidden = await store.createShare(A, { song: song(), platform: '网易云音乐', options: { showSharer: false } });
  await store.recordActivity(A, { kind: 'favorite', song: song(), platform: '网易云音乐' });
  await store.publishPlaylist(A, 'mine', { name: '夜里听', songs: [song()] });
  const items = await store.timeline(B, { playlists: '1', posts: '1' });
  assert.deepEqual(items.map((item) => item.type).sort(), ['favorite', 'playlist', 'share']);
  for (const item of items) {
    assert.equal((await community.like(B, item.id, true)).likes, 1);
    await community.reply(B, item.id, { text: '赞' });
  }
  assert.ok((await store.timeline(B, { playlists: '1' })).every((item) => item.liked && item.likes === 1 && item.replies === 1));
  await rejects(community.like(B, `s${hidden.token}`, true), 404);
  await store.revokeShare(share.token, A);
  await rejects(community.getItem(B, `s${share.token}`), 404);
  // 不公开收藏以后，点过赞的人也看不到了
  await store.setPreferences(A, { favorites: 'none' });
  await rejects(community.getItem(B, items.find((item) => item.type === 'favorite').id), 404);
});

test('私信：图片、歌单、引用；旧客户端看到的是一句话', async () => {
  const { store, files } = setup();
  await friends(store, [A, B]);
  const image = await store.images.put(A, jpeg());
  const { message } = await store.sendMessage(A, { to: B, kind: 'images', images: [image.key] });
  assert.deepEqual([message.kind, message.text, message.attachment.type, message.attachment.caption, message.attachment.images.length], ['text', '[图片]', 'images', '', 1]);

  const songs = [song(), song({ id: 9, nm: '本机的', source: 'local' }), song({ id: 124, nm: '晴天' })];
  const sent = (await store.sendMessage(B, { to: A, kind: 'playlist', body: '试试这些', playlist: { name: '夜里听', songs }, replyTo: message.id })).message;
  assert.deepEqual([sent.kind, sent.text, sent.attachment.playlist.count, sent.quote.kind, sent.quote.name], ['text', '试试这些', 2, 'images', 'Alice']);
  const list = await store.getMessagePlaylist(A, sent.id);
  assert.deepEqual([list.songs.map((item) => item.nm), list.owner.nickname], [['夜曲', '晴天'], 'Bob']);
  await rejects(store.getMessagePlaylist(C, sent.id), 403);
  await rejects(store.sendMessage(A, { to: B, kind: 'playlist', playlist: { name: '空的', songs: [songs[1]] } }), 400);
  await rejects(store.sendMessage(A, { to: B, kind: 'images', images: [] }), 400);
  // 别的对话里的消息不能引用
  await rejects(store.sendMessage(A, { to: C, body: 'x', replyTo: sent.id }), 404);

  await store.deleteMessage(A, message.id);
  await new Promise((resolve) => { setImmediate(resolve); });
  assert.equal(files.size, 0);
  const { messages } = await store.listMessages(B, sent.conversationId);
  assert.deepEqual([messages[0].deleted, messages[0].attachment, messages[1].quote.deleted, messages[1].quote.text], [true, null, true, '']);
  await rejects(store.sendMessage(B, { to: A, body: 'x', replyTo: message.id }), 404);
  await store.deleteMessage(B, sent.id);
  await rejects(store.getMessagePlaylist(A, sent.id), 404);
});

test('发现页：热门的歌、公开歌单、活跃的人，照各人的设置来', async () => {
  const { store, community, clock } = setup();
  const listen = (user, item) => store.reportListening(user, { song: item, platform: '网易云音乐', positionMs: 0, durationMs: 1000 });
  const sunny = song({ id: 200, nm: '晴天' });
  await Promise.all([A, B, C, D].map((id) => store.getProfile(id)));
  await listen(B, song());
  await listen(C, sunny);
  await listen(D, sunny);
  await listen(D, song({ id: 5, nm: '本机的', source: 'local' }));
  await store.publishPlaylist(B, 'x', { name: '公开的', songs: [song()] });
  await store.publishPlaylist(C, 'y', { name: '互关才看得到', songs: [song()] });
  await store.setPreferences(B, { playlists: 'everyone' });

  let found = await community.discover(A);
  assert.deepEqual(found.songs.map((item) => [item.song.nm, item.listeners]), [['晴天', 2], ['夜曲', 1]]);
  assert.deepEqual(found.playlists.map((item) => [item.name, item.owner.nickname, item.likes]), [['公开的', 'Bob', 0]]);
  assert.deepEqual(found.people.map((item) => item.id).sort(), [B, C, D]);
  // 听歌记录默认互关才能看，所以不说人家在听什么
  assert.ok(found.people.every((item) => item.recent === null));

  await store.setPreferences(D, { history: 'none', discoverable: false });
  await store.setPreferences(B, { history: 'everyone' });
  await store.follow(A, C, true);
  found = await community.discover(A);
  assert.deepEqual(found.songs.map((item) => item.listeners), [1, 1]);
  assert.deepEqual(found.people.map((item) => [item.id, item.recent.nm]), [[B, '夜曲']]);
  assert.equal((await store.getPreferences(D)).discoverable, false);
  clock.value += 15 * DAY;
  found = await community.discover(A);
  assert.deepEqual([found.songs, found.people], [[], []]);
});

test('敏感词：换写法也认得出，要留意的词发得出去但会给管理员看', async () => {
  const { store, community } = setup();
  await friends(store, [A, B]);
  const { moderation } = community;
  moderation.setWords({ block: ['坏东西', '  ', '坏东西'], review: ['加微信'] });
  assert.deepEqual(moderation.words(), { block: ['坏东西'], review: ['加微信'] });
  assert.equal(plainText('加 Ｖ.信'), '加v信');
  await rejects(community.createPost(A, { text: '坏 东*西' }), 400, /不能发的词/);
  await rejects(store.sendMessage(A, { to: B, body: '坏东西' }), 400);
  await rejects(store.createShare(A, { song: song(), message: '坏东西' }), 400);
  await rejects(store.publishPlaylist(A, 'x', { name: '坏东西', songs: [song()] }), 400);
  assert.equal(moderation.waiting(), 0);
  const post = await community.createPost(A, { text: '加 微 信 聊' });
  assert.equal(moderation.waiting(), 1);
  const [entry] = moderation.reports();
  assert.deepEqual([entry.target, entry.owner.id, entry.list[0].reason, entry.list[0].reporter], [post.id, A, 'words', null]);
});

test('新账号前 3 天：发得少、不能发网址、不能一口气找很多人', async () => {
  const { store, community, clock } = setup();
  await store.getProfile(NEW);
  await rejects(community.createPost(NEW, { text: '来看 example.com' }), 400, /前 3 天/);
  await rejects(community.createPost(NEW, { text: 'ｈｔｔｐｓ://x.y' }), 400);
  const post = async () => {
    clock.value += 61 * 1000;
    return community.createPost(NEW, { text: '你好' });
  };
  for (let i = 0; i < 5; i += 1) await post();
  await rejects(post(), 429, /前 3 天/);
  clock.value += 3 * DAY;
  await post();
  await community.createPost(NEW, { text: '来看 example.com' });
  assert.equal((await community.createPost(A, { text: '老账号 https://example.com' })).text, '老账号 https://example.com');
});

test('举报、处理和禁言，双方都有通知', async () => {
  const { store, community, clock } = setup();
  await friends(store, [A, B], [A, C], [A, D]);
  const { moderation } = community;
  const post = await community.createPost(A, { text: '有问题的内容' });
  await rejects(community.report(A, { target: post.id, reason: 'spam' }), 400);
  await rejects(community.report(B, { target: post.id, reason: '乱写' }), 400);
  await community.report(B, { target: post.id, reason: 'spam', note: '广告' });
  await community.report(B, { target: post.id, reason: 'spam' });
  await community.report(C, { target: post.id, reason: 'abuse' });
  assert.equal((await community.getItem(D, post.id)).id, post.id);
  // 第三个人举报后先藏起来，本人还看得到
  await community.report(D, { target: post.id, reason: 'other' });
  await rejects(community.getItem(D, post.id), 404);
  assert.equal((await community.getItem(A, post.id)).hidden, true);
  let [entry] = moderation.reports();
  assert.deepEqual([moderation.waiting(), entry.list.length, entry.hidden, entry.snapshot.text], [1, 3, true, '有问题的内容']);
  moderation.handle(post.id, { remove: false });
  assert.equal((await community.getItem(D, post.id)).hidden, undefined);
  assert.equal(moderation.waiting(), 0);

  const reply = await community.reply(A, post.id, { text: '骂人的话' });
  await community.report(B, { target: `r${reply.id}`, reason: 'abuse' });
  moderation.handle(`r${reply.id}`, { remove: true, muteDays: 7, reason: '不要骂人' });
  assert.equal((await community.listReplies(B, post.id)).replies.length, 0);
  const kinds = async (user) => (await community.listNotices(user)).notices.map((item) => item.kind);
  assert.deepEqual((await kinds(A)).slice(0, 2), ['muted', 'removed']);
  assert.equal((await kinds(B))[0], 'reportDone');
  await assert.rejects(community.createPost(A, { text: '你好' }), (error) => error.status === 403 && error.extra.mute.reason === '不要骂人');
  await rejects(store.sendMessage(A, { to: B, body: '你好' }), 403);
  assert.deepEqual(moderation.mutes().map((item) => item.user.id), [A]);
  moderation.unmute(A);
  await community.createPost(A, { text: '你好' });
  moderation.mute(A, 1, '');
  clock.value += DAY + 1;
  await community.createPost(A, { text: '到时间自动解除' });

  // 私信只有对话里的人能举报；处理后内容就没了
  const { message } = await store.sendMessage(A, { to: B, body: '骚扰' });
  await rejects(community.report(C, { target: `m${message.id}`, reason: 'abuse' }), 404);
  await community.report(B, { target: `m${message.id}`, reason: 'abuse' });
  moderation.handle(`m${message.id}`, { remove: true });
  assert.equal((await store.listMessages(B, message.conversationId)).messages[0].text, '');
  await community.report(B, { target: `u${A}`, reason: 'porn' });
  assert.equal(moderation.reports()[0].snapshot.text, 'Alice');

  const { rows } = moderation.recent({ user: A });
  assert.equal(rows[0].text, '到时间自动解除');
  moderation.remove(rows[0].target, '不合适');
  assert.equal(moderation.recent({ user: A }).rows.length, rows.length - 1);
});

test('歌曲评论：受敏感词和禁言管，点赞和回复有通知，注销后清空', async () => {
  const comments = createCommentStore(':memory:');
  const { store, community, events } = setup({
    findComment: (id) => comments.find(id),
    removeComment: Object.assign((id) => comments.erase(id), { forget: (id) => comments.forget(id) }),
  });
  comments.setHooks({
    check: (user, content) => store.safety.check(user, content),
    liked: (comment, actor) => community.notify(comment.author, { kind: 'commentLike', actor, target: `c${comment.id}` }),
    replied: (comment, reply) => community.notify(comment.author, { kind: 'commentReply', actor: reply.author, target: `c${comment.id}`, ref: reply.id, body: reply.content }),
  });
  const user = (id) => ({ id, username: PEOPLE[id].username });
  const root = comments.add('netease:123', '好听', null, user(A)).comment;
  comments.like(root.id, true, user(B));
  comments.like(root.id, false, user(B));
  comments.add('netease:123', '确实', root.id, user(B));
  comments.add('netease:123', '自己回', root.id, user(A));
  assert.deepEqual(events.map(({ user: to, notice }) => [to, notice.kind, notice.about.songKey]), [[A, 'commentLike', 'netease:123'], [A, 'commentReply', 'netease:123']]);
  assert.throws(() => comments.add('netease:123', '裸 聊', null, user(B)), { status: 400 });
  await community.report(B, { target: `c${root.id}`, reason: 'spam' });
  community.moderation.handle(`c${root.id}`, { remove: true });
  assert.equal(comments.find(root.id).content, '');
  store.forget(B);
  assert.ok(comments.list('netease:123', { parent: root.id }).comments.every((item) => item.content !== '确实'));
});

test('账号注销后，这个人的内容都清掉，别人的还在', async () => {
  const { store, community, files } = setup();
  await friends(store, [A, B]);
  const image = await store.images.put(A, jpeg());
  const post = await community.createPost(A, { text: '再见', images: [image.key] });
  await community.reply(B, post.id, { text: '别走' });
  const theirs = await community.createPost(B, { text: 'B 的' });
  await community.like(A, theirs.id, true);
  await community.reply(A, theirs.id, { text: '好' });
  const picture = await store.images.put(A, jpeg());
  await store.sendMessage(A, { to: B, kind: 'images', images: [picture.key] });
  const { message } = await store.sendMessage(B, { to: A, body: '还在吗' });
  await store.publishPlaylist(A, 'x', { name: '歌单', songs: [song()] });
  await store.createShare(A, { song: song() });
  store.forget(A);
  store.forget(A);
  await new Promise((resolve) => { setImmediate(resolve); });
  assert.equal(files.size, 0);
  const item = await community.getItem(B, theirs.id);
  assert.deepEqual([item.likes, item.replies], [0, 0]);
  const { messages } = await store.listMessages(B, message.conversationId);
  assert.deepEqual(messages.map((entry) => [entry.deleted, entry.text]), [[true, ''], [false, '还在吗']]);
  assert.deepEqual(await store.timeline(B, { posts: '1', playlists: '1' }).then((items) => items.map((entry) => entry.text)), ['B 的']);
  assert.equal((await store.getProfile(B)).followers, 0);
});

test('一天没用上的图片会清掉', async () => {
  const { store, community, clock, files } = setup();
  const used = await store.images.put(A, jpeg());
  await community.createPost(A, { text: '图', images: [used.key] });
  await store.images.put(A, jpeg());
  clock.value += DAY + 1;
  assert.equal(store.images.sweep(), 1);
  await new Promise((resolve) => { setImmediate(resolve); });
  assert.equal(files.size, 1);
});

test('接口：都要登录，传图有大小限制，图片地址跳到对象存储', async (t) => {
  const { default: express } = await import('express').catch(() => ({}));
  if (!express) return t.skip('没有 express');
  const dataRoot = mkdtempSync(join(tmpdir(), 'neko-community-'));
  const files = new Map();
  const app = express();
  const social = installSocial(app, {
    dataRoot,
    resolveUser: (req) => (PEOPLE[req.get('x-user')] ? { user: PEOPLE[req.get('x-user')] } : null),
    jsonParser: express.json({ limit: '32kb' }),
    playlistParser: express.json({ limit: '2mb' }),
    imageParser: express.raw({ type: () => true, limit: '3200kb' }),
    objects: { put: async (name, bytes) => files.set(name, bytes), url: (name) => `https://objects.test/${name}`, remove: (name) => files.delete(name) },
    fetchImpl: async (url) => new Response(JSON.stringify({ code: 0, users: String(new URL(url).searchParams.get('ids')).split(',').map((id) => PEOPLE[id]).filter(Boolean) })),
  });
  const server = http.createServer(app);
  await new Promise((resolve) => { server.listen(0, '127.0.0.1', resolve); });
  t.after(() => {
    server.close();
    social.hub.closeAll();
    social.store.close();
    rmSync(dataRoot, { recursive: true, force: true });
  });
  const call = async (method, path, { user = A, body, raw } = {}) => {
    const response = await fetch(`http://127.0.0.1:${server.address().port}${path}`, {
      method, redirect: 'manual', body: raw || (body && JSON.stringify(body)),
      headers: { 'x-user': user, 'content-type': raw ? 'image/jpeg' : 'application/json' },
    });
    const text = await response.text();
    return { status: response.status, location: response.headers.get('location'), body: text.startsWith('{') ? JSON.parse(text) : text };
  };
  for (const [method, path] of [['GET', '/social/discover'], ['GET', '/social/notices'], ['POST', '/social/posts'], ['POST', '/social/images'], ['POST', '/social/reports'], ['GET', '/social/items/tabc'], ['POST', '/social/items/tabc/like'], ['GET', '/social/messages/x/playlist']]) {
    assert.equal((await call(method, path, { user: '' })).status, 401, `${method} ${path}`);
  }
  const { image } = (await call('POST', '/social/images', { raw: jpeg() })).body;
  assert.equal((await call('POST', '/social/images', { raw: Buffer.alloc(3300 * 1024) })).status, 413);
  assert.equal((await call('POST', '/social/images', { raw: Buffer.from('<html>') })).status, 400);
  const path = new URL(image.url).pathname;
  const moved = await call('GET', path, { user: '' });
  assert.equal(moved.status, 302);
  assert.match(moved.location, /^https:\/\/objects\.test\/social\//);
  assert.equal((await call('GET', '/social/images/nope')).status, 404);

  const { item } = (await call('POST', '/social/posts', { body: { text: '你好', images: [image.key] } })).body;
  assert.deepEqual((await call('POST', `/social/items/${item.id}/like`, { user: B, body: { liked: true } })).body, { code: 0, liked: true, likes: 1, replies: 0 });
  const { reply } = (await call('POST', `/social/items/${item.id}/replies`, { user: B, body: { text: '在' } })).body;
  assert.equal((await call('GET', `/social/items/${item.id}/replies`)).body.replies[0].id, reply.id);
  assert.deepEqual((await call('GET', '/social/unread')).body, { code: 0, unread: 0, notices: 2 });
  const { notices } = (await call('GET', '/social/notices')).body;
  assert.equal((await call('POST', '/social/notices/read', { body: { upTo: notices[0].id } })).body.unread, 0);
  const big = { to: B, kind: 'playlist', playlist: { name: '很多歌', songs: Array.from({ length: 600 }, (_, i) => song({ id: i + 1 })) } };
  assert.equal((await call('POST', '/social/messages', { body: big })).status, 413);
  const sent = (await call('POST', '/social/messages/playlist', { body: big })).body;
  assert.equal(sent.message.attachment.playlist.count, 600);
  assert.equal((await call('GET', `/social/messages/${sent.message.id}/playlist`, { user: B })).body.playlist.songs.length, 600);
  assert.equal((await call('GET', '/social/discover', { user: B })).body.people[0].id, A);
  social.moderation.mute(A, 0, '测试');
  const muted = await call('POST', '/social/posts', { body: { text: 'x' } });
  assert.deepEqual([muted.status, muted.body.mute.until, muted.body.mute.reason], [403, 0, '测试']);
  assert.equal((await call('DELETE', `/social/posts/${item.id}`)).body.removed, true);
});
