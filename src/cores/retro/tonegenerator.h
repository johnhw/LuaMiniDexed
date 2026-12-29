//
// tonegenerator.h (the core retro)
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
// A TG that sounds as the sound chips of the old home computers, consoles and arcade machines did, none of them in
// particular: a note has two oscillators (chiposc.h) and an envelope, and may be as coarse as they were, in level and in time.
// What else moves it is the host's (notemod.h). src/cores/retro/README.md.
//
#ifndef _tonegenerator_h
#define _tonegenerator_h

#include "tgnotes.h"
#include "chiposc.h"

namespace retro
{

// The voice, in the order of VoiceParamName
enum TRetroParam
{
	OscWave, OscWidth, OscCoarse, OscFine, OscTrack, OscLevel, OscParams,		// (osc2's are after osc1's)
	ParamLink = 2 * OscParams, ParamBits, ParamFrames,
	ParamCoarse, ParamFine, ParamLevel, ParamVelocity,
	ParamAttack, ParamDecay, ParamSustain, ParamRelease,
	ParamCount
};

class CToneGenerator : public CTGNotes<CToneGenerator, 64, ParamCount, 32, true>
{
public:
	static const char *const VoiceParamName[ParamCount];

	// (only one engine type)
	CToneGenerator (unsigned nMaxNotes, unsigned nSampleRate, unsigned nOversampling = 1,
			unsigned nTG = 0, unsigned nType = 0);

	unsigned Dump (char *pBuffer, unsigned nSize);

	// What the base calls, under the lock
	void OnVoiceParam (unsigned n, float fValue);
	void RenderBlock (float *pOut, unsigned nStride, unsigned nFrames);
	void StartNote (unsigned i, bool bIdle);
	void ReleaseNote (unsigned i)		{ m_Retro[i].fFrame = 1; }	// (heard now, not at the next frame)
	float GetLevel (unsigned i) const;

private:
	void RenderNote (unsigned i, float *pBuffer, unsigned nFrames, float fShared);

	struct TMoved			// what envelopes, LFOs and routes make of a note: as it was last looked at
	{
		float fGain, fPitch;			// its envelope's and level's; semitones
		float fWidth[2], fOscPitch[2], fOscGain[2];
	};
	struct TRetro
	{
		CChipOsc Osc[2];
		TEnvelope Env;
		float fVelocity;
		float fFrame;			// how much of the time from one look to the next is over: 1, all
		TMoved Moved;
		float fGainNow[2];		// as last rendered, each oscillator's
		float fMean;			// what a link leaves that does not swing, taken off
	};
	TRetro m_Retro[MaxVoices];
	TEnvelopeTimes m_Times;
	unsigned m_nLevels;			// 2 to 64; 0: smooth
	float m_fFrameStep;			// of a frame, in a block; 1: each block
};

}

#endif
