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
#include "params.h"

struct tsf_region;
struct tsf_preset;

namespace sampler
{

class CFont;

// (params.h: of the voice's font only the number comes here, CFont)
class CToneGenerator : public CTGNotes<CToneGenerator, 64, ParamCount, 32, true>
{
public:
	static constexpr const char *const *VoiceParamName = ParamName;
	static constexpr const float *VoiceParamDefault = ParamDefault;
	static const unsigned Channels = 2;
	static const unsigned SampleVoices = 64;	// a TG's, for all its notes

	CToneGenerator (const TTGSetup &rSetup);
	~CToneGenerator (void);

	unsigned Dump (char *pBuffer, unsigned nSize);

	// Core 0: whether any TG has the font, or a note that still sounds has it; and every TG
	// silent, with the kernel's own (Lua starts again)
	static bool IsFontUsed (const CFont *p)	{ return IsFileUsed (p); }
	static void ClearFonts (void)		{ ClearFiles (ParamFontFile); }
	bool HasFile (const void *p, bool bPlayed) const;

	// What the base calls, under the lock
	void OnVoiceParam (unsigned n, float fValue);
	void RenderBlock (float *pOut, unsigned nStride, unsigned nFrames);
	void StartNote (unsigned i, bool bIdle);
	void LegatoNote (unsigned i);
	void ReleaseNote (unsigned i);
	void StopNote (unsigned i);
	void OnClear (void);
	bool IsSounding (void)		{ return m_bSounds; }	// (a voice whose note is gone fades)
	float GetLevel (unsigned i);

private:
	int PlayedKey (unsigned i) const;
	struct TVoice;
	const tsf_preset *Preset (void);
	float Finish (void) const;
	void Trim (tsf_region &rRegion) const;
	void StartVoice (TVoice &rVoice, unsigned i, tsf_region *pRegion, int nKey);
	TVoice *FreeVoice (unsigned i);
	static bool IsOn (const TVoice &rVoice);
	using CTGNotes::IsOn;
	struct TMove { float fPlayed, fPitch, fCutoff, fQ, fGain; };	// a note's, for its voices
	TMove MoveNote (unsigned i, float fShared, unsigned nFrames);
	void FadeVoice (TVoice &rVoice);

	TVoice *m_pVoice;			// SampleVoices of them
	CFont *m_pFont;
	const tsf_preset *m_pPreset = 0;	// of m_pFont: as bank and program say
	bool m_bFind = true;			// they have changed
	float m_fWidthNow = 1;			// as last rendered
	bool m_bSounds = false;			// a voice is on
	uint32_t m_nVoiceAge = 0;

	// Which of an SFZ file's regions a note has: in turn, those that start at the same key together; and by chance
	bool Chosen (const tsf_region &rRegion, unsigned nBack) const;
	uint16_t m_nTurn[128] = { 0 };		// the notes that the regions from that key on had
	uint32_t m_nRandom = 1;
	uint8_t m_uchRandom = 0;		// the last note's, 0 to 254
};

}

#endif
