#pragma once
#include <cstdint>
#include <deque>
#include <memory>
#include <vector>

// 变速不变调。
//
// 系统播放器自带的 Sonic 是给说话声用的：找出一个基音周期，成段地重复或跳过。和弦和鼓点里没有单一的周期，
// 出来就是电音和破音。这里先把声音分成两层再变速：
//   持续的音（和弦、唱腔）用相位声码器，每个谱峰接着上一帧的相位往下走，同一个峰周围的相位关系不变；
//   打击和辅音用短窗原样搬运，起音不会被抹开。
// 说话声放到 1.5 倍以上时反过来：一个长窗会把前后几十毫秒的字糊在一起，这时整个声音都用短窗搬运。
// 分层和两层各自的做法见 Driedger、Müller、Ewert 2014 年的论文
// 《Improving Time-Scale Modification of Music Signals Using Harmonic-Percussive Separation》。

namespace neko {

/// 复数快速傅里叶变换，就地计算，长度是 2 的幂。两个声道一个放实部一个放虚部，一次算完。
class Fft {
public:
    explicit Fft(int size);
    void forward(float* re, float* im) const { transform(re, im); }
    /// 结果还要除以长度。
    void inverse(float* re, float* im) const { transform(im, re); }

private:
    void transform(float* re, float* im) const;
    void pass(float* re, float* im, int half) const;

    int size;
    bool odd = false;  // 级数是单数
    std::vector<float> cosines, sines;
    std::vector<int> order;
};

/// 声音都是交错排列的，帧数指每个声道各一个采样；1.0 是满刻度，出来的不会超过它。
class TimeStretch {
public:
    TimeStretch(int sampleRate, int channels);

    /// 随时可以改，从还没算的地方起生效。
    void setSpeed(double value) { speed = value; }

    /// 从头开始。[history] 是紧挨着新输入、已经放过的声音，有它开头更自然，没有也行。
    /// [crisp]：不分层，都用短窗搬运，适合快放的说话声。
    void reset(const float* history = nullptr, int64_t count = 0, bool crisp = false);
    /// [history] 给这么多帧就够了。
    int64_t historyFrames() const { return 2 * window; }

    void push(const float* interleaved, int64_t count);

    /// 后面没有了：把剩下的都放出来。最后一小段回到原速，和接下来的原声正好接上。
    void finish();

    int64_t available() const { return safe - taken; }
    int64_t pull(float* interleaved, int64_t count);

    /// 已经取走的声音放到了输入里的第几帧。
    double position() const;

private:
    static constexpr int kSpan = 4;     // 分层时前后各看几帧
    static constexpr int kAnchors = 64;
    static constexpr int kQuiet = 12;   // 起音前面看几小块

    /// 一路声音里还用得着的那一段；下标从最开头算起，可以是负的。
    struct Track {
        std::vector<float> data;
        int64_t base = 0;
        int64_t end() const { return base + int64_t(data.size()); }
        float& operator[](int64_t i) { return data[size_t(i - base)]; }
        void reach(int64_t to);
        void drop(int64_t before);
        void copy(int64_t from, int count, float* out) const;
    };

    struct Frame {
        Frame(int pairs, int size);
        std::vector<std::vector<float>> re, im;
        std::vector<float> power;
        std::vector<uint8_t> level;  // 响度分级，一级 0.75 分贝
    };

    Frame& slot(int64_t index);
    void run();
    void analyse(const std::vector<Track>& tracks, int64_t center, Frame& out);
    void synthesise(Frame& frame, std::vector<Track>& tracks, int64_t center);
    void split();
    void medianAlong(int64_t center);
    void stretch();
    void sustain(int64_t at, int64_t to);
    void lock();
    void turn(int peak, int from, int to);
    int64_t ahead() const;
    void strike(int64_t to, double wanted);
    void hits(int channel, int64_t from, int count, float* out);
    int64_t jump(int64_t next, int64_t target);
    int64_t similar(int64_t next, int64_t low, int64_t high);
    void scan(int64_t upTo);
    void settle(int64_t upTo);
    void limit(bool last);
    float coverage(int64_t i) const;
    void tail();

    int channels, pairs, window, hop, shortWindow, shortHop, range, block, bins;
    Fft fft;
    std::vector<float> hann, shortHann, share;
    std::vector<Track> input, steady, voiced, struck;  // 原声、其中持续的音、变速后的两层
    std::vector<Frame> frames;
    Frame now, before, last;
    std::vector<float> mask, turnRe, turnIm, mono, piece, rest, room, lowest;
    std::vector<uint8_t> along;
    double speed = 1, source = 0;
    double anchors[kAnchors] = {};  // 最近几帧各自取自输入的哪里
    std::deque<int64_t> attacks;    // 起音在输入的哪里
    float loudness[kQuiet] = {};    // 最近几小块各有多响
    int64_t scanned = 0;
    int64_t firstFrame = 0, splitFrame = 0, stretchFrame = 0, steadyReady = 0, shortRead = 0;
    int64_t total = 0, ready = 0, safe = 0, taken = 0, tailFrom = 0, tailAt = 0;
    bool crisp = false, finishing = false;
};

/// 16 位声音的变速播放：原速时一个采样都不改，换速度时前后接得上。
class Tempo {
public:
    /// [speech]：声音以说话为主（视频），快放时先保证字听得清。
    Tempo(int sampleRate, int channels, bool speech = false);
    int channelCount() const { return channels; }

    /// 从下一次 [push] 起按新速度放。
    void setSpeed(double value);
    void push(const int16_t* samples, int64_t count);
    /// 后面暂时没有了，把已经送进来的都放出来；之后还可以接着送。
    void drain();
    /// 从头开始，之前的都忘掉。
    void clear();

    int64_t available() const { return written - taken; }
    int64_t pull(int16_t* samples, int64_t count);

    /// 已经取走的声音放到了送进来的第几帧。
    double position() const;

private:
    /// 放出去的第 [out] 帧，是送进来的第 [source] 帧。
    struct Mark {
        int64_t out;
        double source;
    };

    bool crisp(double value) const { return speech && value >= 1.4; }
    void collect();
    void mark(double source);

    int sampleRate, channels;
    bool speech;
    double speed = 1;
    std::unique_ptr<TimeStretch> stretch;  // 第一次变速时才建
    bool stretching = false;
    std::vector<int16_t> queue, recent;    // 等着取走的；最近送进来的，开始变速时当前文
    std::vector<float> scratch;
    std::deque<Mark> marks;
    int64_t pushed = 0, origin = 0, written = 0, taken = 0;
};

}  // namespace neko
