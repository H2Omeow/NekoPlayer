// B 站视频的歌词修正：谁修正过，别人播放同一个视频时就直接用。
//
// 一个视频（分 P 分开算）留最近 20 个版本，最新的生效；撤回自己的修正会退回上一个版本。
// 只同步到自己账号的歌词另放一张表，走 /social/lyrics/mine，只有本人读得到。
// 挂在 /social/ 下面，沿用 nginx 里「不缓存、转到本站服务」的那条规则。
import { DatabaseSync } from 'node:sqlite';
import { chmodSync, mkdirSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { t as translateMessage, resolveLocale } from './server-i18n.mjs';

const MAX_BYTES = 80 * 1024;
const MAX_LINES = 1000;
const KEEP_VERSIONS = 20;
const WRITES_PER_HOUR = 60;
const MAX_MINE = 1000;
const MB = 1024 * 1024;
const MAX_USER_BYTES = 20 * MB;
const CONTROL = /[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f]/;
const TIMED = /^\[(?:\d{1,3}:\d{2}(?:[.:]\d{1,3})?|\d{1,9},\d{1,9})\]/;

const fail = (status, message) => { throw Object.assign(new Error(message), { status }); };

/** 所有人的歌词加起来最多占多少，环境变量 LYRICS_MAX_MB 可以改。 */
const totalLimit = () => (Number(process.env.LYRICS_MAX_MB) > 0 ? Number(process.env.LYRICS_MAX_MB) : 200) * MB;

const videoKey = (value) => {
  const match = /^(BV[0-9A-Za-z]{10})(?:_p(\d{1,4}))?$/.exec(typeof value === 'string' ? value : '');
  if (!match) fail(400, '无效的视频编号');
  const page = Number(match[2] || 1);
  return page > 1 ? `${match[1]}_p${page}` : match[1];
};

const timedText = (value, optional) => {
  if (optional && (value == null || value === '')) return '';
  if (typeof value !== 'string' || Buffer.byteLength(value) > MAX_BYTES) fail(400, '歌词太长');
  const clean = value.replace(/\r\n?/g, '\n').trim();
  if (CONTROL.test(clean)) fail(400, '歌词里有无效字符');
  const lines = clean.split('\n').map((line) => line.trim()).filter(Boolean);
  if (lines.length > MAX_LINES) fail(400, '歌词太长');
  if (lines.some((line) => !TIMED.test(line))) fail(400, '每行歌词都要有时间');
  if (!optional && !lines.length) fail(400, '歌词不能为空');
  return lines.join('\n');
};

const identity = (user) => {
  if (!user?.id || typeof user.id === 'object') fail(401, '请先登录本站账号');
  return { id: String(user.id), name: String(user.username || '用户').slice(0, 80) };
};

export function createLyricStore(filename, { now = () => Date.now(), maxBytes = totalLimit(), maxUserBytes = MAX_USER_BYTES } = {}) {
  if (filename !== ':memory:') mkdirSync(dirname(filename), { recursive: true, mode: 0o700 });
  const db = new DatabaseSync(filename);
  if (filename !== ':memory:') chmodSync(filename, 0o600);
  db.exec('PRAGMA journal_mode=WAL; PRAGMA busy_timeout=5000;');
  db.exec(`
    CREATE TABLE IF NOT EXISTS lyrics (
      version INTEGER PRIMARY KEY AUTOINCREMENT,
      video TEXT NOT NULL,
      author TEXT NOT NULL,
      name TEXT NOT NULL,
      lyric TEXT NOT NULL,
      translation TEXT NOT NULL,
      created INTEGER NOT NULL
    );
    CREATE INDEX IF NOT EXISTS lyric_video ON lyrics(video, version DESC);
    CREATE INDEX IF NOT EXISTS lyric_author ON lyrics(author);
    CREATE TABLE IF NOT EXISTS my_lyrics (
      user TEXT NOT NULL,
      video TEXT NOT NULL,
      lyric TEXT NOT NULL,
      translation TEXT NOT NULL,
      updated INTEGER NOT NULL,
      PRIMARY KEY(user, video)
    );
    CREATE TABLE IF NOT EXISTS lyric_writes (user TEXT NOT NULL, created INTEGER NOT NULL);
    CREATE INDEX IF NOT EXISTS lyric_write_user ON lyric_writes(user, created);
  `);
  const latest = (video) => db.prepare('SELECT * FROM lyrics WHERE video=? ORDER BY version DESC LIMIT 1').get(video);
  const dto = (row, uid) => row ? {
    video: row.video, version: row.version, lyric: row.lyric, translation: row.translation,
    userName: row.name, updatedAt: row.created, owned: !!uid && row.author === uid,
  } : null;
  const mineOf = (key, uid) => {
    const row = uid ? db.prepare('SELECT * FROM my_lyrics WHERE user=? AND video=?').get(uid, key) : null;
    return row ? { video: row.video, lyric: row.lyric, translation: row.translation, updatedAt: row.updated } : null;
  };
  const dropMine = (key, uid) => db.prepare('DELETE FROM my_lyrics WHERE user=? AND video=?').run(uid, key);
  const transaction = (action) => {
    db.exec('BEGIN IMMEDIATE');
    try { const result = action(); db.exec('COMMIT'); return result; }
    catch (error) { db.exec('ROLLBACK'); throw error; }
  };
  const throttle = (uid) => {
    const cutoff = now() - 3600 * 1000;
    db.prepare('DELETE FROM lyric_writes WHERE created<?').run(cutoff);
    const used = db.prepare('SELECT COUNT(*) AS n FROM lyric_writes WHERE user=?').get(uid).n;
    if (used >= WRITES_PER_HOUR) fail(429, '操作过于频繁，请稍后再试');
    db.prepare('INSERT INTO lyric_writes VALUES(?,?)').run(uid, now());
  };
  const bytes = Buffer.byteLength;
  const SIZE = 'COALESCE(SUM(octet_length(lyric) + octet_length(translation)), 0) AS n';
  const pragma = (name) => Object.values(db.prepare(`PRAGMA ${name}`).get())[0];
  // 删掉的歌词会空出页来再用，不算占用
  const used = () => (pragma('page_count') - pragma('freelist_count')) * pragma('page_size');
  let warned = 0;
  /** 满了就不收新的，已经存着的照常能看，也不删任何人的。 */
  const checkTotal = (adding) => {
    if (used() + adding <= maxBytes) return;
    if (now() - warned > 3600 * 1000) {
      warned = now();
      console.error(`[歌词] 占用到了上限 ${Math.round(maxBytes / MB)} MB，新的歌词存不进去。要放宽就改 LYRICS_MAX_MB`);
    }
    fail(409, '服务器上存歌词的地方满了，暂时不能保存');
  };
  return {
    get(video, user) { return dto(latest(videoKey(video)), user?.id ? String(user.id) : ''); },
    save({ video, lyric, translation } = {}, user) {
      const auth = identity(user);
      const key = videoKey(video);
      const main = timedText(lyric, false);
      const extra = timedText(translation, true);
      return transaction(() => {
        throttle(auth.id);
        // 改成共享以后，账号里那份旧的不能再挡在前面
        dropMine(key, auth.id);
        const current = latest(key);
        // 内容一样就不占一个版本
        if (current && current.lyric === main && current.translation === extra) return dto(current, auth.id);
        const adding = bytes(main) + bytes(extra);
        const own = db.prepare(`SELECT ${SIZE} FROM lyrics WHERE author=?`).get(auth.id).n;
        if (own + adding > maxUserBytes) fail(409, '你共享的歌词已经满了');
        checkTotal(adding);
        db.prepare('INSERT INTO lyrics(video,author,name,lyric,translation,created) VALUES(?,?,?,?,?,?)')
          .run(key, auth.id, auth.name, main, extra, now());
        db.prepare(`DELETE FROM lyrics WHERE video=? AND version NOT IN
          (SELECT version FROM lyrics WHERE video=? ORDER BY version DESC LIMIT ?)`).run(key, key, KEEP_VERSIONS);
        return dto(latest(key), auth.id);
      });
    },
    /** 撤回自己最新的修正，返回退回到的版本。 */
    withdraw(video, user) {
      const auth = identity(user);
      const key = videoKey(video);
      return transaction(() => {
        throttle(auth.id);
        const current = latest(key);
        if (!current) fail(404, '这个视频没有修正过的歌词');
        if (current.author !== auth.id) fail(403, '只能撤回自己的修正');
        db.prepare('DELETE FROM lyrics WHERE version=?').run(current.version);
        return dto(latest(key), auth.id);
      });
    },
    /** 只给自己看的那份，没有就是 null。 */
    mine(video, user) { return mineOf(videoKey(video), user?.id ? String(user.id) : ''); },
    saveMine({ video, lyric, translation } = {}, user) {
      const auth = identity(user);
      const key = videoKey(video);
      const main = timedText(lyric, false);
      const extra = timedText(translation, true);
      return transaction(() => {
        throttle(auth.id);
        const count = db.prepare('SELECT COUNT(*) AS n FROM my_lyrics WHERE user=? AND video<>?').get(auth.id, key).n;
        const adding = bytes(main) + bytes(extra);
        const own = db.prepare(`SELECT ${SIZE} FROM my_lyrics WHERE user=? AND video<>?`).get(auth.id, key).n;
        if (count >= MAX_MINE || own + adding > maxUserBytes) fail(409, '账号里同步的歌词已经满了');
        checkTotal(adding);
        db.prepare(`INSERT INTO my_lyrics(user,video,lyric,translation,updated) VALUES(?,?,?,?,?)
          ON CONFLICT(user,video) DO UPDATE SET lyric=excluded.lyric, translation=excluded.translation, updated=excluded.updated`)
          .run(auth.id, key, main, extra, now());
        return mineOf(key, auth.id);
      });
    },
    removeMine(video, user) {
      const auth = identity(user);
      const key = videoKey(video);
      return transaction(() => { throttle(auth.id); dropMine(key, auth.id); return null; });
    },
    /** 账号注销后清掉这个人的歌词；共享过的退回到别人改的上一版。 */
    forget(user) {
      const id = String(user);
      transaction(() => {
        db.prepare('DELETE FROM lyrics WHERE author=?').run(id);
        db.prepare('DELETE FROM my_lyrics WHERE user=?').run(id);
      });
    },
    close() { db.close(); },
  };
}

/** [jsonParser] 要放得下最大的歌词，例如 `express.json({ limit: '256kb' })`。 */
export function installSharedLyrics(app, { dataRoot, resolveUser, jsonParser }) {
  const store = createLyricStore(join(dataRoot, 'lyrics', 'lyrics.sqlite'));
  const bearer = (req) => /^Bearer\s+\S+$/i.test(req.get('Authorization') || '');
  // 只认客户端带的令牌：网页会话不能用来写，防止跨站请求
  const user = (req) => (bearer(req) ? resolveUser({ headers: req.headers })?.user : null);
  const handle = (action) => (req, res) => {
    res.set('Cache-Control', 'no-store');
    res.set('X-Accel-Expires', '0');
    try {
      res.json({ code: 0, ...action(req) });
    } catch (error) {
      const status = error.status || 500;
      if (status >= 500) console.error('[歌词]', error);
      const message = status >= 500 ? '歌词服务暂时不可用' : error.message;
      res.status(status).json({ code: status, msg: translateMessage(resolveLocale(req), message) });
    }
  };
  app.get('/social/lyrics', handle((req) => {
    const who = user(req);
    return { lyric: store.get(req.query.video, who), mine: store.mine(req.query.video, who) };
  }));
  app.put('/social/lyrics', jsonParser, handle((req) => ({ lyric: store.save(req.body || {}, user(req)) })));
  app.delete('/social/lyrics', handle((req) => ({ lyric: store.withdraw(req.query.video, user(req)) })));
  app.put('/social/lyrics/mine', jsonParser, handle((req) => ({ mine: store.saveMine(req.body || {}, user(req)) })));
  app.delete('/social/lyrics/mine', handle((req) => ({ mine: store.removeMine(req.query.video, user(req)) })));
  return store;
}
