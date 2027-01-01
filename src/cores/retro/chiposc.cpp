//
// chiposc.cpp (the core retro)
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
//
#include "chiposc.h"
#include "sums.h"
#include <math.h>
#include <string.h>

namespace retro
{


// What a step of 1 lacks of one with no sound above the band, and a corner (a slope that is 1 a sample more), at each
// of Taps samples: [how far after it the first sample is, of a sample's Rows parts]
static const unsigned Taps = CChipOsc::Taps, Rows = 64;
// SHARED: core 0 makes it with the first TG, before any core has a TG to render; guard: one context: the constructor, then only read
static V4 s_Step[Rows + 1][Taps / 4], s_Corner[Rows + 1][Taps / 4];

// A sinc in Kaiser's window. Its cutoff and width are chosen for the least that is heard to fold back below 18 kHz at
// 48 kHz, with 16 kHz as loud as it should be (notes/engines.md)
void CChipOsc::MakeTable (void)
{
	static const unsigned Fine = 4, Points = Taps * Rows * Fine;
	static const double Cutoff = 0.47, Beta = 6.5;		// (cycles a sample)
	auto Bessel = [] (double x)
	{
		double fSum = 1, f = 1;
		for (unsigned k = 1; k < 24; k++) f *= x / (2 * k) * x / (2 * k), fSum += f;
		return fSum;
	};
	auto Sinc = [&] (double x)
	{
		const double y = x / CChipOsc::Late, a = 2 * M_PI * Cutoff * x;
		return (fabs (a) < 1e-9 ? 1 : sin (a) / a) * Bessel (Beta * sqrt (y * y < 1 ? 1 - y * y : 0));
	};
	double fAll = 0, fStep = 0, fCorner = 0;
	for (unsigned n = 0; n < Points; n++) fAll += Sinc ((n + 0.5) / (Rows * Fine) - CChipOsc::Late);
	for (unsigned n = 0; n <= Points; n++)
	{
		// (n / (Rows * Fine) - Taps / 2 after it. At 0 the step has two sides: that of the tap)
		if (n % Fine == 0)
		{
			const unsigned i = n / Fine, r = i % Rows, k = i / Rows;
			if (k < Taps)
			{
				s_Step[r][k / 4][k % 4] = (float) (fStep - (k >= Taps / 2 ? 1 : 0));
				s_Corner[r][k / 4][k % 4] = (float) fCorner;
			}
			if (r == 0 && k > 0)
			{
				s_Step[Rows][(k - 1) / 4][(k - 1) % 4] = (float) (fStep - (k > Taps / 2 ? 1 : 0));
				s_Corner[Rows][(k - 1) / 4][(k - 1) % 4] = (float) fCorner;
			}
		}
		const double f = Sinc ((n + 0.5) / (Rows * Fine) - CChipOsc::Late) / fAll;
		fCorner += (fStep + f / 2 - (n >= Points / 2 ? 1 : 0)) / (Rows * Fine);
		fStep += f;
	}
}

// A run of frames as it is made: the lines, Late samples late, and what the steps add to them
struct CChipOsc::TWork
{
	float *p;		// nFrames and Taps more
	double t = 0;		// where it is, samples

