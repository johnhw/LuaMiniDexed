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

static float Clamp (float fValue, float fMin, float fMax)
{
	return fValue < fMin ? fMin : fValue > fMax ? fMax : fValue;
}

// The coefficient k of a one-pole low pass (y += k * (x - y)) at fHz
static float LowPassCoefficient (float fHz, float fSampleRate)
{
	return 1.0f - expf (-2.0f * Pi * fHz / fSampleRate);
}

CDattorroReverb::CDattorroReverb (float32_t fSampleRate)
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
		m_nLength[i] = 1;
	}

	for (unsigned i = 0; i < ParameterUnknown; i++)
	{
		m_fParameter[i] = Parameters[i].fDefault;
	}
	for (unsigned i = 0; i < ParameterUnknown; i++)
	{
		SetParameter ((TParameter) i, Parameters[i].fDefault);
	}

	Clear ();
}

CDattorroReverb::~CDattorroReverb (void)
{
}

void CDattorroReverb::SetParameter (TParameter Parameter, float fValue)
{
	if (Parameter >= ParameterUnknown || !(fValue == fValue))	// also NAN
	{
		return;
	}

	fValue = Clamp (fValue, Parameters[Parameter].fMin, Parameters[Parameter].fMax);
	m_fParameter[Parameter] = fValue;

	switch (Parameter)
	{
	case ParameterPreDelay:
		m_nLength[PreDelay] = (unsigned) (fValue * m_fSampleRate / 1000.0f + 0.5f);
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
		m_fParameter[Parameter] = fValue >= 0.5f ? 1.0f : 0.0f;
		break;

	default:
		break;
	}
}

float CDattorroReverb::GetParameter (TParameter Parameter) const
{
	return Parameter < ParameterUnknown ? m_fParameter[Parameter] : 0.0f;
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
	for (unsigned i = 0; i < DelayLines; i++)
	{
		m_Line[i].Clear ();
	}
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
		m_nLength[i] = Scaled (PaperLength[i]);
	}
	for (unsigned i = 0; i < OutputTaps; i++)
	{
		m_nTap[i] = Scaled (s_OutputTap[i].nSamples);
	}

	// At most half the shorter modulated line, so its delay stays positive
	float fExcursion = m_fParameter[ParameterModulation] * PaperExcursion * m_fSampleRate / PaperRate;
	float fMost = 0.5f * m_nLength[Left672];
	m_fExcursion = fExcursion < fMost ? fExcursion : fMost;

	// The long delays' (each much longer than its excursion)
	m_fTankExcursion = m_fParameter[ParameterTankModulation] * PaperExcursion * m_fSampleRate / PaperRate;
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
float32_t CDattorroReverb::Interpolated (const CDelayLine &rLine, float32_t fDelay,
					 float32_t &rState)
{
	unsigned nWhole = (unsigned) (fDelay - 0.5f);
	float32_t fFraction = fDelay - nWhole;
	float32_t eta = (1.0f - fFraction) / (1.0f + fFraction);
	rState = eta * (rLine.Tap (nWhole) - rState) + rLine.Tap (nWhole + 1);
	return rState;
}

// An allpass whose delay is modulated (fDelay, in samples, not whole)
float32_t CDattorroReverb::ModulatedAllpass (CDelayLine &rLine, float32_t x, float32_t g,
					     float32_t fDelay, float32_t &rState)
{
	float32_t fDelayed = Interpolated (rLine, fDelay, rState);

	float32_t v = x - g * fDelayed;
	rLine.Write (v);
	return fDelayed + g * v;
}

