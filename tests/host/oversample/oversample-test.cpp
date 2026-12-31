// The oversampled TGs on the host: see oversample-test.sh
#define _USE_MATH_DEFINES
#include <math.h>
#include <stdio.h>
#include <string.h>
#include <complex>
#include <vector>
#include <algorithm>
#include "dexed.h"

typedef std::vector<float> Sound;
static const int Rate = 48000;
static int failures;
static void check(bool ok, const char *what) {
	printf("%s: %s\n", ok ? "ok" : "FAILED", what);
	if (!ok) failures++;
}
static double dB(double x) { return 20 * log10(x + 1e-12); }

struct TG : Dexed {
	TG(int over, int notes = 8) : Dexed(notes, Rate, over) {
		activate(); setGain(1); setFilterCutoff(1); setEngineType(0); setPhaseMode(PhaseSync);
	}
	using Dexed::getSamples;
	void voice(const uint8_t *v) { loadVoiceParameters((uint8_t *) v); setOPAll(0x3f); float b[64]; getSamples(b, 64); }
	Sound play(int frames) {
		Sound x((frames + 63) / 64 * 64);
		for (size_t i = 0; i < x.size(); i += 64) getSamples(&x[i], 64);
		return x;
	}
};

// A voice: operators 1 (heard) and 2 (into it), algorithm 1, the rest silent
struct Voice {
	uint8_t v[156];
	Voice(int level2 = 0, int feedback = 0) {
		memset(v, 0, sizeof v);
		for (int op = 0; op < 6; op++) {
			uint8_t *o = v + op * 21;
			memset(o, 99, 7);
			o[18] = 1; o[20] = 7;
		}
		memset(v + 126, 99, 4); memset(v + 130, 50, 4);
		v[5 * 21 + 16] = 99; v[4 * 21 + 16] = level2;
		v[135] = feedback; v[136] = 1; v[144] = 24;
	}
	uint8_t *op(int n) { return v + (6 - n) * 21; }
};

// a sine's level in x (from, n samples)
static double level(const Sound &x, double f, size_t from, size_t n) {
	std::complex<double> a = 0;
	for (size_t i = 0; i < n; i++)
		a += (0.5 - 0.5 * cos(2 * M_PI * i / n)) * (double) x[from + i] * std::polar(1.0, -2 * M_PI * f * i / Rate);
	return 4 * std::abs(a) / n;
}

// Of a steady tone at f: its harmonics' power below 18 kHz (each taken out by
// fitting it), and what is left there
static void parts(const Sound &x, double f, double &harmonics, double &rest, std::vector<double> *each = 0) {
	const size_t N = 8192;
	std::vector<std::complex<double>> s(N);
	size_t from = x.size() - N;
	for (size_t i = 0; i < N; i++) {	// (Blackman-Harris: 92 dB down off a line)
		double t = 2 * M_PI * i / N;
		s[i] = x[from + i] * (0.35875 - 0.48829 * cos(t) + 0.14128 * cos(2 * t) - 0.01168 * cos(3 * t));
	}
	for (size_t i = 1, j = 0; i < N; i++) {	// an FFT
		size_t b = N >> 1;
		for (; j & b; b >>= 1) j ^= b;
		j ^= b;
		if (i < j) std::swap(s[i], s[j]);
	}
	for (size_t len = 2; len <= N; len <<= 1)
		for (size_t i = 0; i < N; i += len)
			for (size_t k = 0; k < len / 2; k++) {
				std::complex<double> u = s[i + k], w = s[i + k + len / 2] * std::polar(1.0, -2 * M_PI * k / len);
				s[i + k] = u + w; s[i + k + len / 2] = u - w;
			}
	harmonics = rest = 1e-20;
	if (each) each->assign((size_t) (18000 / f) + 1, 1e-20);
	for (size_t i = 6; i < N * 18000 / Rate; i++) {
		double at = (double) i * Rate / N, h = floor(at / f + 0.5);
		double p = std::norm(s[i]) / N;
		if (h >= 1 && fabs(at - h * f) < 5.0 * Rate / N) {
			harmonics += p;
			if (each && h < each->size()) (*each)[(size_t) h] += p;
		} else
			rest += p;
	}
}

