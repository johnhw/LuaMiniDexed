//
// tonegenerator.cpp (the core epiano)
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

namespace epiano
{

static const float NoteLevel = 2.0f;		// the original's full scale (0 dBFS is 1): as loud as the other synths

const char *const CToneGenerator::VoiceParamName[ParamCount] =
{
	"type", "tone", "bark", "bell", "hammer", "touch", "decay", "release", "noise",
	"coarse", "fine", "level",
};

CToneGenerator::CToneGenerator (unsigned nMaxNotes, unsigned nSampleRate, unsigned nOversampling,
				unsigned nTG, unsigned nType)
:	CTGNotes (nMaxNotes, nSampleRate, nOversampling),
	m_nFading (0), m_nSeed (nTG * 7919 + 1)
{
	epiano_rate (&m_Rate, m_fSampleRate);
	float Any[VoiceParams] = { 0 };			// (until Lua gives it a voice: the stage piano as it is)
	LoadVoiceParams (Any);
	memset (m_Piano, 0, sizeof m_Piano);
	memset (m_Fading, 0, sizeof m_Fading);
	OnClear ();
}

void CToneGenerator::OnClear (void)
{
	for (TPiano &rPiano : m_Piano) rPiano.Voice.alive = 0;
	for (TPiano &rPiano : m_Fading) rPiano.Voice.alive = 0;
	epiano_body_init (&m_Body, &m_Rate, (int) Param (ParamType, 0, EPIANO_TYPES - 1));
}

bool CToneGenerator::IsSounding (void)
{
	for (const TPiano &rPiano : m_Fading) if (rPiano.Voice.alive) return true;
	return false;
}

void CToneGenerator::GiveUp (TPiano &rPiano)
{
	if (!rPiano.Voice.alive) return;
	TPiano &rFading = m_Fading[m_nFading++ % Fading];
	rFading = rPiano;
	epiano_give_up (&rFading.Voice);
	rPiano.Voice.alive = 0;
}

// (struck as it is first rendered: what its routes make of the knobs is known by then)
void CToneGenerator::StartNote (unsigned i, bool bIdle)
{
	TPiano &rPiano = m_Piano[i];
	if (bIdle) rPiano.Voice.alive = 0;		// (it ended, whatever it was)
	rPiano.bStrike = true;
	rPiano.bLetGo = false;
}

void CToneGenerator::ReleaseNote (unsigned i)
{
	TPiano &rPiano = m_Piano[i];
	if (rPiano.bStrike) rPiano.bLetGo = true;
	else epiano_release (&rPiano.Voice, &rPiano.Knobs);
}

void CToneGenerator::Strike (unsigned i, const float *p)
{
	TPiano &rPiano = m_Piano[i];
	epiano_params_t Want;
	memset (&Want, 0, sizeof Want);
	Want.type = (int) Param (ParamType, 0, EPIANO_TYPES - 1);
	Want.tone = p[ParamTone] * 0.01f;
	Want.bark = p[ParamBark] * 0.01f;
	Want.bell = p[ParamBell] * 0.01f;
	Want.hammer = p[ParamHammer] * 0.01f;
	Want.decay = p[ParamDecay] * 0.01f;
	Want.release = p[ParamRelease] * 0.01f;
	Want.noise = p[ParamNoise] * 0.01f;
	Want.light = m_fParam[ParamTouch] >= 0.5f;
	epiano_knobs_t Knobs;
	epiano_knobs (&Knobs, &Want);

	const int nKey = (int) Limit (m_Note[i].uchKey + roundf (Limit (p[ParamCoarse], -96, 96)), 0, 127);
	auto Same = [&] (const TPiano &r)
	{
		return r.Voice.alive && !r.bStrike && r.Voice.key == nKey && memcmp (&r.Knobs, &Knobs, sizeof Knobs) == 0;
	};
	// A key has one tine: a blow comes upon what still rings of the one before, if no finger is on that
	rPiano.bStrike = false;
	if (!Same (rPiano)) GiveUp (rPiano);
	for (unsigned k = 0; k < MaxVoices && !rPiano.Voice.alive; k++)
	{
		if (k == i || !IsOn (k) || m_Note[k].bDown || m_Note[k].State == NoteEnding || !Same (m_Piano[k])) continue;
		rPiano.Voice = m_Piano[k].Voice;
		rPiano.fGain = m_Piano[k].fGain;
		m_Piano[k].Voice.alive = 0;
		End (k);
	}
	if (!rPiano.Voice.alive) rPiano.fGain = m_Note[i].fGain * exp2f (Limit (p[ParamLevel], -96, 12) * (1 / 6.0206f)) * NoteLevel;
	rPiano.Knobs = Knobs;
	epiano_strike (&rPiano.Voice, &Knobs, nKey, m_Note[i].uchVelocity, m_nSeed++ * 2654435761u);
	if (rPiano.bLetGo) epiano_release (&rPiano.Voice, &Knobs);
}

void CToneGenerator::RenderBlock (float *pOut, unsigned nStride, unsigned nFrames)
{
	if (m_nTimes == 1 && IsQuiet (16)) return;
	const float fShared = SharedPitch ();
	for (unsigned i = 0; i < MaxVoices; i++)
	{
		if (!IsOn (i)) continue;
		TPiano &rPiano = m_Piano[i];
		const float fKey = NotePitch (i, fShared, nFrames);
		const float *p = NoteParams (i);		// (what moves this note alone is in these)
		if (rPiano.bStrike) Strike (i, p);
		const float fPitch =   fKey + Limit (p[ParamCoarse], -96, 96) + Limit (p[ParamFine], -1200, 1200) * 0.01f + Vibrato (i);
		const float fTine = Limit (rPiano.Voice.key, 21, 108);
		const float fGain = m_Note[i].fGain * exp2f (Limit (p[ParamLevel], -96, 12) * (1 / 6.0206f)) * NoteLevel;
		const bool bRings = epiano_render (&rPiano.Voice, &m_Rate, exp2f (Limit (fPitch - fTine, -120, 120) * (1 / 12.0f)),
						   pOut, nFrames, rPiano.fGain, fGain);
		rPiano.fGain = fGain;
		if (!bRings) End (i);
	}
	for (TPiano &rPiano : m_Fading)
	{
		if (rPiano.Voice.alive) epiano_render (&rPiano.Voice, &m_Rate, rPiano.Voice.ratio, pOut, nFrames, rPiano.fGain, rPiano.fGain);
	}
	epiano_body_render (&m_Body, &m_Rate, (int) Param (ParamType, 0, EPIANO_TYPES - 1), pOut, nFrames);
}

unsigned CToneGenerator::Dump (char *pBuffer, unsigned nSize)
{
	return snprintf (pBuffer, nSize, "epiano type %g tone %g bark %g", (double) m_fParam[ParamType],
			 (double) m_fParam[ParamTone], (double) m_fParam[ParamBark]);
}

SYNTH_CORE (epiano)

}
