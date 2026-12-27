//
// effect_dattorro.cpp
//
// Jon Dattorro's plate reverb (see effect_dattorro.h).
//
// Copyright (c) 2011-2025 John Williamson
//
// Permission is hereby granted, free of charge, to any person obtaining a copy
// of this software and associated documentation files (the "Software"), to deal
// in the Software without restriction, including without limitation the rights
// to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
// copies of the Software, and to permit persons to whom the Software is
// furnished to do so, subject to the following conditions:
//
// The above copyright notice and this permission notice shall be included in all
// copies or substantial portions of the Software.
//
// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
// IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
// FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
// AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
// LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
// OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
// SOFTWARE.
//
#include "effect_dattorro.h"
#include "common.h"
#include <math.h>

static const float PaperRate = 29761.0f;	// the sample rate of the paper's lengths
static const float Pi = 3.14159265f;

// The delay lines' lengths, in TDelayLine order (PreDelay: set in ms)
static const unsigned PaperLength[] =
{
	142, 107, 379, 277,
	672, 4453, 1800, 3720,
	908, 4217, 2656, 3163,
	0
};

// The output taps (table 2): seven make each channel; the paper weighs every
// one 0.6
const CDattorroReverb::TTap CDattorroReverb::s_OutputTap[OutputTaps] =
{
	// left
	{ Right4217,  266,  1.0f }, { Right4217, 2974,  1.0f }, { Right2656, 1913, -1.0f },
	{ Right3163, 1996,  1.0f }, { Left4453,  1990, -1.0f }, { Left1800,   187, -1.0f },
	{ Left3720,  1066, -1.0f },
	// right
	{ Left4453,   353,  1.0f }, { Left4453,  3627,  1.0f }, { Left1800,  1228, -1.0f },
	{ Left3720,  2673,  1.0f }, { Right4217, 2111, -1.0f }, { Right2656,  335, -1.0f },
	{ Right3163,  121, -1.0f },
};

static const float TapGain = 0.6f;	// table 2
static const float PaperExcursion = 16.0f;	// samples at 29761 Hz, modulation 1
static const float TankRate = 0.618f;		// the long delays' LFO, of the rate
static const float FreezeDecay = 0.9998f;	// frozen: a loop (0.73 s at size 1)
						// loses 0.007 dB: the tail holds for
						// minutes
static const float FreezeTrim = 0.99f;		// frozen, while the tail is louder than
						// as it froze: a fast modulation adds a
						// little energy each loop, and this takes
						// more away (0.35 dB a loop)
static const float EnergyTime = 0.5f;		// s, the tank's level's smoothing

const TEffectParameter CDattorroReverb::Parameters[CDattorroReverb::ParameterUnknown] =
{	// the defaults are the paper's (table 1)
	{ "predelay", 0.0f, 500.0f, 0.0f, 5.0f, "ms", 0, 0 },
	{ "bandwidth", 20.0f, 20000.0f, 20000.0f, 1.06f, "Hz", 0, TEffectParameter::FlagHidden },	// reverb.low_pass
	{ "damping", 20.0f, 20000.0f, 20000.0f, 1.06f, "Hz", 0, TEffectParameter::FlagHidden },	// reverb.high_damp
	{ "decay", 0.0f, 0.99f, 0.5f, 0.01f, "", 0, TEffectParameter::FlagHidden },		// reverb.size
	{ "decay_diffusion_1", 0.0f, 0.9f, 0.7f, 0.01f, "", 0, TEffectParameter::FlagHidden },	// reverb.diffusion
	{ "decay_diffusion_2", -1.0f, 0.9f, -1.0f, 0.01f, "", 0, TEffectParameter::FlagHidden },	// < 0: from the decay
	{ "input_diffusion_1", 0.0f, 0.9f, 0.75f, 0.01f, "", 0, 0 },
	{ "input_diffusion_2", 0.0f, 0.9f, 0.625f, 0.01f, "", 0, 0 },
	{ "modulation", 0.0f, 4.0f, 1.0f, 0.05f, "", 0, 0 },
	{ "modulation_rate", 0.0f, 10.0f, 1.0f, 0.05f, "Hz", 0, 0 },
	{ "size", 0.25f, 2.0f, 1.0f, 0.05f, "", 0, 0 },
	{ "tank_modulation", 0.0f, 8.0f, 0.0f, 0.1f, "", 0, 0 },
	{ "low_cut", 0.0f, 1000.0f, 0.0f, 10.0f, "Hz", 0, 0 },
	{ "freeze", 0.0f, 1.0f, 0.0f, 1.0f, "", "off,on", 0 },
};

