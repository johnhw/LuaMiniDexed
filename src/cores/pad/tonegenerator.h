//
// tonegenerator.h (the core pad)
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
// A TG that plays a wave made as PADsynth makes them (wave.h), in stereo: a note reads it at two places,
// far apart, one for each side. Each note has a filter and an envelope of its own; what else moves
// it is the host's (notemod.h). All of it is made at twice the audio rate at least. src/cores/pad/README.md.
//
#ifndef _tonegenerator_h
#define _tonegenerator_h

#include "tgnotes.h"
#include "dx7notes.h"
#include "loops.h"

namespace pad
{

class CWave;

// The voice, in the order of VoiceParamName. Of a wave's own only its number comes here: the
// rest is what it was made with (coreapi.h)
enum TPadParam
{
	ParamWave,
	ParamLevel, ParamWidth, ParamCoarse, ParamFine,
	ParamFilterType, ParamCutoff, ParamResonance, ParamTrack, ParamFilterVelocity,
	ParamCount
};

// (its envelopes, their scaling and LFO 1 are a DX7 operator's: dx7notes.h)
class CToneGenerator : public CTGNotes<CToneGenerator, 64, ParamCount, 32, true, true, CDX7Notes>
{
public:
	static const char *const VoiceParamName[ParamCount];
	static const unsigned Channels = 2;

	// (made at twice the rate at least; and only one engine type)
	CToneGenerator (unsigned nMaxNotes, unsigned nSampleRate, unsigned nOversampling = 1,
			unsigned nTG = 0, unsigned nType = 0);

	unsigned Dump (char *pBuffer, unsigned nSize);

	// Core 0: whether any TG has the wave, or a note that still sounds has it; and every TG
	// silent, with the kernel's own (Lua starts again)
	static bool IsWaveUsed (const CWave *pWave);
	static void ClearWaves (void);

	// What the base calls, under the lock
	void OnVoiceParam (unsigned n, float fValue);
	void RenderBlock (float *pOut, unsigned nStride, unsigned nFrames);
	void StartNote (unsigned i, bool bIdle);
	float GetLevel (unsigned i) const;

private:
	struct TSource			// a table that a note plays, or goes on from
	{
		const CWave *pWave;	// 0: none
		int nTable;
		uint32_t nPhase[2];	// left, right
	};
	struct TPad
	{
		TSource Source[2];		// what it plays; what it came from
		float fFade;			// from the one to the other: 1, it is there
		float fVelocity;
		float fPitch;			// as last rendered, semitones
		float fGainNow;
		V4 z[3];			// the filter's two stages, left and right of each; and what they gave
		float fCoeff[2][3];		// theirs, as last rendered
		float fCutoff, fResonance, fScale, fDamping;	// what they were made of, and with
		unsigned nType;
		bool bFilter;			// they are of the filter that is there
	};

	void SetPhases (TSource &rSource);
	void ReadTable (TSource &rSource, float fHz, V2 *pOut, unsigned nFrames);
	void SetFilter (TPad &rPad, TRun &rRun, unsigned nFrames, unsigned nType, float fCutoff, float fResonance);
	void ReadNote (unsigned i, TRun &rRun, unsigned nFrames, unsigned nType, float fShared);
	static const unsigned Apart = MaxFrames / 2 + 64;	// two notes' sounds
	template <unsigned N> void RenderNotes (const uint8_t *pNote, V2 *pWork, V2 *pSound, unsigned nFrames, float fShared);

	const CWave *m_pWave;
	TPad m_Pad[MaxVoices];
	uint32_t m_nRandom;
	float m_fMidNow = 1, m_fSideNow = 1;	// as last rendered
};

}

#endif
