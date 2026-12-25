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
#include "tgparam.h"
#include <math.h>
#include <stdio.h>
#include <string.h>

static const float NoteLevel = 0.12f;		// one note at full velocity (0 dBFS is 1)
static const float VibratoHz = 5.5f;
static const float VibratoSemitones = 0.5f;	// at the most
static const float Silent = 1e-4f;		// an envelope below it has ended

const CToneGenerator::TCurveTarget CToneGenerator::CurveTarget[CurveTargets] =
{
	{"width", -49.0f, 49.0f},
};

static const struct { int nMin, nMax, nDefault; } VoiceRange[CToneGenerator::VoiceFields] =
{
	{0, 99, 5}, {0, 99, 60}, {0, 99, 70}, {0, 99, 30}, {1, 99, 50},
};

CToneGenerator::CToneGenerator (unsigned nMaxNotes, unsigned nSampleRate, unsigned nOversampling,
				unsigned nTG, unsigned nType)
:	m_fSampleRate ((float) nSampleRate),
	m_nVoices (nMaxNotes < MaxVoices ? nMaxNotes : MaxVoices)
{
	memset (m_Note, 0, sizeof m_Note);
	for (unsigned i = 0; i < VoiceFields; i++)
	{
		m_Voice[i] = VoiceRange[i].nDefault;
	}
	UpdateEnvelope ();
}

void CToneGenerator::SetVoice (unsigned nField, int nValue)
{
	if (nField >= VoiceFields) return;
	const int nMin = VoiceRange[nField].nMin, nMax = VoiceRange[nField].nMax;
	Locked ([&]
	{
		m_Voice[nField] = nValue < nMin ? nMin : nValue > nMax ? nMax : nValue;
		UpdateEnvelope ();
	});
}

// 0..99 as 1 ms to 10 s; the decay's and release's to 1/1000 (-60 dB)
void CToneGenerator::UpdateEnvelope (void)
{
	auto Frames = [this] (int n) { return m_fSampleRate * 0.001f * powf (10.0f, n * (4.0f / 99.0f)); };
	m_fAttack = 1.0f / Frames (m_Voice[VoiceAttack]);
	m_fDecay = expf (-6.9f / Frames (m_Voice[VoiceDecay]));
	m_fRelease = expf (-6.9f / Frames (m_Voice[VoiceRelease]));
	const float f = m_Voice[VoiceSustain] / 99.0f;
	m_fSustain = f * f;
}

// The playing parameters (core/tgparam.h); those that are not a pulse's do nothing
void CToneGenerator::ApplyParam (unsigned nParam, const float *pApplied)
{
	const float f = pApplied[nParam];
	auto Vibrato = [&] (unsigned nSource, unsigned nRange, unsigned nPitch)
	{
		m_fVibrato[nSource] = pApplied[nPitch] >= 0.5f ? pApplied[nRange] / 99.0f : 0.0f;
	};
	switch (nParam)
	{
	case TGParamDetune:		m_fDetune = f / 100.0f;		break;
	case TGParamPitchBend:		m_fBend = f / 8192.0f;		break;
	case TGParamPitchBendRange:	m_fBendRange = f;		break;
	case TGParamPitchBendStep:	m_fBendStep = f;		break;
	case TGParamPortaMode:		m_bGlideAlways = f >= 0.5f;	break;
	case TGParamPortaTime:		m_fGlideTime = f;		break;
	case TGParamPortaSwitch:	m_bGlideOn = f >= 0.5f;		break;
	case TGParamMono:
		if (m_bMono != (f >= 0.5f)) Locked ([&]
		{
			m_bMono = f >= 0.5f;		// (its notes end, as the DX7's do)
			m_nHeld = 0;
			for (TNote &rNote : m_Note) if (rNote.Stage != TNote::Off) rNote.Stage = TNote::Release;
			for (TNote &rNote : m_Note) rNote.bDown = false;
		});
		break;
	case TGParamMWRange: case TGParamMWPitch:	Vibrato (0, TGParamMWRange, TGParamMWPitch);	break;
	case TGParamFCRange: case TGParamFCPitch:	Vibrato (1, TGParamFCRange, TGParamFCPitch);	break;
	case TGParamBCRange: case TGParamBCPitch:	Vibrato (2, TGParamBCRange, TGParamBCPitch);	break;
	case TGParamATRange: case TGParamATPitch:	Vibrato (3, TGParamATRange, TGParamATPitch);	break;
	}
}

void CToneGenerator::SetResponse (unsigned nSource, const uint8_t *pTable)
{
	if (nSource < 4) m_pResponse[nSource] = pTable;
}

