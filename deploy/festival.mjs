import { readFileSync, statSync } from 'node:fs';

/** 只有一个时区的国家和地区：和 UTC 差多少分钟（元旦前后的时间）。跨好几个时区的猜不准，不列，由客户端按本机时区算。 */
const OFFSETS = {
  CN: 480, HK: 480, MO: 480, TW: 480, SG: 480, MY: 480, PH: 480, BN: 480,
  JP: 540, KR: 540, KP: 540, TH: 420, VN: 420, LA: 420, KH: 420, MM: 390, BD: 360, BT: 360, LK: 330, IN: 330, NP: 345,
  PK: 300, UZ: 300, TJ: 300, TM: 300, KZ: 300, MV: 300, AF: 270, AE: 240, OM: 240, GE: 240, AM: 240, AZ: 240, MU: 240, IR: 210,
  SA: 180, QA: 180, KW: 180, BH: 180, IQ: 180, YE: 180, TR: 180, BY: 180, KE: 180, ET: 180, TZ: 180, UG: 180, MG: 180, SY: 180, JO: 180,
  FI: 120, EE: 120, LV: 120, LT: 120, UA: 120, MD: 120, RO: 120, BG: 120, GR: 120, CY: 120, IL: 120, LB: 120, EG: 120, ZA: 120,
  DE: 60, FR: 60, IT: 60, NL: 60, BE: 60, LU: 60, CH: 60, AT: 60, LI: 60, PL: 60, CZ: 60, SK: 60, HU: 60, SI: 60, HR: 60, RS: 60,
  BA: 60, ME: 60, MK: 60, AL: 60, SE: 60, NO: 60, DK: 60, MT: 60, MC: 60, AD: 60, SM: 60, VA: 60, TN: 60, DZ: 60, NG: 60, MA: 60,
  GB: 0, IE: 0, IS: 0, GH: 0, SN: 0, CI: 0,
  AR: -180, UY: -180, VE: -240, BO: -240, PR: -240, DO: -240, CO: -300, PE: -300, PA: -300, JM: -300, CR: -360, GT: -360, HN: -360, SV: -360, NI: -360,
  NZ: 780, FJ: 720,
};

/** 零点推荐看的视频。数据目录里放一份 festival.json 就能换，写 {"video": null} 就不推荐，都不用重启。 */
const MIDNIGHT_VIDEO = { bvid: 'BV1ad4y1V7wb', title: '恭喜发财', artist: '刘德华', at: 25400 };

const validVideo = (video) =>
  /^BV[0-9A-Za-z]{10}$/.test(video?.bvid) &&
  [video.title, video.artist].every((text) => typeof text === 'string' && text.trim() && text.length <= 60) &&
  Number.isInteger(video.at) && video.at >= 0 && video.at < 60 * 60 * 1000;

/** 每次都看一眼文件有没有变；没有文件、写错了就用自带的。 */
export function createMidnightVideo(file) {
  let seen = '';
  let video = MIDNIGHT_VIDEO;
  return () => {
    let stamp = 'none';
    try {
      const { mtimeMs, size } = statSync(file);
      stamp = `${mtimeMs}:${size}`;
    } catch {
      // 没有文件
    }
    if (stamp === seen) return video;
    seen = stamp;
    video = MIDNIGHT_VIDEO;
    if (stamp === 'none') return video;
    try {
      const value = JSON.parse(readFileSync(file, 'utf8')).video;
      if (value === null) {
        video = null;
      } else if (validVideo(value)) {
        video = { bvid: value.bvid, title: value.title.trim(), artist: value.artist.trim(), at: value.at };
      } else {
        console.warn('[元旦] festival.json 里的 video 看不懂，用自带的');
      }
    } catch (error) {
      console.warn('[元旦] festival.json 读不出来，用自带的：', error.message);
    }
    return video;
  };
}

/** 客户端的跨年倒计时用：准确时间、按来访地区猜的时区、零点推荐的视频。不用登录，不记任何东西。 */
export function installFestival(app, { videoFile, now = () => Date.now() }) {
  const midnightVideo = createMidnightVideo(videoFile);
  app.get('/festival/time', (req, res) => {
    const country = String(req.get('CF-IPCountry') || '').toUpperCase();
    res.set('Cache-Control', 'no-store');
    res.json({ code: 0, now: now(), offset: OFFSETS[country] ?? null, video: midnightVideo() });
  });
}
