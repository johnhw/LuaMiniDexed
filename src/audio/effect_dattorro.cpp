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
#include <string.h>
#include <assert.h>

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

static const struct
{
	float fMin;
	float fMax;
	float fDefault;		// the paper's values (table 1)
}
Range[CDattorroReverb::ParameterUnknown] =
{
	{ 0.0f, 500.0f, 0.0f },		// PreDelay (ms)
	{ 20.0f, 20000.0f, 20000.0f },	// Bandwidth (Hz): wide open
	{ 20.0f, 20000.0f, 20000.0f },	// Damping (Hz): wide open
	{ 0.0f, 0.99f, 0.5f },		// Decay
	{ 0.0f, 0.9f, 0.7f },		// DecayDiffusion1
	{ -1.0f, 0.9f, -1.0f },		// DecayDiffusion2: from the decay
	{ 0.0f, 0.9f, 0.75f },		// InputDiffusion1
	{ 0.0f, 0.9f, 0.625f },		// InputDiffusion2
	{ 0.0f, 4.0f, 1.0f },		// Modulation
	{ 0.0f, 10.0f, 1.0f },		// ModulationRate (Hz)
	{ 0.25f, 2.0f, 1.0f },		// Size
};

static unsigned PowerOfTwo (unsigned nAtLeast)
{
	unsigned n = 1;
	while (n < nAtLeast)
	{
		n <<= 1;
	}
	return n;
}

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
:	m_fSampleRate (fSampleRate),
	m_nWrite (0)
{
	// Each buffer holds its line at the largest size, with the modulation's
	// largest excursion (and one more sample to interpolate)
	float fMost = Range[ParameterSize].fMax * fSampleRate / PaperRate;
	unsigned nExcursion = (unsigned) (Range[ParameterModulation].fMax * PaperExcursion
					  * fSampleRate / PaperRate) + 2;
	unsigned nSize[DelayLines];
	unsigned nTotal = 0;
	for (unsigned i = 0; i < DelayLines; i++)
	{
		unsigned nLongest = i == PreDelay
				    ? (unsigned) (Range[ParameterPreDelay].fMax * fSampleRate / 1000.0f)
				    : (unsigned) (PaperLength[i] * fMost) + nExcursion;
		nSize[i] = PowerOfTwo (nLongest + 2);
		nTotal += nSize[i];
	}

	m_pPool = new float32_t[nTotal];
	assert (m_pPool);
	float32_t *pBuffer = m_pPool;
	for (unsigned i = 0; i < DelayLines; i++)
	{
		m_Delay[i].pBuffer = pBuffer;
		m_Delay[i].nMask = nSize[i] - 1;
		m_Delay[i].nLength = 1;
		pBuffer += nSize[i];
	}

	for (unsigned i = 0; i < ParameterUnknown; i++)
	{
		m_fParameter[i] = Range[i].fDefault;
	}
	for (unsigned i = 0; i < ParameterUnknown; i++)
	{
		SetParameter ((TParameter) i, Range[i].fDefault);
	}

	Clear ();
}

CDattorroReverb::~CDattorroReverb (void)
{
	delete [] m_pPool;
	m_pPool = 0;
}

void CDattorroReverb::SetParameter (TParameter Parameter, float fValue)
{
	if (Parameter >= ParameterUnknown || !(fValue == fValue))	// also NAN
	{
		return;
	}

	fValue = Clamp (fValue, Range[Parameter].fMin, Range[Parameter].fMax);
	m_fParameter[Parameter] = fValue;

	switch (Parameter)
	{
	case ParameterPreDelay:
		m_Delay[PreDelay].nLength = (unsigned) (fValue * m_fSampleRate / 1000.0f + 0.5f);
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
	case ParameterSize:
		ApplySize ();
		break;

	case ParameterModulationRate:
		m_fLFOStep = 2.0f * sinf (Pi * fValue / m_fSampleRate);
		break;

	default:
		break;
	}
}

float CDattorroReverb::GetParameter (TParameter Parameter) const
{
	return Parameter < ParameterUnknown ? m_fParameter[Parameter] : 0.0f;
}

// The performance's settings. The ranges are chosen to sound like the plate
// reverb's at the same settings.
void CDattorroReverb::SetSize (float fValue)
{
	SetParameter (ParameterDecay, 0.25f + 0.7f * Clamp (fValue, 0.0f, 1.0f));
}

void CDattorroReverb::SetHighDamp (float fValue)	// 0: 20 kHz .. 1: 500 Hz
{
	SetParameter (ParameterDamping, 20000.0f * powf (500.0f / 20000.0f, Clamp (fValue, 0.0f, 1.0f)));
}

// The plate reverb's low pass: a one-pole with coefficient 0.05 + 0.95 n^3
void CDattorroReverb::SetLowPass (float fValue)
{
	fValue = Clamp (fValue, 0.0f, 1.0f);
	float k = 0.05f + 0.95f * fValue * fValue * fValue;
	float fHz = k < 0.999f ? -logf (1.0f - k) * m_fSampleRate / (2.0f * Pi)
			       : Range[ParameterBandwidth].fMax;
	SetParameter (ParameterBandwidth, fHz);
}

void CDattorroReverb::SetDiffusion (float fValue)
{
	SetParameter (ParameterDecayDiffusion1, 0.2f + 0.7f * Clamp (fValue, 0.0f, 1.0f));
}

