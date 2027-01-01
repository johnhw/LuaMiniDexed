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
// A TG that is a drum kit: eight drums, each with keys of its own, a tone whose pitch falls and that a second sine may move, and noise,
// white or of metal, through a filter. Or one of them over the whole keyboard, as a bass is played. src/cores/drums/README.md.
//
#ifndef _tonegenerator_h
#define _tonegenerator_h

#include "tgnotes.h"

namespace drums
{

static const unsigned Drums = 8;

// The voice, in the order of VoiceParamName: what all drums have, then each drum's
enum TKitParam { ParamPlay, ParamGate, ParamTune, ParamDecay, ParamNoise, ParamLevel, ParamDrums };
enum TDrumParam
{
	DrumKey, DrumLast, DrumChoke,
	DrumWave, DrumPitch, DrumTrack, DrumBend, DrumStrikeRate, DrumRatio, DrumMod, DrumTone, DrumToneRate,
	DrumSource, DrumNoise, DrumNoiseRate, DrumClaps, DrumFilter, DrumCutoff, DrumResonance,
	DrumDrive, DrumVelocity, DrumLevel, DrumPan,
	DrumParams
};
enum { ParamCount = ParamDrums + Drums * DrumParams };

// (false: no modulation for each note: each drum has its own envelopes)
class CToneGenerator : public CTGNotes<CToneGenerator, 64, ParamCount, 16, false, true>
{
public:
	// (a name for each drum's, made of the one row: GetParamName)
	static const char *const KitParamName[ParamDrums];
	static const char *const DrumParamName[DrumParams];
	static const char *GetParamName (unsigned n);
	static const unsigned Channels = 2;

	// (made at twice the rate at least; and only one engine type)
	CToneGenerator (unsigned nMaxNotes, unsigned nSampleRate, unsigned nOversampling = 1,
			unsigned nTG = 0, unsigned nType = 0);

	unsigned Dump (char *pBuffer, unsigned nSize);

	// What the base calls, under the lock
	void OnVoiceParam (unsigned n, float fValue) {}
	void RenderBlock (float *pOut, unsigned nStride, unsigned nFrames);
	void StartNote (unsigned i, bool bIdle);
	void LegatoNote (unsigned i);
	float GetLevel (unsigned i) const;

private:
	static const unsigned Part = 16;	// frames: so often an envelope has a new slope
	struct THit
	{
		uint8_t uchDrum;		// Drums: none has its key
		uint8_t uchKey;			// the key that the kit has for it
		bool bNew;			// not rendered yet
		bool bChoked;			// another takes its place: gone in a moment
		uint8_t nClaps;			// bursts yet to come
		float fToClap;			// frames to the next
		float fTone, fNoise, fStrike;	// its envelopes, 1 to 0
		float fCut;			// what a choke, or a key let go, leaves of it
		float fVelocity;
		float fGain[2];			// as last rendered
		uint32_t nPhase, nMod, nMetal[6];
		float fStep;			// of nPhase, as last rendered: cycles a frame
		float z1, z2;			// the filter's
	};
	unsigned Find (unsigned nKey, uint8_t &rKey) const;
	float Of (unsigned nDrum, unsigned n, float fMin, float fMax) const	{ return Param (ParamDrums + nDrum * DrumParams + n, fMin, fMax); }
	void RenderHit (unsigned i, float *pL, float *pR, unsigned nFrames, float fShared);

	THit m_Hit[MaxVoices];
	uint32_t m_nRandom;
};

}

#endif
