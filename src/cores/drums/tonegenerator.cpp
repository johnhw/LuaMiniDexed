//
// tonegenerator.cpp (the core drums)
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

namespace drums
{

static const float HitLevel = 0.4f;
static const float Silent = 3e-5f;		// (-90 dB)
static const float ClapSeconds = 0.011f;	// from one burst to the next
enum TWave { WaveSine, WaveTriangle, WaveSquare };
enum TSource { SourceWhite, SourceMetal };
enum TFilter { FilterOff, FilterLow, FilterBand, FilterHigh };
// A cymbal's six squares, as an old drum machine has them (Hz: 205.3, 304.4, 369.6, 522.7, 540, 800)
static const float Metal[6] = { 1, 1.4827f, 1.8003f, 2.5460f, 2.6303f, 3.8967f };

const char *const CToneGenerator::KitParamName[ParamDrums] = { "play", "gate", "tune", "decay", "noise", "level" };
const char *const CToneGenerator::DrumParamName[DrumParams] =
{
	"key", "last", "choke",
	"wave", "pitch", "track", "bend", "strike_rate", "ratio", "mod", "tone", "tone_rate",
	"source", "noise", "noise_rate", "claps", "filter", "cutoff", "resonance",
	"drive", "velocity", "level", "pan",
};

const char *CToneGenerator::GetParamName (unsigned n)
{
	if (n < ParamDrums) return KitParamName[n];
	if (n >= ParamCount) return 0;
	static char Name[Drums * DrumParams][20];	// (core 0 alone asks)
	n -= ParamDrums;
	if (Name[n][0] == 0) snprintf (Name[n], sizeof Name[n], "drum%u.%s", n / DrumParams + 1, DrumParamName[n % DrumParams]);
	return Name[n];
}

CToneGenerator::CToneGenerator (unsigned nMaxNotes, unsigned nSampleRate, unsigned nOversampling,
				unsigned nTG, unsigned nType)
:	CTGNotes (nMaxNotes, nSampleRate, nOversampling < 2 ? 2 : nOversampling),
	m_nRandom (0x2545F491u * (nTG + 1) | 1)
{
	memset (m_Hit, 0, sizeof m_Hit);
	float Any[VoiceParams] = { 0 };			// (until Lua gives it a voice: a plain tone on every key)
	Any[ParamDrums + DrumLast] = 127, Any[ParamDrums + DrumPitch] = 60, Any[ParamDrums + DrumTone] = 99, Any[ParamDrums + DrumToneRate] = 40;
	LoadVoiceParams (Any);
}

// The drum that a key plays: the one that begins there; else of those that reach over it the one with the fewest keys. A key that none has is
// tried an octave down, and so on, then up: so the kit comes again all over the keyboard
unsigned CToneGenerator::Find (unsigned nKey, uint8_t &rKey) const
{
	const unsigned nPlay = (unsigned) Param (ParamPlay, 0, Drums);
	rKey = nKey;
	if (nPlay > 0) return nPlay - 1;
	for (int nWay = -12; nWay <= 12; nWay += 24)
	{
		for (int k = nKey; k >= 0 && k < 128; k += nWay)
		{
			unsigned nBest = Drums;
			int nLeast = 1000;
			for (unsigned d = 0; d < Drums; d++)
			{
				const int nFirst = (int) Of (d, DrumKey, 0, 127), nLast = (int) Of (d, DrumLast, 0, 127);
				const int nKeys = k == nFirst ? 0 : nLast - nFirst;
				if (k >= nFirst && (k == nFirst || k <= nLast) && nKeys < nLeast) nBest = d, nLeast = nKeys;
			}
			rKey = (uint8_t) k;
			if (nBest < Drums) return nBest;
		}
	}
	return Drums;
}

void CToneGenerator::StartNote (unsigned i, bool bIdle)
{
	THit &r = m_Hit[i];
	memset (&r, 0, sizeof r);
	r.uchDrum = (uint8_t) Find (m_Note[i].uchKey, r.uchKey);
	r.bNew = true;
	r.fTone = r.fNoise = r.fStrike = r.fCut = 1;
	r.fVelocity = m_Note[i].uchVelocity * (1.0f / 127.0f);
	if (r.uchDrum == Drums) return;
	r.nClaps = (uint8_t) Of (r.uchDrum, DrumClaps, 1, 6) - 1;
	r.fToClap = ClapSeconds * m_fSampleRate;
	for (unsigned n = 0; n < 6; n++) r.nMetal[n] = (n + 1) * 0x9E3779B1u;
	if (Param (ParamPlay, 0, Drums) >= 1) return;	// (one drum as an instrument: its notes sound together)
	// The same one struck again takes its own place; and an open hi-hat is ended by a closed one
	const unsigned nChoke = (unsigned) Of (r.uchDrum, DrumChoke, 0, 4);
	for (unsigned k = 0; k < MaxVoices; k++)
	{
		if (k == i || !IsOn (k) || m_Hit[k].uchDrum == Drums) continue;
		if (   (m_Hit[k].uchDrum == r.uchDrum && m_Hit[k].uchKey == r.uchKey)
		    || (nChoke > 0 && nChoke == (unsigned) Of (m_Hit[k].uchDrum, DrumChoke, 0, 4))) m_Hit[k].bChoked = true;
	}
}

// (mono: in a kit another key is another drum, or a tom of another pitch, and is struck; one drum alone goes on, as a bass does)
void CToneGenerator::LegatoNote (unsigned i)
{
	if (Param (ParamPlay, 0, Drums) < 1) StartNote (i, false);
}

// A cosine, of a phase of 32 bits: to 4 parts in a million
static inline float Cosine (uint32_t nPhase)
{
	const float s = 6.2831853f * (0.25f - fabsf ((int32_t) nPhase * (1.0f / 4294967296.0f))), q = s * s;
	return s * (1 - q * (1.0f / 6 - q * (1.0f / 120 - q * (1.0f / 5040 - q * (1.0f / 362880)))));
}
static inline float Sine (uint32_t nPhase)	{ return Cosine (nPhase - 0x40000000u); }
// What rounds a step at phase 0, where the phase goes on by fStep a frame (polyBLEP)
static inline float Round (uint32_t nPhase, float fStep)
{
	const float p = (int32_t) nPhase * (1.0f / 4294967296.0f);
	if (p >= 0 && p < fStep) { const float t = p / fStep; return t + t - t * t - 1; }
	if (p < 0 && p > -fStep) { const float t = p / fStep; return t * t + t + t + 1; }
	return 0;
}
// Bent, and never over 1: a straight line for what is soft
static inline float Bend (float x)	{ x = x > 1.5f ? 1.5f : x < -1.5f ? -1.5f : x; return x - x * x * x * (4.0f / 27.0f); }

// 0.75 dB a step, as a DX7's output level; 0 is none
static inline float LevelOf (float f)	{ return f < 1 ? 0 : exp2f ((f - 99) * 0.125f); }
// A rate, 0 to 99, as what is left after nFrames: 60 dB down in 30 s at 0, in 4 ms at 99
static inline float Decay (float fRate, float fFrames, float fSampleRate)
{
	return exp2f (-9.9657843f * fFrames / (fSampleRate * 0.004f * exp2f ((99 - fRate) * (1 / 7.7f))));
}

float CToneGenerator::GetLevel (unsigned i) const
{
	const THit &r = m_Hit[i];
	if (r.uchDrum == Drums) return 0;
	return fmaxf (LevelOf (Of (r.uchDrum, DrumTone, 0, 99)) * r.fTone, LevelOf (Of (r.uchDrum, DrumNoise, 0, 99)) * r.fNoise) * r.fCut * r.fVelocity * m_Note[i].fGain;
}

void CToneGenerator::RenderHit (unsigned i, float *pL, float *pR, unsigned nFrames, float fShared)
{
	THit &r = m_Hit[i];
	const TNote &rNote = m_Note[i];
	const unsigned d = r.uchDrum;
	if (d == Drums)
	{
		End (i);
		return;
	}
	// The pitch. In a kit the key says which drum, so a scale moves none of them; the bend, a glide and the like do
	const bool bKit = Param (ParamPlay, 0, Drums) < 1;
	const float fKey = NotePitch (i, fShared, nFrames) + Vibrato (i);
	const float fMoved = bKit ? fKey - KeyPitch (rNote.uchKey) + (r.uchKey - Of (d, DrumKey, 0, 127)) * Of (d, DrumTrack, 0, 100) * 0.01f : fKey - 60;
	const float fPitch = Limit (Of (d, DrumPitch, 0, 127) + Param (ParamTune, -48, 48) + fMoved, -20, 140);
	const float fBase = 440 / m_fSampleRate * exp2f ((fPitch - 69) * (1 / 12.0f));
	const float fBend = Of (d, DrumBend, -96, 96) * (1 / 12.0f);
	const float fIndex = 2.08f * LevelOf (Of (d, DrumMod, 0, 99)), fRatio = Of (d, DrumRatio, 0.1f, 32);	// (cycles; as the DX7's most)

	const float fLonger = Param (ParamDecay, -99, 99);
	auto Left = [&] (unsigned n) { return Decay (Limit (Of (d, n, 0, 99) - fLonger, 0, 99), Part, m_fSampleRate); };
	const float fToneLeft = Left (DrumToneRate), fNoiseLeft = Left (DrumNoiseRate);
	const float fStrikeLeft = Decay (Of (d, DrumStrikeRate, 0, 99), Part, m_fSampleRate), fBurstLeft = Decay (82, Part, m_fSampleRate);
	const float fTone = LevelOf (Of (d, DrumTone, 0, 99)), fNoise = LevelOf (Of (d, DrumNoise, 0, 99)) * exp2f (Param (ParamNoise, -48, 24) * (1 / 6.0206f));
	const unsigned nWave = (unsigned) Of (d, DrumWave, 0, 2), nFilter = (unsigned) Of (d, DrumFilter, 0, 3);
	const bool bMetal = Of (d, DrumSource, 0, 1) >= 1;

	// The noise's filter (Andrew Simper's state variable one); the resonance: 99 a peak of 30 dB, and as loud all the same
	const float fHz = fminf (440 * exp2f ((Of (d, DrumCutoff, 0, 136) - 69) * (1 / 12.0f)), 0.45f * m_fSampleRate);
	const float g = tanf (3.14159265f * fHz / m_fSampleRate), k = 1.4142f * exp2f (Of (d, DrumResonance, 0, 99) * (-5.5f / 99));
	const float a1 = 1 / (1 + g * (g + k)), a2 = g * a1, a3 = g * a2, fFiltered = nFilter == FilterBand ? k * sqrtf (1.4142f / k) : sqrtf (k * (1 / 1.4142f));
	// (as white noise it is as loud at every rate that it is made at)
	const float fSource = bMetal ? 0.7f : 0.4f * sqrtf (m_fSampleRate * (1 / 96000.0f));
	uint32_t nMetal[6];
	for (unsigned n = 0; n < 6; n++) nMetal[n] = (uint32_t) (fminf (fBase * Metal[n], 0.49f) * 4294967296.0f);

	// How loud, and to which side
	const float fDrive = Of (d, DrumDrive, 0, 99), fHard = 1 + fDrive * fDrive * (30.0f / 9801), fEven = 1 / Bend (fHard);
	const float fSoft = (1 - r.fVelocity) * Of (d, DrumVelocity, 0, 7) * 6;		// (dB, at the softest: 7 is 42)
	const float fGain = HitLevel * rNote.fGain * exp2f ((Of (d, DrumLevel, -48, 24) + Param (ParamLevel, -48, 24) - fSoft) * (1 / 6.0206f));
	const float a = (1 + Of (d, DrumPan, -100, 100) * 0.01f) * 0.78539816f;
	const float To[2] = { fGain * 1.4142f * cosf (a), fGain * 1.4142f * sinf (a) };
	if (r.bNew)
	{
		r.bNew = false;
		r.fGain[0] = To[0], r.fGain[1] = To[1];
		r.fStep = fBase * exp2f (fBend);
	}
	const float GainStep[2] = { (To[0] - r.fGain[0]) / nFrames, (To[1] - r.fGain[1]) / nFrames };
	// (a key let go ends it only if the kit says so)
	const bool bLetGo = rNote.State == NoteReleased && Param (ParamGate, 0, 1) >= 1;
	const float fCutLeft = bLetGo ? Decay (66, Part, m_fSampleRate) : 1, fCutStep = r.bChoked ? Part / (0.003f * m_fSampleRate) : 0;

	for (unsigned nFrom = 0; nFrom < nFrames; nFrom += Part)
	{
		// Straight lines to where each is at the end of this part
		const float fStrike = r.fStrike * fStrikeLeft;
		const float fStep1 = fminf (fBase * exp2f (fBend * fStrike), 0.45f), fStepMore = (fStep1 - r.fStep) * (1.0f / Part);
		float fStep = r.fStep, fIndexNow = fIndex * r.fStrike;
		const float fIndexMore = fIndex * (fStrike - r.fStrike) * (1.0f / Part);
		if (r.nClaps > 0 && (r.fToClap -= Part) < 0) r.nClaps--, r.fToClap += ClapSeconds * m_fSampleRate, r.fNoise = 1;
		const float fTone1 = r.fTone * fToneLeft, fNoise1 = r.fNoise * (r.nClaps > 0 ? fBurstLeft : fNoiseLeft);
		const float fCut1 = fmaxf (r.fCut * fCutLeft - fCutStep, 0);
		float fT = fTone * r.fTone * r.fCut, fN = fNoise * fSource * r.fNoise * r.fCut;
		const float fTMore = (fTone * fTone1 * fCut1 - fT) * (1.0f / Part), fNMore = (fNoise * fSource * fNoise1 * fCut1 - fN) * (1.0f / Part);
		float X[Part] = { 0 };
		if (fTone > 0 && r.fTone > Silent)
		{
			for (float &x : X)
			{
				uint32_t n = r.nPhase;
				r.nPhase += (uint32_t) (fStep * 4294967296.0f);
				r.nMod += (uint32_t) (int64_t) (fStep * fRatio * 4294967296.0f);
				if (fIndex > 0) n += (uint32_t) (int64_t) (Sine (r.nMod) * fIndexNow * 4294967296.0f);
				const float y = nWave == WaveSine ? Sine (n)
					: nWave == WaveTriangle ? 1 - 4 * fabsf ((int32_t) (n - 0x40000000u) * (1.0f / 4294967296.0f))
					: 0.7f * ((int32_t) n >= 0 ? 1.0f : -1.0f) + 0.7f * (Round (n, fStep) - Round (n + 0x80000000u, fStep));
				x = y * fT;
				fT += fTMore;
				fStep += fStepMore;
				fIndexNow += fIndexMore;
			}
		}
		if (fNoise > 0 && (r.fNoise > Silent || r.nClaps > 0))
		{
			for (float &x : X)
			{
				float y;
				if (bMetal)
				{
					int n = 0;
					for (unsigned m = 0; m < 6; m++) n += (int32_t) (r.nMetal[m] += nMetal[m]) >> 31;
					y = n + 3;
				}
				else
				{
					m_nRandom = m_nRandom * 1664525u + 1013904223u;
					y = (int32_t) m_nRandom * (1.0f / 1073741824.0f);
				}
				if (nFilter != FilterOff)
				{
					const float v3 = y - r.z2, v1 = a1 * r.z1 + a2 * v3, v2 = r.z2 + a2 * r.z1 + a3 * v3;
					r.z1 = 2 * v1 - r.z1, r.z2 = 2 * v2 - r.z2;
					y = fFiltered * (nFilter == FilterLow ? v2 : nFilter == FilterBand ? v1 : y - k * v1 - v2);
				}
				x += y * fN;
				fN += fNMore;
			}
		}
		if (fDrive >= 1) for (float &x : X) x = Bend (x * fHard) * fEven;
		for (unsigned n = 0; n < Part; n++)
		{
			pL[nFrom + n] += X[n] * (r.fGain[0] + GainStep[0] * (nFrom + n + 1));
			pR[nFrom + n] += X[n] * (r.fGain[1] + GainStep[1] * (nFrom + n + 1));
		}
		r.fStep = fStep1, r.fStrike = fStrike, r.fTone = fTone1, r.fNoise = fNoise1, r.fCut = fCut1;
	}
	r.fGain[0] = To[0], r.fGain[1] = To[1];
	if (((fTone * r.fTone < Silent) && (fNoise * r.fNoise < Silent && r.nClaps == 0)) || r.fCut < Silent) End (i);
}

void CToneGenerator::RenderBlock (float *pOut, unsigned nStride, unsigned nFrames)
{
	const float fShared = SharedPitch ();
	for (unsigned i = 0; i < MaxVoices; i++) if (IsOn (i)) RenderHit (i, pOut, pOut + nStride, nFrames, fShared);
}

unsigned CToneGenerator::Dump (char *pBuffer, unsigned nSize)
{
	return snprintf (pBuffer, nSize, "drums play %g, drum 1 at %g", (double) m_fParam[ParamPlay], (double) m_fParam[ParamDrums + DrumPitch]);
}

SYNTH_CORE (drums)

}
