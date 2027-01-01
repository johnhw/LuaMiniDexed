// CTGTone on the host: see tone-test.sh
#include "tgtone.h"
#include "tgparam.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <string>
#include <vector>

static int s_nFailed = 0;
static void Check (bool bOK, const std::string &rWhat, double fGot = 0)
{
	printf ("%s: %s (%g)\n", bOK ? "ok" : "FAILED", rWhat.c_str (), fGot);
	if (!bOK) s_nFailed++;
}
static uint32_t s_nRandom = 1;
static unsigned Random (unsigned n)	{ s_nRandom = s_nRandom * 1664525 + 1013904223; return (s_nRandom >> 8) % n; }
static float Noise (void)		{ return Random (65536) * (2 / 65536.f) - 1; }

static const float Rate = 48000;
static const unsigned N = 128;

// The settings by their numbers in tgparam.h
struct TSet
{
	float f[TGParamCount];
	TSet (void)
	{
		memset (f, 0, sizeof f);
		f[TGParamCutoff] = 99, f[TGParamFilterPoles] = 4;
		f[TGParamCompressorThreshold] = -20, f[TGParamCompressorRatio] = 5, f[TGParamCompressorAttack] = 5, f[TGParamCompressorRelease] = 200;
	}
	void To (CTGTone &r) const	{ for (unsigned n = 0; n < TGParamCount; n++) r.ApplyParam (n, f[n]); }
};
static const unsigned Mine[] = { TGParamCutoff, TGParamResonance, TGParamFilterMode, TGParamFilterDrive, TGParamFilterOutput,
	TGParamFilterPoles, TGParamCompressor, TGParamCompressorPreGain, TGParamCompressorThreshold, TGParamCompressorRatio,
	TGParamCompressorAttack, TGParamCompressorRelease };
static const struct { unsigned n; int nMin, nMax; } Range[] =
{
	{ TGParamCutoff, 0, 99 }, { TGParamResonance, 0, 99 }, { TGParamFilterMode, 0, 2 }, { TGParamFilterDrive, 0, 99 },
	{ TGParamFilterOutput, 0, 3 }, { TGParamFilterPoles, 1, 4 }, { TGParamCompressor, 0, 1 }, { TGParamCompressorPreGain, -24, 24 },
	{ TGParamCompressorThreshold, -60, 0 }, { TGParamCompressorRatio, 1, 20 }, { TGParamCompressorAttack, 1, 1000 }, { TGParamCompressorRelease, 10, 5000 },
};

// What the DX7 does with its one side: Dexed::effects' filter, and the compressor
struct TMono
{
	PluginFx Fx;
	PluginFxNL NL;
	Compressor Comp { Rate };
	TSet Set;
	TMono (void)	{ Fx.init (Rate), NL.init (Rate); }
	void Process (float *p)
	{
		const float *f = Set.f;
		Fx.Mode = f[TGParamFilterMode], Fx.Cutoff = f[TGParamCutoff] / 99.0f, Fx.Reso = f[TGParamResonance] / 99.0f;
		NL.Drive = f[TGParamFilterDrive] / 99.0f, NL.Output = f[TGParamFilterOutput], NL.Poles = f[TGParamFilterPoles];
		if (Fx.Mode != 0 || Fx.Cutoff < 1) Fx.process (p, N);	// (open, the DX7 still has its DC filter)
		if (Fx.Mode != 0) NL.process (Fx, p, N);
		if (f[TGParamCompressor] < 0.5f) return;
		Comp.setPreGain_dB (f[TGParamCompressorPreGain]);
		Comp.setThresh_dBFS (f[TGParamCompressorThreshold]);
		Comp.setCompressionRatio (f[TGParamCompressorRatio]);
		Comp.setAttack_sec (f[TGParamCompressorAttack] / 1000.0f, Rate);
		Comp.setRelease_sec (f[TGParamCompressorRelease] / 1000.0f, Rate);
		Comp.doCompression (p, N);
	}
};