// 300 blocks of 1 to 70 frames through CHalving's DownTwo and Down, and through DownPlain
template <unsigned N> static bool two_as_plain() {
	CHalving<N> two[2], one, plain[2];
	for (auto *h : { &two[0], &two[1], &one, &plain[0], &plain[1] }) h->Clear();
	float c[N];
	uint32_t r = N;
	auto chance = [&] { r = r * 1664525 + 1013904223; return (int32_t) r / 2147483648.0f; };
	for (unsigned k = 0; k < N; k++) c[k] = (k + 0.5f + 0.3f * chance()) / N;
	bool same = true;
	for (unsigned b = 0; b < 300; b++) {
		const unsigned n = b % 70 + 1;
		float in[2][140], out[2][70], alone[70], want[2][70];
		for (auto &x : in) for (float &f : x) f = b % 90 < 80 ? chance() : 0;
		if (n >= (N + 1) / 2) CHalving<N>::DownTwo(c, two[0], two[1], in[0], in[1], out[0], out[1], n);
		else for (int k = 0; k < 2; k++) two[k].Down(c, in[k], out[k], n);
		one.Down(c, in[0], alone, n);
		for (int k = 0; k < 2; k++) {
			plain[k].DownPlain(c, in[k], want[k], n);
			same = same && !memcmp(want[k], out[k], n * sizeof(float));
		}
		same = same && !memcmp(want[0], alone, n * sizeof(float));
	}
	return same;
}

static double pitch(int note) { return 440 * pow(2, (note - 69) / 12.0); }