// Fewer: those past them let go, as quick as a note taken for another
void CToneGenerator::SetVoices (uint8_t nVoices)
{
	Locked ([&]
	{
		m_nVoices = nVoices < 1 ? 1 : nVoices > MaxVoices ? MaxVoices : nVoices;
		for (unsigned i = m_nVoices; i < MaxVoices; i++) m_Note[i].Stage = TNote::Off;
	});
}

void CToneGenerator::SetNoteGain (uint8_t uchKey, float fGain)
{
	Locked ([&] { for (TNote &rNote : m_Note) if (rNote.Stage != TNote::Off && rNote.uchKey == uchKey) rNote.fGain = fGain; });
}

void CToneGenerator::SetNotePitch (uint8_t uchKey, float fSemitones)
{
	Locked ([&] { for (TNote &rNote : m_Note) if (rNote.Stage != TNote::Off && rNote.uchKey == uchKey) rNote.fOffset = fSemitones; });
}

// The tuning is log2 (Hz) * (1 << 24); note 0 is 8.1758 Hz
float CToneGenerator::KeyPitch (uint8_t uchKey) const
{
	const int32_t *p = m_pTuning;
	return p != 0 ? (p[uchKey] / 16777216.0f - 3.0313597f) * 12.0f : (float) uchKey;
}

void CToneGenerator::Start (TNote &rNote, uint8_t uchKey, uint8_t uchVelocity, bool bLegato)
{
	const float fTo = KeyPitch (uchKey);
	const bool bGlide = m_bGlideOn && m_fGlideTime > 0 && m_fLastPitch >= 0 && (bLegato || m_bGlideAlways || !m_bMono);
	if (!bLegato)
	{
		if (rNote.Stage == TNote::Off) rNote.fEnv = 0, rNote.nPhase = 0;
		rNote.Stage = TNote::Attack;
		rNote.fVelocity = (uchVelocity / 127.0f) * (uchVelocity / 127.0f);
		rNote.fGain = rNote.fGainNow = 1.0f;
		rNote.fOffset = 0;
		rNote.fPitch = bGlide ? m_fLastPitch : fTo;
		rNote.bSostenuto = false;
	}
	else if (!bGlide)
	{
		rNote.fPitch = fTo;
	}
	rNote.uchKey = uchKey;
	rNote.bDown = true;
	rNote.nAge = ++m_nAge;
	m_fLastPitch = fTo;
}

void CToneGenerator::OnKeyDown (uint8_t uchKey, uint8_t uchVelocity)
{
	if (uchKey > 127) return;
	if (uchVelocity == 0) { OnKeyUp (uchKey); return; }
	if (m_bMono)
	{
		unsigned n = 0;
		for (unsigned i = 0; i < m_nHeld; i++) if (m_uchHeld[i] != uchKey) m_uchHeld[n++] = m_uchHeld[i];
		m_uchHeld[n] = uchKey;
		m_nHeld = n + 1;
		m_uchKeyVelocity[uchKey] = uchVelocity;
		Start (m_Note[0], uchKey, uchVelocity, m_Note[0].bDown);
		return;
	}
	// a voice at rest; else the one let go longest ago; else the oldest
	TNote *pBest = &m_Note[0];
	auto Rank = [] (const TNote &rN) { return rN.Stage == TNote::Off ? 0 : rN.Stage == TNote::Release ? 1 : 2; };
	for (unsigned i = 1; i < m_nVoices; i++)
	{
		TNote &rN = m_Note[i];
		if (Rank (rN) < Rank (*pBest) || (Rank (rN) == Rank (*pBest) && (int32_t) (rN.nAge - pBest->nAge) < 0))
		{
			pBest = &rN;
		}
	}
	Start (*pBest, uchKey, uchVelocity, false);
}

void CToneGenerator::OnKeyUp (uint8_t uchKey)
{
	if (m_bMono)
	{
		unsigned n = 0;
		for (unsigned i = 0; i < m_nHeld; i++) if (m_uchHeld[i] != uchKey) m_uchHeld[n++] = m_uchHeld[i];
		m_nHeld = n;
		if (m_Note[0].bDown && m_Note[0].uchKey == uchKey)
		{
			if (n > 0)			// back to the key held before it
			{
				Start (m_Note[0], m_uchHeld[n - 1], m_uchKeyVelocity[m_uchHeld[n - 1]], true);
				return;
			}
			m_Note[0].bDown = false;
		}
	}
	else
	{
		TNote *pOldest = 0;			// (one of them, if the key went down twice)
		for (unsigned i = 0; i < m_nVoices; i++)
		{
			TNote &rN = m_Note[i];
			if (   rN.Stage != TNote::Off && rN.bDown && rN.uchKey == uchKey
			    && (pOldest == 0 || (int32_t) (rN.nAge - pOldest->nAge) < 0))
			{
				pOldest = &rN;
			}
		}
		if (pOldest != 0) pOldest->bDown = false;
	}
	LetGo ();
}

