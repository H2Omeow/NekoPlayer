// NekoPlayer 社区：关注、公开主页、私信、歌曲分享、正在听、听歌记录、动态、公开歌单与 SSE 推送。
// 文字动态、点赞、回复、通知和发现页在 social-community.mjs，敏感词、禁言和举报在 social-safety.mjs，图片在 social-images.mjs。
// 数据保存在 SuperPlayer-Web 的 SQLite 中；用户资料由账户中心公开 API 提供。
import { t as translateMessage } from './server-i18n.mjs';
import { DatabaseSync } from 'node:sqlite';
import { chmodSync, mkdirSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { createHash, randomBytes, randomUUID } from 'node:crypto';
import { createCommunity } from './social-community.mjs';
import { MAX_IMAGE, createImages } from './social-images.mjs';
import { createSafety } from './social-safety.mjs';

const USER_ID = /^[A-Za-z0-9_-]{8,64}$/;
const SHARE_TOKEN = /^[A-Za-z0-9_-]{16,64}$/;
const SOURCE = /^[A-Za-z0-9_.-]{1,64}$/;
const CONTROL = /[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f]/;
/** 每一类信息给谁看，从严到宽。默认只给互相关注的人。 */
const VISIBILITY = ['none', 'mutual', 'followers', 'everyone'];
/** 能分别设置公开范围的几类：正在听、听歌记录、收藏动态、评论动态、公开歌单。 */
const SCOPES = ['listening', 'history', 'favorites', 'comments', 'playlists'];
const stricter = (a, b) => (VISIBILITY.indexOf(a) <= VISIBILITY.indexOf(b) ? a : b);
/** 客户端播放时每 90 秒报一次，超过这个时间没报就当已经停了。 */
const LISTENING_FRESH_MS = 3 * 60 * 1000;
/** 同一首歌隔这么久再报才算又听了一遍。 */
const REPLAY_GAP_MS = 30 * 60 * 1000;
const DAY_MS = 24 * 3600 * 1000;
/** 每人保留的听歌记录：最近听的，加上听得最多的。 */
const PLAYS_RECENT = 1000;
const PLAYS_TOP = 200;
const ACTIVITIES_KEPT = 500;
/** 公开歌单：每人几个、每个几首、存下来多大。改数量时下面的提示也要改。 */
const PLAYLISTS_PER_USER = 20;
const PLAYLIST_SONGS = 1000;
const PLAYLIST_BYTES = 1024 * 1024;
const PLAYLIST_ID = /^[A-Za-z0-9_-]{16,32}$/;
/** 一条私信最多带几张图。 */
const MESSAGE_IMAGES = 9;
const DEFAULT_OPTIONS = Object.freeze({
  showSharer: true,
  cover: true,
  album: false,
  lyric: false,
  progress: false,
});

const fail = (status, message) => {
  const error = new Error(message);
  error.status = status;
  throw error;
};
const cleanId = (value) => String(value ?? '');
const userId = (value) => {
  const id = cleanId(value);
  if (!USER_ID.test(id)) fail(400, '无效的用户 ID');
  return id;
};
const text = (value, max, field, { optional = false, multiline = true } = {}) => {
  if (value == null || value === '') {
    if (optional) return '';
    fail(400, `缺少${field}`);
  }
  if (typeof value !== 'string') fail(400, `${field}格式无效`);
  const trimmed = value.trim();
  if (!trimmed && !optional) fail(400, `缺少${field}`);
  if ([...trimmed].length > max) fail(400, `${field}过长`);
  if (CONTROL.test(trimmed) || (!multiline && /[\r\n]/.test(trimmed))) {
    fail(400, `${field}包含无效字符`);
  }
  return trimmed;
};
const safeUrl = (value) => {
  if (typeof value !== 'string' || !value) return '';
  try {
    const url = new URL(value);
    return ['http:', 'https:'].includes(url.protocol) && value.length <= 1024
      ? url.toString()
      : '';
  } catch {
    return '';
  }
};
const integer = (value, { min = 0, max = Number.MAX_SAFE_INTEGER, fallback = 0 } = {}) => {
  const number = Number(value ?? fallback);
  return Number.isSafeInteger(number) && number >= min && number <= max ? number : fallback;
};

function normalizeSong(input) {
  if (!input || typeof input !== 'object' || Array.isArray(input)) fail(400, '歌曲格式无效');
  const source = typeof input.source === 'string' && SOURCE.test(input.source)
    ? input.source
    : 'netease';
  const id = integer(input.id, { max: 9007199254740991 }) || integer(input.providerMediaId);
  const title = text(input.nm ?? input.title, 200, '歌名');
  const artist = text(input.ar ?? input.artist, 200, '歌手');
  const hash = text(input.hash, 64, 'hash', { optional: true }).toLowerCase();
  if (source === 'kugou' && !/^[a-f0-9]{32}$/.test(hash)) fail(400, '酷狗歌曲标识无效');
  const song = {
    id,
    nm: title,
    ar: artist,
    source,
    hash,
    albumId: text(input.albumId, 128, 'albumId', { optional: true }),
    albumAudioId: integer(input.albumAudioId),
    providerSource: text(input.providerSource, 32, 'providerSource', { optional: true }),
    providerMediaId: text(input.providerMediaId, 128, 'providerMediaId', { optional: true }),
    pluginMetadata: text(input.pluginMetadata, 2048, 'pluginMetadata', { optional: true }),
  };
  const cover = safeUrl(input.pc ?? input.artwork);
  if (cover) song.pc = cover;
  const album = text(input.al ?? input.album, 200, '专辑', { optional: true });
  if (album) song.al = album;
  for (const key of ['pluginSource', 'pluginData']) {
    const value = input[key];
    if (value && typeof value === 'object') {
      let encoded;
      try {
        encoded = JSON.stringify(value);
      } catch {
        fail(400, '插件歌曲信息无效');
      }
      if (encoded.length > 8192) fail(400, '插件歌曲信息过大');
      song[key] = value;
    }
  }
  return song;
}

function normalizeOptions(input) {
  const options = { ...DEFAULT_OPTIONS };
  if (input && typeof input === 'object') {
    for (const key of Object.keys(DEFAULT_OPTIONS)) {
      if (typeof input[key] === 'boolean') options[key] = input[key];
    }
  }
  return options;
}

function normalizeProgress(input) {
  if (!input || typeof input !== 'object') return null;
  const durationMs = integer(input.durationMs, { max: 24 * 3600 * 1000 });
  if (!durationMs) return null;
  const positionMs = Math.min(integer(input.positionMs, { max: durationMs }), durationMs);
  return { positionMs, durationMs };
}

/** 同一首歌在不同来源下的标识。 */
function songKey(song) {
  const id = song.hash || song.providerMediaId || (song.id ? String(song.id) : '') || `${song.nm}|${song.ar}`;
  return `${song.source}:${id}`.slice(0, 200);
}

function platformName(value) {
  if (typeof value === 'string') {
    const clean = value.trim().slice(0, 32);
    if (clean) return clean;
  }
  return '音乐';
}

function hashConversation(first, second) {
  const [a, b] = [String(first), String(second)].sort();
  return createHash('sha256').update(`${a}:${b}`).digest('hex').slice(0, 32);
}

function isBlocked(db, first, second) {
  return !!db.prepare(
    `SELECT 1 FROM blocks WHERE (blocker=? AND blocked=?) OR (blocker=? AND blocked=?)`,
  ).get(first, second, second, first);
}

function parseJson(value, fallback) {
  try {
    const parsed = JSON.parse(value);
    return parsed && typeof parsed === 'object' ? parsed : fallback;
  } catch {
    return fallback;
  }
}

/** 限时头像框：这段时间里用过社区的人自动得到，之后一直能戴。时间放宽到各个时区的 12-31 和 1-3 都算在内。 */
const FRAMES = [
  { name: 'newyear2027', from: Date.UTC(2026, 11, 30, 12), until: Date.UTC(2027, 0, 4, 12) },
];

export function createSocialStore(filename, {
  now = () => Date.now(),
  fetchUsers = async () => [],
  publicBaseUrl = 'https://player.nekoh2o.top',
  profileTtlMs = 5 * 60 * 1000,
  // 按 ID 查歌曲评论（site-comments 的 find），用来核对评论动态；没有时不接受评论动态
  findComment = null,
  // 管理员删歌曲评论、清掉注销账号的评论时用
  removeComment = null,
  // 图片存在哪，见 social-images.mjs；没有时不能发图
  objects = null,
  // 有新通知时：(用户, 通知, 未读数)
  onNotice = null,
} = {}) {
  if (filename !== ':memory:') mkdirSync(dirname(filename), { recursive: true, mode: 0o700 });
  const db = new DatabaseSync(filename);
  if (filename !== ':memory:') chmodSync(filename, 0o600);
  db.exec(`
    PRAGMA journal_mode=WAL;
    PRAGMA foreign_keys=ON;
    PRAGMA busy_timeout=5000;
    CREATE TABLE IF NOT EXISTS profiles (
      id TEXT PRIMARY KEY,
      username TEXT NOT NULL DEFAULT '',
      nickname TEXT NOT NULL DEFAULT '',
      avatar TEXT NOT NULL DEFAULT '',
      bio TEXT NOT NULL DEFAULT '',
      fetched INTEGER NOT NULL DEFAULT 0
    );
    CREATE TABLE IF NOT EXISTS profile_misses (
      id TEXT PRIMARY KEY,
      fetched INTEGER NOT NULL
    );
    CREATE TABLE IF NOT EXISTS follows (
      follower TEXT NOT NULL,
      followee TEXT NOT NULL,
      created INTEGER NOT NULL,
      PRIMARY KEY (follower, followee)
    );
    CREATE INDEX IF NOT EXISTS follows_followee ON follows(followee, created DESC);
    CREATE TABLE IF NOT EXISTS blocks (
      blocker TEXT NOT NULL,
      blocked TEXT NOT NULL,
      created INTEGER NOT NULL,
      PRIMARY KEY (blocker, blocked)
    );
    CREATE TABLE IF NOT EXISTS conversations (
      id TEXT PRIMARY KEY,
      a TEXT NOT NULL,
      b TEXT NOT NULL,
      created INTEGER NOT NULL,
      updated INTEGER NOT NULL,
      UNIQUE (a, b)
    );
    CREATE INDEX IF NOT EXISTS conversations_a ON conversations(a, updated DESC);
    CREATE INDEX IF NOT EXISTS conversations_b ON conversations(b, updated DESC);
    CREATE TABLE IF NOT EXISTS messages (
      seq INTEGER PRIMARY KEY AUTOINCREMENT,
      id TEXT NOT NULL UNIQUE,
      conversation TEXT NOT NULL REFERENCES conversations(id),
      sender TEXT NOT NULL,
      client_id TEXT,
      kind TEXT NOT NULL CHECK (kind IN ('text', 'song')),
      body TEXT NOT NULL DEFAULT '',
      song TEXT,
      share_token TEXT,
      created INTEGER NOT NULL,
      deleted INTEGER NOT NULL DEFAULT 0,
      UNIQUE (sender, client_id)
    );
    CREATE INDEX IF NOT EXISTS messages_conversation_seq
      ON messages(conversation, seq DESC);
    CREATE TABLE IF NOT EXISTS conversation_reads (
      conversation TEXT NOT NULL,
      user TEXT NOT NULL,
      last_seq INTEGER NOT NULL DEFAULT 0,
      PRIMARY KEY (conversation, user)
    );
    CREATE TABLE IF NOT EXISTS shares (
      token TEXT PRIMARY KEY,
      owner TEXT NOT NULL,
      song TEXT NOT NULL,
      platform TEXT NOT NULL,
      message TEXT NOT NULL DEFAULT '',
      lyric TEXT NOT NULL DEFAULT '',
      progress TEXT,
      options TEXT NOT NULL,
      created INTEGER NOT NULL,
      revoked INTEGER NOT NULL DEFAULT 0,
      views INTEGER NOT NULL DEFAULT 0
    );
    CREATE INDEX IF NOT EXISTS shares_owner ON shares(owner, created DESC);
    CREATE TABLE IF NOT EXISTS mutations (
      user TEXT NOT NULL,
      bucket TEXT NOT NULL,
      created INTEGER NOT NULL
    );
    CREATE INDEX IF NOT EXISTS mutations_user_bucket
      ON mutations(user, bucket, created);
    CREATE TABLE IF NOT EXISTS social_prefs (
      user TEXT PRIMARY KEY,
      dm_policy TEXT NOT NULL DEFAULT 'everyone',
      updated INTEGER NOT NULL
    );
    CREATE TABLE IF NOT EXISTS listening (
      user TEXT PRIMARY KEY,
      song_key TEXT NOT NULL,
      song TEXT NOT NULL,
      platform TEXT NOT NULL DEFAULT '',
      position_ms INTEGER NOT NULL DEFAULT 0,
      duration_ms INTEGER NOT NULL DEFAULT 0,
      started INTEGER NOT NULL,
      updated INTEGER NOT NULL
    );
    CREATE TABLE IF NOT EXISTS plays (
      user TEXT NOT NULL,
      song_key TEXT NOT NULL,
      song TEXT NOT NULL,
      platform TEXT NOT NULL DEFAULT '',
      count INTEGER NOT NULL DEFAULT 0,
      last INTEGER NOT NULL,
      PRIMARY KEY (user, song_key)
    );
    CREATE INDEX IF NOT EXISTS plays_recent ON plays(user, last DESC);
    CREATE INDEX IF NOT EXISTS plays_top ON plays(user, count DESC);
    CREATE TABLE IF NOT EXISTS activities (
      seq INTEGER PRIMARY KEY AUTOINCREMENT,
      user TEXT NOT NULL,
      kind TEXT NOT NULL CHECK (kind IN ('favorite', 'comment')),
      ref TEXT NOT NULL,
      song TEXT NOT NULL,
      platform TEXT NOT NULL DEFAULT '',
      body TEXT NOT NULL DEFAULT '',
      created INTEGER NOT NULL,
      UNIQUE (user, kind, ref)
    );
    CREATE INDEX IF NOT EXISTS activities_user ON activities(user, created DESC);
    CREATE TABLE IF NOT EXISTS playlists (
      id TEXT PRIMARY KEY,
      owner TEXT NOT NULL,
      local_id TEXT NOT NULL,
      name TEXT NOT NULL,
      description TEXT NOT NULL DEFAULT '',
      cover TEXT NOT NULL DEFAULT '',
      songs TEXT NOT NULL,
      count INTEGER NOT NULL,
      created INTEGER NOT NULL,
      updated INTEGER NOT NULL,
      UNIQUE (owner, local_id)
    );
    CREATE INDEX IF NOT EXISTS playlists_owner ON playlists(owner, updated DESC);
    CREATE TABLE IF NOT EXISTS message_playlists (
      id TEXT PRIMARY KEY,
      sender TEXT NOT NULL,
      name TEXT NOT NULL,
      description TEXT NOT NULL DEFAULT '',
      cover TEXT NOT NULL DEFAULT '',
      songs TEXT NOT NULL,
      count INTEGER NOT NULL
    );
    CREATE TABLE IF NOT EXISTS frames (
      user TEXT NOT NULL,
      name TEXT NOT NULL,
      earned INTEGER NOT NULL,
      worn INTEGER NOT NULL DEFAULT 0,
      announced INTEGER NOT NULL DEFAULT 0,
      PRIMARY KEY (user, name)
    );
  `);
  const baseUrl = publicBaseUrl.replace(/\/+$/, '');
  const transaction = (fn) => {
    db.exec('BEGIN IMMEDIATE');
    try {
      const result = fn();
      db.exec('COMMIT');
      return result;
    } catch (error) {
      db.exec('ROLLBACK');
      throw error;
    }
  };
  transaction(() => {
    const columns = (table) => new Set(db.prepare(`PRAGMA table_info(${table})`).all().map((column) => column.name));
    const prefs = columns('social_prefs');
    const addScope = (name) => db.exec(`ALTER TABLE social_prefs ADD COLUMN ${name} TEXT NOT NULL DEFAULT 'mutual'`);
    for (const name of ['listening', 'activity', 'playlists']) if (!prefs.has(name)) addScope(name);
    // 原来「听歌」「动态」各是一项，拆开后沿用当时的选择
    if (!prefs.has('history')) {
      for (const name of ['history', 'favorites', 'comments']) addScope(name);
      db.exec('UPDATE social_prefs SET history=listening, favorites=activity, comments=activity');
    }
    if (!columns('listening').has('stopped')) {
      db.exec('ALTER TABLE listening ADD COLUMN stopped INTEGER NOT NULL DEFAULT 0');
    }
    // 要不要出现在别人的发现页里
    if (!prefs.has('discoverable')) db.exec('ALTER TABLE social_prefs ADD COLUMN discoverable INTEGER NOT NULL DEFAULT 1');
    if (!columns('profiles').has('joined')) db.exec('ALTER TABLE profiles ADD COLUMN joined INTEGER NOT NULL DEFAULT 0');
    const messages = columns('messages');
    if (!messages.has('attachment')) db.exec('ALTER TABLE messages ADD COLUMN attachment TEXT');
    if (!messages.has('reply_to')) db.exec("ALTER TABLE messages ADD COLUMN reply_to TEXT NOT NULL DEFAULT ''");
  });
  const wornFrame = (id) => db.prepare('SELECT name FROM frames WHERE user=? AND worn=1').get(id)?.name || '';
  const profileRow = (id) => {
    const row = db.prepare('SELECT * FROM profiles WHERE id=?').get(id);
    const frame = wornFrame(id);
    return row
      ? {
          id: row.id,
          username: row.username || '用户',
          nickname: row.nickname || row.username || '用户',
          avatar: row.avatar || '',
          bio: row.bio || '',
          frame,
        }
      : { id, username: '用户', nickname: '用户', avatar: '', bio: '', frame };
  };
  const knownProfile = (id) => !!db.prepare('SELECT 1 FROM profiles WHERE id=?').get(id);
  const upsertProfile = (user) => {
    const id = cleanId(user?.id);
    if (!USER_ID.test(id)) return;
    db.prepare(
      `INSERT INTO profiles(id,username,nickname,avatar,bio,fetched,joined)
       VALUES(?,?,?,?,?,?,?)
       ON CONFLICT(id) DO UPDATE SET
         username=excluded.username, nickname=excluded.nickname,
         avatar=excluded.avatar, bio=excluded.bio, fetched=excluded.fetched, joined=excluded.joined`,
    ).run(
      id,
      String(user.username || '').slice(0, 80),
      String(user.nickname || user.username || '').slice(0, 80),
      safeUrl(user.avatar),
      String(user.bio || '').slice(0, 300),
      now(),
      integer(user.createdAt),
    );
    db.prepare('DELETE FROM profile_misses WHERE id=?').run(id);
  };
  const ensureProfiles = async (ids) => {
    const unique = [...new Set(ids.map(cleanId).filter((id) => USER_ID.test(id)))];
    if (!unique.length) return;
    const missing = [];
    for (const id of unique) {
      const row = db.prepare('SELECT fetched FROM profiles WHERE id=?').get(id);
      const miss = db.prepare('SELECT fetched FROM profile_misses WHERE id=?').get(id);
      const fresh = row && now() - row.fetched < profileTtlMs;
      const missed = miss && now() - miss.fetched < 60 * 1000;
      if (!fresh && !missed) missing.push(id);
    }
    if (!missing.length) return;
    try {
      const users = await fetchUsers(missing);
      const found = new Set();
      for (const user of Array.isArray(users) ? users : []) {
        upsertProfile(user);
        found.add(cleanId(user?.id));
      }
      for (const id of missing) {
        if (!found.has(id)) {
          db.prepare(
            `INSERT INTO profile_misses(id,fetched) VALUES(?,?)
             ON CONFLICT(id) DO UPDATE SET fetched=excluded.fetched`,
          ).run(id, now());
        }
      }
    } catch {
      // 账户中心短暂不可用时优先使用旧缓存；未缓存用户保持占位资料。
    }
  };
  const rate = (user, bucket, perMinute, perDay, dayMessage = '操作过于频繁，请稍后重试') => {
    const stamp = now();
    db.prepare('DELETE FROM mutations WHERE created<?').run(stamp - DAY_MS);
    const minute = db.prepare(
      'SELECT COUNT(*) AS n FROM mutations WHERE user=? AND bucket=? AND created>?',
    ).get(user, bucket, stamp - 60000).n;
    const day = db.prepare(
      'SELECT COUNT(*) AS n FROM mutations WHERE user=? AND bucket=? AND created>?',
    ).get(user, bucket, stamp - DAY_MS).n;
    if (minute >= perMinute) fail(429, '操作过于频繁，请稍后重试');
    if (day >= perDay) fail(429, dayMessage);
    db.prepare('INSERT INTO mutations(user,bucket,created) VALUES(?,?,?)').run(user, bucket, stamp);
  };
  const countUnread = (conversation, user) => {
    const read = db.prepare(
      'SELECT last_seq FROM conversation_reads WHERE conversation=? AND user=?',
    ).get(conversation, user)?.last_seq || 0;
    return db.prepare(
      `SELECT COUNT(*) AS n FROM messages
       WHERE conversation=? AND sender<>? AND deleted=0 AND seq>?`,
    ).get(conversation, user, read).n;
  };
  const images = createImages({ db, now, baseUrl, objects });
  const safety = createSafety({
    db, now, rate, fail, text, userId, profileRow,
    joinedAt: (id) => db.prepare('SELECT joined FROM profiles WHERE id=?').get(id)?.joined || 0,
  });
  /** 图片和歌单。kind 仍然报 text，旧客户端照样显示成一句话；认识 attachment 的客户端用里面的 caption。 */
  const attachmentDto = (row) => {
    const extra = parseJson(row.attachment, null);
    if (extra?.type === 'images') return { type: 'images', caption: row.body, images: images.list(extra.images) };
    if (extra?.type !== 'playlist') return null;
    const list = db.prepare('SELECT id,name,description,cover,count FROM message_playlists WHERE id=?').get(extra.id);
    return list ? { type: 'playlist', caption: row.body, playlist: { ...list } } : null;
  };
  const attachmentText = (extra) => (extra.type === 'images' ? '[图片]' : `[歌单] ${extra.playlist.name}`);
  /** 引用的那条消息，只给一小段。 */
  const quoteDto = (row) => {
    const quoted = row.reply_to ? db.prepare('SELECT * FROM messages WHERE id=?').get(row.reply_to) : null;
    if (!quoted) return null;
    const extra = quoted.deleted ? null : attachmentDto(quoted);
    const song = quoted.song ? parseJson(quoted.song, null) : null;
    return {
      id: quoted.id,
      seq: quoted.seq,
      senderId: quoted.sender,
      name: profileRow(quoted.sender).nickname,
      kind: extra?.type || quoted.kind,
      text: [...(quoted.body || extra?.playlist?.name || (song ? `${song.nm} - ${song.ar}` : ''))].slice(0, 80).join(''),
      deleted: !!quoted.deleted,
    };
  };
  const messageDto = (row, viewerId) => {
    const deleted = !!row.deleted;
    const sender = profileRow(row.sender);
    const attachment = deleted ? null : attachmentDto(row);
    return {
      id: row.id,
      seq: row.seq,
      conversationId: row.conversation,
      sender,
      senderId: sender.id,
      kind: row.kind,
      text: deleted ? '' : row.body || (attachment ? attachmentText(attachment) : ''),
      attachment,
      quote: deleted ? null : quoteDto(row),
      song: deleted || !row.song ? null : parseJson(row.song, null),
      shareToken: deleted ? null : row.share_token || null,
      createdAt: row.created,
      deleted,
      owned: row.sender === viewerId,
    };
  };
  const conversationDto = (row, viewerId, { ensure = true } = {}) => {
    const peerId = row.a === viewerId ? row.b : row.a;
    if (ensure) void ensureProfiles([peerId]);
    const last = db.prepare(
      'SELECT * FROM messages WHERE conversation=? ORDER BY seq DESC LIMIT 1',
    ).get(row.id);
    return {
      id: row.id,
      peer: profileRow(peerId),
      peerId,
      lastMessage: last ? messageDto(last, viewerId) : null,
      unread: countUnread(row.id, viewerId),
      updatedAt: row.updated,
      createdAt: row.created,
    };
  };
  const shareDto = (row, viewerId) => {
    const options = { ...DEFAULT_OPTIONS, ...parseJson(row.options, {}) };
    const song = parseJson(row.song, null) || { id: 0, nm: '未知歌曲', ar: '未知歌手', source: 'netease' };
    if (!options.cover) delete song.pc;
    if (!options.album) delete song.al;
    return {
      token: row.token,
      url: `${baseUrl}/s/${row.token}`,
      appUrl: `nekoplayer://share?token=${row.token}`,
      platform: row.platform,
      song,
      message: row.message || '',
      lyricSnippet: options.lyric ? row.lyric || '' : '',
      progress: options.progress ? parseJson(row.progress, null) : null,
      options,
      sharer: options.showSharer ? profileRow(row.owner) : null,
      createdAt: row.created,
      revoked: !!row.revoked,
      views: row.views || 0,
      owned: row.owner === viewerId,
    };
  };
  /** 私信里发的歌也存在 shares 里（不带分享者），动态和主页只要署名的。 */
  const SHARE_SIGNED = "COALESCE(json_extract(options,'$.showSharer'),1)=1";
  const shareVisibleTo = (row, viewerId) => {
    if (row.revoked) return false;
    if (!viewerId) return true;
    return !isBlocked(db, row.owner, viewerId);
  };
  const conversationRow = (user, peer) => {
    const [a, b] = [String(user), String(peer)].sort();
    return db.prepare('SELECT * FROM conversations WHERE a=? AND b=?').get(a, b);
  };
  const ensureConversation = (user, peer) => {
    const [a, b] = [String(user), String(peer)].sort();
    const row = conversationRow(user, peer);
    if (row) return row;
    const stamp = now();
    const id = hashConversation(a, b);
    db.prepare(
      'INSERT INTO conversations(id,a,b,created,updated) VALUES(?,?,?,?,?)',
    ).run(id, a, b, stamp, stamp);
    return db.prepare('SELECT * FROM conversations WHERE id=?').get(id);
  };
  const participant = (conversationId, user) => {
    const row = db.prepare('SELECT * FROM conversations WHERE id=?').get(conversationId);
    if (!row) fail(404, '会话不存在');
    if (row.a !== user && row.b !== user) fail(403, '无权访问该会话');
    return row;
  };
  const insertShare = (owner, input, optionsOverride = null) => {
    const song = normalizeSong(input.song);
    const options = optionsOverride || normalizeOptions(input.options);
    const message = text(input.message, 200, '留言', { optional: true });
    const lyric = options.lyric
      ? text(input.lyricSnippet, 300, '歌词片段', { optional: true })
      : '';
    const progress = options.progress ? normalizeProgress(input.progress) : null;
    const token = randomBytes(16).toString('base64url').slice(0, 22);
    const stamp = now();
    db.prepare(
      `INSERT INTO shares(token,owner,song,platform,message,lyric,progress,options,created)
       VALUES(?,?,?,?,?,?,?,?,?)`,
    ).run(
      token,
      owner,
      JSON.stringify(song),
      platformName(input.platform),
      message,
      lyric,
      progress ? JSON.stringify(progress) : null,
      JSON.stringify(options),
      stamp,
    );
    return db.prepare('SELECT * FROM shares WHERE token=?').get(token);
  };
  const followCounts = (id) => ({
    followers: db.prepare('SELECT COUNT(*) AS n FROM follows WHERE followee=?').get(id).n,
    following: db.prepare('SELECT COUNT(*) AS n FROM follows WHERE follower=?').get(id).n,
  });
  const prefsOf = (user) => {
    const row = db.prepare('SELECT * FROM social_prefs WHERE user=?').get(user);
    const prefs = { dmPolicy: row?.dm_policy || 'everyone' };
    for (const scope of SCOPES) prefs[scope] = VISIBILITY.includes(row?.[scope]) ? row[scope] : 'mutual';
    // 2.0 以前的客户端只有「动态」这一项；两项不一样时报严的那个
    prefs.activity = stricter(prefs.favorites, prefs.comments);
    prefs.discoverable = (row?.discoverable ?? 1) !== 0;
    prefs.frame = wornFrame(user);
    prefs.frames = db.prepare('SELECT name FROM frames WHERE user=? ORDER BY earned DESC').all(user).map((frame) => frame.name);
    return prefs;
  };
  const wear = (user, name) => {
    db.prepare('UPDATE frames SET worn=(name=?) WHERE user=?').run(name, user);
  };
  const isFollowing = (follower, followee) => !!db.prepare(
    'SELECT 1 FROM follows WHERE follower=? AND followee=?',
  ).get(follower, followee);
  /** owner 的某类信息（level）能不能给 viewer 看；没登录的人只能看「所有人」。 */
  const visibleTo = (owner, viewer, level) => {
    if (viewer && owner === viewer) return true;
    if (viewer && isBlocked(db, owner, viewer)) return false;
    if (level === 'everyone') return true;
    if (!viewer || level === 'none') return false;
    if (!isFollowing(viewer, owner)) return false;
    return level === 'followers' || isFollowing(owner, viewer);
  };
  const listeningDto = (row) => ({
    user: profileRow(row.user),
    song: parseJson(row.song, null),
    platform: row.platform,
    positionMs: row.position_ms,
    durationMs: row.duration_ms,
    startedAt: row.started,
    updatedAt: row.updated,
  });
  const freshListening = (user) => db.prepare(
    'SELECT * FROM listening WHERE user=? AND stopped=0 AND updated>?',
  ).get(user, now() - LISTENING_FRESH_MS);
  const playDto = (row) => ({
    song: parseJson(row.song, null),
    platform: row.platform,
    count: row.count,
    lastAt: row.last,
  });
  /** 评论被删了，评论动态也不再显示。 */
  const activityAlive = (row) => {
    if (row.kind !== 'comment') return true;
    const comment = findComment?.(row.ref);
    return !!comment && !comment.deleted && String(comment.author) === row.user;
  };
  const activityDto = (row) => ({
    type: row.kind,
    id: `a${row.seq}`,
    user: profileRow(row.user),
    song: parseJson(row.song, null),
    platform: row.platform,
    text: row.body,
    createdAt: row.created,
  });
  /** favorites、comments：这两类动态分别能看哪些人的。 */
  const activitiesOf = ({ favorites, comments }, limit, before = 0) => {
    const groups = [['favorite', favorites], ['comment', comments]].filter(([, users]) => users.length);
    if (!groups.length) return [];
    const where = groups.map(([, users]) => `(kind=? AND user IN (${users.map(() => '?').join(',')}))`);
    return db.prepare(
      `SELECT * FROM activities WHERE (${where.join(' OR ')}) AND (?=0 OR created<?) ORDER BY created DESC, seq DESC LIMIT ?`,
    ).all(...groups.flatMap(([kind, users]) => [kind, ...users]), before, before, limit * 2)
      .filter(activityAlive).slice(0, limit);
  };
  const playlistDto = (row, viewerId = '') => ({
    id: row.id,
    owner: profileRow(row.owner),
    name: row.name,
    description: row.description,
    cover: row.cover,
    count: row.count,
    createdAt: row.created,
    updatedAt: row.updated,
    owned: row.owner === viewerId,
    // 本人的客户端靠它认出是自己的哪个歌单
    ...(row.owner === viewerId ? { localId: row.local_id } : {}),
  });
  const PLAYLIST_SUMMARY = 'id,owner,local_id,name,description,cover,count,created,updated';
  const playlistsOf = (owner) => db.prepare(
    `SELECT ${PLAYLIST_SUMMARY} FROM playlists WHERE owner=? ORDER BY created DESC`,
  ).all(owner);
  const localPlaylistId = (value) => text(value, 128, '歌单', { multiline: false });
  /** 本机文件别人放不了，去掉；坏掉的条目跳过，不影响其他歌。 */
  const songList = (songs) => {
    if (!Array.isArray(songs)) fail(400, '歌单格式无效');
    const list = [];
    for (const song of songs) {
      if (list.length === PLAYLIST_SONGS) break;
      if (!song || song.source === 'local') continue;
      try {
        list.push(normalizeSong(song));
      } catch {}
    }
    const encoded = JSON.stringify(list);
    if (Buffer.byteLength(encoded) > PLAYLIST_BYTES) fail(413, '歌单太大了，发不了');
    return { list, encoded };
  };
  /** 撤回或被管理员删掉：文字、歌、图和歌单都不留。 */
  const eraseMessage = (id) => {
    const row = db.prepare('SELECT * FROM messages WHERE id=?').get(id);
    if (!row) return;
    db.prepare("UPDATE messages SET deleted=1,body='',song=NULL,share_token=NULL,attachment=NULL WHERE id=?").run(id);
    if (row.share_token) db.prepare('UPDATE shares SET revoked=1 WHERE token=?').run(row.share_token);
    const extra = parseJson(row.attachment, null);
    if (extra?.type === 'images') images.drop(extra.images);
    if (extra?.type === 'playlist') db.prepare('DELETE FROM message_playlists WHERE id=?').run(extra.id);
  };
  const community = createCommunity({
    db, now, transaction, fail, text, userId, parseJson, safety, images,
    ensureProfiles, knownProfile, profileRow, prefsOf, visibleTo, isBlocked, isFollowing, followCounts,
    normalizeSong, platformName, shareVisibleTo, shareDto, activityAlive, activityDto, playlistDto, playDto,
    findComment, removeComment, eraseMessage, onNotice,
    shareRow: (token) => db.prepare('SELECT * FROM shares WHERE token=?').get(token),
    activityRow: (seq) => db.prepare('SELECT * FROM activities WHERE seq=?').get(Number(seq) || 0),
    playlistRow: (id) => db.prepare(`SELECT ${PLAYLIST_SUMMARY} FROM playlists WHERE id=?`).get(id),
  });

  return {
    close() {
      db.close();
    },
    community,
    safety,
    images,
    ensureProfiles,
    upsertProfile,
    async getProfile(id, viewerId = '') {
      id = userId(id);
      await ensureProfiles([id, viewerId].filter(Boolean));
      if (!knownProfile(id)) fail(404, '用户不存在');
      const profile = profileRow(id);
      const counts = followCounts(id);
      const prefs = prefsOf(id);
      const show = Object.fromEntries(SCOPES.map((scope) => [scope, visibleTo(id, viewerId, prefs[scope])]));
      const listening = show.listening ? freshListening(id) : null;
      return {
        ...profile,
        ...counts,
        isFollowing: !!viewerId && isFollowing(viewerId, id),
        followsYou: !!viewerId && viewerId !== id && isFollowing(id, viewerId),
        isSelf: viewerId === id,
        blocked: !!viewerId && isBlocked(db, viewerId, id),
        blockedByMe: !!viewerId && !!db.prepare('SELECT 1 FROM blocks WHERE blocker=? AND blocked=?').get(viewerId, id),
        // 对方没公开时这些都是空的，…Hidden 说明原因（listeningHidden 说的是听歌记录）
        listeningHidden: !show.history,
        activityHidden: !show.favorites && !show.comments,
        playlistsHidden: !show.playlists,
        listening: listening ? listeningDto(listening) : null,
        recentSongs: show.history
          ? db.prepare('SELECT * FROM plays WHERE user=? ORDER BY last DESC LIMIT 10').all(id).map(playDto)
          : [],
        topSongs: show.history
          ? db.prepare('SELECT * FROM plays WHERE user=? ORDER BY count DESC, last DESC LIMIT 10').all(id).map(playDto)
          : [],
        activities: community.withCounts(activitiesOf({
          favorites: show.favorites ? [id] : [],
          comments: show.comments ? [id] : [],
        }, 20).map(activityDto), viewerId),
        posts: community.withCounts(community.postsOf([id], viewerId, { limit: 20 }), viewerId),
        playlists: show.playlists ? playlistsOf(id).map((row) => playlistDto(row, viewerId)) : [],
      };
    },
    async follow(user, target, following) {
      user = userId(user);
      target = userId(target);
      if (user === target) fail(400, '不能关注自己');
      await ensureProfiles([target]);
      if (!knownProfile(target)) fail(404, '用户不存在');
      if (following && isBlocked(db, user, target)) fail(403, '无法关注该用户');
      let notify = false;
      if (following !== isFollowing(user, target)) {
        transaction(() => {
          rate(user, 'follow', 30, 300);
          if (following) {
            db.prepare('INSERT INTO follows(follower,followee,created) VALUES(?,?,?)')
              .run(user, target, now());
            // 反复关注又取消时，对方一天只收到一次提醒
            const notice = `follow-notice:${target}`;
            notify = !db.prepare('SELECT 1 FROM mutations WHERE user=? AND bucket=? AND created>?')
              .get(user, notice, now() - DAY_MS);
            if (notify) db.prepare('INSERT INTO mutations(user,bucket,created) VALUES(?,?,?)').run(user, notice, now());
          } else {
            db.prepare('DELETE FROM follows WHERE follower=? AND followee=?').run(user, target);
          }
        });
      }
      if (following && notify) {
        await ensureProfiles([user]);
        community.notify(target, { kind: 'follow', actor: user });
      }
      const counts = followCounts(target);
      return {
        following,
        followers: counts.followers,
        followingCount: counts.following,
        notify,
      };
    },
    /** 粉丝或关注的人，新的在前。和看的人互相拉黑的、已经注销的都不列。 */
    async listFollows(id, kind, { offset = 0, limit = 30, viewerId = '' } = {}) {
      id = userId(id);
      offset = Math.max(0, Math.min(10000, Math.trunc(Number(offset)) || 0));
      limit = Math.max(1, Math.min(50, Math.trunc(Number(limit)) || 30));
      if (viewerId && isBlocked(db, viewerId, id)) return { users: [], more: false };
      const [person, owner] = kind === 'followers' ? ['follower', 'followee'] : ['followee', 'follower'];
      const rows = db.prepare(
        `SELECT ${person} AS id FROM follows WHERE ${owner}=?
           AND NOT EXISTS (SELECT 1 FROM blocks
             WHERE (blocker=? AND blocked=${person}) OR (blocker=${person} AND blocked=?))
         ORDER BY created DESC, rowid DESC LIMIT ? OFFSET ?`,
      ).all(id, viewerId, viewerId, limit + 1, offset);
      const page = rows.slice(0, limit).map((row) => row.id);
      await ensureProfiles(page);
      return {
        users: page.filter(knownProfile).map((person) => ({
          ...profileRow(person),
          isFollowing: !!viewerId && isFollowing(viewerId, person),
          followsYou: !!viewerId && viewerId !== person && isFollowing(person, viewerId),
          isSelf: viewerId === person,
        })),
        more: rows.length > limit,
      };
    },
    async setBlock(user, target, blocked) {
      user = userId(user);
      target = userId(target);
      if (user === target) fail(400, '不能拉黑自己');
      await ensureProfiles([target]);
      if (!knownProfile(target)) fail(404, '用户不存在');
      const exists = !!db.prepare(
        'SELECT 1 FROM blocks WHERE blocker=? AND blocked=?',
      ).get(user, target);
      if (blocked !== exists) {
        transaction(() => {
          rate(user, 'block', 30, 300);
          if (blocked) {
            db.prepare('INSERT INTO blocks(blocker,blocked,created) VALUES(?,?,?)')
              .run(user, target, now());
            db.prepare('DELETE FROM follows WHERE (follower=? AND followee=?) OR (follower=? AND followee=?)')
              .run(user, target, target, user);
          } else {
            db.prepare('DELETE FROM blocks WHERE blocker=? AND blocked=?').run(user, target);
          }
        });
      }
      return { blocked };
    },
    async getPreferences(user) {
      return prefsOf(user);
    },
    /**
     * 只改给出的项。1.8.3 总是把「听歌」「动态」两项一起交上来，不管改没改：
     * 和现在报给它的一样就当没改，不一样才把拆开的两半都改掉。
     */
    async setPreferences(user, input) {
      const { dmPolicy, activity, frame, discoverable, ...values } = input && typeof input === 'object' ? input : {};
      const current = prefsOf(user);
      const next = { ...current };
      if (frame !== undefined) {
        if (frame !== '' && !current.frames.includes(frame)) fail(400, '还没有这个头像框');
        next.frame = frame;
      }
      if (dmPolicy !== undefined) {
        if (!['everyone', 'following'].includes(dmPolicy)) fail(400, '无效的私信设置');
        next.dmPolicy = dmPolicy;
      }
      if (typeof discoverable === 'boolean') next.discoverable = discoverable;
      const level = (value) => (VISIBILITY.includes(value) ? value : fail(400, '无效的公开范围'));
      if (activity === undefined) {
        for (const scope of SCOPES) if (values[scope] !== undefined) next[scope] = level(values[scope]);
      } else {
        if (level(activity) !== current.activity) next.favorites = next.comments = activity;
        if (values.listening !== undefined && level(values.listening) !== current.listening) {
          next.listening = next.history = values.listening;
        }
      }
      next.activity = stricter(next.favorites, next.comments);
      const names = [...SCOPES, 'activity'];
      db.prepare(
        `INSERT INTO social_prefs(user,dm_policy,updated,discoverable,${names.join(',')}) VALUES(?,?,?,?,${names.map(() => '?').join(',')})
         ON CONFLICT(user) DO UPDATE SET dm_policy=excluded.dm_policy, updated=excluded.updated, discoverable=excluded.discoverable,
           ${names.map((name) => `${name}=excluded.${name}`).join(', ')}`,
      ).run(user, next.dmPolicy, now(), next.discoverable ? 1 : 0, ...names.map((name) => next[name]));
      if (next.frame !== current.frame) wear(user, next.frame);
      return next;
    },
    /** 在送头像框的那几天里来过就送，并且直接戴上；已经有了就什么都不做。 */
    grantFrames(user) {
      const stamp = now();
      for (const { name, from, until } of FRAMES) {
        if (stamp < from || stamp >= until) continue;
        const { changes } = db.prepare('INSERT OR IGNORE INTO frames(user,name,earned) VALUES(?,?,?)').run(user, name, stamp);
        if (changes) wear(user, name);
      }
    },
    /** 刚送、还没告诉过本人的头像框；只会说一次，没有就是空的。 */
    takeNewFrame(user) {
      const name = db.prepare('SELECT name FROM frames WHERE user=? AND announced=0 ORDER BY earned DESC').get(user)?.name;
      if (name) db.prepare('UPDATE frames SET announced=1 WHERE user=?').run(user);
      return name || '';
    },
    /** 播放时客户端定期报告；换了歌或隔了很久才算新听一遍。 */
    async reportListening(user, { song, platform, positionMs, durationMs } = {}) {
      user = userId(user);
      const normalized = normalizeSong(song);
      const key = songKey(normalized);
      const duration = integer(durationMs, { max: 24 * 3600 * 1000 });
      const position = Math.min(integer(positionMs, { max: 24 * 3600 * 1000 }), duration || Infinity);
      const stamp = now();
      transaction(() => {
        rate(user, 'listen', 30, 5000);
        const current = db.prepare('SELECT * FROM listening WHERE user=?').get(user);
        const replay = !current || current.song_key !== key || stamp - current.updated > REPLAY_GAP_MS;
        const encoded = JSON.stringify(normalized);
        const name = platformName(platform);
        if (replay) {
          db.prepare(
            `INSERT INTO plays(user,song_key,song,platform,count,last) VALUES(?,?,?,?,1,?)
             ON CONFLICT(user,song_key) DO UPDATE SET count=count+1, last=excluded.last,
               song=excluded.song, platform=excluded.platform`,
          ).run(user, key, encoded, name, stamp);
          if (db.prepare('SELECT COUNT(*) AS n FROM plays WHERE user=?').get(user).n > PLAYS_RECENT + PLAYS_TOP) {
            db.prepare(
              `DELETE FROM plays WHERE user=?
                 AND song_key NOT IN (SELECT song_key FROM plays WHERE user=? ORDER BY last DESC LIMIT ?)
                 AND song_key NOT IN (SELECT song_key FROM plays WHERE user=? ORDER BY count DESC, last DESC LIMIT ?)`,
            ).run(user, user, PLAYS_RECENT, user, PLAYS_TOP);
          }
        }
        db.prepare(
          `INSERT INTO listening(user,song_key,song,platform,position_ms,duration_ms,started,updated)
           VALUES(?,?,?,?,?,?,?,?)
           ON CONFLICT(user) DO UPDATE SET song_key=excluded.song_key, song=excluded.song,
             platform=excluded.platform, position_ms=excluded.position_ms, duration_ms=excluded.duration_ms,
             started=CASE WHEN ? THEN excluded.started ELSE listening.started END, updated=excluded.updated,
             stopped=0`,
        ).run(user, key, encoded, name, position, duration, stamp, stamp, replay ? 1 : 0);
      });
      return { listening: true };
    },
    /** 只做个记号：暂停一会儿再接着放，不能算又听了一遍。 */
    async stopListening(user) {
      db.prepare('UPDATE listening SET stopped=1 WHERE user=?').run(userId(user));
      return { listening: false };
    },
    /** 关注的人里正在听歌、并且对我公开的。 */
    async friendsListening(user) {
      user = userId(user);
      const rows = db.prepare(
        `SELECT l.* FROM listening l JOIN follows f ON f.followee=l.user
         WHERE f.follower=? AND l.stopped=0 AND l.updated>? ORDER BY l.updated DESC LIMIT 100`,
      ).all(user, now() - LISTENING_FRESH_MS)
        .filter((row) => visibleTo(row.user, user, prefsOf(row.user).listening));
      await ensureProfiles(rows.map((row) => row.user));
      return rows.map(listeningDto);
    },
    /** 收藏或评论一首歌后客户端来记一笔；removed 表示取消收藏。 */
    async recordActivity(user, { kind, song, platform, ref, removed = false } = {}) {
      user = userId(user);
      if (!['favorite', 'comment'].includes(kind)) fail(400, '动态类型无效');
      const normalized = normalizeSong(song);
      let key = songKey(normalized);
      let body = '';
      if (kind === 'comment') {
        key = text(ref, 64, '评论', { multiline: false });
        if (!removed) {
          const comment = findComment?.(key);
          if (!comment || comment.deleted || String(comment.author) !== user) fail(404, '评论不存在');
          body = [...String(comment.content || '')].slice(0, 200).join('');
        }
      }
      if (removed) {
        const old = db.prepare('SELECT seq FROM activities WHERE user=? AND kind=? AND ref=?').get(user, kind, key);
        if (old) {
          db.prepare('DELETE FROM activities WHERE seq=?').run(old.seq);
          community.dropTarget(`a${old.seq}`);
        }
        return { removed: true };
      }
      transaction(() => {
        rate(user, 'activity', 30, 500);
        db.prepare(
          `INSERT INTO activities(user,kind,ref,song,platform,body,created) VALUES(?,?,?,?,?,?,?)
           ON CONFLICT(user,kind,ref) DO UPDATE SET song=excluded.song, platform=excluded.platform,
             body=excluded.body, created=excluded.created`,
        ).run(user, kind, key, JSON.stringify(normalized), platformName(platform), body, now());
        db.prepare(
          `DELETE FROM activities WHERE user=? AND seq NOT IN
             (SELECT seq FROM activities WHERE user=? ORDER BY created DESC, seq DESC LIMIT ?)`,
        ).run(user, user, ACTIVITIES_KEPT);
      });
      return { removed: false };
    },
    async myPlaylists(user) {
      user = userId(user);
      return playlistsOf(user).map((row) => playlistDto(row, user));
    },
    /** 公开一个歌单，或者把改动更新上去；内容没变就什么都不动。 */
    async publishPlaylist(user, localId, { name, description, cover, songs } = {}) {
      user = userId(user);
      localId = localPlaylistId(localId);
      name = text(name, 100, '歌单名', { multiline: false });
      description = text(description, 300, '歌单说明', { optional: true });
      safety.check(user, name, description);
      const { list, encoded } = songList(songs);
      const art = safeUrl(cover) || list.find((song) => song.pc)?.pc || '';
      await ensureProfiles([user]);
      return transaction(() => {
        const old = db.prepare('SELECT * FROM playlists WHERE owner=? AND local_id=?').get(user, localId);
        // 已经公开的可以清空：里面的歌都删了，就不该再让人看到
        if (!old && !list.length) fail(400, '歌单里没有可以公开的歌曲');
        if (old && old.name === name && old.description === description && old.cover === art && old.songs === encoded) {
          return playlistDto(old, user);
        }
        rate(user, 'playlist', 20, 300);
        if (!old && playlistsOf(user).length >= PLAYLISTS_PER_USER) fail(400, '最多公开 20 个歌单');
        const stamp = now();
        db.prepare(
          `INSERT INTO playlists(id,owner,local_id,name,description,cover,songs,count,created,updated)
           VALUES(?,?,?,?,?,?,?,?,?,?)
           ON CONFLICT(owner,local_id) DO UPDATE SET name=excluded.name, description=excluded.description,
             cover=excluded.cover, songs=excluded.songs, count=excluded.count, updated=excluded.updated`,
        ).run(randomBytes(12).toString('base64url'), user, localId, name, description, art, encoded, list.length, stamp, stamp);
        return playlistDto(db.prepare('SELECT * FROM playlists WHERE owner=? AND local_id=?').get(user, localId), user);
      });
    },
    async unpublishPlaylist(user, localId) {
      const old = db.prepare('SELECT id FROM playlists WHERE owner=? AND local_id=?').get(userId(user), localPlaylistId(localId));
      if (old) {
        db.prepare('DELETE FROM playlists WHERE id=?').run(old.id);
        community.dropTarget(`p${old.id}`);
      }
      return { removed: true };
    },
    async getPlaylist(id, viewerId = '') {
      const row = PLAYLIST_ID.test(String(id)) ? db.prepare('SELECT * FROM playlists WHERE id=?').get(String(id)) : null;
      if (!row || !visibleTo(row.owner, viewerId, prefsOf(row.owner).playlists)) fail(404, '歌单不存在或没有公开');
      await ensureProfiles([row.owner]);
      let songs = [];
      try {
        songs = JSON.parse(row.songs);
      } catch {}
      return { ...playlistDto(row, viewerId), songs };
    },
    async createShare(user, input) {
      user = userId(user);
      await ensureProfiles([user]);
      safety.check(user, input?.message);
      return transaction(() => {
        rate(user, 'share', 10, 100);
        const row = insertShare(user, input);
        return shareDto(row, user);
      });
    },
    async getShare(token, { viewerId = '', allowRevoked = false, countView = false } = {}) {
      if (!SHARE_TOKEN.test(String(token || ''))) fail(404, '分享不存在');
      const row = db.prepare('SELECT * FROM shares WHERE token=?').get(token);
      if (!row) fail(404, '分享不存在或已被删除');
      if (row.revoked && !allowRevoked) fail(410, '分享已失效');
      if (!row.revoked && !shareVisibleTo(row, viewerId)) fail(404, '分享不存在或已被删除');
      if (countView && !row.revoked) {
        db.prepare('UPDATE shares SET views=views+1 WHERE token=?').run(token);
        row.views += 1;
      }
      if (!row.revoked) await ensureProfiles([row.owner]);
      return shareDto(row, viewerId);
    },
    async revokeShare(token, user) {
      const row = db.prepare('SELECT * FROM shares WHERE token=?').get(token);
      if (!row) fail(404, '分享不存在');
      if (row.owner !== user) fail(403, '只能删除自己的分享');
      db.prepare('UPDATE shares SET revoked=1 WHERE token=?').run(token);
      community.dropTarget(`s${token}`);
      return { revoked: true };
    },
    async listUserShares(id, viewerId = '', { limit = 30 } = {}) {
      id = userId(id);
      await ensureProfiles([id]);
      if (viewerId && isBlocked(db, viewerId, id)) return [];
      return db.prepare(
        `SELECT * FROM shares WHERE owner=? AND revoked=0 AND ${SHARE_SIGNED} ORDER BY created DESC LIMIT ?`,
      ).all(id, Math.max(1, Math.min(50, Number(limit) || 30)))
        .map((row) => shareDto(row, viewerId));
    },
    /**
     * 关注的人的分享、收藏、评论，按时间排在一起；playlists 为真时还有新公开的歌单（2.0 起的客户端才认识），
     * posts 为真时还有文字动态，自己发的也在里面（3.0 起）。before 是上一页最后一条的时间。
     */
    async timeline(user, { limit = 30, playlists = '', posts = '', before = 0 } = {}) {
      user = userId(user);
      limit = Math.max(1, Math.min(50, Number(limit) || 30));
      before = integer(before);
      const shares = (await this.feed(user, { limit, before })).map((share) => ({
        type: 'share',
        id: `s${share.token}`,
        user: share.sharer,
        share,
        createdAt: share.createdAt,
      }));
      const open = { favorites: [], comments: [], playlists: [] };
      const followees = db.prepare('SELECT followee FROM follows WHERE follower=?').all(user).map((row) => row.followee);
      for (const followee of followees) {
        const prefs = prefsOf(followee);
        for (const scope of Object.keys(open)) if (visibleTo(followee, user, prefs[scope])) open[scope].push(followee);
      }
      const activities = activitiesOf(open, limit, before);
      if (posts) await ensureProfiles([user, ...followees]);
      const written = posts ? community.postsOf([user, ...followees], user, { limit, before }) : [];
      const published = playlists && open.playlists.length
        ? db.prepare(
            `SELECT ${PLAYLIST_SUMMARY} FROM playlists WHERE owner IN (${open.playlists.map(() => '?').join(',')})
             AND (?=0 OR created<?) ORDER BY created DESC LIMIT ?`,
          ).all(...open.playlists, before, before, limit)
        : [];
      await ensureProfiles([...activities.map((row) => row.user), ...published.map((row) => row.owner)]);
      const items = [
        ...shares,
        ...written,
        ...activities.map(activityDto),
        ...published.map((row) => ({
          type: 'playlist',
          id: `p${row.id}`,
          user: profileRow(row.owner),
          playlist: playlistDto(row, user),
          createdAt: row.created,
        })),
      ].sort((a, b) => b.createdAt - a.createdAt);
      // 客户端拿最后一条的时间翻下一页，同一时刻的几条要放在同一页里
      let end = limit;
      while (items[end] && items[end].createdAt === items[end - 1].createdAt) end += 1;
      return community.withCounts(items.slice(0, end), user);
    },
    async feed(user, { limit = 30, before = 0 } = {}) {
      before = integer(before);
      const rows = db.prepare(
        `SELECT s.* FROM shares s
         JOIN follows f ON f.followee=s.owner
         WHERE f.follower=? AND s.revoked=0 AND ${SHARE_SIGNED} AND (?=0 OR s.created<?)
         ORDER BY s.created DESC LIMIT ?`,
      ).all(user, before, before, Math.max(1, Math.min(50, Number(limit) || 30)));
      const visible = rows.filter((row) => !isBlocked(db, user, row.owner));
      await ensureProfiles(visible.map((row) => row.owner));
      return visible.map((row) => shareDto(row, user));
    },
    async listConversations(user, { limit = 50 } = {}) {
      user = userId(user);
      // 点开过但谁都没说话的对话不列
      const rows = db.prepare(
        `SELECT * FROM conversations WHERE (a=? OR b=?)
           AND EXISTS (SELECT 1 FROM messages WHERE conversation=conversations.id)
         ORDER BY updated DESC LIMIT ?`,
      ).all(user, user, Math.max(1, Math.min(100, Number(limit) || 50)));
      const peers = rows.map((row) => (row.a === user ? row.b : row.a));
      await ensureProfiles(peers);
      return rows.map((row) => conversationDto(row, user));
    },
    async openConversation(user, peer) {
      user = userId(user);
      peer = userId(peer);
      if (user === peer) fail(400, '不能和自己创建会话');
      await ensureProfiles([peer]);
      if (!knownProfile(peer)) fail(404, '用户不存在');
      if (isBlocked(db, user, peer)) fail(403, '无法与该用户私信');
      const row = transaction(() => ensureConversation(user, peer));
      return conversationDto(row, user);
    },
    async getConversation(user, conversationId) {
      user = userId(user);
      const row = participant(String(conversationId), user);
      await ensureProfiles([row.a, row.b]);
      return conversationDto(row, user);
    },
    async listMessages(user, conversationId, { afterSeq = 0, beforeSeq = 0, limit = 50 } = {}) {
      user = userId(user);
      const conversation = participant(String(conversationId), user);
      limit = Math.max(1, Math.min(100, Number(limit) || 50));
      let rows;
      if (Number(afterSeq) > 0) {
        rows = db.prepare(
          'SELECT * FROM messages WHERE conversation=? AND seq>? ORDER BY seq ASC LIMIT ?',
        ).all(conversation.id, Number(afterSeq), limit);
      } else if (Number(beforeSeq) > 0) {
        rows = db.prepare(
          'SELECT * FROM messages WHERE conversation=? AND seq<? ORDER BY seq DESC LIMIT ?',
        ).all(conversation.id, Number(beforeSeq), limit).reverse();
      } else {
        rows = db.prepare(
          'SELECT * FROM messages WHERE conversation=? ORDER BY seq DESC LIMIT ?',
        ).all(conversation.id, limit).reverse();
      }
      await ensureProfiles(rows.map((row) => row.sender));
      const messages = rows.map((row) => messageDto(row, user));
      return {
        conversation: conversationDto(conversation, user),
        messages,
        more: messages.length >= limit,
      };
    },
    /** kind 除了 text 和 song，还有 images（images 是图片编号）和 playlist（playlist 带着歌）；replyTo 是引用的那条。 */
    async sendMessage(user, { to, kind = 'text', body = '', song = null, platform = '', clientId = '', images: keys = null, playlist = null, replyTo = '' } = {}) {
      user = userId(user);
      to = userId(to);
      if (user === to) fail(400, '不能给自己发消息');
      if (!['text', 'song', 'images', 'playlist'].includes(kind)) fail(400, '消息类型无效');
      await ensureProfiles([to]);
      if (!knownProfile(to)) fail(404, '接收者不存在');
      if (isBlocked(db, user, to)) fail(403, '无法向该用户发送消息');
      clientId = text(clientId, 80, 'clientId', { optional: true, multiline: false });
      if (clientId) {
        const existing = db.prepare(
          'SELECT * FROM messages WHERE sender=? AND client_id=?',
        ).get(user, clientId);
        if (existing) {
          return {
            message: messageDto(existing, user),
            conversation: conversationDto(participant(existing.conversation, user), user),
            duplicate: true,
          };
        }
      }
      let conversation = conversationRow(user, to);
      if (prefsOf(to).dmPolicy === 'following' && !isFollowing(to, user)) {
        // 对方回过话就能继续聊；只是打开过对话不算
        const replied = conversation && db.prepare(
          'SELECT 1 FROM messages WHERE conversation=? AND sender=? LIMIT 1',
        ).get(conversation.id, to);
        if (!replied) fail(403, '对方只接受关注对象的私信');
      }
      const content = kind === 'text' ? text(body, 2000, '消息') : text(body, kind === 'song' ? 200 : 500, '消息', { optional: true });
      if (kind === 'images' && !(Array.isArray(keys) && keys.length)) fail(400, '没有选图片');
      const list = kind === 'playlist' ? songList(playlist?.songs) : null;
      if (list && !list.list.length) fail(400, '歌单里没有别人能放的歌');
      const listName = list ? text(playlist.name, 100, '歌单名', { multiline: false }) : '';
      const listAbout = list ? text(playlist.description, 300, '歌单说明', { optional: true }) : '';
      const quoted = replyTo ? db.prepare('SELECT * FROM messages WHERE id=?').get(String(replyTo)) : null;
      if (replyTo && (!quoted || quoted.deleted || quoted.conversation !== conversation?.id)) fail(404, '引用的消息已经撤回了');
      safety.check(user, content, listName, listAbout);
      await ensureProfiles([user]);
      return transaction(() => {
        rate(user, 'message', 20, 500);
        // 第一次找这个人说话
        if (!conversation || !db.prepare('SELECT 1 FROM messages WHERE conversation=? LIMIT 1').get(conversation.id)) safety.allow(user, 'stranger');
        let attachment = null;
        if (kind === 'images') attachment = { type: 'images', images: images.claim(user, keys, MESSAGE_IMAGES) };
        if (list) {
          safety.allow(user, 'sendPlaylist');
          attachment = { type: 'playlist', id: randomBytes(12).toString('base64url') };
          db.prepare('INSERT INTO message_playlists(id,sender,name,description,cover,songs,count) VALUES(?,?,?,?,?,?,?)')
            .run(attachment.id, user, listName, listAbout, safeUrl(playlist.cover) || list.list.find((item) => item.pc)?.pc || '', list.encoded, list.list.length);
        }
        conversation = ensureConversation(user, to);
        let shareToken = null;
        let songJson = null;
        if (kind === 'song') {
          const row = insertShare(user, { song, platform, message: '' }, {
            showSharer: false,
            cover: true,
            album: true,
            lyric: false,
            progress: false,
          });
          shareToken = row.token;
          songJson = row.song;
        }
        const id = randomUUID();
        const stamp = now();
        db.prepare(
          `INSERT INTO messages(id,conversation,sender,client_id,kind,body,song,share_token,created,attachment,reply_to)
           VALUES(?,?,?,?,?,?,?,?,?,?,?)`,
        ).run(
          id,
          conversation.id,
          user,
          clientId || null,
          kind === 'song' ? 'song' : 'text',
          content,
          songJson,
          shareToken,
          stamp,
          attachment ? JSON.stringify(attachment) : null,
          quoted?.id || '',
        );
        db.prepare('UPDATE conversations SET updated=? WHERE id=?').run(stamp, conversation.id);
        const row = db.prepare('SELECT * FROM messages WHERE id=?').get(id);
        return {
          message: messageDto(row, user),
          conversation: conversationDto(conversation, user),
          duplicate: false,
        };
      });
    },
    async markRead(user, conversationId, seq) {
      user = userId(user);
      const conversation = participant(String(conversationId), user);
      const last = Math.max(0, integer(seq));
      const existing = db.prepare(
        'SELECT last_seq FROM conversation_reads WHERE conversation=? AND user=?',
      ).get(conversation.id, user)?.last_seq || 0;
      if (last > existing) {
        db.prepare(
          `INSERT INTO conversation_reads(conversation,user,last_seq) VALUES(?,?,?)
           ON CONFLICT(conversation,user) DO UPDATE SET last_seq=excluded.last_seq`,
        ).run(conversation.id, user, last);
      }
      return { unread: countUnread(conversation.id, user), lastSeq: Math.max(last, existing) };
    },
    async deleteMessage(user, messageId) {
      user = userId(user);
      const row = db.prepare('SELECT * FROM messages WHERE id=?').get(String(messageId));
      if (!row) fail(404, '消息不存在');
      if (row.sender !== user) fail(403, '只能撤回自己的消息');
      transaction(() => eraseMessage(row.id));
      const updated = db.prepare('SELECT * FROM messages WHERE id=?').get(row.id);
      return { message: messageDto(updated, user), conversationId: row.conversation };
    },
    /** 私信里收到的歌单，对话的两个人都能打开。 */
    async getMessagePlaylist(user, messageId) {
      const row = db.prepare('SELECT * FROM messages WHERE id=?').get(String(messageId));
      if (!row || row.deleted) fail(404, '消息不存在');
      participant(row.conversation, userId(user));
      const extra = parseJson(row.attachment, null);
      const list = extra?.type === 'playlist' && db.prepare('SELECT * FROM message_playlists WHERE id=?').get(extra.id);
      if (!list) fail(404, '歌单不存在或没有公开');
      await ensureProfiles([row.sender]);
      return {
        id: list.id, owner: profileRow(row.sender), name: list.name, description: list.description, cover: list.cover,
        count: list.count, createdAt: row.created, updatedAt: row.created, owned: row.sender === user, songs: JSON.parse(list.songs),
      };
    },
    /** 账号注销后清掉这个人的全部内容。对方那一半的私信留着。重复调用没有影响。 */
    forget(user) {
      user = userId(user);
      transaction(() => {
        for (const { id } of db.prepare('SELECT id FROM messages WHERE sender=? AND deleted=0').all(user)) eraseMessage(id);
        for (const { token } of db.prepare('SELECT token FROM shares WHERE owner=?').all(user)) community.dropTarget(`s${token}`);
        for (const { seq } of db.prepare('SELECT seq FROM activities WHERE user=?').all(user)) community.dropTarget(`a${seq}`);
        for (const { id } of db.prepare('SELECT id FROM playlists WHERE owner=?').all(user)) community.dropTarget(`p${id}`);
        community.forget(user);
        db.prepare('DELETE FROM shares WHERE owner=?').run(user);
        db.prepare('DELETE FROM playlists WHERE owner=?').run(user);
        db.prepare('DELETE FROM follows WHERE follower=? OR followee=?').run(user, user);
        db.prepare('DELETE FROM blocks WHERE blocker=? OR blocked=?').run(user, user);
        for (const table of ['activities', 'plays', 'listening', 'frames', 'social_prefs', 'conversation_reads', 'mutations']) {
          db.prepare(`DELETE FROM ${table} WHERE user=?`).run(user);
        }
        db.prepare('DELETE FROM profiles WHERE id=?').run(user);
      });
      removeComment?.forget?.(user);
    },
    async unreadTotal(user) {
      const rows = db.prepare(
        'SELECT id FROM conversations WHERE a=? OR b=?',
      ).all(user, user);
      return rows.reduce((total, row) => total + countUnread(row.id, user), 0);
    },
  };
}

export function createEventHub({ heartbeatMs = 20000, maxPerUser = 3, lifetimeMs = 30 * 60 * 1000 } = {}) {
  const users = new Map();
  const subscribe = (id, res) => {
    let entry = users.get(id);
    if (!entry) {
      entry = { connections: new Set(), timer: null };
      users.set(id, entry);
    }
    while (entry.connections.size >= maxPerUser) {
      const oldest = entry.connections.values().next().value;
      clearTimeout(oldest.timer);
      try {
        oldest.res.end();
      } catch {}
      entry.connections.delete(oldest);
    }
    const connection = { res, timer: null };
    entry.connections.add(connection);
    if (!entry.timer) {
      entry.timer = setInterval(() => {
        for (const current of [...entry.connections]) {
          try {
            current.res.write(': ping\n\n');
          } catch {
            entry.connections.delete(current);
          }
        }
        if (!entry.connections.size && users.get(id) === entry) {
          clearInterval(entry.timer);
          users.delete(id);
        }
      }, heartbeatMs);
      entry.timer.unref?.();
    }
    connection.timer = setTimeout(() => {
      try {
        res.end();
      } catch {}
      entry.connections.delete(connection);
      if (!entry.connections.size && users.get(id) === entry) {
        clearInterval(entry.timer);
        users.delete(id);
      }
    }, lifetimeMs);
    connection.timer.unref?.();
    return {
      send(event, payload) {
        try {
          res.write(`event: ${event}\ndata: ${JSON.stringify(payload)}\n\n`);
        } catch {}
      },
      close() {
        clearTimeout(connection.timer);
        entry.connections.delete(connection);
        if (!entry.connections.size && users.get(id) === entry) {
          clearInterval(entry.timer);
          users.delete(id);
        }
      },
    };
  };
  const publish = (id, event, payload) => {
    const entry = users.get(String(id));
    if (!entry) return 0;
    let count = 0;
    for (const connection of [...entry.connections]) {
      try {
        connection.res.write(`event: ${event}\ndata: ${JSON.stringify(payload)}\n\n`);
        count += 1;
      } catch {
        entry.connections.delete(connection);
      }
    }
    return count;
  };
  return {
    subscribe,
    publish,
    closeAll() {
      for (const entry of users.values()) {
        clearInterval(entry.timer);
        for (const connection of entry.connections) {
          clearTimeout(connection.timer);
          try {
            connection.res.end();
          } catch {}
        }
      }
      users.clear();
    },
    connectionCount(id) {
      return users.get(String(id))?.connections.size || 0;
    },
  };
}

export function escapeHtml(value) {
  return String(value ?? '')
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;');
}

function safeJsonForHtml(value) {
  return JSON.stringify(value)
    .replace(/</g, '\\u003c')
    .replace(/>/g, '\\u003e')
    .replace(/&/g, '\\u0026')
    .replace(/\u2028/g, '\\u2028')
    .replace(/\u2029/g, '\\u2029');
}

export function renderShareHtml(template, share, { publicBaseUrl = 'https://player.nekoh2o.top', locale = 'zh-CN' } = {}) {
  const tr = (source, params) => translateMessage(locale, source, params);
  const base = publicBaseUrl.replace(/\/+$/, '');
  let title = tr('NekoPlayer 音乐分享');
  let metas = '<meta name="robots" content="noindex">';
  let data = { error: share?.revoked ? 'revoked' : 'notFound' };
  if (share && !share.revoked) {
    const song = share.song || {};
    title = `${song.nm || tr('音乐')} - ${song.ar || tr('未知歌手')}`;
    data = { share };
    const description = [
      song.ar,
      share.platform,
      share.sharer?.nickname,
      share.message,
    ].filter(Boolean).join(' · ');
    metas = [
      `<meta property="og:type" content="music.song">`,
      `<meta property="og:site_name" content="NekoPlayer">`,
      `<meta property="og:locale" content="${locale === 'zh-CN' ? 'zh_CN' : locale === 'zh-TW' ? 'zh_TW' : locale === 'ja' ? 'ja_JP' : 'en_US'}">`,
      `<meta property="og:title" content="${escapeHtml(title)}">`,
      `<meta property="og:description" content="${escapeHtml(description)}">`,
      `<meta property="og:url" content="${escapeHtml(share.url || `${base}/s/${share.token}`)}">`,
      `<meta name="twitter:card" content="${song.pc ? 'summary_large_image' : 'summary'}">`,
      song.pc
        ? `<meta property="og:image" content="${escapeHtml(song.pc)}">`
        : '',
      `<meta property="al:android:package" content="top.nekoh2o.player">`,
      `<meta property="al:android:app_name" content="NekoPlayer">`,
      `<meta property="al:android:url" content="${escapeHtml(share.appUrl || `nekoplayer://share?token=${share.token}`)}">`,
    ].filter(Boolean).join('\n    ');
  }
  return template
    .replace('<html lang="zh-CN"', `<html lang="${locale}"`)
    // 用函数给替换内容：歌名里的 $& 之类不能当成替换规则
    .replaceAll('<!--SHARE_TITLE-->', () => escapeHtml(title))
    .replace('<!--SHARE_META-->', () => metas)
    .replace('<!--SHARE_DATA-->', () => safeJsonForHtml(data));
}

export function installSocial(app, {
  dataRoot,
  resolveUser,
  accountCenterUrl = 'https://account.nekoh2o.top',
  publicBaseUrl = 'https://player.nekoh2o.top',
  comments = null,
  enabled = true,
  fetchImpl = globalThis.fetch,
  jsonParser = null,
  /** 公开歌单一次要传上千首，要比 jsonParser 放得宽。 */
  playlistParser = jsonParser,
  /** 收图片的原始内容，比如 express.raw({ type: () => true, limit: '3200kb' })。 */
  imageParser = null,
  /** 图片存在哪，见 social-images.mjs。 */
  objects = null,
} = {}) {
  if (!enabled) {
    console.warn('[社区] SOCIAL_ENABLED=0，社区接口未启用');
    return null;
  }
  const center = new URL(accountCenterUrl);
  if (center.protocol !== 'https:') throw new Error('账户中心地址必须使用 HTTPS');
  const fetchUsers = async (ids) => {
    const url = new URL('/api/public/users', center);
    url.searchParams.set('ids', ids.join(','));
    const response = await fetchImpl(url, {
      headers: { Accept: 'application/json' },
      signal: AbortSignal.timeout(3500),
    });
    if (!response.ok) throw new Error(`账户中心返回 ${response.status}`);
    const body = await response.json();
    return body.code === 0 && Array.isArray(body.users) ? body.users : [];
  };
  const searchUsers = async (query) => {
    const url = new URL('/api/public/users/search', center);
    url.searchParams.set('q', query);
    const response = await fetchImpl(url, {
      headers: { Accept: 'application/json' },
      signal: AbortSignal.timeout(3500),
    });
    if (!response.ok) throw new Error(`账户中心返回 ${response.status}`);
    const body = await response.json();
    return body.code === 0 && Array.isArray(body.users) ? body.users : [];
  };
  const store = createSocialStore(join(dataRoot, 'social', 'social.sqlite'), {
    fetchUsers,
    publicBaseUrl,
    findComment: comments?.find ? (id) => comments.find(id) : null,
    removeComment: comments?.erase ? Object.assign((id) => comments.erase(id), { forget: (id) => comments.forget(id) }) : null,
    objects,
    onNotice: (id, notice, unread) => hub.publish(id, 'notice', { notice, unread }),
  });
  const hub = createEventHub();
  const { community } = store;
  // 歌曲评论也受敏感词和禁言管，有人点赞、回复时进通知中心
  comments?.setHooks?.({
    check: (user, content) => store.safety.check(String(user), content),
    liked: (comment, actor) => community.notify(String(comment.author), { kind: 'commentLike', actor, target: `c${comment.id}` }),
    replied: (comment, reply) => community.notify(String(comment.author), {
      kind: 'commentReply', actor: String(reply.author), target: `c${comment.id}`, ref: reply.id, body: reply.content,
    }),
  });
  const sweeper = setInterval(() => {
    try {
      store.images.sweep();
    } catch (error) {
      console.error('[社区] 清理没用上的图片失败', error);
    }
  }, 60 * 60 * 1000);
  sweeper.unref?.();
  const json = jsonParser || ((req, res, next) => next());
  const playlistJson = (req, res, next) => (playlistParser || json)(req, res, (error) => {
    if (error?.status !== 413) return next(error);
    res.status(413).json({ code: 413, msg: '歌单太大了，发不了' });
  });
  const viewer = (req) => resolveUser(req)?.user || null;
  // 在线状态：任何带授权的社交请求都会刷新时间戳，SSE 连接额外保活。
  const presence = new Map();
  const ONLINE_WINDOW = 70 * 1000;
  const touchPresence = (id) => {
    if (id != null) presence.set(String(id), Date.now());
  };
  const required = (req) => {
    const user = viewer(req);
    if (!user || user.id == null) fail(401, '请先登录本站账号');
    touchPresence(user.id);
    store.grantFrames(String(user.id));
    return user;
  };
  const handle = (action) => (req, res) => {
    res.set('Cache-Control', 'no-store, no-cache, must-revalidate');
    res.set('X-Accel-Buffering', 'no');
    res.set('X-Accel-Expires', '0');
    Promise.resolve()
      .then(() => action(req, res))
      .catch((error) => {
        const status = Number(error.status) || 500;
        if (status >= 500 && status !== 503) console.error('[社区]', error);
        if (!res.headersSent) {
          res.status(status).json({
            code: status,
            msg: status >= 500 && status !== 503 ? '社区服务暂时不可用' : error.message,
            ...error.extra,
          });
        }
      });
  };
  const publicLimits = new Map();
  const publicLimit = (req) => {
    const key = req.ip || req.socket?.remoteAddress || 'anonymous';
    const cutoff = Date.now() - 60000;
    const hits = (publicLimits.get(key) || []).filter((time) => time > cutoff);
    if (hits.length >= 120) fail(429, '请求过于频繁，请稍后再试');
    hits.push(Date.now());
    publicLimits.set(key, hits);
    if (publicLimits.size > 2000) {
      for (const [name, times] of publicLimits) {
        if (!times.some((time) => time > cutoff)) publicLimits.delete(name);
      }
    }
  };

  app.get('/social/shares/:token', handle(async (req) => {
    publicLimit(req);
    const share = await store.getShare(req.params.token, {
      viewerId: viewer(req)?.id || '',
      countView: true,
    });
    req.res.json({ code: 0, share });
  }));

  app.post('/social/shares', json, handle(async (req, res) => {
    const user = required(req);
    const share = await store.createShare(user.id, req.body || {});
    res.json({ code: 0, share });
  }));

  app.delete('/social/shares/:token', handle(async (req, res) => {
    const user = required(req);
    res.json({ code: 0, ...(await store.revokeShare(req.params.token, String(user.id))) });
  }));

  app.get('/social/users/search', handle(async (req, res) => {
    const user = required(req);
    const query = String(req.query.q || '').trim();
    if (query.length < 2 || query.length > 64) fail(400, '搜索词需为 2–64 个字符');
    const users = await searchUsers(query);
    await store.ensureProfiles(users.map((entry) => entry.id));
    const blocked = new Set();
    const result = [];
    for (const entry of users) {
      const profile = await store.getProfile(entry.id, String(user.id));
      if (!profile.blocked) result.push(profile);
    }
    res.json({ code: 0, users: result });
  }));

  app.get('/social/users/:id', handle(async (req, res) => {
    publicLimit(req);
    const profile = await store.getProfile(req.params.id, viewer(req)?.id || '');
    res.json({ code: 0, profile });
  }));

  app.get('/social/users/:id/shares', handle(async (req, res) => {
    const shares = await store.listUserShares(req.params.id, viewer(req)?.id || '');
    res.json({ code: 0, shares });
  }));

  for (const kind of ['followers', 'following']) {
    app.get(`/social/users/:id/${kind}`, handle(async (req, res) => {
      const viewerId = String(required(req).id);
      const { offset, limit } = req.query;
      res.json({ code: 0, ...(await store.listFollows(req.params.id, kind, { offset, limit, viewerId })) });
    }));
  }

  app.post('/social/users/:id/follow', json, handle(async (req, res) => {
    const user = required(req);
    const following = req.body?.following !== false;
    const { notify, ...result } = await store.follow(String(user.id), req.params.id, following);
    if (notify) hub.publish(req.params.id, 'follow', { followerId: String(user.id) });
    res.json({ code: 0, ...result });
  }));

  app.delete('/social/users/:id/follow', handle(async (req, res) => {
    const user = required(req);
    const { notify, ...result } = await store.follow(String(user.id), req.params.id, false);
    res.json({ code: 0, ...result });
  }));

  app.post('/social/blocks/:id', json, handle(async (req, res) => {
    const user = required(req);
    const blocked = req.body?.blocked !== false;
    res.json({ code: 0, ...(await store.setBlock(String(user.id), req.params.id, blocked)) });
  }));

  app.delete('/social/blocks/:id', handle(async (req, res) => {
    const user = required(req);
    res.json({ code: 0, ...(await store.setBlock(String(user.id), req.params.id, false)) });
  }));

  app.get('/social/feed', handle(async (req, res) => {
    const user = required(req);
    // shares 给旧版客户端；items 里还有收藏和评论，带 playlists=1 时还有公开歌单
    res.json({
      code: 0,
      shares: await store.feed(String(user.id), req.query),
      items: await store.timeline(String(user.id), req.query),
    });
  }));

  const idOf = (req) => String(required(req).id);

  app.post('/social/images', (req, res, next) => {
    // 先看登录再收内容，没登录的人不能拿大文件占用服务器
    try {
      store.safety.check(idOf(req));
    } catch (error) {
      return res.status(error.status || 401).json({ code: error.status || 401, msg: error.message, ...error.extra });
    }
    return (imageParser || json)(req, res, (error) => {
      if (!error) return next();
      return res.status(413).json({ code: 413, msg: '图片太大，最多 3 MB' });
    });
  }, handle(async (req, res) => {
    const user = idOf(req);
    await store.ensureProfiles([user]);
    store.safety.allow(user, 'image');
    res.json({ code: 0, image: await store.images.put(user, req.body) });
  }));

  // 地址里是猜不到的随机串。真正的图从对象存储拿，不走服务器的流量
  app.get('/social/images/:key', (req, res) => {
    res.set('Cache-Control', 'private, no-store');
    const url = store.images.link(req.params.key);
    if (!url) return res.status(404).end();
    return res.redirect(302, url);
  });

  app.post('/social/posts', json, handle(async (req, res) => {
    res.json({ code: 0, item: await community.createPost(idOf(req), req.body || {}) });
  }));

  app.delete('/social/posts/:id', handle(async (req, res) => {
    res.json({ code: 0, ...(await community.deletePost(idOf(req), req.params.id)) });
  }));

  app.get('/social/items/:id', handle(async (req, res) => {
    res.json({ code: 0, item: await community.getItem(idOf(req), req.params.id) });
  }));

  app.post('/social/items/:id/like', json, handle(async (req, res) => {
    res.json({ code: 0, ...(await community.like(idOf(req), req.params.id, req.body?.liked !== false)) });
  }));

  app.get('/social/items/:id/likes', handle(async (req, res) => {
    res.json({ code: 0, users: await community.likers(idOf(req), req.params.id, req.query) });
  }));

  app.get('/social/items/:id/replies', handle(async (req, res) => {
    res.json({ code: 0, ...(await community.listReplies(idOf(req), req.params.id, req.query)) });
  }));

  app.post('/social/items/:id/replies', json, handle(async (req, res) => {
    res.json({ code: 0, reply: await community.reply(idOf(req), req.params.id, req.body || {}) });
  }));

  app.delete('/social/replies/:id', handle(async (req, res) => {
    res.json({ code: 0, ...(await community.deleteReply(idOf(req), req.params.id)) });
  }));

  app.get('/social/notices', handle(async (req, res) => {
    res.json({ code: 0, ...(await community.listNotices(idOf(req), req.query)) });
  }));

  app.post('/social/notices/read', json, handle(async (req, res) => {
    res.json({ code: 0, ...(await community.readNotices(idOf(req), req.body?.upTo)) });
  }));

  app.post('/social/reports', json, handle(async (req, res) => {
    res.json({ code: 0, ...(await community.report(idOf(req), req.body || {})) });
  }));

  app.get('/social/discover', handle(async (req, res) => {
    res.json({ code: 0, ...(await community.discover(idOf(req))) });
  }));

  app.get('/social/listening', handle(async (req, res) => {
    const user = required(req);
    res.json({ code: 0, listening: await store.friendsListening(String(user.id)) });
  }));

  app.put('/social/listening', json, handle(async (req, res) => {
    const user = required(req);
    res.json({ code: 0, ...(await store.reportListening(String(user.id), req.body || {})) });
  }));

  app.delete('/social/listening', handle(async (req, res) => {
    const user = required(req);
    res.json({ code: 0, ...(await store.stopListening(String(user.id))) });
  }));

  app.post('/social/activities', json, handle(async (req, res) => {
    const user = required(req);
    res.json({ code: 0, ...(await store.recordActivity(String(user.id), req.body || {})) });
  }));

  app.get('/social/playlists/mine', handle(async (req, res) => {
    const user = required(req);
    res.json({ code: 0, playlists: await store.myPlaylists(String(user.id)) });
  }));

  app.put('/social/playlists/mine/:localId', playlistJson, handle(async (req, res) => {
    const user = required(req);
    const playlist = await store.publishPlaylist(String(user.id), req.params.localId, req.body || {});
    res.json({ code: 0, playlist });
  }));

  app.delete('/social/playlists/mine/:localId', handle(async (req, res) => {
    const user = required(req);
    res.json({ code: 0, ...(await store.unpublishPlaylist(String(user.id), req.params.localId)) });
  }));

  app.get('/social/playlists/:id', handle(async (req, res) => {
    publicLimit(req);
    const playlist = await store.getPlaylist(req.params.id, String(viewer(req)?.id || ''));
    res.json({ code: 0, playlist });
  }));

  app.get('/social/conversations', handle(async (req, res) => {
    const user = required(req);
    const conversations = await store.listConversations(String(user.id), req.query);
    res.json({ code: 0, conversations });
  }));

  app.get('/social/conversations/with/:peerId', handle(async (req, res) => {
    const user = required(req);
    try {
      const conversation = await store.openConversation(String(user.id), req.params.peerId);
      res.json({ code: 0, conversation });
    } catch (error) {
      if (error.status === 404) return res.json({ code: 0, conversation: null });
      throw error;
    }
  }));

  app.post('/social/conversations', json, handle(async (req, res) => {
    const user = required(req);
    const conversation = await store.openConversation(
      String(user.id),
      req.body?.peer || req.body?.to,
    );
    res.json({ code: 0, conversation });
  }));

  app.get('/social/conversations/:id/messages', handle(async (req, res) => {
    const user = required(req);
    const result = await store.listMessages(
      String(user.id),
      req.params.id,
      req.query,
    );
    res.json({ code: 0, ...result });
  }));

  app.post('/social/conversations/:id/read', json, handle(async (req, res) => {
    const user = required(req);
    res.json({
      code: 0,
      ...(await store.markRead(String(user.id), req.params.id, req.body?.seq)),
    });
  }));

  const sendMessage = handle(async (req, res) => {
    const user = required(req);
    const result = await store.sendMessage(String(user.id), req.body || {});
    const senderConversation = await store.getConversation(String(user.id), result.conversation.id);
    const peer = senderConversation.peerId;
    const recipientConversation = await store.getConversation(peer, result.conversation.id);
    hub.publish(peer, 'message', {
      message: { ...result.message, owned: false },
      conversation: recipientConversation,
      peerId: String(user.id),
    });
    hub.publish(String(user.id), 'message', {
      message: result.message,
      conversation: senderConversation,
      peerId: peer,
    });
    res.json({ code: 0, ...result });
  });
  app.post('/social/messages', json, sendMessage);
  // 歌单连着歌一起发，比普通消息大
  app.post('/social/messages/playlist', playlistJson, sendMessage);

  app.get('/social/messages/:id/playlist', handle(async (req, res) => {
    res.json({ code: 0, playlist: await store.getMessagePlaylist(idOf(req), req.params.id) });
  }));

  app.delete('/social/messages/:id', handle(async (req, res) => {
    const user = required(req);
    const result = await store.deleteMessage(String(user.id), req.params.id);
    const conversation = await store.getConversation(String(user.id), result.conversationId);
    hub.publish(conversation.peerId, 'messageDeleted', {
      messageId: result.message.id,
      conversationId: result.conversationId,
    });
    hub.publish(String(user.id), 'messageDeleted', {
      messageId: result.message.id,
      conversationId: result.conversationId,
    });
    res.json({ code: 0, message: result.message });
  }));

  app.get('/social/preferences', handle(async (req, res) => {
    const user = required(req);
    const preferences = await store.getPreferences(String(user.id));
    const frameNew = store.takeNewFrame(String(user.id));
    res.json({ code: 0, preferences, ...(frameNew && { frameNew }) });
  }));

  app.put('/social/preferences', json, handle(async (req, res) => {
    const user = required(req);
    res.json({
      code: 0,
      preferences: await store.setPreferences(String(user.id), req.body || {}),
    });
  }));

  app.get('/social/unread', handle(async (req, res) => {
    const user = required(req);
    const id = String(user.id);
    res.json({ code: 0, unread: await store.unreadTotal(id), notices: community.unreadNotices(id) });
  }));

  app.get('/social/presence', handle(async (req, res) => {
    required(req);
    const ids = String(req.query.ids || '')
      .split(',')
      .map((value) => value.trim())
      .filter(Boolean)
      .slice(0, 100);
    const now = Date.now();
    const online = {};
    for (const id of ids) {
      const seen = presence.get(id);
      online[id] = Boolean(seen && now - seen < ONLINE_WINDOW);
    }
    res.json({ code: 0, online, windowSeconds: ONLINE_WINDOW / 1000 });
  }));

  app.get('/social/events', (req, res) => {
    let user;
    try {
      user = required(req);
    } catch (error) {
      return res.status(error.status || 401).json({ code: error.status || 401, msg: error.message });
    }
    res.status(200);
    res.set({
      'Content-Type': 'text/event-stream; charset=utf-8',
      'Cache-Control': 'no-cache, no-transform',
      Connection: 'keep-alive',
      'X-Accel-Buffering': 'no',
      'X-Accel-Expires': '0',
    });
    res.flushHeaders?.();
    const connection = hub.subscribe(String(user.id), res);
    touchPresence(user.id);
    const keepAlive = setInterval(() => {
      touchPresence(user.id);
      try {
        res.write(': ping\n\n');
      } catch (error) {
        clearInterval(keepAlive);
      }
    }, 25000);
    keepAlive.unref?.();
    connection.send('ready', { userId: String(user.id) });
    res.write('retry: 3000\n\n');
    req.on('close', () => {
      clearInterval(keepAlive);
      connection.close();
    });
  });

  return { store, hub, renderShareHtml, moderation: community.moderation };
}
