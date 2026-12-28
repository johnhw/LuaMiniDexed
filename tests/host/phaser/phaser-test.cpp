//
// phaser-test.cpp: properties of CPhaser (tests/host/phaser/phaser-test.sh)
//
#include "effect_phaser.h"
#include <stdio.h>
#include <math.h>
#include <stdlib.h>
#include <time.h>
#include <vector>

typedef CPhaser C;

static const float Rate = 48000.0f;
static const unsigned Block = 128;
static int failures = 0;

static void check (bool ok, const char *what)
{
	printf ("%s: %s\n", ok ? "ok" : "FAILED", what);
	if (!ok) failures++;
}

// Through the effect in blocks; in is both channels' unless r is given its own
static void Run (C &c, std::vector<float> &l, std::vector<float> &r)
{
	for (size_t i = 0; i < l.size (); i += Block)
	{
		unsigned n = l.size () - i < Block ? l.size () - i : Block;
		c.Process (&l[i], &r[i], n);
	}
}

static std::vector<float> Sine (float f, float fSeconds, float fLevel = 0.5f)
{
	std::vector<float> v ((size_t) (fSeconds * Rate));
	for (size_t i = 0; i < v.size (); i++) v[i] = fLevel * sinf (2 * 3.14159265f * f * i / Rate);
	return v;
}

static float RMS (const std::vector<float> &v, size_t nFrom)
{
	double s = 0;
	for (size_t i = nFrom; i < v.size (); i++) s += (double) v[i] * v[i];
	return (float) sqrt (s / (v.size () - nFrom));
}

static float dB (float x) { return 20 * log10f (x + 1e-12f); }

// type, rate, depth, freq, delay, stages, feedback, spread, mix; then from silence
static void Set (C &c, float t, float rate, float depth, float freq, float delay, float stages, float fb, float spread, float mix)
{
	const float v[] = { t, rate, depth, freq, delay, stages, fb, spread, mix };
	for (unsigned i = 0; i < C::ParameterUnknown; i++) c.SetParameter (i, v[i]);
	c.Clear ();
}