int main() {
	char what[200];

	// the way down: a sine through it, at each factor
	double pass = 0, fold[6] = { 0 };
	for (int lg = 1; lg <= 5; lg++) {
		const double high = Rate << lg;
		auto through = [&](double f) {
			CDownsample down;
			const int n = 64 * 40;
			Sound out(n), work(64 << lg);
			double phase = 0;
			for (int i = 0; i < n; i += 64) {
				for (float &w : work) { w = sin(2 * M_PI * phase); phase += f / high; phase -= floor(phase); }
				down.Process(&work[0], &out[i], 64, 1 << lg);
			}
			double e = 0, m = 0;
			for (int i = n / 2; i < n; i++) { e += out[i] * out[i]; m = std::max(m, (double) fabsf(out[i])); }
			return std::make_pair(sqrt(2 * e / (n / 2)), m);
		};
		for (double f : { 500.0, 5000.0, 12000.0, 19900.0 }) pass = std::max(pass, fabs(dB(level([&] {
			CDownsample down;
			Sound out(4800 / 64 * 64), work(64 << lg);
			double phase = 0;
			for (size_t i = 0; i < out.size(); i += 64) {
				for (float &w : work) { w = sin(2 * M_PI * phase); phase += f / high; phase -= floor(phase); }
				down.Process(&work[0], &out[i], 64, 1 << lg);
			}
			return out;
		}(), f, 1600, 2880))));
		// what would land on 0 to 20 kHz: round every multiple of 48 kHz
		for (int k = 1; k <= 1 << (lg - 1); k++)
			for (double off : { -20000.0, -13000.0, -700.0, 700.0, 9000.0, 20000.0 })
				if (k * 48000 + off < high / 2) fold[lg] = std::max(fold[lg], through(k * 48000 + off).second);
	}
	// two sounds at once, the stages one behind the other: as each alone, a section after another, to the bit
	check(two_as_plain<7>() && two_as_plain<3>() && two_as_plain<2>() && two_as_plain<1>(), "the way down of two at once: the same samples as the plain way's");
	bool same = true;
	for (int lg = 1; lg <= 5; lg++) {
		CDownsample one, two[2];
		uint32_t r = lg;
		for (int b = 0; b < 50; b++) {
			Sound work[3], out[3];
			for (Sound &s : work) s.resize(64 << lg);
			for (Sound &s : out) s.resize(64);
			for (float &w : work[0]) r = r * 1664525 + 1013904223, w = (int32_t) r / 2147483648.0f;
			for (size_t i = 0; i < work[0].size(); i++) work[1][i] = -0.7f * work[0][i], work[2][i] = work[0][i];
			CDownsample::ProcessTwo(two[0], two[1], &work[0][0], &work[1][0], &out[0][0], &out[1][0], 64, 1 << lg);
			one.Process(&work[2][0], &out[2][0], 64, 1 << lg);
			same = same && out[0] == out[2] && out[1] != out[2];
		}
	}
	check(same, "the way down of one sound, 2x to 32x: the same samples as beside another");
	snprintf(what, sizeof what, "the way down: 0.5 to 19.9 kHz within %.4f dB", pass);
	check(pass < 0.01, what);
	for (int lg = 1; lg <= 5; lg++) {
		snprintf(what, sizeof what, "%2dx: what folds onto 0-20 kHz %.1f dB down", 1 << lg, -dB(fold[lg]));
		check(dB(fold[lg]) < (lg == 5 ? -94 : -100), what);
	}

	// a plain sine: the same pitch and level (a low note too: its step at a
	// high rate is a few hundred, so it cannot simply be summed)
	for (int note : { 21, 60, 100 }) {
		double most = 0, worst = 0;
		for (int over = 2; over <= 32; over *= 2) {
			TG a(1), b(over);
			Voice v;
			a.voice(v.v); b.voice(v.v);
			a.keydown(note, 100); b.keydown(note, 100);
			Sound x = a.play(Rate), y = b.play(Rate);
			// the phase between them, early and late: the pitch's difference
			auto phase = [&](size_t at) {
				std::complex<double> p = 0, q = 0;
				for (int i = 0; i < 9600; i++) {
					std::complex<double> r = std::polar(0.5 - 0.5 * cos(2 * M_PI * i / 9600), -2 * M_PI * pitch(note) * i / Rate);
					p += r * (double) x[at + i]; q += r * (double) y[at + i];
				}
				worst = std::max(worst, fabs(dB(std::abs(q) / std::abs(p))));
				return std::arg(q / p);
			};
			double turn = fabs(phase(Rate - 9600) - phase(4800)) / (2 * M_PI);
			most = std::max(most, turn / ((Rate - 14400.0) / Rate * pitch(note)) * 1200 / log(2));
		}
		snprintf(what, sizeof what, "note %d: within %.5f cents and %.4f dB of 1x at every factor", note, most, worst);
		check(most < 0.002 && worst < 0.02, what);	// (the DC filter's own gain is 0.011 dB less at 48 kHz)
	}

	// an envelope that moves all the while: the same levels, block by block
	{
		Voice v(80, 3);
		v.op(1)[0] = 60; v.op(1)[1] = 50; v.op(1)[2] = 40; v.op(1)[3] = 45; v.op(1)[5] = 80; v.op(1)[6] = 60; v.op(1)[7] = 0;
		double worst = 0;
		Sound x;
		for (int over = 1; over <= 32; over *= 2) {
			TG a(over);
			a.voice(v.v);
			a.keydown(72, 100);
			Sound y = a.play(Rate / 2);
			a.keyup(72);
			Sound z = a.play(Rate / 2);
			y.insert(y.end(), z.begin(), z.end());
			if (over == 1) { x = y; continue; }
			for (size_t i = 480; i + 960 <= x.size(); i += 960) {
				double p = 0, q = 0;
				for (int j = 0; j < 960; j++) { p += x[i + j] * x[i + j]; q += y[i + j] * y[i + j]; }
				if (p > 1e-5) worst = std::max(worst, fabs(10 * log10(q / p)));
			}
		}
		snprintf(what, sizeof what, "an envelope up and down: within %.3f dB of 1x, 20 ms by 20 ms", worst);
		check(worst < 0.25, what);
	}

	// aliasing: a high note with much modulation. The harmonics stay, the
	// rest goes
	{
		const int note = 91;
		double rest[6], harmonic[6];
		for (int lg = 0; lg <= 5; lg++) {
			TG a(1 << lg);
			Voice v(88);
			v.op(2)[18] = 3;
			a.voice(v.v);
			a.keydown(note, 100);
			parts(a.play(Rate / 2), pitch(note), harmonic[lg], rest[lg]);
		}
		for (int lg = 0; lg <= 5; lg++) {
			double r = 10 * log10(rest[lg] / harmonic[lg]);
			snprintf(what, sizeof what, "%2dx: what is not a harmonic %.1f dB below them, the harmonics %+.2f dB from 32x's",
				 1 << lg, -r, 10 * log10(harmonic[lg] / harmonic[5]));
			check(lg == 0 ? r > -45 : r < (lg == 1 ? -40 : lg == 2 ? -62 : -72), what);
		}
	}

	// the feedback: as late as at 1x, so each harmonic as at 1x
	for (int fb : { 5, 6 }) {
		const int note = 57;
		std::vector<double> one;
		double worst = 0, h, r;
		for (int lg = 0; lg <= 5; lg++) {
			TG a(1 << lg);
			Voice v(0, fb);
			v.v[134] = 31;			// (algorithm 32: operator 6 heard, its feedback on)
			v.op(1)[16] = 0; v.op(6)[16] = 99;
			a.voice(v.v);
			a.keydown(note, 127);
			std::vector<double> each;
			parts(a.play(Rate / 2), pitch(note), h, r, &each);
			if (lg == 0) { one = each; continue; }
			// (above, 1x's own aliases fall on its harmonics)
			for (size_t k = 1; k * pitch(note) < 11000; k++)
				if (one[k] > 1e-6 * one[1]) worst = std::max(worst, fabs(10 * log10(each[k] / one[k])));
		}
		snprintf(what, sizeof what, "feedback %d: every harmonic to 60 dB down (to 11 kHz) within %.2f dB of 1x's", fb, worst);
		check(worst < 0.3, what);
	}

	// anything: random voices, waves, algorithms, engines and changes, with
	// the overdrive and the filters: finite, bounded, and silent at the end
	{
		uint32_t s = 12345;
		auto rnd = [&](uint32_t n) { s ^= s << 13; s ^= s >> 17; s ^= s << 5; return s % n; };
		static const uint8_t OpTop[21] = { 100, 100, 100, 100, 100, 100, 100, 100, 100, 100, 100, 4, 4, 8, 4, 8, 100, 2, 32, 100, 15 };
		static const uint8_t Top[19] = { 100, 100, 100, 100, 100, 100, 100, 100, 32, 8, 2, 100, 100, 100, 100, 2, 6, 8, 49 };
		FmCore::ExtAlgorithm ext = { 3, {	// two loops, one of three operators, and what they modulate
			{ 3, 1, 2, 2, 5, 0, { 0, 1, 2 }, { 0, 0, 0 } }, { 1, 1, 4, 4, 8, 0, { 3 }, { 1 } },
			{ 2, 1, 1, 0, 4, 1, { 4, 5 }, { 1, 2 } } } };
		check(FmCore::set_extended(40, &ext), "a script's algorithm set");
		std::vector<float> amps(20, 0.5f);
		FmOpKernel::build_table(0, &amps[0], NULL, 20);
		FmOpKernel::build_table(1, &amps[0], NULL, 3);
		bool finite = true, bounded = true, silent = true;
		int bad = 0;
		for (int t = 0; t < 120; t++) {
			TG a(2 << t % 5, 4);
			uint8_t v[156];
			for (int op = 0; op < 6; op++)
				for (int i = 0; i < 21; i++) v[op * 21 + i] = rnd(OpTop[i]);
			for (int i = 0; i < 19; i++) v[126 + i] = rnd(Top[i]);
			for (int op = 0; op < 6; op++) { v[op * 21 + 3] = 60 + rnd(40); v[op * 21 + 7] = 0; }
			if (t % 6 == 5) v[134] = 40;
			a.setEngineType(t % 4 == 3 ? 1 + rnd(2) : 0);
			a.voice(v);
			if (t % 3)
				for (int op = 0; op < 6; op++) {
					uint8_t e[OP_EXT_SIZE] = { 0 };
					e[0] = rnd(3) ? rnd(12) : 16 + rnd(4);
					e[1] = rnd(100); e[2] = rnd(100); e[3] = rnd(8); e[8] = rnd(4);
					a.setOpExt(op, e);
					const int8_t slots[] = { (int8_t) rnd(2), (int8_t) (rnd(3) - 1), (int8_t) (rnd(3) - 1), (int8_t) rnd(2) }; a.setOpTables(op, slots, 4);
				}
			if (t % 7 == 1) a.setMonoMode(true);
			if (t % 5 == 1) a.setPortamento(0, 0, 40);
			if (t % 4 == 1) a.setOverdrive(rnd(41));
			if (t % 4 == 2) { a.setFilterMode(rnd(3)); a.setFilterCutoff(rnd(100) / 100.0f); a.setFilterResonance(rnd(100) / 100.0f); }
			float b[256], most = 0;
			for (int k = 0; k < 60; k++) {
				if (rnd(3) == 0) a.keydown(rnd(128), 1 + rnd(127));
				if (rnd(5) == 0) a.keyup(rnd(128));
				if (rnd(9) == 0) a.setNoteGain(rnd(128), rnd(5) / 4.0f);
				if (rnd(9) == 0) a.setPitchbend((int16_t) (rnd(16383) - 8192));
				if (rnd(9) == 0) a.setOpGain(rnd(6), rnd(199) - 99);
				if (rnd(9) == 0) a.setOpAmountOffset(rnd(6), rnd(199) - 99);
				if (rnd(15) == 0) { a.setTranspose(rnd(49)); a.doRefreshVoice(); }
				int n = 64 * (1 + rnd(4));
				a.getSamples(b, n);
				for (int i = 0; i < n; i++) { finite = finite && b[i] == b[i]; most = std::max(most, fabsf(b[i])); }
			}
			bounded = bounded && most < 40;
			a.setOverdrive(0); a.setFilterMode(0); a.setFilterCutoff(1);
			a.panic();
			Sound tail = a.play(Rate);
			float end = 0;
			for (size_t i = tail.size() - 480; i < tail.size(); i++) end = std::max(end, fabsf(tail[i]));
			if (!(end < 1e-6)) { silent = false; bad = t; }
		}
		check(finite, "random voices, engines, waves and changes: every sample a number");
		check(bounded, "... none beyond what notes can add up to");
		snprintf(what, sizeof what, "... and silence after them%s%s", silent ? "" : ": not in ", silent ? "" : std::to_string(bad).c_str());
		check(silent, what);
	}
	return failures != 0;
}
