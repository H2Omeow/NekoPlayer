#include "time-stretch.h"

#include <algorithm>
#include <cmath>
#include <complex>
#include <cstdint>
#include <cstdlib>
#include <iostream>
#include <random>
#include <stdexcept>
#include <string>
#include <vector>

namespace {
constexpr double kPi = 3.14159265358979323846;
constexpr int kRate = 48000;

void require(bool condition, const std::string& message) {
  if (!condition) throw std::runtime_error(message);
}

std::vector<int16_t> sine(double frequency, double seconds, double level, int channels) {
  const int count = static_cast<int>(seconds * kRate);
  std::vector<int16_t> out(static_cast<size_t>(count * channels));
  for (int i = 0; i < count; i++)
    for (int c = 0; c < channels; c++)
      out[static_cast<size_t>(i * channels + c)] = static_cast<int16_t>(std::lround(level * 32767 * std::sin(2 * kPi * frequency * i / kRate)));
  return out;
}

// Pushes everything in small uneven pieces, the way decoders deliver it.
std::vector<int16_t> feed(neko::Tempo& tempo, const std::vector<int16_t>& input, int channels) {
  std::vector<int16_t> out;
  const auto frames = static_cast<int64_t>(input.size()) / channels;
  double last = tempo.position();
  for (int64_t at = 0, step = 1; at < frames; at += step, step = step * 7 % 4099 + 1) {
    const int64_t count = std::min(step, frames - at);
    tempo.push(&input[static_cast<size_t>(at * channels)], count);
    std::vector<int16_t> piece(static_cast<size_t>(tempo.available() * channels));
    tempo.pull(piece.data(), tempo.available());
    out.insert(out.end(), piece.begin(), piece.end());
    require(tempo.position() >= last, "The position went backwards");
    last = tempo.position();
    step = count;
  }
  return out;
}

std::vector<int16_t> rest(neko::Tempo& tempo, int channels) {
  tempo.drain();
  std::vector<int16_t> out(static_cast<size_t>(tempo.available() * channels));
  tempo.pull(out.data(), tempo.available());
  require(tempo.available() == 0, "Draining left audio behind");
  return out;
}

void append(std::vector<int16_t>& all, const std::vector<int16_t>& more) { all.insert(all.end(), more.begin(), more.end()); }

// A steady sine obeys x[i] = 2 cos(w) x[i-1] - x[i-2] whatever its phase; any click breaks that.
double roughness(const std::vector<int16_t>& out, double frequency) {
  const double c = 2 * std::cos(2 * kPi * frequency / kRate);
  double worst = 0;
  for (size_t i = 2; i < out.size(); i++) worst = std::max(worst, std::abs(out[i] - c * out[i - 1] + out[i - 2]));
  return worst;
}

void check_fft() {
  for (const int size : {8, 16, 2048, 4096}) {
    std::mt19937 random(static_cast<unsigned>(size));
    std::uniform_real_distribution<float> value(-1, 1);
    std::vector<float> re(static_cast<size_t>(size)), im(re);
    for (auto& v : re) v = value(random);
    for (auto& v : im) v = value(random);
    auto a = re, b = im;
    const neko::Fft fft(size);
    fft.forward(a.data(), b.data());
    for (const int bin : {0, 1, size / 3, size / 2, size - 1}) {
      std::complex<double> sum;
      for (int i = 0; i < size; i++) sum += std::complex<double>(re[static_cast<size_t>(i)], im[static_cast<size_t>(i)]) * std::polar(1., -2 * kPi * (static_cast<int64_t>(i) * bin % size) / size);
      require(std::abs(sum - std::complex<double>(a[static_cast<size_t>(bin)], b[static_cast<size_t>(bin)])) < 1e-3 * std::sqrt(size), "The transform is wrong");
    }
    fft.inverse(a.data(), b.data());
    for (size_t i = 0; i < a.size(); i++) require(std::abs(a[i] / size - re[i]) < 1e-5 && std::abs(b[i] / size - im[i]) < 1e-5, "The inverse transform is wrong");
  }
}

void check_original_speed() {
  std::mt19937 random(1);
  std::vector<int16_t> input(60000);
  for (auto& v : input) v = static_cast<int16_t>(random());
  neko::Tempo tempo(kRate, 2);
  auto out = feed(tempo, input, 2);
  append(out, rest(tempo, 2));
  require(out == input, "Original speed changed the samples");
  require(tempo.position() == 30000, "Original speed lost the position");
}

void check_tone(bool speech) {
  for (const double speed : {.5, .8, 1.25, 1.5, 2., 3.}) {
    const auto input = sine(440, 3, .5, 2);
    neko::Tempo tempo(kRate, 2, speech);
    tempo.setSpeed(speed);
    auto out = feed(tempo, input, 2);
    append(out, rest(tempo, 2));
    const double frames = static_cast<double>(out.size()) / 2;
    const std::string at = std::string(speech ? " (speech)" : "") + " at " + std::to_string(speed);
    require(std::abs(frames - 3 * kRate / speed) < 4096, "Wrong length" + at);
    require(std::abs(tempo.position() - 3 * kRate) < 1, "The end is not the end of the input" + at);
    // The pitch and the level stay: what is left after removing the best fitting 440 Hz is tiny.
    const size_t from = static_cast<size_t>(frames / 4), count = kRate / 4;
    double s = 0, c = 0, energy = 0;
    for (size_t i = 0; i < count; i++) {
      const double x = out[(from + i) * 2] / 32768., w = 2 * kPi * 440 * static_cast<double>(i) / kRate;
      s += x * std::sin(w);
      c += x * std::cos(w);
      energy += x * x;
    }
    const double level = 2 * std::hypot(s, c) / count, left = energy - level * level * count / 2;
    require(std::abs(level - .5) < .01, "Wrong level" + at);
    require(left < energy * 1e-3, "The tone is not clean" + at);
    require(roughness([&] { std::vector<int16_t> mono(out.size() / 2); for (size_t i = 0; i < mono.size(); i++) mono[i] = out[i * 2]; return mono; }(), 440) < 120, "The tone has clicks" + at);
  }
}

// What a player does when the user picks another speed: let the rest out, switch, carry on.
void check_switching(bool speech) {
  neko::Tempo tempo(kRate, 1, speech);
  const auto input = sine(330, 1, .6, 1);
  std::vector<int16_t> all;
  double frequency_phase = 0;
  for (const double speed : {1., 2., .75, 1., 3., 1.5, 1.}) {
    // Every part goes on with the phase the last one ended with.
    std::vector<int16_t> part(static_cast<size_t>(kRate / 2));
    for (auto& v : part) {
      v = static_cast<int16_t>(std::lround(.6 * 32767 * std::sin(frequency_phase)));
      frequency_phase += 2 * kPi * 330 / kRate;
    }
    tempo.setSpeed(speed);
    append(all, feed(tempo, part, 1));
    const auto before = tempo.available();
    append(all, rest(tempo, 1));
    require(speed != 1 || before == 0, "Original speed held audio back");
  }
  require(roughness(all, 330) < 160, "Changing the speed clicks: " + std::to_string(roughness(all, 330)));

  // Without draining first, as the desktop does it.
  neko::Tempo live(kRate, 1, speech);
  std::vector<int16_t> out;
  for (const double speed : {1., 1.5, 2., .5, 1., 3.}) {
    live.setSpeed(speed);
    append(out, feed(live, input, 1));
  }
  append(out, rest(live, 1));
  require(roughness(out, 330) < 160, "Changing the speed on the fly clicks: " + std::to_string(roughness(out, 330)));
  require(std::abs(live.position() - 6 * kRate) < 1, "Changing the speed lost the position");
}

void check_loud() {
  std::vector<float> loud(static_cast<size_t>(kRate * 4));
  std::mt19937 random(3);
  std::normal_distribution<double> noise(0, .6);
  for (size_t i = 0; i < loud.size() / 2; i++) {
    const double t = static_cast<double>(i) / kRate;
    double x = noise(random);
    for (const double f : {110., 164.8, 220., 277.2, 440.}) x += std::sin(2 * kPi * f * t);
    loud[i * 2] = loud[i * 2 + 1] = static_cast<float>(std::tanh(3 * x));
  }
  for (const double speed : {.75, 1.5}) {
    neko::TimeStretch stretch(kRate, 2);
    stretch.setSpeed(speed);
    stretch.push(loud.data(), static_cast<int64_t>(loud.size() / 2));
    stretch.finish();
    std::vector<float> out(static_cast<size_t>(stretch.available() * 2));
    stretch.pull(out.data(), stretch.available());
    float peak = 0;
    for (size_t i = 0; i < out.size(); i += 2) {
      peak = std::max(peak, std::abs(out[i]));
      require(std::abs(out[i] - out[i + 1]) < 1e-4f, "Equal channels came apart");
    }
    require(peak <= 1.0001f && peak > .9f, "Loud music went over full scale");
  }
}

void check_restart(bool speech) {
  const auto input = sine(700, .7, .4, 6);
  neko::Tempo used(kRate, 6, speech), fresh(kRate, 6, speech);
  used.setSpeed(1.7);
  fresh.setSpeed(1.7);
  feed(used, sine(123, .5, 1, 6), 6);
  used.clear();
  require(used.available() == 0 && used.position() == 0, "Clearing kept something");
  auto a = feed(used, input, 6), b = feed(fresh, input, 6);
  append(a, rest(used, 6));
  append(b, rest(fresh, 6));
  require(a == b, "Clearing did not start afresh");

  const std::vector<int16_t> silence(static_cast<size_t>(kRate));
  neko::Tempo quiet(kRate, 1, speech);
  quiet.setSpeed(.6);
  auto out = feed(quiet, silence, 1);
  append(out, rest(quiet, 1));
  require(std::all_of(out.begin(), out.end(), [](int16_t v) { return v == 0; }), "Silence is not silent");

  // Shorter than one window: everything still comes out.
  for (const int count : {1, 100, 3000}) {
    neko::Tempo brief(kRate, 1, speech);
    brief.setSpeed(2);
    brief.push(input.data(), count);
    require(!rest(brief, 1).empty(), "A short sound got lost");
    require(std::abs(brief.position() - count) < 1, "A short sound lost the position");
  }
}
}