void CDattorroReverb::Process (const float32_t *pInL, const float32_t *pInR,
			       float32_t *pOutL, float32_t *pOutR, unsigned nFrames)
{
	// The LFO (a "magic circle" oscillator: two multiplies a sample) drifts
	// slowly in amplitude: set it back to 1 once a block
	float32_t fNorm = 1.0f / sqrtf (m_fSin * m_fSin + m_fCos * m_fCos);
	m_fSin *= fNorm;
	m_fCos *= fNorm;
	fNorm = 1.0f / sqrtf (m_fTankSin * m_fTankSin + m_fTankCos * m_fTankCos);
	m_fTankSin *= fNorm;
	m_fTankCos *= fNorm;

	const float32_t fLeftDelay = (float32_t) m_nLength[Left672];
	const float32_t fRightDelay = (float32_t) m_nLength[Right908];
	const float32_t fLeftTankDelay = (float32_t) m_nLength[Left4453];
	const float32_t fRightTankDelay = (float32_t) m_nLength[Right4217];
	const bool bTankModulated = m_fTankExcursion > 0.0f;
	CDelayLine *L = m_Line;
	const unsigned *n = m_nLength;

	// Frozen, the tank keeps what it has: its input is shut, its gain all
	// but 1, and its filters stand aside (the low cut's follows on, to be
	// ready). The gains move to their new values across the block, so
	// freezing does not click.
	const bool bFrozen = m_fParameter[ParameterFreeze] != 0.0f;
	const float32_t fDamping = bFrozen ? 1.0f : m_fDamping;
	if (!bFrozen)
	{
		m_fFrozenEnergy = 0.0f;
	}
	else if (m_fFrozenEnergy == 0.0f)
	{
		m_fFrozenEnergy = m_fTankEnergy > 1e-20f ? m_fTankEnergy : 1e-20f;
	}
	const float32_t fTankDecay = !bFrozen ? m_fDecay
				   : m_fTankEnergy > m_fFrozenEnergy ? FreezeTrim : FreezeDecay;
	float32_t fEnergy = 0.0f;
	const float32_t fTankInput = bFrozen ? 0.0f : 1.0f;
	const float32_t fStep = nFrames ? 1.0f / nFrames : 0.0f;
	const float32_t fDecayStep = (fTankDecay - m_fTankDecay) * fStep;
	const float32_t fInputStep = (fTankInput - m_fTankInput) * fStep;

	for (unsigned i = 0; i < nFrames; i++)
	{
		float32_t x = 0.5f * (pInL[i] + pInR[i]);

		L[PreDelay].Write (x);
		x = L[PreDelay].Tap (n[PreDelay]);
		m_fInputLowPass += m_fBandwidth * (x - m_fInputLowPass);

		x = L[Input142].Allpass (m_fInputLowPass, m_fInputDiffusion1, n[Input142]);
		x = L[Input107].Allpass (x, m_fInputDiffusion1, n[Input107]);
		x = L[Input379].Allpass (x, m_fInputDiffusion2, n[Input379]);
		x = L[Input277].Allpass (x, m_fInputDiffusion2, n[Input277]);

		// The tank: each half is fed by the end of the other
		m_fTankDecay += fDecayStep;
		m_fTankInput += fInputStep;
		const float32_t fDecay = m_fTankDecay;
		x *= m_fTankInput;
		float32_t fLeft = x + fDecay * L[Right3163].Tap (n[Right3163]);
		float32_t fRight = x + fDecay * L[Left3720].Tap (n[Left3720]);

		m_fSin += m_fLFOStep * m_fCos;
		m_fCos -= m_fLFOStep * m_fSin;
		m_fTankSin += m_fTankLFOStep * m_fTankCos;
		m_fTankCos -= m_fTankLFOStep * m_fTankSin;

		// The modulated allpasses have the sign of their coefficient
		// reversed (figure 1)
		fLeft = ModulatedAllpass (L[Left672], fLeft, -m_fDecayDiffusion1,
					  fLeftDelay + m_fExcursion * m_fSin, m_fLeftAllpass);
		L[Left4453].Write (fLeft);
		fLeft = bTankModulated
			? Interpolated (L[Left4453], fLeftTankDelay + m_fTankExcursion * m_fTankSin, m_fLeftTank)
			: L[Left4453].Tap (n[Left4453]);
		m_fLeftLowPass += fDamping * (fLeft - m_fLeftLowPass);
		m_fLeftHighPass += m_fLowCut * (m_fLeftLowPass - m_fLeftHighPass);
		fLeft = m_fLeftLowPass - (bFrozen ? 0.0f : m_fLeftHighPass);
		fLeft = L[Left1800].Allpass (fDecay * fLeft, m_fDecayDiffusion2, n[Left1800]);
		L[Left3720].Write (fLeft);

		fRight = ModulatedAllpass (L[Right908], fRight, -m_fDecayDiffusion1,
					   fRightDelay + m_fExcursion * m_fCos, m_fRightAllpass);
		L[Right4217].Write (fRight);
		fRight = bTankModulated
			? Interpolated (L[Right4217], fRightTankDelay + m_fTankExcursion * m_fTankCos, m_fRightTank)
			: L[Right4217].Tap (n[Right4217]);
		m_fRightLowPass += fDamping * (fRight - m_fRightLowPass);
		m_fRightHighPass += m_fLowCut * (m_fRightLowPass - m_fRightHighPass);
		fRight = m_fRightLowPass - (bFrozen ? 0.0f : m_fRightHighPass);
		fRight = L[Right2656].Allpass (fDecay * fRight, m_fDecayDiffusion2, n[Right2656]);
		L[Right3163].Write (fRight);
		fEnergy += fLeft * fLeft + fRight * fRight;

		float32_t fOutL = 0.0f;
		float32_t fOutR = 0.0f;
		const unsigned nHalf = OutputTaps / 2;
		for (unsigned j = 0; j < nHalf; j++)
		{
			const TTap &rLeft = s_OutputTap[j];
			const TTap &rRight = s_OutputTap[nHalf + j];
			fOutL += rLeft.fSign * L[rLeft.nLine].Tap (m_nTap[j]);
			fOutR += rRight.fSign * L[rRight.nLine].Tap (m_nTap[nHalf + j]);
		}
		pOutL[i] = (TapGain * OutputGain) * fOutL;
		pOutR[i] = (TapGain * OutputGain) * fOutR;

		for (unsigned j = 0; j < DelayLines; j++)
		{
			L[j].Advance ();
		}
	}

	m_fTankDecay = fTankDecay;	// exactly, as the ramps end
	m_fTankInput = fTankInput;

	if (nFrames)
	{
		float32_t k = nFrames / (EnergyTime * m_fSampleRate);
		m_fTankEnergy += (k < 1.0f ? k : 1.0f) * (fEnergy / nFrames - m_fTankEnergy);
	}
}
