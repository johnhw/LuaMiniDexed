//
// tonegenerator.h (the core square)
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
// A TG that plays a pulse wave with one envelope a note: the least that is a whole
// synth core (cores/README.md), and nothing of the DX7's. It is there to show that
// the seam holds, and to start another core from.
//
#ifndef _tonegenerator_h
#define _tonegenerator_h

#include <arm_math.h>
#include "tgbase.h"

// The voice: one set of numbers for all the TG's notes, in the order of VoiceParamName
enum TSquareParam { ParamAttack, ParamDecay, ParamSustain, ParamRelease, ParamWidth, ParamCount };

class CToneGenerator : public CTGBase<CToneGenerator, 64, ParamCount>
{
public:
	static const char *const VoiceParamName[ParamCount];
#ifndef SQUARE_VOICES
#define SQUARE_VOICES	64			// (the tests build it with 3, and 1)
#endif
	static const unsigned MaxVoices = SQUARE_VOICES;

	// (no oversampling: the edges are smoothed; and only one engine type)
	CToneGenerator (unsigned nMaxNotes, unsigned nSampleRate, unsigned nOversampling = 1,
			unsigned nTG = 0, unsigned nType = 0);

	// What the TG is set to
	void SetGain (float fGain)		{ m_fGain = fGain; }
	void ApplyParam (unsigned nParam, const float *pApplied);
	void SetVoices (uint8_t nVoices);
	void SetResponse (unsigned nSource, const uint8_t *pTable);
	void SetNoteGain (uint8_t uchKey, float fGain);
	void SetNotePitch (uint8_t uchKey, float fSemitones);
	void SetTuning (const int32_t *pLogFreq)	{ m_pTuning = pLogFreq; }

	// What its notes are doing
	unsigned GetVoiceCount (unsigned &rDown, unsigned &rPedals);
	bool GetVoiceInfo (unsigned nVoice, int &rNote, bool &rDown, bool &rSustained,
			   bool &rSounding, float &rLevel, float &rGain, float &rPitch);
	void GetNotes (uint8_t *pState, uint8_t *pLevel);
	unsigned GetModulation (void) const;
	unsigned Dump (char *pBuffer, unsigned nSize);

	// A chunk: whole, so nothing is left to finish
	bool Render (float32_t *pBuffer, unsigned nFrames);

private:
	friend CTGEvents<CToneGenerator, 64>;
	friend CTGBase<CToneGenerator, 64, ParamCount>;
	void OnVoiceParam (unsigned n, float fValue);
	void OnKeyDown (uint8_t uchKey, uint8_t uchVelocity);
	void OnKeyUp (uint8_t uchKey);
	void OnControl (uint8_t uchControl, uint8_t uchValue);

	struct TNote
	{
		uint8_t uchKey;
		bool bDown;			// its key is down
		bool bSostenuto;		// held by that pedal
		enum TStage : uint8_t { Off, Attack, Decay, Release } Stage;
		uint32_t nAge;
		uint32_t nPhase;
		float fEnv, fVelocity;
		float fGain, fGainNow;		// its own (SetNoteGain), and as last rendered
		float fPitch, fOffset;		// semitones: as it glides, and its own offset
	};

	bool IsHeld (const TNote &rNote) const
	{
		return    rNote.Stage != TNote::Off && !rNote.bDown && rNote.Stage != TNote::Release;
	}
	static float Level (const TNote &rNote);	// log2: 1 is 6 dB, 0 silent
	void Start (TNote &rNote, uint8_t uchKey, uint8_t uchVelocity, bool bLegato);
	void LetGo (void);			// the notes no key and no pedal holds
	void RenderNote (TNote &rNote, float32_t *pBuffer, unsigned nFrames, float fBend);
	float KeyPitch (uint8_t uchKey) const;	// semitones from MIDI note 0, as tuned
	void UpdateEnvelope (void);

	const float m_fSampleRate;
	TNote m_Note[MaxVoices];
	unsigned m_nVoices;
	uint32_t m_nAge = 0;

	float m_Voice[ParamCount];
	float m_fAttack, m_fDecay, m_fSustain, m_fRelease;	// (steps and factors a frame)

	volatile float m_fGain = 1.0f;
	float m_fGainNow = 0;			// as last rendered
	const int32_t *m_pTuning = 0;
	float m_fDetune = 0, m_fBend = 0;	// semitones; the wheel -1..1
	float m_fBendRange = 2, m_fBendStep = 0;
	bool m_bMono = false, m_bGlideAlways = false, m_bGlideOn = true;
	float m_fGlideTime = 0;			// 0..99
	float m_fLastPitch = -1;		// the last note's, to glide from

	bool m_bPedal[3] = { false, false, false };	// sustain, sostenuto, hold
	uint8_t m_uchHeld[128];			// mono: the keys down, the last last
	unsigned m_nHeld = 0;
	uint8_t m_uchKeyVelocity[128];

	// the wheel, foot, breath, pressure: 0..127, their responses, and how much
	// each gives vibrato (0..1)
	uint8_t m_uchSource[4] = { 0, 0, 0, 0 };
	const uint8_t *m_pResponse[4] = { 0, 0, 0, 0 };
	float m_fVibrato[4] = { 0, 0, 0, 0 };
	uint32_t m_nLFO = 0;
};

#endif
