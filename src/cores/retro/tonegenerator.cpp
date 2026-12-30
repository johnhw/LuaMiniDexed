//
// tonegenerator.cpp (the core retro)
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
#include "tonegenerator.h"
#include <math.h>
#include <stdio.h>
#include <string.h>

namespace retro
{

static const float NoteLevel = 0.12f;		// a square's peak at full velocity (0 dBFS is 1)
static const float Silent = 1e-4f;		// an envelope below it has ended
static const float Quietest = -48;		// an oscillator at this level, dB, is off
static const float WheelWidth = 40;		// what the controllers add to the widths at the most, %
static const double MostNoiseHz = 128000;	// the steps of a noise a second, at the most (metal's up to B5)

const char *const CToneGenerator::VoiceParamName[ParamCount] =
{
	"osc1.wave", "osc1.width", "osc1.coarse", "osc1.fine", "osc1.track", "osc1.level",
	"osc2.wave", "osc2.width", "osc2.coarse", "osc2.fine", "osc2.track", "osc2.level",
	"link", "bits", "frames",
	"coarse", "fine", "level", "velocity",
	"env.attack", "env.decay", "env.sustain", "env.release",
};

CToneGenerator::CToneGenerator (unsigned nMaxNotes, unsigned nSampleRate, unsigned nOversampling,
				unsigned nTG, unsigned nType)
:	CTGNotes (nMaxNotes, nSampleRate, nOversampling)
{
	static bool bTable = false;			// (core 0 makes every TG)
	if (!bTable) CChipOsc::MakeTable ();
	bTable = true;
	for (unsigned i = 0; i < MaxVoices; i++)
	{
		TRetro &rRetro = m_Retro[i];
		for (unsigned n = 0; n < 2; n++) rRetro.Osc[n].Seed ((nTG * MaxVoices + i) * 211 + n * 7919 + 1);	// (no two notes' noise the same)
		rRetro.fVelocity = rRetro.fFrame = rRetro.fMean = rRetro.fGainNow[0] = rRetro.fGainNow[1] = 0;
		rRetro.Moved = TMoved ();
	}
	float Any[VoiceParams] = { 0 };			// (until Lua gives it a voice)
	Any[OscWave] = CChipOsc::Pulse;
	Any[OscWidth] = Any[OscParams + OscWidth] = 50, Any[OscTrack] = Any[OscParams + OscTrack] = 1;
	Any[ParamVelocity] = 50, Any[ParamSustain] = 99, Any[ParamRelease] = 20;
	LoadVoiceParams (Any);
}

void CToneGenerator::OnVoiceParam (unsigned n, float fValue)
{
	if (n >= ParamAttack && n <= ParamRelease)
	{
		m_Times.Set (n - ParamAttack, fValue, GetBlockRate ());
		if (n == ParamSustain) m_Times.fSustain *= m_Times.fSustain;
	}
	else if (n == ParamBits)
	{
		const unsigned nBits = (unsigned) Param (ParamBits, 0, 6);
		m_nLevels = nBits > 0 ? 1 << nBits : 0;
	}
	else if (n == ParamFrames)
	{
		const float f = Param (ParamFrames, 0, 1000);
		m_fFrameStep = f < 1 ? 1 : fminf (f / GetBlockRate (), 1);
	}
}

void CToneGenerator::StartNote (unsigned i, bool bIdle)
{
	TRetro &rRetro = m_Retro[i];
	rRetro.fVelocity = m_Note[i].uchVelocity * (1.0f / 127.0f);
	rRetro.fFrame = 1;
	if (bIdle) rRetro.fGainNow[0] = rRetro.fGainNow[1] = rRetro.fMean = 0;
	for (CChipOsc &rOsc : rRetro.Osc) rOsc.Start (bIdle);
	rRetro.Env.Start (bIdle);
}

float CToneGenerator::GetLevel (unsigned i) const
{
	return fmaxf (m_Retro[i].fGainNow[0], m_Retro[i].fGainNow[1]) * (1.0f / NoteLevel);
}

// Adds note i to pBuffer. fShared: the semitones that all have
void CToneGenerator::RenderNote (unsigned i, float *pBuffer, unsigned nFrames, float fShared)
{
	TRetro &rRetro = m_Retro[i];
	TMoved &rMoved = rRetro.Moved;
	const float fKey = NotePitch (i, fShared, nFrames);
	const float *p = NoteParams (i);		// (what moves this note alone is in these)
	const float fEnv = rRetro.Env.Move (m_Times, m_Note[i].State != NoteOn);
	const bool bOver = !rRetro.Env.bAttack && fEnv < Silent;
	rRetro.fFrame += m_fFrameStep;
	if (rRetro.fFrame >= 1 || bOver)
	{
		rRetro.fFrame = rRetro.fFrame < 2 ? rRetro.fFrame - floorf (rRetro.fFrame) : 0;
		const float fSteps = m_nLevels - 1.0f;
		rMoved.fGain =   NoteLevel * (m_nLevels > 0 ? roundf (fEnv * fSteps) / fSteps : fEnv)
			       * powf (rRetro.fVelocity, Limit (p[ParamVelocity], 0, 99) * (2.0f / 99.0f)) * exp2f (Limit (p[ParamLevel], -96, 12) * (1 / 6.0206f));
		rMoved.fPitch = Limit (p[ParamCoarse], -96, 96) + Limit (p[ParamFine], -1200, 1200) * 0.01f + Vibrato (i);
		const float fWheel = Sourced (SourceEGBias) * WheelWidth;
		for (unsigned n = 0; n < 2; n++, p += OscParams)
		{
			rMoved.fWidth[n] = Limit (p[OscWidth] + fWheel, 1, 99) * 0.01f;
			rMoved.fOscPitch[n] = Limit (p[OscCoarse], -96, 96) + Limit (p[OscFine], -1200, 1200) * 0.01f;
			rMoved.fOscGain[n] = p[OscLevel] > Quietest ? exp2f (fminf (p[OscLevel], 6) * (1 / 6.0206f)) : 0;
		}
	}

	CChipOsc::TShape Shape[2];
	for (unsigned n = 0; n < 2; n++)
	{
		const unsigned nFirst = n * OscParams;
		const float fPitch = (m_fParam[nFirst + OscTrack] >= 0.5f ? fKey : 60 + fShared + m_Note[i].fOffset) + rMoved.fPitch + rMoved.fOscPitch[n];
		Shape[n].Wave = (CChipOsc::TWave) (unsigned) Param (nFirst + OscWave, 0, CChipOsc::Waves - 1);
		Shape[n].fStep = fminf (Hz (Limit (fPitch, -40, 150)) / m_fSampleRate, 0.45f);
		Shape[n].fWidth = rMoved.fWidth[n];
		Shape[n].nLevels = m_nLevels;
		Shape[n].fMostSteps = MostNoiseHz / m_fSampleRate;
	}
	const CChipOsc::TLink Link = (CChipOsc::TLink) (unsigned) Param (ParamLink, 0, CChipOsc::Links - 1);
	float fMost = 0;
	for (unsigned n = 2; n-- > 0;)			// (the second first: the first drives it)
	{
		float &rNow = rRetro.fGainNow[n];
		const float fGain = Shape[n].Wave != CChipOsc::Off ? rMoved.fGain * rMoved.fOscGain[n] * m_Note[i].fGain : 0;
		fMost = fmaxf (fMost, fGain);
		if (fGain == 0 && rNow == 0)
		{
			rRetro.Osc[n].Skip (nFrames, Shape[n]);
			continue;
		}
		float Work[MaxFrames + CChipOsc::Taps] __attribute__ ((aligned (16)));
		if (n == 0 || Link == CChipOsc::LinkNone) rRetro.Osc[n].Render (Work, nFrames, Shape[n]);
		else
		{
			rRetro.Osc[1].Render (Work, nFrames, Shape[1], Link, &rRetro.Osc[0], &Shape[0]);
			// (cut or turned over in its cycle, a wave has a mean: 4 Hz and less)
			const float fPart = 6.2831853f * 4 / m_fSampleRate;
			float fMean = rRetro.fMean;
			for (unsigned k = 0; k < nFrames; k++)
			{
				Work[k] -= fMean;
				fMean += Work[k] * fPart;
			}
			rRetro.fMean = fMean;
		}
		const float fStep = (fGain - rNow) / nFrames, f = rNow;
		for (unsigned k = 0; k < nFrames; k++) pBuffer[k] += Work[k] * (f + fStep * (int) (k + 1));
		rNow = fGain;
	}
	if (bOver || (fMost == 0 && m_nLevels > 0 && m_Note[i].State != NoteOn)) End (i);
}

void CToneGenerator::RenderBlock (float *pOut, unsigned nStride, unsigned nFrames)
{
	const float fShared = SharedPitch ();
	for (unsigned i = 0; i < MaxVoices; i++) if (IsOn (i)) RenderNote (i, pOut, nFrames, fShared);
}

unsigned CToneGenerator::Dump (char *pBuffer, unsigned nSize)
{
	return snprintf (pBuffer, nSize, "retro waves %g %g link %g bits %g frames %g", (double) m_fParam[OscWave],
			 (double) m_fParam[OscParams + OscWave], (double) m_fParam[ParamLink], (double) m_fParam[ParamBits], (double) m_fParam[ParamFrames]);
}

SYNTH_CORE (retro)

}