int main (void)
{
	{
		C c (Rate);
		check (c.IsOff () && !c.IsSet (), "the defaults: off (mix 0)");
		c.SetParameter (C::ParameterStages, 7);
		c.SetParameter (C::ParameterFeedback, 5);
		check (c.GetParameter (C::ParameterStages) == 8 && c.GetParameter (C::ParameterFeedback) == 0.9f,
		       "values kept to their range, the stages to an even number");
	}

	// Unswept, the stages alone: all frequencies pass at their level (an allpass); with the dry,
	// six stages cancel a tone at freq
	{
		C c (Rate);
		Set (c, 0, 1, 0, 1000, 2.5f, 6, 0, 0, 1);
		bool flat = true;
		for (float f : { 100.0f, 1000.0f, 5000.0f })
		{
			std::vector<float> l = Sine (f, 0.5f), r = l;
			const float in = RMS (l, 0);
			Run (c, l, r);
			printf ("  wet alone, %g Hz: %+.2f dB\n", f, dB (RMS (l, 4800) / in));
			flat = flat && fabsf (dB (RMS (l, 4800) / in)) < 0.1f;
		}
		check (flat, "the stages alone: every frequency at its level");
		Set (c, 0, 1, 0, 1000, 2.5f, 6, 0, 0, 0.5f);
		std::vector<float> l = Sine (1000, 0.5f), r = l;
		const float in = RMS (l, 0);
		Run (c, l, r);
		// (the others: where the stages' phase is 180 degrees again, at tan 15 and tan 75 degrees
		// of freq; the peaks between, where it is 360, at tan 30 and tan 60)
		std::vector<float> l2 = Sine (577, 0.5f), r2 = l2;
		Run (c, l2, r2);
		printf ("  mix 0.5: 1000 Hz %+.1f dB, 577 Hz %+.1f dB\n", dB (RMS (l, 4800) / in), dB (RMS (l2, 4800) / in));
		check (dB (RMS (l, 4800) / in) < -40 && dB (RMS (l2, 4800) / in) > -0.5f, "six stages and the dry: a notch at freq, a peak between notches");
	}

	// The flanger unswept: the dry and the delay, at half each; a tone of half a cycle in the delay cancels
	{
		C c (Rate);
		Set (c, 1, 1, 0, 600, 2.5f, 6, 0, 0, 0.5f);
		std::vector<float> l (4800, 0.0f), r (4800, 0.0f);
		l[1000] = r[1000] = 1;
		Run (c, l, r);
		const unsigned d = 120;		// 2.5 ms
		printf ("  impulse: %.4f, and %.4f at %u frames\n", l[1000], l[1000 + d], d);
		check (fabsf (l[1000] - 0.5f) < 1e-6f && fabsf (l[1000 + d] - 0.5f) < 1e-4f, "the flanger: the dry and the delay, half each");
		std::vector<float> t = Sine (Rate / (2 * d), 0.5f), u = t;
		const float in = RMS (t, 0);
		Run (c, t, u);
		printf ("  %g Hz: %+.1f dB\n", Rate / (2 * d), dB (RMS (t, 4800) / in));
		check (dB (RMS (t, 4800) / in) < -40, "a comb: its first notch where the delay is half a cycle");
	}

	// Swept, with the spread: the channels differ; without it, they are the same
	for (float t : { 0.0f, 1.0f })
	{
		C c (Rate);
		Set (c, t, 2, 0.8f, 600, 2.5f, 6, 0.5f, 90, 0.5f);
		std::vector<float> l = Sine (440, 1), r = l;
		Run (c, l, r);
		float diff = 0;
		for (size_t i = 0; i < l.size (); i++) diff = fmaxf (diff, fabsf (l[i] - r[i]));
		Set (c, t, 2, 0.8f, 600, 2.5f, 6, 0.5f, 0, 0.5f);
		std::vector<float> l2 = Sine (440, 1), r2 = l2;
		Run (c, l2, r2);
		float same = 0;
		for (size_t i = 0; i < l2.size (); i++) same = fmaxf (same, fabsf (l2[i] - r2[i]));
		printf ("  %s: left and right differ by %.3f at 90 degrees, %.6f at 0\n", t ? "flanger" : "phaser", diff, same);
		check (diff > 0.1f && same == 0.0f, t ? "the flanger's channels apart by the spread" : "the phaser's channels apart by the spread");
	}

	// The sweep moves smoothly: a low tone through it has no clicks (the largest second difference
	// is near the tone's own)
	for (float t : { 0.0f, 1.0f })
	{
		C c (Rate);
		Set (c, t, 5, 1, 600, 5, 12, 0.9f, 90, 0.5f);
		std::vector<float> l = Sine (100, 2, 0.25f), r = l;
		Run (c, l, r);
		float jump = 0;
		for (size_t i = 4800; i < l.size (); i++) jump = fmaxf (jump, fabsf (l[i] - 2 * l[i - 1] + l[i - 2]));
		printf ("  %s at its deepest and quickest: largest second difference %.5f\n", t ? "flanger" : "phaser", jump);
		check (jump < 0.003f, t ? "the flanger's sweep does not click" : "the phaser's sweep does not click");
	}

	// Any settings, noise in: finite, and not much louder than the input
	{
		srand (1);
		bool ok = true;
		float most = 0;
		for (unsigned run = 0; run < 300 && ok; run++)
		{
			C c (Rate);
			for (unsigned i = 0; i < C::ParameterUnknown; i++)
			{
				const TEffectParameter &p = C::Parameters[i];
				float x = (float) rand () / RAND_MAX;
				if (run % 3 == 0 && i == C::ParameterFeedback) x = run % 2 ? 1.0f : 0.0f;	// (the ends)
				c.SetParameter (i, p.fMin + x * (p.fMax - p.fMin));
			}
			c.SetParameter (C::ParameterMix, 0.2f + 0.8f * (float) rand () / RAND_MAX);
			c.Clear ();
			std::vector<float> l (Rate / 4), r (Rate / 4);
			for (size_t i = 0; i < l.size (); i++)
			{
				l[i] = (float) rand () / RAND_MAX - 0.5f;
				r[i] = (float) rand () / RAND_MAX - 0.5f;
			}
			Run (c, l, r);
			for (size_t i = 0; i < l.size (); i++)
			{
				ok = ok && isfinite (l[i]) && isfinite (r[i]);
				most = fmaxf (most, fmaxf (fabsf (l[i]), fabsf (r[i])));
			}
		}
		printf ("  300 random settings, noise of 0.5: the largest %.2f\n", most);
		check (ok && most < 2.5f, "any settings: finite, and at most 5 times the input");
	}

	// Another type: it waits for the route to fade it out, and Clear takes it
	{
		C c (Rate);
		Set (c, 0, 1, 0.5f, 600, 2.5f, 6, 0.5f, 90, 0.5f);
		c.SetParameter (C::ParameterType, 1);
		check (c.IsChanging () && c.GetParameter (C::ParameterType) == 1, "another type: changing, until cleared");
		c.Clear ();
		check (!c.IsChanging (), "cleared: the new type in use");
		c.SetParameter (C::ParameterMix, 0);
		std::vector<float> l = Sine (440, 0.01f), r = l;
		Run (c, l, r);
		check (c.IsOff (), "mix 0: off once it has ramped there");
	}

	// The cost
	for (float t : { 0.0f, 1.0f })
	{
		C c (Rate);
		Set (c, t, 0.5f, 0.7f, 600, 2.5f, 6, 0.5f, 90, 0.5f);
		const std::vector<float> in = Sine (440, 0.1f);
		std::vector<float> l = in, r = in;
		const unsigned nTimes = 200;
		clock_t t0 = clock ();
		for (unsigned i = 0; i < nTimes; i++)
		{
			l = in;			// (its output not fed in again)
			r = in;
			Run (c, l, r);
		}
		double ns = (double) (clock () - t0) / CLOCKS_PER_SEC * 1e9 / (nTimes * l.size ());
		printf ("  cost: %.1f ns a frame, the %s (host; %.3f)\n", ns, t ? "flanger" : "phaser, 6 stages", l[100]);
	}

	printf ("%s\n", failures ? "FAILED" : "all passed");
	return failures ? 1 : 0;
}
