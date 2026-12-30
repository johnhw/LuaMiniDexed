// The core retro (retro-test.sh): what is beside its harmonics, its pitch, its steps, its ends, wild values
#include "tonegenerator.h"
using namespace retro;
namespace retro { extern const TCoreInfo Info; }
#include "../cores/everycore.h"
#include <math.h>
#include <stdio.h>
#include <string.h>
#include <algorithm>
#include <complex>
#include <functional>
#include <string>
#include <vector>

typedef CToneGenerator G;
typedef std::vector<float> Sound;
static const unsigned Rate = 48000, Chunk = 128;
static int s_nFailed = 0;
static void Check (bool bOK, const char *pWhat, double fGot = 0)
{
	printf ("%s: %s (%g)\n", bOK ? "ok" : "FAILED", pWhat, fGot);
	if (!bOK) s_nFailed++;
}

// A TG whose voice is a plain one but for what the text says: "osc1.wave=2 bits=4"
static G *Make (const std::string &rVoice, unsigned nTimes = 1)
{
	G *p = new G (G::MaxVoices, Rate, nTimes);
	float V[G::VoiceParams] = { 0 };
	V[OscWave] = CChipOsc::Pulse;
	V[OscWidth] = V[OscParams + OscWidth] = 50;
	V[OscTrack] = V[OscParams + OscTrack] = 1;
	V[ParamSustain] = 99;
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
		float B[Chunk];
		p->Render (B, Chunk);
		X.insert (X.end (), B, B + Chunk);
	}
	X.resize (nFrames);
	for (float f : X) if (!(fabsf (f) < 200)) { Check (false, "a finite sample", f); break; }
	return X;
}
static float Peak (const Sound &rX) { float f = 0; for (float x : rX) f = fmaxf (f, fabsf (x)); return f; }
static unsigned Sounding (G *p) { unsigned a, b; return p->GetVoiceCount (a, b); }

static std::vector<std::complex<double>> Spectrum (const float *pX, unsigned N)		// (a power of 2; Blackman-Harris)
{
	std::vector<std::complex<double>> A (N);
	for (unsigned i = 0; i < N; i++)
	{
		const double t = 2 * M_PI * i / N;
		A[i] = pX[i] * (.35875 - .48829 * cos (t) + .14128 * cos (2 * t) - .01168 * cos (3 * t));
	}
	for (unsigned i = 1, j = 0; i < N; i++)
	{
		unsigned b = N >> 1;
		for (; j & b; b >>= 1) j ^= b;
		j ^= b;
		if (i < j) std::swap (A[i], A[j]);
	}
	for (unsigned l = 2; l <= N; l <<= 1) for (unsigned i = 0; i < N; i += l) for (unsigned k = 0; k < l / 2; k++)
	{
		const std::complex<double> u = A[i + k], v = A[i + k + l / 2] * std::polar (1., -2 * M_PI * k / l);
		A[i + k] = u + v;
		A[i + k + l / 2] = u - v;
	}
	return A;
}
static double HzOf (double fKey) { return 440 * pow (2, (fKey - 69) / 12); }

// Up to 18 kHz: all that is further than fNear Hz from a multiple of fHz, against what is not, dB
static double Beside (const Sound &rX, double fHz, double fNear)
{
	const auto A = Spectrum (&rX[0], rX.size ());
	const double fBin = (double) Rate / rX.size ();
	double fIn = 0, fOut = 0;
	for (unsigned j = 20; j * fBin < 18000; j++)
		(fabs (j * fBin / fHz - round (j * fBin / fHz)) * fHz <= fNear ? fIn : fOut) += norm (A[j]);
	return 10 * log10 (fOut / fIn);
}

