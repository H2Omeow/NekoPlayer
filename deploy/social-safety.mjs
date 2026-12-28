// 社区的管理：敏感词、禁言、新账号限频、举报和处理
const DAY_MS = 24 * 3600 * 1000;
/** 注册不到这么久的算新账号。改的话下面的提示也要改。 */
const NEW_MS = 3 * DAY_MS;
/** 每分钟、每天、新账号每天最多几次。 */
const BUDGET = {
  post: [5, 50, 5],
  reply: [10, 300, 30],
  like: [60, 2000, 200],
  image: [20, 100, 15],
  sendPlaylist: [5, 30, 5],
  stranger: [10, 50, 5],
  report: [5, 30, 10],
};
/** 被这么多不同的人举报后先藏起来，等管理员看。 */
const HIDE_AFTER = 3;
const REASONS = ['spam', 'abuse', 'porn', 'illegal', 'copyright', 'other'];
const MAX_WORDS = 5000;
/** 第一次启动时的敏感词，之后在管理面板里改。 */
const DEFAULT_WORDS = {
  block: ['代开发票', '网络赌博', '博彩平台', '裸聊', '代办信用卡', '刷单兼职', '办假证'],
  review: ['加微信', '加qq群', '兼职日结'],
};

/** 比对用：全角变半角、去掉空格和符号，这样「加 微.信」也认得出。 */
export function plainText(value) {
  return String(value ?? '').normalize('NFKC').toLowerCase().replace(/[^\p{L}\p{N}]/gu, '');
}

const LINK = /(https?:\/\/|www\.)\S|[a-z0-9-]\.(com|cn|net|org|top|xyz|cc|vip|io|me|site|shop|club)(?![a-z0-9])/i;

