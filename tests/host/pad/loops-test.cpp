// The pad's loops (src/cores/pad/loops.h) against the few plain lines that each stands for, to the bit, at random settings:
// loops-test [BLOCKS] (pad-test.sh). It runs on a 64-bit ARM too, where the plain lines round a product and its sum once, as
// the compiler had them.
#include "loops.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
using namespace pad;

static const unsigned Most = 512;
static uint32_t s_n = 1;
static uint32_t Random (void)	{ s_n ^= s_n << 13; s_n ^= s_n >> 17; s_n ^= s_n << 5; return s_n; }
static float Within (float a, float b)	{ return a + (b - a) * ((Random () >> 8) * (1.0f / (1 << 24))); }
static float Joined (float a, float b, float c)		// a + b * c
{
#ifdef __aarch64__
	return fmaf (b, c, a);
#else
	return a + b * c;
#endif
}
static float Alone (float a)
{
	volatile float f = a;
	return f;
}

static void PlainRead (const int16_t *pTable, unsigned nShift, const uint32_t *pPhase, uint32_t nStep, float (*pOut)[2], unsigned nFrames)
{
	for (unsigned c = 0; c < 2; c++) for (unsigned k = 0; k < nFrames; k++)
	{
		const uint32_t n = pPhase[c] + k * nStep;
		const int16_t *p = pTable + (n >> nShift) - 1;
		const float a = p[0], b = p[1], d = p[2], e = p[3], t = (n & ((1u << nShift) - 1)) * (1.0f / (1u << nShift));
		const float c0 = Joined (Alone (b * (2.0f / 3)), a + d, 1.0f / 6), c1 = 0.5f * (d - a), c2 = 0.5f * (a + d) - b,
			    c3 = Joined (0.5f * (b - d), e - a, 1.0f / 6);
		pOut[k][c] = Joined (c0, Alone (Alone (Joined (c2, c3, t) * t) + c1), t);
	}
}

// The filter, one or two stages, each with a left and a right (z: [z1, z2, what it gave][lane])
static void PlainFilter (const TRun &r, float (*z)[4], float (*pSound)[2], unsigned nFrames, unsigned nType)
{
	const bool bTwo = nType == FilterLow24;
	const float m0 = nType == FilterHigh ? 1 : 0, m1 = nType == FilterHigh ? -r.fDamping : nType == FilterBand ? 1 : 0,
		    m2 = nType == FilterHigh ? -1 : nType == FilterBand ? 0 : 1;
	float a[3][4];
	for (unsigned n = 0; n < 3; n++) for (unsigned l = 0; l < 4; l++) a[n][l] = r.a[n][l];
	for (unsigned k = 0; k < nFrames; k++)
	{
		const float x[4] = { pSound[k][0] * r.fScale, pSound[k][1] * r.fScale, bTwo ? z[2][0] : 0, bTwo ? z[2][1] : 0 };
		for (unsigned l = 0; l < 4; l++)
		{
			for (unsigned n = 0; n < 3; n++) a[n][l] += r.d[n][l];
			const float v3 = Alone (x[l]) - z[1][l], v1 = Joined (Alone (a[1][l] * v3), a[0][l], z[0][l]);
			const float v2 = Joined (Joined (z[1][l], a[1][l], z[0][l]), a[2][l], v3);
			z[0][l] = v1 + v1 - z[0][l];
			z[1][l] = v2 + v2 - z[1][l];
			z[2][l] = v2;
			if (bTwo ? l >= 2 : l < 2) pSound[k][l & 1] = bTwo ? v2 : Joined (Joined (Alone (m1 * v1), m0, Alone (x[l])), m2, v2);
		}
	}
}

static bool Same (const void *a, const void *b, unsigned nFloats)	// (0 and -0 are)
{
	const float *p = (const float *) a, *q = (const float *) b;
	for (unsigned i = 0; i < nFloats; i++) if (!(p[i] == q[i])) return false;
	return true;
}

