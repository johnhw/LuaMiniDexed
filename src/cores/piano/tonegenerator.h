//
// tonegenerator.h (the core piano)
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
// A TG that is a piano, by "commuted" waveguides: a soundboard's sound, a short noise, goes through the hammer, a filter, into two strings
// a little out of tune, which share a bridge. What else moves a note is the host's (notemod.h). src/cores/piano/README.md.
//
#ifndef _tonegenerator_h
#define _tonegenerator_h

#include "tgnotes.h"

namespace piano
{

// The voice, in the order of VoiceParamName
enum TPianoParam
{
	ParamHammer, ParamTouch, ParamBoard, ParamRing, ParamDetune, ParamStiffness, ParamDecay, ParamRelease,
	ParamCoarse, ParamFine, ParamLevel,
	ParamCount
};

class CToneGenerator : public CTGNotes<CToneGenerator, 64, ParamCount, 32, true>
{
public:
	static const char *const VoiceParamName[ParamCount];

	// (only one engine type)
	CToneGenerator (unsigned nMaxNotes, unsigned nSampleRate, unsigned nOversampling = 1,
			unsigned nTG = 0, unsigned nType = 0);
	~CToneGenerator (void);

	unsigned Dump (char *pBuffer, unsigned nSize);

	// What the base calls, under the lock
	void OnVoiceParam (unsigned, float)	{}
	void RenderBlock (float *pOut, unsigned nStride, unsigned nFrames);
	void StartNote (unsigned i, bool bIdle);
	void OnClear (void);
	bool IsSounding (void);
	float GetLevel (unsigned i) const	{ return m_Piano[i].fLevel * m_Note[i].fGain; }

private:
	static const unsigned Strings = 2, Passes = 3;	// a note's strings; each one's allpasses, which are its stiffness
	struct TPiano
	{
		float (*pRing)[Strings];	// m_nRing of each string: what goes along it
		unsigned nAt;
		bool bStrike, bOn;		// it is yet to be struck; it sounds
		int nKey;
		float fLevel, fGain;		// as last rendered

		uint32_t nSeed;			// the soundboard: a noise, between two of its values, and its two envelopes
		float fNoise[2], fNoiseAt;
		float fTap, fTapFall, fRing, fRingTo, fRingRise, fRingFall, fRingEnd;
		unsigned nRise;
		float fHammerPole, fHammerGain, fHammer[4];
		float fBlockPole, fBlockGain, fBlock[2];

		float fHz, fApart;		// the string's own pitch, and how far apart the two are, half of it
		float fPlayed, fDelay[Strings];	// the pitch (semitones from that), and the delays for it
		float fStiff, fPass[Passes][Strings];
		float fBridge[3], fBridgeState[2];
		float fBack[Strings];		// what comes back from the bridge
		float fLoop, fHeld, fReleased;	// what a string keeps in each round, now; held; and let go
		float fComb[3], fCombState[4];
	};
	void Strike (unsigned i, const float *pParam);
	void Tune (TPiano &rPiano, float fPitch, float *pDelay) const;
	void Sound (TPiano &rPiano, float fPitch, bool bHeld, float fGain, float *pOut, unsigned nFrames);

	static const unsigned Fading = 8;
	TPiano m_Piano[MaxVoices];
	TPiano m_Fading[Fading];		// what sounded where another note is now, for a block
	unsigned m_nFading;			// (the next of them)
	unsigned m_nRing;
	float (*m_pRings)[Strings];		// every one's
	float m_fRate;				// the rate its tables are for, in parts of this
};

}

#endif
