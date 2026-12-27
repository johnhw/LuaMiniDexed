//
// chorus-test.cpp: properties of CChorus (tests/host/chorus/chorus-test.sh)
//
#include "effect_chorus.h"
#include <stdio.h>
#include <math.h>
#include <time.h>
#include <vector>

static const float Rate = 48000.0f;
static const unsigned Block = 256;
static int failures = 0;

static void check (bool ok, const char *what)
{
	printf ("%s: %s\n", ok ? "ok" : "FAILED", what);
	if (!ok) failures++;
}

// Runs the chorus over in (mono, the same in both channels), in blocks
static void Run (CChorus &c, const std::vector<float> &in,
		 std::vector<float> &l, std::vector<float> &r)
{
	l = in;
	r = in;
	for (size_t i = 0; i < in.size (); i += Block)
	{
		unsigned n = in.size () - i < Block ? in.size () - i : Block;
		c.Process (&l[i], &r[i], n);
	}
}

static void Set (CChorus &c, float fRate, float fDepth, float fDelay, float fLevel)
{
	c.SetParameter (CChorus::ParameterRate, fRate);
	c.SetParameter (CChorus::ParameterDepth, fDepth);
	c.SetParameter (CChorus::ParameterDelay, fDelay);
	c.SetParameter (CChorus::ParameterLevel, fLevel);
	c.Clear ();
}

