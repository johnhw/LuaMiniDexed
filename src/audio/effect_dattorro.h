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

#include "effect_param.h"
#include "delayline.h"

// X (id, name, least, most, default, step, unit, choices, flags, doc): effect_param.h
#define DATTORRO_PARAMETERS(X)								\
	X (PreDelay, "predelay", 0.0f, 500.0f, 0.0f, 5.0f, "ms", 0, FlagNone, "ms before the tail starts") \
	X (Bandwidth, "bandwidth", 20.0f, 20000.0f, 20000.0f, 1.06f, "Hz", 0, FlagHidden, "Hz, the input's low pass (the paper's 'bandwidth'), 20..20000") \
	X (Damping, "damping", 20.0f, 20000.0f, 20000.0f, 1.06f, "Hz", 0, FlagHidden, "Hz, the tank's low pass, 20..20000") \
	X (Decay, "decay", 0.0f, 0.99f, 0.5f, 0.01f, "", 0, FlagHidden, "0..0.99, the tail's length") \
	X (DecayDiffusion1, "decay_diffusion_1", 0.0f, 0.9f, 0.7f, 0.01f, "", 0, FlagHidden, "0..0.9, the tank's modulated allpasses") \
	X (DecayDiffusion2, "decay_diffusion_2", -1.0f, 0.9f, -1.0f, 0.01f, "", 0, FlagHidden, "0..0.9, its other allpasses; < 0: from the decay, as the paper sets it") \
	X (InputDiffusion1, "input_diffusion_1", 0.0f, 0.9f, 0.75f, 0.01f, "", 0, FlagNone, "the first two input allpasses: how much the input is smeared") \
	X (InputDiffusion2, "input_diffusion_2", 0.0f, 0.9f, 0.625f, 0.01f, "", 0, FlagNone, "the other two") \
	X (Modulation, "modulation", 0.0f, 4.0f, 1.0f, 0.05f, "", 0, FlagNone, "the depth of the tail's chorus (1: the paper's)") \
	X (ModulationRate, "modulation_rate", 0.0f, 10.0f, 1.0f, 0.05f, "Hz", 0, FlagNone, "Hz") \
	X (Size, "size", 0.25f, 2.0f, 1.0f, 0.05f, "", 0, FlagNone, "scales every delay (1: the paper's)") \
	X (TankModulation, "tank_modulation", 0.0f, 8.0f, 0.0f, 0.1f, "", 0, FlagNone, "the depth of a slower chorus on the tank's long delays (0: none): a long tail rings less") \
	X (LowCut, "low_cut", 0.0f, 1000.0f, 0.0f, 10.0f, "Hz", 0, FlagNone, "Hz, a high pass in the tank (0: none): a long tail does not boom") \
	X (Freeze, "freeze", 0.0f, 1.0f, 0.0f, 1.0f, "", "off,on", FlagNone, "holds the tail (what comes in is not added) until it is false again")

class CDattorroReverb final : public CEffect
{
public:
	// Each is clamped to its range
	enum TParameter { DATTORRO_PARAMETERS (EFFECT_ENUM) ParameterUnknown };

	static const TEffectParameter Parameters[ParameterUnknown];

	// The output's gain after the paper's taps: set by ear on the Pi, so
	// that the performance's default reverb level (99) is as wet as level
	// 65 sounded right with the earlier gain of 0.5 (tests/host/reverb,
	// "level", prints it against the plate's: on white noise Dattorro is
	// the louder at the defaults, its low pass being the more open)
	static constexpr float OutputGain = 0.33f;

	CDattorroReverb (float fSampleRate);
	~CDattorroReverb (void);

	void SetParameter (unsigned nParam, float fValue) override;
	float GetParameter (unsigned nParam) const override;

	// The performance's reverb settings, 0..1 as AudioEffectPlateReverb takes
	// them, mapped onto the parameters above
	void SetSize (float fValue);		// the decay
	void SetHighDamp (float fValue);	// the damping
	void SetLowPass (float fValue);		// the bandwidth
	void SetDiffusion (float fValue);	// decay diffusion 1

	void Clear (void) override;			// silences the tail
	// The same a part at a time, as its lines are up to 2 MB (at 192 kHz) and a chunk is short:
	// true once all is done. Not to be processed until then
	bool ClearSome (void) override;

	// Writes the wet signal for the send's input (nFrames in each)
	void Process (const float *pInL, const float *pInR,
		      float *pOutL, float *pOutR, unsigned nFrames);

private:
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

	static float Interpolated (const CDelayLine &rLine, float fDelay,
				       float &rState);
	template <bool bMoving> void Run (const float *pInL, const float *pInR,
					  float *pOutL, float *pOutR, unsigned nFrames);
	unsigned Scaled (unsigned nSamples) const;	// at 29761 Hz, to this size
	void ApplySize (void);
	void ApplyDecay (void);

private:
	float m_fSampleRate;
	CDelayLine m_Line[DelayLines];
	unsigned m_nClearLine = 0, m_nClearAt = 0;	// ClearSome's place
	// Where the lines are read, at the size set. A change goes over a block from the old places
	// to the new ones: both are read (moved at once, the whole tail clicks)
	struct TPlaces
	{
		unsigned nLength[DelayLines];	// each line's delay, in samples
		unsigned nTap[OutputTaps];
		float fExcursion;		// samples
		float fTankExcursion;		// samples, on the long delays
	};
	TPlaces m_Now, m_To;		// as played, and as set
	bool m_bMoving;			// they differ

	float m_fParameter[ParameterUnknown];

	// The coefficients the audio uses (from the parameters)
	float m_fBandwidth;		// one-pole low pass: y += k * (x - y)
	float m_fDamping;
	float m_fDecay;
	float m_fDecayDiffusion1;
	float m_fDecayDiffusion2;
	float m_fInputDiffusion1;
	float m_fInputDiffusion2;
	float m_fLFOStep;		// 2 sin (pi f / fs)
	float m_fTankLFOStep;	// the same, at 0.618 of the rate
	float m_fLowCut;		// one-pole coefficient (0: none)

	// The state
	float m_fInputLowPass;
	float m_fLeftLowPass;
	float m_fRightLowPass;
	float m_fLeftAllpass;	// the modulated allpasses' interpolation
	float m_fRightAllpass;
	float m_fSin;		// the LFO, in quadrature
	float m_fCos;
	float m_fTankSin;		// the long delays' LFO
	float m_fTankCos;
	float m_fLeftTank;		// the long delays' interpolation
	float m_fRightTank;
	float m_fLeftHighPass;	// the low cut's low passes
	float m_fRightHighPass;
	float m_fTankDecay;		// the tank's gain and its input's, as
	float m_fTankInput;		// the last block left them (ramped)
	float m_fTankEnergy;	// the tank's mean square, smoothed
	float m_fFrozenEnergy;	// the same as it froze (0: not frozen)
};

#endif
