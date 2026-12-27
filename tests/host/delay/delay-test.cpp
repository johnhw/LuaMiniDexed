// Host tests of src/audio/effect_delay.cpp (run by delay-test.sh): the
// echoes' times and gains, ping-pong, the tone, stability at the extremes,
// a change of time without a click, off and on again, and the speed.
//
// Exit status 0 if every check holds.

#include "effect_delay.h"
#include "beats.h"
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

// The names of the notes in time, against their lengths: "1/8d" is half a beat and half as long again.
// The arguments are lua/notemod.lua's Syncs: the same, and the delay's are the first of them
static void Names (int argc, char **argv)
{
	bool bOK = argc - 1 == sizeof Beats / sizeof Beats[0];
	char All[200] = "";
	for (int i = 1; bOK && i < argc; i++)
	{
		int nUp = 0, nDown = 1;
		char ch = 0;
		sscanf (argv[i], "%d/%d%c", &nUp, &nDown, &ch);	// ("off": 0)
		const float f = 4.0f * nUp / nDown * (ch == 'd' ? 1.5f : ch == 't' ? 2 / 3.0f : 1.0f);
		if (fabsf (f - Beats[i - 1]) > 1e-6f) { printf ("%s: %g, not %g\n", argv[i], Beats[i - 1], f); bOK = false; }
		if (i <= (int) DelayBeats) snprintf (All + strlen (All), sizeof All - strlen (All), "%s%s", i > 1 ? "," : "", argv[i]);
	}
	Check (bOK && !strcmp (All, DELAY_BEAT_NAMES), "the notes in time are as long as their names say, in C++ and in Lua");
}

int main (int argc, char **argv)
{
	Names (argc, argv);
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

	// In time with the tempo: each note at its time, at 120 and at 90 beats a minute; one longer
	// than the line halved; 0 the time in ms again
	{
		D d (Rate);
		Set (d, 100, 150, 0, 20000, 0);
		static const struct { unsigned nNote; float fBeats; } Notes[] =
			{ { 1, 0.125f }, { 2, 1 / 6.0f }, { 4, 1 / 3.0f }, { 6, 0.5f }, { 8, 0.75f }, { 9, 1 }, { 14, 4 } };
		bool bOK = true;
		static float l[96000 * 2 + Block], r[96000 * 2 + Block];
		for (float fBPM : { 120.0f, 90.0f }) for (auto &n : Notes)
		{
			d.SetTempo (fBPM);
			d.SetParameter (D::ParameterSyncLeft, n.nNote);
			d.SetParameter (D::ParameterSyncRight, n.nNote == 9 ? 0 : 9);
			d.Clear ();
			float fTime = n.fBeats * 60 / fBPM;
			if (fTime > 2) fTime /= 2;
			Impulse (d, 1, 1, l, r, (unsigned) (Rate * 2.01f) / Block * Block);
			unsigned at[2] = { 0, 0 };
			for (unsigned i = 1; i < (unsigned) (Rate * 2.005f); i++)
			{
				if (fabsf (l[i]) > fabsf (l[at[0]])) at[0] = i;
				if (fabsf (r[i]) > fabsf (r[at[1]])) at[1] = i;
			}
			const float fRight = n.nNote == 9 ? 0.15f : 60 / fBPM;
			if (fabsf (at[0] - fTime * Rate) > 1 || fabsf (at[1] - fRight * Rate) > 1) bOK = false;
		}
		Check (bOK, "in time with the tempo: notes, dotted and triplets, each side its own");
	}

	// A change of tempo bends the echoes little: a sine's echo at the frequency it had, nearly; and it gets there.
	// The time in ms stays where it is
	{
		D d (Rate);
		Set (d, 300, 300, 0, 20000, 0);
		d.SetParameter (D::ParameterSyncLeft, 9);
		d.Clear ();
		float inL[Block], inR[Block], outL[Block], outR[Block];
		static float s[48000 * 8 + Block], sr[48000 * 8 + Block];
		unsigned n = 0;
		for (; n < Rate * 8; n += Block)
		{
			if (n == Block * 375) d.SetTempo (122.4f);		// (at 2 s: 2%)
			for (unsigned i = 0; i < Block; i++) inL[i] = inR[i] = sinf (2 * 3.14159265f * 500 * ((n + i) % 48000) / Rate);
			d.Process (inL, inR, outL, outR, Block);
			memcpy (s + n, outL, sizeof outL);
			memcpy (sr + n, outR, sizeof outR);
		}
		// (the time between rising zero crossings: 96 samples)
		float fLast = 0, fMost = 0, fLeast = 1000, fRight = 0;
		for (unsigned i = (unsigned) Rate + 1; i < Rate * 8; i++)
		{
			if (s[i - 1] < 0 && s[i] >= 0)
			{
				const float t = i - s[i] / (s[i] - s[i - 1]);
				if (fLast > 0) { fMost = fmaxf (fMost, t - fLast); fLeast = fminf (fLeast, t - fLast); }
				fLast = t;
			}
			fRight = fmaxf (fRight, fabsf (sr[i] - sr[i - 96]));
		}
		const float fCents = 1200 * log2f (96 / fLeast);
		printf ("tempo 120 -> 122.4: the echo at most %.1f cents sharp, %.1f flat\n", fCents, 1200 * log2f (fMost / 96));
		// (490.2 ms now: 23529.4 samples)
		float d2 = 0;
		for (unsigned i = (unsigned) (Rate * 7.5f); i < Rate * 8; i++)
			d2 = fmaxf (d2, fabsf (s[i] - sinf (2 * 3.14159265f * 500 * fmodf (i - 23529.41f, 96) / Rate)));
		Check (fCents > 5 && fCents < 40 && fMost < 96.1f && d2 < 0.02f && fRight < 1e-3f, "a change of tempo: a slight bend, then in time");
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
