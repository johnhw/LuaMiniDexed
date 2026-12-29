//
// drive-test.cpp: properties of CDrive, the overdrive on the whole mix (tests/host/drive/drive-test.sh).
// The overdrive itself, each TG's too, is tests/host/overdrive's.
//
#include "effect_drive.h"
#include <stdio.h>
#include <math.h>
#include <time.h>
#include <vector>

typedef CDrive C;

static const float Rate = 48000.0f;
static const unsigned Block = 128;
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
		c.Process (&l[i], &r[i], Block);
	}
}

static float RMS (const std::vector<float> &v, size_t nFrom)
{
	double s = 0;
	for (size_t i = nFrom; i < v.size (); i++) s += (double) v[i] * v[i];
	return (float) sqrt (s / (v.size () - nFrom));
}

int main (void)
{
	C c (Rate);
	check (c.IsOff () && !c.IsSet (), "the default: 0 dB, off");
	c.SetParameter (C::ParameterGain, 90);
	check (c.GetParameter (C::ParameterGain) == 60.0f, "the gain kept to its range");

	// 30 dB on the left only: the left driven, about as loud; the right, silent, stays so
	c.SetParameter (C::ParameterGain, 30);
	check (!c.IsOff () && c.IsSet (), "a gain: on");
	const size_t n = (size_t) Rate / 2 / Block * Block;
	std::vector<float> in (n), l (n), r (n, 0.0f);
	for (size_t i = 0; i < n; i++) in[i] = 0.3f * sinf (2 * 3.14159265f * 220 * i / Rate);
	l = in;
	Run (c, l, r);
	float rest = 0, diff = 0;
	for (size_t i = 0; i < n; i++)
	{
		rest = fmaxf (rest, fabsf (r[i]));
		diff = fmaxf (diff, fabsf (l[i] - in[i]));
	}
	const float change = 20 * log10f (RMS (l, n / 2) / RMS (in, n / 2));
	printf ("  30 dB: %+.1f dB, the largest change of a sample %.3f; the right %.6f\n", change, diff, rest);
	check (diff > 0.05f && fabsf (change) < 6, "driven: changed, and about as loud");
	check (rest == 0.0f, "each channel by itself");

	// Back to 0: it fades out, then is off
	c.SetParameter (C::ParameterGain, 0);
	l = in;
	std::fill (r.begin (), r.end (), 0.0f);
	Run (c, l, r);
	check (c.IsOff (), "0 dB: off once it has faded out");
	c.Clear ();
	check (c.IsOff (), "and cleared, still");

	// The cost
	{
		c.SetParameter (C::ParameterGain, 20);
		l = in;
		r = in;
		const unsigned nTimes = 100;
		clock_t t0 = clock ();
		for (unsigned i = 0; i < nTimes; i++) Run (c, l, r);
		double ns = (double) (clock () - t0) / CLOCKS_PER_SEC * 1e9 / (nTimes * n);
		printf ("  cost: %.1f ns a frame (both channels; host; %.3f)\n", ns, l[100]);
	}

	printf ("%s\n", failures ? "FAILED" : "all passed");
	return failures ? 1 : 0;
}
