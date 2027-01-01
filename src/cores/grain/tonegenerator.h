//
// tonegenerator.h (the core grain)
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
// A TG whose notes are clouds of grains: short pieces of a sound (clip.h), each from a place, at a pitch and to a side that the voice's ranges
// leave to chance, each begun at its exact sample. Scripts may ask for single ones as well. What shapes and moves a note is a
// DX7's (dx7notes.h). src/cores/grain/README.md.
//
#ifndef _tonegenerator_h
#define _tonegenerator_h

#include "tgnotes.h"
#include "dx7notes.h"
#include "params.h"

namespace grain
{

class CClip;

// (params.h: of the voice's sound only the number comes here: clip.h)
// One that a script asks for
struct TAsked
{
	unsigned nDelay;		// frames from the next block on
	float fPosition;		// 0 to 1, of the sound
	float fSeconds;			// how long it is
	float fPitch;			// semitones from the sound as it is
	float fLevel, fPan;		// 1 as loud as the sound; -1 left, 1 right
	float fShape;			// -1 to 1, as the voice's
	bool bReverse;
};

class CToneGenerator : public CTGNotes<CToneGenerator, 64, ParamCount, 16, true, true, CDX7Notes>
{
public:
	static constexpr const char *const *VoiceParamName = ParamName;
	static constexpr const float *VoiceParamDefault = ParamDefault;
	static const unsigned Channels = 2;
	static const unsigned MostGrains = 128;		// a TG's; 8 for each note that it may play

	CToneGenerator (const TTGSetup &rSetup);
	~CToneGenerator (void);

	unsigned Dump (char *pBuffer, unsigned nSize);

	// Core 0: whether any TG has the clip, or a grain that still sounds; and every TG silent, with the kernel's own (Lua
	// starts again)
	static bool IsClipUsed (const CClip *p)	{ return IsFileUsed (p); }
	static void ClearClips (void)		{ ClearFiles (ParamSoundFile); }
	bool HasFile (const void *p, bool bPlayed) const;
	// A grain by itself: false if there are as many as there may be
	bool Ask (const TAsked &rAsked);
	unsigned GetGrains (void);

	// The base's, and first the memory for what another TG plays, which is not taken under the lock
	void SetVoiceParam (unsigned n, float fValue)
	{
		if (n == ParamSoundTg) Listen (fValue);
		CTGNotes::SetVoiceParam (n, fValue);
	}
	void LoadVoiceParams (const float *pValues)
	{
		Listen (pValues[ParamSoundTg]);
		CTGNotes::LoadVoiceParams (pValues);
	}

	// What the base calls, under the lock
	void OnVoiceParam (unsigned n, float fValue);
	void RenderBlock (float *pOut, unsigned nStride, unsigned nFrames);
	void StartNote (unsigned i, bool bIdle);
	void OnClear (void);
	void OnPanic (void)			{ m_bPanic = m_nAsked > 0; }
	bool IsSounding (void)			{ return m_nAsked > 0; }
	float GetLevel (unsigned i) const;

private:
	static const unsigned Alone = MaxVoices;	// (whose: no note's)
	struct TGrain
	{
		const CClip *pClip;		// 0: none
		const int16_t *pSide;
		uint8_t nWhose;
		unsigned nWait;			// frames until it begins
		int64_t nAt;			// where in the clip, 2^32 to a sample
		float fStep;			// samples to go for each frame, at the note's pitch as it is the clip's own; below 0: backwards
		unsigned nDone, nFrames;
		float fUp, fDown;		// the window: one over its rising part, and its falling
		float fGain[2];
	};
	struct TCloud				// a note's
	{
		float fNext;			// frames to its next grain
		float fEvery;			// and from one to the next, as last rendered
		float fScan;			// how far it has gone through the sound
		float fGainNow;
	};
	float Root (const float *pParam) const;
	float Chance (void);			// 0 to 1
	TGrain *FreeGrain (void);
	void WriteRing (unsigned nFrames);
	void Want (unsigned nSource);
	void Listen (float fSource)		{ if (fSource >= 1 && CTap::Room ((unsigned) fSource - 1)) CTap::Room (m_nTG); }
	void Cut (TGrain &rGrain, const CClip *pClip, float fPosition, float fFrames, float fStep, float fShape, float fGain, float fPan, float fWidth);
	void StartGrains (unsigned i, const float *pParam, float fPitch, unsigned nFrames);
	void Read (TGrain &rGrain, float fPitch, float *pL, float *pR, unsigned nFrames);

	const CClip *m_pClip;
	CClip *m_pRing = 0;			// the same, if it is another TG's sound, which is written here
	const unsigned m_nTG;
	unsigned m_nSource = 0;			// from 1; 0: none
	uint32_t m_nChunk = 0;			// (tap.h)
	unsigned m_nInChunk = 0;		// frames of it done
	float m_fLow = 0;			// of what is fed back: taken out
	float m_fFed = 0, m_fHeard = 0;		// how much of each was written last
	TGrain m_Grain[MostGrains];
	TCloud m_Cloud[MaxVoices];
	unsigned m_nAsked = 0;			// grains that no note has
	bool m_bPanic = false;			// those are to end
	unsigned m_nLook = 0;			// where the last free one was
	uint32_t m_nRandom;
};

}

#endif
