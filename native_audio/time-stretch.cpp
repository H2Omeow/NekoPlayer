#include "time-stretch.h"

#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <cstring>
#include <limits>

// 告诉编译器这几段内存互不重叠，循环可以一次算好几个
#if defined(__clang__)
#define NEKO_INDEPENDENT _Pragma("clang loop vectorize(assume_safety)")
#elif defined(__GNUC__)
#define NEKO_INDEPENDENT _Pragma("GCC ivdep")
#elif defined(_MSC_VER)
#define NEKO_INDEPENDENT __pragma(loop(ivdep))
#else
#define NEKO_INDEPENDENT
#endif

namespace neko {

namespace {
constexpr double kPi = 3.14159265358979323846;

/// 80 毫秒以上的窗才分得开低音区挨着的音。
int windowFor(int rate) {
    int size = 1024;
    while (size < rate * 0.08) size *= 2;
    return size;
}

std::vector<float> hannWindow(int size) {
    std::vector<float> out(static_cast<size_t>(size));
    for (int i = 0; i < size; i++) out[size_t(i)] = float(0.5 - 0.5 * std::cos(2 * kPi * i / size));
    return out;
}

void rotate(float& re, float& im, float c, float s) {
    const float r = re * c - im * s;
    im = re * s + im * c;
    re = r;
}

/// [wanted] 在 [around] 里挪动 0 到 2×[range]，哪里最像。
int closest(const float* wanted, int size, const float* around, int range) {
    double energy = 1e-9, bestScore = -1e30;
    for (int i = 0; i < size; i++) energy += double(around[i]) * around[i];
    int best = range;
    for (int offset = 0;; offset++) {
        float sum = 0;
        for (int i = 0; i < size; i++) sum += wanted[i] * around[offset + i];
        const double score = sum / std::sqrt(energy);
        if (score > bestScore) {
            bestScore = score;
            best = offset;
        }
        if (offset == 2 * range) return best;
        const double in = around[offset + size], out = around[offset];
        energy = std::max(1e-9, energy + in * in - out * out);
    }
}
}  // namespace

// ==================== 变换 ====================

Fft::Fft(int size) : size(size), cosines(size_t(size)), sines(size_t(size)), order(size_t(size)) {
    for (int half = 1; half < size; half *= 2) {
        odd = !odd;
        for (int k = 0; k < half; k++) {
            cosines[size_t(half + k)] = float(std::cos(-kPi * k / half));
            sines[size_t(half + k)] = float(std::sin(-kPi * k / half));
        }
    }
    for (int i = 1, j = 0; i < size; i++) {
        int bit = size / 2;
        for (; j & bit; bit /= 2) j ^= bit;
        order[size_t(i)] = j ^= bit;
    }
}

void Fft::transform(float* re, float* im) const {
    for (int i = 0; i < size; i++) {
        const int j = order[size_t(i)];
        if (j > i) {
            std::swap(re[i], re[j]);
            std::swap(im[i], im[j]);
        }
    }
    int half = 1;
    if (odd) {
        for (int i = 0; i < size; i += 2) {
            const float r = re[i + 1], q = im[i + 1];
            re[i + 1] = re[i] - r;
            im[i + 1] = im[i] - q;
            re[i] += r;
            im[i] += q;
        }
        half = 2;
    }
    for (; half < size; half *= 4)
        for (int start = 0; start < size; start += half * 4) pass(re + start, im + start, half);
}

/// 两级并成一趟，少走一遍内存。
void Fft::pass(float* re, float* im, int half) const {
    const float *c1 = &cosines[size_t(half)], *s1 = &sines[size_t(half)];
    const float *c2 = &cosines[size_t(half) * 2], *s2 = &sines[size_t(half) * 2];
    float *ar = re, *ai = im, *br = re + half, *bi = im + half;
    float *cr = br + half, *ci = bi + half, *dr = cr + half, *di = ci + half;
    NEKO_INDEPENDENT
    for (int k = 0; k < half; k++) {
        const float tr = br[k] * c1[k] - bi[k] * s1[k], ti = br[k] * s1[k] + bi[k] * c1[k];
        const float ur = dr[k] * c1[k] - di[k] * s1[k], ui = dr[k] * s1[k] + di[k] * c1[k];
        const float pr = cr[k] + ur, pi = ci[k] + ui, qr = cr[k] - ur, qi = ci[k] - ui;
        const float vr = pr * c2[k] - pi * s2[k], vi = pr * s2[k] + pi * c2[k];
        const float wr = qr * c2[k] - qi * s2[k], wi = qr * s2[k] + qi * c2[k];
        const float er = ar[k] + tr, ei = ai[k] + ti, fr = ar[k] - tr, fi = ai[k] - ti;
        ar[k] = er + vr;
        ai[k] = ei + vi;
        cr[k] = er - vr;
        ci[k] = ei - vi;
        br[k] = fr + wi;
        bi[k] = fi - wr;
        dr[k] = fr - wi;
        di[k] = fi + wr;
    }
}

// ==================== 存放 ====================

void TimeStretch::Track::reach(int64_t to) {
    if (to > end()) data.resize(size_t(to - base));
}

/// 攒够一段再真的删，不然每次都要挪内存。
void TimeStretch::Track::drop(int64_t before) {
    const int64_t count = std::min(before, end()) - base;
    if (count < 16384) return;
    data.erase(data.begin(), data.begin() + ptrdiff_t(count));
    base += count;
}

/// 从 [from] 起的 [count] 个；没有的地方是 0。
void TimeStretch::Track::copy(int64_t from, int count, float* out) const {
    const int64_t start = std::clamp(from, base, end()), stop = std::clamp(from + count, start, end());
    std::fill(out, out + count, 0.f);
    if (stop > start) std::copy(data.data() + (start - base), data.data() + (stop - base), out + (start - from));
}

TimeStretch::Frame::Frame(int pairs, int size)
    : re(size_t(pairs), std::vector<float>(size_t(size))), im(re), power(size_t(size / 2 + 1)), level(power.size()) {}

TimeStretch::Frame& TimeStretch::slot(int64_t index) {
    const auto slots = int64_t(frames.size());
    return frames[size_t(((index % slots) + slots) % slots)];
}

// ==================== 进出 ====================

TimeStretch::TimeStretch(int sampleRate, int channels)
    : channels(channels), pairs((channels + 1) / 2), window(windowFor(sampleRate)), hop(window / 4),
      shortWindow(window / 8), shortHop(shortWindow / 2), range(shortWindow / 2), block(window / 64), bins(window / 2 + 1), fft(window),
      hann(hannWindow(window)), shortHann(hannWindow(shortWindow)), share(511),
      input(size_t(channels)), steady(size_t(channels)), voiced(size_t(channels)), struck(size_t(channels)),
      frames(2 * kSpan + 1, Frame(pairs, window)), now(pairs, window), before(pairs, window), last(pairs, window),
      mask(size_t(bins)), turnRe(size_t(bins)), turnIm(size_t(bins)), piece(size_t(shortWindow)), along(size_t(bins)) {
    // 横着比竖着响多少级，就有几成算持续的音：差 3 分贝以上基本归一边，中间平滑过渡
    for (int i = 0; i < 511; i++) share[size_t(i)] = float(1 / (1 + std::pow(2.0, 255 - i)));
    reset();
}

void TimeStretch::reset(const float* history, int64_t count, bool shortOnly) {
    crisp = shortOnly;
    range = crisp ? shortWindow : shortWindow / 2;
    for (auto* layer : {&input, &steady, &voiced, &struck})
        for (auto& track : *layer) track = Track();
    firstFrame = splitFrame = count > 0 ? -(window / 2 / hop + 2) : -1;
    for (int c = 0; c < channels; c++) {
        Track& track = input[size_t(c)];
        track.base = -count;
        track.data.resize(size_t(count));
        for (int64_t i = 0; i < count; i++) track.data[size_t(i)] = history[i * channels + c];
        steady[size_t(c)].base = firstFrame * hop - window / 2;
        voiced[size_t(c)].base = struck[size_t(c)].base = -window / 2;
    }
    steadyReady = std::numeric_limits<int64_t>::min();
    stretchFrame = shortRead = total = ready = safe = taken = tailFrom = tailAt = 0;
    room.assign(size_t(hop - 1), 1.f);
    attacks.clear();
    std::fill(std::begin(loudness), std::end(loudness), 0.f);
    scanned = count > 0 ? -kQuiet * block : 0;
    source = 0;
    finishing = false;
}

void TimeStretch::push(const float* interleaved, int64_t count) {
    for (int c = 0; c < channels; c++) {
        auto& data = input[size_t(c)].data;
        const size_t at = data.size();
        data.resize(at + size_t(count));
        for (int64_t i = 0; i < count; i++) data[at + size_t(i)] = interleaved[i * channels + c];
    }
    total += count;
    run();
}

void TimeStretch::finish() {
    if (finishing) return;
    finishing = true;
    run();
    tail();
}

int64_t TimeStretch::pull(float* interleaved, int64_t count) {
    count = std::min(count, available());
    for (int c = 0; c < channels; c++) {
        Track& track = voiced[size_t(c)];
        for (int64_t i = 0; i < count; i++) interleaved[i * channels + c] = track[taken + i];
        track.drop(taken + count);
    }
    taken += count;
    return count;
}

double TimeStretch::position() const {
    if (finishing && taken >= tailAt) return double(tailFrom + taken - tailAt);
    const int64_t frame = std::min(taken / hop, std::max<int64_t>(0, stretchFrame - 1));
    const double from = stretchFrame > 0 ? anchors[frame % kAnchors] : 0;
    const double to = frame + 1 < stretchFrame ? anchors[(frame + 1) % kAnchors] : from + hop * speed;
    return from + (to - from) * double(taken - frame * hop) / hop;
}

void TimeStretch::run() {
    // 到最后了，后面当作没有声音，把已有的都分完
    while (!crisp && (splitFrame * hop + window / 2 <= total || (finishing && (splitFrame - kSpan) * hop - window / 2 < total))) split();
    while (int64_t(std::llround(source)) + ahead() <= (crisp ? total : std::min(steadyReady, total))) stretch();
    const auto used = int64_t(source - hop * speed);
    for (auto& track : steady) track.drop(used - 2 * window);
    for (auto& track : input) track.drop((crisp ? used : std::min(used, (splitFrame - kSpan) * hop)) - 2 * window);
}

/// 写一跳要用到输入里往后多远。
int64_t TimeStretch::ahead() const {
    // 慢放时为了躲开起音，会先往前多放一点
    const auto hits = int64_t(std::ceil((hop - shortHop) * speed)) + range * (speed < 1 ? 5 : 1) + shortHop + shortWindow / 2;
    return crisp ? hits : std::max<int64_t>(window / 2, hits);
}

/// 取以 [center] 为中心的一窗，做变换。
void TimeStretch::analyse(const std::vector<Track>& tracks, int64_t center, Frame& out) {
    std::fill(out.power.begin(), out.power.end(), 0.f);
    for (int p = 0; p < pairs; p++) {
        float* re = out.re[size_t(p)].data();
        float* im = out.im[size_t(p)].data();
        tracks[size_t(p * 2)].copy(center - window / 2, window, re);
        if (p * 2 + 1 < channels) tracks[size_t(p * 2 + 1)].copy(center - window / 2, window, im);
        else std::fill(im, im + window, 0.f);
        for (int i = 0; i < window; i++) {
            re[i] *= hann[size_t(i)];
            im[i] *= hann[size_t(i)];
        }
        fft.forward(re, im);
        // 两个声道混在一次变换里，正负频率加起来就是两个声道的能量
        out.power[0] += 2 * (re[0] * re[0] + im[0] * im[0]);
        for (int b = 1; b < bins; b++) {
            const int m = window - b;
            out.power[size_t(b)] += re[b] * re[b] + im[b] * im[b] + re[m] * re[m] + im[m] * im[m];
        }
    }
    for (int b = 0; b < bins; b++) {
        // 浮点数的指数加两位尾数，正好是四分之一个二倍一级的对数
        uint32_t bits;
        std::memcpy(&bits, &out.power[size_t(b)], sizeof bits);
        out.level[size_t(b)] = uint8_t(std::clamp(int(bits >> 21) - (127 - 40) * 4, 0, 255));
    }
}

/// 反变换并叠到以 [center] 为中心的位置。
void TimeStretch::synthesise(Frame& frame, std::vector<Track>& tracks, int64_t center) {
    const float scale = 1.f / (float(window) * 1.5f);  // 四分之一跳时，窗的平方叠起来是 1.5
    for (int c = 0; c < channels; c++) {
        if (c % 2 == 0) fft.inverse(frame.re[size_t(c / 2)].data(), frame.im[size_t(c / 2)].data());
        const float* from = (c % 2 ? frame.im : frame.re)[size_t(c / 2)].data();
        Track& track = tracks[size_t(c)];
        const int64_t start = center - window / 2;
        track.reach(start + window);
        for (int i = int(std::max<int64_t>(0, track.base - start)); i < window; i++)
            track[start + i] += from[i] * hann[size_t(i)] * scale;
    }
}

// ==================== 分层 ====================

/// 持续的音在频谱图上是横线，打击是竖线：横着、竖着各取一次中位数，哪边响就归哪边。
void TimeStretch::split() {
    analyse(input, splitFrame * hop, slot(splitFrame));
    const int64_t center = splitFrame++ - kSpan;
    if (center < firstFrame) return;
    const Frame& frame = slot(center);
    medianAlong(center);

    // 上下各看 250 赫兹：数着每一级有几个，中位数跟着挪
    const int reach = std::max(2, window / 176);
    const uint8_t* level = frame.level.data();
    int counts[256] = {}, inside = 0, median = 0, below = 0;
    auto enter = [&](int value, int by) {
        counts[value] += by;
        inside += by;
        if (value < median) below += by;
    };
    for (int b = 0; b < reach; b++) enter(level[b], 1);
    for (int b = 0; b < bins; b++) {
        if (b + reach < bins) enter(level[b + reach], 1);
        if (b - reach - 1 >= 0) enter(level[b - reach - 1], -1);
        while (below > inside / 2) below -= counts[--median];
        while (below + counts[median] <= inside / 2) below += counts[median++];
        mask[size_t(b)] = share[size_t(255 + along[size_t(b)] - median)];
    }

    for (int p = 0; p < pairs; p++) {
        const float *re = frame.re[size_t(p)].data(), *im = frame.im[size_t(p)].data();
        float *outRe = now.re[size_t(p)].data(), *outIm = now.im[size_t(p)].data();
        for (int b = 0; b < bins; b++) {
            outRe[b] = re[b] * mask[size_t(b)];
            outIm[b] = im[b] * mask[size_t(b)];
        }
        for (int b = 1; b < bins - 1; b++) {
            outRe[window - b] = re[window - b] * mask[size_t(b)];
            outIm[window - b] = im[window - b] * mask[size_t(b)];
        }
    }
    synthesise(now, steady, center * hop);
    steadyReady = (center + 1) * hop - window / 2;
}

/// 每个频率在前后几帧里的中位数。整行一起比大小，一次算十几个。
void TimeStretch::medianAlong(int64_t center) {
    static_assert(kSpan == 4, "下面是九个数取中位数的比较次序");
    static constexpr uint8_t steps[19][2] = {{1, 2}, {4, 5}, {7, 8}, {0, 1}, {3, 4}, {6, 7}, {1, 2}, {4, 5}, {7, 8}, {0, 3},
                                             {5, 8}, {4, 7}, {3, 6}, {1, 4}, {2, 5}, {4, 7}, {4, 2}, {6, 4}, {4, 2}};
    constexpr int block = 64;
    uint8_t v[9][block] = {};
    for (int from = 0; from < bins; from += block) {
        const int count = std::min(block, bins - from);
        for (int i = 0; i < 9; i++) {
            // 开头前面没有的，拿最早的那帧顶
            const uint8_t* row = slot(std::max(firstFrame, center - kSpan + i)).level.data() + from;
            std::copy(row, row + count, v[i]);
        }
        for (const auto& step : steps) {
            uint8_t *a = v[step[0]], *b = v[step[1]];
            for (int i = 0; i < block; i++) {
                const uint8_t low = std::min(a[i], b[i]), high = std::max(a[i], b[i]);
                a[i] = low;
                b[i] = high;
            }
        }
        std::copy(v[4], v[4] + count, along.data() + from);
    }
}

// ==================== 变速 ====================

/// 往后写一跳。
void TimeStretch::stretch() {
    const int64_t to = stretchFrame * hop;
    if (!crisp) sustain(std::llround(source), to);
    for (int i = 0; i < hop; i += shortHop) strike(to + i, source + i * speed);
    anchors[stretchFrame++ % kAnchors] = source;
    source += hop * speed;
    settle(to + hop - (crisp ? shortWindow : window) / 2);
    limit(false);
}

/// 持续的那一层，写以 [to] 为中心的一窗，取自输入的 [at]。
void TimeStretch::sustain(int64_t at, int64_t to) {
    analyse(steady, at, now);
    if (stretchFrame > 0) {
        // 输入里往前退一跳的地方，就是上一帧输出的位置：量出两者差多少相位，这一帧跟着转过去
        analyse(steady, at - hop, before);
        lock();
    }
    for (int p = 0; p < pairs; p++) {
        last.re[size_t(p)] = now.re[size_t(p)];
        last.im[size_t(p)] = now.im[size_t(p)];
    }
    synthesise(now, voiced, to);
}

/// 一个谱峰管着它两边直到谷底的频率，一起转同样的角度。
void TimeStretch::lock() {
    const float* p = now.power.data();
    int from = 0, peak = -1;
    for (int b = 0; b < bins; b++) {
        const bool top = p[b] >= p[std::max(0, b - 1)] && p[b] >= p[std::max(0, b - 2)] &&
                         p[b] > p[std::min(bins - 1, b + 1)] && p[b] > p[std::min(bins - 1, b + 2)];
        if (!top) continue;
        if (peak >= 0) {
            const int valley = int(std::min_element(p + peak, p + b) - p);
            turn(peak, from, valley);
            from = valley;
        }
        peak = b;
    }
    turn(std::max(0, peak), from, bins);
    // 最低和最高这两个频率没有正负之分，转了会把左右声道混到一起
    turnIm.front() = turnIm.back() = 0;
    for (int q = 0; q < pairs; q++) {
        float *re = now.re[size_t(q)].data(), *im = now.im[size_t(q)].data();
        for (int b = 0; b < bins; b++) rotate(re[b], im[b], turnRe[size_t(b)], turnIm[size_t(b)]);
        for (int b = 1; b < bins - 1; b++) rotate(re[window - b], im[window - b], turnRe[size_t(b)], -turnIm[size_t(b)]);
    }
}

/// 以 [peak] 为准，[from, to) 这些频率一起转多少。所有声道转一样的角度，声像不会乱。
void TimeStretch::turn(int peak, int from, int to) {
    const int mirror = (window - peak) & (window - 1);
    double re = 0, im = 0;
    for (int q = 0; q < pairs; q++) {
        const float *ar = last.re[size_t(q)].data(), *ai = last.im[size_t(q)].data();
        const float *br = before.re[size_t(q)].data(), *bi = before.im[size_t(q)].data();
        re += double(ar[peak]) * br[peak] + double(ai[peak]) * bi[peak];
        im += double(ai[peak]) * br[peak] - double(ar[peak]) * bi[peak];
        re += double(ar[mirror]) * br[mirror] + double(ai[mirror]) * bi[mirror];
        im -= double(ai[mirror]) * br[mirror] - double(ar[mirror]) * bi[mirror];
    }
    const double size = std::sqrt(re * re + im * im);
    // 之前几乎没有声音，是刚起来的音：保持原样，同时起来的各个频率才对得齐
    const bool fresh = size <= now.power[size_t(peak)] * 0.02;
    std::fill(turnRe.begin() + from, turnRe.begin() + to, fresh ? 1.f : float(re / size));
    std::fill(turnIm.begin() + from, turnIm.begin() + to, fresh ? 0.f : float(im / size));
}

/// 打击层的一小窗：能接着往下搬就接着搬，离该到的地方太远了才跳，跳到最像的地方。
void TimeStretch::strike(int64_t to, double wanted) {
    const int64_t target = std::llround(wanted), next = shortRead + shortHop;
    shortRead = to == 0 ? target : std::llabs(next - target) > range ? jump(next, target) : next;
    const int64_t start = to - shortWindow / 2;
    for (int c = 0; c < channels; c++) {
        Track& track = struck[size_t(c)];
        track.reach(start + shortWindow);
        hits(c, shortRead - shortWindow / 2, shortWindow, piece.data());
        for (int i = int(std::max<int64_t>(0, track.base - start)); i < shortWindow; i++)
            track[start + i] += shortHann[size_t(i)] * piece[size_t(i)];
    }
}

/// 打击层就是原声减去持续的音；不分层时是整个原声。
void TimeStretch::hits(int channel, int64_t from, int count, float* out) {
    input[size_t(channel)].copy(from, count, out);
    if (crisp) return;
    rest.resize(size_t(count));
    steady[size_t(channel)].copy(from, count, rest.data());
    for (int i = 0; i < count; i++) out[i] -= rest[size_t(i)];
}

/// 往前跳不能漏掉起音，正好碰上就先接着放，等它过去。
/// 往回跳不用躲：起音响两遍的本来就很少，躲着它反而难找到接得上的地方，人声会变差。
int64_t TimeStretch::jump(int64_t next, int64_t target) {
    const int half = shortWindow / 2;
    int64_t low = target - range, high = target + range;
    scan(high + half);
    if (target >= next && target - next <= 4 * range) {
        const auto hold = int64_t(shortWindow / std::max(1., speed));  // 起音这么久以后就可以跳走了
        for (const int64_t attack : attacks) {
            if (attack + hold <= next - half) continue;
            high = std::min(high, attack - block);
            low = std::max(next + half, std::min(low, high - range));
            break;
        }
        if (low > high) return next;
    }
    return similar(next, low, high);
}

/// 从 [low] 到 [high]，哪里和接着放的 [next] 最像。
int64_t TimeStretch::similar(int64_t next, int64_t low, int64_t high) {
    const int size = shortWindow, reach = int(high - low) / 2, span = 2 * reach + size;
    mono.assign(size_t(size + span), 0.f);
    if (int(piece.size()) < span) piece.resize(size_t(span));
    for (int c = 0; c < channels; c++) {
        hits(c, next - size / 2, size, piece.data());
        for (int i = 0; i < size; i++) mono[size_t(i)] += piece[size_t(i)];
        hits(c, low - size / 2, span, piece.data());
        for (int i = 0; i < span; i++) mono[size_t(size + i)] += piece[size_t(i)];
    }
    return low + closest(mono.data(), size, mono.data() + size, reach);
}

/// 找起音：一小块比前面十几毫秒里最响的还响一倍，说话声一个音里的起伏没有这么大。
/// 分了层时还要打击的部分够响：持续的音刚起来时也会漏一点过来，那个不算。
void TimeStretch::scan(int64_t upTo) {
    for (; scanned + block <= upTo; scanned += block) {
        float energy = 0, whole = 0;
        for (int c = 0; c < channels; c++) {
            hits(c, scanned, block, piece.data());
            for (int i = 0; i < block; i++) energy += piece[size_t(i)] * piece[size_t(i)];
            input[size_t(c)].copy(scanned, block, piece.data());
            for (int i = 0; i < block; i++) whole += piece[size_t(i)] * piece[size_t(i)];
        }
        const float before = *std::max_element(std::begin(loudness), std::end(loudness));
        if (energy > 4 * before + 1e-5f * float(block * channels) && energy > whole / 4) attacks.push_back(scanned);
        std::copy(std::begin(loudness) + 1, std::end(loudness), std::begin(loudness));
        loudness[kQuiet - 1] = energy;
    }
    while (!attacks.empty() && attacks.front() < scanned - window) attacks.pop_front();
}

/// [upTo] 之前两层都算完了，合起来就能放了。
void TimeStretch::settle(int64_t upTo) {
    for (int c = 0; c < channels; c++) {
        Track &out = voiced[size_t(c)], &extra = struck[size_t(c)];
        out.reach(upTo);
        extra.reach(upTo);
        for (int64_t i = ready; i < upTo; i++) {
            if (!crisp && (i < window / 2 || finishing)) out[i] /= coverage(i);
            out[i] += extra[i];
            // 开头从原声滑过来，和前面已经放出去的接得上
            if (i < hop) out[i] += (input[size_t(c)][i] - out[i]) * (1 - (float(i) + 0.5f) / float(hop));
        }
        extra.drop(upTo);
    }
    ready = std::max(ready, upTo);
}

/// 开头和结尾叠上来的窗不够数：实际有几成。
float TimeStretch::coverage(int64_t i) const {
    const int half = window / 2;
    float sum = 0;
    for (int64_t k = std::max<int64_t>(0, (i - half) / hop); k < stretchFrame && k * hop - half < i; k++) {
        const int64_t at = i - k * hop + half;
        if (at < window) sum += hann[size_t(at)] * hann[size_t(at)];
    }
    return std::max(sum / 1.5f, 0.1f);
}

/// 长窗到最后一帧的中心以前都还准，短窗是到算好的地方。从那里起换成原声放到最后：挑两边波形对得最齐的地方，慢慢换过去。
void TimeStretch::tail() {
    const int64_t joint = crisp ? ready : std::max<int64_t>(0, (stretchFrame - 1) * hop);
    int64_t from = stretchFrame > 0 ? std::llround(source - double(stretchFrame * hop - joint) * speed) : 0;
    settle(joint);
    const int fade = int(std::min<int64_t>(hop, joint - safe));
    if (fade > 0) {
        const int range = int(std::min<int64_t>(hop / 2, total - from)), span = 2 * range + fade;
        mono.assign(size_t(fade + span), 0.f);
        piece.resize(size_t(std::max(span, shortWindow)));
        for (int c = 0; c < channels; c++) {
            for (int i = 0; i < fade; i++) mono[size_t(i)] += voiced[size_t(c)][joint - fade + i];
            input[size_t(c)].copy(from - range - fade, span, piece.data());
            for (int i = 0; i < span; i++) mono[size_t(fade + i)] += piece[size_t(i)];
        }
        from += closest(mono.data(), fade, mono.data() + fade, range) - range;
    }
    const int64_t end = joint + total - from;
    piece.resize(size_t(std::max<int64_t>(fade + total - from, shortWindow)));
    for (int c = 0; c < channels; c++) {
        Track& out = voiced[size_t(c)];
        out.reach(end);
        input[size_t(c)].copy(from - fade, int(fade + total - from), piece.data());
        for (int i = 0; i < fade; i++) {
            float& value = out[joint - fade + i];
            value += (piece[size_t(i)] - value) * (float(i) + 0.5f) / float(fade);
        }
        for (int64_t i = joint; i < end; i++) out[i] = piece[size_t(fade + i - joint)];
    }
    ready = end;
    tailFrom = from;
    tailAt = joint;
    limit(true);
}

/// 拼起来的波形会比原声高，响的歌超出满刻度就是破音：在那之前先把音量缓缓降下来，过后再缓缓升回去。
void TimeStretch::limit(bool last) {
    const int reach = hop - 1;
    for (int64_t i = safe - reach + int64_t(room.size()); i < ready; i++) {
        float peak = 1;
        for (auto& track : voiced) peak = std::max(peak, std::abs(track[i]));
        room.push_back(1 / peak);
    }
    if (last) room.insert(room.end(), size_t(reach), 1.f);
    const int64_t to = last ? ready : ready - reach;
    const int count = int(to - safe);
    if (count <= 0) return;
    if (*std::min_element(room.begin(), room.end()) < 1) {
        // 先取往后一跳里的最小值，再在往前一跳里平均：经过每个高点时都已经降够了
        lowest.resize(size_t(count + reach));
        int at = -1;
        for (int j = 0; j < count + reach; j++) {
            if (at < j) at = int(std::min_element(room.begin() + j, room.begin() + j + hop) - room.begin());
            else if (room[size_t(j + reach)] <= room[size_t(at)]) at = j + reach;
            lowest[size_t(j)] = room[size_t(at)];
        }
        double sum = 0;
        for (int j = 0; j < reach; j++) sum += lowest[size_t(j)];
        for (int k = 0; k < count; k++) {
            sum += lowest[size_t(k + reach)];
            const auto gain = float(sum / hop);
            for (auto& track : voiced) track[safe + k] *= gain;
            sum -= lowest[size_t(k)];
        }
    }
    room.erase(room.begin(), room.begin() + count);
    safe = to;
}

// ==================== 16 位 ====================

Tempo::Tempo(int sampleRate, int channels, bool speech) : sampleRate(sampleRate), channels(channels), speech(speech) { clear(); }

void Tempo::clear() {
    stretching = false;
    queue.clear();
    recent.clear();
    marks.assign(1, {0, 0});
    pushed = origin = written = taken = 0;
}

void Tempo::setSpeed(double value) {
    if (value == speed) return;
    if (value == 1 || crisp(value) != crisp(speed)) drain();
    speed = value;
    if (stretching) stretch->setSpeed(value);
}

void Tempo::push(const int16_t* samples, int64_t count) {
    const auto size = size_t(count * channels);
    if (speed != 1 && !stretching) {
        if (!stretch) stretch = std::make_unique<TimeStretch>(sampleRate, channels);
        scratch.resize(recent.size());
        for (size_t i = 0; i < recent.size(); i++) scratch[i] = float(recent[i]) / 32768.f;
        stretch->reset(scratch.data(), int64_t(recent.size()) / channels, crisp(speed));
        stretch->setSpeed(speed);
        stretching = true;
        origin = pushed;
    }
    pushed += count;
    if (stretching) {
        scratch.resize(size);
        for (size_t i = 0; i < size; i++) scratch[i] = float(samples[i]) / 32768.f;
        stretch->push(scratch.data(), count);
        collect();
    } else {
        queue.insert(queue.end(), samples, samples + size);
        written += count;
        mark(double(pushed));
    }
    recent.insert(recent.end(), samples, samples + size);
    const auto keep = size_t(windowFor(sampleRate) * 2 * channels);
    if (recent.size() > keep * 3) recent.erase(recent.begin(), recent.end() - ptrdiff_t(keep));
}

void Tempo::drain() {
    if (!stretching) return;
    stretch->finish();
    collect();
    stretching = false;
}

void Tempo::collect() {
    constexpr int64_t chunk = 512;
    scratch.resize(size_t(chunk * channels));
    while (const int64_t count = stretch->pull(scratch.data(), chunk)) {
        for (int64_t i = 0; i < count * channels; i++)
            queue.push_back(int16_t(std::lrint(std::clamp(scratch[size_t(i)] * 32768.f, -32768.f, 32767.f))));
        written += count;
        mark(double(origin) + stretch->position());
    }
}

void Tempo::mark(double source) { marks.push_back({written, source}); }

int64_t Tempo::pull(int16_t* samples, int64_t count) {
    count = std::min(count, available());
    const auto size = ptrdiff_t(count * channels);
    std::copy(queue.begin(), queue.begin() + size, samples);
    queue.erase(queue.begin(), queue.begin() + size);
    taken += count;
    while (marks.size() > 1 && marks[1].out <= taken) marks.pop_front();
    return count;
}

double Tempo::position() const {
    const Mark& from = marks.front();
    if (marks.size() < 2) return from.source;
    const Mark& to = marks[1];
    return from.source + (to.source - from.source) * double(taken - from.out) / double(to.out - from.out);
}

}  // namespace neko
