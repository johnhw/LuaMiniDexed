//
// tonegenerator.cpp (the core sampler)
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
#include "tsfsynth.h"
#include "font.h"
#include "tonegenerator.h"
#include <math.h>
#include <stdio.h>
#include <string.h>

// A full sample at full velocity, in the middle, on each side: most fonts' chords are below
// full scale. (TinySoundFont's pan gives each side 0.71 there)
static const float NoteLevel = 0.4f * 1.41421356f;
static const float WheelCents = 50;		// the controllers' vibrato at the most, as the format has it
static const float WheelCutoff = 6000;		// and what they add to the cutoff: 5 octaves
static const float MostSeconds = 100;		// an envelope's longest part

const char *const CToneGenerator::VoiceParamName[ParamCount] =
{
	"font.file", "font.bank", "font.program",
	"level", "width", "coarse", "fine", "velocity",
	"filter.cutoff", "filter.resonance",
	"env.attack", "env.decay", "env.release",
	"lfo.rate", "lfo.pitch", "lfo.level", "lfo.cutoff",
};

CToneGenerator *CToneGenerator::s_pTG[MaxTGs];

struct CToneGenerator::TVoice
{
	struct tsf_voice V;		// (its playingPreset: -1 for one that is free)
	CFont *pFont;			// whose region it plays: stays until it ends
	int nNote;			// -1: its note is gone, and it fades
	uint8_t uchKey;			// the key it started at
	uint32_t nAge;
};

CToneGenerator::CToneGenerator (unsigned nMaxNotes, unsigned nSampleRate, unsigned nOversampling,
				unsigned nTG, unsigned nType)
:	CTGNotes (nMaxNotes, nSampleRate),
	m_pVoice (new TVoice[SampleVoices])
{
	memset (m_pVoice, 0, SampleVoices * sizeof *m_pVoice);
	for (unsigned n = 0; n < SampleVoices; n++) m_pVoice[n].V.playingPreset = -1;
	CFont::SetSampleRate (nSampleRate);
	m_pFont = CFont::Get (0);
	if (nTG < MaxTGs) s_pTG[nTG] = this;
	float Any[ParamCount] = { 0 };			// (until Lua gives it a voice)
	Any[ParamWidth] = 100, Any[ParamVelocity] = 99, Any[ParamLFORate] = 5;
	for (unsigned n = 0; n < ParamCount; n++) m_Param[n] = 0;
	LoadVoiceParams (Any);
}

CToneGenerator::~CToneGenerator (void)
{
	for (CToneGenerator *&rpTG : s_pTG) if (rpTG == this) rpTG = 0;
	delete [] m_pVoice;
}

bool CToneGenerator::IsFontUsed (const CFont *pFont)
{
	bool bUsed = false;
	for (CToneGenerator *pTG : s_pTG)
	{
		if (pTG != 0) pTG->Locked ([&]
		{
			if (pTG->m_pFont == pFont) bUsed = true;
			for (unsigned n = 0; n < SampleVoices; n++)
			{
				if (IsOn (pTG->m_pVoice[n]) && pTG->m_pVoice[n].pFont == pFont) bUsed = true;
			}
		});
	}
	return bUsed;
}

void CToneGenerator::ClearFonts (void)
{
	for (CToneGenerator *pTG : s_pTG)
	{
		if (pTG == 0) continue;
		pTG->ClearSound ();
		pTG->SetVoiceParam (ParamFont, 0);
	}
}

void CToneGenerator::OnVoiceParam (unsigned n, float fValue)
{
	m_Param[n] = fValue;
	if (n > ParamProgram) return;
	if (n == ParamFont) m_pFont = CFont::Get ((unsigned) Param (ParamFont, 0, CFont::MaxFonts));
	m_pPreset = 0;				// (the font's last may be given up from now)
	m_bFind = true;
}