static void Run (CTGTone &r, float *pL, float *pR)
{
	r.Process (pL, pR, N);
}

// A chord's chunk, of sines, dying slowly
struct TChord
{
	double fTime = 0;
	double fLevel = 0.3;
	float Next (void)
	{
		const double t = fTime / Rate;
		fTime++;
		return fLevel * (sin (2 * M_PI * 131 * t) + sin (2 * M_PI * 196 * t + 1) + 0.5 * sin (2 * M_PI * 660 * t));
	}
};
// The most that a line through its neighbours is off, over a run: a step shows, a sound of low pitch does not
static double Bend (const std::vector<float> &rX, size_t nFrom, size_t nTo)
{
	double f = 0;
	for (size_t i = nFrom + 2; i < nTo; i++) f = fmax (f, fabs (rX[i] - 2. * rX[i - 1] + rX[i - 2]));
	return f;
}

int main (void)
{
	Check (sizeof Mine / sizeof *Mine == sizeof Range / sizeof *Range, "all the settings are tried");

	// Off: nothing is changed
	{
		CTGTone Tone (Rate);
		TSet ().To (Tone);
		unsigned nOff = 0;
		for (unsigned c = 0; c < 200; c++)
		{
			float L[N], R[N], L0[N], R0[N];
			for (unsigned i = 0; i < N; i++) L[i] = L0[i] = Noise (), R[i] = R0[i] = Noise ();
			Run (Tone, L, R);
			nOff += memcmp (L, L0, sizeof L) != 0 || memcmp (R, R0, sizeof R) != 0;
		}
		Check (nOff == 0, "all of it off: no sample is changed", nOff);
	}

	// Two alike sides are the DX7's one, bit for bit: every kind of filter, each setting moved as it plays
	// (but what a click is kept from: the kind of filter, and the compressor's switch)
	{
		unsigned nSides = 0, nDiffer = 0, nOne = 0, nSounds = 0;
		for (unsigned k = 0; k < 240; k++)
		{
			CTGTone Tone (Rate), One (Rate);	// (one side: a mono core's)
			TMono Mono;
			TSet &rSet = Mono.Set;
			for (const auto &r : Range) rSet.f[r.n] = r.nMin + (int) Random (r.nMax - r.nMin + 1);
			rSet.f[TGParamFilterMode] = k % 3;
			if (k % 12 == 0) rSet.f[TGParamCutoff] = 99;
			for (unsigned c = 0; c < 150; c++)
			{
				if (c % 5 == 4)
				{
					const auto &r = Range[Random (sizeof Range / sizeof *Range)];
					if (   r.n != TGParamFilterMode && r.n != TGParamFilterOutput && r.n != TGParamFilterPoles && r.n != TGParamCompressor
					    && (r.n != TGParamCutoff || k % 12 != 0))
					{
						rSet.f[r.n] = r.nMin + (int) Random (r.nMax - r.nMin + (r.n != TGParamCutoff));
					}
				}
				rSet.To (Tone), rSet.To (One);
				float L[N], R[N], M[N], O[N];
				for (unsigned i = 0; i < N; i++) L[i] = R[i] = M[i] = O[i] = c > 120 ? 0 : Noise () * 0.5f;
				Run (Tone, L, R);
				Mono.Process (M);
				One.Process (O, 0, N);
				nSides += memcmp (L, R, sizeof L) != 0;
				for (unsigned i = 0; i < N; i++)
				{
					nDiffer += L[i] != M[i];
					nOne += O[i] != M[i];
					nSounds += M[i] != 0;
				}
			}
		}
		Check (nSides == 0, "two alike sides stay alike", nSides);
		Check (nOne == 0, "one side is the DX7's, samples that differ", nOne);
		Check (nDiffer == 0 && nSounds > 3000000, "and are the DX7's one, samples that differ", nDiffer);
	}

	// The lift: more of the top, as loud as it was; both sides alike, and one as two; back at 0 nothing of it is left, and
	// neither way clicks
	{
		for (int nSound = 0; nSound < 2; nSound++)	// (the chord, and noise)
		{
			CTGTone Tone (Rate), One (Rate);
			TSet Set;
			TChord Chord;
			Chord.fLevel = 0.1;
			std::vector<float> X, Y;
			unsigned nDiffer = 0, nLeft = 0;
			for (unsigned c = 0; c < 2400; c++)
			{
				Set.f[TGParamLift] = c >= 400 && c < 1200 ? 99 : 0;
				Set.To (Tone), Set.To (One);
				float L[N], R[N], O[N];
				for (unsigned i = 0; i < N; i++) X.push_back (L[i] = R[i] = O[i] = nSound == 0 ? Chord.Next () : Noise () * 0.2f);
				Run (Tone, L, R);
				One.Process (O, 0, N);
				nDiffer += memcmp (L, R, sizeof L) != 0;
				for (unsigned i = 0; i < N; i++) nDiffer += fabsf (O[i] - L[i]) > 1e-5f;
				Y.insert (Y.end (), L, L + N);
				if (c >= 2200) nLeft += memcmp (L, &X[c * N], sizeof L) != 0;
			}
			// (the top: what is left of a first difference)
			auto Power = [] (const std::vector<float> &r, unsigned a, unsigned b, bool bTop)
			{
				double f = 0;
				for (unsigned i = a * N + 1; i < b * N; i++) { const double x = bTop ? r[i] - r[i - 1] : r[i]; f += x * x; }
				return f;
			};
			// (noise is nearly all top as it is)
			const std::string What = nSound == 0 ? "the lift, a chord: " : "the lift, noise: ";
			const double fTop = 10 * log10 (Power (Y, 600, 1200, true) / Power (X, 600, 1200, true) * Power (X, 600, 1200, false) / Power (Y, 600, 1200, false));
			const double fLoud = 10 * log10 (Power (Y, 600, 1200, false) / Power (X, 600, 1200, false));
			Check (fTop > (nSound == 0 ? 1.5 : 0.1), What + "its top is up, dB", fTop);
			Check (fabs (fLoud) < 3, What + "its level stays, dB", fLoud);
			Check (nDiffer == 0, What + "the sides alike, and one side as two", nDiffer);
			Check (nLeft == 0, What + "back at 0: no sample is changed", nLeft);
			if (nSound != 0) continue;
			const double fSteady = Bend (Y, 700 * N, 1100 * N);
			Check (fSteady < 6 * Bend (X, 700 * N, 1100 * N), What + "the level does not flutter inside a wave", fSteady / Bend (X, 700 * N, 1100 * N));
			Check (Bend (Y, 395 * N, 600 * N) < 1.2 * fSteady && Bend (Y, 1195 * N, 2400 * N) < 1.2 * fSteady, What + "no click as it comes and goes", fSteady);
		}
		CTGTone Tone (Rate);		// (from silence, and into it)
		TSet Set;
		Set.f[TGParamLift] = 99;
		Set.To (Tone);
		bool bFinite = true;
		double fMost = 0;
		for (unsigned c = 0; c < 300; c++)
		{
			float L[N], R[N];
			for (unsigned i = 0; i < N; i++) L[i] = R[i] = c % 100 < 50 ? 0 : 0.5f * Noise ();
			Run (Tone, L, R);
			for (float f : L) bFinite = bFinite && isfinite (f), fMost = fmax (fMost, fabs (f));
		}
		Check (bFinite && fMost < 1.5, "the lift from silence and into it: no burst, at the most", fMost);
	}

	// The picture: what is twice as loud on the left stays so through the compressor
	{
		CTGTone Tone (Rate);
		TSet Set;
		Set.f[TGParamCompressor] = 1, Set.f[TGParamCompressorThreshold] = -40;
		Set.To (Tone);
		TChord Chord;
		double fOff = 0, fMost = 0, fIn = 0;
		for (unsigned c = 0; c < 400; c++)
		{
			float L[N], R[N];
			for (unsigned i = 0; i < N; i++) L[i] = Chord.Next (), R[i] = 0.5f * L[i], fIn = fmax (fIn, fabs (L[i]));
			Run (Tone, L, R);
			for (unsigned i = 0; i < N; i++) fOff = fmax (fOff, fabs (L[i] - 2 * R[i]));
			if (c > 100) for (float f : L) fMost = fmax (fMost, fabs (f));
		}
		Check (fOff < 1e-6 && fMost < 0.5 * fIn, "the compressor: the picture stays, and it compresses, to", fMost / fIn);
	}

	// Its level is of both: one side alone is compressed as much, whichever it is
	{
		double fGain[2];
		for (int nSide = 0; nSide < 2; nSide++)
		{
			CTGTone Tone (Rate);
			TSet Set;
			Set.f[TGParamCompressor] = 1, Set.f[TGParamCompressorThreshold] = -40;
			Set.To (Tone);
			TChord Chord;
			double fIn = 0, fOut = 0;
			for (unsigned c = 0; c < 400; c++)
			{
				float X[2][N] = { { 0 } }, X0[N];
				for (unsigned i = 0; i < N; i++) X[nSide][i] = X0[i] = Chord.Next ();
				Run (Tone, X[0], X[1]);
				if (c > 100) for (unsigned i = 0; i < N; i++) fIn += X0[i] * X0[i], fOut += X[nSide][i] * X[nSide][i];
			}
			fGain[nSide] = sqrt (fOut / fIn);
		}
		Check (fGain[0] < 0.2 && fabs (fGain[0] - fGain[1]) < 1e-6, "one side alone is compressed, whichever it is, to", fGain[0]);
	}

	// No click: from any kind of filter to any other, and the compressor on and off, the sound bends no more than it
	// does before and after. (A step of 0.02 would be 0.02 here; the chord itself is under 0.003)
	{
		struct TKind { float fMode, fOutput, fPoles, fCutoff; } Kinds[] =
			{ { 0, 0, 4, 99 }, { 0, 0, 4, 60 }, { 1, 0, 4, 60 }, { 1, 1, 4, 60 }, { 1, 2, 4, 40 }, { 1, 3, 4, 60 }, { 2, 0, 1, 60 }, { 2, 0, 4, 50 } };
		double fWorst = 0;
		for (const TKind &rFrom : Kinds) for (const TKind &rTo : Kinds) for (int nComp = 0; nComp < 4; nComp++)
		{
			CTGTone Tone (Rate);
			TSet Set;
			TChord Chord;
			std::vector<float> X;
			const bool bMono = nComp == 1 || nComp == 2;
			Set.f[TGParamResonance] = 40;
			for (unsigned c = 0; c < 200; c++)
			{
				const TKind &r = c < 77 ? rFrom : rTo;
				Set.f[TGParamFilterMode] = r.fMode, Set.f[TGParamFilterOutput] = r.fOutput;
				Set.f[TGParamFilterPoles] = r.fPoles, Set.f[TGParamCutoff] = r.fCutoff;
				Set.f[TGParamCompressor] = c < 77 ? nComp & 1 : nComp >> 1;
				Set.To (Tone);
				float L[N], R[N];
				for (unsigned i = 0; i < N; i++) L[i] = R[i] = Chord.Next ();
				if (bMono) Tone.Process (L, 0, N);
				else Run (Tone, L, R);
				X.insert (X.end (), L, L + N);
			}
			const double fSteady = fmax (Bend (X, 60 * N, 77 * N), Bend (X, 150 * N, 200 * N));
			fWorst = fmax (fWorst, Bend (X, 77 * N, 120 * N) - 1.5 * fSteady);
		}
		Check (fWorst < 0.002, "no click from one filter to another, or as the compressor goes on and off", fWorst);
	}

	// Each setting moved in every chunk, as a curve has it, between its steps too: no number that is none, no level
	// past what a DX7's reaches (synthengine.cpp's MostSample), and quiet once there is nothing to hear
	{
		double fMost = 0, fLeft = 0;
		for (unsigned k = 0; k < 400; k++)
		{
			CTGTone Tone (Rate);
			TSet Set;
			for (const auto &r : Range) Set.f[r.n] = r.nMin + (int) Random (r.nMax - r.nMin + 1);
			TChord Chord;
			Chord.fLevel = k % 2 ? 0.5 : 0.05;
			const unsigned nEvery = 1 + Random (40);
			for (unsigned c = 0; c < 300; c++)
			{
				if (c < 200 && c % nEvery == 0) for (int n = 0; n < 3; n++)
				{
					const auto &r = Range[Random (sizeof Range / sizeof *Range)];
					Set.f[r.n] = r.nMin + (r.nMax - r.nMin) * (Random (1001) / 1000.f);
				}
				if (c == 200) Set.f[TGParamResonance] = 50, Set.f[TGParamCompressorPreGain] = 0;	// (it does not sound by itself)
				Set.To (Tone);
				float L[N], R[N];
				for (unsigned i = 0; i < N; i++) L[i] = c < 200 ? Chord.Next () : 0, R[i] = c < 200 ? Chord.fLevel * Noise () : 0;
				Run (Tone, L, R);
				for (float f : L) { if (!(fabsf (f) < 1e6f)) { Check (false, "a finite sample", f); return 1; } fMost = fmax (fMost, fabs (f)); }
				for (float f : R) { if (!(fabsf (f) < 1e6f)) { Check (false, "a finite sample", f); return 1; } fMost = fmax (fMost, fabs (f)); }
				if (c > 290) for (unsigned i = 0; i < N; i++) fLeft = fmax (fLeft, fmax (fabs (L[i]), fabs (R[i])));
			}
		}
		Check (fMost < 100, "400 runs with everything moved: the most", fMost);
		Check (fLeft < 1e-3, "and quiet after them", fLeft);
	}

	// A panic: once it is silent the compressor does not hold down what comes; Clear: from silence, the settings at once
	{
		for (int nHow = 0; nHow < 3; nHow++)
		{
			CTGTone Tone (Rate), New (Rate);
			TSet Set;
			Set.f[TGParamCompressor] = 1, Set.f[TGParamCompressorRelease] = 5000;
			Set.To (Tone), Set.To (New);
			TChord Chord;
			for (unsigned c = 0; c < 300; c++)
			{
				float L[N], R[N];
				for (unsigned i = 0; i < N; i++) L[i] = R[i] = c < 250 ? 3 * Chord.Next () : 0;
				if (c == 250 && nHow == 1) Tone.Calm ();
				Run (Tone, L, R);
			}
			if (nHow == 2) Tone.Clear ();
			double fA = 0, fB = 0;
			TChord Again;
			for (unsigned c = 0; c < 20; c++)
			{
				float L[N], R[N], L1[N], R1[N];
				for (unsigned i = 0; i < N; i++) L[i] = R[i] = L1[i] = R1[i] = Again.Next ();
				Run (Tone, L, R), Run (New, L1, R1);
				for (unsigned i = 0; i < N; i++) fA += L[i] * L[i], fB += L1[i] * L1[i];
			}
			const double fRatio = sqrt (fA / fB);
			if (nHow == 0) Check (fRatio < 0.7, "a release of 5 s holds the next notes down, to", fRatio);
			else Check (fRatio > 0.95, nHow == 1 ? "after a panic they are as loud as from new" : "after Clear too", fRatio);
		}
	}
	printf (s_nFailed ? "%d FAILED\n" : "all right\n", s_nFailed);
	return s_nFailed != 0;
}
