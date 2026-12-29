//
// tgtone.h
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

// The TG's filter and compressor, after its volume, in every synth core: those that the DX7 has, with
// its settings (core/tgparam.h; lua/tone.lua) and its sound: the same code (tgfilter.h, tgcompressor.h).
// One side comes out as the DX7's does, and of two alike sides each.
//
// CTGNotes (tgnotes.h) has one of these for each TG; the DX7's engine has its own. With both off it does
// one test for each.
//
// Set from core 0, or from the audio's (a curve); all else is the rendering core's, which takes the
// settings as a chunk begins. So it needs no lock.
//
#ifndef _tgtone_h
#define _tgtone_h

#include "tgfilter.h"
#include "tgcompressor.h"

// For a core that has none of it (CTGNotes' last argument): nothing
struct CNoTone
{
	CNoTone (float) {}
	bool ApplyParam (unsigned, const float *)		{ return false; }
	void Process (float *, float *, unsigned) {}
	void Clear (void) {}
	void Calm (void) {}
};

class CTGTone
{
public:
	CTGTone (float fSampleRate);

	// A parameter of core/tgparam.h, as pApplied has it: false, if it is none of these
	bool ApplyParam (unsigned nParam, const float *pApplied);

	// A chunk, whole blocks of 64. pRight: 0 for a core that has one side
	void Process (float *pLeft, float *pRight, unsigned nFrames);

	// From silence, between two chunks
	void Clear (void);
	// The compressor as after a silence, once there is one (a panic: what played before does not hold down
	// what comes)
	void Calm (void)	{ m_bCalm = true; }

private:
	// Which filter: none (the classic, open), the classic, the SVF with one of its outputs, the ladder
	// with one of its slopes. From one to another the sound fades: each is a filter of its own meanwhile
	enum { FilterNone, FilterClassic, FilterSVF, FilterLadder = FilterSVF + 4 };
	struct TFilter
	{
		unsigned nKind = FilterNone;
		PluginFx Fx[2];			// left, right
		PluginFxNL NL[2];
	};
	void Filter (TFilter &rFilter, float *pLeft, float *pRight, unsigned nFrames);
	void Compress (float *pLeft, float *pRight, unsigned nFrames);
	void TakeFilter (void);
	void TakeCompressor (void);

	static const unsigned Block = 64, FadeFrames = 256;

	struct TSettings
	{
		float fMode = 0, fCutoff = 1, fResonance = 0, fFilterDrive = 0, fOutput = 0, fPoles = 4;
		float fCompressor = 0;		// 0 off, 1 on
		float fComp[5] = { 0, -20, 5, 5, 200 };	// dB before it, the threshold, the ratio, the attack and release in ms
	};
	// Core 0 and the audio's curves write each float, and the rendering core reads it, whole: no lock (SetShared,
	// GetShared in the .cpp). Two that belong together may be a chunk apart
	TSettings m_Set;
	float m_fCompNow[5];			// those the compressor has

	TFilter m_Filter[2];			// the one that plays, and the one before it
	unsigned m_nFilter = 0;			// which it is
	unsigned m_nFade = 0;			// frames left of the other
	const float m_fSampleRate;
	Compressor m_Left, m_Right;		// (the right side's high pass; all else is the left's)
	float m_fCompressed = 0;		// how much of it is heard: 0 off, 1 all
	bool m_bCalm = false;
	bool m_bNew = true;			// nothing has sounded yet: the settings are there at once
};

#endif