// The preset that bank and program say. Not there: of the drums (bank 128) the first, else
// the nearest one below it in bank 0 (a like one, as General MIDI has them), else the font's
// first. 0: it has none
const tsf_preset *CToneGenerator::Preset (void)
{
	if (m_bFind)
	{
		m_bFind = false;
		m_pPreset = 0;
		const tsf *pSynth = m_pFont->GetSynth ();
		if (pSynth != 0 && pSynth->presetNum > 0)
		{
			const int nBank = (int) Param (ParamBank, 0, 65535), nProgram = (int) Param (ParamProgram, 0, 65535);
			int n = tsf_get_presetindex (pSynth, nBank, nProgram);
			if (n < 0 && nBank == 128) n = tsf_get_presetindex (pSynth, nBank, 0);
			for (int k = 0; n < 0 && nBank != 128 && k < pSynth->presetNum; k++)
			{
				const tsf_preset &rNext = pSynth->presets[k + 1];	// (in order)
				if (k + 1 == pSynth->presetNum || rNext.bank > 0 || rNext.preset > nProgram) n = k;
			}
			m_pPreset = &pSynth->presets[n < 0 ? 0 : n];
		}
	}
	return m_pPreset;
}

inline bool CToneGenerator::IsOn (const TVoice &rVoice)	{ return rVoice.V.playingPreset >= 0; }

// Silent in 10 ms, whatever it was at, and no note's from now
void CToneGenerator::FadeVoice (TVoice &rVoice)
{
	if (rVoice.V.ampenv.segment < TSF_SEGMENT_RELEASE || rVoice.V.ampenv.parameters.release > 0)
	{
		tsf_voice_endquick (const_cast<tsf *> (rVoice.pFont->GetSynth ()), &rVoice.V);
	}
	rVoice.nNote = -1;
}

// A voice for note i: a free one; else one that fades or is let go, the quietest; else the
// oldest of the other notes. 0: all are note i's
CToneGenerator::TVoice *CToneGenerator::FreeVoice (unsigned i)
{
	TVoice *pBest = 0;
	float fBest = 0;
	for (unsigned n = 0; n < SampleVoices; n++)
	{
		TVoice &rVoice = m_pVoice[n];
		if (!IsOn (rVoice)) return &rVoice;
		if (rVoice.nNote == (int) i) continue;
		const float fLevel = rVoice.V.ampenv.segment >= TSF_SEGMENT_RELEASE
				     ? rVoice.V.ampenv.level : 2.0f + 1.0f / (1.0f + (m_nVoiceAge - rVoice.nAge));
		if (pBest == 0 || fLevel < fBest) pBest = &rVoice, fBest = fLevel;
	}
	return pBest;
}

// An envelope's time, moved by a parameter of -99 to 99: ten steps are twice as long, or
// half. A time of nothing has a little to grow from
static float Longer (float fSeconds, float fBy)
{
	const float f = exp2f (fBy * 0.1f);
	fSeconds = fSeconds * f + (fBy > 0 ? 0.002f * (f - 1.0f) : 0.0f);
	return fSeconds > MostSeconds ? MostSeconds : fSeconds;
}

void CToneGenerator::StartVoice (TVoice &rVoice, unsigned i, tsf_region *pRegion, int nKey)
{
	tsf *pSynth = const_cast<tsf *> (m_pFont->GetSynth ());
	const short nVelocity = m_Note[i].uchVelocity;
	rVoice.pFont = m_pFont;
	rVoice.nNote = i;
	rVoice.uchKey = m_Note[i].uchKey;
	rVoice.nAge = m_nVoiceAge;
	tsf_voice_start (pSynth, &rVoice.V, pRegion, nKey, 1.0f, nVelocity);
	rVoice.V.playingPreset = 0;

	const float fAttack = Param (ParamAttack, -99, 99), fDecay = Param (ParamDecay, -99, 99),
		    fRelease = Param (ParamRelease, -99, 99);
	if (fAttack != 0 || fDecay != 0 || fRelease != 0)
	{
		struct tsf_envelope Env = pRegion->ampenv;
		Env.attack = Longer (Env.attack, fAttack);
		if (Env.keynumToDecay != 0) Env.decay += fDecay * 120.0f;	// (in timecents still)
		else Env.decay = Longer (Env.decay, fDecay);
		Env.release = Longer (Env.release, fRelease);
		tsf_voice_envelope_setup (&rVoice.V.ampenv, &Env, nKey, nVelocity, TSF_TRUE, pSynth->outSampleRate);
	}
}

