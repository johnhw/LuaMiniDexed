//
// tonegenerator.cpp (the core grain)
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
#include "tonegenerator.h"
#include "clip.h"
#include <math.h>
#include <stdio.h>
#include <string.h>
#ifdef __aarch64__
#include <arm_neon.h>
#endif

namespace grain
{

static const float NoteLevel = 1.41f;
static const float HalfPi = 1.57079633f;
static const unsigned LeastFrames = 32;		// of a grain

typedef float V4 __attribute__ ((vector_size (16)));
typedef int32_t I4 __attribute__ ((vector_size (16)));
typedef uint32_t U4 __attribute__ ((vector_size (16)));

CToneGenerator::CToneGenerator (const TTGSetup &rSetup)
:	CTGNotes (rSetup.nMaxNotes, rSetup.nSampleRate, 1),		// (a grain may fold as it is played high, but twice the rate would halve how many there can be)
	m_pClip (CClip::Get (0)), m_nTG (rSetup.nTG), m_nRandom (0x2545F491u * (rSetup.nTG + 1) | 1)
{
	memset (m_Grain, 0, sizeof m_Grain);
	memset (m_Cloud, 0, sizeof m_Cloud);
	float Any[VoiceParams] = { 0 };			// (until Lua gives it a voice)
	Any[ParamGrainSize] = 120, Any[ParamGrainRate] = 20, Any[ParamTrack] = 100;
	CDX7Notes::Init (Any + ParamCount);
	LoadVoiceParams (Any);
}

CToneGenerator::~CToneGenerator (void)
{
	Want (0);
}

// What it makes its sound of: TG nSource's, from 1 (and its own, for what is fed back); 0: none
void CToneGenerator::Want (unsigned nSource)
{
	if (nSource == m_nSource) return;
	for (unsigned n : { m_nSource, nSource })
	{
		if (n == 0) continue;
		CTap::Want (n - 1, n == nSource);
		CTap::Want (m_nTG, n == nSource);
	}
	m_nSource = nSource;
}

bool CToneGenerator::IsClipUsed (const CClip *pClip)
{
	bool bUsed = false;
	ForEach ([&] (CToneGenerator &rTG)
	{
		rTG.Locked ([&]
		{
			if (rTG.m_pClip == pClip) bUsed = true;
			for (const TGrain &rGrain : rTG.m_Grain) if (rGrain.pClip == pClip && rTG.IsPlayed ()) bUsed = true;
		});
	});
	return bUsed;
}

void CToneGenerator::ClearClips (void)
{
	ForEach ([] (CToneGenerator &rTG)
	{
		rTG.SetVoiceParam (ParamSoundFile, 0);	// (first: a key that comes between has no clip that is to go)
		rTG.ClearSound ();
	});
}

void CToneGenerator::OnVoiceParam (unsigned n, float fValue)
{
	if (n == ParamSoundFile)
	{
		const unsigned nClip = (unsigned) Param (ParamSoundFile, 0, CClip::MaxClips);
		m_pClip = CClip::Get (nClip);
		m_pRing = CClip::GetRing (nClip);
	}
	else if (n == ParamSoundTg) Want ((unsigned) Param (ParamSoundTg, 0, CTap::TGs));
}

void CToneGenerator::OnClear (void)
{
	for (TGrain &rGrain : m_Grain) rGrain.pClip = 0;
	m_nAsked = 0;
}

void CToneGenerator::StartNote (unsigned i, bool bIdle)
{
	TCloud &rCloud = m_Cloud[i];
	rCloud.fNext = rCloud.fScan = 0;
	rCloud.fEvery = 1;
	if (!bIdle) return;			// (what sounds there goes on among the new ones, as loud as it was at first)
	rCloud.fGainNow = 0;
	for (TGrain &rGrain : m_Grain) if (rGrain.nWhose == i) rGrain.pClip = 0;
}

float CToneGenerator::GetLevel (unsigned i) const
{
	return m_Cloud[i].fGainNow * (1.0f / NoteLevel);
}

float CToneGenerator::Chance (void)
{
	m_nRandom ^= m_nRandom << 13, m_nRandom ^= m_nRandom >> 17, m_nRandom ^= m_nRandom << 5;
	return (m_nRandom >> 8) * (1.0f / (1 << 24));
}

// Full scale at the most, and as it was up to half of that
static inline float Held (float f)
{
	const float a = fabsf (f);
	return a <= 0.5f ? f : copysignf (1 - 0.25f / a, f);
}

// What the other TG played in the chunk before, and how much of this one's own is to go round again, put into the ring: a block. The lows of
// what goes round are taken out, as they would pile up; and it can be no louder than full scale, whatever the amount. Frozen,
// the ring stays as it is
void CToneGenerator::WriteRing (unsigned n)
{
	if (m_nChunk != CTap::Chunk ()) m_nChunk = CTap::Chunk (), m_nInChunk = 0;
	const unsigned nFrom = m_nInChunk;
	m_nInChunk += n;
	const bool bFrozen = Param (ParamSoundFreeze, 0, 1) >= 0.5f;
	if (bFrozen && m_fHeard == 0) return;
	const float *pOther = m_nSource > 0 && m_nSource - 1 != m_nTG ? CTap::Get (m_nSource - 1, nFrom, n) : 0;
	const float *pOwn = CTap::Get (m_nTG, nFrom, n);
	// (ramps, so that a freeze or a knob does not click)
	const float fHeard = bFrozen ? 0 : 1, fFed = fHeard * Param (ParamSoundFeedback, 0, 100) * 0.01f;
	const float fHeardStep = (fHeard - m_fHeard) / n, fFedStep = (fFed - m_fFed) / n, fLow = 1 - expf (-6.2831853f * 40 / m_fSampleRate);
	float X[BlockFrames];
	for (unsigned i = 0; i < n; i++)
	{
		m_fHeard += fHeardStep, m_fFed += fFedStep;
		const float fOwn = pOwn != 0 ? pOwn[i] : 0;
		m_fLow += fLow * (fOwn - m_fLow);
		X[i] = Held ((pOther != 0 ? pOther[i] * m_fHeard : 0) + (fOwn - m_fLow) * m_fFed);
	}
	m_fHeard = fHeard, m_fFed = fFed;
	if (!m_pRing->Write (X, n)) return;
	for (TGrain &r : m_Grain) if (r.pClip == m_pClip) r.nAt -= CClip::Renumber << 32;
}

CToneGenerator::TGrain *CToneGenerator::FreeGrain (void)
{
	const unsigned nMost = m_nVoices * (MostGrains / MaxVoices);	// (fewer notes, on a slow Pi: fewer grains)
	for (unsigned k = 0; k < nMost; k++)
	{
		TGrain &rGrain = m_Grain[m_nLook = (m_nLook + 1) % nMost];
		if (rGrain.pClip == 0) return &rGrain;
	}
	return 0;
}

// A grain as it is to begin. fStep: samples a frame, as it is begun; fWidth: how far from the middle fPan is heard
void CToneGenerator::Cut (TGrain &r, const CClip *pClip, float fPosition, float fFrames, float fStep, float fShape, float fGain, float fPan, float fWidth)
{
	fStep = Limit (fStep, -64, 64);			// (as Read has it)
	const float fAll = pClip->GetFrames (), fMostFrames = 20 * m_fSampleRate;
	r.nFrames = (unsigned) (fFrames < LeastFrames ? LeastFrames : fFrames < fMostFrames ? fFrames : fMostFrames);
	// (it stays within the sound: what would go past its end is cut from a little before)
	fPosition -= floorf (fPosition);
	if (pClip->GetMask () != 0)
	{
		// (a ring: how long ago. It goes on as the grain does: one that is quicker begins so far back that it does not come to where
		// the sound ends, a slower one not where the ring is written over meanwhile. Frozen, the ring waits for none)
		const float fOn = m_fHeard == 0 ? 0 : 1, fRoom = fAll - 4 * BlockFrames;
		if (fabsf (fStep - fOn) * r.nFrames > 0.9f * fRoom) r.nFrames = (unsigned) (0.9f * fRoom / fabsf (fStep - fOn));
		const float fGains = (fStep - fOn) * r.nFrames;
		const float fLeast = BlockFrames + 8 * fabsf (fStep) + 4 + (fGains > 0 ? fGains : 0), fMost = fRoom + (fGains < 0 ? fGains : 0);
		r.nAt = ((int64_t) pClip->GetEnd () << 32) - (int64_t) ((double) Limit (fPosition * fAll, fLeast, fMost) * 4294967296.0);
	}
	else
	{
		const float fSpan = fabsf (fStep) * r.nFrames;
		float fAt = fPosition * fAll;
		if (fAt + fSpan > fAll) fAt = fSpan < fAll ? fAll - fSpan : 0;
		r.nAt = (int64_t) ((double) (fStep < 0 ? fAt + fSpan : fAt) * 4294967296.0);
	}
	r.nDone = 0;
	const float fTop = 0.5f + 0.48f * fShape;
	r.fUp = 1 / fTop, r.fDown = 1 / (1 - fTop);
	// Of a stereo sound each grain has one side, and is heard there
	unsigned nSide = 0;
	if (pClip->GetSides () == 2)
	{
		nSide = Chance () < 0.5f ? 0 : 1;
		fPan = 0.5f * fPan + (nSide == 0 ? -0.5f : 0.5f);
	}
	r.pSide = pClip->GetSide (nSide);
	const float a = (1 + fPan * fWidth) * 0.5f * HalfPi;
	r.fGain[0] = fGain * cosf (a) * (1.0f / 32768), r.fGain[1] = fGain * sinf (a) * (1.0f / 32768);
	__atomic_store_n (&r.pClip, pClip, __ATOMIC_RELAXED);
}

// The key at which the sound is as it was recorded
float CToneGenerator::Root (const float *p) const
{
	const float f = Limit (p[ParamSoundRoot], 0, 127);
	return f < 1 ? m_pClip->GetRoot () : f;
}

// Note i's that begin in this block
void CToneGenerator::StartGrains (unsigned i, const float *p, float fPitch, unsigned nFrames)
{
	TCloud &rCloud = m_Cloud[i];
	const float fKeys = (fPitch - 60) * (1 / 12.0f);
	const float fRate = Limit (Limit (p[ParamGrainRate], 0.05f, 500) * exp2f (fKeys * Limit (p[ParamGrainRateTrack], 0, 100) * 0.01f), 0.05f, 4000);
	const float fEvery = m_fSampleRate / fRate, fFrames = Limit (p[ParamGrainSize], 1, 4000) * 0.001f * m_fSampleRate;
	const float fSeconds = m_pClip->GetFrames () / m_pClip->GetRate ();
	rCloud.fScan += Limit (p[ParamGrainScan], -400, 400) * 0.01f * nFrames / (m_fSampleRate * fSeconds);
	rCloud.fScan -= floorf (rCloud.fScan);
	if (rCloud.fNext > 0) rCloud.fNext *= fEvery / rCloud.fEvery;	// (the rate has changed meanwhile)
	rCloud.fEvery = fEvery;
	// As loud however many there are at once: they add up as what has nothing in common
	const float fAtOnce = fminf (fFrames / fEvery, MostGrains);
	const float fGain = 1 / sqrtf (sqrtf (1 + fAtOnce * fAtOnce));
	const float fJitter = Limit (p[ParamGrainJitter], 0, 100) * 0.01f, fSpray = Limit (p[ParamGrainSpray], 0, 100) * 0.01f;
	const float fReverse = Limit (p[ParamGrainReverse], 0, 100) * 0.01f, fOctaves = Limit (p[ParamGrainOctaves], 0, 100) * 0.01f;
	const float fScatter = Limit (p[ParamGrainScatter], 0, 2400) * (1 / 1200.0f);
	const float fPosition = Limit (p[ParamGrainPosition], 0, 100) * 0.0099999f + Sourced (SourceEGBias);
	for (; rCloud.fNext < nFrames; rCloud.fNext += fEvery * (1 + fJitter * (-logf (1 - Chance ()) - 1)))
	{
		float fAt = fPosition + rCloud.fScan + fSpray * (Chance () - 0.5f);
		if (m_pRing != 0) fAt = fabsf (fPosition + fSpray * (Chance () - 0.5f)) - rCloud.fScan;	// (how long ago: none is yet to come)
		float fOctave = fScatter * (2 * Chance () - 1);
		if (Chance () < fOctaves) fOctave += Chance () < 0.5f ? -1 : 1;
		const float fWay = Chance () < fReverse ? -1 : 1, fPan = 2 * Chance () - 1;
		TGrain *pGrain = FreeGrain ();
		if (pGrain == 0) continue;
		TGrain &r = *pGrain;
		r.nWhose = i;
		const float fWait = rCloud.fNext > 0 ? ceilf (rCloud.fNext) : 0;
		r.nWait = (unsigned) fWait;
		// (r.fStep is without the pitch, which goes on moving it; the place needs all of it)
		r.fStep = fWay * exp2f (fOctave) * m_pClip->GetRate () / m_fSampleRate;
		const float fKey = 60 + (fPitch - 60) * Limit (p[ParamTrack], 0, 100) * 0.01f;
		const float fBy = exp2f ((fKey - Root (p)) * (1 / 12.0f));
		Cut (r, m_pClip, fAt, fFrames, r.fStep * fBy, Limit (p[ParamGrainShape], -100, 100) * 0.01f, fGain, fPan, Param (ParamWidth, 0, 100) * 0.01f);
		// (it was due between two frames: so much of it is gone already. A quick row of them has a pitch, which is heard)
		if (rCloud.fNext > 0) r.nAt += (int64_t) ((fWait - rCloud.fNext) * r.fStep * fBy * 4294967296.0);
	}
	rCloud.fNext -= nFrames;
}

// The four samples about each of four places, side by side
static inline void Four (const int16_t *const *p, V4 &a, V4 &b, V4 &c, V4 &d)
{
#ifdef __aarch64__
	const int16x4_t p0 = vld1_s16 (p[0]), p1 = vld1_s16 (p[1]), p2 = vld1_s16 (p[2]), p3 = vld1_s16 (p[3]);
	const int16x4_t g = vzip1_s16 (p0, p2), h = vzip2_s16 (p0, p2), i = vzip1_s16 (p1, p3), j = vzip2_s16 (p1, p3);
	a = vcvtq_f32_s32 (vmovl_s16 (vzip1_s16 (g, i))), b = vcvtq_f32_s32 (vmovl_s16 (vzip2_s16 (g, i)));
	c = vcvtq_f32_s32 (vmovl_s16 (vzip1_s16 (h, j))), d = vcvtq_f32_s32 (vmovl_s16 (vzip2_s16 (h, j)));
#else
	a = (V4) { (float) p[0][0], (float) p[1][0], (float) p[2][0], (float) p[3][0] };
	b = (V4) { (float) p[0][1], (float) p[1][1], (float) p[2][1], (float) p[3][1] };
	c = (V4) { (float) p[0][2], (float) p[1][2], (float) p[2][2], (float) p[3][2] };
	d = (V4) { (float) p[0][3], (float) p[1][3], (float) p[2][3], (float) p[3][3] };
#endif
}
// 2^32 parts of one
static inline V4 Parts (U4 n)
{
#ifdef __aarch64__
	return vcvtq_n_f32_u32 (n, 32);
#else
	return __builtin_convertvector ((I4) (n >> 8), V4) * (1.0f / (1 << 24));
#endif
}

struct TRead
{
	const int16_t *pSide;
	int64_t nAt, nStep, nFirst, nLast;
	uint32_t nMask;
	V4 At, Each, Up, Down;		// the window: how far through, and what is one over its two parts
	float fGain[2];
};
// nFrames of it, a multiple of 8, added to both sides: eight at a time, step by step, as a Pi 4 does not look far ahead. Between the samples a cubic through
// the four about it; the window is x * x * (3 - 2 x), up and down, which is nearly a cosine's, and nothing past its end.
// Inside: no place is past an end of the sound. Ring: nor is any, but it goes round
enum TWhere { Inside, AtAnEnd, Ring };
template <TWhere Where> static void ReadLoop (const TRead &r, float *pL, float *pR, unsigned nFrames)
{
	static const unsigned N = 2;
#define EACH for (unsigned i = 0; i < N; i++)
	int64_t nAt = r.nAt;
	const int64_t nStep = r.nStep;
	const uint32_t s = (uint32_t) nStep, n0 = (uint32_t) nAt;
	U4 Part[N] = { { n0, n0 + s, n0 + 2 * s, n0 + 3 * s }, { n0 + 4 * s, n0 + 5 * s, n0 + 6 * s, n0 + 7 * s } };
	const U4 Eight = { 8 * s, 8 * s, 8 * s, 8 * s };
	V4 At[N] = { r.At, r.At + 4 * r.Each };
	const V4 One = { 1, 1, 1, 1 }, None = { 0, 0, 0, 0 }, L = One * r.fGain[0], R = One * r.fGain[1];
	for (unsigned k = 0; k < nFrames; k += 4 * N)
	{
		V4 a[N], b[N], c[N], d[N], t[N], x[N], y[N], l[N], m[N];
		EACH
		{
			const int16_t *q[4];
			for (const int16_t *&rq : q)
			{
				int64_t nSample = nAt >> 32;
				if (Where != Inside) nSample = nSample < r.nFirst ? r.nFirst : nSample > r.nLast ? r.nLast : nSample;
				rq = Where == Ring ? r.pSide + ((uint32_t) (nSample - 1) & r.nMask) : r.pSide + nSample - 1;
				nAt += nStep;
			}
			Four (q, a[i], b[i], c[i], d[i]);
		}
		EACH t[i] = Parts (Part[i]), Part[i] += Eight;
		EACH x[i] = At[i] * r.Up, y[i] = (One - At[i]) * r.Down, At[i] += 8 * r.Each;
		EACH x[i] = x[i] < y[i] ? x[i] : y[i];
		EACH x[i] = x[i] > None ? x[i] : None;
		EACH y[i] = 3 * (b[i] - c[i]) + d[i] - a[i];
		EACH d[i] = 2 * a[i] - 5 * b[i] + 4 * c[i] - d[i];
		EACH y[i] = d[i] + t[i] * y[i];
		EACH y[i] = c[i] - a[i] + t[i] * y[i];
		EACH y[i] = b[i] + 0.5f * t[i] * y[i];
		EACH x[i] = x[i] * x[i] * (3 - 2 * x[i]);
		EACH y[i] = y[i] * x[i];
		EACH memcpy (&l[i], pL + k + 4 * i, sizeof l[i]), memcpy (&m[i], pR + k + 4 * i, sizeof m[i]);
		EACH l[i] += y[i] * L, m[i] += y[i] * R;
		EACH memcpy (pL + k + 4 * i, &l[i], sizeof l[i]), memcpy (pR + k + 4 * i, &m[i], sizeof m[i]);
	}
#undef EACH
}

// A grain's part of this block, added to both sides; fPitch: how many times as fast as it is. Up to 7 frames past the block's end are written too
void CToneGenerator::Read (TGrain &r, float fPitch, float *pL, float *pR, unsigned nFrames)
{
	if (r.nWait >= nFrames)
	{
		r.nWait -= nFrames;
		return;
	}
	const unsigned nFrom = r.nWait;
	r.nWait = 0;
	unsigned n = nFrames - nFrom;
	if (n > r.nFrames - r.nDone) n = r.nFrames - r.nDone;
	const unsigned nAll = (n + 7) & ~7u;
	TRead t;
	t.pSide = r.pSide;
	t.nAt = r.nAt;
	t.nStep = (int64_t) (Limit (r.fStep * fPitch, -64, 64) * 4294967296.0);
	// (the pitch may have gone up since it was cut: what is past an end is the last sample there, and the window goes on)
	t.nFirst = -3;
	t.nLast = (int64_t) r.pClip->GetFrames () + CClip::Guard - 3;
	t.nMask = r.pClip->GetMask ();
	if (t.nMask != 0) t.nLast = r.pClip->GetEnd () - 3, t.nFirst = r.pClip->GetEnd () - t.nMask + 2;
	const float u = 1.0f / r.nFrames;
	const V4 One = { 1, 1, 1, 1 }, Steps = { 0, 1, 2, 3 };
	t.At = (Steps + (float) r.nDone + 0.5f) * u;
	t.Each = One * u;
	t.Up = One * r.fUp, t.Down = One * r.fDown;
	t.fGain[0] = r.fGain[0], t.fGain[1] = r.fGain[1];
	const int64_t nFirst = r.nAt >> 32, nEnd = (r.nAt + nAll * t.nStep) >> 32;
	const bool bInside = nFirst >= 0 && nEnd >= 0 && nFirst < t.nLast && nEnd < t.nLast;
	if (t.nMask != 0) ReadLoop<Ring> (t, pL + nFrom, pR + nFrom, nAll);
	else if (bInside) ReadLoop<Inside> (t, pL + nFrom, pR + nFrom, nAll);
	else ReadLoop<AtAnEnd> (t, pL + nFrom, pR + nFrom, nAll);
	r.nAt += n * t.nStep;
	r.nDone += n;
	if (r.nDone < r.nFrames) return;
	__atomic_store_n (&r.pClip, (const CClip *) 0, __ATOMIC_RELAXED);
	if (r.nWhose == Alone) m_nAsked--;
}

void CToneGenerator::RenderBlock (float *pOut, unsigned nStride, unsigned n)
{
	if (m_pRing != 0) WriteRing (n);
	const float fShared = SharedPitch ();
	float Pitch[MaxVoices], Level[MaxVoices], Sound[2][MaxFrames + 8];
	uint8_t nOf[MaxVoices + 1] = { 0 };
	for (unsigned i = 0; i < MaxVoices; i++)
	{
		if (!IsOn (i)) continue;
		const float fKey = NotePitch (i, fShared, n);
		const float *p = NoteParams (i);		// (what moves this note alone is in these. Once a block: its envelopes go on by it)
		Level[i] = Limit (p[ParamLevel], -96, 24);
		const float fPitch = Limit (fKey + Limit (p[ParamCoarse], -96, 96) + Limit (p[ParamFine], -1200, 1200) * 0.01f + Vibrato (i), -60, 200);
		if (m_Note[i].State != NoteEnding) StartGrains (i, p, fPitch, n);
		Pitch[i] = exp2f ((60 + (fPitch - 60) * Limit (p[ParamTrack], 0, 100) * 0.01f - Root (p)) * (1 / 12.0f));
	}
	for (TGrain &rGrain : m_Grain)
	{
		if (rGrain.pClip == 0) continue;
		if (rGrain.nWhose < MaxVoices && !IsOn (rGrain.nWhose)) rGrain.pClip = 0;	// (its note is over)
		else nOf[rGrain.nWhose]++;
	}
	for (unsigned i = 0; i <= Alone; i++)
	{
		float fFrom = 1, fTo = 1;
		if (i < Alone)
		{
			if (!IsOn (i)) continue;
			fTo = NoteLevel * EnvelopeLevel (i) * exp2f (Level[i] * (1 / 6.0206f)) * m_Note[i].fGain;
			fFrom = m_Cloud[i].fGainNow;
			m_Cloud[i].fGainNow = fTo;
		}
		else if (m_bPanic) fTo = 0;			// (those that a script asked for: out in this block)
		if (nOf[i] > 0)
		{
			memset (Sound[0], 0, (n + 8) * sizeof (float)), memset (Sound[1], 0, (n + 8) * sizeof (float));
			for (TGrain &rGrain : m_Grain)
			{
				if (rGrain.pClip != 0 && rGrain.nWhose == i) Read (rGrain, i < Alone ? Pitch[i] : 1, Sound[0], Sound[1], n);
			}
			const float fStep = (fTo - fFrom) / n;
			for (unsigned c = 0; c < 2; c++)
			{
				float *const p = pOut + c * nStride, f = fFrom;
				for (unsigned k = 0; k < n; k++) p[k] += Sound[c][k] * (f + fStep * (k + 1));
			}
		}
		if (i < Alone && IsNoteOver (i)) End (i);
	}
	if (m_bPanic)
	{
		for (TGrain &rGrain : m_Grain) if (rGrain.nWhose == Alone) rGrain.pClip = 0;
		m_nAsked = 0;
		m_bPanic = false;
	}
}

bool CToneGenerator::Ask (const TAsked &a)
{
	bool bDone = false;
	Locked ([&]
	{
		TGrain *p = FreeGrain ();
		if (p == 0) return;
		p->nWhose = Alone;
		p->nWait = a.nDelay * m_nTimes;
		p->fStep = Limit ((a.bReverse ? -1 : 1) * exp2f (Limit (a.fPitch, -96, 72) * (1 / 12.0f)) * m_pClip->GetRate () / m_fSampleRate, -64, 64);
		Cut (*p, m_pClip, Limit (a.fPosition, 0, 1), Limit (a.fSeconds, 0, 20) * m_fSampleRate, p->fStep, Limit (a.fShape, -1, 1),
		     Limit (a.fLevel, 0, 16), Limit (a.fPan, -1, 1), 1);
		m_nAsked++;
		bDone = true;
	});
	return bDone;
}

unsigned CToneGenerator::GetGrains (void)
{
	unsigned n = 0;
	Locked ([&] { for (const TGrain &rGrain : m_Grain) if (rGrain.pClip != 0) n++; });
	return n;
}

unsigned CToneGenerator::Dump (char *pBuffer, unsigned nSize)
{
	return snprintf (pBuffer, nSize, "grain sound %u of %u frames, size %g rate %g", (unsigned) Param (ParamSoundFile, 0, CClip::MaxClips),
			 (unsigned) m_pClip->GetFrames (), (double) m_fParam[ParamGrainSize], (double) m_fParam[ParamGrainRate]);
}

SYNTH_CORE (grain)

}