// The coefficient k of a one-pole low pass (y += k * (x - y)) at fHz
static float LowPassCoefficient (float fHz, float fSampleRate)
{
	return 1.0f - expf (-2.0f * Pi * fHz / fSampleRate);
}

CDattorroReverb::CDattorroReverb (float fSampleRate)
:	m_fSampleRate (fSampleRate)
{
	// Each line holds its delay at the largest size, with the modulations'
	// largest excursion (and one more sample to interpolate)
	float fMost = Parameters[ParameterSize].fMax * fSampleRate / PaperRate;
	float fDepth = fmaxf (Parameters[ParameterModulation].fMax, Parameters[ParameterTankModulation].fMax);
	unsigned nExcursion = (unsigned) (fDepth * PaperExcursion * fSampleRate / PaperRate) + 2;
	for (unsigned i = 0; i < DelayLines; i++)
	{
		m_Line[i].Allocate (i == PreDelay
				    ? (unsigned) (Parameters[ParameterPreDelay].fMax * fSampleRate / 1000.0f)
				    : (unsigned) (PaperLength[i] * fMost) + nExcursion);
		m_To.nLength[i] = 1;
	}

	for (unsigned i = 0; i < ParameterUnknown; i++)
	{
		m_fParameter[i] = Parameters[i].fDefault;
	}
	for (unsigned i = 0; i < ParameterUnknown; i++)
	{
		SetParameter (i, Parameters[i].fDefault);
	}

	Clear ();
}

CDattorroReverb::~CDattorroReverb (void)
{
}

void CDattorroReverb::SetParameter (unsigned nParam, float fValue)
{
	if (nParam >= ParameterUnknown || !(fValue == fValue))	// also NAN
	{
		return;
	}

	fValue = Clamp (fValue, Parameters[nParam].fMin, Parameters[nParam].fMax);
	m_fParameter[nParam] = fValue;

	switch (nParam)
	{
	case ParameterPreDelay:
		m_To.nLength[PreDelay] = (unsigned) (fValue * m_fSampleRate / 1000.0f + 0.5f);
		m_bMoving = true;
		break;

	case ParameterBandwidth:
		m_fBandwidth = LowPassCoefficient (fValue, m_fSampleRate);
		break;

	case ParameterDamping:
		m_fDamping = LowPassCoefficient (fValue, m_fSampleRate);
		break;

	case ParameterDecay:
	case ParameterDecayDiffusion2:
		ApplyDecay ();
		break;

	case ParameterDecayDiffusion1:
		m_fDecayDiffusion1 = fValue;
		break;

	case ParameterInputDiffusion1:
		m_fInputDiffusion1 = fValue;
		break;

	case ParameterInputDiffusion2:
		m_fInputDiffusion2 = fValue;
		break;

	case ParameterModulation:
	case ParameterTankModulation:
	case ParameterSize:
		ApplySize ();
		break;

	case ParameterModulationRate:
		m_fLFOStep = 2.0f * sinf (Pi * fValue / m_fSampleRate);
		m_fTankLFOStep = 2.0f * sinf (Pi * TankRate * fValue / m_fSampleRate);
		break;

	case ParameterLowCut:
		m_fLowCut = LowPassCoefficient (fValue, m_fSampleRate);
		break;

	case ParameterFreeze:		// a switch
		m_fParameter[nParam] = fValue >= 0.5f ? 1.0f : 0.0f;
		break;

	default:
		break;
	}
}

float CDattorroReverb::GetParameter (unsigned nParam) const
{
	return nParam < ParameterUnknown ? m_fParameter[nParam] : 0.0f;
}

// The performance's settings. The size and diffusion are chosen to sound
// like the plate reverb's at the same settings. The high damp and low pass
// have curves of their own, tuned by ear on the Pi: the plate's (a one-pole
// with coefficient 0.05 + 0.95 n^3 for the low pass) made Dattorro's tail
// dull at the performance's defaults (low pass 30: about 600 Hz). These put
// the defaults where it sounded right: high damp 50 at about 6.6 kHz, low
// pass 30 at about 4.6 kHz. Both run from 500 Hz to 20 kHz.
void CDattorroReverb::SetSize (float fValue)
{
	SetParameter (ParameterDecay, 0.25f + 0.7f * Clamp (fValue, 0.0f, 1.0f));
}

