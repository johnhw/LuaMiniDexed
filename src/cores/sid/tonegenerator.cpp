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

static const float ClockHz = 985248;		// a PAL C64's, about
static const float NoteLevel = 0.24f;		// one oscillator's swing (0 dBFS is 1 up and 1 down)
static const float WheelSemitones = 0.5f;	// the controllers' vibrato, at the most
static const float WheelCutoff = 1024;		// and what they add to the cutoff
static const float Silent = 5e-4f;

#define OSC(n)										\
	"osc" n ".wave", "osc" n ".width", "osc" n ".coarse", "osc" n ".fine",		\
	"osc" n ".sync", "osc" n ".ring", "osc" n ".filter",				\
	"osc" n ".attack", "osc" n ".decay", "osc" n ".sustain", "osc" n ".release"

const char *const CToneGenerator::VoiceParamName[ParamCount] =
{
	OSC ("1"), OSC ("2"), OSC ("3"),
	"filter.cutoff", "filter.resonance", "filter.low", "filter.band", "filter.high",
	"filter.sweep", "filter.time",
	"lfo.rate", "lfo.pitch", "lfo.width", "lfo.cutoff",
	"velocity",
	"chip",
};

CToneGenerator::CToneGenerator (unsigned nMaxNotes, unsigned nSampleRate, unsigned nOversampling,
				unsigned nTG, unsigned nType)
:	CTGNotes (nMaxNotes, nSampleRate)
{
	// (a whole number of cycles a sample: the clock is within 7% of the C64's)
	m_nCycles = (unsigned) (ClockHz / (2 * nSampleRate) + 0.5f);
	if (m_nCycles < 1) m_nCycles = 1;
	for (TChip &rChip : m_Chip)
	{
		rChip.bSettle = true;
		rChip.fSweep = rChip.fGainNow = 0;
	}
	ClearSound ();
	float Any[ParamCount] = { 0 };			// (until Lua gives it a voice)
	Any[OscWave] = 4, Any[OscWidth] = 2048, Any[OscSustain] = 15, Any[OscRelease] = 5;
	Any[ParamCutoff] = 1024, Any[ParamLow] = 1;
	for (unsigned n = 0; n < ParamCount; n++) m_Param[n] = 0;
	LoadVoiceParams (Any);
}

