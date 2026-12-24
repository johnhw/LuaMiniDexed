// The TG's overdrive on the host: see overdrive-test.sh
#define _USE_MATH_DEFINES
#include <math.h>
#include <stdio.h>
#include <complex>
#include <vector>
#include <algorithm>
#include "PluginFx.h"

typedef std::vector<float> Sound;
static const int N = 64;
static int failures;
static void check(bool ok, const char *what) {
	printf("%s: %s\n", ok ? "ok" : "FAILED", what);
	if (!ok) failures++;
}
static double dB(double x) { return 20 * log10(x + 1e-12); }

static Sound sine(double f, float level, int n, float rate = 48000) {
	Sound x(n);
	for (int i = 0; i < n; i++) x[i] = level * sin(2 * M_PI * f * i / rate);
	return x;
}
static void run(PluginFxDrive &d, Sound &x, size_t from = 0, size_t to = ~0u, int chunk = 128) {
	for (size_t i = from; i + chunk <= std::min(to, x.size()); i += chunk)
		if (d.active()) d.process(&x[i], chunk);
}
// a harmonic's level over the last second at 48 kHz (whole periods: f a whole number)
static double level(const Sound &x, double f) {
	std::complex<double> a = 0;
	size_t from = x.size() - 48000;
	for (size_t i = from; i < x.size(); i++) a += (double) x[i] * std::polar(1.0, -2 * M_PI * f * i / 48000);
	return 2 * std::abs(a) / 48000;
}
static float peak(const Sound &x, size_t from, size_t to) {
	float p = 0;
	for (size_t i = from; i < to; i++) p = std::max(p, fabsf(x[i]));
	return p;
}
// the largest third difference: a click stands far above a low sine's
static float jump(const Sound &x, size_t from, size_t to) {
	float p = 0;
	for (size_t i = from + 3; i < to; i++) p = std::max(p, fabsf(x[i] - 3 * x[i - 1] + 3 * x[i - 2] - x[i - 3]));
	return p;
}