void CDattorroReverb::SetHighDamp (float fValue)	// 0: 20 kHz .. 1: 500 Hz
{
	float n = powf (Clamp (fValue, 0.0f, 1.0f), 1.74f);
	SetParameter (ParameterDamping, 20000.0f * powf (500.0f / 20000.0f, n));
}

void CDattorroReverb::SetLowPass (float fValue)		// 0: 500 Hz .. 1: 20 kHz
{
	float n = powf (Clamp (fValue, 0.0f, 1.0f), 0.42f);
	SetParameter (ParameterBandwidth, 500.0f * powf (20000.0f / 500.0f, n));
}

void CDattorroReverb::SetDiffusion (float fValue)
{
	SetParameter (ParameterDecayDiffusion1, 0.2f + 0.7f * Clamp (fValue, 0.0f, 1.0f));
}

void CDattorroReverb::Clear (void)
{
	while (!ClearSome ()) {}
}

bool CDattorroReverb::ClearSome (void)
{
	for (unsigned nLeft = 32768; m_nClearLine < DelayLines;)	// (samples: 128 KB)
	{
		CDelayLine &rLine = m_Line[m_nClearLine];
		const unsigned nCount = rLine.Size () - m_nClearAt < nLeft ? rLine.Size () - m_nClearAt : nLeft;
		rLine.Clear (m_nClearAt, nCount);
		m_nClearAt += nCount;
		nLeft -= nCount;
		if (m_nClearAt < rLine.Size ()) return false;
		m_nClearLine++;
		m_nClearAt = 0;
	}
	m_nClearLine = 0;
	m_fInputLowPass = 0.0f;
	m_fLeftLowPass = 0.0f;
	m_fRightLowPass = 0.0f;
	m_fLeftAllpass = 0.0f;
	m_fRightAllpass = 0.0f;
	m_fSin = 0.0f;
	m_fCos = 1.0f;
	m_fTankSin = 0.0f;
	m_fTankCos = 1.0f;
	m_fLeftTank = 0.0f;
	m_fRightTank = 0.0f;
	m_fLeftHighPass = 0.0f;
	m_fRightHighPass = 0.0f;
	m_fTankDecay = m_fDecay;
	m_fTankInput = 1.0f;
	m_fTankEnergy = 0.0f;
	m_fFrozenEnergy = 0.0f;
	m_Now = m_To;
	m_bMoving = false;
	return true;
}

unsigned CDattorroReverb::Scaled (unsigned nSamples) const
{
	return (unsigned) (nSamples * m_fParameter[ParameterSize] * m_fSampleRate / PaperRate + 0.5f);
}

// The delay lengths, the taps and the excursion follow the size and the rate
void CDattorroReverb::ApplySize (void)
{
	for (unsigned i = 0; i < PreDelay; i++)
	{
		m_To.nLength[i] = Scaled (PaperLength[i]);
	}
	for (unsigned i = 0; i < OutputTaps; i++)
	{
		m_To.nTap[i] = Scaled (s_OutputTap[i].nSamples);
	}

	// At most half the shorter modulated line, so its delay stays positive
	float fExcursion = m_fParameter[ParameterModulation] * PaperExcursion * m_fSampleRate / PaperRate;
	float fMost = 0.5f * m_To.nLength[Left672];
	m_To.fExcursion = fExcursion < fMost ? fExcursion : fMost;

	// The long delays' (each much longer than its excursion)
	m_To.fTankExcursion = m_fParameter[ParameterTankModulation] * PaperExcursion * m_fSampleRate / PaperRate;
	m_bMoving = true;
}

// Decay diffusion 2 follows the decay unless it is set (table 1: decay +
// 0.15, from 0.25 to 0.5)
void CDattorroReverb::ApplyDecay (void)
{
	m_fDecay = m_fParameter[ParameterDecay];
	float fDiffusion2 = m_fParameter[ParameterDecayDiffusion2];
	m_fDecayDiffusion2 = fDiffusion2 >= 0.0f ? fDiffusion2 : Clamp (m_fDecay + 0.15f, 0.25f, 0.5f);
}

// The value fDelay samples back (not whole, at least 1.5), read with allpass
// interpolation, which does not low-pass the tank as linear interpolation
// would; its fraction is kept in 0.5..1.5, away from the interpolator's pole
// at 0. rState is the interpolator's last output. A whole fDelay reads the
// sample exactly.
float CDattorroReverb::Interpolated (const CDelayLine &rLine, float fDelay,
					 float &rState)
{
	unsigned nWhole = (unsigned) (fDelay - 0.5f);
	float fFraction = fDelay - nWhole;
	float eta = (1.0f - fFraction) / (1.0f + fFraction);
	rState = eta * (rLine.Tap (nWhole) - rState) + rLine.Tap (nWhole + 1);
	return rState;
}

