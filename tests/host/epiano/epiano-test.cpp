// The core epiano: see epiano-test.sh. "names": its parameters' names, for tools/corecheck.lua
#include "tonegenerator.h"
using namespace epiano;
namespace epiano { extern const TCoreInfo Info; }
#include "../cores/everycore.h"
#include "cases.h"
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

static epiano_knobs_t Knobs (const float *c, int nType)
{
	epiano_params_t p = { nType, c[1], c[2], c[3], c[4], c[5], c[6], 0, 0 };
	epiano_knobs_t k;
	epiano_knobs (&k, &p);
	k.thump = k.felt = k.knock = 0;
	return k;
}

// The engine against what the original made of the same (reference.sh)
static void Original (const char *pFile)
{
	FILE *f = fopen (pFile, "rb");
	uint32_t h, nSum = 0x811C9DC5u;
	if (f == 0 || fread (&h, 4, 1, f) != 1) { Check (false, "no reference"); return; }
	epiano_voice_t v;
	FOR_STRIKES
	{
		const epiano_knobs_t K = Knobs (Case[k], type);
		memset (&v, 0, sizeof v);
		epiano_strike (&v, &K, key, vel, 1);
		for (float b : v.b) { int32_t n; memcpy (&n, &b, 4); nSum = Sum (nSum, n); }
		for (int32_t n : { v.i_gain, v.i_kl, v.i_okl, v.i_pamp, (int32_t) v.i_prate, v.i_pphys, v.i_off }) nSum = Sum (nSum, n);
	}
	Check (nSum == h, "every strike's numbers are the original's", nSum);

	epiano_rate_t R;
	epiano_rate (&R, 44100);
	for (int k = 0; k < Cases; k++)
	{
		const float *c = Case[k];
		const epiano_knobs_t K = Knobs (c, (int) c[0]);
		epiano_body_t Body;
		static float X[LetGo + Window];
		memset (X, 0, sizeof X);
		memset (&v, 0, sizeof v);
		epiano_body_init (&Body, &R, K.type);
		for (int i = 0; i < LetGo + Window; i += Chunk)
		{
			if (i == 0) epiano_strike (&v, &K, (int) c[7], (int) c[8], 1);
			if (i == Again && c[9] > 0) epiano_strike (&v, &K, (int) c[7], (int) c[9], 1);
			if (i == LetGo) epiano_release (&v, &K);
			epiano_render (&v, &R, 1, X + i, Chunk, 1, 1);
			epiano_body_render (&Body, &R, K.type, X + i, Chunk);
		}
		double fWorst = -200;
		for (int w = 0; w < Windows; w++)
		{
			float fPeak;
			int16_t S[Window];
			if (fread (&fPeak, 4, 1, f) != 1 || fread (S, 2, Window, f) != Window) { Check (false, "the reference is short"); break; }
			double e = 0, d = 0;
			for (int i = 0; i < Window; i++)
			{
				const double a = S[i] * (double) fPeak / 32767;
				e += a * a, d += (a - X[At[w] + i]) * (a - X[At[w] + i]);
			}
			fWorst = fmax (fWorst, 10 * log10 (d / e));
		}
		char Text[100];
		snprintf (Text, sizeof Text, "case %d, type %g, key %g: what differs from the original, dB", k, (double) c[0], (double) c[7]);
		Check (fWorst < -38, Text, fWorst);
	}
	fclose (f);
}