template <unsigned N> static void Notes (unsigned (&nWrong)[4])
{
	static V2 Sound[N][Most + 1], Work[Most];
	static float Plain[N][Most][2], Sum[Most][2];
	const unsigned nFrames = 128 << Random () % 3, nType = 1 + Random () % 4;
	TRun Run[N];
	V4 z[N][3];
	float zPlain[N][3][4];
	const bool bMoves = Random () % 2, bWasTwo = nType == FilterLow24 || Random () % 4 == 0;
	for (unsigned i = 0; i < N; i++)
	{
		TRun &r = Run[i];
		r.pSound = Sound[i], r.z = z[i], r.bMoves = bMoves;
		r.fScale = Within (0.1f, 1), r.fDamping = Within (0.06f, 1.4f), r.fGain = Within (0, 1e-5f), r.fGainStep = Within (-1e-8f, 1e-8f);
		for (unsigned s = 0; s < 2; s++)
		{
			float To[2][3];
			for (float (&t)[3] : To)
			{
				const float g = powf (10, Within (-3, 0.8f));
				t[0] = 1 / (1 + g * (g + r.fDamping)), t[1] = g * t[0], t[2] = g * t[1];
			}
			for (unsigned n = 0; n < 3; n++) for (unsigned l = 2 * s; l < 2 * s + 2; l++)
			{
				if (s == 1 && nType != FilterLow24) r.a[n][l] = r.a[n][l - 2], r.d[n][l] = r.d[n][l - 2];
				else r.a[n][l] = To[0][n], r.d[n][l] = bMoves ? (To[1][n] - To[0][n]) / nFrames : 0;
			}
		}
		for (unsigned n = 0; n < 3; n++) for (unsigned l = 0; l < 4; l++) z[i][n][l] = zPlain[i][n][l] = l < 2 || bWasTwo ? Within (-9000, 9000) : 0;
		for (unsigned k = 0; k < nFrames; k++) for (unsigned c = 0; c < 2; c++) Sound[i][k][c] = Plain[i][k][c] = Within (-30000, 30000);
		PlainFilter (r, zPlain[i], Plain[i], nFrames, nType);
	}
	if (nType == FilterLow24) (bMoves ? Low24<N, true> : Low24<N, false>) (Run, nFrames);
	else if (bWasTwo) for (TRun &r : Run) OneOfTwo (r, nFrames, nType);
	else OneStage (Run[0], Run[N - 1], nFrames, nType);
	const unsigned nWhich = nType == FilterLow24 ? 0 : bWasTwo ? 1 : 2;
	for (unsigned i = 0; i < N; i++) if (!Same (Sound[i], Plain[i], 2 * nFrames) || !Same (z[i], zPlain[i], 12)) nWrong[nWhich]++;

	for (unsigned k = 0; k < nFrames; k++) for (unsigned c = 0; c < 2; c++) Work[k][c] = Sum[k][c] = Within (-1, 1);
	for (unsigned i = 0; i < N; i++)
	{
		float f = Run[i].fGain;
		for (unsigned k = 0; k < nFrames; k++)
		{
			f += Run[i].fGainStep;
			for (unsigned c = 0; c < 2; c++) Sum[k][c] = Joined (Sum[k][c], Plain[i][k][c], f);
		}
	}
	Mix<N> (Work, Run, nFrames);
	if (!Same (Work, Sum, 2 * nFrames)) nWrong[3]++;
}

int main (int argc, char **argv)
{
	const unsigned nBlocks = argc > 1 ? atoi (argv[1]) : 3000;
	unsigned nRead = 0, nWidth = 0, nNotes[4] = { 0 };
	static int16_t Table[(1 << 14) + 3];
	for (int16_t &r : Table) r = Random () % 8 == 0 ? (Random () % 2 ? 32767 : -32768) : (int16_t) Random ();
	for (unsigned n = 0; n < nBlocks; n++)
	{
		static V2 Out[Most];
		static float Plain[Most][2];
		const unsigned nBits = 10 + Random () % 5, nFrames = 128 << Random () % 3;
		const uint32_t Phase[2] = { Random (), Random () }, nStep = Random () >> Random () % 20;
		ReadLoop (Table + 1, 32 - nBits, Phase, nStep, Out, nFrames);
		PlainRead (Table + 1, 32 - nBits, Phase, nStep, Plain, nFrames);
		if (!Same (Out, Plain, 2 * nFrames)) nRead++;

		Notes<1> (nNotes);
		Notes<2> (nNotes);

		static float Left[Most], Right[Most], PlainLeft[Most], PlainRight[Most];
		float fMid = Within (0, 1), fSide = Within (0, 0.5f);
		const float fMidStep = Within (-1e-3f, 1e-3f), fSideStep = Within (-1e-3f, 1e-3f);
		WidthLoop (Out, Left, Right, fMid, fMidStep, fSide, fSideStep, nFrames);
		for (unsigned k = 0; k < nFrames; k++)
		{
			fMid += fMidStep, fSide += fSideStep;
			const float m = Plain[k][0] + Plain[k][1], s = Alone ((Plain[k][0] - Plain[k][1]) * fSide);
			PlainLeft[k] = Joined (s, m, fMid);
			PlainRight[k] = Joined (-s, m, fMid);
		}
		if (!Same (Left, PlainLeft, nFrames) || !Same (Right, PlainRight, nFrames)) nWidth++;
	}
	const struct { const char *pName; unsigned nWrong; } All[] =
	{
		{ "a table read", nRead }, { "the filter of two stages", nNotes[0] }, { "one stage after two", nNotes[1] }, { "one stage", nNotes[2] },
		{ "the gains and the sum", nNotes[3] }, { "the width", nWidth },
	};
	bool bOK = true;
	for (const auto &r : All)
	{
		printf ("%s: %s, as the plain lines have it (%u differences, %u blocks)\n", r.nWrong == 0 ? "ok" : "FAILED", r.pName, r.nWrong, nBlocks);
		if (r.nWrong != 0) bOK = false;
	}
	return bOK ? 0 : 1;
}
