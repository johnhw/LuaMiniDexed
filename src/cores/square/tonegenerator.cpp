//
// tonegenerator.cpp (the core square)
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
#include "tonegenerator.h"
#include <math.h>
#include <stdio.h>
#include <string.h>

static const float NoteLevel = 0.12f;		// one note at full velocity (0 dBFS is 1)
static const float VibratoHz = 5.5f;
static const float VibratoSemitones = 0.5f;	// at the most
static const float Silent = 1e-4f;		// an envelope below it has ended

const char *const CToneGenerator::VoiceParamName[ParamCount] =
{
	"attack", "decay", "sustain", "release", "width",
};

CToneGenerator::CToneGenerator (unsigned nMaxNotes, unsigned nSampleRate, unsigned nOversampling,
				unsigned nTG, unsigned nType)
:	CTGNotes (nMaxNotes, nSampleRate)
{
	memset (m_Pulse, 0, sizeof m_Pulse);
	static const float Any[ParamCount] = { 5, 60, 70, 30, 50 };	// (until Lua gives it a voice)
	LoadVoiceParams (Any);
}

void CToneGenerator::OnVoiceParam (unsigned n, float fValue)
{
	m_Voice[n] = fValue < 0 ? 0 : fValue > 99 ? 99 : fValue;
	if (n != ParamWidth) UpdateEnvelope ();
}

// 0..99 as 1 ms to 10 s; the decay's and release's to 1/1000 (-60 dB)
void CToneGenerator::UpdateEnvelope (void)
{
	auto Frames = [this] (float n) { return m_fSampleRate * 0.001f * powf (10.0f, n * (4.0f / 99.0f)); };
	m_fAttack = 1.0f / Frames (m_Voice[ParamAttack]);
	m_fDecay = expf (-6.9f / Frames (m_Voice[ParamDecay]));
	m_fRelease = expf (-6.9f / Frames (m_Voice[ParamRelease]));
	const float f = m_Voice[ParamSustain] / 99.0f;
	m_fSustain = f * f;
}

void CToneGenerator::StartNote (unsigned i, bool bIdle)
{
	TPulse &rPulse = m_Pulse[i];
	if (bIdle) rPulse.fEnv = 0, rPulse.nPhase = 0, rPulse.fGainNow = m_Note[i].fGain;
	rPulse.bAttack = true;
	const float f = m_Note[i].uchVelocity / 127.0f;
	rPulse.fVelocity = f * f;
}

// The correction of a step at phase 0 (dt: the phase's step a frame): a ramp of two
// frames in place of the jump, which takes most of the aliasing away
static inline float Edge (float t, float dt)
{
	if (t < dt)		{ t /= dt; return t + t - t * t - 1.0f; }
	if (t > 1.0f - dt)	{ t = (t - 1.0f) / dt; return t * t + t + t + 1.0f; }
	return 0.0f;
}

void CToneGenerator::RenderNote (unsigned n, float *pBuffer, unsigned nFrames, float fShared)
{
	TPulse &rPulse = m_Pulse[n];
	float dt = Hz (NotePitch (n, fShared, nFrames)) / m_fSampleRate;
	if (!(dt < 0.45f)) dt = 0.45f;
	const uint32_t nStep = (uint32_t) (dt * 4294967296.0f);
	float fWidth = m_Voice[ParamWidth] / 100.0f;
	fWidth = fWidth < 0.01f ? 0.01f : fWidth > 0.99f ? 0.99f : fWidth;
	const float fMean = 2.0f * fWidth - 1.0f;	// (taken off: no offset)
	const float fScale = NoteLevel * rPulse.fVelocity;
	const float fRamp = (m_Note[n].fGain - rPulse.fGainNow) / nFrames;
	const bool bReleased = m_Note[n].State == NoteReleased;

	float fEnv = rPulse.fEnv;
	uint32_t nPhase = rPulse.nPhase;
	for (unsigned i = 0; i < nFrames; i++)
	{
		if (rPulse.bAttack)
		{
			fEnv += m_fAttack;
			if (fEnv >= 1.0f) fEnv = 1.0f, rPulse.bAttack = false;
		}
		else if (bReleased)	fEnv *= m_fRelease;
		else			fEnv = m_fSustain + (fEnv - m_fSustain) * m_fDecay;
		const float t = nPhase / 4294967296.0f;
		float t2 = t - fWidth;
		if (t2 < 0) t2 += 1.0f;
		const float x = (t < fWidth ? 1.0f : -1.0f) + Edge (t, dt) - Edge (t2, dt) - fMean;
		rPulse.fGainNow += fRamp;
		pBuffer[i] += x * fEnv * fScale * rPulse.fGainNow;
		nPhase += nStep;
	}
	rPulse.nPhase = nPhase;
	rPulse.fEnv = fEnv;
	rPulse.fGainNow = m_Note[n].fGain;
	if (!rPulse.bAttack && fEnv < Silent) End (n);
}

bool CToneGenerator::Render (float *pBuffer, unsigned nFrames)
{
	memset (pBuffer, 0, nFrames * sizeof *pBuffer);
	m_SpinLock.Acquire ();
	Take ();
	RenderEvents (nFrames, [&] (unsigned nPos, unsigned nCount)
	{
		for (unsigned nEnd = nPos + nCount; nPos < nEnd; nPos += BlockFrames)
		{
			const unsigned n = nEnd - nPos < BlockFrames ? nEnd - nPos : BlockFrames;
			// the pitch all the notes share, once a block
			m_nLFO += (uint32_t) (VibratoHz / m_fSampleRate * n * 4294967296.0f);
			const float fShared = SharedPitch () + Sourced (SourcePitch) * VibratoSemitones
							     * sinf (m_nLFO * (6.2831853f / 4294967296.0f));
			for (unsigned i = 0; i < m_nVoices; i++) if (IsOn (i)) RenderNote (i, pBuffer + nPos, n, fShared);
		}
	});
	m_SpinLock.Release ();
	ApplyGain (pBuffer, nFrames);
	return false;
}

unsigned CToneGenerator::Dump (char *pBuffer, unsigned nSize)
{
	return snprintf (pBuffer, nSize, "square %g %g %g %g %g",
			 m_Voice[0], m_Voice[1], m_Voice[2], m_Voice[3], m_Voice[4]);
}
