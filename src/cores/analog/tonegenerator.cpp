//
// tonegenerator.cpp (the core analog)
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

namespace analog
{

static const float Quietest = -48;		// an oscillator, the ring or the noise at this level, dB, is off
static const float WheelCutoff = 48;		// what the controllers add to the cutoff at the most, semitones
static const float FilterLevel = 0.4f;		// what an oscillator at 0 dB is in the filter: 1 is as far as it goes
static const float MeanHz = 5;			// what is slower is taken off before the filter: no thump of a wave that leans

const char *const CToneGenerator::VoiceParamName[ParamCount] =
{
	"osc1.wave", "osc1.width", "osc1.coarse", "osc1.fine", "osc1.track", "osc1.level", "osc1.stack", "osc1.spread",
	"osc2.wave", "osc2.width", "osc2.coarse", "osc2.fine", "osc2.track", "osc2.level", "osc2.stack", "osc2.spread",
	"mod", "sync", "ring", "noise", "key_sync", "drift",
	"coarse", "fine", "level",
	"filter.type", "filter.cutoff", "filter.resonance", "filter.drive", "filter.track", "filter.velocity",
};

CToneGenerator::CToneGenerator (unsigned nMaxNotes, unsigned nSampleRate, unsigned nOversampling,
				unsigned nTG, unsigned nType)
:	CTGNotes (nMaxNotes, nSampleRate, nOversampling < 2 ? 2 : nOversampling),
	m_nRandom (0x2545F491u * (nTG + 1) | 1),
	m_nNoise ((U4) { 0x9E3779B9u, 0x7F4A7C15u, 0xF39CC060u, 0x5CEDC834u } ^ m_nRandom)
{
	memset (m_Analog, 0, sizeof m_Analog);
	float Any[VoiceParams] = { 0 };			// (until Lua gives it a voice)
	Any[OscWave] = WaveSaw;
	Any[OscWidth] = Any[OscParams + OscWidth] = 50, Any[OscTrack] = Any[OscParams + OscTrack] = 1;
	Any[OscStack] = Any[OscParams + OscStack] = 1;
	Any[ParamRing] = Any[ParamNoise] = Quietest, Any[ParamCutoff] = 135;
	CDX7Notes::Init (Any + ParamCount);
	LoadVoiceParams (Any);
}

float CToneGenerator::Random (void)
{
	m_nRandom ^= m_nRandom << 13, m_nRandom ^= m_nRandom >> 17, m_nRandom ^= m_nRandom << 5;
	return (int32_t) m_nRandom * (1.0f / 2147483648.0f);
}

void CToneGenerator::StartNote (unsigned i, bool bIdle)
{
	TAnalog &r = m_Analog[i];
	r.fVelocity = m_Note[i].uchVelocity * (1.0f / 127.0f);
	for (float &rDrift : r.fDrift) rDrift = Random ();
	if (!bIdle) return;
	memset (r.f, 0, sizeof r.f);
	r.bFresh = true;
	const bool bKeySync = m_fParam[ParamKeySync] >= 0.5f;
	for (unsigned n = 0; n < 2; n++) for (unsigned k = 0; k < MostStack; k++)
	{
		// (started together, a stack is not one loud wave: each has a place of its own)
		const float f = bKeySync ? k * 0.618034f : 0.5f + 0.5f * Random ();
		r.f[Phase + n * MostStack + k] = f - floorf (f);
	}
}

static inline float Decibels (float f)	{ return f == 0 ? 1 : exp2f (f * (1 / 6.0206f)); }	// (0 is usual)

// Where note i is to be at the end of this block. fShared: the semitones that all have
void CToneGenerator::SetNote (unsigned i, unsigned nFrames, float fShared)
{
	TAnalog &r = m_Analog[i];
	const TNote &rNote = m_Note[i];
	float *const To = r.To;
	const float fKey = NotePitch (i, fShared, nFrames);
	const float *p = NoteParams (i);		// (what moves this note alone is in these)
	const float fAll = Limit (p[ParamCoarse], -96, 96) + Limit (p[ParamFine], -1200, 1200) * 0.01f + Vibrato (i);
	const float fDrift = Limit (p[ParamDrift], 0, 100) * 0.01f;
	for (unsigned n = 0; n < 2; n++)
	{
		const float *o = p + n * OscParams;
		const float fPitch =   (m_fParam[n * OscParams + OscTrack] >= 0.5f ? fKey : 60 + fShared + rNote.fOffset) + fAll
				     + Limit (o[OscCoarse], -96, 96) + Limit (o[OscFine], -1200, 1200) * 0.01f + r.fDrift[n] * fDrift;
		r.fStep[n] = fminf (Hz (Limit (fPitch, -40, 150)) / m_fSampleRate, 0.4f);
		To[Width + n] = Limit (o[OscWidth], 1, 99) * 0.01f;
		To[Level1 + n] = o[OscLevel] > Quietest ? Decibels (fminf (o[OscLevel], 6)) : 0;
	}
	To[Ring] = p[ParamRing] > Quietest ? Decibels (fminf (p[ParamRing], 6)) : 0;
	To[Noise] = p[ParamNoise] > Quietest ? Decibels (fminf (p[ParamNoise], 6)) : 0;
	// As an operator's output level: 99 is 2 turns either way, every 8 steps less half of it
	const float fPush = Limit (p[ParamPush], 0, 99);
	To[Push] = fPush < 1 ? fPush * 0.00041f : 2 * exp2f ((fPush - 99) * (1 / 8.0f));

	// The filter
	const unsigned nType = (unsigned) Param (ParamFilterType, 0, Filters - 1);
	if (nType == FilterOff) To[Out] = 1;		// (the rest as it was)
	else
	{
		const float fPitch = fKey + fAll;
		const float fCutoff =   Limit (p[ParamCutoff], -136, 272) + (fPitch - 60) * Limit (p[ParamTrack], 0, 100) * 0.01f
				      + (r.fVelocity - 1) * Limit (p[ParamFilterVelocity], 0, 99) * (72.0f / 99.0f) + Sourced (SourceEGBias) * WheelCutoff;
		const float g = tanf (3.1415927f * fminf (Hz (Limit (fCutoff, 0, 136)) / m_fSampleRate, 0.45f));
		const float G = g / (1 + g);
		const float fBack = Limit (p[ParamResonance], 0, 99) * (4.6f / 99.0f);
		const float fDrive = Limit (p[ParamDrive], 0, 99) * (36.0f / 99.0f);
		To[Coeff] = G;
		To[Back] = fBack;
		To[Solve] = 1 / (1 + fBack * G * G * G * G);
		// (what comes back takes from the lows: half of that is made good)
		To[In] = FilterLevel * Decibels (fDrive) * (nType == FilterLow12 || nType == FilterLow24 ? 1 + 0.5f * fBack : 1);
		To[Out] = 1 / FilterLevel * Decibels (-0.25f * fDrive);
	}

	To[Gain] = NoteLevel * EnvelopeLevel (i) * Decibels (Limit (p[ParamLevel], -96, 24)) * rNote.fGain;
	if (r.bFresh)
	{
		memcpy (r.f + Ramped, To + Ramped, (Gain - Ramped) * sizeof *To);	// (all but the gain is there at once)
		r.bFresh = false;
	}
}

// Four notes' blocks: fewer, and the other lanes are silent
struct CToneGenerator::TFour
{
	V4 Is[States], Step[States];
	V4 fStep[2];
	TLadder Ladder;
	V4 Sound[Slice];
	TAnalog *pNote[Lanes];

