//
// eq-test.cpp: properties of CEqualizer (tests/host/eq/eq-test.sh)
//
#include "effect_eq.h"
#include <stdio.h>
#include <math.h>
#include <time.h>
#include <vector>

typedef CEqualizer E;

static const float Rate = 48000.0f;
static const unsigned Block = 256;
static int failures = 0;

static void check (bool ok, const char *what)
{
	printf ("%s: %s\n", ok ? "ok" : "FAILED", what);
	if (!ok) failures++;
}

static void Run (E &eq, std::vector<float> &l, std::vector<float> &r)
{
	for (size_t i = 0; i < l.size (); i += Block)
	{
		unsigned n = l.size () - i < Block ? l.size () - i : Block;
		eq.Process (&l[i], &r[i], n);
	}
}

// The gain in dB at fFreq, from a sine (after it has settled), in each channel
static void Measure (E &eq, float fFreq, float *pL, float *pR)
{
	unsigned n = Rate;		// 1 s
	std::vector<float> l (n), r (n);
	for (unsigned i = 0; i < n; i++)
	{
		l[i] = sinf (2.0f * (float) M_PI * fFreq * i / Rate);
		r[i] = 0.5f * l[i];
	}
	eq.Clear ();
	Run (eq, l, r);
	double sl = 0, sr = 0, s = 0;
	for (unsigned i = n / 2; i < n; i++)
	{
		double x = sin (2.0 * M_PI * fFreq * i / Rate);
		s += x * x;
		sl += (double) l[i] * l[i];
		sr += (double) r[i] * r[i] * 4.0;
	}
	*pL = 10.0 * log10 (sl / s);
	*pR = 10.0 * log10 (sr / s);
}

static bool Near (E &eq, float fFreq, float fWant, float fTol, const char *what)
{
	float l, r;
	Measure (eq, fFreq, &l, &r);
	printf ("  %s: %.0f Hz %.2f dB (right %.2f), want %.2f\n", what, fFreq, l, r, fWant);
	return fabsf (l - fWant) < fTol && fabsf (r - fWant) < fTol;
}

static void Flat (E &eq)
{
	eq.SetParameter (E::ParameterLowGain, 0.0f);
	eq.SetParameter (E::ParameterMid1Gain, 0.0f);
	eq.SetParameter (E::ParameterMid2Gain, 0.0f);
	eq.SetParameter (E::ParameterMid3Gain, 0.0f);
	eq.SetParameter (E::ParameterHighGain, 0.0f);
}

