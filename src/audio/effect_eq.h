//
// effect_eq.h
//
// A five-band equalizer on the stereo mix: a low shelf, three peaks and a
// high shelf, each a biquad (the RBJ "Audio EQ Cookbook" filters). Set in
// dB and Hz. A band whose gain is 0 dB is off and costs nothing; with every
// band off the EQ is out of the signal path.
//
// Per sample and channel, 5 multiplies for each band that is on.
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
#ifndef _effect_eq_h
#define _effect_eq_h

#include <arm_math.h>
#include "effect_param.h"

class CEqualizer
{
public:
	// Each is clamped to its range. A gain of 0 dB turns its band off.
	enum TParameter
	{
		ParameterLowFreq,	// Hz, the low shelf's midpoint, 20..20000
		ParameterLowGain,	// dB, -18..18
		ParameterMid1Freq,	// Hz, the first peak's centre, 20..20000
		ParameterMid1Gain,	// dB, -18..18
		ParameterMid1Q,		// its Q, 0.1..10 (1: about 1.4 octaves wide)
		ParameterMid2Freq,
		ParameterMid2Gain,
		ParameterMid2Q,
		ParameterMid3Freq,
		ParameterMid3Gain,
		ParameterMid3Q,
		ParameterHighFreq,	// Hz, the high shelf's midpoint, 20..20000
		ParameterHighGain,	// dB, -18..18
		ParameterUnknown
	};

	// Each parameter's name, range, default, step and unit (effect_param.h)
	static const TEffectParameter Parameters[ParameterUnknown];

	CEqualizer (float32_t fSampleRate);

	void SetParameter (TParameter Parameter, float fValue);
	float GetParameter (TParameter Parameter) const;

	// Every band's gain is 0 dB: Process need not be called
	bool IsOff (void) const { return m_nBandsOn == 0; }

	void Clear (void);

	// Filters pL and pR in place (nFrames in each)
	void Process (float32_t *pL, float32_t *pR, unsigned nFrames);

private:
	enum TBand { BandLow, BandMid1, BandMid2, BandMid3, BandHigh, BandUnknown };

	struct TBiquad
	{
		bool bOn;
		float32_t b0, b1, b2, a1, a2;	// normalized: a0 is 1
		float32_t z[2][2];		// the state, per channel
	};

	void ApplyBand (TBand Band);

private:
	float32_t m_fSampleRate;
	float m_fParameter[ParameterUnknown];
	TBiquad m_Band[BandUnknown];
	unsigned m_nBandsOn;
};

#endif
