// Host tests of src/audio/effect_delay.cpp (run by delay-test.sh): the
// echoes' times and gains, ping-pong, the tone, stability at the extremes,
// a change of time without a click, off and on again, and the speed.
//
// Exit status 0 if every check holds.

#include "effect_delay.h"
#include <math.h>
#include <stdio.h>
#include <string.h>
#include <time.h>
#include <initializer_list>

typedef CFeedbackDelay D;
static const float Rate = 48000.0f;
static const unsigned Block = 256;

static int s_nFailed = 0;

static void Check (bool bOK, const char *pWhat)
{
	printf ("%s: %s\n", bOK ? "ok" : "FAILED", pWhat);
	if (!bOK) s_nFailed++;
}

static float Noise (void)
{
	static unsigned s = 12345;
	s = s * 1664525u + 1013904223u;
	return (float) (int) s / 2147483648.0f;
}

static bool Near (float a, float b)
{
	return fabsf (a - b) < 1e-5f;
}

// The output for an impulse (in each channel as given), nFrames long
static void Impulse (D &d, float fL, float fR, float *pL, float *pR, unsigned nFrames)
{
	float inL[Block], inR[Block];
	for (unsigned n = 0; n < nFrames; n += Block)
	{
		memset (inL, 0, sizeof inL);
		memset (inR, 0, sizeof inR);
		if (n == 0) { inL[0] = fL; inR[0] = fR; }
		d.Process (inL, inR, pL + n, pR + n, Block);
	}
}

static void Set (D &d, float fLeft, float fRight, float fFeedback, float fTone, float fPingPong)
{
	d.SetParameter (D::ParameterTimeLeft, fLeft);
	d.SetParameter (D::ParameterTimeRight, fRight);
	d.SetParameter (D::ParameterFeedback, fFeedback);
	d.SetParameter (D::ParameterTone, fTone);
	d.SetParameter (D::ParameterPingPong, fPingPong);
	d.SetParameter (D::ParameterLevel, 1.0f);
	d.Clear ();		// the times at once, not gliding from the defaults
}