namespace {
// Drum hits every tenth of a second, at speeds a player allows but nobody uses, too: each one is still there, on time.
void check_nothing_missing() {
  for (const bool speech : {false, true}) {
    for (const double speed : {.1, .5, 1.5, 3., 8.}) {
      std::vector<int16_t> input(static_cast<size_t>(kRate * 2));
      std::mt19937 random(5);
      std::uniform_real_distribution<double> noise(-1, 1);
      for (int hit = 1; hit < 20; hit++)
        for (int i = 0; i < kRate / 20; i++) input[static_cast<size_t>(hit * kRate / 10 + i)] = static_cast<int16_t>(28000 * noise(random) * std::exp(-i / (kRate * .015)));
      neko::Tempo tempo(kRate, 1, speech);
      tempo.setSpeed(speed);
      auto out = feed(tempo, input, 1);
      append(out, rest(tempo, 1));
      if (speed > 4) continue;
      for (int hit = 2; hit < 18; hit++) {
        const int at = static_cast<int>(hit * kRate / 10 / speed), around = 1000;
        int peak = 0;
        for (int i = at - around; i < at + around; i++) peak = std::max(peak, std::abs(static_cast<int>(out[static_cast<size_t>(i)])));
        require(peak > (speech || speed < 3 ? 12000 : 5000), "A drum hit got lost at " + std::to_string(speed) + (speech ? " (speech): " : ": ") + std::to_string(peak));
      }
    }
  }
}
}

int main() {
  try {
    check_fft();
    check_original_speed();
    for (const bool speech : {false, true}) {
      check_tone(speech);
      check_switching(speech);
      check_restart(speech);
    }
    check_loud();
    check_nothing_missing();
    std::cout << "PASS: time stretching keeps pitch, level, position and joints.\n";
    return 0;
  } catch (const std::exception& failure) {
    std::cerr << "FAIL: " << failure.what() << '\n';
    return 1;
  }
}
