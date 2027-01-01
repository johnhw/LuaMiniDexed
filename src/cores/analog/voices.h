//
// voices.h (the core analog)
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
// Four notes side by side, each in a lane of a vector: two oscillators and a ladder filter, for tonegenerator.cpp.
//
// A wave is made of one or two phases, each of which only jumps (a saw) or turns a corner (a parabola) where it wraps, whichever
// way it goes: a pulse is the difference of two saws, a triangle of two parabolas. Where one wraps, between two samples, what
// a jump or a corner has above the band is taken from the sample before and the one after (polyBLEP, polyBLAMP). So what
// comes out is a sample late. That holds with the width moved, the phase pushed by the other oscillator, and hard sync.
//
#ifndef _voices_h
#define _voices_h

#include <stdint.h>
#include <string.h>
#ifdef __aarch64__
#include <arm_neon.h>
#endif

namespace analog
{

typedef float V4 __attribute__ ((vector_size (16)));
typedef int32_t I4 __attribute__ ((vector_size (16)));
typedef uint32_t U4 __attribute__ ((vector_size (16)));

static const unsigned Lanes = 4;
static const unsigned Slice = 64;		// the samples done at a time

static inline V4 All (float f)		{ return (V4) { f, f, f, f }; }
static inline V4 Floor (V4 x)
{
#ifdef __aarch64__
	return vrndmq_f32 (x);
#else
	const V4 i = __builtin_convertvector (__builtin_convertvector (x, I4), V4);
	return i > x ? i - 1 : i;
#endif
}
static inline V4 Abs (V4 x)
{
#ifdef __aarch64__
	return vabsq_f32 (x);
#else
	return x < 0 ? -x : x;
#endif
}
static inline V4 Least (V4 a, V4 b)
{
#ifdef __aarch64__
	return vminq_f32 (a, b);
#else
	return a < b ? a : b;
#endif
}
static inline V4 Most (V4 a, V4 b)
{
#ifdef __aarch64__
	return vmaxq_f32 (a, b);
#else
	return a > b ? a : b;
#endif
}
// 1 / x, near enough to place a jump within a sample
static inline V4 Inverse (V4 x)
{
#ifdef __aarch64__
	const V4 y = vrecpeq_f32 (x);
	return y * vrecpsq_f32 (x, y);
#else
	return 1 / x;
#endif
}
// The sine of x turns (any), to 1 in 10,000
static inline V4 Sine (V4 x)
{
	x -= Floor (x + 0.5f);				// -0.5 to 0.5; a parabola of it, then bent onto the sine
	const V4 y = x * (8 - 16 * Abs (x));
	const V4 y2 = y * Abs (y);
	const V4 z = y + 0.2248391f * (y2 - y);
	return z + 0.00098f * (z * Abs (z) - z);
}

enum TWave { WaveOff, WaveSine, WaveTriangle, WaveSaw, WavePulse, Waves };

// An oscillator's numbers for a slice, each lane a note
struct TOsc
{
	V4 fPhase;			// 0 to 1
	V4 fStep;			// turns a sample: more than 0, less than 0.5
	V4 fWidth, fWidthStep;		// 0.01 to 0.99, and what it goes by in a sample
	V4 fHold;			// the sample that waits for the next
};

// Where a phase that has just moved by fStep wrapped, if it did
struct TWrap
{
	V4 n;				// how often: 0, 1, or -1 backwards
	V4 t;				// how long ago, in samples (0 to 1)
	TWrap (V4 &rPhase, V4 fOver)	// (fOver: 1 / the step)
	{
		n = Floor (rPhase);
		rPhase -= n;
		t = Least (Most ((rPhase - (n > 0 ? All (0) : All (1))) * fOver, All (0)), All (1));
	}
};

// A phase as the wave's part: what it adds to the sample before and to this one
template <bool bSaw> struct TPart
{
	V4 fNow, fBefore;
	TPart (V4 p, const TWrap &w, V4 fStep)
	{
		const V4 u = 1 - w.t;
		if (bSaw)				// 2 p - 1: from 1 down to -1
		{
			fNow = 2 * p - 1 + w.n * (u * u);
			fBefore = -w.n * (w.t * w.t);
		}
		else					// p (1 - p): down to 0 and up again
		{
			const V4 fTurn = Abs (w.n * fStep) * (1.0f / 3);
			fNow = p * (1 - p) + fTurn * (u * u * u);
			fBefore = fTurn * (w.t * w.t * w.t);
		}
	}
	static V4 At (V4 p)	{ return bSaw ? 2 * p - 1 : p * (1 - p); }
};

// nFrames of an oscillator, added to pOut. pPush: what its phase is pushed by at each sample, in turns (0: nothing);
// pSync: how long ago it was started again within each, -1 if it was not (0: never); pWraps: the same, of this one's own
template <TWave Wave, bool bPush, bool bSync, bool bTell>
static void Oscillate (TOsc &r, V4 *pOut, const V4 *pPush, const V4 *pSync, V4 *pWraps, unsigned nFrames)
{
	const bool bTwo = Wave == WavePulse || Wave == WaveTriangle;
	typedef TPart<Wave != WaveTriangle> CPart;
	V4 p = r.fPhase, w = r.fWidth, fHold = r.fHold;
	V4 q = p + w;
	q -= Floor (q);
	V4 fOver = Inverse (r.fStep);
	V4 fOverTwo = Inverse (r.fStep + r.fWidthStep);
	for (unsigned k = 0; k < nFrames; k++)
	{
		V4 d = r.fStep, e = d + r.fWidthStep;
		if (bPush)
		{
			d += pPush[k], e += pPush[k];
			// (never quite still: there is an inverse of it)
			d = Abs (d) < 1e-7f ? All (1e-7f) : d, e = Abs (e) < 1e-7f ? All (1e-7f) : e;
			if (Wave != WaveSine || bTell) fOver = Inverse (d);
			if (bTwo) fOverTwo = Inverse (e);
		}
		w += r.fWidthStep;
		V4 fAgo = All (0);
		I4 bAgain = { 0, 0, 0, 0 };
		if (bSync)
		{
			bAgain = pSync[k] >= 0;
			fAgo = Most (pSync[k], All (0));
		}
		p += bSync ? d * (1 - fAgo) : d;
		TWrap P (p, fOver);
		if (bSync) P.t = Least (P.t + fAgo, All (1));
		if (bTell) pWraps[k] = P.n > 0 ? P.t : All (-1);
		V4 fNow, fBefore;
		if (Wave == WaveSine)
		{
			fBefore = All (0);
			if (bSync)
			{
				const V4 fJump = bAgain ? -Sine (p) : All (0), u = 1 - fAgo;
				p = bAgain ? fAgo * d : p;
				fNow = Sine (p) - fJump * (u * u) * 0.5f;
				fBefore = fJump * (fAgo * fAgo) * 0.5f;
			}
			else fNow = Sine (p);
		}
		else
		{
			const V4 pWas = p;
			if (bSync) p = bAgain ? fAgo * d : p;
			const CPart A (p, P, d);
			fNow = A.fNow, fBefore = A.fBefore;
			V4 fJump = bSync ? CPart::At (All (0)) - CPart::At (pWas) : All (0), fBend = bSync ? pWas : All (0);
			if (bTwo)
			{
				q += bSync ? e * (1 - fAgo) : e;
				TWrap Q (q, fOverTwo);
				if (bSync) Q.t = Least (Q.t + fAgo, All (1));
				const V4 qWas = q;
				if (bSync)
				{
					q = bAgain ? w + fAgo * e : q;
					q -= Floor (q);
					fJump -= CPart::At (w) - CPart::At (qWas);
					fBend -= qWas - w;
				}
				const CPart B (q, Q, e);
				fNow -= B.fNow, fBefore -= B.fBefore;
			}
			if (bSync)
			{
				const V4 u = 1 - fAgo;
				fJump = bAgain ? fJump * 0.5f : All (0);
				fNow -= fJump * (u * u);
				fBefore += fJump * (fAgo * fAgo);
				if (Wave == WaveTriangle)
				{
					fBend = bAgain ? fBend * d * (1.0f / 3) : All (0);
					fNow += fBend * (u * u * u);
					fBefore += fBend * (fAgo * fAgo * fAgo);
				}
			}
			if (Wave == WavePulse) fNow += 2 * w - 1;
		}
		pOut[k] += fHold + fBefore;
		fHold = fNow;
	}
	r.fPhase = p, r.fWidth = w, r.fHold = fHold;
}

// The filter: four stages one after the other, and the last one's signal taken from what goes in. What goes in is bent, so
// that it gets dense, not loud, and sings by itself at a steady level; and once more half way, which makes it thick when it is driven
struct TLadder
{
	V4 s[4];			// the stages' states
	V4 G, GStep;			// g / (1 + g)
	V4 k, kStep;			// how much comes back: 4 sings
	V4 fSolve, fSolveStep;		// 1 / (1 + k G^4)
	V4 fIn, fInStep;
	V4 *pSound;			// in, and out
};
static inline V4 Bend (V4 x)
{
	x = Most (Least (x, All (1.5f)), All (-1.5f));
	return x - x * x * x * (4.0f / 27);
}
// N of them, so that one works while the other waits for its last sample. Out: what goes in and each stage's, times pTaps (bLow: the last alone)
template <unsigned N, bool bLow> static void Ladders (TLadder *const *pLadder, const float *pTaps, unsigned nFrames)
{
#define EACH for (unsigned i = 0; i < N; i++)
	V4 s0[N], s1[N], s2[N], s3[N], G[N], k[N], fSolve[N], fIn[N];
	EACH
	{
		const TLadder &r = *pLadder[i];
		s0[i] = r.s[0], s1[i] = r.s[1], s2[i] = r.s[2], s3[i] = r.s[3], G[i] = r.G, k[i] = r.k, fSolve[i] = r.fSolve, fIn[i] = r.fIn;
	}
	for (unsigned n = 0; n < nFrames; n++)
	{
		V4 u[N], v[N], a[N], b[N], c[N], d[N];
		EACH G[i] += pLadder[i]->GStep, k[i] += pLadder[i]->kStep;
		EACH fSolve[i] += pLadder[i]->fSolveStep, fIn[i] += pLadder[i]->fInStep;
		EACH v[i] = s1[i] + G[i] * s0[i];
		EACH v[i] = s2[i] + G[i] * v[i];
		EACH v[i] = s3[i] + G[i] * v[i];
		EACH v[i] = v[i] * (1 - G[i]);
		EACH u[i] = pLadder[i]->pSound[n] * fIn[i] - k[i] * v[i];
		EACH u[i] = Bend (u[i] * fSolve[i]);
		EACH v[i] = (u[i] - s0[i]) * G[i];
		EACH a[i] = s0[i] + v[i];
		EACH s0[i] = a[i] + v[i];
		EACH v[i] = (a[i] - s1[i]) * G[i];
		EACH b[i] = s1[i] + v[i];
		EACH s1[i] = b[i] + v[i];
		EACH v[i] = (Bend (b[i]) - s2[i]) * G[i];
		EACH c[i] = s2[i] + v[i];
		EACH s2[i] = c[i] + v[i];
		EACH v[i] = (c[i] - s3[i]) * G[i];
		EACH d[i] = s3[i] + v[i];
		EACH s3[i] = d[i] + v[i];
		if (bLow) EACH pLadder[i]->pSound[n] = d[i];
		else EACH pLadder[i]->pSound[n] = u[i] * pTaps[0] + a[i] * pTaps[1] + b[i] * pTaps[2] + c[i] * pTaps[3] + d[i] * pTaps[4];
	}
	EACH
	{
		TLadder &r = *pLadder[i];
		r.s[0] = s0[i], r.s[1] = s1[i], r.s[2] = s2[i], r.s[3] = s3[i], r.G = G[i], r.k = k[i], r.fSolve = fSolve[i], r.fIn = fIn[i];
	}
#undef EACH
}

}

#endif