	TFour (TAnalog *const *ppNote, unsigned nNotes, unsigned nFrames)
	{
		for (unsigned l = 0; l < Lanes; l++)
		{
			const TAnalog &r = *ppNote[l < nNotes ? l : 0];
			pNote[l] = l < nNotes ? ppNote[l] : 0;
			for (unsigned s = 0; s < States; s++) Is[s][l] = r.f[s];
			for (unsigned s = Ramped; s < States; s++) Step[s][l] = (r.To[s] - r.f[s]) / nFrames;
			for (unsigned n = 0; n < 2; n++) fStep[n][l] = r.fStep[n];
			if (l >= nNotes) Is[Gain][l] = Step[Gain][l] = 0;
		}
		for (unsigned n = 0; n < 4; n++) Ladder.s[n] = Is[Stage + n];
		Ladder.G = Is[Coeff], Ladder.GStep = Step[Coeff], Ladder.k = Is[Back], Ladder.kStep = Step[Back];
		Ladder.fSolve = Is[Solve], Ladder.fSolveStep = Step[Solve], Ladder.fIn = Is[In], Ladder.fInStep = Step[In];
		Ladder.pSound = Sound;
	}
	void Keep (void)
	{
		for (unsigned n = 0; n < 4; n++) Is[Stage + n] = Ladder.s[n];
		for (unsigned l = 0; l < Lanes && pNote[l] != 0; l++)
		{
			for (unsigned s = 0; s < Ramped; s++) pNote[l]->f[s] = Is[s][l];
			for (unsigned s = Ramped; s < States; s++) pNote[l]->f[s] = pNote[l]->To[s];
		}
	}
};

// (called by name, not through a pointer, which tools/audiopath.py could not follow)
template <bool bPush, bool bSync, bool bTell> static void DoWave (unsigned nWave, TOsc &r, V4 *pOut, const V4 *pPush, V4 *pWraps, unsigned nFrames)
{
	switch (nWave)
	{
	case WaveSine:		Oscillate<WaveSine, bPush, bSync, bTell> (r, pOut, pPush, pWraps, pWraps, nFrames); break;
	case WaveTriangle:	Oscillate<WaveTriangle, bPush, bSync, bTell> (r, pOut, pPush, pWraps, pWraps, nFrames); break;
	case WavePulse:		Oscillate<WavePulse, bPush, bSync, bTell> (r, pOut, pPush, pWraps, pWraps, nFrames); break;
	default:		Oscillate<WaveSaw, bPush, bSync, bTell> (r, pOut, pPush, pWraps, pWraps, nFrames);	// (off too: its wraps alone are wanted)
	}
}

// A slice of four notes, as it goes into the filter
void CToneGenerator::Sound (TFour &r, unsigned nFrames)
{
	V4 Made[2][Slice], PushBy[Slice], Wraps[Slice];
	const bool bSync = m_fParam[ParamSync] >= 0.5f;
	bool bPush = false;
	for (unsigned l = 0; l < Lanes; l++) bPush = bPush || r.Is[Push][l] != 0 || r.Step[Push][l] != 0;
	for (unsigned n = 2; n-- > 0;)			// (the second first: the first is moved by it)
	{
		const unsigned nWave = (unsigned) Param (n * OscParams + OscWave, 0, Waves - 1);
		memset (Made[n], 0, nFrames * sizeof (V4));
		if (nWave == WaveOff && (n == 0 || !bSync))
		{
			if (n == 1) bPush = false, r.Is[Pushed] = All (0);
			continue;
		}
		const unsigned nStack = (unsigned) Param (n * OscParams + OscStack, 1, MostStack);
		V4 fHold = All (0);
		const V4 fWidth = r.Is[Width + n], fWidthStep = r.Step[Width + n];
		for (unsigned k = 0; k < nStack; k++)
		{
			TOsc Osc = { r.Is[Phase + n * MostStack + k], analog::Least (r.fStep[n] * m_fSpread[n][k], All (0.45f)), fWidth, fWidthStep, All (0) };
			if (n == 1 && bSync && k == 0) DoWave<false, false, true> (nWave, Osc, Made[n], PushBy, Wraps, nFrames);
			else if (n == 1 || (!bPush && !bSync)) DoWave<false, false, false> (nWave, Osc, Made[n], PushBy, Wraps, nFrames);
			else if (bPush && bSync) DoWave<true, true, false> (nWave, Osc, Made[n], PushBy, Wraps, nFrames);
			else if (bPush) DoWave<true, false, false> (nWave, Osc, Made[n], PushBy, Wraps, nFrames);
			else DoWave<false, true, false> (nWave, Osc, Made[n], PushBy, Wraps, nFrames);
			r.Is[Phase + n * MostStack + k] = Osc.fPhase;
			fHold += Osc.fHold;
		}
		Made[n][0] += r.Is[Hold + n];
		r.Is[Hold + n] = fHold;
		r.Is[Width + n] = fWidth + fWidthStep * (float) nFrames;
		const V4 fIs = r.Is[Width + n];
		float fScale = nStack > 1 ? 1 / sqrtf (nStack) : 1;
		if (nWave == WaveTriangle)		// (its height goes with its width)
		{
			V4 f = fScale / (fWidth * (1 - fWidth));
			const V4 fStep = (fScale / (fIs * (1 - fIs)) - f) / (float) nFrames;
			for (unsigned k = 0; k < nFrames; k++) Made[n][k] *= f, f += fStep;
		}
		else if (nWave == WaveOff) memset (Made[n], 0, nFrames * sizeof (V4));
		else if (nStack > 1) for (unsigned k = 0; k < nFrames; k++) Made[n][k] *= fScale;
		if (n == 1 && bPush)
		{
			V4 f = r.Is[Push], fWas = r.Is[Pushed];
			for (unsigned k = 0; k < nFrames; k++)
			{
				f += r.Step[Push];
				const V4 fTo = Made[1][k] * f;
				PushBy[k] = fTo - fWas;
				fWas = fTo;
			}
			r.Is[Push] = f, r.Is[Pushed] = fWas;
		}
	}

	V4 a = r.Is[Level1], b = r.Is[Level2], c = r.Is[Ring], d = r.Is[Noise], fMean = r.Is[Mean];
	const V4 da = r.Step[Level1], db = r.Step[Level2], dc = r.Step[Ring], dd = r.Step[Noise];
	const float fPart = 6.2831853f * MeanHz / m_fSampleRate;
	// (as loud in what is heard at any rate: at a higher one it goes further up)
	const float fNoise = sqrtf (m_fSampleRate * (1 / 96000.0f)) * (1.0f / 2147483648.0f);
	bool bNoise = false;
	for (unsigned l = 0; l < Lanes; l++) bNoise = bNoise || d[l] != 0 || dd[l] != 0;
	for (unsigned k = 0; k < nFrames; k++)
	{
		a += da, b += db, c += dc;
		V4 x = Made[0][k] * (a + c * Made[1][k]) + Made[1][k] * b;
		if (bNoise)
		{
			d += dd;
			m_nNoise ^= m_nNoise << 13, m_nNoise ^= m_nNoise >> 17, m_nNoise ^= m_nNoise << 5;
			x += __builtin_convertvector ((I4) m_nNoise, V4) * fNoise * d;
		}
		x -= fMean;
		fMean += x * fPart;
		r.Sound[k] = x;
	}
	r.Is[Level1] = a, r.Is[Level2] = b, r.Is[Ring] = c, r.Is[Noise] = d, r.Is[Mean] = fMean;
}

void CToneGenerator::RenderBlock (float *pOut, unsigned nStride, unsigned nFrames)
{
	const float fShared = SharedPitch ();
	TAnalog *pOn[MaxVoices];
	uint8_t uchOn[MaxVoices];
	unsigned nOn = 0;
	for (unsigned i = 0; i < MaxVoices; i++) if (IsOn (i)) uchOn[nOn] = i, pOn[nOn++] = &m_Analog[i];
	if (nOn == 0) return;
	for (unsigned n = 0; n < nOn; n++) SetNote (uchOn[n], nFrames, fShared);
	for (unsigned n = 0; n < 2; n++)
	{
		const unsigned nStack = (unsigned) Param (n * OscParams + OscStack, 1, MostStack);
		const float fSpread = Param (n * OscParams + OscSpread, 0, 100) * (1 / 1200.0f);
		for (unsigned k = 0; k < nStack; k++)
		{
			// (the further out the further apart, so that no two pairs beat together)
			const float x = nStack > 1 ? 2.0f * k / (nStack - 1) - 1 : 0;
			m_fSpread[n][k] = x == 0 || fSpread == 0 ? 1 : exp2f (fSpread * x * (0.8f + 0.2f * fabsf (x)));
		}
	}
	static const float Taps[Filters][5] = { { 0 }, { 0, 0, 1, 0, 0 }, { 0, 0, 0, 0, 1 }, { 0, 2, -2, 0, 0 }, { 1, -2, 1, 0, 0 } };
	const unsigned nType = (unsigned) Param (ParamFilterType, 0, Filters - 1);
	for (unsigned nFrom = 0; nFrom < nOn; nFrom += 2 * Lanes)
	{
		const unsigned nHere = nOn - nFrom, nFours = nHere > Lanes ? 2 : 1;
		TFour A (pOn + nFrom, nHere < Lanes ? nHere : Lanes, nFrames), B (pOn + nFrom + (nFours - 1) * Lanes, nFours < 2 ? 0 : nHere < 2 * Lanes ? nHere - Lanes : Lanes, nFrames);
		TFour *const pFour[2] = { &A, &B };
		TLadder *const pLadder[2] = { &A.Ladder, &B.Ladder };
		for (unsigned nAt = 0; nAt < nFrames; nAt += Slice)
		{
			const unsigned n = nFrames - nAt < Slice ? nFrames - nAt : Slice;
			for (unsigned i = 0; i < nFours; i++) Sound (*pFour[i], n);
			if (nType != FilterOff)
			{
				const bool bLow = nType == FilterLow24;
				if (nFours == 2 && bLow) Ladders<2, true> (pLadder, Taps[nType], n);
				else if (nFours == 2) Ladders<2, false> (pLadder, Taps[nType], n);
				else if (bLow) Ladders<1, true> (pLadder, Taps[nType], n);
				else Ladders<1, false> (pLadder, Taps[nType], n);
			}
			for (unsigned i = 0; i < nFours; i++)
			{
				TFour &r = *pFour[i];
				V4 f = r.Is[Gain], fOut = r.Is[Out];
				for (unsigned k = 0; k < n; k++)
				{
					f += r.Step[Gain], fOut += r.Step[Out];
					const V4 x = r.Sound[k] * f * fOut;
					pOut[nAt + k] += (x[0] + x[1]) + (x[2] + x[3]);
				}
				r.Is[Gain] = f, r.Is[Out] = fOut;
			}
		}
		for (unsigned i = 0; i < nFours; i++) pFour[i]->Keep ();
	}
	for (unsigned n = 0; n < nOn; n++) if (IsNoteOver (uchOn[n])) End (uchOn[n]);
}

unsigned CToneGenerator::Dump (char *pBuffer, unsigned nSize)
{
	return snprintf (pBuffer, nSize, "analog waves %g %g mod %g cutoff %g", (double) m_fParam[OscWave],
			 (double) m_fParam[OscParams + OscWave], (double) m_fParam[ParamPush], (double) m_fParam[ParamCutoff]);
}

SYNTH_CORE (analog)

}
