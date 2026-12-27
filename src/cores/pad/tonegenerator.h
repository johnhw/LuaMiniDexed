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
// it is the host's (notemod.h). All of it is made at twice the audio rate. src/cores/pad/README.md.
//
#ifndef _tonegenerator_h
#define _tonegenerator_h

#include "tgnotes.h"
#include "halfband.h"

namespace pad
{

class CWave;

// The voice, in the order of VoiceParamName. Of a wave's own only its number comes here: the
// rest is what it was made with (coreapi.h)
enum TPadParam
{
	ParamWave,
	ParamLevel, ParamWidth, ParamCoarse, ParamFine, ParamVelocity,
	ParamAttack, ParamDecay, ParamSustain, ParamRelease,
	ParamFilterType, ParamCutoff, ParamResonance, ParamTrack, ParamFilterVelocity,
	ParamCount
};

class CToneGenerator : public CTGNotes<CToneGenerator, 64, ParamCount, 32, true>
{
public:
	static const char *const VoiceParamName[ParamCount];
	static const unsigned Channels = 2;

	// (always made at twice the rate; and only one engine type)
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
	void ReleaseNote (unsigned i)	{ m_Pad[i].bReleased = true; }
	void OnClear (void)		{ for (CHalfBand &rDown : m_Down) rDown.Clear (); }
	float GetLevel (unsigned i) const;

private:
	struct TSource			// a table that a note plays, or goes on from
	{
		const CWave *pWave;	// 0: none
		int nTable;
		uint32_t nPhase[2];	// left, right
	};
	typedef float V2 __attribute__ ((vector_size (8)));
	typedef float V4 __attribute__ ((vector_size (16)));
	struct TPad
	{
		bool bReleased = false;
		TSource Source[2];		// what it plays; what it came from
		float fFade;			// from the one to the other: 1, it is there
		TEnvelope Env;
		float fVelocity;
		float fPitch;			// as last rendered, semitones
		float fGainNow;
		V4 z[3];			// the filter's two stages, left and right of each; and what they gave
		float fCoeff[2][3];		// theirs, as last rendered
		bool bFilter;			// they are of the filter that is there
	};

	void SetPhases (TSource &rSource);
	void ReadTable (TSource &rSource, float fHz, V2 *pOut, unsigned nFrames);
	void Filter (TPad &rPad, V2 *pSound, unsigned nFrames, float fCutoff, float fResonance);
	void RenderNote (unsigned i, V2 *pWork, unsigned nFrames, float fShared);
	static float Limit (float f, float fMin, float fMax)	{ return f < fMin ? fMin : f > fMax ? fMax : f; }
	float Param (unsigned n, float fMin, float fMax) const	{ return Limit (m_fParam[n], fMin, fMax); }

	const CWave *m_pWave;
	TEnvelopeTimes m_Times;
	TPad m_Pad[MaxVoices];
	uint32_t m_nRandom;
	float m_fMidNow = 1, m_fSideNow = 1;	// as last rendered
	CHalfBand m_Down[2];
};

}

#endif
