//
// tonegenerator.h (the core epiano)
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
//
// A TG that is an electric piano: each note is one of engine/'s, a tine that a hammer sets ringing before a pickup, and after them all comes
// what the pickups and the cabinet do to the sum. What else moves a note is the host's (notemod.h). src/cores/epiano/README.md.
//
#ifndef _tonegenerator_h
#define _tonegenerator_h

#include "tgnotes.h"
#include "engine/epiano.h"

namespace epiano
{

// The voice, in the order of VoiceParamName
enum TPianoParam
{
	ParamType, ParamTone, ParamBark, ParamBell, ParamHammer, ParamTouch, ParamDecay, ParamRelease, ParamNoise,
	ParamCoarse, ParamFine, ParamLevel,
	ParamCount
};

class CToneGenerator : public CTGNotes<CToneGenerator, 64, ParamCount, 64, true>
{
public:
	static const char *const VoiceParamName[ParamCount];

	// (only one engine type)
	CToneGenerator (unsigned nMaxNotes, unsigned nSampleRate, unsigned nOversampling = 1,
			unsigned nTG = 0, unsigned nType = 0);

	unsigned Dump (char *pBuffer, unsigned nSize);

	// What the base calls, under the lock
	void OnVoiceParam (unsigned, float)	{}
	void RenderBlock (float *pOut, unsigned nStride, unsigned nFrames);
	void StartNote (unsigned i, bool bIdle);
	void ReleaseNote (unsigned i);
	void OnClear (void);
	bool IsSounding (void);
	float GetLevel (unsigned i) const	{ return epiano_level (&m_Piano[i].Voice) * m_Note[i].fGain; }

private:
	struct TPiano
	{
		epiano_voice_t Voice;
		epiano_knobs_t Knobs;		// as it was struck
		float fGain;			// as last rendered
		bool bStrike, bLetGo;		// it is yet to be struck; and is let go by then
	};
	void Strike (unsigned i, const float *pParam);
	void GiveUp (TPiano &rPiano);

	static const unsigned Fading = 8;
	TPiano m_Piano[MaxVoices];
	TPiano m_Fading[Fading];		// what sounded where another note is now, for some 2 ms
	unsigned m_nFading;			// (the next of them)
	epiano_rate_t m_Rate;
	epiano_body_t m_Body;
	uint32_t m_nSeed;
};

}

#endif
