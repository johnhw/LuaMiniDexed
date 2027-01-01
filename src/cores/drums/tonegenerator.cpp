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
static const float ClapLeft = 0.0035f;		// (s: a burst dies away by 1/e)
enum TWave { WaveSine, WaveTriangle, WaveSquare };
enum TSource { SourceWhite, SourceMetal, SourceCymbal };
enum TFilter { FilterOff, FilterLow, FilterBand, FilterHigh };
// Six squares as an old drum machine's cymbal has them (Hz: 205.3, 304.4, 369.6, 522.7, 540, 800), and six between and above them
static const float Metal[12] = { 1, 1.4827f, 1.8003f, 2.5460f, 2.6303f, 3.8967f, 1.3421f, 2.1137f, 3.1719f, 4.6293f, 5.4147f, 6.7901f };

CToneGenerator::CToneGenerator (const TTGSetup &rSetup)
:	CTGNotes (rSetup.nMaxNotes, rSetup.nSampleRate, rSetup.nOversampling < 2 ? 2 : rSetup.nOversampling),
	m_nRandom (0x2545F491u * (rSetup.nTG + 1) | 1)
{
	memset (m_Hit, 0, sizeof m_Hit);
	memset (m_Stroke, 0, sizeof m_Stroke);
	float Any[VoiceParams] = { 0 };			// (until Lua gives it a voice: a plain tone on every key)
	float *const pDrum = Any + ParamDrum1;
	pDrum[DrumOn] = 1, pDrum[DrumLast] = 127, pDrum[DrumPitch] = 60, pDrum[DrumTone] = 99, pDrum[DrumTime] = 75, pDrum[DrumCurve] = 70, pDrum[DrumRatio] = 1;
	LoadVoiceParams (Any);
}

// A drum with neither tone nor noise is none
bool CToneGenerator::IsThere (unsigned d) const
{
	return Of (d, DrumTone, 0, 99) >= 1 || Of (d, DrumNoise, 0, 99) >= 1;
}

// The drum that it is struck with; its own number: it is none's layer
unsigned CToneGenerator::LayerOf (unsigned d) const
{
	const unsigned n = (unsigned) Of (d, DrumLayer, 0, Drums);
	return n > 0 ? n - 1 : d;
}

// The drum that a key plays: of those that are no layer the one that begins there; else of those that reach over it the one with the fewest keys. A key
// that none has is tried an octave down, and so on, then up: so the kit comes again all over the keyboard. rKey: the key that the kit has for it
unsigned CToneGenerator::Find (unsigned nKey, uint8_t &rKey) const
{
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
				if (k >= nFirst && (k == nFirst || k <= nLast) && nKeys < nLeast && LayerOf (d) == d && IsThere (d)) nBest = d, nLeast = nKeys;
			}
			rKey = (uint8_t) k;
			if (nBest < Drums) return nBest;
		}
	}
	return Drums;
}

// One sound of note i. With no room for it the quietest of them all goes
void CToneGenerator::Strike (unsigned i, unsigned d)
{
	THit *p = &m_Hit[0];
	for (THit &r : m_Hit)
	{
		if (!r.bOn) { p = &r; break; }
		if (r.uchNote != i && (p->uchNote == i || r.fLevel < p->fLevel)) p = &r;
	}
	memset (p, 0, sizeof *p);
	p->bOn = p->bNew = true;
	p->uchNote = (uint8_t) i, p->uchDrum = (uint8_t) d;
	p->fEnv = p->fStrike = p->fCut = p->fBurst = p->fLevel = 1;
	p->nClaps = (uint8_t) Of (d, DrumClaps, 1, 6) - 1;
	p->fToClap = ClapSeconds * m_fSampleRate;
	for (unsigned n = 0; n < 12; n++) p->nMetal[n] = (n + 1) * 0x9E3779B1u;
}

