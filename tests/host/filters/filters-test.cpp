// The TG filter's modes on the host: see filters-test.sh
#define _USE_MATH_DEFINES
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <complex>
#include <chrono>
#define PluginFx PluginFxBase
#include "PluginFxBase.h"
#undef PluginFx
#include "tgfilter.h"

// the layout as before: Dexed's members after its filter do not move
static_assert(sizeof(PluginFx) == sizeof(PluginFxBase), "PluginFx's size changed");

// a TG's filter as Dexed has it (Dexed::getSamples, setFilterMode ...)
struct Filter {
	PluginFx fx;
	PluginFxNL nl;
	float &Cutoff = fx.Cutoff, &Reso = fx.Reso, &Gain = fx.Gain, &Drive = nl.Drive;
	uint8_t &Output = nl.Output, &Poles = nl.Poles;
	void init(float sr) { fx.init(sr); nl.init(sr); }
	void setMode(uint8_t m) { nl.Want = m > 2 ? 0 : m; }
	void process(float *buf, uint16_t n) {
		if (nl.Want != fx.Mode) {		// (taken at a block's start)
			if (nl.Want == 0) fx.clearFilter();
			nl.reset(); fx.Mode = nl.Want;
		}
		fx.process(buf, n); if (fx.Mode != 0) nl.process(fx, buf, n);
	}
};

typedef std::complex<double> cx;
static int failures;
static void check(bool ok, const char *what) {
	if (!ok) { printf("FAILED: %s\n", what); failures++; }
}

static unsigned seed = 1;
static float rnd(void) {		// -1 to 1
	seed = seed * 1664525u + 1013904223u;
	return (int32_t) seed / 2147483648.0f;
}

static const float Rate = 48000;
static const int N = 64;

// the mapping the modes use (PluginFx::nlTargets)
static double logsc(double p, double lo, double hi) {
	return ((exp(p * log(20.0)) - 1) / 19) * (hi - lo) + lo;
}
static double cutoff_g(float c) {
	double fc = logsc(c, 60, 19000);
	if (fc > 0.45 * Rate) fc = 0.45 * Rate;
	return tan(M_PI * fc / Rate);
}
static double reso_m(float r) {
	double rr = (0.991 - logsc(1 - r, 0, 0.991)) / 0.991;
	double t = r > 0.85 ? (r - 0.85) / 0.15 : 0;
	return (3.5 * rr + 0.9 * t * t) / 4;
}

// a sine's level and phase through the filter, once settled
static cx measure(Filter &fx, double f, float level) {
	float buf[N];
	double w = 2 * M_PI * f / Rate;
	long n = 0;
	int settle = (int) (Rate * 0.5) / N, blocks = (int) (Rate * 0.25) / N;
	cx acc = 0;
	for (int b = 0; b < settle + blocks; b++) {
		for (int i = 0; i < N; i++) buf[i] = level * sin(w * (n + i));
		fx.process(buf, N);
		if (b >= settle)
			for (int i = 0; i < N; i++) acc += (double) buf[i] * std::polar(1.0, -w * (n + i));
		n += N;
	}
	return acc * 2.0 / (double) (blocks * N) / (double) level * cx(0, 1);
}

static cx dcblock(double f) {
	double r = 1.0 - 126.0 / Rate;
	cx z = std::polar(1.0, 2 * M_PI * f / Rate);
	return (1.0 - 1.0 / z) / (1.0 - r / z);
}

static void classic_identity(void) {
	Filter a; PluginFxBase b;
	a.init(Rate); b.init(Rate);
	float x[N], y[N];
	long differ = 0;
	for (int blk = 0; blk < 20000; blk++) {
		if (blk % 100 == 0) {
			// (not the gain: how it moves is meant to differ, in 5 ms and not a step at each zero crossing)
			float c = blk % 700 == 0 ? 1.0f : (rnd() + 1) / 2, r = (rnd() + 1) / 2;
			a.Cutoff = b.Cutoff = c; a.Reso = b.Reso = r;
		}
		for (int i = 0; i < N; i++) x[i] = y[i] = rnd() * 0.7f;
		a.process(x, N); b.process(y, N);
		differ += memcmp(x, y, sizeof x) != 0;
	}
	printf("classic: %ld of 20000 blocks differ from the filter before the patch\n", differ);
	check(differ == 0, "the classic filter's output changed");
}

// back to the classic from a nonlinear mode: as a classic filter cleared
// then (its state from before the other mode is not played on)
static void back_to_classic(void) {
	for (int mode = 1; mode <= 2; mode++) {
		Filter a, b;
		a.init(Rate); b.init(Rate);
		a.Cutoff = b.Cutoff = 0.4f; a.Reso = b.Reso = 0.9f;
		float x[N], y[N];
		long differ = 0;
		for (int blk = 0; blk < 600; blk++) {
			if (blk == 100) a.setMode(mode);
			if (blk == 300) { a.setMode(0); b.fx.clearFilter(); }
			for (int i = 0; i < N; i++) x[i] = y[i] = rnd() * (blk < 100 ? 0.9f : 0.2f);
			a.process(x, N); b.process(y, N);
			if (blk >= 300) differ += memcmp(x, y, sizeof x) != 0;
		}
		printf("back to the classic from mode %d: %ld of 300 blocks differ from one cleared then\n", mode, differ);
		check(differ == 0, "back to the classic: its old state played on");
	}
}

