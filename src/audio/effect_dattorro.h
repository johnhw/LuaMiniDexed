//
// effect_dattorro.h
//
// Jon Dattorro's plate reverb, from "Effect Design, Part 1: Reverberator
// and Other Filters", J. Audio Eng. Soc. 45(9), 1997 (figure 1 and table 1),
// as a send effect: the stereo send is mixed to mono, as the paper's input
// is, and the reverb's own stereo output (the wet signal only) is written.
//
// Ported to C++ from https://github.com/johnhw/dattoro_reverb (C).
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
#ifndef _effect_dattorro_h
#define _effect_dattorro_h

#include <arm_math.h>

class CDattorroReverb
{
public:
	// Each is clamped to its range
	enum TParameter
	{
		ParameterPreDelay,		// ms before the reverb starts, 0..500
		ParameterBandwidth,		// Hz, the input's low pass (the paper's
						// "bandwidth"), 20..20000
		ParameterDamping,		// Hz, the tank's low pass, 20..20000
		ParameterDecay,			// 0..0.99, the tail's length
		ParameterDecayDiffusion1,	// 0..0.9, the tank's modulated allpasses
		ParameterDecayDiffusion2,	// 0..0.9, its other allpasses; < 0: from
						// the decay, as the paper sets it
		ParameterInputDiffusion1,	// 0..0.9, the first two input allpasses
		ParameterInputDiffusion2,	// 0..0.9, the other two
		ParameterModulation,		// 0..4, the depth: 1 is the paper's
						// excursion (16 samples at 29761 Hz)
		ParameterModulationRate,	// Hz, 0..10
		ParameterSize,			// 0.25..2, scales every delay
		ParameterUnknown
	};

	// The output's gain after the paper's taps: matched to the plate
	// reverb's level at the performance's default settings (within 1 dB;
	// tests/host/reverb, "level")
	static constexpr float OutputGain = 0.5f;

	CDattorroReverb (float32_t fSampleRate);
	~CDattorroReverb (void);

	void SetParameter (TParameter Parameter, float fValue);
	float GetParameter (TParameter Parameter) const;

	// The performance's reverb settings, 0..1 as AudioEffectPlateReverb takes
	// them, mapped onto the parameters above
	void SetSize (float fValue);		// the decay
	void SetHighDamp (float fValue);	// the damping
	void SetLowPass (float fValue);		// the bandwidth
	void SetDiffusion (float fValue);	// decay diffusion 1

	void Clear (void);			// silences the tail

	// Writes the wet signal for the send's input (nFrames in each)
	void Process (const float32_t *pInL, const float32_t *pInR,
		      float32_t *pOutL, float32_t *pOutR, unsigned nFrames);

private:
	// A delay line: a power-of-two buffer, written once per sample at the
	// reverb's write position. Tap (n) is the sample written n samples ago
	// (0: this sample's, once written).
	struct TDelay
	{
		float32_t *pBuffer;
		unsigned nMask;
		unsigned nLength;	// the delay, in samples (at the current size)
	};

	enum TDelayLine			// the paper's lengths at 29761 Hz
	{
		Input142, Input107, Input379, Input277,
		Left672, Left4453, Left1800, Left3720,
		Right908, Right4217, Right2656, Right3163,
		PreDelay,
		DelayLines
	};

	// An output tap: a line, samples back from its input (at 29761 Hz), sign
	struct TTap
	{
		TDelayLine nLine;
		unsigned nSamples;
		float fSign;
	};
	static const unsigned OutputTaps = 14;
	static const TTap s_OutputTap[OutputTaps];

	float32_t Tap (const TDelay &rDelay, unsigned nAgo) const
	{
		return rDelay.pBuffer[(m_nWrite - nAgo) & rDelay.nMask];
	}

	void Write (TDelay &rDelay, float32_t fValue)
	{
		rDelay.pBuffer[m_nWrite & rDelay.nMask] = fValue;
	}

	// An allpass on a delay line: x is fed back with -g, as the paper draws it
	float32_t Allpass (TDelay &rDelay, float32_t x, float32_t g)
	{
		float32_t fDelayed = Tap (rDelay, rDelay.nLength);
		float32_t v = x - g * fDelayed;
		Write (rDelay, v);
		return fDelayed + g * v;
	}

	float32_t ModulatedAllpass (TDelay &rDelay, float32_t x, float32_t g,
				    float32_t fDelay, float32_t &rState);
	unsigned Scaled (unsigned nSamples) const;	// at 29761 Hz, to this size
	void ApplySize (void);
	void ApplyDecay (void);

private:
	float32_t m_fSampleRate;
	float32_t *m_pPool;		// every delay line's buffer
	TDelay m_Delay[DelayLines];
	unsigned m_nWrite;

	float m_fParameter[ParameterUnknown];

	// The coefficients the audio uses (from the parameters)
	float32_t m_fBandwidth;		// one-pole low pass: y += k * (x - y)
	float32_t m_fDamping;
	float32_t m_fDecay;
	float32_t m_fDecayDiffusion1;
	float32_t m_fDecayDiffusion2;
	float32_t m_fInputDiffusion1;
	float32_t m_fInputDiffusion2;
	float32_t m_fExcursion;		// samples
	float32_t m_fLFOStep;		// 2 sin (pi f / fs)
	unsigned m_nTap[OutputTaps];	// the output taps, scaled

	// The state
	float32_t m_fInputLowPass;
	float32_t m_fLeftLowPass;
	float32_t m_fRightLowPass;
	float32_t m_fLeftAllpass;	// the modulated allpasses' interpolation
	float32_t m_fRightAllpass;
	float32_t m_fSin;		// the LFO, in quadrature
	float32_t m_fCos;
};

#endif