void CDattorroReverb::Clear (void)
{
	for (unsigned i = 0; i < DelayLines; i++)
	{
		memset (m_Delay[i].pBuffer, 0, (m_Delay[i].nMask + 1) * sizeof (float32_t));
	}
	m_fInputLowPass = 0.0f;
	m_fLeftLowPass = 0.0f;
	m_fRightLowPass = 0.0f;
	m_fLeftAllpass = 0.0f;
	m_fRightAllpass = 0.0f;
	m_fSin = 0.0f;
	m_fCos = 1.0f;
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
		m_Delay[i].nLength = Scaled (PaperLength[i]);
	}
	for (unsigned i = 0; i < OutputTaps; i++)
	{
		m_nTap[i] = Scaled (s_OutputTap[i].nSamples);
	}

	// At most half the shorter modulated line, so its delay stays positive
	float fExcursion = m_fParameter[ParameterModulation] * PaperExcursion * m_fSampleRate / PaperRate;
	float fMost = 0.5f * m_Delay[Left672].nLength;
	m_fExcursion = fExcursion < fMost ? fExcursion : fMost;
}

// Decay diffusion 2 follows the decay unless it is set (table 1: decay +
// 0.15, from 0.25 to 0.5)
void CDattorroReverb::ApplyDecay (void)
{
	m_fDecay = m_fParameter[ParameterDecay];
	float fDiffusion2 = m_fParameter[ParameterDecayDiffusion2];
	m_fDecayDiffusion2 = fDiffusion2 >= 0.0f ? fDiffusion2 : Clamp (m_fDecay + 0.15f, 0.25f, 0.5f);
}

// An allpass whose delay is modulated (fDelay, in samples, not whole). The
// delayed value is read with allpass interpolation, which does not low-pass
// the tank as linear interpolation would; its fraction is kept in 0.5..1.5,
// away from the interpolator's pole at 0.
float32_t CDattorroReverb::ModulatedAllpass (TDelay &rDelay, float32_t x, float32_t g,
					     float32_t fDelay, float32_t &rState)
{
	unsigned nWhole = (unsigned) (fDelay - 0.5f);
	float32_t fFraction = fDelay - nWhole;
	float32_t eta = (1.0f - fFraction) / (1.0f + fFraction);
	float32_t fDelayed = eta * (Tap (rDelay, nWhole) - rState) + Tap (rDelay, nWhole + 1);
	rState = fDelayed;

	float32_t v = x - g * fDelayed;
	Write (rDelay, v);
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

	const float32_t fLeftDelay = (float32_t) m_Delay[Left672].nLength;
	const float32_t fRightDelay = (float32_t) m_Delay[Right908].nLength;

	for (unsigned i = 0; i < nFrames; i++)
	{
		float32_t x = 0.5f * (pInL[i] + pInR[i]);

		Write (m_Delay[PreDelay], x);
		x = Tap (m_Delay[PreDelay], m_Delay[PreDelay].nLength);
		m_fInputLowPass += m_fBandwidth * (x - m_fInputLowPass);

		x = Allpass (m_Delay[Input142], m_fInputLowPass, m_fInputDiffusion1);
		x = Allpass (m_Delay[Input107], x, m_fInputDiffusion1);
		x = Allpass (m_Delay[Input379], x, m_fInputDiffusion2);
		x = Allpass (m_Delay[Input277], x, m_fInputDiffusion2);

		// The tank: each half is fed by the end of the other
		float32_t fLeft = x + m_fDecay * Tap (m_Delay[Right3163], m_Delay[Right3163].nLength);
		float32_t fRight = x + m_fDecay * Tap (m_Delay[Left3720], m_Delay[Left3720].nLength);

		m_fSin += m_fLFOStep * m_fCos;
		m_fCos -= m_fLFOStep * m_fSin;

		// The modulated allpasses have the sign of their coefficient
		// reversed (figure 1)
		fLeft = ModulatedAllpass (m_Delay[Left672], fLeft, -m_fDecayDiffusion1,
					  fLeftDelay + m_fExcursion * m_fSin, m_fLeftAllpass);
		Write (m_Delay[Left4453], fLeft);
		fLeft = Tap (m_Delay[Left4453], m_Delay[Left4453].nLength);
		m_fLeftLowPass += m_fDamping * (fLeft - m_fLeftLowPass);
		fLeft = Allpass (m_Delay[Left1800], m_fDecay * m_fLeftLowPass, m_fDecayDiffusion2);
		Write (m_Delay[Left3720], fLeft);

		fRight = ModulatedAllpass (m_Delay[Right908], fRight, -m_fDecayDiffusion1,
					   fRightDelay + m_fExcursion * m_fCos, m_fRightAllpass);
		Write (m_Delay[Right4217], fRight);
		fRight = Tap (m_Delay[Right4217], m_Delay[Right4217].nLength);
		m_fRightLowPass += m_fDamping * (fRight - m_fRightLowPass);
		fRight = Allpass (m_Delay[Right2656], m_fDecay * m_fRightLowPass, m_fDecayDiffusion2);
		Write (m_Delay[Right3163], fRight);

		float32_t fOutL = 0.0f;
		float32_t fOutR = 0.0f;
		const unsigned nHalf = OutputTaps / 2;
		for (unsigned j = 0; j < nHalf; j++)
		{
			const TTap &rLeft = s_OutputTap[j];
			const TTap &rRight = s_OutputTap[nHalf + j];
			fOutL += rLeft.fSign * Tap (m_Delay[rLeft.nLine], m_nTap[j]);
			fOutR += rRight.fSign * Tap (m_Delay[rRight.nLine], m_nTap[nHalf + j]);
		}
		pOutL[i] = (TapGain * OutputGain) * fOutL;
		pOutR[i] = (TapGain * OutputGain) * fOutR;

		m_nWrite++;
	}
}