void CDattorroReverb::Process (const float *pInL, const float *pInR,
			       float *pOutL, float *pOutR, unsigned nFrames)
{
	if (nFrames == 0) return;
	if (!m_bMoving)
	{
		Run<false> (pInL, pInR, pOutL, pOutR, nFrames);
		return;
	}
	Run<true> (pInL, pInR, pOutL, pOutR, nFrames);
	m_Now = m_To;
	m_bMoving = false;
}

template <bool bMoving> void CDattorroReverb::Run (const float *pInL, const float *pInR,
						   float *pOutL, float *pOutR, unsigned nFrames)
{
	// The LFO (a "magic circle" oscillator: two multiplies a sample) drifts
	// slowly in amplitude: set it back to 1 once a block
	float fNorm = 1.0f / sqrtf (m_fSin * m_fSin + m_fCos * m_fCos);
	m_fSin *= fNorm;
	m_fCos *= fNorm;
	fNorm = 1.0f / sqrtf (m_fTankSin * m_fTankSin + m_fTankCos * m_fTankCos);
	m_fTankSin *= fNorm;
	m_fTankCos *= fNorm;

	const TPlaces &Now = m_Now, &To = m_To;
	CDelayLine *L = m_Line;
	float fMix = 0.0f;		// how far the reads have gone from Now to To
	float fNewState[4] = { m_fLeftAllpass, m_fRightAllpass, m_fLeftTank, m_fRightTank };	// To's

	// What a line had its delay ago
	auto Read = [&] (unsigned i)
	{
		const float f = L[i].Tap (Now.nLength[i]);
		return bMoving ? f + fMix * (L[i].Tap (To.nLength[i]) - f) : f;
	};
	auto Allpass = [&] (unsigned i, float x, float g)
	{
		const float fDelayed = Read (i);
		const float v = x - g * fDelayed;
		L[i].Write (v);
		return fDelayed + g * v;
	};
	// The same, the delay moved by an LFO of excursion pExcursion
	auto ReadMoved = [&] (unsigned i, float TPlaces::*pExcursion, float fLFO, float &rState, float &rNew)
	{
		const float f = Interpolated (L[i], (float) Now.nLength[i] + Now.*pExcursion * fLFO, rState);
		if (!bMoving) return f;
		return f + fMix * (Interpolated (L[i], (float) To.nLength[i] + To.*pExcursion * fLFO, rNew) - f);
	};
	const bool bTankModulated = Now.fTankExcursion > 0.0f || (bMoving && To.fTankExcursion > 0.0f);

	// Frozen, the tank keeps what it has: its input is shut, its gain all
	// but 1, and its filters stand aside (the low cut's follows on, to be
	// ready). The gains move to their new values across the block, so
	// freezing does not click.
	const bool bFrozen = m_fParameter[ParameterFreeze] != 0.0f;
	const float fDamping = bFrozen ? 1.0f : m_fDamping;
	if (!bFrozen)
	{
		m_fFrozenEnergy = 0.0f;
	}
	else if (m_fFrozenEnergy == 0.0f)
	{
		m_fFrozenEnergy = m_fTankEnergy > 1e-20f ? m_fTankEnergy : 1e-20f;
	}
	const float fTankDecay = !bFrozen ? m_fDecay
				   : m_fTankEnergy > m_fFrozenEnergy ? FreezeTrim : FreezeDecay;
	float fEnergy = 0.0f;
	const float fTankInput = bFrozen ? 0.0f : 1.0f;
	const float fStep = 1.0f / nFrames;
	const float fDecayStep = (fTankDecay - m_fTankDecay) * fStep;
	const float fInputStep = (fTankInput - m_fTankInput) * fStep;

	for (unsigned i = 0; i < nFrames; i++)
	{
		if (bMoving) fMix = (i + 1.0f) / nFrames;
		float x = 0.5f * (pInL[i] + pInR[i]);

		L[PreDelay].Write (x);
		x = Read (PreDelay);
		m_fInputLowPass += m_fBandwidth * (x - m_fInputLowPass);

		x = Allpass (Input142, m_fInputLowPass, m_fInputDiffusion1);
		x = Allpass (Input107, x, m_fInputDiffusion1);
		x = Allpass (Input379, x, m_fInputDiffusion2);
		x = Allpass (Input277, x, m_fInputDiffusion2);

		// The tank: each half is fed by the end of the other
		m_fTankDecay += fDecayStep;
		m_fTankInput += fInputStep;
		const float fDecay = m_fTankDecay;
		x *= m_fTankInput;
		float fLeft = x + fDecay * Read (Right3163);
		float fRight = x + fDecay * Read (Left3720);

		m_fSin += m_fLFOStep * m_fCos;
		m_fCos -= m_fLFOStep * m_fSin;
		m_fTankSin += m_fTankLFOStep * m_fTankCos;
		m_fTankCos -= m_fTankLFOStep * m_fTankSin;

		// The modulated allpasses have the sign of their coefficient
		// reversed (figure 1)
		float fLeftDelayed = ReadMoved (Left672, &TPlaces::fExcursion, m_fSin, m_fLeftAllpass, fNewState[0]);
		fLeft += m_fDecayDiffusion1 * fLeftDelayed;
		L[Left672].Write (fLeft);
		fLeft = fLeftDelayed - m_fDecayDiffusion1 * fLeft;
		L[Left4453].Write (fLeft);
		fLeft = bTankModulated
			? ReadMoved (Left4453, &TPlaces::fTankExcursion, m_fTankSin, m_fLeftTank, fNewState[2])
			: Read (Left4453);
		m_fLeftLowPass += fDamping * (fLeft - m_fLeftLowPass);
		m_fLeftHighPass += m_fLowCut * (m_fLeftLowPass - m_fLeftHighPass);
		fLeft = m_fLeftLowPass - (bFrozen ? 0.0f : m_fLeftHighPass);
		fLeft = Allpass (Left1800, fDecay * fLeft, m_fDecayDiffusion2);
		L[Left3720].Write (fLeft);

		float fRightDelayed = ReadMoved (Right908, &TPlaces::fExcursion, m_fCos, m_fRightAllpass, fNewState[1]);
		fRight += m_fDecayDiffusion1 * fRightDelayed;
		L[Right908].Write (fRight);
		fRight = fRightDelayed - m_fDecayDiffusion1 * fRight;
		L[Right4217].Write (fRight);
		fRight = bTankModulated
			? ReadMoved (Right4217, &TPlaces::fTankExcursion, m_fTankCos, m_fRightTank, fNewState[3])
			: Read (Right4217);
		m_fRightLowPass += fDamping * (fRight - m_fRightLowPass);
		m_fRightHighPass += m_fLowCut * (m_fRightLowPass - m_fRightHighPass);
		fRight = m_fRightLowPass - (bFrozen ? 0.0f : m_fRightHighPass);
		fRight = Allpass (Right2656, fDecay * fRight, m_fDecayDiffusion2);
		L[Right3163].Write (fRight);
		fEnergy += fLeft * fLeft + fRight * fRight;

		float fOutL = 0.0f;
		float fOutR = 0.0f;
		const unsigned nHalf = OutputTaps / 2;
		for (unsigned j = 0; j < nHalf; j++)
		{
			const TTap &rLeft = s_OutputTap[j];
			const TTap &rRight = s_OutputTap[nHalf + j];
			float fL = L[rLeft.nLine].Tap (Now.nTap[j]);
			float fR = L[rRight.nLine].Tap (Now.nTap[nHalf + j]);
			if (bMoving)
			{
				fL += fMix * (L[rLeft.nLine].Tap (To.nTap[j]) - fL);
				fR += fMix * (L[rRight.nLine].Tap (To.nTap[nHalf + j]) - fR);
			}
			fOutL += rLeft.fSign * fL;
			fOutR += rRight.fSign * fR;
		}
		pOutL[i] = (TapGain * OutputGain) * fOutL;
		pOutR[i] = (TapGain * OutputGain) * fOutR;

		for (unsigned j = 0; j < DelayLines; j++)
		{
			L[j].Advance ();
		}
	}

	if (bMoving)
	{
		m_fLeftAllpass = fNewState[0], m_fRightAllpass = fNewState[1];
		m_fLeftTank = fNewState[2], m_fRightTank = fNewState[3];
	}
	m_fTankDecay = fTankDecay;	// exactly, as the ramps end
	m_fTankInput = fTankInput;

	const float k = nFrames / (EnergyTime * m_fSampleRate);
	m_fTankEnergy += (k < 1.0f ? k : 1.0f) * (fEnergy / nFrames - m_fTankEnergy);
}