static G *Make (const std::string &rVoice, unsigned nTimes = 1)
{
	G *p = new G ({ G::MaxVoices, Rate, nTimes });
	float V[G::VoiceParams] = { 0 };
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
static double Partial (const Sound &X, size_t nFrom, size_t n, double fHz)	// dB, a partial's peak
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

int main (int argc, char **argv)
{
	if (argc > 1 && !strcmp (argv[1], "names"))
	{
		for (unsigned i = 0; i < G::VoiceParams; i++) printf ("%s ", Info.GetParamName (i));
		return 0;
	}
	char Text[200];
	Original (argv[1]);

	// A knob moves what it says, and a held note goes on as it was struck
	{
		auto Over = [] (const char *pVoice, unsigned nPartial, int nVelocity)
		{
			G *p = Make (pVoice);
			p->keydown (52, nVelocity);
			const Sound X = Play (p, 24000);
			delete p;
			const double f = 440 * exp2 ((52 - 69) / 12.);
			return Partial (X, 4800, 9600, f * nPartial) - Partial (X, 4800, 9600, f);
		};
		const double a = Over ("", 2, 100), b = Over ("tone=90", 2, 100), c = Over ("tone=-90", 2, 100);
		Check (b > a + 3 && a > c + 3, "tone: the octave, dB over the fundamental, more by", b - c);
		const double d = Over ("bark=80", 4, 110) - Over ("bark=-80", 4, 110);
		Check (d > 6, "bark: the fourth partial, more by, dB", d);
		G *p = Make (""), *q = Make ("");
		p->keydown (60, 100), q->keydown (60, 100);
		Play (p, 4800), Play (q, 4800);
		p->SetVoiceParam (ParamTone, 80), p->SetVoiceParam (ParamDecay, -90);
		const Sound X = Play (p, 9600), Y = Play (q, 9600);
		float f = 0;
		for (size_t i = 0; i < X.size (); i++) f = fmaxf (f, fabsf (X[i] - Y[i]));
		Check (f < 1e-6f, "knobs turned under a held note: what changes", f);
		delete p; delete q;
	}
	// A key has one tine: struck again under the pedal it is one note, and no louder than one struck hard; another key's is another
	{
		G *p = Make ("");
		p->Control (G::ControlSustain, 127);
		for (int n = 0; n < 12; n++) p->keydown (55, 90), Play (p, 1600), p->keyup (55), Play (p, 800);
		Check (Notes (p) == 1, "a key struck twelve times under the pedal: notes", Notes (p));
		const Sound X = Play (p, 9600);
		G *q = Make ("");
		q->keydown (55, 90); Play (q, 2400);
		const double f = Level (X, 0, 9600) - Level (Play (q, 9600), 0, 9600);
		Check (fabs (f) < 9, "and dB over one struck once", f);
		p->keydown (56, 90); Play (p, 64);
		Check (Notes (p) == 2, "with another key: notes", Notes (p));
		p->Control (G::ControlSustain, 0);
		p->keyup (56);
		Play (p, 2 * Rate);
		Check (Notes (p) == 0, "once the pedal is up they end: notes", Notes (p));
		const Sound Z = Play (p, 4800);
		Check (Level (Z, 0, 4800) < -190, "then there is silence, dB", Level (Z, 0, 4800));
		delete p; delete q;
	}
	// Let go before the hammer was there
	{
		G *p = Make ("");
		p->keydown (60, 100); p->keyup (60);
		const Sound X = Play (p, 2 * Rate);
		Check (Notes (p) == 0 && Level (X, 0, 2400) > -80, "down and up at once: a short note, dB", Level (X, 0, 2400));
		delete p;
	}
	// The same at any oversampling; and a type that changes under a chord does not click
	{
		auto Chord = [] (const char *pVoice, unsigned nTimes)
		{
			G *p = Make (pVoice, nTimes);
			for (int n : { 48, 55, 64 }) p->keydown (n, 80);
			const Sound X = Play (p, 24000);
			delete p;
			return X;
		};
		// (192 kHz, 32 times over: 6 MHz, where a body's filters are all but at 1)
		for (const char *pType : { "", "type=1", "type=2", "type=3" })
		{
			auto At = [pType] (unsigned nTimes)
			{
				G *pHigh = new G ({ G::MaxVoices, 192000, nTimes }), *pLike = Make (pType);
				pHigh->LoadVoiceParams (pLike->m_fParam);
				for (int n : { 48, 55, 64 }) pHigh->keydown (n, 80);
				const Sound X = Play (pHigh, 48000);
				delete pHigh;
				delete pLike;
				return Level (X, 9600, 48000);
			};
			const double f = At (32) - At (1);
			Check (fabs (f) < 0.3, "192 kHz and 32 times that, dB from as it is", f);
		}
		const double f = Level (Chord ("", 4), 4800, 24000) - Level (Chord ("", 1), 4800, 24000);
		Check (fabs (f) < 0.1, "at 4 times the rate, dB from as it is", f);
		G *p = Make ("type=2");
		for (int n : { 48, 55, 64 }) p->keydown (n, 80);
		Sound X = Play (p, 24000);
		p->SetVoiceParam (ParamType, 3);
		const Sound Y = Play (p, 9600);
		float fBefore = 0, fAfter = 0;
		for (size_t i = 12001; i < X.size (); i++) fBefore = fmaxf (fBefore, fabsf (X[i] - X[i - 1]));
		for (size_t i = 1; i < 2048; i++) fAfter = fmaxf (fAfter, fabsf (Y[i] - Y[i - 1]));
		Check (fAfter < 4 * fBefore, "the type under a chord: its largest step, times that before", fAfter / fBefore);
		delete p;
	}
	// Loudness by key and velocity
	for (int nKey : { 21, 36, 60, 84, 108 })
	{
		double f[3];
		unsigned n = 0;
		for (int nVelocity : { 20, 70, 127 })
		{
			G *p = Make ("");
			p->keydown (nKey, nVelocity);
			f[n++] = Level (Play (p, 9600), 0, 9600);
			delete p;
		}
		snprintf (Text, sizeof Text, "key %d at velocities 20, 70, 127: %.1f %.1f %.1f dB", nKey, f[0], f[1], f[2]);
		Check (f[0] < f[1] - 3 && f[1] < f[2] - 1 && f[2] > -50, Text, f[2] - f[0]);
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

	auto MakeTG = [] { return Make ("decay=60"); };
	GivenUp ([] { return Make ("release=-100 decay=100"); }, true, Check);
	Obeys (MakeTG, Check);
	Keys (MakeTG, Check);
	return s_nFailed != 0;
}