void CToneGenerator::StartNote (unsigned i, bool bIdle)
{
	if (!bIdle) StopNote (i);
	const tsf_preset *pPreset = Preset ();
	if (pPreset == 0) return;
	m_nVoiceAge++;
	m_bSounds = true;
	const int nVelocity = m_Note[i].uchVelocity;
	int nKey = m_Note[i].uchKey + (int) lrintf (Param (ParamCoarse, -48, 48));
	nKey = nKey < 0 ? 0 : nKey > 127 ? 127 : nKey;
	for (int r = 0; r < pPreset->regionNum; r++)
	{
		tsf_region &rRegion = pPreset->regions[r];
		if (nKey < rRegion.lokey || nKey > rRegion.hikey || nVelocity < rRegion.lovel || nVelocity > rRegion.hivel) continue;
		if (rRegion.group != 0)			// a hi-hat closes the open one
		{
			for (unsigned n = 0; n < SampleVoices; n++)
			{
				TVoice &rVoice = m_pVoice[n];
				if (IsOn (rVoice) && rVoice.nNote != (int) i && rVoice.V.region->group == rRegion.group) FadeVoice (rVoice);
			}
		}
		TVoice *pVoice = FreeVoice (i);
		if (pVoice == 0) break;
		StartVoice (*pVoice, i, &rRegion, nKey);
	}
}

void CToneGenerator::ReleaseNote (unsigned i)
{
	for (unsigned n = 0; n < SampleVoices; n++)
	{
		TVoice &rVoice = m_pVoice[n];
		if (IsOn (rVoice) && rVoice.nNote == (int) i && rVoice.V.ampenv.segment < TSF_SEGMENT_RELEASE)
		{
			tsf_voice_end (const_cast<tsf *> (rVoice.pFont->GetSynth ()), &rVoice.V);
		}
	}
}

// (10 ms, not a click)
void CToneGenerator::StopNote (unsigned i)
{
	for (unsigned n = 0; n < SampleVoices; n++)
	{
		if (IsOn (m_pVoice[n]) && m_pVoice[n].nNote == (int) i) FadeVoice (m_pVoice[n]);
	}
}

void CToneGenerator::ClearSound (void)
{
	Locked ([&]
	{
		for (unsigned n = 0; n < SampleVoices; n++) m_pVoice[n].V.playingPreset = -1;
		for (unsigned i = 0; i < MaxVoices; i++) End (i);
	});
}

float CToneGenerator::GetLevel (unsigned i)
{
	float fMost = 0;
	for (unsigned n = 0; n < SampleVoices; n++)
	{
		const TVoice &rVoice = m_pVoice[n];
		if (IsOn (rVoice) && rVoice.nNote == (int) i)
		{
			const float f = rVoice.V.ampenv.level * rVoice.V.move.gain / NoteLevel * tsf_decibelsToGain (rVoice.V.noteGainDB);
			fMost = fmaxf (fMost, f);
		}
	}
	return fMost;
}

// What the note, the TG and the voice's parameters add to a voice, for a block. pKeyPitch:
// each note's, with its glide and tuning; fShared: the semitones that all have; fLFO: -1 to 1
void CToneGenerator::MoveVoice (TVoice &rVoice, const float *pKeyPitch, float fShared, float fLFO)
{
	if (rVoice.nNote < 0) return;			// (as it was)
	const TNote &rNote = m_Note[rVoice.nNote];
	struct tsf_voice_move &rMove = rVoice.V.move;
	// (a glide or a tuning as the region's keys are tuned: a drum, not at all)
	const float fKey = (pKeyPitch[rVoice.nNote] - rVoice.uchKey) * rVoice.V.region->pitch_keytrack;
	rMove.pitch = fKey + 100.0f * (rNote.fOffset + fShared);
	rMove.filterFc = 100.0f * (Param (ParamCutoff, -120, 120) + fLFO * Param (ParamLFOCutoff, 0, 120))
			 + Sourced (SourceEGBias) * WheelCutoff;
	rMove.filterQ = 10.0f * Param (ParamResonance, 0, 48);
	const float fVelocity = powf (rNote.uchVelocity * (1.0f / 127.0f), Param (ParamVelocity, 0, 99) * (2.0f / 99.0f));
	const float fTremolo = 1.0f - 0.5f * (1.0f - fLFO) * Param (ParamLFOLevel, 0, 99) * (1.0f / 99.0f);
	rMove.gain = NoteLevel * rNote.fGain * fVelocity * fTremolo * powf (10.0f, Param (ParamLevel, -96, 24) * 0.05f);
}

