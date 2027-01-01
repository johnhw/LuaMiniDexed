//
// tonegenerator.cpp (the core piano)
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
#include "tables.h"
#ifndef MAKE_VOICING
#include "voicing.h"
#else				// (tests/host/piano/voicing.cpp, which makes it, tries its own)
namespace piano { extern thread_local struct TVoicing { uint32_t nSeed; float fLevel; } Voicing[88]; }
#endif
#include <math.h>
#include <stdio.h>
#include <string.h>

namespace piano
{

static const float TablesRate = 48000;		// (voicing.h's too)
static const float Lowest = 23.5f;		// Hz: what the delays have room for, three semitones below the lowest key
static const float Pi2 = 6.2831853f;

typedef float TPair __attribute__ ((vector_size (8)));	// (the two strings side by side)

const char *const CToneGenerator::VoiceParamName[ParamCount] =
{
	"hammer", "touch", "board", "ring", "detune", "stiffness", "decay", "release",
	"coarse", "fine", "level",
};

template <unsigned N> static float At (const TPoint (&rPoints)[N], float fKey)
{
	if (fKey <= rPoints[0].fKey) return rPoints[0].fValue;
	for (unsigned n = 1; n < N; n++)
	{
		const TPoint &a = rPoints[n - 1], &b = rPoints[n];
		if (fKey <= b.fKey) return a.fValue + (b.fValue - a.fValue) * (fKey - a.fKey) / (b.fKey - a.fKey);
	}
	return rPoints[N - 1].fValue;
}
static float Decibels (float f)		{ return exp2f (f * (1 / 6.0206f)); }

CToneGenerator::CToneGenerator (unsigned nMaxNotes, unsigned nSampleRate, unsigned,
				unsigned nTG, unsigned nType)
:	CTGNotes (nMaxNotes, nSampleRate, 1),		// (all of it is linear: twice the rate would give the same)
	m_nFading (0), m_fRate (TablesRate / (float) nSampleRate)
{
	for (m_nRing = 256; m_nRing < nSampleRate / Lowest + 4;) m_nRing *= 2;
	m_pRings = new float[(MaxVoices + Fading) * m_nRing][Strings];
	memset (m_Piano, 0, sizeof m_Piano);
	memset (m_Fading, 0, sizeof m_Fading);
	for (unsigned i = 0; i < MaxVoices + Fading; i++)
	{
		(i < MaxVoices ? m_Piano[i] : m_Fading[i - MaxVoices]).pRing = m_pRings + i * m_nRing;
	}
	float Any[VoiceParams] = { 0 };			// (until Lua gives it a voice)
	Any[ParamDetune] = 10, Any[ParamStiffness] = 28, Any[ParamRing] = 100, Any[ParamTouch] = 50;
	LoadVoiceParams (Any);
}

CToneGenerator::~CToneGenerator (void)
{
	delete [] m_pRings;
}

void CToneGenerator::OnClear (void)
{
	for (TPiano &rPiano : m_Piano) rPiano.bOn = false;
	for (TPiano &rPiano : m_Fading) rPiano.bOn = false;
}

bool CToneGenerator::IsSounding (void)
{
	for (const TPiano &rPiano : m_Fading) if (rPiano.bOn) return true;
	return false;
}

// (struck as it is first rendered: what its routes make of the parameters is known by then)
void CToneGenerator::StartNote (unsigned i, bool bIdle)
{
	TPiano &rPiano = m_Piano[i];
	if (!bIdle && rPiano.bOn)			// what sounds here has its last block elsewhere, on its own ring
	{
		TPiano &rFading = m_Fading[m_nFading++ % Fading];
		float (*const pRing)[Strings] = rFading.pRing;
		rFading = rPiano;
		rPiano.pRing = pRing;
	}
	rPiano.bOn = false;
	rPiano.bStrike = true;
	rPiano.fLevel = 1;				// (it is not to give way before it is heard)
}

// Everything of a note that does not change as it sounds
void CToneGenerator::Strike (unsigned i, const float *p)
{
	TPiano &r = m_Piano[i];
	const int nKey = (int) Limit (m_Note[i].uchKey + roundf (Limit (p[ParamCoarse], -96, 96)), 21, 108);
	const float fKey = nKey, fVelocity = m_Note[i].uchVelocity * (1 / 127.0f), fRate = m_fSampleRate;
	float (*const pRing)[Strings] = r.pRing;
	memset (&r, 0, sizeof r);
	r.pRing = pRing;
	r.bOn = true;
	r.nKey = nKey;
	r.fHz = 440 * exp2f ((fKey - 69) * (1 / 12.0f));
	memset (r.pRing, 0, m_nRing * sizeof *r.pRing);

	// The soundboard, as a knock on it sounds: always the same one for a key, chosen for its even partials (tests/host/piano/voicing.sh)
	r.nSeed = Voicing[nKey - 21].nSeed;
	r.fNoiseAt = 1;
	const float fTime = At (BoardTime, fKey) * (0.5f + 0.5f * fVelocity) * exp2f (Limit (p[ParamBoard], -100, 100) * 0.02f);
	r.fTap = 0.15f;
	r.fTapFall = expf (-7 / (fTime * fRate));
	r.nRise = (unsigned) (0.01f * fRate);
	r.fRingTo = At (BoardRing, fKey) * 0.2f * Limit (p[ParamRing], 0, 400) * 0.01f;
	r.fRingRise = expf (-1.0f / r.nRise);
	r.fRingFall = expf (-1 / (2 * fRate));
	r.fRingEnd = expf (-7 / (1.4f * fRate));

	// The hammer: four times one pole. A soft blow's is duller, and quieter by Touch
	const float fSoft = At (SoftPole, fKey), fHard = At (LoudPole, fKey);
	// (never so dull that little but the knock comes through: to half the key's own pitch)
	const float fDullest = expf (-0.5f * Pi2 * r.fHz / TablesRate);
	const float fPole = Limit (fSoft + (fHard - fSoft) * fVelocity - Limit (p[ParamHammer], -100, 100) * 0.0015f, 0.3f, fDullest < 0.99f ? fDullest : 0.99f);
	r.fHammerPole = powf (fPole, m_fRate);
	r.fHammerGain = 1 - r.fHammerPole;
	// (the fundamental as loud through a dull hammer as through a hard one: how loud a blow is, is for Touch alone)
	const float fCos = cosf (Pi2 * r.fHz / fRate);
	const float fThrough = r.fHammerGain * r.fHammerGain / (1 + r.fHammerPole * (r.fHammerPole - 2 * fCos));
	r.fTap /= fThrough * fThrough;
	r.fTap *= Decibels ((fVelocity - 1) * 0.3f * Limit (p[ParamTouch], 0, 100) + Voicing[nKey - 21].fLevel);
	r.fRingTo *= r.fTap * (1 / 0.15f);
	const float fBlock = powf (-At (BlockPole, fKey), m_fRate);
	r.fBlockPole = fBlock;
	r.fBlockGain = (1 + fBlock) * 0.5f;

	// The strings, each a delay and three allpasses, which make the high partials sharp; and the bridge, a filter that both go through and that loses
	// so much in each round
	r.fStiff = Limit (At (Stiffness, fKey) * Limit (p[ParamStiffness], 0, 100) * 0.037f, -0.97f, 0.97f);
	r.fApart = 0.5f * At (Detuning, fKey) * Limit (p[ParamDetune], 0, 100) * 0.1f;
	const float fFaster = exp2f (Limit (p[ParamDecay], -100, 100) * -0.02f), fLost = At (DecayRate, fKey) / r.fHz;	// (dB)
	const float fGain = Decibels (fLost * fFaster);
	const float fZero = At (StringZero, fKey), fOwn = At (StringPole, fKey);
	const float fAll = 1 / (3 * (1 - fZero) - fGain * (1 - fOwn));
	r.fBridge[0] = 2 * (fGain * (1 - fOwn) - (1 - fZero)) * fAll;
	r.fBridge[1] = 2 * (fOwn * (1 - fZero) - fGain * (1 - fOwn) * fZero) * fAll;
	r.fBridge[2] = (fGain * (1 - fOwn) * fZero - 3 * fOwn * (1 - fZero)) * fAll;
	// (and by itself: the two against each other move the bridge little, which is the long end of a note's two decays)
	r.fHeld = r.fLoop = powf (0.9996f, fFaster) * (fFaster > 1 ? Decibels (fLost * (fFaster - 1)) : 1);
	r.fReleased = powf (At (ReleaseGain, fKey) * 0.9f, exp2f (Limit (p[ParamRelease], -100, 100) * -0.03f));

	// Where the hammer strikes: what it leaves out
	const float fWide = At (CombWidth, fKey) * r.fHz / fRate;
	r.fComb[0] = At (CombGain, fKey) * (0.5f - 0.5f * fWide * fWide);
	r.fComb[1] = -2 * fWide * cosf (Pi2 * r.fHz / At (StrikePosition, fKey) / fRate);
	r.fComb[2] = fWide * fWide;
}

// The delays that give a pitch, with what the filters in the loop delay by themselves
void CToneGenerator::Tune (TPiano &r, float fPitch, float *pDelay) const
{
	const float fHz = r.fHz * exp2f (Limit (fPitch, -120, 120) * (1 / 12.0f)), a = r.fStiff;
	const float b0 = 1 + 2 * r.fBridge[0], b1 = r.fBridge[2] + 2 * r.fBridge[1], a1 = r.fBridge[2];
	for (unsigned s = 0; s < Strings; s++)
	{
		const float w = Pi2 * Limit (fHz + (s == 0 ? r.fApart : -r.fApart), Lowest, 0.2f * m_fSampleRate) / m_fSampleRate;
		const float fSin = sinf (w), fCos = cosf (w);
		const float fPass = atan2f ((a * a - 1) * fSin, 2 * a + (a * a + 1) * fCos);
		const float fFilter = atan2f (a1 * fSin * (b0 + b1 * fCos) - b1 * fSin * (1 + a1 * fCos),
					      (b0 + b1 * fCos) * (1 + a1 * fCos) + b1 * fSin * a1 * fSin);
		pDelay[s] = Limit ((Pi2 + Passes * fPass + fFilter) / w - 1, 1.01f, m_nRing - 4.0f);
	}
}

void CToneGenerator::Sound (TPiano &r, float fPitch, bool bHeld, float fGain, float *pOut, unsigned nFrames)
{
	// What the hammer gives the strings. Once it is over, nothing
	float In[BlockFrames];
	const float fLast = r.fTap + r.fRing;
	if (fLast > 1e-7f || r.nRise > 0)
	{
		const float fPole = r.fHammerPole, fIn = r.fHammerGain;
		const float fRingFall = bHeld ? r.fRingFall : r.fRingEnd;
		float h0 = r.fHammer[0], h1 = r.fHammer[1], h2 = r.fHammer[2], h3 = r.fHammer[3], x1 = r.fBlock[0], y1 = r.fBlock[1];
		for (unsigned n = 0; n < nFrames; n++)
		{
			while (r.fNoiseAt >= 1)		// (the same noise at any rate)
			{
				r.nSeed = r.nSeed * 1664525u + 1013904223u;
				r.fNoise[0] = r.fNoise[1];
				r.fNoise[1] = (int32_t) r.nSeed * (1 / 2147483648.0f);
				r.fNoiseAt -= 1;
			}
			const float fNoise = r.fNoise[0] + (r.fNoise[1] - r.fNoise[0]) * r.fNoiseAt;
			r.fNoiseAt += m_fRate;
			r.fTap *= r.fTapFall;
			if (r.nRise > 0) r.nRise--, r.fRing = r.fRingTo + (r.fRing - r.fRingTo) * r.fRingRise;
			else r.fRing *= fRingFall;
			h0 += r.fHammerGain * (fNoise * (r.fTap + r.fRing) * 3 - h0);	// (the original's half of the noise, six times)
			h1 = h1 * fPole + fIn * h0;
			h2 = h2 * fPole + fIn * h1;
			h3 = h3 * fPole + fIn * h2;
			y1 = y1 * r.fBlockPole + r.fBlockGain * (h3 - x1);
			x1 = h3;
			In[n] = y1;
		}
		r.fHammer[0] = h0, r.fHammer[1] = h1, r.fHammer[2] = h2, r.fHammer[3] = h3, r.fBlock[0] = x1, r.fBlock[1] = y1;
	}
	else memset (In, 0, sizeof In);

	float fDelay[Strings];
	if (fPitch != r.fPlayed || r.fDelay[0] == 0)
	{
		Tune (r, fPitch, fDelay);
		if (r.fDelay[0] == 0) memcpy (r.fDelay, fDelay, sizeof fDelay);
		r.fPlayed = fPitch;
	}
	else memcpy (fDelay, r.fDelay, sizeof fDelay);

	const float fPer = 1.0f / nFrames, fStepA = (fDelay[0] - r.fDelay[0]) * fPer, fStepB = (fDelay[1] - r.fDelay[1]) * fPer;
	const float fGainStep = (fGain - r.fGain) * fPer, fLoopTo = bHeld ? r.fHeld : r.fReleased, fEase = 0.001f * m_fRate;
	float fA = r.fDelay[0], fB = r.fDelay[1], fNow = r.fGain, fLoop = r.fLoop, fMost = 0;
	const float c0 = r.fBridge[0], c1 = r.fBridge[1], c2 = r.fBridge[2];
	float fBridge = r.fBridgeState[0], s1 = r.fCombState[0], s2 = r.fCombState[1];
	TPair Back = { r.fBack[0], r.fBack[1] }, P0, P1, P2;
	memcpy (&P0, r.fPass[0], sizeof P0), memcpy (&P1, r.fPass[1], sizeof P1), memcpy (&P2, r.fPass[2], sizeof P2);
	const float a = r.fStiff;
	float (*const pRing)[Strings] = r.pRing;
	const unsigned nMask = m_nRing - 1;
	unsigned nAt = r.nAt;
	for (unsigned n = 0; n < nFrames; n++)
	{
		TPair x = In[n] + Back * fLoop, y;
		y = a * x + P0, P0 = x - a * y;
		x = a * y + P1, P1 = y - a * x;
		y = a * x + P2, P2 = x - a * y;
		pRing[nAt & nMask][0] = y[0];
		pRing[nAt & nMask][1] = y[1];
		fA += fStepA, fB += fStepB;
		const int nA = (int) fA, nB = (int) fB;
		const TPair f = { fA - nA, fB - nB };
		const float (*const q)[Strings] = pRing;
		auto From = [&] (int k) { return TPair { q[(nAt - nA - k) & nMask][0], q[(nAt - nB - k) & nMask][1] }; };
		const TPair q0 = From (-1), q1 = From (0), q2 = From (1), q3 = From (2);
		const TPair Out = q1 + 0.5f * f * (q2 - q0 + f * (2 * q0 - 5 * q1 + 4 * q2 - q3 + f * (3 * (q1 - q2) + q3 - q0)));
		nAt++;
		const float fSum = Out[0] + Out[1], fBoth = c0 * fSum + fBridge;
		fBridge = c1 * fSum - c2 * fBoth;
		Back = Out + fBoth;
		fLoop += (fLoopTo - fLoop) * fEase;
		const float fIn = r.fComb[0] * fSum, fCut = fIn + s1;
		s1 = s2 - r.fComb[1] * fCut;
		s2 = -fIn - r.fComb[2] * fCut;
		const float fOut = fSum + fCut;
		fMost = fmaxf (fMost, fabsf (fOut));
		fNow += fGainStep;
		pOut[n] += fOut * fNow;
	}
	r.nAt = nAt;
	r.fBridgeState[0] = fBridge, r.fCombState[0] = s1, r.fCombState[1] = s2;
	r.fBack[0] = Back[0], r.fBack[1] = Back[1];
	memcpy (r.fPass[0], &P0, sizeof P0), memcpy (r.fPass[1], &P1, sizeof P1), memcpy (r.fPass[2], &P2, sizeof P2);
	memcpy (r.fDelay, fDelay, sizeof fDelay);
	r.fLoop = fLoop, r.fGain = fGain;
	if (!(fMost < 8)) r.fLoop *= 0.5f;	// (a delay that is moved far and fast feeds the string: no more of that)

	// (loudest over the last 30 ms or so: a low string's wave is longer than a block)
	r.fLevel = fmaxf (fMost, r.fLevel * (1 - 32 * m_fRate * (1.0f / 1024)));
	if (!(r.fLevel > 2e-6f) && r.nRise == 0 && fLast < 1e-5f) r.bOn = false;
}

void CToneGenerator::RenderBlock (float *pOut, unsigned nStride, unsigned nFrames)
{
	const float fShared = SharedPitch ();
	for (unsigned i = 0; i < MaxVoices; i++)
	{
		if (!IsOn (i)) continue;
		TPiano &rPiano = m_Piano[i];
		const float fKey = NotePitch (i, fShared, nFrames);
		const float *p = NoteParams (i);		// (what moves this note alone is in these)
		const float fGain = m_Note[i].fGain * Decibels (Limit (p[ParamLevel], -96, 12));
		if (rPiano.bStrike)
		{
			Strike (i, p);
			rPiano.fGain = fGain;
			rPiano.fLevel = 1;
		}
		const float fPitch =   fKey + Limit (p[ParamCoarse], -96, 96) + Limit (p[ParamFine], -1200, 1200) * 0.01f
				     + Vibrato (i) - rPiano.nKey;
		Sound (rPiano, fPitch, m_Note[i].State == NoteOn, fGain, pOut, nFrames);
		if (!rPiano.bOn) End (i);
	}
	for (TPiano &rPiano : m_Fading)
	{
		if (!rPiano.bOn) continue;
		Sound (rPiano, rPiano.fPlayed, false, 0, pOut, nFrames);
		rPiano.bOn = false;
	}
}

unsigned CToneGenerator::Dump (char *pBuffer, unsigned nSize)
{
	return snprintf (pBuffer, nSize, "piano hammer %g detune %g decay %g", (double) m_fParam[ParamHammer],
			 (double) m_fParam[ParamDetune], (double) m_fParam[ParamDecay]);
}

SYNTH_CORE (piano)

}