static void response(int mode, int out, float cutoff, float reso) {
	Filter fx; fx.init(Rate);
	fx.Cutoff = cutoff; fx.Reso = reso; fx.Drive = 0;
	fx.setMode(mode);
	if (mode == 1) fx.Output = out; else fx.Poles = out;
	double g = cutoff_g(cutoff), m = reso_m(reso);
	double worst = 0;
	static const double F[] = { 200, 500, 1000, 2000, 4000, 8000, 12000, 16000 };
	for (double f : F) {
		cx s = cx(0, tan(M_PI * f / Rate) / g), h;
		if (mode == 1) {
			double k = 2 - 2 * m;
			cx den = s * s + k * s + 1.0;
			h = out == 0 ? 1.0 / den : out == 1 ? s / den : out == 2 ? s * s / den : (s * s + 1.0) / den;
		} else {
			double k = 4 * m;
			cx p = 1.0 / (1.0 + s);
			h = pow(p, out) / (1.0 + k * pow(p, 4)) * (1 + 0.5 * k);
		}
		h *= dcblock(f);
		cx m = measure(fx, f, 1e-3f);
		double dB = 20 * log10(abs(m) / abs(h));
		// (only where the expected level is above -60 dB: else the noise)
		if (abs(h) > 1e-3 && fabs(dB) > worst) worst = fabs(dB);
	}
	char what[100];
	snprintf(what, sizeof what, "%s %s %d cutoff %.2f reso %.2f: %.3f dB from the linear response at worst",
		 mode == 1 ? "svf" : "ladder", mode == 1 ? "output" : "poles", out, cutoff, reso, worst);
	printf("%s\n", what);
	check(worst < 0.1, what);
}

// After an impulse, at full resonance: rings on at a level, never runs away
static void oscillation(int mode, float drive) {
	Filter fx; fx.init(Rate);
	fx.Cutoff = 0.5f; fx.Reso = 1; fx.Drive = drive;
	fx.setMode(mode);
	float buf[N];
	double peak = 0, rms = 0;
	int blocks = (int) (Rate * 4) / N;
	for (int b = 0; b < blocks; b++) {
		memset(buf, 0, sizeof buf);
		if (b == 0) buf[0] = 0.1f;
		fx.process(buf, N);
		if (b >= blocks - (int) Rate / N)
			for (int i = 0; i < N; i++) { rms += buf[i] * buf[i]; if (fabsf(buf[i]) > peak) peak = fabsf(buf[i]); }
	}
	rms = sqrt(rms / Rate);
	char what[100];
	snprintf(what, sizeof what, "%s drive %.2f, full resonance: rings at %.3f rms, peak %.3f after 3 s",
		 mode == 1 ? "svf" : "ladder", drive, rms, peak);
	printf("%s\n", what);
	check(rms > 0.04 && peak < 4, what);
}

static void stability(int mode) {
	Filter fx; fx.init(Rate);
	fx.setMode(mode);
	float buf[N];
	double peak = 0;
	bool finite = true;
	for (int b = 0; b < 200000; b++) {
		if (b % 37 == 0) {
			fx.Cutoff = (rnd() + 1) / 2; fx.Reso = (rnd() + 1) / 2; fx.Drive = (rnd() + 1) / 2;
			if (b % 3 == 0) fx.Reso = 1;
			if (b % 5 == 0) fx.Cutoff = 1;
			if (b % 7 == 0) fx.Drive = 0;
			fx.Output = (b / 37) % 4; fx.Poles = 1 + (b / 37) % 4;
		}
		float level = b % 1000 < 100 ? 4 : b % 1000 < 500 ? 1 : 0;
		for (int i = 0; i < N; i++) buf[i] = rnd() * level;
		fx.process(buf, N);
		for (int i = 0; i < N; i++) {
			if (!std::isfinite(buf[i])) finite = false;
			else if (fabsf(buf[i]) > peak) peak = fabsf(buf[i]);
		}
	}
	char what[100];
	snprintf(what, sizeof what, "%s, settings at random, input to 4: %s, peak %.1f",
		 mode == 1 ? "svf" : "ladder", finite ? "finite" : "NOT FINITE", peak);
	printf("%s\n", what);
	check(finite && peak < 200, what);
}

static void bench(int mode, const char *name) {
	Filter fx; fx.init(Rate);
	fx.Cutoff = 0.6f; fx.Reso = 0.5f; fx.Drive = 0.3f;
	fx.setMode(mode);
	float buf[N];
	for (int i = 0; i < N; i++) buf[i] = rnd() * 0.5f;
	int blocks = 200000;
	auto t0 = std::chrono::steady_clock::now();
	for (int b = 0; b < blocks; b++) { buf[b % N] = rnd() * 0.5f; fx.process(buf, N); }
	double ns = std::chrono::duration<double, std::nano>(std::chrono::steady_clock::now() - t0).count();
	printf("cost on the host: %-8s %.2f ns a sample (%.0f)\n", name, ns / blocks / N, buf[0] * 0.0);
}

int main(void) {
	classic_identity();
	back_to_classic();
	for (int out = 0; out < 4; out++) response(1, out, 0.5f, 0.0f);
	response(1, 0, 0.3f, 0.6f); response(1, 1, 0.8f, 0.85f); response(1, 2, 0.4f, 0.8f);
	for (int poles = 1; poles <= 4; poles++) response(2, poles, 0.5f, 0.0f);
	response(2, 4, 0.3f, 0.6f); response(2, 4, 0.8f, 0.85f); response(2, 2, 0.6f, 0.8f);
	for (int mode = 1; mode <= 2; mode++) {
		oscillation(mode, 0); oscillation(mode, 0.5f); oscillation(mode, 1);
		stability(mode);
	}
	bench(0, "classic"); bench(1, "svf"); bench(2, "ladder");
	if (failures) { printf("FAILED: %d\n", failures); return 1; }
	printf("PASSED\n");
	return 0;
}