bool CToneGenerator::Render (float *pBuffer, unsigned nFrames)
{
	m_SpinLock.Acquire ();
	Take ();
	RenderEvents (nFrames, [&] (unsigned nPos, unsigned nCount)
	{
		for (unsigned nEnd = nPos + nCount; nPos < nEnd; nPos += BlockFrames)
		{
			const unsigned n = nEnd - nPos < BlockFrames ? nEnd - nPos : BlockFrames;
			float *pLeft = pBuffer + nPos, *pRight = pLeft + nFrames;
			m_fLFO += Param (ParamLFORate, 0, 100) * n / m_fSampleRate;
			m_fLFO -= floorf (m_fLFO);
			if (!m_bSounds)
			{
				for (unsigned i = 0; i < MaxVoices; i++) if (IsOn (i)) End (i);	// (no region had its key)
				memset (pLeft, 0, n * sizeof *pLeft);
				memset (pRight, 0, n * sizeof *pRight);
				continue;
			}
			const float fLFO = 4 * fabsf (m_fLFO - 0.5f) - 1;
			const float fShared =   SharedPitch () + Param (ParamFine, -100, 100) * 0.01f
					      + fLFO * 0.01f * (Param (ParamLFOPitch, 0, 2400) + Sourced (SourcePitch) * WheelCents);
			float KeyPitch[MaxVoices];
			bool Has[MaxVoices] = { false };
			for (unsigned i = 0; i < MaxVoices; i++) if (IsOn (i)) KeyPitch[i] = NotePitch (i, -m_Note[i].fOffset, n);

			float Work[2 * BlockFrames] = { 0 };
			m_bSounds = false;
			for (unsigned k = 0; k < SampleVoices; k++)
			{
				TVoice &rVoice = m_pVoice[k];
				if (!IsOn (rVoice)) continue;
				MoveVoice (rVoice, KeyPitch, fShared, fLFO);
				tsf_voice_render (const_cast<tsf *> (rVoice.pFont->GetSynth ()), &rVoice.V, Work, n);
				if (!IsOn (rVoice)) continue;
				m_bSounds = true;
				if (rVoice.nNote >= 0) Has[rVoice.nNote] = true;
			}
			for (unsigned i = 0; i < MaxVoices; i++) if (IsOn (i) && !Has[i]) End (i);

			// The width: the sides' difference
			const float fTo = Param (ParamWidth, 0, 200) * 0.01f, fStep = (fTo - m_fWidthNow) / n;
			for (unsigned k = 0; k < n; k++)
			{
				const float fMid = 0.5f * (Work[k] + Work[n + k]);
				const float fSide = 0.5f * (Work[k] - Work[n + k]) * (m_fWidthNow += fStep);
				pLeft[k] = fMid + fSide;
				pRight[k] = fMid - fSide;
			}
			m_fWidthNow = fTo;
		}
	});
	m_SpinLock.Release ();
	ApplyGain (pBuffer, nFrames);
	return false;
}

unsigned CToneGenerator::Dump (char *pBuffer, unsigned nSize)
{
	unsigned nPreset = 0, nFont = 0;
	char Name[20] = "none";
	Locked ([&]
	{
		const tsf_preset *p = Preset ();
		if (p != 0) memcpy (Name, p->presetName, sizeof Name), nPreset = p->bank * 1000 + p->preset;
		nFont = (unsigned) Param (ParamFont, 0, CFont::MaxFonts);
	});
	for (char &rc : Name) if (rc != 0 && (rc <= ' ' || rc > '~')) rc = '_';
	return snprintf (pBuffer, nSize, "sampler font %u preset %u %s", nFont, nPreset, Name);
}
