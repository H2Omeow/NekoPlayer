// 社区里的图片（动态配图、私信图片）。文件放在对象存储，这里只记谁传的、多大、用在哪。
import { randomBytes, randomUUID } from 'node:crypto';

export const MAX_IMAGE = 3 * 1024 * 1024;
const MIN_SIDE = 16;
const MAX_SIDE = 4096;
/** 传上来一直没发出去的，过这么久就删。 */
const UNUSED_MS = 24 * 3600 * 1000;
const KEY = /^[A-Za-z0-9_-]{24}$/;

const bad = (status, message) => Object.assign(new Error(message), { status });

/**
 * 只留下画面本身：拍摄地点、设备、内嵌的缩略图和附在后面的内容都去掉。
 * 结构不对的直接拒绝，不原样存下来。
 */
function cleanJpeg(bytes) {
  const parts = [bytes.subarray(0, 2)];
  let at = 2;
  let size = null;
  while (at < bytes.length) {
    if (bytes[at] !== 0xff) return null;
    while (bytes[at + 1] === 0xff) at += 1;
    const marker = bytes[at + 1];
    if (marker === 0xd9) {
      parts.push(Buffer.from([0xff, 0xd9]));
      return size && { ...size, bytes: Buffer.concat(parts) };
    }
    if (at + 4 > bytes.length) return null;
    const length = bytes.readUInt16BE(at + 2);
    const end = at + 2 + length;
    if (length < 2 || end > bytes.length) return null;
    // APP2 是色彩配置，APP14 决定颜色怎么解，其余的 APP 段和注释都不要
    const drop = (marker >= 0xe1 && marker <= 0xef && marker !== 0xe2 && marker !== 0xee) || marker === 0xfe;
    if (!drop) parts.push(bytes.subarray(at, end));
    if (marker >= 0xc0 && marker <= 0xcf && ![0xc4, 0xc8, 0xcc].includes(marker)) {
      if (length < 7) return null;
      size = { height: bytes.readUInt16BE(at + 5), width: bytes.readUInt16BE(at + 7) };
    }
    at = end;
    if (marker !== 0xda) continue;
    // 压缩数据里 FF 后面只会是 00 或 D0–D7，遇到别的就是下一段
    const from = at;
    while (at + 1 < bytes.length && !(bytes[at] === 0xff && bytes[at + 1] !== 0 && !(bytes[at + 1] >= 0xd0 && bytes[at + 1] <= 0xd7))) at += 1;
    if (at + 1 >= bytes.length) return null;
    parts.push(bytes.subarray(from, at));
  }
  return null;
}

const PNG_HEAD = Buffer.from('\x89PNG\r\n\x1a\n', 'latin1');
const PNG_KEEP = new Set(['IHDR', 'PLTE', 'IDAT', 'IEND', 'tRNS', 'gAMA', 'cHRM', 'sRGB', 'iCCP', 'sBIT', 'bKGD']);

function cleanPng(bytes) {
  const parts = [PNG_HEAD];
  let at = PNG_HEAD.length;
  let size = null;
  while (at + 12 <= bytes.length) {
    const length = bytes.readUInt32BE(at);
    const type = bytes.toString('latin1', at + 4, at + 8);
    const end = at + 12 + length;
    if (end > bytes.length || (!size && type !== 'IHDR')) return null;
    if (type === 'IHDR') {
      if (length !== 13 || size) return null;
      size = { width: bytes.readUInt32BE(at + 8), height: bytes.readUInt32BE(at + 12) };
    }
    if (PNG_KEEP.has(type)) parts.push(bytes.subarray(at, end));
    if (type === 'IEND') return { ...size, bytes: Buffer.concat(parts) };
    at = end;
  }
  return null;
}

