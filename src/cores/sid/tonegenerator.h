//
// tonegenerator.h (the core sid)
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
// A TG that plays the C64's sound chip, the SID (reSID, by Dag Lem): each note has a
// whole one, three oscillators and a filter. What is not the chip's is the vibrato, the
// sweeps of the width and the cutoff, and the velocity. src/cores/sid/README.md.
//
#ifndef _tonegenerator_h
#define _tonegenerator_h

#include "tgnotes.h"
#include "halfband.h"
#include "sid.h"

// The voice, in the order of VoiceParamName: an oscillator's, for each of three, then the
// rest; and what is the TG's own (core.lua's tg)
enum TOscParam
{
	OscWave, OscWidth, OscCoarse, OscFine, OscSync, OscRing, OscFilter,
	OscAttack, OscDecay, OscSustain, OscRelease, OscParams
};
enum TSIDParam
{
	ParamCutoff = 3 * OscParams, ParamResonance, ParamLow, ParamBand, ParamHigh,
	ParamSweep, ParamSweepTime,
	ParamLFORate, ParamLFOPitch, ParamLFOWidth, ParamLFOCutoff,
	ParamVelocity,
	ParamChip,
	ParamCount
};

class CToneGenerator : public CTGNotes<CToneGenerator, 64, ParamCount, 16>
{
public:
	static const char *const VoiceParamName[ParamCount];

	// (always made at twice the rate; and only one engine type)
	CToneGenerator (unsigned nMaxNotes, unsigned nSampleRate, unsigned nOversampling = 1,
			unsigned nTG = 0, unsigned nType = 0);

	bool Render (float *pBuffer, unsigned nFrames);
	void ClearSound (void);
	unsigned Dump (char *pBuffer, unsigned nSize);

private:
	friend CTGBase<CToneGenerator, 64, ParamCount>;
	friend CTGNotes<CToneGenerator, 64, ParamCount, 16>;
	void OnVoiceParam (unsigned n, float fValue);
	void StartNote (unsigned i, bool bIdle);
	void ReleaseNote (unsigned i)	{}		// (its gate goes off as it is rendered)
	void StopNote (unsigned i);
	float GetLevel (unsigned i);

	static const unsigned Registers = 25;
	struct TChip
	{
		SID Chip;
		uint8_t Register[Registers];	// as last written
		bool bSettle;			// started from silence: its filters to rest first
		float fSweep;			// the cutoff's sweep: 1 at the start, to 0
		float fGainNow;			// as last rendered
	};
	void Write (TChip &rChip, unsigned nRegister, unsigned nValue);
	void RenderNote (unsigned i, float *pWork, unsigned nFrames, float fShared, float fLFO, float fSweep);
	unsigned Value (unsigned nParam, unsigned nMost) const
	{
		const float f = m_Param[nParam];
		return f <= 0 ? 0 : f >= nMost ? nMost : (unsigned) (f + 0.5f);
	}

	TChip m_Chip[MaxVoices];
	float m_Param[ParamCount];		// (as they came: each is limited as it is used)
	unsigned m_nModel = 0;
	unsigned m_nCycles;			// the chip's a sample
	float m_fLFO = 0;			// its phase, 0 to 1
	unsigned m_nQuiet = 0;			// blocks with no note
	CHalfBand m_Down;
};

#endif