int main (int argc, char **argv)
{
	static float L[Block * 100], R[Block * 100];
	const unsigned N = Block * 100;		// 0.53 s

	// Echoes: 100 ms left, 150 ms right, each half the last
	{
		D d (Rate);
		Set (d, 100, 150, 0.5f, 20000, 0);
		Impulse (d, 1, 1, L, R, N);
		bool bOK = Near (L[4800], 1) && Near (L[9600], 0.5f) && Near (L[14400], 0.25f)
			&& Near (R[7200], 1) && Near (R[14400], 0.5f) && Near (R[21600], 0.25f);
		double fElse = 0;
		for (unsigned i = 0; i < N; i++)
		{
			if (i % 4800 != 0 || i == 0) fElse += fabsf (L[i]);
			if (i % 7200 != 0 || i == 0) fElse += fabsf (R[i]);
		}
		Check (bOK && fElse < 1e-5, "echoes at their times, each the feedback times the last");
	}

	// Ping-pong: the input as mono into the left; the echoes alternate
	{
		D d (Rate);
		Set (d, 100, 100, 0.5f, 20000, 1);
		Impulse (d, 1, 1, L, R, N);
		Check (Near (L[4800], 1) && Near (R[4800], 0) && Near (R[9600], 0.5f)
		       && Near (L[9600], 0) && Near (L[14400], 0.25f) && Near (R[14400], 0),
		       "ping-pong: left, right, left");
	}

	// The tone: each echo darker, so its peak falls faster than the feedback
	{
		D d (Rate);
		Set (d, 100, 100, 0.5f, 1000, 0);
		Impulse (d, 1, 1, L, R, N);
		float fPeak[3] = { 0, 0, 0 };
		for (unsigned k = 0; k < 3; k++)
			for (unsigned i = 4800 * (k + 1); i < 4800 * (k + 2); i++)
				fPeak[k] = fmaxf (fPeak[k], fabsf (L[i]));
		printf ("tone 1000 Hz: echo peaks %.3f %.3f %.3f\n", fPeak[0], fPeak[1], fPeak[2]);
		Check (fPeak[0] < 1 && fPeak[1] < 0.5f * fPeak[0] && fPeak[2] < 0.5f * fPeak[1],
		       "the tone darkens each echo more");
	}

	// Stable at the extremes: noise in, every corner of the parameters
	{
		bool bOK = true;
		float fWorst = 0;
		const float Time[] = { 1, 2000 }, Feedback[] = { 0, 0.95f }, Tone[] = { 100, 20000 },
			    Cross[] = { 0, 0.5f, 1 };
		for (float t : Time) for (float f : Feedback) for (float c : Cross) for (float o : Tone)
		{
			D d (Rate);
			Set (d, t, t * 0.7f + 1, f, o, c);
			float inL[Block], inR[Block], outL[Block], outR[Block];
			for (unsigned n = 0; n < Rate * 10; n += Block)
			{
				for (unsigned i = 0; i < Block; i++) { inL[i] = 0.5f * Noise (); inR[i] = 0.5f * Noise (); }
				d.Process (inL, inR, outL, outR, Block);
				for (unsigned i = 0; i < Block; i++)
				{
					if (!isfinite (outL[i]) || !isfinite (outR[i])) bOK = false;
					fWorst = fmaxf (fWorst, fmaxf (fabsf (outL[i]), fabsf (outR[i])));
				}
			}
		}
		printf ("extremes: largest output %.2f (input peak 0.5)\n", fWorst);
		Check (bOK && fWorst < 0.5f / (1 - 0.95f), "finite and bounded at the extremes");
	}

	// A change of time glides: no step in a sine's echo
	{
		D d (Rate);
		Set (d, 375, 375, 0, 20000, 0);
		float inL[Block], inR[Block], outL[Block], outR[Block];
		float fLast = 0, fSteady = 0, fChange = 0;
		unsigned nPhase = 0;
		for (unsigned n = 0; n < Rate * 2; n += Block)
		{
			if (n == Block * 150) d.SetParameter (D::ParameterTimeLeft, 300);
			for (unsigned i = 0; i < Block; i++, nPhase++)
				inL[i] = inR[i] = sinf (2 * 3.14159265f * 440 * nPhase / Rate);
			d.Process (inL, inR, outL, outR, Block);
			for (unsigned i = 0; i < Block; i++)
			{
				float fStep = fabsf (outL[i] - fLast);
				fLast = outL[i];
				if (n > Rate / 2 && n < Block * 150) fSteady = fmaxf (fSteady, fStep);
				if (n >= Block * 150) fChange = fmaxf (fChange, fStep);
			}
		}
		printf ("time 375 -> 300 ms: largest step %.3f (steady %.3f)\n", fChange, fSteady);
		Check (fChange < 3 * fSteady, "a change of time glides (no click)");
	}

	// Off: level 0 stops it; on again, it starts silent
	{
		D d (Rate);
		Set (d, 100, 100, 0.9f, 20000, 0);
		Impulse (d, 1, 1, L, R, Block * 4);
		d.SetParameter (D::ParameterLevel, 0);
		Impulse (d, 0, 0, L, R, Block);
		bool bOff = d.IsOff ();
		d.SetParameter (D::ParameterLevel, 1);
		Impulse (d, 0, 0, L, R, N);
		float fPeak = 0;
		for (unsigned i = 0; i < N; i++) fPeak = fmaxf (fPeak, fabsf (L[i]) + fabsf (R[i]));
		Check (bOff && fPeak == 0, "off at level 0; on again, the old echoes are gone");
	}

	// The same from full lines (they are not zeroed: it is on the audio core),
	// till they are all written again, the time gliding to the longest: as a
	// new delay, bit for bit
	{
		D d (Rate), Fresh (Rate);
		Set (d, 1500, 2000, 0.9f, 8000, 0.3f);
		Set (Fresh, 1500, 2000, 0.9f, 8000, 0.3f);
		float inL[Block], inR[Block], outL[2][Block], outR[2][Block];
		auto In = [&] { for (unsigned i = 0; i < Block; i++) { inL[i] = Noise (); inR[i] = Noise (); } };
		for (unsigned n = 0; n < 4 * Rate; n += Block) { In (); d.Process (inL, inR, outL[0], outR[0], Block); }
		for (D *p : { &d, &Fresh })
		{
			p->SetParameter (D::ParameterLevel, 0);
			memset (inL, 0, sizeof inL);
			memset (inR, 0, sizeof inR);
			p->Process (inL, inR, outL[0], outR[0], Block);
			p->SetParameter (D::ParameterLevel, 1);
			p->SetParameter (D::ParameterTimeLeft, 2000);
			p->SetParameter (D::ParameterTimeRight, 3);
		}
		bool bSame = true;
		float fPeak = 0;
		for (unsigned n = 0; n < 8 * Rate; n += Block)
		{
			In ();
			d.Process (inL, inR, outL[0], outR[0], Block);
			Fresh.Process (inL, inR, outL[1], outR[1], Block);
			if (memcmp (outL[0], outL[1], sizeof outL[0]) || memcmp (outR[0], outR[1], sizeof outR[0])) bSame = false;
			for (unsigned i = 0; i < Block; i++) fPeak = fmaxf (fPeak, fabsf (outL[0][i]));
		}
		Check (bSame && fPeak > 0.1f, "on again from full lines: as a new one, sample for sample");
	}

	// Speed
	{
		D d (Rate);
		Set (d, 375, 500, 0.5f, 3000, 0.5f);
		float inL[Block], inR[Block], outL[Block], outR[Block];
		for (unsigned i = 0; i < Block; i++) { inL[i] = Noise (); inR[i] = Noise (); }
		const unsigned Blocks = 20000;
		struct timespec t0, t1;
		clock_gettime (CLOCK_MONOTONIC, &t0);
		for (unsigned n = 0; n < Blocks; n++) d.Process (inL, inR, outL, outR, Block);
		clock_gettime (CLOCK_MONOTONIC, &t1);
		double ns = ((t1.tv_sec - t0.tv_sec) * 1e9 + (t1.tv_nsec - t0.tv_nsec)) / (Blocks * Block);
		printf ("ns per frame: %.1f (%g)\n", ns, outL[0]);
	}

	printf (s_nFailed ? "%d FAILED\n" : "all hold\n", s_nFailed);
	return s_nFailed != 0;
}