int main ()
{
	// Off by default: every gain 0 dB
	{
		E eq (Rate);
		check (eq.IsOff (), "off by default");
		check (eq.GetParameter (E::ParameterLowFreq) == 100.0f
		       && eq.GetParameter (E::ParameterMid2Freq) == 1500.0f
		       && eq.GetParameter (E::ParameterHighFreq) == 8000.0f
		       && eq.GetParameter (E::ParameterMid1Q) == 1.0f, "the defaults");
		eq.SetParameter (E::ParameterMid1Gain, 3.0f);
		check (!eq.IsOff () && !eq.IsFlat (), "a gain turns it on");
		eq.SetParameter (E::ParameterMid1Freq, 800.0f);
		eq.SetParameter (E::ParameterMid1Q, 2.0f);
		eq.SetParameter (E::ParameterMid1Gain, 0.0f);
		std::vector<float> l (Block, 0.0f), r (Block, 0.0f);
		Run (eq, l, r);
		check (eq.IsOff () && eq.IsFlat (), "0 dB turns it off again, after a block");
		eq.SetParameter (E::ParameterHighGain, 50.0f);
		eq.SetParameter (E::ParameterLowFreq, 5.0f);
		eq.SetParameter (E::ParameterMid3Q, 100.0f);
		eq.SetParameter (E::ParameterMid2Gain, NAN);
		check (eq.GetParameter (E::ParameterHighGain) == 24.0f
		       && eq.GetParameter (E::ParameterLowFreq) == 20.0f
		       && eq.GetParameter (E::ParameterMid3Q) == 10.0f
		       && eq.GetParameter (E::ParameterMid2Gain) == 0.0f, "clamped; NaN ignored");
	}

	// The peaks: the gain at the centre, nothing far away
	{
		E eq (Rate);
		const E::TParameter f[] = { E::ParameterMid1Freq, E::ParameterMid2Freq, E::ParameterMid3Freq };
		const E::TParameter g[] = { E::ParameterMid1Gain, E::ParameterMid2Gain, E::ParameterMid3Gain };
		const E::TParameter q[] = { E::ParameterMid1Q, E::ParameterMid2Q, E::ParameterMid3Q };
		bool ok = true;
		for (unsigned i = 0; i < 3; i++)
		{
			Flat (eq);
			eq.SetParameter (f[i], 1000.0f);
			eq.SetParameter (q[i], 2.0f);
			eq.SetParameter (g[i], 9.0f);
			ok = Near (eq, 1000.0f, 9.0f, 0.05f, "peak +9") && ok;
			ok = Near (eq, 50.0f, 0.0f, 0.1f, "peak far below") && ok;
			ok = Near (eq, 15000.0f, 0.0f, 0.1f, "peak far above") && ok;
			eq.SetParameter (g[i], -12.0f);
			ok = Near (eq, 1000.0f, -12.0f, 0.05f, "peak -12") && ok;
		}
		check (ok, "each peak: its gain at its centre, flat far off");

		// The three together add (in dB) where they overlap
		Flat (eq);
		eq.SetParameter (E::ParameterMid1Freq, 500.0f);
		eq.SetParameter (E::ParameterMid2Freq, 500.0f);
		eq.SetParameter (E::ParameterMid1Gain, 4.0f);
		eq.SetParameter (E::ParameterMid2Gain, 5.0f);
		check (Near (eq, 500.0f, 9.0f, 0.05f, "two peaks"), "two peaks at one frequency add");
	}

	// The shelves: the full gain beyond the midpoint, half at it
	{
		E eq (Rate);
		eq.SetParameter (E::ParameterLowFreq, 200.0f);
		eq.SetParameter (E::ParameterLowGain, 6.0f);
		bool ok = Near (eq, 20.0f, 6.0f, 0.1f, "low shelf below");
		ok = Near (eq, 200.0f, 3.0f, 0.05f, "low shelf midpoint") && ok;
		ok = Near (eq, 10000.0f, 0.0f, 0.05f, "low shelf above") && ok;
		eq.SetParameter (E::ParameterLowGain, -10.0f);
		ok = Near (eq, 20.0f, -10.0f, 0.15f, "low cut below") && ok;
		check (ok, "the low shelf");

		Flat (eq);
		eq.SetParameter (E::ParameterHighFreq, 4000.0f);
		eq.SetParameter (E::ParameterHighGain, -8.0f);
		ok = Near (eq, 18000.0f, -8.0f, 0.15f, "high shelf above");
		ok = Near (eq, 4000.0f, -4.0f, 0.05f, "high shelf midpoint") && ok;
		ok = Near (eq, 100.0f, 0.0f, 0.05f, "high shelf below") && ok;
		check (ok, "the high shelf");
	}

	// The extremes are stable: 20 Hz, Q 10, +24 dB, every band; an impulse
	// dies away (within 8 s: +24 dB at 20 Hz rings a while). A frequency
	// past 0.45 of the rate is held there.
	{
		E eq (Rate);
		eq.SetParameter (E::ParameterLowFreq, 20.0f);
		eq.SetParameter (E::ParameterMid1Freq, 20.0f);
		eq.SetParameter (E::ParameterMid1Q, 10.0f);
		eq.SetParameter (E::ParameterMid3Freq, 20000.0f);
		eq.SetParameter (E::ParameterMid3Q, 10.0f);
		eq.SetParameter (E::ParameterHighFreq, 20000.0f);
		const E::TParameter g[] = { E::ParameterLowGain, E::ParameterMid1Gain,
			E::ParameterMid2Gain, E::ParameterMid3Gain, E::ParameterHighGain };
		for (unsigned i = 0; i < 5; i++) eq.SetParameter (g[i], 24.0f);
		std::vector<float> l (Rate * 8, 0.0f), r (Rate * 8, 0.0f);
		l[0] = r[0] = 1.0f;
		Run (eq, l, r);
		float peak = 0, tail = 0;
		bool finite = true;
		for (size_t i = 0; i < l.size (); i++)
		{
			finite = finite && isfinite (l[i]);
			peak = fmaxf (peak, fabsf (l[i]));
			if (i >= l.size () - Rate / 10) tail = fmaxf (tail, fabsf (l[i]));
		}
		printf ("  extremes: peak %.2f, last 100 ms %.2g\n", peak, tail);
		check (finite && tail < 1e-6f, "the extremes are stable");
	}

	// Anything set in one go: no thump (a biquad's was up to 28 times full scale), and no click
	{
		static const struct { E::TParameter P; float fA, fB, fGain; } Jump[] =
		{
			{ E::ParameterMid1Freq, 8000.0f, 60.0f, 6.0f },
			{ E::ParameterMid1Freq, 8000.0f, 60.0f, 12.0f },
			{ E::ParameterMid1Freq, 12000.0f, 40.0f, -12.0f },
			{ E::ParameterMid1Freq, 60.0f, 8000.0f, 12.0f },
			{ E::ParameterLowFreq, 60.0f, 8000.0f, 12.0f },
			{ E::ParameterHighFreq, 60.0f, 8000.0f, 12.0f },
		};
		float fMost = 0;
		for (const auto &j : Jump)
		{
			E eq (Rate);
			eq.SetParameter (j.P, j.fA);
			eq.SetParameter ((E::TParameter) (j.P + 1), j.fGain);
			std::vector<float> l (2 * Rate), r;
			for (size_t i = 0; i < l.size (); i++)
			{
				l[i] = 0;
				for (float f : { 110.0f, 220.0f, 554.0f, 1760.0f }) l[i] += 0.12f * sinf (2.0f * (float) M_PI * fmodf (f * i / Rate, 1.0f) + f);
			}
			r = l;
			for (size_t i = 0; i + Block <= l.size (); i += Block)
			{
				if (i % (10 * Block) == 0) eq.SetParameter (j.P, i / (10 * Block) % 2 ? j.fB : j.fA);
				eq.Process (&l[i], &r[i], Block);
				for (unsigned n = 0; n < Block; n++) fMost = fmaxf (fMost, fabsf (l[i + n]));
			}
		}
		printf ("  a sound of 0.48, a band's frequency jumping: peak %.2f\n", fMost);
		check (fMost < 0.48f * 4.0f, "a jump of a band's frequency does not thump");	// (+12 dB)

		// (the largest second difference between samples: what a click has and a low sine has not)
		float fClick = 0;
		for (E::TParameter g : { E::ParameterLowGain, E::ParameterMid1Gain, E::ParameterHighGain })
		{
			E eq (Rate);
			eq.SetParameter (E::ParameterHighFreq, 200.0f);
			std::vector<float> l (Rate), r;
			for (size_t i = 0; i < l.size (); i++) l[i] = 0.3f * sinf (2.0f * (float) M_PI * 220.0f * i / Rate);
			r = l;
			for (size_t i = 0; i + Block <= l.size (); i += Block)
			{
				if (i % (10 * Block) == 0) eq.SetParameter (g, i / (10 * Block) % 2 ? 6.0f : 0.0f);
				eq.Process (&l[i], &r[i], Block);
			}
			for (size_t i = 2; i + Block <= l.size (); i++) fClick = fmaxf (fClick, fabsf (l[i] - 2.0f * l[i - 1] + l[i - 2]));
		}
		printf ("  a gain of 0 and 6 dB in turn: largest second difference %.4f\n", fClick);
		check (fClick < 0.01f, "a gain set does not click, nor a band turned on or off");
	}

	// Off: bypassed exactly; a band turned on again starts from silence
	{
		E eq (Rate);
		std::vector<float> l (Block), r (Block);
		for (unsigned i = 0; i < Block; i++) l[i] = r[i] = sinf (i * 0.1f);
		eq.SetParameter (E::ParameterMid2Gain, 12.0f);
		Run (eq, l, r);				// fills the state
		eq.SetParameter (E::ParameterMid2Gain, 0.0f);
		Run (eq, l, r);				// (it goes over a block)
		std::vector<float> l2 (Block, 0.0f), r2 (Block, 0.0f);
		l2[0] = 1.0f;
		Run (eq, l2, r2);
		bool exact = l2[0] == 1.0f && l2[1] == 0.0f && r2[0] == 0.0f;
		eq.SetParameter (E::ParameterMid2Gain, 12.0f);
		std::vector<float> l3 (Block, 0.0f), r3 (Block, 0.0f);
		Run (eq, l3, r3);
		bool silent = true;
		for (unsigned i = 0; i < Block; i++) silent = silent && l3[i] == 0.0f;
		check (exact && silent, "a band off passes the signal unchanged, and starts clean");
	}

	// The cost: every band on
	{
		E eq (Rate);
		const E::TParameter g[] = { E::ParameterLowGain, E::ParameterMid1Gain,
			E::ParameterMid2Gain, E::ParameterMid3Gain, E::ParameterHighGain };
		for (unsigned i = 0; i < 5; i++) eq.SetParameter (g[i], 3.0f);
		std::vector<float> in (Block), l (Block), r (Block);
		for (unsigned i = 0; i < Block; i++) in[i] = 0.1f * sinf (i * 0.05f);
		unsigned blocks = 20000;
		double sum = 0;
		clock_t t0 = clock ();
		for (unsigned i = 0; i < blocks; i++)
		{
			l = in;			// boosted in place, again and again, it
			r = in;			// would overflow
			eq.Process (&l[0], &r[0], Block);
			sum += l[i % Block];
		}
		double ns = (double) (clock () - t0) / CLOCKS_PER_SEC * 1e9 / (blocks * Block);
		printf ("bench: five bands %.1f ns/frame (%g)\n", ns, sum);
	}

	printf (failures ? "%d FAILED\n" : "all hold\n", failures);
	return failures != 0;
}
