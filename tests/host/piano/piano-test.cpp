// The core piano: see piano-test.sh. "names": its parameters' names, for tools/corecheck.lua
#include "tonegenerator.h"
using namespace piano;
namespace piano { extern const TCoreInfo Info; }
#include "../cores/everycore.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <algorithm>
#include <string>
#include <vector>

typedef CToneGenerator G;
typedef std::vector<float> Sound;
static const unsigned Rate = 48000, Block = 64;
static int s_nFailed = 0;

static void Check (bool bOK, const char *pWhat, double fGot = 0)
{
	printf ("%s: %s (%g)\n", bOK ? "ok" : "FAILED", pWhat, fGot);
	if (!bOK) s_nFailed++;
}

static G *Make (const std::string &rVoice, unsigned nRate = Rate)
{
	G *p = new G ({ G::MaxVoices, nRate });
	float V[G::VoiceParams] = { 0 };
	V[ParamTouch] = 50, V[ParamRing] = 100, V[ParamDetune] = 10, V[ParamStiffness] = 28;
	for (size_t n = 0; n < rVoice.size ();)
	{
		const size_t nIs = rVoice.find ('=', n), nEnd = std::min (rVoice.find (' ', n), rVoice.size ());
		const std::string Name = rVoice.substr (n, nIs - n);
		unsigned i = 0;
		while (i < G::VoiceParams && Name != Info.GetParamName (i)) i++;
		if (i == G::VoiceParams) Check (false, ("no such parameter: " + Name).c_str ());
		else V[i] = atof (rVoice.c_str () + nIs + 1);
		n = nEnd + 1;
	}
	p->LoadVoiceParams (V);
	p->SetVoices (G::MaxVoices);
	return p;
}
static Sound Play (G *p, unsigned nFrames)
{
	Sound X;
	while (X.size () < nFrames)
	{
		float B[Block];
		p->Render (B, Block);
		X.insert (X.end (), B, B + Block);
	}
	for (float f : X) if (!(fabsf (f) < 2000)) { Check (false, "a finite sample", f); break; }
	return X;
}
static double Level (const Sound &X, size_t nFrom, size_t nTo)	// dB, rms
{
	double f = 1e-20;
	for (size_t i = nFrom; i < nTo; i++) f += X[i] * X[i];
	return 10 * log10 (f / (nTo - nFrom));
}
static double Partial (const Sound &X, size_t nFrom, size_t n, double fHz, unsigned Rate = ::Rate)	// dB, a partial's peak
{
	double c = 0, s = 0;
	for (size_t i = 0; i < n; i++)
	{
		const double w = 0.5 - 0.5 * cos (6.283185307 * i / n), a = 6.283185307 * fHz * i / Rate;
		c += w * X[nFrom + i] * cos (a), s += w * X[nFrom + i] * sin (a);
	}
	return 20 * log10 (4 * sqrt (c * c + s * s) / n + 1e-12);
}
static unsigned Notes (G *p) { unsigned nDown, nPedals; return p->GetVoiceCount (nDown, nPedals); }

static double Hz (double fKey) { return 440 * exp2 ((fKey - 69) / 12); }
// How far a note is from its pitch, in cents
static double Off (const Sound &X, double fHz, unsigned nRate)
{
	double fMost = -999, fBest = 0;
	for (int c = -60; c <= 60; c += 2)
	{
		const double f = Partial (X, nRate / 10, nRate, fHz * exp2 (c / 1200.0), nRate);
		if (f > fMost) fMost = f, fBest = c;
	}
	return fBest;
}