void CToneGenerator::LetGo (void)
{
	const bool bAll = m_bPedal[ControlSustain] || m_bPedal[ControlHold];
	for (TNote &rNote : m_Note)
	{
		if (IsHeld (rNote) && !bAll && !rNote.bSostenuto)
		{
			rNote.Stage = TNote::Release;
		}
	}
}

void CToneGenerator::OnControl (uint8_t uchControl, uint8_t uchValue)
{
	switch (uchControl)
	{
	case ControlSustain: case ControlHold:
		m_bPedal[uchControl] = uchValue != 0;
		LetGo ();
		break;
	case ControlSostenuto:
		if ((uchValue != 0) != m_bPedal[ControlSostenuto])
		{
			m_bPedal[ControlSostenuto] = uchValue != 0;
			for (TNote &rNote : m_Note) rNote.bSostenuto = uchValue != 0 && rNote.Stage != TNote::Off && rNote.bDown;
			LetGo ();
		}
		break;
	case ControlPanic: case ControlNotesOff:
		if (uchValue != 0) break;
		m_nHeld = 0;
		for (TNote &rNote : m_Note)
		{
			rNote.bDown = false;
			if (uchControl == ControlPanic) rNote.Stage = TNote::Off;
		}
		if (uchControl == ControlPanic) m_bPedal[0] = m_bPedal[1] = m_bPedal[2] = false;
		LetGo ();
		break;
	case ControlModWheel:	m_uchSource[0] = uchValue;	break;
	case ControlFoot:	m_uchSource[1] = uchValue;	break;
	case ControlBreath:	m_uchSource[2] = uchValue;	break;
	case ControlAftertouch:	m_uchSource[3] = uchValue;	break;
	case ControlRefresh:	break;			// (they are heard as they come)
	}
}

// How much vibrato the controllers give, in 1/127ths (GetModulation: as the pitch's)
unsigned CToneGenerator::GetModulation (void) const
{
	float f = 0;
	for (unsigned i = 0; i < 4; i++)
	{
		const uint8_t *p = m_pResponse[i];
		const unsigned n = m_uchSource[i] & 127;
		f += (p != 0 ? p[n] : n) * m_fVibrato[i];
	}
	return (unsigned) (f > 127.0f ? 127.0f : f) << 16;
}

// The correction of a step at phase 0 (dt: the phase's step a frame): a ramp of two
// frames in place of the jump, which takes most of the aliasing away
static inline float Edge (float t, float dt)
{
	if (t < dt)		{ t /= dt; return t + t - t * t - 1.0f; }
	if (t > 1.0f - dt)	{ t = (t - 1.0f) / dt; return t * t + t + t + 1.0f; }
	return 0.0f;
}

void CToneGenerator::RenderNote (TNote &rNote, float32_t *pBuffer, unsigned nFrames, float fBend)
{
	const float fTo = KeyPitch (rNote.uchKey);
	if (rNote.fPitch != fTo)			// (a glide: a time constant of 2 ms to 2 s)
	{
		const float fTime = 0.002f * powf (1000.0f, m_fGlideTime / 99.0f);
		rNote.fPitch += (fTo - rNote.fPitch) * (1.0f - expf (-(float) nFrames / (m_fSampleRate * fTime)));
		if (fabsf (fTo - rNote.fPitch) < 0.01f || m_fGlideTime == 0) rNote.fPitch = fTo;
	}
	float dt = 8.1757989f * exp2f ((rNote.fPitch + rNote.fOffset + fBend) / 12.0f) / m_fSampleRate;
	if (dt > 0.45f) dt = 0.45f;
	const uint32_t nStep = (uint32_t) (dt * 4294967296.0f);
	float fWidth = (m_Voice[VoiceWidth] + m_fWidthOffset) / 100.0f;
	fWidth = fWidth < 0.01f ? 0.01f : fWidth > 0.99f ? 0.99f : fWidth;
	const float fMean = 2.0f * fWidth - 1.0f;	// (taken off: no offset)
	const float fScale = NoteLevel * rNote.fVelocity;
	const float fRamp = (rNote.fGain - rNote.fGainNow) / nFrames;

	float fEnv = rNote.fEnv;
	uint32_t nPhase = rNote.nPhase;
	for (unsigned i = 0; i < nFrames; i++)
	{
		switch (rNote.Stage)
		{
		case TNote::Attack:
			fEnv += m_fAttack;
			if (fEnv >= 1.0f) fEnv = 1.0f, rNote.Stage = TNote::Decay;
			break;
		case TNote::Decay:	fEnv = m_fSustain + (fEnv - m_fSustain) * m_fDecay;	break;
		default:		fEnv *= m_fRelease;					break;
		}
		const float t = nPhase / 4294967296.0f;
		float t2 = t - fWidth;
		if (t2 < 0) t2 += 1.0f;
		const float x = (t < fWidth ? 1.0f : -1.0f) + Edge (t, dt) - Edge (t2, dt) - fMean;
		rNote.fGainNow += fRamp;
		pBuffer[i] += x * fEnv * fScale * rNote.fGainNow;
		nPhase += nStep;
	}
	rNote.nPhase = nPhase;
	rNote.fEnv = fEnv;
	rNote.fGainNow = rNote.fGain;
	if (rNote.Stage != TNote::Attack && fEnv < Silent)
	{
		rNote.Stage = TNote::Off;
	}
}