int main (int nArgs, char **)
{
	if (nArgs > 1)
	{
		for (unsigned n = 0; n < Info.nVoiceParams; n++) puts (Info.GetParamName (n));
		return 0;
	}
	static const unsigned N = 1 << 15;
	auto Note = [] (const std::string &rVoice, uint8_t uchKey, unsigned nFrames, float fOwn = 0)
	{
		G *p = Make (rVoice);
		p->keydown (uchKey, 127);
		p->SetNotePitch (uchKey, fOwn);
		Play (p, 20000);
		const Sound X = Play (p, nFrames);
		delete p;
		return X;
	};

	// What is no harmonic, at the plain rate, from a bass to 2.6 kHz. (Linked: osc 2 alone; a ring's osc 2 is an octave up,
	// so that all is still a multiple of the key's pitch)
	static const struct { const char *pVoice; double fMost; } Clean[] =
	{
		{ "osc1.width=30", -80 }, { "osc1.width=1", -65 }, { "osc1.wave=2", -80 }, { "osc1.wave=2 osc1.width=1", -75 },
		{ "osc1.wave=3", -80 }, { "osc1.wave=3 osc1.width=80", -80 }, { "osc1.wave=2 bits=4", -80 }, { "osc1.wave=3 bits=4 osc1.width=70", -80 },
		{ "osc1.wave=2 bits=2 osc1.width=20", -80 }, { "osc1.wave=6", -75 },
		{ "osc1.level=-48 osc2.wave=3 osc2.coarse=7 link=1", -80 }, { "osc1.level=-48 osc2.wave=1 osc2.width=30 osc2.coarse=19 link=1", -80 },
		{ "osc1.level=-48 osc2.wave=2 osc2.coarse=31 link=1 bits=4", -75 }, { "osc1.level=-48 osc2.wave=4 osc2.coarse=5 link=1", -65 },
		{ "osc1.level=-48 osc2.wave=3 osc2.coarse=12 link=2", -80 }, { "osc1.level=-48 osc1.width=20 osc2.wave=2 bits=4 link=3", -80 },
	};
	for (const auto &r : Clean) for (int nKey : { 40, 76, 100 })
	{
		// (a pitch of its own, so that no harmonic folds onto another)
		const double f = Beside (Note (r.pVoice, nKey, N, 0.031f), HzOf (nKey + 0.031), 8.0 * Rate / N);
		char Text[200];
		snprintf (Text, sizeof Text, "%s, key %d: what is beside its harmonics, dB", r.pVoice, nKey);
		Check (f < r.fMost, Text, f);
	}
	// The same with the width moved all the way 2 times a second: beside the harmonics' own sidebands
	for (int nWave : { 1, 2, 3 })
	{
		char Voice[200];
		snprintf (Voice, sizeof Voice, "osc1.wave=%d lfo1.rate=2 route1.source=3 route1.target=%d route1.depth=48", nWave, OscWidth + 1);
		const double f = Beside (Note (Voice, 88, N, 0.031f), HzOf (88.031), 150);
		snprintf (Voice, sizeof Voice, "wave %d, its width moved: what is beside, dB", nWave);
		Check (f < -70, Voice, f);
	}

	// Its pitch: how far a harmonic's phase goes in a second
	double fOff = 0;
	for (const char *pVoice : { "osc1.wave=1", "osc1.wave=2 bits=4", "osc1.wave=3 osc1.width=70", "osc1.wave=5", "osc1.wave=6",
				    "osc1.level=-48 osc2.wave=3 osc2.coarse=7 link=1" })
	{
		for (int nKey : { 28, 60, 84 })
		{
			const Sound X = Note (pVoice, nKey, 2 * N + N / 4);
			const double fHz = HzOf (nKey);
			const unsigned nBin = lround (fHz * N / Rate);
			const double fFrom = arg (Spectrum (&X[0], N)[nBin]), fTo = arg (Spectrum (&X[N + N / 4], N)[nBin]);
			const double fTurns = fHz * (N + N / 4) / Rate, fApart = remainder ((fTo - fFrom) / (2 * M_PI) - fTurns, 1);
			fOff = fmax (fOff, fabs (1200 * log2 ((fTurns + fApart) / fTurns)));
		}
	}
	Check (fOff < 0.1, "the pitch of any wave, cents off", fOff);

	// Steps. A triangle of 4 bits: 16 levels and no others, but for a few samples at each step
	{
		const Sound X = Note ("osc1.wave=2 bits=4", 24, 48000);
		unsigned nBetween = 0, nSeen = 0;
		for (float f : X)
		{
			const float fLevel = (f / 0.12f + 1) * 7.5f;
			if (fabsf (fLevel - roundf (fLevel)) > 0.02f) nBetween++;
			else nSeen |= 1 << (int) roundf (fLevel);
		}
		Check (nSeen == 0xFFFF, "4 bits: every one of 16 levels", nSeen);
		Check (nBetween < X.size () / 4, "and little between them", (double) nBetween / X.size ());
	}
	// The envelope of 4 bits, 50 times a second: a level in 16ths, that stays for 960 samples
	auto Levels = [] (const char *pVoice)			// (the peak of each block)
	{
		G *p = Make (pVoice);
		p->keydown (108, 127);
		std::vector<float> L;
		for (unsigned n = 0; n < 750; n++) L.push_back (Peak (Play (p, Chunk)));
		delete p;
		return L;
	};
	{
		const auto L = Levels ("osc1.wave=2 env.decay=65 env.sustain=0 bits=4 frames=50");
		unsigned nChanges = 0, nLast = 0, nShortest = 1000;
		float fFull = *std::max_element (L.begin (), L.end ());
		std::vector<unsigned> Seen;
		for (unsigned n = 3; n + 1 < L.size () && L[n] > 0; n++)
		{
			if (fabsf (L[n + 1] - L[n]) < 0.02f * fFull) continue;
			if (n - nLast > 1) nChanges++, nShortest = nLast != 0 ? std::min (nShortest, n - nLast) : nShortest;	// (a change is one block, or two)
			nLast = n;
		}
		Check (nChanges >= 8 && nChanges <= 15, "an envelope of 4 bits: its steps", nChanges);
		Check (nShortest >= 6, "at 50 Hz: none sooner than 20 ms after the last, blocks of 2.7 ms", nShortest);
		const auto S = Levels ("osc1.wave=2 env.decay=65 env.sustain=0");
		float fMost = 0;
		for (unsigned n = 3; n + 1 < S.size (); n++) fMost = fmaxf (fMost, fabsf (S[n + 1] - S[n]) / fFull);
		Check (fMost < 0.03f, "and with neither it is smooth", fMost);
	}
	// 1 bit is on or off, and a note let go or died away ends
	for (const char *pVoice : { "bits=1 env.release=50", "bits=4 frames=10 env.release=40", "env.release=40", "bits=1 env.sustain=0 env.decay=50", "osc1.wave=0" })
	{
		G *p = Make (pVoice);
		p->keydown (60, 100);
		const float f = Peak (Play (p, 4800));
		p->keyup (60);
		Play (p, 96000);
		char Text[100];
		snprintf (Text, sizeof Text, "%s: it ends", pVoice);
		Check (Sounding (p) == 0 && Peak (Play (p, 1000)) == 0 && (f > 0.05f || strstr (pVoice, "wave=0")), Text, f);
		delete p;
	}

	// The links. Two pulses rung are one of whether both are up or both down; a gate is silence while the first is down
	{
		const Sound R = Note ("osc1.level=-48 osc2.wave=1 osc2.coarse=12 link=2", 57, 48000);
		unsigned nOdd = 0;
		for (float f : R) nOdd += fabsf (fabsf (f) - 0.12f) > 0.02f;
		Check (nOdd < 4800, "ring: two squares give one of two levels", nOdd);
		const Sound X = Note ("osc1.level=-48 osc2.wave=1 osc2.coarse=24 osc1.width=25 link=3", 33, 48000);
		unsigned nQuiet = 0;
		for (float f : X) nQuiet += fabsf (f) < 0.01f;
		Check (nQuiet > 32000 && nQuiet < 37000, "gate: silent for the other three quarters", nQuiet / 48000.);
		double fMean = 0;
		for (float f : Note ("osc1.level=-48 osc2.wave=3 osc2.coarse=7 link=1", 45, 48000)) fMean += f / 48000;
		Check (fabs (fMean) < 0.002, "a wave that is started again has no mean", fMean);
	}
	// The noises: the long one has no period in 4 cycles of 32 steps; every key's is the same with no key track
	{
		auto Alike = [] (const Sound &X, unsigned nLag)
		{
			double a = 0, b = 0;
			for (unsigned i = 0; i + nLag < X.size (); i++) a += X[i] * X[i + nLag], b += X[i] * X[i];
			return a / b;
		};
		double f = 0;
		const Sound X = Note ("osc1.wave=4", 69, 48000);
		for (unsigned n = 1; n <= 4; n++) f = fmax (f, fabs (Alike (X, lround (n * 48000 / 440.))));
		Check (f < 0.1, "noise: no pitch", f);
		Check (Alike (Note ("osc1.wave=5", 57, 48000), lround (48000 / 220.)) > 0.8, "metal: one", 0);
		G *a = Make ("osc1.wave=4 osc1.track=0"), *b = Make ("osc1.wave=4 osc1.track=0");
		a->keydown (40, 100), b->keydown (90, 100);
		const Sound A = Play (a, 4800), B = Play (b, 4800);
		Check (A == B && Peak (A) > 0.05f, "no key track: the same on every key", Peak (A));
		delete a;
		delete b;
	}

	// Key Track off: not the key's pitch, but the note's own
	{
		const Sound X = Note ("osc1.wave=2 osc1.track=0", 76, N, 7.031f);
		const double f = Beside (X, HzOf (67.031), 8.0 * Rate / N);
		Check (f < -70, "Key Track off: a note's own pitch, dB beside it", f);
	}

	// A chord of every note, all at its loudest and quickest; then anything at all from a curve or a file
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
			const float f = Peak (Play (p, Chunk));
			if (!(f < 200)) { Check (false, "wild values", i); break; }		// (32 notes, 18 dB up)
		}
		p->Control (G::ControlPanic, 0);
		Play (p, 1000);
		Check (Peak (Play (p, 1000)) == 0, "and silence after wild values");
		delete p;
	}

	auto MakeTG = [] { return Make ("osc1.wave=2 velocity=50 env.release=20"); };
	// (in a panic a soft note's gain goes a shorter way: else that is steeper than a low triangle itself)
	GivenUp ([] { return Make ("osc1.wave=2 velocity=30 env.release=20"); }, true, Check);
	Obeys (MakeTG, Check);
	Keys (MakeTG, Check);
	return s_nFailed != 0;
}