export function createSafety({ db, now, rate, fail, text, userId, profileRow, joinedAt }) {
  db.exec(`
    CREATE TABLE IF NOT EXISTS social_settings (
      name TEXT PRIMARY KEY,
      value TEXT NOT NULL
    );
    CREATE TABLE IF NOT EXISTS mutes (
      user TEXT PRIMARY KEY,
      until INTEGER NOT NULL,
      reason TEXT NOT NULL DEFAULT '',
      created INTEGER NOT NULL
    );
    CREATE TABLE IF NOT EXISTS reports (
      seq INTEGER PRIMARY KEY AUTOINCREMENT,
      target TEXT NOT NULL,
      owner TEXT NOT NULL,
      reporter TEXT NOT NULL,
      reason TEXT NOT NULL,
      note TEXT NOT NULL DEFAULT '',
      snapshot TEXT NOT NULL DEFAULT '{}',
      created INTEGER NOT NULL,
      handled INTEGER NOT NULL DEFAULT 0,
      action TEXT NOT NULL DEFAULT '',
      UNIQUE (target, reporter)
    );
    CREATE INDEX IF NOT EXISTS reports_open ON reports(handled, created);
  `);

  // ---------- 敏感词 ----------
  const readWords = () => {
    const saved = db.prepare("SELECT value FROM social_settings WHERE name='words'").get();
    return saved ? JSON.parse(saved.value) : DEFAULT_WORDS;
  };
  let words = null;
  const load = () => {
    const raw = readWords();
    const compile = (list) => list.map(plainText).filter(Boolean);
    words = { raw, block: compile(raw.block), review: compile(raw.review) };
  };
  load();
  const setWords = (input) => {
    const list = (value) => {
      if (!Array.isArray(value)) fail(400, '敏感词格式不对');
      const clean = [...new Set(value.map((word) => String(word).trim().slice(0, 40)).filter((word) => plainText(word).length >= 2))];
      if (clean.length > MAX_WORDS) fail(400, '敏感词太多了');
      return clean;
    };
    const next = { block: list(input?.block), review: list(input?.review) };
    db.prepare("INSERT INTO social_settings(name,value) VALUES('words',?) ON CONFLICT(name) DO UPDATE SET value=excluded.value")
      .run(JSON.stringify(next));
    load();
    return words.raw;
  };

  // ---------- 禁言 ----------
  const muteOf = (user) => {
    const row = db.prepare('SELECT * FROM mutes WHERE user=?').get(user);
    return row && (!row.until || row.until > now()) ? { until: row.until, reason: row.reason, since: row.created } : null;
  };

  const isNew = (user) => {
    const joined = joinedAt(user);
    return joined > 0 && now() - joined < NEW_MS;
  };

  /**
   * 发任何文字前都要过这里：禁言的、带不许用的词的抛错；
   * 返回 true 表示有要留意的词，发得出去，但要给管理员看一眼。
   */
  const check = (user, ...values) => {
    const mute = muteOf(user);
    if (mute) {
      const error = Object.assign(new Error('你被禁言了，现在不能发内容'), { status: 403, extra: { mute } });
      throw error;
    }
    const all = values.filter(Boolean);
    const joined = plainText(all.join(' '));
    if (!joined) return false;
    if (words.block.some((word) => joined.includes(word))) fail(400, '内容里有不能发的词，请改一下');
    if (isNew(user) && all.some((value) => LINK.test(String(value).normalize('NFKC')))) fail(400, '新注册的账号前 3 天不能发网址');
    return words.review.some((word) => joined.includes(word));
  };
  const allow = (user, bucket) => {
    const [minute, day, fresh] = BUDGET[bucket];
    if (isNew(user)) rate(user, bucket, minute, fresh, '新注册的账号前 3 天每天能发的不多，明天再来');
    else rate(user, bucket, minute, day);
  };

  // ---------- 举报 ----------
  const addReport = ({ target, owner, reporter, reason, note = '', snapshot }) => {
    const { changes } = db.prepare(
      `INSERT INTO reports(target,owner,reporter,reason,note,snapshot,created) VALUES(?,?,?,?,?,?,?)
       ON CONFLICT(target,reporter) DO NOTHING`,
    ).run(target, owner, reporter, reason, note, JSON.stringify(snapshot), now());
    return changes > 0;
  };
  const openCount = (target) => db.prepare(
    "SELECT COUNT(*) AS n FROM reports WHERE target=? AND handled=0 AND reporter<>''",
  ).get(target).n;

  return {
    check,
    allow,
    muteOf,
    isNew,
    /** 返回要不要先藏起来。 */
    report(reporter, found, { reason, note } = {}) {
      if (!REASONS.includes(reason)) fail(400, '请选择举报原因');
      note = text(note, 300, '说明', { optional: true });
      if (found.owner === reporter) fail(400, '不能举报自己');
      allow(reporter, 'report');
      addReport({ target: found.target, owner: found.owner, reporter, reason, note, snapshot: found.snapshot });
      return openCount(found.target) >= HIDE_AFTER;
    },
    /** 带了要留意的词，自动记一笔。 */
    flag(found) {
      addReport({ target: found.target, owner: found.owner, reporter: '', reason: 'words', snapshot: found.snapshot });
    },
    reportsWaiting: () => db.prepare('SELECT COUNT(DISTINCT target) AS n FROM reports WHERE handled=0').get().n,
    openReports(limit = 50) {
      return db.prepare(
        'SELECT target, owner, MAX(seq) AS seq FROM reports WHERE handled=0 GROUP BY target ORDER BY COUNT(*) DESC, seq DESC LIMIT ?',
      ).all(limit).map(({ target, owner }) => {
        const rows = db.prepare('SELECT * FROM reports WHERE target=? AND handled=0 ORDER BY created DESC').all(target);
        return {
          target,
          owner: { ...profileRow(owner), mute: muteOf(owner) },
          snapshot: JSON.parse(rows.at(-1).snapshot),
          list: rows.map((row) => ({
            reason: row.reason,
            note: row.note,
            reporter: row.reporter ? profileRow(row.reporter) : null,
            createdAt: row.created,
          })),
        };
      });
    },
    /** 处理完一个目标的全部举报，返回举报过的人。 */
    close(target, action) {
      const rows = db.prepare('SELECT DISTINCT reporter FROM reports WHERE target=? AND handled=0').all(target);
      db.prepare('UPDATE reports SET handled=?, action=? WHERE target=? AND handled=0').run(now(), action, target);
      return rows.map((row) => row.reporter).filter(Boolean);
    },
    /** days 是 0 表示一直禁言。 */
    mute(user, days, reason) {
      user = userId(user);
      if (!Number.isSafeInteger(days) || days < 0 || days > 3650) fail(400, '禁言天数不对');
      reason = text(reason, 200, '原因', { optional: true });
      db.prepare(
        `INSERT INTO mutes(user,until,reason,created) VALUES(?,?,?,?)
         ON CONFLICT(user) DO UPDATE SET until=excluded.until, reason=excluded.reason, created=excluded.created`,
      ).run(user, days ? now() + days * DAY_MS : 0, reason, now());
      return muteOf(user);
    },
    unmute(user) {
      return db.prepare('DELETE FROM mutes WHERE user=?').run(userId(user)).changes > 0;
    },
    mutes() {
      return db.prepare('SELECT * FROM mutes WHERE until=0 OR until>? ORDER BY created DESC').all(now())
        .map((row) => ({ user: profileRow(row.user), until: row.until, reason: row.reason, since: row.created }));
    },
    words: () => words.raw,
    setWords,
    forget(user) {
      db.prepare('DELETE FROM reports WHERE reporter=?').run(user);
      db.prepare("UPDATE reports SET handled=?, action='gone', snapshot='{}' WHERE owner=?").run(now(), user);
      db.prepare('DELETE FROM mutes WHERE user=?').run(user);
    },
  };
}
