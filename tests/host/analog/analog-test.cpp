// The core analog (analog-test.sh): what is beside its harmonics, its pitch, its oscillators together, its filter, its ends, wild values
#include "tonegenerator.h"
using namespace analog;
namespace analog { extern const TCoreInfo Info; }
#include "../cores/everycore.h"
#include "../cores/spectrum.h"
#include <stdio.h>
#include <string.h>
#include <string>

typedef CToneGenerator G;
typedef std::vector<float> Sound;
static const unsigned Rate = 48000, Chunk = 128, N = 1 << 15;
static int s_nFailed = 0;
static void Check (bool bOK, const char *pWhat, double fGot = 0)
{
	printf ("%s: %s (%g)\n", bOK ? "ok" : "FAILED", pWhat, fGot);
	if (!bOK) s_nFailed++;
}

// A TG whose voice is a plain one, no filter, but for what the text says: "osc1.wave=2 mod=60"
static G *Make (const std::string &rVoice, unsigned nTimes = 1)
{
	G *p = new G ({ G::MaxVoices, Rate, nTimes });
	float V[G::VoiceParams] = { 0 };
	V[OscWave] = WaveSaw;
	V[OscWidth] = V[OscParams + OscWidth] = 50;
	V[OscTrack] = V[OscParams + OscTrack] = 1;
	V[OscStack] = V[OscParams + OscStack] = 1;
	V[ParamRing] = V[ParamNoise] = -48, V[ParamFilterCutoff] = 135, V[ParamKeySync] = 1;
	CDX7Notes::Init (V + ParamCount);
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
static Sound Right;			// (Play's other side)
static Sound Play (G *p, unsigned nFrames)
{
	Sound X;
	Right.clear ();
	while (X.size () < nFrames)
	{
		float B[2 * Chunk];
		p->Render (B, Chunk);
		X.insert (X.end (), B, B + Chunk), Right.insert (Right.end (), B + Chunk, B + 2 * Chunk);
	}
	X.resize (nFrames), Right.resize (nFrames);
	for (float f : Right) if (!(fabsf (f) < 1000)) { Check (false, "a finite sample on the right", f); break; }
	for (float f : X) if (!(fabsf (f) < 1000)) { Check (false, "a finite sample", f); break; }
	return X;
}
static float Peak (const Sound &rX) { float f = 0; for (float x : rX) f = fmaxf (f, fabsf (x)); return f; }
static unsigned Sounding (G *p) { unsigned a, b; return p->GetVoiceCount (a, b); }
static Sound Note (const std::string &rVoice, uint8_t uchKey, unsigned nFrames = N, float fOwn = 0)
{
	G *p = Make (rVoice);
	p->keydown (uchKey, 127);
	p->SetNotePitch (uchKey, fOwn);
	Play (p, 20000);
	const Sound X = Play (p, nFrames);
	delete p;
	return X;
}
// How loud a sound is at a frequency, dB (a sine of 1: 0)
static double At (const Sound &rX, double fHz)
{
	const auto A = Spectrum (&rX[0], N);
	const int nBin = lround (fHz * N / Rate);
	double f = 0;
	for (int j = nBin - 4; j <= nBin + 4; j++) f += norm (A[j]);
	static double fOne = 0;
	if (fOne == 0)
	{
		Sound S (N);
		for (unsigned i = 0; i < N; i++) S[i] = sinf (2 * M_PI * 1000 * i / Rate);
		const auto B = Spectrum (&S[0], N);
		const int n = lround (1000. * N / Rate);
		for (int j = n - 4; j <= n + 4; j++) fOne += norm (B[j]);
	}
	return 10 * log10 (f / fOne + 1e-30);
}

int main (int nArgs, char **)
{
	if (nArgs > 1)
	{
		for (unsigned n = 0; n < Info.nVoiceParams; n++) puts (Info.GetParamName (n));
		return 0;
	}
	char Text[240];

	// What is no harmonic, from a bass to 2.6 kHz. (Synchronized: osc 1 above osc 2, whose pitch is the key's)
	static const struct { const char *pVoice; double fMost[3]; } Clean[] =
	{
		{ "osc1.wave=1", { -90, -90, -90 } }, { "osc1.wave=2", { -90, -90, -85 } }, { "osc1.wave=2 osc1.width=5", { -80, -75, -60 } },
		{ "osc1.wave=3", { -75, -60, -50 } }, { "osc1.wave=4", { -75, -60, -50 } }, { "osc1.wave=4 osc1.width=10", { -75, -60, -50 } },
		{ "sync=1 osc1.coarse=7 osc2.wave=3 osc2.level=-48", { -70, -55, -45 } },
		{ "sync=1 osc1.wave=4 osc1.width=30 osc1.coarse=19 osc2.level=-48", { -70, -55, -45 } },
		{ "sync=1 osc1.wave=2 osc1.coarse=14 osc2.level=-48", { -70, -55, -45 } },
		{ "sync=1 osc1.wave=1 osc1.coarse=5 osc2.level=-48", { -70, -55, -45 } },
		{ "osc1.wave=1 osc2.wave=1 osc2.level=-48 mod=80", { -85, -85, -80 } },
		{ "osc1.wave=3 osc2.wave=1 osc2.level=-48 mod=70", { -70, -55, -45 } },
	};
	for (const auto &r : Clean) for (unsigned i = 0; i < 3; i++)
	{
		const int nKey = (const int[]) { 40, 76, 100 }[i];
		// (a pitch of its own, so that no harmonic folds onto another)
		const double f = Beside (Note (r.pVoice, nKey, N, 0.031f), HzOf (nKey + 0.031), 8.0 * Rate / N);
		snprintf (Text, sizeof Text, "%s, key %d: what is beside its harmonics, dB", r.pVoice, nKey);
		Check (f < r.fMost[i], Text, f);
	}

	// Its pitch: how far a harmonic's phase goes in a second
	double fOff = 0;
	for (const char *pVoice : { "osc1.wave=1", "osc1.wave=3", "osc1.wave=4 osc1.width=20", "sync=1 osc1.coarse=7 osc2.level=-48" }) for (int nKey : { 28, 60, 84 })
	{
		const Sound X = Note (pVoice, nKey, 2 * N + N / 4);
		const double fHz = HzOf (nKey);
		const unsigned nBin = lround (fHz * N / Rate);
		const double fFrom = arg (Spectrum (&X[0], N)[nBin]), fTo = arg (Spectrum (&X[N + N / 4], N)[nBin]);
		const double fTurns = fHz * (N + N / 4) / Rate, fApart = remainder ((fTo - fFrom) / (2 * M_PI) - fTurns, 1);
		fOff = fmax (fOff, fabs (1200 * log2 ((fTurns + fApart) / fTurns)));
	}
	Check (fOff < 0.1, "the pitch of any wave, cents off", fOff);

	// The waves themselves: a saw's harmonics go by 1 / n, a square's are the odd ones, a triangle's by 1 / n^2
	{
		const Sound S = Note ("osc1.wave=3", 45), P = Note ("osc1.wave=4", 45), T = Note ("osc1.wave=2", 45);
		const double f = HzOf (45), fFirst = At (S, f);
		for (int n : { 2, 5, 20, 60 })
		{
			snprintf (Text, sizeof Text, "a saw's harmonic %d, dB from where it should be", n);
			const double fIs = At (S, n * f) - fFirst + 20 * log10 (n);
			Check (fabs (fIs) < (n < 30 ? 0.3 : 1.2), Text, fIs);
		}
		Check (fabs (fFirst - 20 * log10 (0.12 * 2 / M_PI)) < 0.2, "a saw's first, dB", fFirst);
		Check (At (P, 2 * f) < At (P, f) - 60 && fabs (At (P, 3 * f) - At (P, f) + 9.54) < 0.2, "a square has the odd ones", At (P, 2 * f));
		Check (fabs (At (T, 3 * f) - At (T, f) + 19.08) < 0.2, "a triangle's third", At (T, 3 * f) - At (T, f));
	}

	// One sine moving the other: the sidebands are Bessel functions, as an operator of the DX7's gives
	for (int nMod : { 50, 67, 83 })
	{
		snprintf (Text, sizeof Text, "osc1.wave=1 osc2.wave=1 osc2.level=-48 osc2.track=0 osc2.coarse=-24 mod=%d", nMod);
		const Sound X = Note (Text, 84);
		const double fIndex = 4 * M_PI * pow (2, (nMod - 99) / 8.0), fC = HzOf (84), fM = HzOf (36);
		double fWorst = 0;
		for (int n = 0; n < 5; n++)
		{
			const double fWant = 20 * log10 (fabs (jn (n, fIndex)) * 0.12);
			if (fWant > -60) fWorst = fmax (fWorst, fabs (At (X, fC + n * fM) - fWant));
		}
		snprintf (Text, sizeof Text, "mod %d: the sidebands, dB from the sums", nMod);
		Check (fWorst < 0.3, Text, fWorst);
	}

	// A stack: as loud as one, whatever its number; and with its width, or a pulse's, moved nothing jumps
	{
		auto Power = [] (const Sound &X) { double f = 0; for (float x : X) f += x * x; return 10 * log10 (f / X.size ()); };
		const double f1 = Power (Note ("osc1.wave=3", 50, 2 * N)), f7 = Power (Note ("osc1.wave=3 osc1.stack=7 osc1.spread=40", 50, 2 * N));
		Check (fabs (f7 - f1) < 1.5, "seven saws as loud as one, dB", f7 - f1);
	}

	// The filter. A saw through it against the same with none: 24 dB an octave, 12, a band, a high pass
	{
		static const struct { const char *pType; double fAt[4]; double fWithin; } Types[] =		// (dB at 1/4, 1, 4, 8 times the cutoff)
		{
			{ "filter.type=2", { -1.1, -12, -49, -73 }, 1.5 }, { "filter.type=1", { -0.5, -6, -24.6, -36 }, 1.5 },
			{ "filter.type=4", { -24.6, -6, -0.5, -0.1 }, 1.5 }, { "filter.type=3", { -6.5, 0, -6.5, -12 }, 1.5 },
		};
		const double f = HzOf (33);			// 55 Hz: its harmonic 16 is at 880, key 81
		const Sound Plain = Note ("osc1.wave=3 osc1.level=-20", 33);
		for (const auto &r : Types)
		{
			snprintf (Text, sizeof Text, "osc1.wave=3 osc1.level=-20 filter.cutoff=81 %s", r.pType);
			const Sound X = Note (Text, 33);
			double fWorst = 0;
			for (unsigned i = 0; i < 4; i++)
			{
				const double fHz = f * (const int[]) { 4, 16, 64, 128 }[i], fIs = At (X, fHz) - At (Plain, fHz);
				if (fabs (fIs - r.fAt[i]) > fabs (fWorst)) fWorst = fIs - r.fAt[i];
			}
			snprintf (Text, sizeof Text, "%s: dB from what it should be", r.pType);
			Check (fabs (fWorst) < r.fWithin, Text, fWorst);
		}
	}
	// At the most resonance it sings by itself, in tune with its cutoff, and no louder for a harder start
	for (int nKey : { 48, 72, 96 })
	{
		const Sound X = Note ("osc1.wave=3 osc1.level=-40 filter.type=2 filter.resonance=99 filter.cutoff=60 filter.track=100", nKey);
		double fMost = -200, fAt = 0;
		for (double c = -60; c <= 60; c += 2) { const double f = HzOf (nKey + c / 100), g = At (X, f); if (g > fMost) fMost = g, fAt = c; }
		snprintf (Text, sizeof Text, "the filter sings at key %d: cents off; and it is %.1f dB, its peak %.3f", nKey, fMost, Peak (X));
		Check (fabs (fAt) <= 30 && fMost > -24 && Peak (X) < 0.4f, Text, fAt);
	}
	// Driven hard, it is denser, and not much louder
	{
		const Sound A = Note ("osc1.wave=3 filter.type=2 filter.cutoff=90", 45), B = Note ("osc1.wave=3 filter.type=2 filter.cutoff=90 filter.drive=99", 45);
		Check (Peak (B) < 2 * Peak (A) && Peak (B) > 0.3f * Peak (A), "driven: how loud against none", Peak (B) / Peak (A));
	}

	// The bass that the resonance takes: none of it is given back, or all; and the drive's bend makes it thick, with more of all the harmonics
	{
		auto First = [] (const char *pMore) { return At (Note (std::string ("osc1.wave=1 osc1.level=-24 filter.type=2 filter.cutoff=100 ") + pMore, 45), HzOf (45)); };
		const double f = First (""), fNone = First ("filter.resonance=80"), fAll = First ("filter.resonance=80 filter.bass=100"), fHalf = First ("filter.resonance=80 filter.bass=50");
		snprintf (Text, sizeof Text, "the bass under resonance: %.1f dB with none of it given back, %.1f with half, and with all", fNone - f, fHalf - f);
		Check (fNone - f < -12 && fHalf - f > fNone - f + 4 && fabs (fAll - f) < 0.5, Text, fAll - f);
		const Sound X = Note ("osc1.wave=1 filter.type=2 filter.cutoff=110 filter.drive=50", 45);
		const double fThird = At (X, 3 * HzOf (45)) - At (X, HzOf (45));
		Check (fThird > -16 && fThird < -6, "a sine driven: its third harmonic, dB", fThird);
	}
	// The sub: an octave or two below Osc 1, whatever Osc 1 is; a square or a sine
	for (const char *pVoice : { "osc1.wave=0 sub.wave=2 sub.octaves=1", "osc1.wave=0 sub.wave=1 sub.octaves=2", "osc1.wave=0 sub.wave=2 sub.octaves=2 width=100" })
	{
		const int nDown = strstr (pVoice, "octaves=2") ? 24 : 12;
		const Sound X = Note (pVoice, 69);
		const double f = At (X, HzOf (69 - nDown)), fWant = 20 * log10 (strstr (pVoice, "wave=1") ? 0.12 : 0.12 * 4 / M_PI), fBeside = Beside (X, HzOf (69 - nDown), 8.0 * Rate / N);
		snprintf (Text, sizeof Text, "%s: dB from as loud as it should be; %.0f dB beside it", pVoice, fBeside);
		Check (fabs (f - fWant) < 0.2 && fBeside < -60, Text, f - fWant);
	}
	// Two sides: with no filter their mean is the sound in mono, with push, sync and ring; each side alike in loudness, and apart; and a width of 0 is both the same
	for (const char *pVoice : { "osc1.stack=7 osc1.spread=30", "osc1.stack=4 osc2.wave=4 osc2.stack=3 osc2.coarse=7", "osc2.wave=3 osc2.fine=9", "osc1.stack=3 osc1.spread=12 osc2.wave=1 osc2.coarse=12 osc2.stack=2 osc2.spread=5 mod=60", "osc2.wave=3 osc2.fine=9 osc2.level=-9", "osc1.stack=2 osc1.width=30 osc1.spread=40 osc2.wave=3 osc2.stack=2 osc2.spread=10 sync=1 osc1.coarse=7" })
	{
		const Sound M = Note (pVoice, 50);
		const bool bSame = M == Right;
		const Sound L = Note (std::string (pVoice) + " width=100", 50), R = Right;
		float fApart = 0;
		double l = 0, r = 0, s = 0, m = 0;
		for (unsigned i = 0; i < N; i++)
		{
			fApart = fmaxf (fApart, fabsf ((L[i] + R[i]) / 2 - M[i]));
			l += L[i] * L[i], r += R[i] * R[i], s += (L[i] - R[i]) * (L[i] - R[i]) / 4, m += M[i] * M[i];
		}
		snprintf (Text, sizeof Text, "%s, wide: its mean against mono; the sides %.1f dB, the left %.1f dB louder", pVoice, 10 * log10 (s / m), 10 * log10 (l / r));
		Check (bSame && fApart < (strstr (pVoice, "mod") ? 2e-3f : 2e-5f) && s > 0.03 * m && fabs (10 * log10 (l / r)) < 1.5, Text, fApart);
	}
	// The width turned up and down in a note: no jump
	{
		G *p = Make ("osc1.wave=1 osc2.wave=1 osc2.coarse=7 filter.type=2 filter.cutoff=90 filter.resonance=40");
		p->keydown (45, 127);
		Play (p, 9600);
		float fMost = 0, fLast[2] = { 0, 0 }, fPlain = 0;
		for (unsigned n = 0; n < 60; n++)
		{
			if (n >= 20) p->SetVoiceParam (ParamWidth, n % 4 < 2 ? 100 : 0);
			const Sound L = Play (p, Chunk), R = Right;
			for (unsigned i = 0; i < L.size (); i++)
			{
				if (n + i > 0) (n < 20 ? fPlain : fMost) = fmaxf (n < 20 ? fPlain : fMost, fmaxf (fabsf (L[i] - fLast[0]), fabsf (R[i] - fLast[1])));
				fLast[0] = L[i], fLast[1] = R[i];
			}
		}
		Check (fMost < 2.5f * fPlain, "the width moved: the steepest step against the sound's own", fMost / fPlain);
		delete p;
	}

	// Each ends; an oscillator that is off is silent; the noise is there
	for (const char *pVoice : { "env.rate4=80", "env.rate4=80 filter.type=2 filter.resonance=99 filter.cutoff=60", "osc1.wave=0 env.rate4=80", "osc1.wave=0 noise=0 env.rate4=80",
				    "env.level3=0 env.level2=0 env.rate2=80 env.rate3=80", "osc1.wave=0 osc2.wave=1 ring=0 env.rate4=80" })
	{
		G *p = Make (pVoice);
		p->keydown (60, 100);
		const float f = Peak (Play (p, 9600));
		p->keyup (60);
		Play (p, 96000);
		snprintf (Text, sizeof Text, "%s: it ends", pVoice);
		Check (Sounding (p) == 0 && Peak (Play (p, 1000)) == 0 && (f > 0.05f || strstr (pVoice, "osc1.wave=0")), Text, f);
		delete p;
	}
	Check (Peak (Note ("osc1.wave=0", 60)) == 0, "no oscillator: silence", Peak (Note ("osc1.wave=0", 60)));
	Check (Peak (Note ("osc1.wave=0 noise=0", 60)) > 0.08f, "the noise", Peak (Note ("osc1.wave=0 noise=0", 60)));
	{
		auto Power = [] (unsigned nTimes)
		{
			G *p = Make ("osc1.wave=0 noise=-18 filter.type=2 filter.cutoff=100", nTimes);
			p->keydown (60, 127);
			Play (p, 9600);
			double f = 0;
			for (float x : Play (p, 192000)) f += x * x;
			delete p;
			return 10 * log10 (f);
		};
		const double f = Power (8) - Power (1);
		Check (fabs (f) < 0.2, "the noise (soft: the filter bends a loud one) at 8 times the rate, dB from as it is", f);
	}
	// The mean of a synchronized wave, and of two of one pitch multiplied, is taken off
	for (const char *pVoice : { "sync=1 osc1.coarse=7 osc2.level=-48", "osc1.level=-48 osc2.wave=3 osc2.level=-48 ring=0" })
	{
		const Sound X = Note (pVoice, 57, 48000);
		double fMean = 0;
		for (float f : X) fMean += f / X.size ();
		snprintf (Text, sizeof Text, "%s: its mean", pVoice);
		Check (fabs (fMean) < 0.002, Text, fMean);
	}
	// A note is the same by itself and among seven others: each lane is a note's own
	{
		G *a = Make ("osc1.wave=4 osc2.wave=3 osc2.coarse=7 mod=40 filter.type=2 filter.resonance=50 filter.cutoff=70"), *b = Make ("osc1.wave=4 osc2.wave=3 osc2.coarse=7 mod=40 filter.type=2 filter.resonance=50 filter.cutoff=70"),
		  *c = Make ("osc1.wave=4 osc2.wave=3 osc2.coarse=7 mod=40 filter.type=2 filter.resonance=50 filter.cutoff=70");
		for (int n = 0; n < 6; n++) a->keydown (40 + 5 * n, 100), b->keydown (40 + 5 * n, 100);
		a->keydown (77, 100), c->keydown (77, 100);
		const Sound A = Play (a, 9600), B = Play (b, 9600), C = Play (c, 9600);
		float f = 0;
		for (unsigned i = 0; i < A.size (); i++) f = fmaxf (f, fabsf (A[i] - B[i] - C[i]));
		Check (f < 1e-5f && Peak (C) > 0.01f, "a note among others: what differs", f);
		delete a; delete b; delete c;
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
			const float f = Peak (Play (p, Chunk));
			if (!(f < 1000)) { Check (false, "wild values", i); break; }
		}
		p->Control (G::ControlPanic, 0);
		Play (p, 1000);
		Check (Peak (Play (p, 1000)) == 0, "and silence after wild values");
		delete p;
	}

	auto MakeTG = [] { return Make ("osc1.wave=1 env.rate4=90"); };
	// (in a panic a soft note's gain goes a shorter way: else that is steeper than a low sine itself)
	GivenUp ([] { return Make ("osc1.wave=1 env.rate4=90 env.velocity_sens=7"); }, true, Check);
	Obeys (MakeTG, Check);
	Keys (MakeTG, Check);
	return s_nFailed != 0;
}