int main() {
	char what[200];

	{	// off: nothing done
		PluginFxDrive d;
		d.init(48000);
		Sound x = sine(440, 0.3f, 4800), y = x;
		check(!d.active(), "off at the start");
		d.process(&y[0], 4736);
		check(x == y, "off: not a sample changed");
	}

	// a note's usual level: more drive, more harmonics, the even ones too;
	// and what is neither (aliasing) far below
	static const struct { int f, drive; double alias; } cases[] = {
		{ 110, 10, -100 }, { 110, 40, -90 }, { 441, 10, -100 }, { 441, 20, -90 }, { 441, 40, -60 },
		{ 2003, 10, -80 }, { 2003, 20, -65 }, { 2003, 40, -38 }, { 4193, 20, -42 }, { 4193, 40, -31 },
		{ 110, 60, -60 }, { 441, 60, -46 }, { 2003, 60, -35 },
	};
	for (auto &c : cases) {
		PluginFxDrive d;
		d.init(48000);
		d.Want = c.drive;
		Sound x = sine(c.f, 0.21f, 3 * 48000);
		run(d, x);
		double all = 0, mean = 0, wanted = 0;
		for (size_t i = 96000; i < x.size(); i++) mean += x[i] / 48000;
		for (size_t i = 96000; i < x.size(); i++) all += (x[i] - mean) * (x[i] - mean) / 48000;
		for (int h = 1; h * c.f < 24000; h++) wanted += pow(level(x, h * c.f), 2) / 2;
		double alias = 10 * log10(std::max(all - wanted, 1e-13) / wanted), one = level(x, c.f);
		double two = dB(level(x, 2 * c.f) / one), three = dB(level(x, 3 * c.f) / one);
		snprintf(what, sizeof what, "%d Hz at +%d dB: harmonic 2 %.1f dB, 3 %.1f dB, aliasing %.1f dB",
			 c.f, c.drive, two, three, alias);
		check(alias < c.alias && (c.drive == 10 ? two > -30 && two < -18 : two > -16 && two < -8)
		      && three > -36 && three < -12, what);
	}

	{	// comes in, moves and goes with no click: on a 110 Hz sine, no jump
		// above those of the steady sound at the most drive
		PluginFxDrive d;
		d.init(48000);
		Sound x = sine(110, 0.21f, 4 * 48000), most = x;
		d.Want = 60;
		run(d, most);
		float steady = jump(most, 48000, 4 * 48000);
		PluginFxDrive e;
		e.init(48000);
		run(e, x, 0, 24064);
		e.Want = 60; run(e, x, 24064, 48128);		// on
		e.Want = 5; run(e, x, 48128, 72192);		// down
		e.Want = 60; run(e, x, 72192, 96256);		// up
		e.Want = 0; run(e, x, 96256, 120320);		// off
		bool gone = !e.active();
		for (int i = 0; i < 400; i++) {			// a sweep from 0 and back
			e.Want = i < 200 ? i * 0.3f : (400 - i) * 0.3f;
			run(e, x, 120320 + i * 128, 120320 + (i + 1) * 128);
		}
		snprintf(what, sizeof what, "on, moved, off, swept: largest jump %.4f (steady at +60 dB: %.4f)",
			 jump(x, 0, 120320 + 400 * 128), steady);
		check(jump(x, 0, 120320 + 400 * 128) <= steady * 1.5f, what);
		check(gone, "off again: nothing more to do");
		Sound s = sine(110, 0.21f, 4 * 48000);
		check(std::equal(s.begin() + 100000, s.begin() + 120320, x.begin() + 100000), "off again: the sound untouched");
	}

	{	// a small drive is nearly nothing: continuous with off
		PluginFxDrive d;
		d.init(48000);
		d.Want = 0.1f;
		Sound x = sine(1000, 0.21f, 2 * 48000);
		run(d, x);
		snprintf(what, sizeof what, "+0.1 dB, 1 kHz: level %.2f dB, harmonic 2 %.0f dB",
			 dB(level(x, 1000) / 0.21), dB(level(x, 2000) / 0.21));
		check(fabs(dB(level(x, 1000) / 0.21)) < 0.1 && dB(level(x, 2000) / 0.21) < -60, what);
	}

	{	// silence after a note, whatever was before it, and no offset
		PluginFxDrive d;
		d.init(48000);
		d.Want = 60;
		Sound x = sine(441, 0.5f, 5 * 48000);
		std::fill(x.begin() + 48000, x.end(), 0.0f);
		run(d, x);
		float end = peak(x, x.size() - 4800, x.size() - 128);
		snprintf(what, sizeof what, "4 s after a note: %.0f dBFS", dB(end));
		check(end < 1e-9f, what);
	}

	{	// chunks of any size give one sound
		Sound a = sine(441, 0.3f, 48000), b = a;
		PluginFxDrive d, e;
		d.init(48000); e.init(48000);
		d.Want = e.Want = 25;
		run(d, a, 0, ~0u, 64); run(e, b, 0, ~0u, 256);
		a.resize(47000); b.resize(47000);
		check(a == b, "chunks of 64 and 256: the same samples");
	}

	{	// any setting, rate and level, noise and steps: finite and within bounds
		unsigned seed = 1;
		bool ok = true;
		float most = 0;
		for (int t = 0; t < 400; t++) {
			auto rnd = [&]() { return (seed = seed * 1664525u + 1013904223u) / 4294967296.0f; };
			static const float Rates[] = { 44100, 48000, 96000, 192000 };
			PluginFxDrive d;
			d.init(Rates[t & 3]);
			float gain = powf(10, rnd() * 5 - 4);
			Sound x(64 * 100);
			for (auto &v : x) v = gain * (2 * rnd() - 1);
			for (int i = 0; i < 100; i++) {
				if (rnd() < 0.1f) d.Want = rnd() < 0.2f ? 0 : rnd() < 0.1f ? 1000 : rnd() * 60;
				bool wet = d.active();
				d.process(&x[i * 64], 64);
				for (int j = 0; j < 64; j++) {
					ok = ok && std::isfinite(x[i * 64 + j]);
					if (wet) most = std::max(most, fabsf(x[i * 64 + j]) / std::max(gain, 0.5f));
				}
			}
		}
		snprintf(what, sizeof what, "400 random runs: finite, at most %.1f of the input's (or 0.5)", most);
		check(ok && most < 6, what);
	}

	printf(failures ? "%d FAILED\n" : "all passed\n", failures);
	return failures != 0;
}
