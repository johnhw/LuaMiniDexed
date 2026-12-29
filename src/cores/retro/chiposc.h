//
// chiposc.h (the core retro)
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
// An oscillator as the old sound chips had them: a wave of straight lines, with steps and corners between,
// or a shift register's noise. The lines are drawn as they are. Each step and each corner falls at its own time, between two
// samples, and gets there the difference between itself and one with nothing above the audio
// band (a table: a windowed sinc, summed once for a step and twice for a corner). So the work goes by the steps, not
// by the samples, and what is heard is in tune and all but free of aliasing at any width, sync or modulation.
//
#ifndef _chiposc_h
#define _chiposc_h

#include <stdint.h>

namespace retro
{

class CChipOsc
{
public:
	enum TWave : uint8_t { Off, Pulse, Triangle, Saw, Noise, Metal, Buzz, Waves };
	enum TLink : uint8_t { LinkNone, LinkSync, LinkRing, LinkGate, Links };
	static const unsigned Taps = 16, Late = Taps / 2;	// (what comes out is so many samples late)

	struct TShape
	{
		TWave Wave;		// (Off: Skip)
		double fStep;		// cycles a sample: more than 0, less than 0.5
		double fWidth;		// 0.01 to 0.99
		unsigned nLevels;	// a triangle's and a saw's steps, 2 to 64; 0: smooth
		double fMostSteps;	// the most steps a sample that a noise makes (else it is some octaves lower)
	};

	// A note begins; bIdle: from silence, at the wave's beginning, else it goes on
	void Start (bool bIdle);
	void Seed (uint32_t n)		{ m_nShift = (n & 0x7FFF) | 1; }

	// nFrames to pOut, which has room for Taps more. pDriver: the oscillator that does Link to this one, by its cycle
	// and its width, before its own Render for the same frames; pShape: what it is to have there
	void Render (float *pOut, unsigned nFrames, const TShape &rShape, TLink Link = LinkNone, const CChipOsc *pDriver = 0, const TShape *pShape = 0);
	// The same time, unheard
	void Skip (unsigned nFrames, const TShape &rShape);

	// Core 0, before the first note of all: the table
	static void MakeTable (void);

private:
	struct TWork;
	void Shift (void)	{ m_nShift = m_nShift >> 1 | ((m_nShift ^ m_nShift >> 1) & 1) << (m_nBits - 1); }
	float NoiseBit (void) const;
	double Edge (unsigned n) const;
	float Level (unsigned n) const;
	bool Choose (const TShape &rShape, double fStep);
	void Place (void);
	float First (void) const;
	double Second (void) const;
	double Next (double fWidthStep) const;
	float Rise (double fWidthStep) const;
	void Begin (void);
	void GoOn (void);
	void RenderNoise (TWork &rWork, unsigned nFrames);
	static double StepOf (const TShape &rShape);

	enum TKind : uint8_t { KindNone, KindPulse, KindTriangle, KindSaw, KindSteps, KindNoise };
	TKind m_Kind = KindNone;		// how it is drawn
	TWave m_Wave = Off;
	uint8_t m_nBits = 15;			// a noise's register: how long
	unsigned m_nSteps = 0;			// in a cycle: a noise's, a stair's
	unsigned m_nLevels = 0, m_nApart = 0, m_nApartNext = 0;	// a stair's levels; its two saws' distance, in steps, now and from the next cycle
	unsigned m_nAt = 0;			// which part, or step, of the cycle it is in
	double m_fPhase = 0, m_fStep = 0, m_fWidth = 0.5;
	float m_fValue = 0, m_fSlope = 0;	// where the line is, and how much it rises in a sample
	float m_fTimes = 1;			// what the driver makes of it
	uint32_t m_nShift = 1;
	float m_Tail[Taps] = { 0 };		// what the last frames' steps still have to come
	bool m_bFresh = true;			// its width is to be there at once
};

}

#endif