/** 按文件头认格式，不信上传时写的类型。不能用时抛错。 */
export function cleanImage(bytes) {
  if (!Buffer.isBuffer(bytes) || !bytes.length) throw bad(400, '没有收到图片');
  if (bytes.length > MAX_IMAGE) throw bad(413, '图片太大，最多 3 MB');
  let image = null;
  let mime = '';
  if (bytes[0] === 0xff && bytes[1] === 0xd8) {
    mime = 'image/jpeg';
    image = cleanJpeg(bytes);
  } else if (bytes.subarray(0, 8).equals(PNG_HEAD)) {
    mime = 'image/png';
    image = cleanPng(bytes);
  } else {
    throw bad(400, '图片只能是 JPG 或 PNG');
  }
  const fits = (side) => side >= MIN_SIDE && side <= MAX_SIDE;
  if (!image || !fits(image.width) || !fits(image.height)) throw bad(400, '图片打不开，或者尺寸不对');
  return { ...image, mime, ext: mime === 'image/png' ? 'png' : 'jpg' };
}

/**
 * objects 是对象存储：put(name, bytes, mime) 存，url(name) 给一个短时间有效的地址，remove(name) 删。
 * 没有时不能传图，其他功能照常。
 */
export function createImages({ db, now, baseUrl, objects = null }) {
  db.exec(`
    CREATE TABLE IF NOT EXISTS images (
      key TEXT PRIMARY KEY,
      user TEXT NOT NULL,
      object TEXT NOT NULL,
      mime TEXT NOT NULL,
      width INTEGER NOT NULL,
      height INTEGER NOT NULL,
      size INTEGER NOT NULL,
      created INTEGER NOT NULL,
      used INTEGER NOT NULL DEFAULT 0
    );
    CREATE INDEX IF NOT EXISTS images_user ON images(user, created);
  `);
  const row = (key) => (KEY.test(String(key)) ? db.prepare('SELECT * FROM images WHERE key=?').get(String(key)) : null);
  const dto = (image) => ({
    key: image.key,
    url: `${baseUrl}/social/images/${image.key}`,
    width: image.width,
    height: image.height,
  });
  const remove = (image) => {
    db.prepare('DELETE FROM images WHERE key=?').run(image.key);
    // 删不掉的只是占点空间，地址已经打不开了
    Promise.resolve().then(() => objects?.remove(image.object)).catch((error) => console.warn('[社区] 删图片失败', error.message));
  };
  return {
    available: !!objects,
    async put(user, bytes) {
      if (!objects) throw bad(503, '现在不能发图片，请稍后再试');
      const image = cleanImage(bytes);
      const month = new Date(now()).toISOString().slice(0, 7).replace('-', '');
      const object = `social/${month}/${randomUUID()}.${image.ext}`;
      await objects.put(object, image.bytes, image.mime);
      const key = randomBytes(18).toString('base64url');
      db.prepare('INSERT INTO images(key,user,object,mime,width,height,size,created) VALUES(?,?,?,?,?,?,?,?)')
        .run(key, user, object, image.mime, image.width, image.height, image.bytes.length, now());
      return dto(row(key));
    },
    /** 发出去时占用：只能用自己刚传的，一张图只能用一次。要在事务里调用。 */
    claim(user, keys, max) {
      if (keys == null) return [];
      if (!Array.isArray(keys) || keys.length > max || new Set(keys).size !== keys.length) throw bad(400, '图片不对，请重新选择');
      return keys.map((key) => {
        const image = row(key);
        if (!image || image.user !== user || image.used) throw bad(400, '图片已经失效，请重新选择');
        db.prepare('UPDATE images SET used=1 WHERE key=?').run(image.key);
        return image.key;
      });
    },
    list(keys) {
      return keys.map(row).filter(Boolean).map(dto);
    },
    drop(keys) {
      keys.map(row).filter(Boolean).forEach(remove);
    },
    dropUser(user) {
      db.prepare('SELECT * FROM images WHERE user=?').all(user).forEach(remove);
    },
    /** 图片真正的地址；没有这张图时是空的。 */
    link(key) {
      const image = objects && row(key);
      return image ? objects.url(image.object) : '';
    },
    sweep() {
      const old = db.prepare('SELECT * FROM images WHERE used=0 AND created<?').all(now() - UNUSED_MS);
      old.forEach(remove);
      return old.length;
    },
  };
}