void CToneGenerator::OnVoiceParam (unsigned n, float fValue)
{
	m_Param[n] = fValue;
	if (n == ParamChip && m_nModel != Value (ParamChip, 1))
	{
		m_nModel = Value (ParamChip, 1);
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

void CToneGenerator::StartNote (unsigned i, bool bIdle)
{
	TChip &rChip = m_Chip[i];
	// the gates off, to go on as it is rendered: from where the envelopes are
	for (unsigned n = 4; n < 21; n += 7) Write (rChip, n, rChip.Register[n] & ~1u);
	rChip.Chip.restart (bIdle);
	rChip.fSweep = 1;
	if (bIdle)
	{
		rChip.bSettle = true;
		rChip.fGainNow = -1;			// (no ramp)
	}
}

void CToneGenerator::StopNote (unsigned i)
{
	m_Chip[i].Chip.reset ();
	memset (m_Chip[i].Register, 0, sizeof m_Chip[i].Register);
}

void CToneGenerator::ClearSound (void)
{
	Locked ([&]
	{
		for (unsigned i = 0; i < MaxVoices; i++) StopNote (i), End (i);
		m_Down.Clear ();
	});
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

// Adds note i to pWork, nFrames of twice the rate. fShared: the semitones that all the
// notes have; fLFO: -1 to 1; fSweep: the factor of a block's sweep
void CToneGenerator::RenderNote (unsigned i, float *pWork, unsigned nFrames, float fShared, float fLFO, float fSweep)
{
	TChip &rChip = m_Chip[i];
	TNote &rNote = m_Note[i];
	const float fRate = 2 * m_fSampleRate;
	const float fUnits = 16777216.0f / (m_nCycles * fRate);		// the frequency's, a Hz
	const float fMost = 0.45f * 16777216.0f / m_nCycles;

	const float fPitch = NotePitch (i, fShared, nFrames / 2);
	float fWidth = fLFO * m_Param[ParamLFOWidth];
	for (unsigned n = 0; n < 3; n++)
	{
		const unsigned o = n * OscParams, r = n * 7;
		const unsigned nWave = Value (o + OscWave, 8);
		float f = m_Param[o + OscWidth] + fWidth;
		f = f < 0 ? 0 : f > 4095 ? 4095 : f;
		Write (rChip, r + 2, (unsigned) f & 0xFF);
		Write (rChip, r + 3, (unsigned) f >> 8);
		Write (rChip, r + 5, Value (o + OscAttack, 15) << 4 | Value (o + OscDecay, 15));
		Write (rChip, r + 6, Value (o + OscSustain, 15) << 4 | Value (o + OscRelease, 15));
		// (no wave: it only synchronizes or rings the next, and its gate stays off)
		Write (rChip, r + 4, nWave << 4 | (Value (o + OscRing, 1) << 2) | (Value (o + OscSync, 1) << 1)
				     | (nWave != 0 && rNote.State == NoteOn ? 1 : 0));
		f = fPitch + m_Param[o + OscCoarse] + m_Param[o + OscFine] * 0.01f;
		f = Hz (f > 200 ? 200 : f) * fUnits;
		rChip.Chip.frequency (n, (unsigned) (f > fMost ? fMost : f));
	}
	float fCutoff =   m_Param[ParamCutoff] + rChip.fSweep * m_Param[ParamSweep]
			+ fLFO * m_Param[ParamLFOCutoff] + Sourced (SourceEGBias) * WheelCutoff;
	rChip.fSweep *= fSweep;
	const unsigned nCutoff = fCutoff <= 0 ? 0 : fCutoff >= 2047 ? 2047 : (unsigned) fCutoff;
	Write (rChip, 21, nCutoff & 7);
	Write (rChip, 22, nCutoff >> 3);
	Write (rChip, 23, Value (ParamResonance, 15) << 4 | Value (OscFilter, 1)
			  | Value (OscParams + OscFilter, 1) << 1 | Value (2 * OscParams + OscFilter, 1) << 2);
	Write (rChip, 24, 15 | Value (ParamLow, 1) << 4 | Value (ParamBand, 1) << 5 | Value (ParamHigh, 1) << 6);
	if (rChip.bSettle) rChip.Chip.settle ();
	rChip.bSettle = false;

	float Sound[2 * BlockFrames];
	rChip.Chip.render (Sound, nFrames, m_nCycles, fRate);

	const float fVelocity = rNote.uchVelocity * (1.0f / 127.0f);
	const float fDepth = Value (ParamVelocity, 99) * (1.0f / 99.0f);
	const float fGain = NoteLevel * rNote.fGain * (1 - fDepth * (1 - fVelocity * fVelocity));
	if (rChip.fGainNow < 0) rChip.fGainNow = fGain;
	const float fStep = (fGain - rChip.fGainNow) / nFrames;
	float f = rChip.fGainNow, fPeak = 0;
	for (unsigned k = 0; k < nFrames; k++)
	{
		f += fStep;
		pWork[k] += Sound[k] * f;
		fPeak = fmaxf (fPeak, fabsf (Sound[k]));
	}
	rChip.fGainNow = fGain;
	// let go, its envelopes at 0, and its filters quiet
	if (   rNote.State == NoteReleased && fPeak < Silent
	    && (rChip.Chip.envelope (0) | rChip.Chip.envelope (1) | rChip.Chip.envelope (2)) == 0) End (i);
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
			float fRate = m_Param[ParamLFORate];
			fRate = fRate < 0 ? 0 : fRate > 100 ? 100 : fRate;
			m_fLFO += fRate * n / m_fSampleRate;
			m_fLFO -= floorf (m_fLFO);

			unsigned nOn = 0;
			for (unsigned i = 0; i < MaxVoices; i++) nOn += IsOn (i);
			if (nOn == 0 && ++m_nQuiet > 16)	// (what the filter down still had is out)
			{
				memset (pBuffer + nPos, 0, n * sizeof *pBuffer);
				continue;
			}
			if (nOn > 0) m_nQuiet = 0;

			const float fLFO = 4 * fabsf (m_fLFO - 0.5f) - 1;
			const float fShared =   SharedPitch ()
					      + fLFO * (m_Param[ParamLFOPitch] * 0.01f + Sourced (SourcePitch) * WheelSemitones);
			float fTime = m_Param[ParamSweepTime];		// 5 ms to 5 s
			fTime = 0.005f * powf (1000.0f, (fTime < 0 ? 0 : fTime > 99 ? 99 : fTime) * (1.0f / 99.0f));
			const float fSweep = expf (-(float) n / (m_fSampleRate * fTime));
			float Work[2 * BlockFrames] = { 0 };
			for (unsigned i = 0; i < MaxVoices; i++) if (IsOn (i)) RenderNote (i, Work, 2 * n, fShared, fLFO, fSweep);
			m_Down.Process (Work, pBuffer + nPos, n);
		}
	});
	m_SpinLock.Release ();
	ApplyGain (pBuffer, nFrames);
	return false;
}

unsigned CToneGenerator::Dump (char *pBuffer, unsigned nSize)
{
	return snprintf (pBuffer, nSize, "sid %u waves %g %g %g cutoff %g", m_nModel == 0 ? 6581 : 8580,
			 m_Param[OscWave], m_Param[OscParams + OscWave], m_Param[2 * OscParams + OscWave], m_Param[ParamCutoff]);
}
