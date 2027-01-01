//
// tonegenerator.h (the core drums)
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
// A TG that is a drum kit: sixteen drums, each with keys of its own, a tone whose pitch falls and that a second sine may move, and noise,
// white or of metal, through a filter. Or one of them over the whole keyboard, as a bass is played. src/cores/drums/README.md.
//
#ifndef _tonegenerator_h
#define _tonegenerator_h

#include "tgnotes.h"
#include "params.h"

namespace drums
{

static const unsigned Drums = DrumCount;

// (false: no modulation for each note: each drum has its own envelopes)
class CToneGenerator : public CTGNotes<CToneGenerator, 64, ParamCount, 16, false, true>
{
public:
	static constexpr const char *const *VoiceParamName = ParamName;
	static constexpr const float *VoiceParamDefault = ParamDefault;
	static const unsigned Channels = 2;

	// (made at twice the rate at least)
	CToneGenerator (const TTGSetup &rSetup);

	unsigned Dump (char *pBuffer, unsigned nSize);

	// What the base calls, under the lock
	void OnVoiceParam (unsigned n, float fValue) {}
	void RenderBlock (float *pOut, unsigned nStride, unsigned nFrames);
	void StartNote (unsigned i, bool bIdle);
	void LegatoNote (unsigned i);
	float GetLevel (unsigned i) const;

private:
	static const unsigned Part = 16;	// frames: so often an envelope has a new slope
	static const unsigned Hits = 64;	// sounds at once: a note has one, and its layers
	struct THit
	{
		bool bOn;
		bool bNew;			// not rendered yet
		uint8_t uchNote;		// whose it is
		uint8_t uchDrum;
		uint8_t nClaps;			// bursts yet to come
		float fToClap;			// frames to the next
		float fTime, fBendTime, fSweepTime;	// how far its decays are, 0 to 1
		float fBurst;			// what a clap's burst leaves
		float fEnv, fStrike;		// as last rendered: the volume's decay, and the pitch's
		float fCut;			// what a choke, or a key let go, leaves of it
		float fLevel;			// how loud it is
		float fGain[2];			// as last rendered
		uint32_t nPhase, nMod, nMetal[12];
		float fStep;			// of nPhase, as last rendered: cycles a frame
		float z1, z2;			// the filter's
	};
	struct TStroke				// what a note struck
	{
		uint8_t uchDrum;		// Drums: none has its key
		uint8_t uchKey;			// the key that the kit has for it
		uint8_t uchFirst;		// the first key of its drum
		bool bChoked;			// another takes its place: gone in a moment
		float fVelocity;
	};
	bool IsThere (unsigned nDrum) const;
	unsigned LayerOf (unsigned nDrum) const;
	unsigned Find (unsigned nKey, uint8_t &rKey) const;
	void Strike (unsigned i, unsigned nDrum);
	float Of (unsigned nDrum, unsigned n, float fMin, float fMax) const	{ return Param (ParamDrum1 + nDrum * DrumParams + n, fMin, fMax); }
	void RenderHit (THit &r, float *pL, float *pR, unsigned nFrames, float fKey);

	THit m_Hit[Hits];
	TStroke m_Stroke[MaxVoices];
	uint32_t m_nRandom;
};

}

#endif
