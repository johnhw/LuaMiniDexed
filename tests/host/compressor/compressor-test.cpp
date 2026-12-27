//
// compressor-test.cpp: properties of CCompressor (tests/host/compressor/
// compressor-test.sh); with WITH_DEXED, against Synth_Dexed's Compressor
// (each TG's) with the same settings
//
#include "effect_compressor.h"
#include <stdio.h>
#include <math.h>
#include <time.h>
#include <vector>
#ifdef WITH_DEXED
#include "compressor.h"
#endif

typedef CCompressor C;

static const float Rate = 48000.0f;
static const unsigned Block = 256;
static int failures = 0;

static void check (bool ok, const char *what)
{
	printf ("%s: %s\n", ok ? "ok" : "FAILED", what);
	if (!ok) failures++;
}

static void Run (C &c, std::vector<float> &l, std::vector<float> &r)
{
	for (size_t i = 0; i < l.size (); i += Block)
	{
		unsigned n = l.size () - i < Block ? l.size () - i : Block;
		c.Process (&l[i], &r[i], n);
	}
}

static void Set (C &c, float fPreGain, float fThreshold, float fRatio, float fAttack, float fRelease)
{
	c.SetParameter (C::ParameterPreGain, fPreGain);
	c.SetParameter (C::ParameterThreshold, fThreshold);
	c.SetParameter (C::ParameterRatio, fRatio);
	c.SetParameter (C::ParameterAttack, fAttack);
	c.SetParameter (C::ParameterRelease, fRelease);
	c.Clear ();
}

static std::vector<float> Sine (float fAmp, unsigned n, float fFreq = 1000.0f)
{
	std::vector<float> x (n);
	for (unsigned i = 0; i < n; i++)
	{
		x[i] = fAmp * sinf (2.0f * (float) M_PI * fFreq * i / Rate);
	}
	return x;
}

// dB of out over in, over the second half (settled)
static float GainDB (const std::vector<float> &in, const std::vector<float> &out)
{
	double si = 0, so = 0;
	for (size_t i = in.size () / 2; i < in.size (); i++)
	{
		si += (double) in[i] * in[i];
		so += (double) out[i] * out[i];
	}
	return (float) (10.0 * log10 (so / si));
}

// A 1 kHz sine of fAmp in both channels, 1 s: the gain in dB (each channel)
static void Steady (C &c, float fAmp, float *pL, float *pR, float fAmpR = -1.0f)
{
	unsigned n = (unsigned) Rate;
	std::vector<float> l = Sine (fAmp, n), r = Sine (fAmpR < 0 ? fAmp : fAmpR, n);
	std::vector<float> l0 = l, r0 = r;
	Run (c, l, r);
	*pL = GainDB (l0, l);
	*pR = GainDB (r0, r);
}

// The gain the settings give a sine of fAmp in both channels (its mean
// power, in dB, against the threshold)
static float Expected (float fAmp, float fPreGain, float fThreshold, float fRatio)
{
	float fLevel = 10.0f * log10f (fAmp * fAmp / 2.0f) + fPreGain;
	float fAbove = fLevel - fThreshold;
	return fPreGain + (fAbove > 0.0f ? fAbove * (1.0f / fRatio - 1.0f) : 0.0f);
}

static bool Near (C &c, float fAmp, float fPreGain, float fThreshold, float fRatio, const char *what)
{
	Set (c, fPreGain, fThreshold, fRatio, 5.0f, 200.0f);
	float l, r;
	Steady (c, fAmp, &l, &r);
	float want = Expected (fAmp, fPreGain, fThreshold, fRatio);
	printf ("  %s: %.2f dB (right %.2f), want %.2f\n", what, l, r, want);
	return fabsf (l - want) < 0.3f && fabsf (r - want) < 0.3f;
}

