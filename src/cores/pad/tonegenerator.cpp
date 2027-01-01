//
// tonegenerator.cpp (the core pad)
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
#include "wave.h"
#include "tonegenerator.h"
#include <math.h>
#include <stdio.h>
#include <string.h>

namespace pad
{

static const float NoteLevel = 0.283f;		// a table's full scale: a note's mean is then about -24 dB
static const float WheelCutoff = 48;		// what the controllers add to the cutoff at the most, semitones
static const float FadeSeconds = 0.06f;		// from one wave, or table, to the next
static const float QuickSeconds = 0.004f;	// from a table that the pitch has left behind
const char *const CToneGenerator::VoiceParamName[ParamCount] =
{
	"wave.file",
	"level", "width", "coarse", "fine",
	"filter.type", "filter.cutoff", "filter.resonance", "filter.track", "filter.velocity",
};

CToneGenerator::CToneGenerator (unsigned nMaxNotes, unsigned nSampleRate, unsigned nOversampling,
				unsigned nTG, unsigned nType)
:	CTGNotes (nMaxNotes, nSampleRate, nOversampling < 2 ? 2 : nOversampling),
	m_nRandom (0x2545F491u * (nTG + 1) | 1)
{
	CWave::SetRate (2.0f * nSampleRate);		// (the tables are made for that, whatever the oversampling)
	m_pWave = CWave::Get (0);
	float Any[VoiceParams] = { 0 };			// (until Lua gives it a voice)
	Any[ParamWidth] = 100, Any[ParamCutoff] = 135;
	CDX7Notes::Init (Any + ParamCount);
	LoadVoiceParams (Any);
}

bool CToneGenerator::IsWaveUsed (const CWave *pWave)
{
	bool bUsed = false;
	ForEach ([&] (CToneGenerator &rTG)
	{
		rTG.Locked ([&]
		{
			if (rTG.m_pWave == pWave) bUsed = true;
			for (unsigned i = 0; i < MaxVoices; i++)
			{
				if (rTG.IsOn (i) && (rTG.m_Pad[i].Source[0].pWave == pWave || rTG.m_Pad[i].Source[1].pWave == pWave)) bUsed = true;
			}
		});
	});
	return bUsed;
}

void CToneGenerator::ClearWaves (void)
{
	ForEach ([] (CToneGenerator &rTG)
	{
		rTG.ClearSound ();
		rTG.SetVoiceParam (ParamWave, 0);
	});
}

void CToneGenerator::OnVoiceParam (unsigned n, float fValue)
{
	if (n == ParamWave) m_pWave = CWave::Get ((unsigned) Param (ParamWave, 0, CWave::MaxWaves));
}

void CToneGenerator::SetPhases (TSource &rSource)
{
	for (uint32_t &rPhase : rSource.nPhase)
	{
		m_nRandom ^= m_nRandom << 13, m_nRandom ^= m_nRandom >> 17, m_nRandom ^= m_nRandom << 5;
		rPhase = m_nRandom;
	}
	rSource.nPhase[1] = rSource.nPhase[0] + 0x40000000u + (rSource.nPhase[1] >> 1);		// (far from the other)
}

void CToneGenerator::StartNote (unsigned i, bool bIdle)
{
	TPad &rPad = m_Pad[i];
	rPad.fVelocity = m_Note[i].uchVelocity * (1.0f / 127.0f);
	if (bIdle)
	{
		rPad.Source[0].pWave = rPad.Source[1].pWave = 0;
		rPad.fFade = 1;
		rPad.fGainNow = 0;
		rPad.bFilter = false;
		SetPhases (rPad.Source[0]);
	}
}

float CToneGenerator::GetLevel (unsigned i) const
{
	return m_Pad[i].fGainNow * (1.0f / NoteLevel);
}

// nFrames of a table at a pitch, both sides; between its samples a cubic B-spline of the four nearest.
// What that takes from the top is in the table already (CMaker::Phase), and its images are the softest
// that four samples can give: 46 dB down at 20 kHz, 76 dB at 10 kHz
void CToneGenerator::ReadTable (TSource &rSource, float fHz, V2 *pOut, unsigned nFrames)
{
	const CWave *pWave = rSource.pWave;
	const int16_t *pTable = pWave->GetTable (rSource.nTable);
	const unsigned nShift = pWave->GetPhaseShift ();
	float fStep = fHz / (m_fSampleRate * pWave->GetCycles (rSource.nTable));	// (of the whole table)
	if (!(fStep < 0.1f)) fStep = 0.1f;
	const uint32_t nStep = (uint32_t) (fStep * 4294967296.0f);
	ReadLoop (pTable, nShift, rSource.nPhase, nStep, pOut, nFrames);
	for (uint32_t &rPhase : rSource.nPhase) rPhase += nFrames * nStep;
}

// A note's filter for a block: Andrew Simper's state variable filter, one or two of it, its numbers going to the new
// ones over the block
void CToneGenerator::SetFilter (TPad &rPad, TRun &rRun, unsigned nFrames, unsigned nType, float fCutoff, float fResonance)
{
	if (nType == FilterOff)
	{
		rPad.bFilter = false;
		return;
	}
	if (rPad.bFilter && fCutoff == rPad.fCutoff && fResonance == rPad.fResonance && nType == rPad.nType)
	{
		rRun.bMoves = false;
		rRun.fScale = rPad.fScale, rRun.fDamping = rPad.fDamping;
		const float (&c)[2][3] = rPad.fCoeff;
		for (unsigned n = 0; n < 3; n++) rRun.a[n] = (V4) { c[0][n], c[0][n], c[1][n], c[1][n] }, rRun.d[n] = All (0);
		return;
	}
	rPad.fCutoff = fCutoff, rPad.fResonance = fResonance, rPad.nType = nType;
	rRun.bMoves = true;
	float fHz = Hz (fCutoff < 0 ? 0 : fCutoff > 136 ? 136 : fCutoff);
	const float fMost = 0.45f * m_fSampleRate;
	if (fHz > fMost) fHz = fMost;
	const float g = tanf ((float) Pi * fHz / m_fSampleRate);
	const unsigned nStages = nType == FilterLow24 ? 2 : 1;
	// The resonance: 0 as flat as it can be, 99 a peak of 24 dB; and less of all the rest, so
	// that it does not get much louder
	const float fFlat = nType == FilterLow24 ? 0.7654f : 1.4142f;
	const float fDamping = fFlat * powf (0.0631f / fFlat, fResonance * (1.0f / 99.0f));
	const float fScale = powf (fDamping / fFlat, 0.4f) * (nType == FilterBand ? fDamping * 1.4f : 1);
	float Now[2][3], Step[2][3];
	float Damping[2];
	Damping[nStages - 1] = fDamping;
	if (nStages == 2) Damping[0] = 1.8478f;
	if (!rPad.bFilter) memset (rPad.z, 0, sizeof rPad.z);
	for (unsigned s = 0; s < nStages; s++)
	{
		const float a1 = 1 / (1 + g * (g + Damping[s]));
		const float To[3] = { a1, g * a1, g * g * a1 };
		for (unsigned n = 0; n < 3; n++)
		{
			Now[s][n] = rPad.bFilter ? rPad.fCoeff[s][n] : To[n];
			Step[s][n] = (To[n] - Now[s][n]) / nFrames;
			rPad.fCoeff[s][n] = To[n];
		}
	}
	if (nStages == 1) memcpy (rPad.fCoeff[1], rPad.fCoeff[0], sizeof rPad.fCoeff[0]);	// (the type may change)
	rPad.bFilter = true;

	for (unsigned n = 0; n < 3; n++)
	{
		const unsigned s = nStages - 1;
		rRun.a[n] = (V4) { Now[0][n], Now[0][n], Now[s][n], Now[s][n] };
		rRun.d[n] = (V4) { Step[0][n], Step[0][n], Step[s][n], Step[s][n] };
	}
	rRun.fScale = rPad.fScale = fScale;
	rRun.fDamping = rPad.fDamping = fDamping;
}

// Note i before its filter, into rRun.pSound, and how it goes on from there. fShared: the semitones that all have
void CToneGenerator::ReadNote (unsigned i, TRun &rRun, unsigned nFrames, unsigned nType, float fShared)
{
	TPad &rPad = m_Pad[i];
	const TNote &rNote = m_Note[i];
	const float fKey = NotePitch (i, fShared, nFrames);
	const float *p = NoteParams (i);		// (what moves this note alone is in these)
	rPad.fPitch = fKey + Limit (p[ParamCoarse], -96, 96) + Limit (p[ParamFine], -1200, 1200) * 0.01f + Vibrato (i);
	const float fHz = Hz (rPad.fPitch < -40 ? -40 : rPad.fPitch > 150 ? 150 : rPad.fPitch);

	// Another wave, or its table for another pitch: from the one to the other
	TSource &rNow = rPad.Source[0], &rWas = rPad.Source[1];
	if (rPad.fFade >= 1)
	{
		rWas.pWave = 0;
		const int nTable = m_pWave->ChooseTable (fHz, rNow.pWave != 0 ? rNow.nTable : -1);
		if (rNow.pWave != m_pWave || rNow.nTable != nTable)
		{
			if (rNow.pWave != 0)
			{
				rWas = rNow;
				rPad.fFade = 0;
				SetPhases (rNow);
			}
			rNow.pWave = m_pWave;
			rNow.nTable = nTable;
		}
	}
	// (A pitch that jumps up leaves a table behind: it goes no higher than it can, and is soon gone)
	auto Within = [fHz] (const TSource &rSource) { return fminf (fHz, CWave::GetMostHz (rSource.nTable)); };
	V2 *const Sound = rRun.pSound;
	rRun.z = rPad.z;
	ReadTable (rNow, Within (rNow), Sound, nFrames);
	if (rWas.pWave != 0)
	{
		V2 Before[MaxFrames];
		ReadTable (rWas, Within (rWas), Before, nFrames);
		const float fSeconds = Within (rNow) < fHz || Within (rWas) < fHz ? QuickSeconds : FadeSeconds;
		const float fTo = rPad.fFade + nFrames / (m_fSampleRate * fSeconds), f1 = fTo < 1 ? fTo : 1;
		// (nothing in the one is like the other: as loud all the way)
		const float a0 = sinf (rPad.fFade * HalfPi), a1 = sinf (f1 * HalfPi),
			    b0 = cosf (rPad.fFade * HalfPi), b1 = cosf (f1 * HalfPi);
		const float da = (a1 - a0) / nFrames, db = (b1 - b0) / nFrames;
		float a = a0, b = b0;
		for (unsigned k = 0; k < nFrames; k++)
		{
			a += da, b += db;
			Sound[k] = Sound[k] * a + Before[k] * b;
		}
		rPad.fFade = f1;
	}

	SetFilter (rPad, rRun, nFrames, nType,
		  Limit (p[ParamCutoff], -136, 272) + (rPad.fPitch - 60) * Limit (p[ParamTrack], 0, 100) * 0.01f
		+ (rPad.fVelocity - 1) * Limit (p[ParamFilterVelocity], 0, 99) * (72.0f / 99.0f) + Sourced (SourceEGBias) * WheelCutoff,
		Limit (p[ParamResonance], 0, 99));

	const float fLevel = exp2f (Limit (p[ParamLevel], -96, 24) * (1 / 6.0206f));
	const float fGain = NoteLevel * EnvelopeLevel (i) * fLevel * rNote.fGain;
	const float fStep = (fGain - rPad.fGainNow) * (1.0f / 32768.0f) / nFrames;
	rRun.fGain = rPad.fGainNow * (1.0f / 32768.0f);
	rRun.fGainStep = fStep;
	rPad.fGainNow = fGain;
	if (IsNoteOver (i)) End (i);
}

// One note, or two side by side, added to pWork
template <unsigned N> void CToneGenerator::RenderNotes (const uint8_t *pNote, V2 *pWork, V2 *pSound,
							unsigned nFrames, float fShared)
{
	TRun Run[N];
	const unsigned nType = (unsigned) (Param (ParamFilterType, 0, FilterTypes - 1) + 0.5f);
	for (unsigned i = 0; i < N; i++) Run[i].pSound = pSound + i * Apart, ReadNote (pNote[i], Run[i], nFrames, nType, fShared);
	if (nType == FilterLow24)
	{
		if (Run[0].bMoves || Run[N - 1].bMoves) Low24<N, true> (Run, nFrames);
		else Low24<N, false> (Run, nFrames);
	}
	else if (nType != FilterOff)
	{
		bool bTwo = false;
		for (const TRun &r : Run) for (unsigned n = 0; n < 3; n++) if (r.z[n][2] != 0 || r.z[n][3] != 0) bTwo = true;
		if (bTwo) for (TRun &r : Run) OneOfTwo (r, nFrames, nType);
		else OneStage (Run[0], Run[N - 1], nFrames, nType);
	}
	Mix<N> (pWork, Run, nFrames);
}

void CToneGenerator::RenderBlock (float *pOut, unsigned nStride, unsigned n)
{
	const float fShared = SharedPitch ();
	// (512 bytes apart by the last 12 bits of the address, by which the processor takes a read for one of what was just written)
	V2 Buffer[MaxFrames + 64 + 2 * Apart], *const Work = Buffer, *const Sound = Buffer + MaxFrames + 64;
	memset (Work, 0, n * sizeof *Work);
	uint8_t uchOn[MaxVoices];
	unsigned nOn = 0, k = 0;
	for (unsigned i = 0; i < MaxVoices; i++) if (IsOn (i)) uchOn[nOn++] = i;
	// (the longest blocks, of the most oversampling, one by one: two would take too much of the stack)
	for (; n <= MaxFrames / 2 && k + 2 <= nOn; k += 2) RenderNotes<2> (uchOn + k, Work, Sound, n, fShared);
	for (; k < nOn; k++) RenderNotes<1> (uchOn + k, Work, Sound, n, fShared);

	// The width. The sides have nothing in common: as loud, whatever it is
	const float fWidth = Param (ParamWidth, 0, 100) * 0.01f;
	const float fSide = 0.5f * fWidth, fMid = 0.5f * sqrtf (2 - fWidth * fWidth);
	const float fSideStep = (fSide - m_fSideNow) / n, fMidStep = (fMid - m_fMidNow) / n;
	WidthLoop (Work, pOut, pOut + nStride, m_fMidNow, fMidStep, m_fSideNow, fSideStep, n);
	m_fSideNow = fSide;
	m_fMidNow = fMid;
}

unsigned CToneGenerator::Dump (char *pBuffer, unsigned nSize)
{
	const CWave *pWave = m_pWave;		// (core 0's own to change)
	return snprintf (pBuffer, nSize, "pad wave %u of %.2f Hz, cutoff %g", (unsigned) Param (ParamWave, 0, CWave::MaxWaves),
			 (double) pWave->GetPitch (), (double) m_fParam[ParamCutoff]);
}

SYNTH_CORE (pad)

}