int main ()
{
	std::vector<float> in, l, r;

	// An impulse, unswept: the wet signal is the impulse at the delay, in
	// both channels, at the dry's level
	{
		CChorus c (Rate);
		Set (c, 1.0f, 0.0f, 10.0f, 1.0f);
		in.assign (Rate / 10, 0.0f);
		Run (c, in, l, r);			// (its level is there: turned on, it fades in)
		in[0] = 1.0f;
		Run (c, in, l, r);
		unsigned at = (unsigned) (0.010f * Rate);
		printf ("impulse: at %u %.3f %.3f, dry %.3f\n", at, l[at], r[at], l[0]);
		check (fabsf (l[at] - 1.0f) < 1e-4f && fabsf (r[at] - 1.0f) < 1e-4f
		       && l[0] == 1.0f, "the wet signal at the delay, as loud as the dry");
	}

	// A steady input: dry plus wet is twice it
	{
		CChorus c (Rate);
		Set (c, 0.6f, 2.0f, 12.0f, 1.0f);
		in.assign (Rate / 2, 0.25f);
		Run (c, in, l, r);
		float lo = 1, hi = 0;
		for (size_t i = Rate / 10; i < in.size (); i++)
		{
			lo = fminf (lo, fminf (l[i], r[i]));
			hi = fmaxf (hi, fmaxf (l[i], r[i]));
		}
		printf ("steady 0.25: output %.4f..%.4f\n", lo, hi);
		check (lo > 0.4999f && hi < 0.5001f, "a steady input comes out at twice its level");
	}

	// A tone: the sweep makes the channels differ, the wet signal
	// decorrelated between them
	{
		CChorus c (Rate);
		Set (c, 0.6f, 3.0f, 12.0f, 1.0f);
		in.resize (2 * Rate);
		for (size_t i = 0; i < in.size (); i++)
			in[i] = 0.5f * sinf (2.0f * 3.14159265f * 440.0f * i / Rate);
		Run (c, in, l, r);
		double lr = 0, ll = 0, rr = 0;
		for (size_t i = Rate / 10; i < in.size (); i++)
		{
			double wl = l[i] - in[i], wr = r[i] - in[i];
			lr += wl * wr; ll += wl * wl; rr += wr * wr;
		}
		double corr = lr / sqrt (ll * rr);
		printf ("440 Hz: wet L/R correlation %.3f\n", corr);
		check (corr < 0.7, "the channels' wet signals differ (a stereo chorus)");
	}

	// Extremes: the fastest, deepest, shortest sweep stays in the line
	{
		CChorus c (Rate);
		Set (c, 100.0f, 100.0f, 0.0f, 100.0f);	// clamped: the fastest, deepest, shortest; level 2
		in.resize (Rate);
		for (size_t i = 0; i < in.size (); i++)
			in[i] = (i * 7919 % 1000) / 1000.0f - 0.5f;
		Run (c, in, l, r);
		float peak = 0;
		bool finite = true;
		for (size_t i = 0; i < in.size (); i++)
		{
			finite = finite && isfinite (l[i]) && isfinite (r[i]);
			peak = fmaxf (peak, fmaxf (fabsf (l[i]), fabsf (r[i])));
		}
		printf ("extremes: largest output %.3f (input peak 0.5)\n", peak);
		// the dry signal and the wet at level 2: three times the input at most
		check (finite && peak <= 1.5f + 1e-4f, "finite and bounded at the extremes");
	}

	// A change of level ramps; at 0 it is off, and on again starts silent
	{
		CChorus c (Rate);
		Set (c, 0.6f, 2.0f, 12.0f, 0.0f);
		check (c.IsOff (), "off at level 0");
		in.resize (Rate / 5);
		for (size_t i = 0; i < in.size (); i++)
			in[i] = 0.5f * sinf (2.0f * 3.14159265f * 100.0f * i / Rate);
		c.SetParameter (CChorus::ParameterLevel, 1.0f);
		Run (c, in, l, r);
		float step = 0;
		for (size_t i = 1; i < in.size (); i++)
			step = fmaxf (step, fabsf ((l[i] - in[i]) - (l[i - 1] - in[i - 1])));
		printf ("level 0 -> 1 at 100 Hz: largest wet step %.4f\n", step);
		check (step < 0.02f, "a change of level ramps (no click)");

		c.SetParameter (CChorus::ParameterLevel, 0.0f);
		Run (c, in, l, r);
		check (c.IsOff (), "off again once ramped down");
		c.SetParameter (CChorus::ParameterLevel, 1.0f);
		std::vector<float> zero (Rate / 10, 0.0f);
		Run (c, zero, l, r);
		float peak = 0;
		for (size_t i = 0; i < zero.size (); i++)
			peak = fmaxf (peak, fmaxf (fabsf (l[i]), fabsf (r[i])));
		check (peak == 0.0f, "on again, nothing from before");
	}

	// The delay and the depth moved, a menu's step and far: no click (the largest second difference
	// between samples: a low sine has next to none)
	{
		CChorus c (Rate);
		Set (c, 0.6f, 2.0f, 12.0f, 1.0f);
		in.resize (3 * Rate);
		for (size_t i = 0; i < in.size (); i++)
			in[i] = 0.3f * sinf (2.0f * 3.14159265f * 220.0f * i / Rate);
		l = in, r = in;
		float fSteady = 0, fMoved = 0;
		for (size_t i = 0, n = 0; i + Block <= in.size (); i += Block, n++)
		{
			if (i > Rate && n % 20 == 0)
			{
				static const float Delay[] = { 12.5f, 12.5f, 30.0f, 5.0f }, Depth[] = { 2.0f, 2.1f, 10.0f, 0.0f };
				c.SetParameter (CChorus::ParameterDelay, Delay[n / 20 % 4]);
				c.SetParameter (CChorus::ParameterDepth, Depth[n / 20 % 4]);
			}
			c.Process (&l[i], &r[i], Block);
			for (size_t k = i < 2 * Block ? 2 * Block : i; k < i + Block; k++)
			{
				float &f = i > Rate ? fMoved : fSteady;
				if (k > Rate / 10) f = fmaxf (f, fabsf (l[k] - 2 * l[k - 1] + l[k - 2]));
			}
		}
		printf ("largest second difference: steady %.5f, moved %.5f\n", fSteady, fMoved);
		check (fMoved < 0.005f, "a change of the delay or the depth glides (no click)");
	}

	// A sound panned hard to one side keeps its chorus there: nothing
	// reaches the other channel, and the side it is on is chorused
	for (unsigned side = 0; side < 2; side++)
	{
		CChorus c (Rate);
		Set (c, 0.6f, 3.0f, 12.0f, 1.0f);
		in.resize (Rate);
		for (size_t i = 0; i < in.size (); i++)
			in[i] = 0.5f * sinf (2.0f * 3.14159265f * 440.0f * i / Rate);
		std::vector<float> zero (in.size (), 0.0f);
		l = side == 0 ? in : zero;
		r = side == 0 ? zero : in;
		for (size_t i = 0; i < in.size (); i += Block)
			c.Process (&l[i], &r[i], Block);
		std::vector<float> &on = side == 0 ? l : r, &off = side == 0 ? r : l;
		float wet = 0, other = 0;
		for (size_t i = Rate / 10; i < in.size (); i++)
		{
			wet = fmaxf (wet, fabsf (on[i] - in[i]));
			other = fmaxf (other, fabsf (off[i]));
		}
		printf ("hard %s: wet peak %.3f, other side %.3f\n",
			side == 0 ? "left" : "right", wet, other);
		check (wet > 0.1f && other == 0.0f,
		       side == 0 ? "panned left, the chorus stays left"
				 : "panned right, the chorus stays right");
	}

	// Speed
	{
		CChorus c (Rate);
		Set (c, 0.6f, 2.0f, 12.0f, 1.0f);
		std::vector<float> bl (Block, 0.1f), br (Block, 0.1f);
		const unsigned blocks = 20000;
		clock_t t0 = clock ();
		for (unsigned b = 0; b < blocks; b++)
		{
			for (unsigned i = 0; i < Block; i++)	// in place: a fresh input
				bl[i] = br[i] = 0.1f;
			c.Process (&bl[0], &br[0], Block);
		}
		double ns = (double) (clock () - t0) / CLOCKS_PER_SEC * 1e9 / (blocks * Block);
		printf ("ns per frame: %.1f (%g)\n", ns, bl[0]);
	}

	printf (failures ? "%d FAILED\n" : "all hold\n", failures);
	return failures ? 1 : 0;
}
