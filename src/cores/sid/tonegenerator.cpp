//
// tonegenerator.cpp (the core sid)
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
#include "tonegenerator.h"
#include <math.h>
#include <stdio.h>
#include <string.h>

namespace sid
{

static const float ClockHz = 985248;		// a PAL C64's, about
static const float NoteLevel = 0.15f;		// one oscillator's swing (0 dBFS is 1 up and 1 down)
static const float WheelCutoff = 1024;		// what the controllers add to the cutoff, at the most
static const float Silent = 5e-4f;

#define OSC(n)										\
	"osc" n ".wave", "osc" n ".width", "osc" n ".coarse", "osc" n ".fine",		\
	"osc" n ".sync", "osc" n ".ring", "osc" n ".filter",				\
	"osc" n ".attack", "osc" n ".decay", "osc" n ".sustain", "osc" n ".release"

const char *const CToneGenerator::VoiceParamName[ParamCount] =
{
	OSC ("1"), OSC ("2"), OSC ("3"),
	"filter.cutoff", "filter.resonance", "filter.low", "filter.band", "filter.high",
	"coarse", "fine", "velocity",
	"chip",
};

// Each sample is a whole number of the chip's cycles: from 5 on, its clock is within 10% of the C64's, and with
// fewer it would run at another speed. So 4 times 48 kHz is the most
static unsigned Times (unsigned nWanted, unsigned nSampleRate)
{
	unsigned n = 2;
	while (2 * n <= nWanted && ClockHz / (2 * n * nSampleRate) >= 4.5f) n *= 2;
	return n;
}

CToneGenerator::CToneGenerator (unsigned nMaxNotes, unsigned nSampleRate, unsigned nOversampling,
				unsigned nTG, unsigned nType)
:	CTGNotes (nMaxNotes, nSampleRate, Times (nOversampling, nSampleRate))
{
	m_nCycles = (unsigned) (ClockHz / m_fSampleRate + 0.5f);
	if (m_nCycles < 1) m_nCycles = 1;
	for (TChip &rChip : m_Chip)
	{
		rChip.bSettle = true;
		rChip.fGainNow = 0;
	}
	OnClear ();
	float Any[VoiceParams] = { 0 };			// (until Lua gives it a voice)
	Any[OscWave] = 4, Any[OscWidth] = 2048, Any[OscSustain] = 15, Any[OscRelease] = 5;
	Any[ParamCutoff] = 1024, Any[ParamLow] = 1;
	LoadVoiceParams (Any);
}

void CToneGenerator::OnVoiceParam (unsigned n, float fValue)
{
	if (n == ParamChip && m_nModel != Whole (fValue, 1))
	{
		m_nModel = Whole (fValue, 1);
		for (TChip &rChip : m_Chip)
		{
			rChip.Chip.set_chip_model (m_nModel == 0 ? MOS6581 : MOS8580);
			rChip.bSettle = true;
		}
	}
}

void CToneGenerator::Write (TChip &rChip, unsigned nRegister, unsigned nValue)
{
	if (rChip.Register[nRegister] == nValue) return;
	rChip.Register[nRegister] = nValue;
	rChip.Chip.write (nRegister, nValue);
}

void CToneGenerator::Reset (TChip &rChip)
{
	rChip.Chip.reset ();
	memset (rChip.Register, 0, sizeof rChip.Register);
}

void CToneGenerator::StartNote (unsigned i, bool bIdle)
{
	TChip &rChip = m_Chip[i];
	if (bIdle && rChip.bReset) Reset (rChip);
	rChip.bReset = false;
	// the gates off, to go on as it is rendered: from where the envelopes are
	for (unsigned n = 4; n < 21; n += 7) Write (rChip, n, rChip.Register[n] & ~1u);
	rChip.Chip.restart (bIdle);
	if (bIdle)
	{
		rChip.bSettle = true;
		rChip.fGainNow = -1;			// (no ramp)
	}
}

float CToneGenerator::GetLevel (unsigned i)
{
	unsigned nMost = 0;
	for (int n = 0; n < 3; n++)
	{
		const unsigned nLevel = m_Chip[i].Chip.envelope (n);
		if (nLevel > nMost) nMost = nLevel;
	}
	const float fGain = m_Chip[i].fGainNow;
	return nMost / 255.0f * (fGain > 0 ? fGain : 0) / NoteLevel;
}

// Note i's registers for a block, and where its gain goes. fShared: the semitones that all the notes have
float CToneGenerator::MoveNote (unsigned i, unsigned nFrames, float fShared)
{
	TChip &rChip = m_Chip[i];
	TNote &rNote = m_Note[i];
	const float fUnits = 16777216.0f / (m_nCycles * m_fSampleRate);		// the frequency's, a Hz
	const float fMost = 0.45f * 16777216.0f / m_nCycles;

	const float fKey = NotePitch (i, fShared, nFrames);
	const float *p = NoteParams (i);		// (what moves this note alone is in these)
	const float fPitch = fKey + p[ParamCoarse] + p[ParamFine] * 0.01f + Vibrato (i);
	for (unsigned n = 0; n < 3; n++)
	{
		const unsigned o = n * OscParams, r = n * 7;
		const unsigned nWave = Whole (p[o + OscWave], 8);
		float f = p[o + OscWidth];
		f = f < 0 ? 0 : f > 4095 ? 4095 : f;
		Write (rChip, r + 2, (unsigned) f & 0xFF);
		Write (rChip, r + 3, (unsigned) f >> 8);
		Write (rChip, r + 5, Whole (p[o + OscAttack], 15) << 4 | Whole (p[o + OscDecay], 15));
		Write (rChip, r + 6, Whole (p[o + OscSustain], 15) << 4 | Whole (p[o + OscRelease], 15));
		// (no wave: it only synchronizes or rings the next, and its gate stays off)
		Write (rChip, r + 4, nWave << 4 | (Whole (p[o + OscRing], 1) << 2) | (Whole (p[o + OscSync], 1) << 1)
				     | (nWave != 0 && rNote.State == NoteOn ? 1 : 0));
		f = fPitch + p[o + OscCoarse] + p[o + OscFine] * 0.01f;
		f = Hz (f > 200 ? 200 : f > -200 ? f : -200) * fUnits;
		rChip.Chip.frequency (n, (unsigned) (f > fMost ? fMost : f));
	}
	const float fCutoff = p[ParamCutoff] + Sourced (SourceEGBias) * WheelCutoff;
	const unsigned nCutoff = fCutoff <= 0 ? 0 : fCutoff >= 2047 ? 2047 : (unsigned) fCutoff;
	Write (rChip, 21, nCutoff & 7);
	Write (rChip, 22, nCutoff >> 3);
	Write (rChip, 23, Whole (p[ParamResonance], 15) << 4 | Whole (p[OscFilter], 1)
			  | Whole (p[OscParams + OscFilter], 1) << 1 | Whole (p[2 * OscParams + OscFilter], 1) << 2);
	Write (rChip, 24, 15 | Whole (p[ParamLow], 1) << 4 | Whole (p[ParamBand], 1) << 5 | Whole (p[ParamHigh], 1) << 6);
	if (rChip.bSettle) rChip.Chip.settle ();
	rChip.bSettle = false;

	const float fVelocity = rNote.uchVelocity * (1.0f / 127.0f);
	const float fDepth = Whole (p[ParamVelocity], 99) * (1.0f / 99.0f);
	const float fGain = NoteLevel * rNote.fGain * (1 - fDepth * (1 - fVelocity * fVelocity));
	if (rChip.fGainNow < 0) rChip.fGainNow = fGain;
	return fGain;
}

// Adds the notes to pOut, four at a time
void CToneGenerator::RenderBlock (float *pOut, unsigned, unsigned nFrames)
{
	const float fShared = SharedPitch ();
	for (unsigned i = 0; i < MaxVoices;)
	{
		SID *pChip[4];
		unsigned Note[4], n = 0;
		float Gain[4], Now[4], Step[4], Peak[4];
		for (; i < MaxVoices && n < 4; i++)
		{
			if (!IsOn (i)) continue;
			Gain[n] = MoveNote (i, nFrames, fShared);
			Now[n] = m_Chip[i].fGainNow;
			Step[n] = (Gain[n] - Now[n]) / nFrames;
			pChip[n] = &m_Chip[i].Chip;
			Note[n++] = i;
		}
		if (n == 0) return;
		SID::render (pChip, n, pOut, nFrames, m_nCycles, m_fSampleRate, Now, Step, Peak);
		for (unsigned k = 0; k < n; k++)
		{
			TChip &rChip = m_Chip[Note[k]];
			rChip.fGainNow = Gain[k];
			// let go, its envelopes at 0, and its filters quiet
			if (   m_Note[Note[k]].State == NoteReleased && Peak[k] < Silent
			    && (rChip.Chip.envelope (0) | rChip.Chip.envelope (1) | rChip.Chip.envelope (2)) == 0) End (Note[k]);
		}
	}
}

unsigned CToneGenerator::Dump (char *pBuffer, unsigned nSize)
{
	return snprintf (pBuffer, nSize, "sid %u waves %g %g %g cutoff %g", m_nModel == 0 ? 6581 : 8580,
			 m_fParam[OscWave], m_fParam[OscParams + OscWave], m_fParam[2 * OscParams + OscWave], m_fParam[ParamCutoff]);
}

SYNTH_CORE (sid)

}