int main (void)
{
	C c (Rate);

	// the defaults: Synth_Dexed's, but for a gentler threshold and ratio
	check (   c.GetParameter (C::ParameterThreshold) == -12.0f
	       && c.GetParameter (C::ParameterRatio) == 2.0f
	       && c.GetParameter (C::ParameterAttack) == 5.0f
	       && c.GetParameter (C::ParameterRelease) == 200.0f
	       && c.GetParameter (C::ParameterPreGain) == 0.0f, "defaults");
	c.SetParameter (C::ParameterRatio, 100.0f);
	check (c.GetParameter (C::ParameterRatio) == 20.0f, "a value kept to its range");

	// steady levels
	check (Near (c, 1.0f, 0, -20, 5, "full scale, 5:1 above -20"), "compresses by the ratio above the threshold");
	check (Near (c, 1.0f, 0, -10, 2, "full scale, 2:1 above -10"), "another threshold and ratio");
	check (Near (c, 0.05f, 0, -20, 5, "-29 dB, below -20"), "unity below the threshold");
	check (Near (c, 1.0f, 0, -20, 1, "ratio 1"), "ratio 1: none");
	check (Near (c, 0.05f, 6, -20, 5, "+6 dB pre-gain, below"), "the pre-gain");
	check (Near (c, 0.5f, 12, -20, 20, "+12 dB pre-gain, 20:1"), "the pre-gain into compression");

	// linked: a loud left and a quiet right get the same gain
	{
		Set (c, 0, -20, 5, 5, 200);
		float l, r;
		Steady (c, 1.0f, &l, &r, 0.01f);
		float want = (10.0f * log10f ((1.0f + 0.0001f) / 4.0f) + 20.0f) * (1.0f / 5 - 1);
		printf ("  linked: left %.2f dB, right %.2f dB, want %.2f\n", l, r, want);
		check (fabsf (l - r) < 0.05f && fabsf (l - want) < 0.3f, "the channels linked (one gain, from their mean power)");
	}

	// the DC blocker
	{
		Set (c, 0, -20, 5, 5, 200);
		unsigned n = (unsigned) Rate;
		std::vector<float> l (n, 0.5f), r (n, -0.5f);
		Run (c, l, r);
		double m = 0;
		for (unsigned i = n / 2; i < n; i++) m += fabs (l[i]) + fabs (r[i]);
		m /= n;
		printf ("  DC 0.5 in, mean %.6f out\n", m);
		check (m < 0.001, "DC blocked");
	}

	// timing: the attack's and release's time constants
	{
		Set (c, 0, -20, 5, 5, 200);
		float target = Expected (1.0f, 0, -20, 5);
		std::vector<float> l = Sine (1.0f, (unsigned) (0.002f * Rate)), r = l;
		Run (c, l, r);
		float at2 = c.GetGain ();
		l = Sine (1.0f, (unsigned) (0.1f * Rate)); r = l;
		Run (c, l, r);
		float at100 = c.GetGain ();
		printf ("  attack 5 ms: %.2f dB after 2 ms, %.2f after 100 ms, target %.2f\n", at2, at100, target);
		check (at2 > target * 0.7f && at2 < -0.5f, "the attack: under way after 2 ms, not there");
		check (fabsf (at100 - target) < 0.5f, "the attack: there after 100 ms");

		l.assign ((unsigned) (0.2f * Rate), 0.0f); r = l;
		Run (c, l, r);
		float at200 = c.GetGain ();
		l.assign ((unsigned) (2.0f * Rate), 0.0f); r = l;
		Run (c, l, r);
		float at2200 = c.GetGain ();
		printf ("  release 200 ms: %.2f dB after 200 ms (about %.2f), %.3f after 2.2 s\n", at200, at100 * expf (-1.0f), at2200);
		check (at200 < at100 * 0.25f && at200 > at100 * 0.5f, "the release: about a time constant's worth after 200 ms");
		check (at2200 > -0.01f, "the release: back to unity");
	}

	// stable and finite at the extremes
	{
		Set (c, 24, -60, 20, 1, 10);
		unsigned n = (unsigned) Rate;
		std::vector<float> l (n), r (n);
		unsigned seed = 1;
		for (unsigned i = 0; i < n; i++)
		{
			seed = seed * 1664525u + 1013904223u;
			l[i] = (seed >> 8) / 8388608.0f - 1.0f;
			r[i] = -l[i];
		}
		Run (c, l, r);
		bool ok = true;
		float peak = 0;
		for (unsigned i = 0; i < n; i++)
		{
			if (!isfinite (l[i]) || !isfinite (r[i])) ok = false;
			peak = fmaxf (peak, fabsf (l[i]));
		}
		printf ("  noise, +24 dB, 20:1 above -60, 1 ms attack: peak %.3f\n", peak);
		check (ok && peak < 20.0f, "finite at the extremes");
	}

	// the cost
	{
		Set (c, 0, -20, 5, 5, 200);
		std::vector<float> l = Sine (1.0f, Block), r = l;
		unsigned blocks = 20000;
		clock_t t0 = clock ();
		for (unsigned b = 0; b < blocks; b++) c.Process (&l[0], &r[0], Block);
		double ns = (double) (clock () - t0) / CLOCKS_PER_SEC * 1e9 / (blocks * Block);
		printf ("  cost: %.1f ns a frame (host)\n", ns);
	}

	// The pre-gain moved: it goes over a block (the largest second difference between samples)
	{
		Set (c, 0, 0, 1, 5, 200);
		std::vector<float> l = Sine (0.3f, 200 * Block, 100.0f), r = l;
		float fMost = 0;
		for (unsigned b = 0; b < 200; b++)
		{
			if (b % 20 == 0) c.SetParameter (CCompressor::ParameterPreGain, b % 40 ? 6.0f : 0.0f);
			c.Process (&l[b * Block], &r[b * Block], Block);
		}
		for (size_t i = 20 * Block; i < l.size (); i++) fMost = fmaxf (fMost, fabsf (l[i] - 2 * l[i - 1] + l[i - 2]));
		printf ("  pre-gain of 0 and 6 dB in turn: largest second difference %.4f\n", fMost);
		check (fMost < 0.005f, "a pre-gain set does not click");
	}

#ifdef WITH_DEXED
	// as a TG's compressor (mono: both channels alike), same settings
	{
		struct { float fAmp, fPreGain, fThreshold, fRatio, fAttack, fRelease; } Cases[] =
		{
			{ 1.0f, 0, -20, 5, 5, 200 },
			{ 0.3f, 6, -30, 3, 10, 500 },
			{ 1.0f, 0, -10, 20, 1, 50 },
		};
		for (auto &k : Cases)
		{
			Compressor d (Rate);
			d.setPreGain_dB (k.fPreGain);
			d.setThresh_dBFS (k.fThreshold);
			d.setCompressionRatio (k.fRatio);
			d.setAttack_sec (k.fAttack / 1000.0f, Rate);
			d.setRelease_sec (k.fRelease / 1000.0f, Rate);
			Set (c, k.fPreGain, k.fThreshold, k.fRatio, k.fAttack, k.fRelease);

			unsigned n = (unsigned) Rate;
			std::vector<float> in = Sine (k.fAmp, n, 440.0f), mono = in, l = in, r = in;
			for (size_t i = 0; i < n; i += Block) d.doCompression (&mono[i], n - i < Block ? n - i : Block);
			Run (c, l, r);
			float gd = GainDB (in, mono), gc = GainDB (in, l);
			printf ("  as a TG's: amp %.1f, %+.0f dB, %.0f:1 above %.0f, %.0f/%.0f ms: TG %.2f dB, master %.2f dB\n",
				k.fAmp, k.fPreGain, k.fRatio, k.fThreshold, k.fAttack, k.fRelease, gd, gc);
			check (fabsf (gd - gc) < 0.2f, "the same settings compress as a TG's compressor does");
		}
	}

	// a TG's compressor new, or reset: the next note as after a silence
	{
		Compressor a (Rate), b (Rate), d (Rate);
		std::vector<float> loud = Sine (1.0f, 48000), quiet (15 * 48000), x = Sine (0.2f, 4800, 440.0f), y = x, z = x;
		auto Play = [] (Compressor &c, std::vector<float> &v)
		{
			for (size_t i = 0; i < v.size (); i += Block) c.doCompression (&v[i], v.size () - i < Block ? v.size () - i : Block);
		};
		Play (a, quiet);
		Play (b, loud);
		b.resetStates ();
		Play (a, x); Play (b, y); Play (d, z);
		float most = 0;
		for (size_t i = 0; i < x.size (); i++) most = fmaxf (most, fmaxf (fabsf (x[i] - y[i]), fabsf (x[i] - z[i])));
		check (most < 0.002f, "a TG's compressor new, or reset: the first 0.1 s as after a silence");
	}

	// the TGs' DC blocker at a rate its table had wrong (96000) and one it
	// did not have (32000): stable, and blocking (synth-dexed-compressor.diff)
	for (float fRate : { 96000.0f, 32000.0f })
	{
		Compressor d (fRate);
		unsigned n = (unsigned) fRate;
		std::vector<float> x (n, 0.5f);
		for (size_t i = 0; i < n; i += Block) d.doCompression (&x[i], n - i < Block ? n - i : Block);
		double m = 0;
		bool ok = true;
		for (unsigned i = n / 2; i < n; i++) { m += fabs (x[i]); ok = ok && isfinite (x[i]); }
		m /= n / 2;
		printf ("  TG's compressor at %.0f Hz: DC 0.5 in, mean %.6f out\n", fRate, m);
		check (ok && m < 0.001, "the TGs' DC blocker at any rate");
	}
#endif

	printf ("%s\n", failures ? "FAILED" : "all passed");
	return failures ? 1 : 0;
}
