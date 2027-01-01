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

namespace sampler
{

// A full sample at full velocity, in the middle, on each side: most fonts' chords are below
// full scale. (TinySoundFont's pan gives each side 0.71 there)
static const float NoteLevel = 0.4f * 1.41421356f;
static const float WheelCutoff = 6000;		// what the controllers add to the cutoff at the most: 5 octaves
static const float MostSeconds = 100;		// an envelope's longest part

struct CToneGenerator::TVoice
{
	struct tsf_voice V;		// (its playingPreset: -1 for one that is free)
	tsf_region *pRegion;		// the font's that it plays
	tsf_region Trimmed;		// and V's, if the voice plays a part of it
	CFont *pFont;			// whose region it plays: stays until it ends
	int nNote;			// -1: its note is gone, and it fades
	uint8_t uchKey;			// the key it started at
	uint32_t nAge;
	float fVelocity;		// what its region makes of its note's velocity: a factor
};

CToneGenerator::CToneGenerator (const TTGSetup &rSetup)
:	CTGNotes (rSetup.nMaxNotes, rSetup.nSampleRate, rSetup.nOversampling),
	m_pVoice (new TVoice[SampleVoices])
{
	memset (m_pVoice, 0, SampleVoices * sizeof *m_pVoice);
	for (unsigned n = 0; n < SampleVoices; n++) m_pVoice[n].V.playingPreset = -1;
	CFont::SetSampleRate ((unsigned) m_fSampleRate);
	m_pFont = CFont::Get (0);
	float Any[VoiceParams] = { 0 };			// (until Lua gives it a voice)
	Any[ParamWidth] = Any[ParamSampleFinish] = 100, Any[ParamVelocity] = 99;
	LoadVoiceParams (Any);
}

CToneGenerator::~CToneGenerator (void)
{
	delete [] m_pVoice;
}

bool CToneGenerator::IsFontUsed (const CFont *pFont)
{
	bool bUsed = false;
	ForEach ([&] (CToneGenerator &rTG)
	{
		rTG.Locked ([&]
		{
			if (rTG.m_pFont == pFont) bUsed = true;
			for (unsigned n = 0; n < SampleVoices; n++)
			{
				if (rTG.IsPlayed () && IsOn (rTG.m_pVoice[n]) && rTG.m_pVoice[n].pFont == pFont) bUsed = true;
			}
		});
	});
	return bUsed;
}

void CToneGenerator::ClearFonts (void)
{
	ForEach ([] (CToneGenerator &rTG)
	{
		rTG.SetVoiceParam (ParamFontFile, 0);	// (first: a key that comes between has none that is to go)
		rTG.ClearSound ();
	});
}

void CToneGenerator::OnVoiceParam (unsigned n, float fValue)
{
	if (n > ParamFontProgram) return;
	if (n == ParamFontFile) m_pFont = CFont::Get ((unsigned) Param (ParamFontFile, 0, CFont::MaxFonts));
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
			const int nBank = (int) Param (ParamFontBank, 0, 65535), nProgram = (int) Param (ParamFontProgram, 0, 65535);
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

// Where a sample ends, in per cent. (0: nobody has said, and it is whole)
float CToneGenerator::Finish (void) const
{
	const float f = Param (ParamSampleFinish, 0, 100);
	return f == 0 ? 100 : f < 1 ? 1 : f;
}

// A region as the voice's Sample has it: from where to where of its sample, and whether that goes round
void CToneGenerator::Trim (tsf_region &rRegion) const
{
	const unsigned nFrom = rRegion.offset, nFrames = rRegion.end > nFrom ? rRegion.end - nFrom : 0, Least = 8;
	const unsigned nLoop = (unsigned) Param (ParamSampleLoop, 0, 2);		// (as the file, on, off)
	if (nFrames <= Least) return;
	const unsigned nStart = (unsigned) (Param (ParamSampleStart, 0, 99) * 0.01 * nFrames);
	const unsigned nEnd = (unsigned) (Finish () * 0.01 * nFrames);
	rRegion.offset = nFrom + (nStart < nFrames - Least ? nStart : nFrames - Least);
	rRegion.end = nFrom + nEnd > rRegion.offset + Least ? nFrom + nEnd : rRegion.offset + Least;
	if (nLoop == 1)
	{
		rRegion.loop_mode = TSF_LOOPMODE_CONTINUOUS;
		rRegion.loop_start = rRegion.offset;
		rRegion.loop_end = rRegion.end - 1;
	}
	// The file's loop, if all of it is still there. (loop_end is the last that it plays, end is past it; but a loop to
	// the file's very end may say end itself)
	else if (nLoop == 2 || rRegion.loop_start < rRegion.offset
		 || rRegion.loop_end > (nEnd < nFrames ? rRegion.end - 1 : rRegion.end)) rRegion.loop_mode = TSF_LOOPMODE_NONE;
}

// How loud a note of that velocity is, by the voice's Velocity
static float VelocityGain (unsigned nVelocity, float fVelocity)
{
	return powf (nVelocity * (1.0f / 127.0f), (fVelocity < 0 ? 0 : fVelocity > 99 ? 99 : fVelocity) * (2.0f / 99.0f));
}

void CToneGenerator::StartVoice (TVoice &rVoice, unsigned i, tsf_region *pRegion, int nKey)
{
	tsf *pSynth = const_cast<tsf *> (m_pFont->GetSynth ());
	const short nVelocity = m_Note[i].uchVelocity;
	rVoice.pFont = m_pFont;
	rVoice.nNote = i;
	rVoice.uchKey = m_Note[i].uchKey;
	rVoice.nAge = m_nVoiceAge;
	rVoice.pRegion = pRegion;
	if (Param (ParamSampleStart, 0, 99) > 0 || Finish () < 100 || Param (ParamSampleLoop, 0, 2) >= 1)
	{
		rVoice.Trimmed = *pRegion;
		Trim (rVoice.Trimmed);
		pRegion = &rVoice.Trimmed;
	}
	tsf_voice_start (pSynth, &rVoice.V, pRegion, nKey, 1.0f, nVelocity);
	rVoice.fVelocity = 1;
	if (pRegion->velocity_less > 0)
	{
		const float fLess = pRegion->velocity_less * 0.01f, fNote = VelocityGain (nVelocity, NoteParams (i)[ParamVelocity]);
		rVoice.fVelocity = (fLess + (1 - fLess) * fNote) / fNote;
	}
	rVoice.V.playingPreset = 0;

	const float fAttack = Param (ParamEnvAttack, -99, 99), fDecay = Param (ParamEnvDecay, -99, 99),
		    fRelease = Param (ParamEnvRelease, -99, 99);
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

// The font's key for note i, and whether a region has it
int CToneGenerator::PlayedKey (unsigned i) const
{
	const int nKey = m_Note[i].uchKey + (int) lrintf (Param (ParamCoarse, -48, 48));
	return nKey < 0 ? 0 : nKey > 127 ? 127 : nKey;
}
static bool Plays (const tsf_region &r, int nKey, int nVelocity)
{
	return nKey >= r.lokey && nKey <= r.hikey && nVelocity >= r.lovel && nVelocity <= r.hivel;
}

// nBack: 1, which it was for the last note
inline bool CToneGenerator::Chosen (const tsf_region &r, unsigned nBack) const
{
	if (r.seq_length > 1 && (uint16_t) (m_nTurn[r.lokey & 127] - nBack) % r.seq_length + 1u != r.seq_position) return false;
	return r.random_hi == 0 || (m_uchRandom >= r.random_lo && m_uchRandom < r.random_hi);
}

void CToneGenerator::StartNote (unsigned i, bool bIdle)
{
	if (!bIdle) StopNote (i);
	const tsf_preset *pPreset = Preset ();
	if (pPreset == 0) return;
	m_nVoiceAge++;
	m_bSounds = true;
	const int nKey = PlayedKey (i);
	m_nRandom = m_nRandom * 1664525 + 1013904223;
	m_uchRandom = (m_nRandom >> 16) % 255;
	uint64_t ulTurns[2] = { 0, 0 };			// whose turn goes on after this note: a bit a key
	for (int r = 0; r < pPreset->regionNum; r++)
	{
		tsf_region &rRegion = pPreset->regions[r];
		if (!Plays (rRegion, nKey, m_Note[i].uchVelocity)) continue;
		if (rRegion.seq_length > 1) ulTurns[(rRegion.lokey & 127) / 64] |= 1ull << rRegion.lokey % 64;
		if (!Chosen (rRegion, 0)) continue;
		if (rRegion.group != 0)			// a hi-hat closes the open one
		{
			for (unsigned n = 0; n < SampleVoices; n++)
			{
				TVoice &rVoice = m_pVoice[n];
				if (IsOn (rVoice) && rVoice.nNote != (int) i && rVoice.V.region->off_by == rRegion.group) FadeVoice (rVoice);
			}
		}
		TVoice *pVoice = FreeVoice (i);
		if (pVoice == 0) break;
		StartVoice (*pVoice, i, &rRegion, nKey);
	}
	for (unsigned k = 0; k < 128; k++) if (ulTurns[k / 64] >> k % 64 & 1) m_nTurn[k]++;
}

// Mono, from key to key: the samples that sound go on at the new pitch if they are the new key's too. If it has
// others (the font's next zone, another drum), those start, and the glide goes on in them
void CToneGenerator::LegatoNote (unsigned i)
{
	const tsf_preset *pPreset = Preset ();
	if (pPreset == 0) return;
	unsigned nSounding = 0, nSame = 0, nWanted = 0;
	for (unsigned n = 0; n < SampleVoices; n++) nSounding += IsOn (m_pVoice[n]) && m_pVoice[n].nNote == (int) i;
	const int nKey = PlayedKey (i);
	for (int r = 0; r < pPreset->regionNum; r++)
	{
		const tsf_region &rRegion = pPreset->regions[r];
		if (!Plays (rRegion, nKey, m_Note[i].uchVelocity) || !Chosen (rRegion, 1)) continue;
		nWanted++;
		for (unsigned n = 0; n < SampleVoices; n++)
		{
			const TVoice &rVoice = m_pVoice[n];
			nSame += IsOn (rVoice) && rVoice.nNote == (int) i && rVoice.pRegion == &rRegion;
		}
	}
	if (nSame != nWanted || nSame != nSounding) StartNote (i, false);
}

void CToneGenerator::ReleaseNote (unsigned i)
{
	const bool bToEnd = Param (ParamSampleOneShot, 0, 1) >= 0.5f;
	for (unsigned n = 0; n < SampleVoices; n++)
	{
		TVoice &rVoice = m_pVoice[n];
		if (IsOn (rVoice) && rVoice.nNote == (int) i && rVoice.V.ampenv.segment < TSF_SEGMENT_RELEASE)
		{
			if (bToEnd && rVoice.V.loopStart >= rVoice.V.loopEnd) continue;	// (one that goes round has no end)
			tsf_voice_end (const_cast<tsf *> (rVoice.pFont->GetSynth ()), &rVoice.V);
		}
	}
}

// Another takes its place: 10 ms, not a click. (One given up goes to its gain of 0 in its last block)
void CToneGenerator::StopNote (unsigned i)
{
	if (m_Note[i].State == NoteEnding) return;
	for (unsigned n = 0; n < SampleVoices; n++)
	{
		if (IsOn (m_pVoice[n]) && m_pVoice[n].nNote == (int) i) FadeVoice (m_pVoice[n]);
	}
}

void CToneGenerator::OnClear (void)
{
	for (unsigned n = 0; n < SampleVoices; n++) m_pVoice[n].V.playingPreset = -1;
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

// What note i, the TG and the voice's parameters add to its voices, for a block. fShared: the
// semitones that all notes have
CToneGenerator::TMove CToneGenerator::MoveNote (unsigned i, float fShared, unsigned nFrames)
{
	const TNote &rNote = m_Note[i];
	const float fPlayed = NotePitch (i, -rNote.fOffset, nFrames);		// (its glide and its tuning)
	const float *p = NoteParams (i);		// (what moves this note alone is in these)
	const float fPitch =   100.0f * (rNote.fOffset + fShared) + Limit (p[ParamFine], -2400, 2400) + 100.0f * Vibrato (i);
	const float fCutoff = 100.0f * Limit (p[ParamFilterCutoff], -240, 240) + Sourced (SourceEGBias) * WheelCutoff;
	const float fQ = 10.0f * Limit (p[ParamFilterResonance], 0, 48);
	const float fVelocity = VelocityGain (rNote.uchVelocity, p[ParamVelocity]);
	const float fGain = NoteLevel * rNote.fGain * fVelocity * powf (10.0f, Limit (p[ParamLevel], -96, 24) * 0.05f);
	return { fPlayed, fPitch, fCutoff, fQ, fGain };
}

void CToneGenerator::RenderBlock (float *pOut, unsigned nStride, unsigned n)
{
	if (!m_bSounds)
	{
		for (unsigned i = 0; i < MaxVoices; i++) if (IsOn (i)) End (i);	// (no region had its key)
		return;
	}
	const float fShared = SharedPitch ();
	bool Has[MaxVoices] = { false };
	TMove Move[MaxVoices];
	for (unsigned i = 0; i < MaxVoices; i++) if (IsOn (i)) Move[i] = MoveNote (i, fShared, n);

	float Work[2 * MaxFrames];
	memset (Work, 0, 2 * n * sizeof *Work);
	m_bSounds = false;
	for (unsigned k = 0; k < SampleVoices;)		// (four at a time take less than one after another)
	{
		TVoice *pVoice[4];
		tsf *pSynth[4];
		struct tsf_voice *pV[4];
		unsigned nVoices = 0;
		for (; k < SampleVoices && nVoices < 4; k++)
		{
			TVoice &rVoice = m_pVoice[k];
			if (!IsOn (rVoice)) continue;
			if (rVoice.nNote >= 0)			// (else as it was)
			{
				// (a glide or a tuning as the region's keys are tuned: a drum, not at all)
				const TMove &r = Move[rVoice.nNote];
				rVoice.V.move.pitch = (r.fPlayed - rVoice.uchKey) * rVoice.V.region->pitch_keytrack + r.fPitch;
				rVoice.V.move.filterFc = r.fCutoff;
				rVoice.V.move.filterQ = r.fQ;
				rVoice.V.move.gain = r.fGain * rVoice.fVelocity;
			}
			pVoice[nVoices] = &rVoice;
			pSynth[nVoices] = const_cast<tsf *> (rVoice.pFont->GetSynth ());
			pV[nVoices++] = &rVoice.V;
		}
		if (nVoices == 0) break;
		tsf_voices_render (pSynth, pV, nVoices, Work, n);
		for (unsigned i = 0; i < nVoices; i++)
		{
			TVoice &rVoice = *pVoice[i];
			if (rVoice.nNote >= 0 && m_Note[rVoice.nNote].State == NoteEnding) rVoice.V.playingPreset = -1;
			if (!IsOn (rVoice)) continue;
			m_bSounds = true;
			if (rVoice.nNote >= 0) Has[rVoice.nNote] = true;
		}
	}
	for (unsigned i = 0; i < MaxVoices; i++) if (IsOn (i) && !Has[i]) End (i);

	// The width: the sides' difference
	const float fTo = Param (ParamWidth, 0, 200) * 0.01f, fStep = (fTo - m_fWidthNow) / n;
	float fWidth[MaxFrames], f = m_fWidthNow;
	if (fStep == 0) for (unsigned k = 0; k < n; k++) fWidth[k] = f;		// (nearly always)
	else for (unsigned k = 0; k < n; k++) fWidth[k] = f += fStep;
	const float *pRight = Work + n;
	float *__restrict pLeftOut = pOut, *__restrict pRightOut = pOut + nStride;
	for (unsigned k = 0; k < n; k++)
	{
		const float fMid = 0.5f * (Work[k] + pRight[k]);
		const float fSide = 0.5f * (Work[k] - pRight[k]) * fWidth[k];
		pLeftOut[k] = fMid + fSide;
		pRightOut[k] = fMid - fSide;
	}
	m_fWidthNow = fTo;
}

unsigned CToneGenerator::Dump (char *pBuffer, unsigned nSize)
{
	unsigned nPreset = 0, nFont = 0;
	char Name[20] = "none";
	Locked ([&]
	{
		const tsf_preset *p = Preset ();
		if (p != 0) memcpy (Name, p->presetName, sizeof Name), nPreset = p->bank * 1000 + p->preset;
		nFont = (unsigned) Param (ParamFontFile, 0, CFont::MaxFonts);
	});
	for (char &rc : Name) if (rc != 0 && (rc <= ' ' || rc > '~')) rc = '_';
	return snprintf (pBuffer, nSize, "sampler font %u preset %u %s", nFont, nPreset, Name);
}

SYNTH_CORE (sampler)

}
