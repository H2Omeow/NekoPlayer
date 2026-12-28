// 社区的互动：文字动态、点赞、回复、通知中心、发现页，以及管理员对这些内容的处理。
//
// 动态里每一条都有编号，第一个字母是种类：t 文字动态，s 歌曲分享，a 收藏或评论了一首歌，p 公开歌单。
// 举报还会用到：r 回复，m 私信，c 歌曲评论，u 用户。
import { randomBytes, randomUUID } from 'node:crypto';

const DAY_MS = 24 * 3600 * 1000;
export const POST_IMAGES = 9;
const POST_LENGTH = 1000;
const REPLY_LENGTH = 500;
/** 文字动态给谁看，从宽到严。 */
const AUDIENCES = ['everyone', 'followers', 'mutual'];
/** 每人最多留这么多条通知。 */
const NOTICES_KEPT = 300;
/** 发现页看最近多少天。 */
const HOT_DAYS = 14;
const ACTIVE_DAYS = 14;

export function createCommunity(ctx) {
  const {
    db, now, transaction, fail, text, userId, parseJson, safety, images,
    ensureProfiles, knownProfile, profileRow, prefsOf, visibleTo, isBlocked, isFollowing, followCounts,
    normalizeSong, platformName, shareRow, shareVisibleTo, shareDto, activityRow, activityAlive, activityDto, playlistRow, playlistDto,
    playDto, findComment, onNotice,
  } = ctx;

  db.exec(`
    CREATE TABLE IF NOT EXISTS posts (
      seq INTEGER PRIMARY KEY AUTOINCREMENT,
      id TEXT NOT NULL UNIQUE,
      user TEXT NOT NULL,
      body TEXT NOT NULL DEFAULT '',
      images TEXT NOT NULL DEFAULT '[]',
      song TEXT,
      platform TEXT NOT NULL DEFAULT '',
      audience TEXT NOT NULL DEFAULT 'everyone',
      client_id TEXT,
      created INTEGER NOT NULL,
      hidden INTEGER NOT NULL DEFAULT 0,
      UNIQUE (user, client_id)
    );
    CREATE INDEX IF NOT EXISTS posts_user ON posts(user, created DESC);
    CREATE TABLE IF NOT EXISTS likes (
      target TEXT NOT NULL,
      user TEXT NOT NULL,
      created INTEGER NOT NULL,
      PRIMARY KEY (target, user)
    );
    CREATE INDEX IF NOT EXISTS likes_user ON likes(user);
    CREATE TABLE IF NOT EXISTS replies (
      seq INTEGER PRIMARY KEY AUTOINCREMENT,
      id TEXT NOT NULL UNIQUE,
      target TEXT NOT NULL,
      user TEXT NOT NULL,
      reply_to TEXT NOT NULL DEFAULT '',
      body TEXT NOT NULL,
      client_id TEXT,
      created INTEGER NOT NULL,
      deleted INTEGER NOT NULL DEFAULT 0,
      hidden INTEGER NOT NULL DEFAULT 0,
      UNIQUE (user, client_id)
    );
    CREATE INDEX IF NOT EXISTS replies_target ON replies(target, seq);
    CREATE TABLE IF NOT EXISTS notices (
      seq INTEGER PRIMARY KEY AUTOINCREMENT,
      user TEXT NOT NULL,
      kind TEXT NOT NULL,
      actor TEXT NOT NULL DEFAULT '',
      target TEXT NOT NULL DEFAULT '',
      ref TEXT NOT NULL DEFAULT '',
      body TEXT NOT NULL DEFAULT '',
      created INTEGER NOT NULL,
      read INTEGER NOT NULL DEFAULT 0
    );
    CREATE INDEX IF NOT EXISTS notices_user ON notices(user, seq DESC);
    CREATE INDEX IF NOT EXISTS notices_target ON notices(target);
  `);

  const short = (value, max) => [...String(value || '')].slice(0, max).join('');
  const gone = () => fail(404, '这条动态已经删除，或者看不到了');

  // ---------- 一条动态 ----------
  const postDto = (row) => ({
    type: 'post',
    id: `t${row.id}`,
    user: profileRow(row.user),
    text: row.body,
    images: images.list(parseJson(row.images, [])),
    song: row.song ? parseJson(row.song, null) : null,
    platform: row.platform,
    audience: row.audience,
    createdAt: row.created,
    // 被举报后先藏起来的，只有本人还看得见
    ...(row.hidden ? { hidden: true } : {}),
  });
  const postVisible = (row, viewer) => row.user === viewer || (!row.hidden && visibleTo(row.user, viewer, row.audience));
  const shareItem = (share) => ({ type: 'share', id: `s${share.token}`, user: share.sharer, share, createdAt: share.createdAt });
  const playlistItem = (row, viewer) => ({
    type: 'playlist', id: `p${row.id}`, user: profileRow(row.owner), playlist: playlistDto(row, viewer), createdAt: row.created,
  });

  /** 给动态加上点赞和回复的数目。 */
  const withCounts = (items, viewer) => {
    if (!items.length) return items;
    const ids = items.map((item) => item.id);
    const marks = ids.map(() => '?').join(',');
    const tally = (sql, ...args) => new Map(db.prepare(sql).all(...args, ...ids).map((row) => [row.target, row.n]));
    const likes = tally(`SELECT target, COUNT(*) AS n FROM likes WHERE target IN (${marks}) GROUP BY target`);
    const replies = tally(`SELECT target, COUNT(*) AS n FROM replies WHERE deleted=0 AND hidden=0 AND target IN (${marks}) GROUP BY target`);
    const mine = viewer ? tally(`SELECT target, 1 AS n FROM likes WHERE user=? AND target IN (${marks})`, viewer) : new Map();
    return items.map((item) => ({
      ...item,
      likes: likes.get(item.id) || 0,
      replies: replies.get(item.id) || 0,
      liked: mine.has(item.id),
      owned: !!viewer && item.user?.id === viewer,
    }));
  };

  /** 找到一条动态。viewer 看不到的（包括已经删掉的）是 null。 */
  const locate = (target, viewer) => {
    const kind = target[0];
    const id = target.slice(1);
    if (kind === 't') {
      const row = db.prepare('SELECT * FROM posts WHERE id=?').get(id);
      return row && postVisible(row, viewer) ? { owner: row.user, item: () => postDto(row), text: row.body, song: parseJson(row.song, null), images: parseJson(row.images, []) } : null;
    }
    if (kind === 's') {
      const row = shareRow(id);
      if (!row || !shareVisibleTo(row, viewer)) return null;
      const share = shareDto(row, viewer);
      // 不署名的分享（私信里发的歌也是）没有主人可以通知，不能互动
      return share.sharer ? { owner: row.owner, item: () => shareItem(share), text: row.message, song: share.song, images: [] } : null;
    }
    if (kind === 'a') {
      const row = activityRow(id);
      if (!row || !activityAlive(row)) return null;
      const scope = row.kind === 'favorite' ? 'favorites' : 'comments';
      if (!visibleTo(row.user, viewer, prefsOf(row.user)[scope])) return null;
      return { owner: row.user, item: () => activityDto(row), text: row.body, song: parseJson(row.song, null), images: [] };
    }
    if (kind === 'p') {
      const row = playlistRow(id);
      if (!row || !visibleTo(row.owner, viewer, prefsOf(row.owner).playlists)) return null;
      return { owner: row.owner, item: () => playlistItem(row, viewer), text: row.name, song: null, images: [], cover: row.cover };
    }
    return null;
  };
  const itemId = (value) => {
    const id = String(value || '');
    return /^[tsap][A-Za-z0-9_-]{1,64}$/.test(id) ? id : gone();
  };
  const need = (target, viewer) => locate(itemId(target), viewer) || gone();

  // ---------- 通知 ----------
  /** 通知里提到的那条内容，一句话说清是什么。 */
  const about = (target, viewer) => {
    if (!target) return null;
    if (target[0] === 'c') {
      const comment = findComment?.(target.slice(1));
      if (!comment || comment.deleted) return null;
      const activity = db.prepare("SELECT song FROM activities WHERE kind='comment' AND ref=?").get(comment.id);
      return { type: 'comment', text: short(comment.content, 80), song: activity ? parseJson(activity.song, null) : null, songKey: comment.song };
    }
    const found = locate(target, viewer);
    if (!found) return null;
    const [image] = images.list(found.images.slice(0, 1));
    return { type: found.item().type, text: short(found.text, 80), song: found.song, image: image?.url || found.cover || '' };
  };
  const noticeDto = (row) => ({
    id: row.seq,
    kind: row.kind,
    actor: row.actor ? profileRow(row.actor) : null,
    target: row.target,
    ref: row.ref,
    text: row.body,
    about: about(row.target, row.user),
    createdAt: row.created,
    read: !!row.read,
  });
  const unreadNotices = (user) => db.prepare('SELECT COUNT(*) AS n FROM notices WHERE user=? AND read=0').get(user).n;
  const notify = (user, { kind, actor = '', target = '', ref = '', body = '' }) => {
    if (user === actor || (actor && isBlocked(db, user, actor))) return;
    if (kind === 'like' || kind === 'follow' || kind === 'commentLike') {
      // 点了又取消再点，一天只说一次
      const old = db.prepare('SELECT * FROM notices WHERE user=? AND kind=? AND actor=? AND target=?').get(user, kind, actor, target);
      if (old && (!old.read || now() - old.created < DAY_MS)) return;
      if (old) db.prepare('DELETE FROM notices WHERE seq=?').run(old.seq);
    }
    const { lastInsertRowid } = db.prepare('INSERT INTO notices(user,kind,actor,target,ref,body,created) VALUES(?,?,?,?,?,?,?)')
      .run(user, kind, actor, target, ref, short(body, 200), now());
    db.prepare('DELETE FROM notices WHERE user=? AND seq NOT IN (SELECT seq FROM notices WHERE user=? ORDER BY seq DESC LIMIT ?)')
      .run(user, user, NOTICES_KEPT);
    onNotice?.(user, noticeDto(db.prepare('SELECT * FROM notices WHERE seq=?').get(lastInsertRowid)), unreadNotices(user));
  };

  // ---------- 回复 ----------
  const replyRow = (id) => db.prepare('SELECT * FROM replies WHERE id=?').get(String(id));
  const replyDto = (row, viewer) => {
    const parent = row.reply_to ? replyRow(row.reply_to) : null;
    return {
      id: row.id,
      target: row.target,
      user: profileRow(row.user),
      text: row.body,
      replyTo: parent ? { id: parent.id, user: profileRow(parent.user), text: parent.deleted || parent.hidden ? '' : short(parent.body, 80) } : null,
      createdAt: row.created,
      owned: row.user === viewer,
      ...(row.hidden ? { hidden: true } : {}),
    };
  };
  const dropTarget = (target) => {
    db.prepare('DELETE FROM likes WHERE target=?').run(target);
    db.prepare("UPDATE replies SET deleted=1, body='' WHERE target=?").run(target);
    db.prepare('DELETE FROM notices WHERE target=?').run(target);
  };
  const removePost = (row) => {
    db.prepare('DELETE FROM posts WHERE id=?').run(row.id);
    dropTarget(`t${row.id}`);
    images.drop(parseJson(row.images, []));
  };

  // ---------- 举报的内容 ----------
  /** 举报用：找到内容和它的主人，留一份当时的样子。 */
  const evidence = (value, viewer) => {
    const target = String(value || '');
    const id = target.slice(1);
    const make = (owner, snapshot) => ({ target, owner, snapshot });
    if (/^[tsap]/.test(target)) {
      const found = need(target, viewer);
      const { type } = found.item();
      return make(found.owner, { type, text: found.text, images: found.images, song: found.song });
    }
    if (target[0] === 'r') {
      const row = replyRow(id);
      if (!row || row.deleted || !locate(row.target, viewer)) fail(404, '这条回复已经删除了');
      return make(row.user, { type: 'reply', text: row.body, on: row.target });
    }
    if (target[0] === 'm') {
      const row = db.prepare('SELECT m.*, c.a, c.b FROM messages m JOIN conversations c ON c.id=m.conversation WHERE m.id=?').get(id);
      if (!row || row.deleted || ![row.a, row.b].includes(viewer)) fail(404, '消息不存在');
      const extra = parseJson(row.attachment, null);
      return make(row.sender, { type: 'message', text: row.body, song: parseJson(row.song, null), images: extra?.images || [] });
    }
    if (target[0] === 'c') {
      const comment = findComment?.(id);
      if (!comment || comment.deleted) fail(404, '评论不存在');
      return make(String(comment.author), { type: 'comment', text: comment.content, songKey: comment.song });
    }
    if (target[0] === 'u') {
      if (!knownProfile(userId(id))) fail(404, '用户不存在');
      const { nickname, avatar, bio } = profileRow(id);
      return make(id, { type: 'user', text: [nickname, bio].filter(Boolean).join('\n'), avatar });
    }
    return fail(400, '举报的内容不对');
  };
  const setHidden = (target, hidden) => {
    if (target[0] === 't') return db.prepare('UPDATE posts SET hidden=? WHERE id=?').run(hidden, target.slice(1)).changes > 0;
    if (target[0] === 'r') return db.prepare('UPDATE replies SET hidden=? WHERE id=?').run(hidden, target.slice(1)).changes > 0;
    return false;
  };
  /** 管理员删内容。用户资料不在这里，只能禁言。 */
  const removeContent = (target) => {
    const id = target.slice(1);
    if (target[0] === 't') {
      const row = db.prepare('SELECT * FROM posts WHERE id=?').get(id);
      if (row) removePost(row);
    } else if (target[0] === 'r') db.prepare("UPDATE replies SET deleted=1, body='' WHERE id=?").run(id);
    else if (target[0] === 's') db.prepare('UPDATE shares SET revoked=1 WHERE token=?').run(id);
    else if (target[0] === 'a') db.prepare('DELETE FROM activities WHERE seq=?').run(Number(id));
    else if (target[0] === 'p') db.prepare('DELETE FROM playlists WHERE id=?').run(id);
    else if (target[0] === 'm') ctx.eraseMessage(id);
    else if (target[0] === 'c') ctx.removeComment?.(id);
    if (/^[sap]/.test(target)) dropTarget(target);
  };

  const pageOf = (value, fallback, max) => Math.max(1, Math.min(max, Math.trunc(Number(value)) || fallback));

  return {
    withCounts,
    notify,
    unreadNotices,
    dropTarget,
    /** 某些人发的文字动态里 viewer 能看的，新的在前。 */
    postsOf(users, viewer, { limit = 30, before = 0 } = {}) {
      if (!users.length) return [];
      const page = db.prepare(
        `SELECT * FROM posts WHERE user IN (${users.map(() => '?').join(',')}) AND (?=0 OR created<?)
         ORDER BY created DESC, seq DESC LIMIT ? OFFSET ?`,
      );
      // 看不到的不占名额，不然这一页会缺，翻页时还会跳过后面看得到的
      const found = [];
      // 和这一页最后一条同一时刻的也要，见 timeline
      const full = () => found.length > limit && found.at(-1).created < found[limit - 1].created;
      for (let offset = 0; !full(); offset += limit) {
        const rows = page.all(...users, before, before, limit, offset);
        found.push(...rows.filter((row) => postVisible(row, viewer)));
        if (rows.length < limit) break;
      }
      return found.filter((row, at) => at < limit || row.created === found[limit - 1].created).map(postDto);
    },
    async createPost(user, { text: body, images: keys, song, platform, audience = 'everyone', clientId } = {}) {
      user = userId(user);
      const content = text(body, POST_LENGTH, '内容', { optional: true });
      if (!AUDIENCES.includes(audience)) fail(400, '无效的公开范围');
      const track = song ? normalizeSong(song) : null;
      if (track?.source === 'local') fail(400, '本机的歌别人放不了，换一首吧');
      if (!content && !track && !(Array.isArray(keys) && keys.length)) fail(400, '写点什么再发吧');
      clientId = text(clientId, 80, 'clientId', { optional: true, multiline: false }) || null;
      const sent = clientId && db.prepare('SELECT * FROM posts WHERE user=? AND client_id=?').get(user, clientId);
      if (sent) return withCounts([postDto(sent)], user)[0];
      const flagged = safety.check(user, content);
      await ensureProfiles([user]);
      const row = transaction(() => {
        safety.allow(user, 'post');
        const used = images.claim(user, keys, POST_IMAGES);
        const id = randomBytes(12).toString('base64url');
        db.prepare('INSERT INTO posts(id,user,body,images,song,platform,audience,client_id,created) VALUES(?,?,?,?,?,?,?,?,?)')
          .run(id, user, content, JSON.stringify(used), track ? JSON.stringify(track) : null, track ? platformName(platform) : '', audience, clientId, now());
        if (flagged) safety.flag(evidence(`t${id}`, user));
        return db.prepare('SELECT * FROM posts WHERE id=?').get(id);
      });
      return withCounts([postDto(row)], user)[0];
    },
    async deletePost(user, id) {
      const row = db.prepare('SELECT * FROM posts WHERE id=?').get(String(id || '').replace(/^t/, ''));
      if (!row) gone();
      if (row.user !== user) fail(403, '只能删除自己的动态');
      transaction(() => removePost(row));
      return { removed: true };
    },
    async getItem(viewer, target) {
      const found = need(target, viewer);
      await ensureProfiles([found.owner]);
      return withCounts([found.item()], viewer)[0];
    },
    async like(user, target, liked) {
      user = userId(user);
      const found = need(target, user);
      const had = !!db.prepare('SELECT 1 FROM likes WHERE target=? AND user=?').get(target, user);
      if (liked !== had) {
        transaction(() => {
          safety.allow(user, 'like');
          if (liked) db.prepare('INSERT INTO likes(target,user,created) VALUES(?,?,?)').run(target, user, now());
          else db.prepare('DELETE FROM likes WHERE target=? AND user=?').run(target, user);
        });
        if (liked) {
          await ensureProfiles([user]);
          notify(found.owner, { kind: 'like', actor: user, target });
        }
      }
      const [{ likes, replies }] = withCounts([{ id: target }], user);
      return { liked, likes, replies };
    },
    async likers(viewer, target, { limit } = {}) {
      need(target, viewer);
      const ids = db.prepare('SELECT user FROM likes WHERE target=? ORDER BY created DESC LIMIT ?')
        .all(target, pageOf(limit, 50, 100)).map((row) => row.user);
      await ensureProfiles(ids);
      return ids.filter((id) => !viewer || !isBlocked(db, id, viewer)).map(profileRow);
    },
    /** 回复按时间从早到晚；after 是上一页最后一条的 cursor。 */
    async listReplies(viewer, target, { after = 0, limit } = {}) {
      need(target, viewer);
      limit = pageOf(limit, 30, 50);
      const rows = db.prepare(
        `SELECT * FROM replies r WHERE target=? AND seq>? AND deleted=0 AND (hidden=0 OR user=?)
           AND NOT EXISTS (SELECT 1 FROM blocks WHERE (blocker=? AND blocked=r.user) OR (blocker=r.user AND blocked=?))
         ORDER BY seq LIMIT ?`,
      ).all(target, Math.trunc(Number(after)) || 0, viewer, viewer, viewer, limit + 1);
      const page = rows.slice(0, limit);
      await ensureProfiles(page.map((row) => row.user));
      return { replies: page.map((row) => replyDto(row, viewer)), cursor: page.at(-1)?.seq || 0, more: rows.length > limit };
    },
    async reply(user, target, { text: body, replyTo, clientId } = {}) {
      user = userId(user);
      const found = need(target, user);
      const content = text(body, REPLY_LENGTH, '回复');
      clientId = text(clientId, 80, 'clientId', { optional: true, multiline: false }) || null;
      const sent = clientId && db.prepare('SELECT * FROM replies WHERE user=? AND client_id=?').get(user, clientId);
      if (sent) return replyDto(sent, user);
      const parent = replyTo ? replyRow(replyTo) : null;
      if (replyTo && (!parent || parent.target !== target || parent.deleted || parent.hidden)) fail(404, '这条回复已经删除了');
      if (parent && isBlocked(db, user, parent.user)) fail(403, '无法回复该用户');
      const flagged = safety.check(user, content);
      await ensureProfiles([user]);
      const id = randomUUID();
      transaction(() => {
        safety.allow(user, 'reply');
        db.prepare('INSERT INTO replies(id,target,user,reply_to,body,client_id,created) VALUES(?,?,?,?,?,?,?)')
          .run(id, target, user, parent?.id || '', content, clientId, now());
        if (flagged) safety.flag(evidence(`r${id}`, user));
      });
      // 回复的就是主人时只通知一次；被回复的人现在看不到这条动态的话也不通知
      if (parent && parent.user !== found.owner && locate(target, parent.user)) {
        notify(parent.user, { kind: 'reply', actor: user, target, ref: id, body: content });
      }
      notify(found.owner, { kind: 'reply', actor: user, target, ref: id, body: content });
      return replyDto(replyRow(id), user);
    },
    async deleteReply(user, id) {
      const row = replyRow(id);
      if (!row || row.deleted) fail(404, '这条回复已经删除了');
      // 动态的主人也能删别人在下面的回复
      if (row.user !== user && locate(row.target, user)?.owner !== user) fail(403, '只能删除自己的回复');
      db.prepare("UPDATE replies SET deleted=1, body='' WHERE id=?").run(row.id);
      db.prepare('DELETE FROM notices WHERE ref=?').run(row.id);
      return { removed: true };
    },
    async listNotices(user, { before = 0, limit } = {}) {
      user = userId(user);
      limit = pageOf(limit, 30, 50);
      before = Math.trunc(Number(before)) || 0;
      const rows = db.prepare('SELECT * FROM notices WHERE user=? AND (?=0 OR seq<?) ORDER BY seq DESC LIMIT ?')
        .all(user, before, before, limit + 1);
      const page = rows.slice(0, limit);
      await ensureProfiles(page.map((row) => row.actor).filter(Boolean));
      return { notices: page.map(noticeDto), more: rows.length > limit, unread: unreadNotices(user) };
    },
    /** 看过到 upTo 为止的。 */
    async readNotices(user, upTo) {
      const last = Math.trunc(Number(upTo)) || 0;
      db.prepare('UPDATE notices SET read=1 WHERE user=? AND read=0 AND seq<=?').run(userId(user), last);
      return { unread: unreadNotices(user) };
    },
    async report(user, { target, reason, note } = {}) {
      user = userId(user);
      const found = evidence(target, user);
      await ensureProfiles([found.owner, user]);
      const hide = transaction(() => safety.report(user, found, { reason, note }));
      if (hide) setHidden(found.target, 1);
      return { reported: true };
    },
    /** 发现页：大家最近在听的歌、热门歌单、最近活跃的人。 */
    async discover(user) {
      user = userId(user);
      const songs = db.prepare(
        `SELECT song, platform, COUNT(*) AS listeners, SUM(count) AS plays, MAX(last) AS last FROM plays
         WHERE last>? AND user NOT IN (SELECT user FROM social_prefs WHERE history='none')
           AND COALESCE(json_extract(song,'$.source'),'')<>'local'
         GROUP BY song_key ORDER BY listeners DESC, plays DESC, last DESC LIMIT 20`,
      ).all(now() - HOT_DAYS * DAY_MS).map((row) => ({
        song: parseJson(row.song, null), platform: row.platform, listeners: row.listeners, plays: row.plays,
      }));

      const playlists = db.prepare(
        `SELECT p.id,p.owner,p.local_id,p.name,p.description,p.cover,p.count,p.created,p.updated,
           (SELECT COUNT(*) FROM likes WHERE target='p'||p.id) AS likes
         FROM playlists p WHERE p.count>0 AND p.owner<>? ORDER BY likes DESC, p.updated DESC LIMIT 200`,
      ).all(user).filter((row) => visibleTo(row.owner, user, prefsOf(row.owner).playlists)).slice(0, 20);

      const since = now() - ACTIVE_DAYS * DAY_MS;
      const active = db.prepare(
        `SELECT user, MAX(at) AS at FROM (
           SELECT user, created AS at FROM posts WHERE created>? UNION ALL
           SELECT owner, created FROM shares WHERE created>? UNION ALL
           SELECT user, created FROM replies WHERE created>? UNION ALL
           SELECT user, updated FROM listening WHERE updated>?
         ) WHERE user<>?
           AND user NOT IN (SELECT user FROM social_prefs WHERE discoverable=0)
           AND user NOT IN (SELECT followee FROM follows WHERE follower=?)
           AND NOT EXISTS (SELECT 1 FROM blocks WHERE (blocker=? AND blocked=user) OR (blocker=user AND blocked=?))
         GROUP BY user ORDER BY at DESC LIMIT 40`,
      ).all(since, since, since, since, user, user, user, user).map((row) => row.user).filter((id) => !safety.muteOf(id));
      await ensureProfiles([...active, ...playlists.map((row) => row.owner)]);
      const people = active.filter(knownProfile).slice(0, 20).map((id) => {
        const last = visibleTo(id, user, prefsOf(id).history)
          ? db.prepare('SELECT * FROM plays WHERE user=? ORDER BY last DESC LIMIT 1').get(id)
          : null;
        return { ...profileRow(id), ...followCounts(id), isFollowing: false, followsYou: isFollowing(id, user), recent: last ? playDto(last).song : null };
      });
      return {
        songs,
        playlists: withCounts(playlists.map((row) => playlistItem(row, user)), user)
          .map(({ playlist, likes, liked, replies }) => ({ ...playlist, likes, liked, replies })),
        people,
      };
    },

    /** 管理面板用的。 */
    moderation: {
      waiting: () => safety.reportsWaiting(),
      /** 图片的临时地址，没有这张图时是空的。 */
      image: (key) => images.link(key),
      muteOf: (user) => safety.muteOf(user),
      reports() {
        return safety.openReports().map((entry) => ({
          ...entry,
          images: images.list(entry.snapshot.images || []),
          hidden: !!(entry.target[0] === 't' && db.prepare('SELECT hidden FROM posts WHERE id=?').get(entry.target.slice(1))?.hidden)
            || !!(entry.target[0] === 'r' && replyRow(entry.target.slice(1))?.hidden),
        }));
      },
      /** 处理一个被举报的内容。remove 是删掉，否则放回来。muteDays 有值时同时禁言。 */
      handle(target, { remove = false, muteDays = null, reason = '' } = {}) {
        target = String(target || '');
        const owner = db.prepare('SELECT owner, snapshot FROM reports WHERE target=? ORDER BY seq DESC').get(target);
        if (!owner) fail(404, '没有这个举报');
        reason = text(reason, 200, '原因', { optional: true });
        const excerpt = short(parseJson(owner.snapshot, {}).text, 60);
        const reporters = transaction(() => {
          if (remove) removeContent(target);
          else setHidden(target, 0);
          if (muteDays !== null) safety.mute(owner.owner, muteDays, reason);
          return safety.close(target, [remove ? 'remove' : 'keep', muteDays !== null && 'mute'].filter(Boolean).join('+'));
        });
        if (remove) notify(owner.owner, { kind: 'removed', body: [excerpt && `「${excerpt}」`, reason].filter(Boolean).join('\n') });
        if (muteDays !== null) notify(owner.owner, { kind: 'muted', ref: String(safety.muteOf(owner.owner)?.until || 0), body: reason });
        if (remove || muteDays !== null) for (const user of reporters) notify(user, { kind: 'reportDone', body: excerpt });
        return { waiting: safety.reportsWaiting(), reporters: reporters.length };
      },
      /** 不等举报，直接删一条。 */
      remove(target, reason = '') {
        const found = db.prepare(target[0] === 'r' ? 'SELECT user, body FROM replies WHERE id=? AND deleted=0' : 'SELECT user, body FROM posts WHERE id=?').get(String(target).slice(1));
        if (!found) fail(404, '已经删掉了');
        reason = text(reason, 200, '原因', { optional: true });
        transaction(() => {
          removeContent(target);
          safety.close(target, 'remove');
        });
        notify(found.user, { kind: 'removed', body: [found.body && `「${short(found.body, 60)}」`, reason].filter(Boolean).join('\n') });
        return { removed: true };
      },
      /** 最近发的动态和回复，新的在前。 */
      recent({ user = '', offset = 0, limit = 50 } = {}) {
        const rows = db.prepare(
          `SELECT * FROM (
             SELECT 't'||id AS target, user, body, images, song, created, hidden FROM posts UNION ALL
             SELECT 'r'||id, user, body, '[]', NULL, created, hidden FROM replies WHERE deleted=0
           ) WHERE (?='' OR user=?) ORDER BY created DESC LIMIT ? OFFSET ?`,
        ).all(user, user, limit + 1, offset);
        return {
          more: rows.length > limit,
          rows: rows.slice(0, limit).map((row) => ({
            target: row.target, user: profileRow(row.user), text: row.body, images: images.list(parseJson(row.images, [])),
            song: parseJson(row.song, null), createdAt: row.created, hidden: !!row.hidden,
          })),
        };
      },
      mutes: safety.mutes,
      mute(user, days, reason) {
        const mute = safety.mute(user, days, reason);
        notify(user, { kind: 'muted', ref: String(mute.until), body: mute.reason });
        return mute;
      },
      unmute(user) {
        const changed = safety.unmute(user);
        if (changed) notify(user, { kind: 'unmuted' });
        return changed;
      },
      words: safety.words,
      setWords: safety.setWords,
    },

    /** 账号注销后清掉这个人的互动。 */
    forget(user) {
      for (const { id } of db.prepare('SELECT id FROM posts WHERE user=?').all(user)) dropTarget(`t${id}`);
      db.prepare('DELETE FROM posts WHERE user=?').run(user);
      db.prepare('DELETE FROM likes WHERE user=?').run(user);
      db.prepare("UPDATE replies SET deleted=1, body='' WHERE user=?").run(user);
      db.prepare('DELETE FROM notices WHERE user=? OR actor=?').run(user, user);
      images.dropUser(user);
      safety.forget(user);
    },
  };
}
