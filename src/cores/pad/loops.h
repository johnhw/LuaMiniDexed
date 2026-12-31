//
// loops.h (the core pad)
//
//
// MiniDexed - Dexed FM synthesizer for bare metal Raspberry Pi
// Copyright (C) 2022  The MiniDexed Team
//
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.
//
// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
// GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License
// along with this program.  If not, see <http://www.gnu.org/licenses/>.
//
// The loops over a block's samples, for tonegenerator.cpp: many sums side by side, in steps, as a Pi 4 looks only about eight
// ahead by itself (notes/performance.md). Each gives the same samples, to the bit, as the few lines that it stands for, which
// the host test pad has beside it. A block is 128 samples or more, a multiple of 64 (twice the audio rate, at the least).
//
#ifndef _loops_h
#define _loops_h

#include <stdint.h>
#include <string.h>
#ifdef __ARM_NEON
#include <arm_neon.h>
#endif

namespace pad
{

// Numbers done at once: NEON's on every Pi but the first
typedef float V2 __attribute__ ((vector_size (8)));		// left, right
typedef float V4 __attribute__ ((vector_size (16)));
typedef int32_t I4 __attribute__ ((vector_size (16)));
typedef uint32_t U4 __attribute__ ((vector_size (16)));

// a + b * c, and a - b * c: rounded once on a 64-bit Pi, whichever product the compiler would have joined to its sum
static inline V4 MulAdd (V4 a, V4 b, V4 c)
{
#ifdef __aarch64__
	return vfmaq_f32 (a, b, c);
#else
	return a + b * c;
#endif
}
static inline V4 MulSub (V4 a, V4 b, V4 c)
{
#ifdef __aarch64__
	return vfmsq_f32 (a, b, c);
#else
	return a - b * c;
#endif
}
// A product by itself, that is not joined to the sum it goes into
static inline V4 Rounded (V4 a)
{
#ifdef __aarch64__
	asm ("" : "+w" (a));
#endif
	return a;
}
static inline V4 Load (const void *p)	{ V4 x; memcpy (&x, p, sizeof x); return x; }
static inline void Store (void *p, V4 x)	{ memcpy (p, &x, sizeof x); }
static inline V4 All (float f)		{ return (V4) { f, f, f, f }; }
// The first halves of both, or the second
static inline V4 Halves (V4 a, V4 b)		{ return __builtin_shuffle (a, b, (I4) { 0, 1, 4, 5 }); }
static inline V4 OtherHalves (V4 a, V4 b)	{ return __builtin_shuffle (a, b, (I4) { 2, 3, 6, 7 }); }
static inline U4 All4 (uint32_t n)	{ return (U4) { n, n, n, n }; }

// Four places in a table, and of the four samples at each, a b d e, what the curve between b and d is made of. They are
// whole numbers: added up as such, and exact
struct TPoints { V4 fSum, fMid, fSlope, fRise, fHalf; };	// a + d, b, (d - a) / 2, e - a, (b - d) / 2
static inline void Points (const int16_t *p0, const int16_t *p1, const int16_t *p2, const int16_t *p3, TPoints &r)
{
#ifdef __aarch64__				// (the compiler does this one sample at a time)
	const int16x4_t p = vld1_s16 (p0), q = vld1_s16 (p1), u = vld1_s16 (p2), v = vld1_s16 (p3);
	const int16x4_t g = vzip1_s16 (p, u), h = vzip2_s16 (p, u), i = vzip1_s16 (q, v), j = vzip2_s16 (q, v);
	const int16x4_t a = vzip1_s16 (g, i), b = vzip2_s16 (g, i), d = vzip1_s16 (h, j), e = vzip2_s16 (h, j);
	r.fSum = vcvtq_f32_s32 (vaddl_s16 (a, d));
	r.fMid = vcvtq_f32_s32 (vmovl_s16 (b));
	r.fSlope = vcvtq_n_f32_s32 (vsubl_s16 (d, a), 1);
	r.fRise = vcvtq_f32_s32 (vsubl_s16 (e, a));
	r.fHalf = vcvtq_n_f32_s32 (vsubl_s16 (b, d), 1);
#else
	const I4 a = { p0[0], p1[0], p2[0], p3[0] }, b = { p0[1], p1[1], p2[1], p3[1] },
		 d = { p0[2], p1[2], p2[2], p3[2] }, e = { p0[3], p1[3], p2[3], p3[3] };
	r.fSum = __builtin_convertvector (a + d, V4);
	r.fMid = __builtin_convertvector (b, V4);
	r.fSlope = __builtin_convertvector (d - a, V4) * 0.5f;
	r.fRise = __builtin_convertvector (e - a, V4);
	r.fHalf = __builtin_convertvector (b - d, V4) * 0.5f;
#endif
}
// 2^32 parts of one, their last bits 0 (not more of them than a float has)
static inline V4 Parts (U4 n)
{
#ifdef __aarch64__
	return vcvtq_n_f32_u32 (n, 32);
#else
	return __builtin_convertvector ((I4) (n >> 8), V4) * (1.0f / (1 << 24));
#endif
}

enum { FilterOff, FilterLow12, FilterLow24, FilterBand, FilterHigh, FilterTypes };

#define EACH for (unsigned i = 0; i < N; i++)

// A table at a pitch, both sides; between its samples a cubic B-spline of the four nearest. 32 - nShift bits of a phase are
// the sample's number. Eight samples of each side at a time, step by step: left, right, left, right
static inline void ReadLoop (const int16_t *pTable, unsigned nShift, const uint32_t *pPhase, uint32_t nStep, V2 *pOut, unsigned nFrames)
{
	static const unsigned N = 4;
	uint32_t n[2] = { pPhase[0], pPhase[1] };
	// Where between two samples each of eight is, left and right: the phase's bits below the sample's number, moved up
	const unsigned nUp = 32 - nShift;
	const U4 Steps = { 0, nStep << nUp, 2 * nStep << nUp, 3 * nStep << nUp }, Four = All4 (4 * nStep << nUp), Eight = All4 (8 * nStep << nUp);
	U4 At[N] = { (n[0] << nUp) + Steps, (n[1] << nUp) + Steps };
	At[2] = At[0] + Four, At[3] = At[1] + Four;
	for (unsigned k = 0; k < nFrames; k += 8)
	{
		TPoints p[N];
		V4 t[N], c0[N], c2[N], c3[N], y[N];
		EACH
		{
			uint32_t &r = n[i & 1];
			const int16_t *q[4];
			for (const int16_t *&rq : q) rq = pTable + (r >> nShift) - 1, r += nStep;
			Points (q[0], q[1], q[2], q[3], p[i]);
		}
		EACH t[i] = Parts (At[i]), At[i] += Eight;
		EACH c0[i] = p[i].fMid * (2.0f / 3);
		EACH c2[i] = MulSub (p[i].fMid, p[i].fSum, All (0.5f));		// (less than nothing: it is taken away below)
		EACH c3[i] = MulAdd (p[i].fHalf, p[i].fRise, All (1.0f / 6));
		EACH c0[i] = MulAdd (c0[i], p[i].fSum, All (1.0f / 6));
		EACH c2[i] = MulSub (c2[i], c3[i], t[i]);
		EACH c2[i] = Rounded (c2[i] * t[i]);
		EACH c2[i] = p[i].fSlope - c2[i];
		EACH y[i] = MulAdd (c0[i], c2[i], t[i]);
		for (unsigned i = 0; i < N; i += 2)
		{
			Store (pOut + k + 2 * i, __builtin_shuffle (y[i], y[i + 1], (I4) { 0, 4, 1, 5 }));
			Store (pOut + k + 2 * i + 2, __builtin_shuffle (y[i], y[i + 1], (I4) { 2, 6, 3, 7 }));
		}
	}
}

struct TRun			// a note's block, from its table to the sum
{
	V2 *pSound;
	V4 *z;			// the filter's two stages, left and right of each; and what they gave
	V4 a[3], d[3];		// its numbers (the first stage's left and right, the second's), and a sample's step of each
	bool bMoves;		// they have one
	float fScale, fDamping;
	float fGain, fGainStep;
};

// It runs, for N notes side by side: each waits for its own last sample, and meanwhile there is the other to do.
// Two samples a turn (a block has always an even number), as what is kept of a sample is z - 2 v, the
// state with its sign changed (one operation, not two): so the second of the two has them below nothing
template <unsigned N, bool bMoves> static void Low24 (TRun *pRun, unsigned nFrames)
{
	const V4 Two = All (2);
	V4 a0[N], a1[N], a2[N], d0[N], d1[N], d2[N], z1[N], z2[N], fLow[N], fScale[N];
	V2 *p[N];
	EACH
	{
		const TRun &r = pRun[i];
		a0[i] = r.a[0], a1[i] = r.a[1], a2[i] = r.a[2], d0[i] = r.d[0], d1[i] = r.d[1], d2[i] = r.d[2];
		z1[i] = r.z[0], z2[i] = r.z[1], fLow[i] = r.z[2], fScale[i] = All (r.fScale), p[i] = r.pSound;
	}
	for (unsigned k = 0; k < nFrames; k += 2)
	{
		V4 x[N], y[N], v1[N];
		// Both stages at once, left and right: the second takes what the first gave a sample ago
		EACH y[i] = Load (p[i] + k) * fScale[i];
		EACH x[i] = Halves (y[i], fLow[i]);
		if (bMoves) EACH a0[i] += d0[i];
		if (bMoves) EACH a1[i] += d1[i];
		if (bMoves) EACH a2[i] += d2[i];
		EACH x[i] = x[i] - z2[i];
		EACH fLow[i] = MulAdd (z2[i], a1[i], z1[i]);
		EACH v1[i] = Rounded (a1[i] * x[i]);
		EACH fLow[i] = MulAdd (fLow[i], a2[i], x[i]);
		EACH v1[i] = MulAdd (v1[i], a0[i], z1[i]);
		EACH z2[i] = MulSub (z2[i], fLow[i], Two);
		EACH z1[i] = MulSub (z1[i], v1[i], Two);

		EACH x[i] = __builtin_shuffle (y[i], fLow[i], (I4) { 2, 3, 4, 5 });
		EACH y[i] = fLow[i];
		if (bMoves) EACH a0[i] += d0[i];
		if (bMoves) EACH a1[i] += d1[i];
		if (bMoves) EACH a2[i] += d2[i];
		EACH x[i] = x[i] + z2[i];
		EACH fLow[i] = MulSub (-z2[i], a1[i], z1[i]);
		EACH v1[i] = Rounded (a1[i] * x[i]);
		EACH fLow[i] = MulAdd (fLow[i], a2[i], x[i]);
		EACH v1[i] = MulSub (v1[i], a0[i], z1[i]);
		EACH z2[i] = MulAdd (z2[i], fLow[i], Two);
		EACH z1[i] = MulAdd (z1[i], v1[i], Two);
		EACH y[i] = OtherHalves (y[i], fLow[i]);
		EACH Store (p[i] + k, y[i]);
	}
	EACH pRun[i].z[0] = z1[i], pRun[i].z[1] = z2[i], pRun[i].z[2] = fLow[i];
}

// One stage. What comes out: the input, the band and the low, each times one of these
struct TOutputs
{
	float fIn, fBand, fLow;
	TOutputs (unsigned nType, float fDamping)
	:	fIn (nType == FilterHigh ? 1 : 0),
		fBand (nType == FilterHigh ? -fDamping : nType == FilterBand ? 1 : 0),
		fLow (nType == FilterHigh ? -1 : nType == FilterBand ? 0 : 1) {}
};
static inline V4 Both (float a, float b)	{ return (V4) { a, a, b, b }; }

// Two notes at once (or one, twice). A sound has room for one sample more, which is read, too
static inline void OneStage (TRun &rA, TRun &rB, unsigned nFrames, unsigned nType)
{
	V4 a0 = Halves (rA.a[0], rB.a[0]), a1 = Halves (rA.a[1], rB.a[1]), a2 = Halves (rA.a[2], rB.a[2]);
	const V4 d0 = Halves (rA.d[0], rB.d[0]), d1 = Halves (rA.d[1], rB.d[1]), d2 = Halves (rA.d[2], rB.d[2]);
	V4 z1 = Halves (rA.z[0], rB.z[0]), z2 = Halves (rA.z[1], rB.z[1]), fLow = All (0);
	const TOutputs A (nType, rA.fDamping), B (nType, rB.fDamping);
	const V4 fScale = Both (rA.fScale, rB.fScale), m0 = All (A.fIn), m1 = Both (A.fBand, B.fBand), m2 = All (A.fLow);
	V2 *const pA = rA.pSound, *const pB = rB.pSound;
	for (unsigned k = 0; k < nFrames; k++)
	{
		a0 += d0, a1 += d1, a2 += d2;
		const V4 x = Halves (Load (pA + k), Load (pB + k)) * fScale, v3 = x - z2;	// (the next ones are read, too)
		const V4 v1 = MulAdd (Rounded (a1 * v3), a0, z1);
		fLow = MulAdd (MulAdd (z2, a1, z1), a2, v3);
		z1 = v1 + v1 - z1;
		z2 = fLow + fLow - z2;
		const V4 y = MulAdd (MulAdd (Rounded (m1 * v1), m0, x), m2, fLow);
		pB[k] = (V2) { y[2], y[3] };
		pA[k] = (V2) { y[0], y[1] };
	}
	const V4 z[3] = { z1, z2, fLow };
	for (unsigned n = 0; n < 3; n++)
	{
		rB.z[n] = (V4) { z[n][2], z[n][3], 0, 0 };
		rA.z[n] = (V4) { z[n][0], z[n][1], 0, 0 };
	}
}

// One note that had two stages a moment ago: what is in the second dies away, for when it is wanted again
static inline void OneOfTwo (TRun &r, unsigned nFrames, unsigned nType)
{
	const TOutputs m (nType, r.fDamping);
	V4 a[3] = { r.a[0], r.a[1], r.a[2] }, &z1 = r.z[0], &z2 = r.z[1], &fLow = r.z[2];
	for (unsigned k = 0; k < nFrames; k++)
	{
		for (unsigned n = 0; n < 3; n++) a[n] += r.d[n];
		const V4 x = { r.pSound[k][0] * r.fScale, r.pSound[k][1] * r.fScale, 0, 0 }, v3 = x - z2;
		const V4 v1 = MulAdd (Rounded (a[1] * v3), a[0], z1);
		fLow = MulAdd (MulAdd (z2, a[1], z1), a[2], v3);
		z1 = v1 + v1 - z1;
		z2 = fLow + fLow - z2;
		const V4 y = MulAdd (MulAdd (Rounded (All (m.fBand) * v1), All (m.fIn), x), All (m.fLow), fLow);
		r.pSound[k] = (V2) { y[0], y[1] };
	}
}

// The gains, each from what it was, a step a sample; and the notes added up, one after the other
template <unsigned N> static void Mix (V2 *pWork, const TRun *pRun, unsigned nFrames)
{
	const TRun &a = pRun[0], &b = pRun[N - 1];
	const V4 fStep = { a.fGainStep, a.fGainStep, b.fGainStep, b.fGainStep };
	V4 f = { a.fGain, a.fGain, b.fGain, b.fGain };
	for (unsigned k = 0; k < nFrames; k += 8)	// (a block is so many times 64)
	{
		V4 g[8], fSum[4];
		for (V4 &r : g) r = f += fStep;
		for (unsigned j = 0; j < 4; j++) fSum[j] = Load (pWork + k + 2 * j);
		EACH for (unsigned j = 0; j < 4; j++)
		{
			const V4 fBy = i == 0 ? Halves (g[2 * j], g[2 * j + 1]) : OtherHalves (g[2 * j], g[2 * j + 1]);
			fSum[j] = MulAdd (fSum[j], Load (pRun[i].pSound + k + 2 * j), fBy);
		}
		for (unsigned j = 0; j < 4; j++) Store (pWork + k + 2 * j, fSum[j]);
	}
}

// Left and right from what the notes have together: their mean and half their difference, each at its own level, a step a sample
static inline void WidthLoop (const V2 *pWork, float *pLeft, float *pRight, float fMid, float fMidStep, float fSide, float fSideStep, unsigned n)
{
	const V4 fStep = { fMidStep, fMidStep, fSideStep, fSideStep };
	V4 fNow = { fMid, fMid, fSide, fSide };
	for (unsigned k = 0; k < n; k += 4)
	{
		V4 y[2];
		for (unsigned i = 0; i < 2; i++)
		{
			const V4 f = fNow + fStep, x = Load (pWork + k + 2 * i), z = __builtin_shuffle (x, x, (I4) { 1, 0, 3, 2 });
			fNow = f + fStep;
			// (m + s and m - s of one, then of the next)
			y[i] = MulAdd (Rounded ((x - z) * OtherHalves (f, fNow)), x + z, Halves (f, fNow));
		}
		Store (pLeft + k, __builtin_shuffle (y[0], y[1], (I4) { 0, 2, 4, 6 }));
		Store (pRight + k, __builtin_shuffle (y[0], y[1], (I4) { 1, 3, 5, 7 }));
	}
}

#undef EACH

}

#endif