bool CToneGenerator::Render (float32_t *pBuffer, unsigned nFrames)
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
			float fBend = m_fBend * m_fBendRange;
			if (m_fBendStep > 0) fBend = truncf (fBend / m_fBendStep) * m_fBendStep;
			m_nLFO += (uint32_t) (VibratoHz / m_fSampleRate * n * 4294967296.0f);
			const float fDepth = (GetModulation () >> 16) / 127.0f;
			fBend += m_fDetune + fDepth * VibratoSemitones * sinf (m_nLFO * (6.2831853f / 4294967296.0f));
			for (unsigned i = 0; i < m_nVoices; i++)
			{
				if (m_Note[i].Stage != TNote::Off) RenderNote (m_Note[i], pBuffer + nPos, n, fBend);
			}
		}
	});
	m_SpinLock.Release ();

	const float fGain = m_fGain;			// (ramped: a fader's steps do not click)
	const float fStep = (fGain - m_fGainNow) / nFrames;
	float f = m_fGainNow;
	for (unsigned i = 0; i < nFrames; i++)
	{
		f += fStep;
		pBuffer[i] *= f;
	}
	m_fGainNow = fGain;
	return false;
}

float CToneGenerator::Level (const TNote &rNote)
{
	const float f = rNote.fEnv * rNote.fVelocity;
	return rNote.Stage != TNote::Off && f > Silent ? 14.0f + log2f (f) : 0.0f;
}

unsigned CToneGenerator::GetVoiceCount (unsigned &rDown, unsigned &rPedals)
{
	uint8_t Down[128] = { 0 };
	unsigned nSounding = 0;
	m_SpinLock.Acquire ();
	for (const TNote &rNote : m_Note)
	{
		if (rNote.Stage == TNote::Off) continue;
		nSounding++;
		if (rNote.bDown) Down[rNote.uchKey]++;
	}
	for (unsigned i = 0; i < m_nHeld; i++) Down[m_uchHeld[i]] = 1;
	rPedals = (m_bPedal[0] ? 1 : 0) | (m_bPedal[1] ? 2 : 0) | (m_bPedal[2] ? 4 : 0);
	ReplayWaiting (Down, rPedals);
	m_SpinLock.Release ();
	rDown = 0;
	for (unsigned i = 0; i < 128; i++) rDown += Down[i];
	return nSounding;
}

bool CToneGenerator::GetVoiceInfo (unsigned nVoice, int &rKey, bool &rDown, bool &rSustained,
				   bool &rSounding, float &rLevel, float &rGain, float &rPitch)
{
	if (nVoice >= m_nVoices) return false;
	Locked ([&]
	{
		const TNote &rNote = m_Note[nVoice];
		const bool bOn = rNote.Stage != TNote::Off;
		rKey = bOn ? rNote.uchKey : -1;
		rDown = bOn && rNote.bDown;
		rSustained = IsHeld (rNote);
		rSounding = bOn;
		rLevel = Level (rNote);
		rGain = rNote.fGain;
		rPitch = rNote.fOffset;
	});
	return true;
}

void CToneGenerator::GetNotes (uint8_t *pState, uint8_t *pLevel)
{
	Locked ([&]
	{
		for (const TNote &rNote : m_Note)
		{
			if (rNote.Stage == TNote::Off) continue;
			const uint8_t uchState = rNote.bDown ? 3 : IsHeld (rNote) ? 2 : 1;
			if (uchState > pState[rNote.uchKey]) pState[rNote.uchKey] = uchState;
			const uint8_t uchLevel = (uint8_t) (Level (rNote) * 16.0f);
			if (pLevel != 0 && uchLevel > pLevel[rNote.uchKey]) pLevel[rNote.uchKey] = uchLevel;
		}
	});
}

unsigned CToneGenerator::Dump (char *pBuffer, unsigned nSize)
{
	return snprintf (pBuffer, nSize, "square %d %d %d %d %d mono %d gain %d",
			 m_Voice[0], m_Voice[1], m_Voice[2], m_Voice[3], m_Voice[4], m_bMono ? 1 : 0,
			 (int) (m_fGain * 1000000.0f));
}
