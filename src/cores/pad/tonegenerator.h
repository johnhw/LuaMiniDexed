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
// far apart, one for each side. Each note has a filter and three envelopes of its own (level,
// filter, pitch), and its LFO at a place of its own. All of it is made at twice the audio
// rate. src/cores/pad/README.md.
//
#ifndef _tonegenerator_h
#define _tonegenerator_h

#include "tgnotes.h"
#include "halfband.h"

class CWave;

// The voice, in the order of VoiceParamName. Of a wave's own only its number comes here: the
// rest is what it was made with (coreapi.h)
enum TPadParam
{
	ParamWave,
	ParamLevel, ParamWidth, ParamCoarse, ParamFine, ParamVelocity,
	ParamAttack, ParamDecay, ParamSustain, ParamRelease,
	ParamFilterType, ParamCutoff, ParamResonance, ParamTrack, ParamFilterVelocity,
	ParamFilterDepth, ParamFilterAttack, ParamFilterDecay, ParamFilterSustain, ParamFilterRelease,
	ParamPitchDepth, ParamPitchAttack, ParamPitchDecay, ParamPitchSustain, ParamPitchRelease,
	ParamLFORate, ParamLFOPitch, ParamLFOLevel, ParamLFOCutoff,
	ParamCount
};

class CToneGenerator : public CTGNotes<CToneGenerator, 64, ParamCount, 32>
{
public:
	static const char *const VoiceParamName[ParamCount];
	static const unsigned Channels = 2;

	// (always made at twice the rate; and only one engine type)
	CToneGenerator (unsigned nMaxNotes, unsigned nSampleRate, unsigned nOversampling = 1,
			unsigned nTG = 0, unsigned nType = 0);
	~CToneGenerator (void);

	bool Render (float *pBuffer, unsigned nFrames);
	void ClearSound (void);
	unsigned Dump (char *pBuffer, unsigned nSize);

	// Core 0: whether any TG has the wave, or a note that still sounds has it; and every TG
	// silent, with the kernel's own (Lua starts again)
	static bool IsWaveUsed (const CWave *pWave);
	static void ClearWaves (void);

private:
	friend CTGBase<CToneGenerator, 64, ParamCount>;
	friend CTGNotes<CToneGenerator, 64, ParamCount, 32>;
	void OnVoiceParam (unsigned n, float fValue);
	void StartNote (unsigned i, bool bIdle);
	void ReleaseNote (unsigned i);
	void StopNote (unsigned i);
	float GetLevel (unsigned i);

	enum { EnvLevel, EnvFilter, EnvPitch, Envs };
	struct TEnv { float f = 0; bool bAttack = false; };
	// What an envelope's four parameters come to, a block
	struct TTimes { float fAttack, fDecay, fSustain, fRelease; };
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
		TEnv Env[Envs];
		float fVelocity;
		float fLFO;			// where it is against the TG's
		float fPitch;			// as last rendered, semitones
		float fGainNow;
		V4 z[3];			// the filter's two stages, left and right of each; and what they gave
		float fCoeff[2][3];		// theirs, as last rendered
		bool bFilter;			// they are of the filter that is there
	};

	bool Sounds (unsigned i) const	{ return (m_nSounds >> i & 1) != 0; }
	void UpdateTimes (unsigned nEnv);
	float MoveEnv (TEnv &rEnv, const TTimes &rTimes, bool bReleased);
	void SetPhases (TSource &rSource);
	void ReadTable (TSource &rSource, float fHz, V2 *pOut, unsigned nFrames);
	void Filter (TPad &rPad, V2 *pSound, unsigned nFrames, float fCutoff);
	void RenderNote (unsigned i, V2 *pWork, unsigned nFrames, float fShared);
	float Param (unsigned n, float fMin, float fMax) const
	{
		const float f = m_Param[n];
		return f < fMin ? fMin : f > fMax ? fMax : f;
	}

	float m_Param[ParamCount];		// (as they came: each is limited as it is used)
	const CWave *m_pWave;
	TTimes m_Times[Envs];
	TPad m_Pad[MaxVoices];
	uint32_t m_nSounds = 0;			// which of them sound, their note's own or fading
	float m_fLFO = 0;			// its phase, 0 to 1
	uint32_t m_nRandom;
	float m_fMidNow = 1, m_fSideNow = 1;	// as last rendered
	unsigned m_nQuiet = 0;			// blocks with no note
	CHalfBand m_Down[2];

	static const unsigned MaxTGs = 32;
	static CToneGenerator *s_pTG[MaxTGs];
};

#endif