void CToneGenerator::StartNote (unsigned i, bool bIdle)
{
	for (THit &r : m_Hit) if (r.uchNote == i) r.bOn = false;
	TStroke &r = m_Stroke[i];
	const unsigned nPlay = (unsigned) Param (ParamPlay, 0, Drums);
	r.fVelocity = m_Note[i].uchVelocity * (1.0f / 127.0f);
	r.bChoked = false;
	r.uchDrum = nPlay > 0 ? nPlay - 1 : Find (m_Note[i].uchKey, r.uchKey);
	if (r.uchDrum == Drums) return;
	r.uchFirst = (uint8_t) Of (r.uchDrum, DrumKey, 0, 127);
	if (nPlay > 0) r.uchKey = r.uchFirst;
	for (unsigned d = 0; d < Drums; d++) if ((d == r.uchDrum || LayerOf (d) == r.uchDrum) && IsThere (d) && Of (d, DrumOn, 0, 1) >= 1) Strike (i, d);
	if (nPlay > 0) return;				// (one drum as an instrument: its notes sound together)
	// The same one struck again takes its own place; and an open hi-hat is ended by a closed one
	const unsigned nChoke = (unsigned) Of (r.uchDrum, DrumChoke, 0, 4);
	for (unsigned k = 0; k < MaxVoices; k++)
	{
		TStroke &o = m_Stroke[k];
		if (k == i || !IsOn (k) || o.uchDrum == Drums) continue;
		if ((o.uchDrum == r.uchDrum && o.uchKey == r.uchKey) || (nChoke > 0 && nChoke == (unsigned) Of (o.uchDrum, DrumChoke, 0, 4))) o.bChoked = true;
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
// A time, 0 to 99, in seconds: 1 ms to 10 s, twice as long for each seven and a half
static inline float Seconds (float f)	{ return 0.001f * exp2f (f * (13.287712f / 99)); }

// A decay from 1 to 0 in its time, and its curve: -99 holds, then drops; 0 a straight line; 70 as a string dies away (60 dB in that
// time); 99 falls at once and has a long tail. Of an exponential e to the -c t, whose end is taken off: a multiply a step
class CDecay
{
public:
	CDecay (float fSeconds, float fCurve, float fStepSeconds, float &rTime)
	: m_rTime (rTime), m_fStep (fStepSeconds / fSeconds)
	{
		const float c = fabsf (fCurve) < 0.5f ? 0.05f : fCurve * 0.1f;
		m_fEnd = expf (-c), m_fScale = 1 / (1 - m_fEnd);
		m_fNow = expf (-c * rTime), m_fLeft = expf (-c * m_fStep);
	}
	float Next (void)
	{
		m_rTime += m_fStep;
		if (m_rTime >= 1) { m_rTime = 1; return 0; }
		m_fNow *= m_fLeft;
		const float f = (m_fNow - m_fEnd) * m_fScale;
		return f > 0 ? f : 0;
	}
private:
	float &m_rTime;
	float m_fStep, m_fNow, m_fLeft, m_fEnd, m_fScale;
};

float CToneGenerator::GetLevel (unsigned i) const
{
	float f = 0;
	for (const THit &r : m_Hit) if (r.bOn && r.uchNote == i && r.fLevel > f) f = r.fLevel;
	return f * m_Note[i].fGain;
}

void CToneGenerator::RenderHit (THit &r, float *pL, float *pR, unsigned nFrames, float fKey)
{
	const unsigned i = r.uchNote, d = r.uchDrum;
	const TNote &rNote = m_Note[i];
	const TStroke &rStroke = m_Stroke[i];
	// The pitch. In a kit the key says which drum, so a scale moves none of them; the bend, a glide and the like do
	const bool bKit = Param (ParamPlay, 0, Drums) < 1;
	const float fMoved = bKit ? fKey - KeyPitch (rNote.uchKey) + (rStroke.uchKey - rStroke.uchFirst) * Of (d, DrumTrack, 0, 100) * 0.01f : fKey - 60;
	const float fPitch = Limit (Of (d, DrumPitch, 0, 127) + Param (ParamTune, -48, 48) + fMoved, -20, 140);
	// (or a frequency that nothing else moves)
	const float fBase = Of (d, DrumFixed, 0, 1) >= 1 ? Of (d, DrumHz, 10, 16000) / m_fSampleRate : 440 / m_fSampleRate * exp2f ((fPitch - 69) * (1 / 12.0f));
	const float fBend = Of (d, DrumBend, -96, 96) * (1 / 12.0f);
	const float fIndex = 2.08f * LevelOf (Of (d, DrumMod, 0, 99)), fRatio = Of (d, DrumRatio, 0.1f, 32);	// (cycles; as the DX7's most)

	const float fPart = Part / m_fSampleRate;
	CDecay Volume (Seconds (Limit (Of (d, DrumTime, 0, 99) + Param (ParamDecay, -99, 99), 0, 110)), Of (d, DrumCurve, -99, 99), fPart, r.fTime);
	CDecay Strike (Seconds (Of (d, DrumBendTime, 0, 99)), Of (d, DrumBendCurve, -99, 99), fPart, r.fBendTime);
	CDecay Sweep (Seconds (Of (d, DrumSweepTime, 0, 99)), Of (d, DrumSweepCurve, -99, 99), fPart, r.fSweepTime);
	const float fBurstLeft = expf (-fPart / ClapLeft);
	const float fTone = LevelOf (Of (d, DrumTone, 0, 99)), fNoise = LevelOf (Of (d, DrumNoise, 0, 99)) * exp2f (Param (ParamNoise, -48, 24) * (1 / 6.0206f));
	const unsigned nWave = (unsigned) Of (d, DrumWave, 0, 2), nFilter = (unsigned) Of (d, DrumFilter, 0, 3), nSource = (unsigned) Of (d, DrumSource, 0, 2);
	const unsigned nMetals = nSource == SourceCymbal ? 12 : 6;

	// The filter (Andrew Simper's state variable one); the resonance: 99 a peak of 30 dB, and noise is as loud all the same
	const float fCutoff = Of (d, DrumCutoff, 0, 136), fSweep = Of (d, DrumSweep, -136, 136);
	const float k = 1.4142f * exp2f (Of (d, DrumResonance, 0, 99) * (-5.5f / 99));
	const float fFiltered = nFilter == FilterBand ? k * sqrtf (1.4142f / k) : sqrtf (k * (1 / 1.4142f));
	float a1 = 0, a2 = 0, a3 = 0;
	auto Tune = [&] (float fEnv)
	{
		const float fAt = fminf (440 / m_fSampleRate * exp2f ((Limit (fCutoff + fSweep * fEnv, 0, 140) - 69) * (1 / 12.0f)), 0.45f);
		const float g = tanf (3.14159265f * fAt);
		a1 = 1 / (1 + g * (g + k)), a2 = g * a1, a3 = g * a2;
	};
	if (nFilter != FilterOff && fSweep == 0) Tune (0);
	// (as white noise it is as loud at every rate that it is made at)
	const float fWhite = 0.4f * sqrtf (m_fSampleRate * (1 / 96000.0f));
	const float fSource = fNoise * (nSource == SourceWhite ? fWhite : nSource == SourceMetal ? 0.7f : 0.5f);
	uint32_t nMetal[12];
	for (unsigned n = 0; n < 12; n++) nMetal[n] = (uint32_t) (fminf (fBase * Metal[n], 0.49f) * 4294967296.0f);

	// How loud, and to which side
	const float fDrive = Of (d, DrumDrive, 0, 99), fHard = 1 + fDrive * fDrive * (30.0f / 9801), fEven = 1 / Bend (fHard);
	const float fSoft = (1 - rStroke.fVelocity) * Of (d, DrumVelocity, 0, 7) * 6;		// (dB, at the softest: 7 is 42)
	const float fLevel = exp2f ((Of (d, DrumLevel, -48, 24) + Param (ParamLevel, -48, 24) - fSoft) * (1 / 6.0206f)), fGain = HitLevel * rNote.fGain * fLevel;
	const float a = (1 + Of (d, DrumPan, -100, 100) * 0.01f) * 0.78539816f;
	const float To[2] = { fGain * 1.4142f * cosf (a), fGain * 1.4142f * sinf (a) };
	if (r.bNew)
	{
		r.bNew = false;
		r.fGain[0] = To[0], r.fGain[1] = To[1];
		r.fStep = fminf (fBase * exp2f (fBend), 0.45f);
	}
	const float GainStep[2] = { (To[0] - r.fGain[0]) / nFrames, (To[1] - r.fGain[1]) / nFrames };
	// (a key let go ends it only if the kit says so)
	const bool bLetGo = rNote.State == NoteReleased && Param (ParamGate, 0, 1) >= 1;
	const float fCutLeft = bLetGo ? expf (-fPart / 0.011f) : 1, fCutStep = rStroke.bChoked || Of (d, DrumOn, 0, 1) < 1 ? fPart / 0.003f : 0;

	for (unsigned nFrom = 0; nFrom < nFrames; nFrom += Part)
	{
		// Straight lines to where each is at the end of this part
		const float fStrike = Strike.Next ();
		const float fStep1 = fminf (fBase * exp2f (fBend * fStrike), 0.45f), fStepMore = (fStep1 - r.fStep) * (1.0f / Part);
		float fStep = r.fStep, fIndexNow = fIndex * r.fStrike;
		const float fIndexMore = fIndex * (fStrike - r.fStrike) * (1.0f / Part);
		if (nFilter != FilterOff && fSweep != 0) Tune (Sweep.Next ());
		float fFrom = r.fEnv * r.fBurst * r.fCut;
		if (r.nClaps > 0)
		{
			r.fBurst *= fBurstLeft;
			if ((r.fToClap -= Part) < 0) r.nClaps--, r.fToClap += ClapSeconds * m_fSampleRate, fFrom = r.fCut, r.fBurst = 1;
		}
		else r.fEnv = Volume.Next ();
		r.fCut = fmaxf (r.fCut * fCutLeft - fCutStep, 0);
		float fEnv = fFrom;
		const float fEnvMore = (r.fEnv * r.fBurst * r.fCut - fFrom) * (1.0f / Part);

		float X[Part] = { 0 };
		if (fTone > 0) for (float &x : X)
		{
			uint32_t n = r.nPhase;
			r.nPhase += (uint32_t) (fStep * 4294967296.0f);
			r.nMod += (uint32_t) (int64_t) (fStep * fRatio * 4294967296.0f);
			if (fIndex > 0) n += (uint32_t) (int64_t) (Sine (r.nMod) * fIndexNow * 4294967296.0f);
			const float y = nWave == WaveSine ? Sine (n)
				: nWave == WaveTriangle ? 1 - 4 * fabsf ((int32_t) (n - 0x40000000u) * (1.0f / 4294967296.0f))
				: 0.7f * ((int32_t) n >= 0 ? 1.0f : -1.0f) + 0.7f * (Round (n, fStep) - Round (n + 0x80000000u, fStep));
			x = y * fTone;
			fStep += fStepMore;
			fIndexNow += fIndexMore;
		}
		if (fNoise > 0) for (float &x : X)
		{
			float y = 0;
			if (nSource != SourceMetal)
			{
				m_nRandom = m_nRandom * 1664525u + 1013904223u;
				y = (int32_t) m_nRandom * (1.0f / 1073741824.0f);
			}
			if (nSource != SourceWhite)
			{
				int n = 0;
				for (unsigned m = 0; m < nMetals; m++) n += (int32_t) (r.nMetal[m] += nMetal[m]) >> 31;
				y = y * (0.5f * fWhite) + (n + (int) nMetals / 2);		// (a cymbal: some of the white in it, which hides the pitches)
			}
			x += y * fSource;
		}
		if (nFilter != FilterOff) for (float &x : X)
		{
			const float v3 = x - r.z2, v1 = a1 * r.z1 + a2 * v3, v2 = r.z2 + a2 * r.z1 + a3 * v3;
			r.z1 = 2 * v1 - r.z1, r.z2 = 2 * v2 - r.z2;
			x = fFiltered * (nFilter == FilterLow ? v2 : nFilter == FilterBand ? v1 : x - k * v1 - v2);
		}
		for (float &x : X) x *= fEnv, fEnv += fEnvMore;
		if (fDrive >= 1) for (float &x : X) x = Bend (x * fHard) * fEven;
		for (unsigned n = 0; n < Part; n++)
		{
			pL[nFrom + n] += X[n] * (r.fGain[0] + GainStep[0] * (nFrom + n + 1));
			pR[nFrom + n] += X[n] * (r.fGain[1] + GainStep[1] * (nFrom + n + 1));
		}
		r.fStep = fStep1, r.fStrike = fStrike;
	}
	r.fGain[0] = To[0], r.fGain[1] = To[1];
	const float fNow = r.fEnv * r.fCut * fmaxf (fTone, fNoise);
	r.fLevel = fNow * fLevel;
	if (fNow < Silent && (r.nClaps == 0 || r.fCut < Silent)) r.bOn = false;
}

void CToneGenerator::RenderBlock (float *pOut, unsigned nStride, unsigned nFrames)
{
	const float fShared = SharedPitch ();
	bool bSounds[MaxVoices] = { false };
	float Key[MaxVoices];				// (once for a note, whatever its layers: a glide goes on by it)
	for (unsigned i = 0; i < MaxVoices; i++) Key[i] = IsOn (i) ? NotePitch (i, fShared, nFrames) + Vibrato (i) : 0;
	for (THit &r : m_Hit)
	{
		if (!r.bOn) continue;
		if (!IsOn (r.uchNote)) { r.bOn = false; continue; }
		RenderHit (r, pOut, pOut + nStride, nFrames, Key[r.uchNote]);
		bSounds[r.uchNote] |= r.bOn;
	}
	for (unsigned i = 0; i < MaxVoices; i++) if (IsOn (i) && !bSounds[i]) End (i);
}

unsigned CToneGenerator::Dump (char *pBuffer, unsigned nSize)
{
	bool On[Drums] = { false };
	Locked ([&] { for (const THit &r : m_Hit) if (r.bOn) On[r.uchDrum] = true; });
	unsigned n = snprintf (pBuffer, nSize, "drums play %g, sounding", (double) m_fParam[ParamPlay]);
	for (unsigned d = 0; d < Drums && n < nSize; d++) if (On[d]) n += snprintf (pBuffer + n, nSize - n, " %u", d + 1);
	return n < nSize ? n : nSize;
}

SYNTH_CORE (drums)

}