int main (int argc, char **argv)
{
	if (argc > 1 && !strcmp (argv[1], "names"))
	{
		for (unsigned i = 0; i < G::VoiceParams; i++) printf ("%s ", Info.GetParamName (i));
		return 0;
	}
	char Text[200];
	auto One = [] (const char *pVoice, int nKey, int nVelocity, unsigned nFrames, unsigned nRate = Rate)
	{
		G *p = Make (pVoice, nRate);
		p->keydown (nKey, nVelocity);
		const Sound X = Play (p, nFrames);
		delete p;
		return X;
	};

	// In tune, at each rate there is; and about as loud
	for (unsigned nRate : { 44100u, 48000u, 96000u, 192000u })
	{
		double fWorst = 0, fQuiet = 999, fLoud = -999;
		int nWorst = 0;
		for (int nKey : { 21, 33, 45, 57, 69, 81, 93, 101, 108 })
		{
			const Sound X = One ("", nKey, 100, nRate * 3 / 2, nRate);
			const double c = Off (X, Hz (nKey), nRate), l = Level (X, nRate / 20, nRate / 2);
			if (fabs (c) > fabs (fWorst)) fWorst = c, nWorst = nKey;
			fQuiet = fmin (fQuiet, l), fLoud = fmax (fLoud, l);
		}
		snprintf (Text, sizeof Text, "at %u Hz: %.1f to %.1f dB, and the worst pitch in cents, key %d", nRate, fQuiet, fLoud, nWorst);
		Check (fabs (fWorst) <= 8 && fQuiet > -36 && fLoud < -14, Text, fWorst);
	}
	// Each key at 48 kHz, which voicing.h is for
	{
		double fApart = 0;
		float fPeak = 0;
		int nApart = 0;
		for (int nKey = 21; nKey <= 108; nKey++)
		{
			const Sound X = One ("", nKey, 100, 24000);
			for (float f : X) fPeak = fmaxf (fPeak, fabsf (f));
			const double d = Level (X, 2400, 24000) - (-24 - (nKey > 60 ? (nKey - 60) * 0.08 : 0));
			if (fabs (d) > fabs (fApart)) fApart = d, nApart = nKey;
		}
		snprintf (Text, sizeof Text, "every key as loud as it is to be (else tests/host/piano/voicing.sh is to run again); key %d is off by dB", nApart);
		Check (fabs (fApart) < 0.6, Text, fApart);
		Check (fPeak < 1.5f, "the highest peak of a note at velocity 100", fPeak);
	}
	// By velocity: softer, and duller
	for (int nKey : { 28, 52, 76, 96 })
	{
		const Sound A = One ("", nKey, 20, 24000), B = One ("", nKey, 70, 24000), C = One ("", nKey, 127, 24000);
		const double a = Level (A, 0, 24000), b = Level (B, 0, 24000), c = Level (C, 0, 24000);
		auto Dull = [&] (const Sound &X) { return Partial (X, 4800, 9600, Hz (nKey)) - Partial (X, 4800, 9600, Hz (nKey) * 3); };
		snprintf (Text, sizeof Text, "key %d at velocities 20, 70, 127: %.1f %.1f %.1f dB, and the third partial lower by", nKey, a, b, c);
		Check (a < b - 4 && b < c - 4 && a > c - 40 && Dull (A) > Dull (C) + 1, Text, Dull (A) - Dull (C));
	}
	// Its parameters do what they say
	{
		auto Falls = [&] (const char *pVoice) { const Sound X = One (pVoice, 52, 100, 96000); return Level (X, 24000, 28800) - Level (X, 91200, 96000); };
		const double a = Falls (""), b = Falls ("decay=80"), c = Falls ("decay=-80");
		snprintf (Text, sizeof Text, "decay: in 1.4 s a note falls by %.1f, with more %.1f and with less %.1f dB", a, b, c);
		Check (b < a - 2 && c > a + 6, Text);
		auto Third = [&] (const char *pVoice) { const Sound X = One (pVoice, 52, 100, 24000); return Partial (X, 4800, 9600, Hz (52) * 4) - Partial (X, 4800, 9600, Hz (52)); };
		const double d = Third ("hammer=100") - Third ("hammer=-100");
		Check (d > 6, "hammer: the fourth partial, higher by dB", d);
		auto Sharp = [&] (const char *pVoice)		// (the eighth partial, in cents)
		{
			const Sound X = One (pVoice, 40, 100, 72000);
			double fMost = -999, fAt = 0;
			for (int c = -20; c < 90; c++)
			{
				const double f = Partial (X, 4800, 48000, 8 * Hz (40) * exp2 (c / 1200.0));
				if (f > fMost) fMost = f, fAt = c;
			}
			return fAt;
		};
		const double s = Sharp ("stiffness=100 detune=0"), z = Sharp ("stiffness=0 detune=0");
		Check (s > z + 1, "stiffness: the eighth partial is sharp, by cents", s - z);
		G *p = Make (""), *q = Make ("release=100");
		for (G *r : { p, q }) r->keydown (52, 100), Play (r, 24000), r->keyup (52);
		const Sound X = Play (p, 24000), Y = Play (q, 24000);
		Check (Level (X, 14400, 24000) < -55 && Level (Y, 14400, 24000) > Level (X, 14400, 24000) + 15, "the damper, and with the longest release, dB more", Level (Y, 14400, 24000) - Level (X, 14400, 24000));
		Play (p, 5 * Rate);
		Check (Notes (p) == 0 && Level (Play (p, 4800), 0, 4800) < -190, "then it has ended: notes", Notes (p));
		delete p; delete q;
	}
	// The bend goes where it should, and back
	{
		G *p = Make ("");
		p->keydown (57, 100);
		Play (p, 4800);
		p->SetVoiceParam (ParamCoarse, 0);
		p->SetVoiceParam (ParamFine, 100);
		const Sound X = Play (p, 72000);
		Check (fabs (Off (X, Hz (58), Rate)) <= 4, "a semitone by Fine: cents beside it", Off (X, Hz (58), Rate));
		delete p;
	}
	// Anything at all from a curve or a file
	{
		G *p = Make ("");
		unsigned nSeed = 1;
		auto Any = [&] { nSeed = nSeed * 1103515245 + 12345; return (nSeed >> 16) & 0x7FFF; };
		static const float Wild[] = { -1e30f, 1e30f, -1, 0, 1, 2, 3, 4, 5, 6, 15, 48, 99, 200, 65536, -4096, 0.5f, 1e-30f };
		for (unsigned i = 0; i < 6000; i++)
		{
			const unsigned n = Any () % (Any () % 4 ? (unsigned) ParamCount : G::VoiceParams);
			const float v = Wild[Any () % 18];
			if (Any () & 1) p->SetVoiceParam (n, v); else p->MoveVoiceParam (n, Any () % 4 ? v : NAN);
			if (Any () % 4 == 0) p->keydown (Any () & 127, Any () & 127);
			if (Any () % 4 == 0) p->keyup (Any () & 127);
			if (Any () % 16 == 0) p->Control (Any () % G::ControlUnknown, Any () & 127);
			float f = 0;
			for (float x : Play (p, Block)) f = fmaxf (f, fabsf (x));
			if (!(f < 2000)) { Check (false, "wild values", i); break; }		// (32 of the loudest notes, 12 dB up)
		}
		p->Control (G::ControlPanic, 0);
		Play (p, 2000);
		Check (Level (Play (p, 1000), 0, 1000) < -190, "and silence after wild values");
		delete p;
	}

	// (a piano's own noise has steps, so GivenUp does not look for clicks: the strings alone, after the knock)
	{
		G *p = Make ("board=-100 ring=0 hammer=-100");
		for (int i = 0; i < 32; i++) p->keydown (40 + i, 100);
		const Sound X = Play (p, 24000);
		p->SetVoices (1);
		const Sound Y = Play (p, 2048);
		float a = 0, b = 0;
		for (size_t i = 12001; i < X.size (); i++) a = fmaxf (a, fabsf (X[i] - X[i - 1]));
		b = fabsf (Y[0] - X.back ());
		for (size_t i = 1; i < Y.size (); i++) b = fmaxf (b, fabsf (Y[i] - Y[i - 1]));
		Check (b < 1.5f * a, "31 notes given up at once: the largest step, times that before", b / a);
		delete p;
	}
	auto MakeTG = [] { return Make ("decay=60"); };
	GivenUp ([] { return Make ("release=-100 decay=100"); }, false, Check);
	Obeys (MakeTG, Check);
	Keys (MakeTG, Check);
	return s_nFailed != 0;
}