	// A line to fTo, that begins at t
	void Line (double fTo, float f, float fSlope)
	{
		unsigned i = (unsigned) ceil (t);
		const unsigned nTo = (unsigned) ceil (fTo);
		if (fSlope == 0) for (; i < nTo; i++) p[i + Late] += f;
		else
		{
			f += fSlope * (float) (i - t);
			for (unsigned k = 0; i + k < nTo; k++) p[i + k + Late] += f + fSlope * (int) k;
		}
		t = fTo;
	}
	// A step of so much at t, and a corner
	void Edge (float fStep, float fCorner)
	{
		const unsigned n = (unsigned) ceil (t);
		const float x = (float) (n - t) * Rows;
		const unsigned r = x < Rows - 1 ? (unsigned) x : Rows - 1;	// (n - t just below 1 may come to Rows)
		const float y = x - r, a0 = fStep * (1 - y), a1 = fStep * y;
		const V4 *s0 = s_Step[r], *s1 = s_Step[r + 1];
		V4 v[Taps / 4];
		memcpy (v, p + n, sizeof v);
		for (unsigned k = 0; k < Taps / 4; k++) v[k] += a0 * s0[k] + a1 * s1[k];
		if (fCorner != 0)
		{
			const float b0 = fCorner * (1 - y), b1 = fCorner * y;
			const V4 *c0 = s_Corner[r], *c1 = s_Corner[r + 1];
			for (unsigned k = 0; k < Taps / 4; k++) v[k] += b0 * c0[k] + b1 * c1[k];
		}
		memcpy (p + n, v, sizeof v);
	}
};

void CChipOsc::Start (bool bIdle)
{
	if (!bIdle) return;
	m_Kind = KindNone;
	m_fPhase = 0;
	m_fValue = m_fSlope = 0;
	m_fTimes = 1;
	m_bFresh = true;
	memset (m_Tail, 0, sizeof m_Tail);
}

// A noise's bit, its mean taken off (a short loop has a one more than it has zeros)
float CChipOsc::NoiseBit (void) const
{
	const float fMean = m_nBits == 15 ? 0 : 1.0f / ((1 << m_nBits) - 1);
	return (m_nShift & 1 ? 1.0f : -1.0f) - fMean;
}

// Where step n of a stair begins, in the cycle: a triangle goes up to m_fWidth in as many as it goes down
double CChipOsc::Edge (unsigned n) const
{
	if (m_Kind != KindSteps || m_Wave != WaveTriangle) return (double) n / m_nSteps;
	return n <= m_nLevels ? m_fWidth * n / m_nLevels : m_fWidth + (1 - m_fWidth) * (n - m_nLevels) / m_nLevels;
}

float CChipOsc::Level (unsigned n) const
{
	const float fOne = 2.0f / (m_nLevels - 1);
	if (m_Wave == WaveTriangle) return (n < m_nLevels ? n : 2 * m_nLevels - 1 - n) * fOne - 1;
	return (n + (n + m_nApart) % m_nLevels) * 0.5f * fOne - 1;
}

// How the shape is drawn from now. True: another way than before
bool CChipOsc::Choose (const TShape &rShape, double fStep)
{
	TKind Kind;
	unsigned nLevels = 0, nApart = 0;
	uint8_t nBits = m_nBits;
	switch (rShape.Wave)
	{
	case WaveTriangle: case WaveSaw:
		Kind = rShape.Wave == WaveSaw ? KindSaw : KindTriangle;
		// (the stairs, if the first that they add is below the band's end: the triangle has two for each level)
		if (rShape.nLevels >= 2 && (rShape.Wave == WaveSaw ? rShape.nLevels - 1 : 2 * rShape.nLevels - 1) * fStep < 0.5)
		{
			Kind = KindSteps;
			nLevels = rShape.nLevels;
			if (rShape.Wave == WaveSaw) nApart = (unsigned) (nLevels + lround ((rShape.fWidth - 0.5) * nLevels)) % nLevels;
		}
		break;
	case WaveNoise: Kind = KindNoise; nBits = 15; break;
	case WaveMetal: Kind = KindNoise; nBits = 7; break;
	case WaveBuzz: Kind = KindNoise; nBits = 4; break;
	default: Kind = KindPulse; break;
	}
	m_nApartNext = nApart;
	if (Kind == m_Kind && rShape.Wave == m_Wave && nLevels == m_nLevels) return false;
	m_Kind = Kind;
	m_Wave = rShape.Wave;
	m_nLevels = nLevels;
	m_nApart = nApart;
	m_nBits = nBits;
	m_nSteps =   Kind == KindSteps ? (m_Wave == WaveTriangle ? 2 * nLevels : nLevels)
		   : Kind == KindNoise ? (nBits == 15 ? 32 : (1 << nBits) - 1) : 0;
	Place ();
	return true;
}

// Which part of the cycle the phase is in
void CChipOsc::Place (void)
{
	m_nAt = 0;
	if (m_Kind == KindPulse || m_Kind == KindTriangle) m_nAt = m_fPhase >= m_fWidth;
	else if (m_Kind == KindSaw) m_nAt = m_fPhase >= Second ();
	else
	{
		if (m_Kind == KindNoise && m_nBits != 15) m_nShift = 1;
		else m_nShift |= (m_nShift & 0x7FFF) == 0;
		while (m_nAt + 1 < m_nSteps && Edge (m_nAt + 1) <= m_fPhase)
		{
			m_nAt++;
			if (m_Kind == KindNoise && m_nBits != 15) Shift ();
		}
	}
}

// The value there
float CChipOsc::First (void) const
{
	const float w = (float) m_fWidth, p = (float) m_fPhase;
	switch (m_Kind)
	{
	case KindPulse:		return m_nAt == 0 ? 2 - 2 * w : -2 * w;			// (its mean taken off)
	case KindTriangle:	return m_nAt == 0 ? 2 * p / w - 1 : 1 - 2 * (p - w) / (1 - w);
	case KindSaw:		return 2 * p + (m_fWidth >= 0.5 ? w - 0.5f : w + 0.5f) - 1 - m_nAt;	// (two saws, that much apart)
	case KindSteps:		return Level (m_nAt);
	case KindNoise:		return NoiseBit ();
	default:		return 0;
	}
}

// Where in the cycle a saw's second one begins again; 1: with the first, at the end (a width of 50)
double CChipOsc::Second (void) const
{
	const double f = m_fWidth >= 0.5 ? 1.5 - m_fWidth : 0.5 - m_fWidth;
	return f > 1 - 1e-9 ? 1 : f;
}

// How long to the end of the part that it is in, samples. fWidthStep: the width moves as the frames go by
double CChipOsc::Next (double fWidthStep) const
{
	double fTo = 1, fMoves = 0;
	if (m_Kind >= KindSteps) fTo = m_nAt + 1 < m_nSteps ? Edge (m_nAt + 1) : 1;
	else if (m_nAt == 0 && m_Kind == KindSaw)
	{
		fTo = Second ();
		if (fTo < 1 || fWidthStep > 0) fMoves = -fWidthStep;
	}
	else if (m_nAt == 0) fTo = m_fWidth, fMoves = fWidthStep;
	const double f = fmin ((fTo - m_fPhase) / (m_fStep - fMoves), (1 - m_fPhase) / m_fStep);
	return f > 0 ? f : 0;
}

// How much the line rises in a sample. (A triangle's goes to where its part ends, wherever its width has gone meanwhile)
float CChipOsc::Rise (double fWidthStep) const
{
	switch (m_Kind)
	{
	case KindPulse:		return (float) (-2 * fWidthStep);
	case KindSaw:		return (float) (2 * m_fStep + fWidthStep);
	case KindTriangle:
	{
		const double fLeft = Next (fWidthStep);
		if (fLeft < 0.01) return (float) (m_nAt == 0 ? 2 * m_fStep / m_fWidth : -2 * m_fStep / (1 - m_fWidth));
		return (float) (((m_nAt == 0 ? 1 : -1) - m_fValue) / fLeft);
	}
	default:		return 0;
	}
}

// The cycles a sample: a noise's as many octaves lower as its steps ask for
double CChipOsc::StepOf (const TShape &rShape)
{
	double f = rShape.fStep;
	const unsigned nSteps = rShape.Wave == WaveNoise ? 32 : rShape.Wave == WaveMetal ? 127 : rShape.Wave == WaveBuzz ? 15 : 0;
	while (nSteps * f > rShape.fMostSteps) f *= 0.5;
	return f;
}

// A cycle begins
void CChipOsc::Begin (void)
{
	m_fPhase = 0;
	m_nAt = 0;
	m_nApart = m_nApartNext;
}

// The part that it is in has ended: the next
void CChipOsc::GoOn (void)
{
	const bool bLast =   m_Kind >= KindSteps ? m_nAt + 1 >= m_nSteps
			   : m_nAt != 0 || (m_Kind == KindSaw && Second () == 1);
	if (m_Kind == KindNoise) Shift ();		// (a short loop is at its beginning again with the cycle)
	if (bLast)
	{
		Begin ();
		return;
	}
	m_nAt++;
	if (m_Kind >= KindSteps) m_fPhase = Edge (m_nAt);
	else m_fPhase = m_Kind == KindSaw ? Second () : m_fWidth;
}

void CChipOsc::Render (float *pOut, unsigned nFrames, const TShape &rShape, TLink Link, const CChipOsc *pDriver, const TShape *pShape)
{
	memcpy (pOut, m_Tail, sizeof m_Tail);
	memset (pOut + Taps, 0, nFrames * sizeof *pOut);
	TWork Work = { pOut };
	const double fStep = StepOf (rShape);
	// The width gets there in a line, at most four tenths as fast as the wave goes by, so that an edge is met once a cycle
	if (m_bFresh) m_fWidth = rShape.fWidth;
	m_bFresh = false;
	double fWidthStep = (rShape.fWidth - m_fWidth) / nFrames;
	if (fabs (fWidthStep) > 0.4 * fStep) fWidthStep = fWidthStep < 0 ? -0.4 * fStep : 0.4 * fStep;
	const bool bPlaced = Choose (rShape, fStep);
	m_fStep = fStep;

	// The driver: how far in its cycle, and whether in the first part of it
	const double fDriverWidth = pDriver == 0 || pDriver->m_bFresh ? pShape != 0 ? pShape->fWidth : 0.5 : pDriver->m_fWidth;
	const double fDriverStep = pShape != 0 ? StepOf (*pShape) : 0;
	double fDriver = pDriver != 0 ? pDriver->m_fPhase : 0;
	if (pDriver == 0 || pShape == 0) Link = LinkNone;
	bool bHigh = fDriver < fDriverWidth;

	// What it is from now, in place of what it was
	auto Become = [&] (float fValue)
	{
		const float fTimes = Link < LinkRing || bHigh ? 1 : Link == LinkRing ? -1 : 0;
		const float fWas = m_fValue * m_fTimes, fRose = m_fSlope * m_fTimes;
		m_fValue = fValue;
		m_fSlope = Rise (fWidthStep);
		m_fTimes = fTimes;
		const float fUp = fValue * fTimes - fWas, fTurn = m_fSlope * fTimes - fRose;
		if (fabsf (fUp) > 1e-5f || fabsf (fTurn) > 1e-5f) Work.Edge (fUp, fTurn);
	};
	Become (bPlaced ? First () : m_fValue);
	if (m_Kind == KindNoise && Link == LinkNone) RenderNoise (Work, nFrames);
	else for (;;)
	{
		const double fOwn = Work.t + Next (fWidthStep);
		const double fIts = Link == LinkNone ? nFrames : Work.t + fmax (((bHigh ? fDriverWidth : 1) - fDriver) / fDriverStep, 0);
		// (a saw's width past 50: its second one goes from the cycle's end to its beginning, or back)
		const double fEnd = m_fWidth + fWidthStep * (nFrames - Work.t);
		const double fHalf = m_Kind == KindSaw && (m_fWidth < 0.5) != (fEnd < 0.5) ? Work.t + (0.5 - m_fWidth) / fWidthStep : nFrames;
		const double fTo = fmin (fmin (fmin (fOwn, fIts), fHalf), nFrames), f = fTo - Work.t;
		Work.Line (fTo, m_fValue * m_fTimes, m_fSlope * m_fTimes);
		m_fValue += (float) (m_fSlope * f);
		m_fPhase += m_fStep * f;
		m_fWidth += fWidthStep * f;
		fDriver += fDriverStep * f;
		if (fTo >= nFrames) break;
		if (fHalf < fOwn && fHalf < fIts)
		{
			m_fWidth = fWidthStep > 0 ? 0.5 : 0.5 - 1e-9;
			Place ();
			continue;
		}
		if (fOwn <= fIts)
		{
			GoOn ();
			Become (First ());
			continue;
		}
		bHigh = !bHigh;
		if (!bHigh) fDriver = fDriverWidth;
		else
		{
			fDriver = 0;
			if (Link == LinkSync)
			{
				Begin ();
				if (m_Kind == KindNoise) m_nShift = m_nBits == 15 ? 0x5A3D : 1;
				Become (First ());
				continue;
			}
		}
		Become (m_fValue);
	}
	memcpy (m_Tail, pOut + nFrames, sizeof m_Tail);
}

// A noise by itself, whose steps may be several a sample: half of them are none, as the bit is the same
void CChipOsc::RenderNoise (TWork &rWork, unsigned nFrames)
{
	const double fPart = 1 / (m_nSteps * m_fStep);		// (a step's time, samples)
	double fLast = -(m_fPhase - Edge (m_nAt)) / m_fStep;
	double t = Next (0);
	while (t < nFrames)
	{
		Shift ();
		if (++m_nAt == m_nSteps) m_nAt = 0;
		const float f = NoiseBit ();
		if (f != m_fValue)
		{
			rWork.Line (t, m_fValue, 0);
			rWork.Edge (f - m_fValue, 0);
			m_fValue = f;
		}
		fLast = t;
		t += fPart;
	}
	rWork.Line (nFrames, m_fValue, 0);
	m_fPhase = Edge (m_nAt) + (nFrames - fLast) * m_fStep;
}

void CChipOsc::Skip (unsigned nFrames, const TShape &rShape)
{
	m_fPhase += StepOf (rShape) * nFrames;
	m_fPhase -= floor (m_fPhase);
	m_fWidth = rShape.fWidth;
	m_bFresh = false;
	m_Kind = KindNone;
	m_fValue = m_fSlope = 0;
	memset (m_Tail, 0, sizeof m_Tail);
}

}
