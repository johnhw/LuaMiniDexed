//
// tonegenerator.h (the core sampler)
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
// A TG that plays a preset of a soundfont, in stereo, with TinySoundFont's voices: a note
// takes one for each region of the preset that its key and velocity are in (a stereo piano:
// two). What is not the font's is added to it: tuning, a filter, envelopes made longer or
// shorter, an LFO, the velocity's depth. src/cores/sampler/README.md.
//
#ifndef _tonegenerator_h
#define _tonegenerator_h

#include "tgnotes.h"

class CFont;
struct tsf_region;
struct tsf_preset;

// The voice, in the order of VoiceParamName
enum TSamplerParam
{
	ParamFont, ParamBank, ParamProgram,		// (the font's number: CFont)
	ParamLevel, ParamWidth, ParamCoarse, ParamFine, ParamVelocity,
	ParamCutoff, ParamResonance,
	ParamAttack, ParamDecay, ParamRelease,
	ParamLFORate, ParamLFOPitch, ParamLFOLevel, ParamLFOCutoff,
	ParamCount
};

class CToneGenerator : public CTGNotes<CToneGenerator, 64, ParamCount, 32>
{
public:
	static const char *const VoiceParamName[ParamCount];
	static const unsigned Channels = 2;
	static const unsigned SampleVoices = 64;	// a TG's, for all its notes

	// (oversampling and the engine's type do nothing here)
	CToneGenerator (unsigned nMaxNotes, unsigned nSampleRate, unsigned nOversampling = 1,
			unsigned nTG = 0, unsigned nType = 0);
	~CToneGenerator (void);

	bool Render (float *pBuffer, unsigned nFrames);
	void ClearSound (void);
	unsigned Dump (char *pBuffer, unsigned nSize);

	// Core 0: whether any TG has the font, or a note that still sounds has it; and every TG
	// silent, with the kernel's own (Lua starts again)
	static bool IsFontUsed (const CFont *pFont);
	static void ClearFonts (void);

private:
	friend CTGBase<CToneGenerator, 64, ParamCount>;
	friend CTGNotes<CToneGenerator, 64, ParamCount, 32>;
	void OnVoiceParam (unsigned n, float fValue);
	void StartNote (unsigned i, bool bIdle);
	void ReleaseNote (unsigned i);
	void StopNote (unsigned i);
	float GetLevel (unsigned i);

	struct TVoice;
	const tsf_preset *Preset (void);
	void StartVoice (TVoice &rVoice, unsigned i, tsf_region *pRegion, int nKey);
	TVoice *FreeVoice (unsigned i);
	static bool IsOn (const TVoice &rVoice);
	using CTGNotes::IsOn;
	void MoveVoice (TVoice &rVoice, const float *pKeyPitch, float fShared, float fLFO);
	void FadeVoice (TVoice &rVoice);
	float Param (unsigned n, float fMin, float fMax) const
	{
		const float f = m_Param[n];
		return f < fMin ? fMin : f > fMax ? fMax : f;
	}

	TVoice *m_pVoice;			// SampleVoices of them
	float m_Param[ParamCount];		// (as they came: each is limited as it is used)
	CFont *m_pFont;
	const tsf_preset *m_pPreset = 0;	// of m_pFont: as bank and program say
	bool m_bFind = true;			// they have changed
	float m_fLFO = 0;			// its phase, 0 to 1
	float m_fWidthNow = 1;			// as last rendered
	bool m_bSounds = false;			// a voice is on
	uint32_t m_nVoiceAge = 0;

	static const unsigned MaxTGs = 32;
	static CToneGenerator *s_pTG[MaxTGs];
};

#endif
