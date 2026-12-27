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

#include "effect_param.h"

// X (id, name, least, most, default, step, unit, choices, flags, doc): effect_param.h
#define EQ_PARAMETERS(X)								\
	X (LowFreq, "low_freq", 20.0f, 20000.0f, 100.0f, 1.06f, "Hz", 0, FlagLog, "Hz, the low shelf's midpoint (half its gain)") \
	X (LowGain, "low_gain", -24.0f, 24.0f, 0.0f, 0.5f, "dB", 0, FlagNone, "dB (0: off)") \
	X (Mid1Freq, "mid1_freq", 20.0f, 20000.0f, 400.0f, 1.06f, "Hz", 0, FlagLog, "Hz, peak 1's centre") \
	X (Mid1Gain, "mid1_gain", -24.0f, 24.0f, 0.0f, 0.5f, "dB", 0, FlagNone, "dB (0: off)") \
	X (Mid1Q, "mid1_q", 0.1f, 10.0f, 1.0f, 1.12f, "", 0, FlagLog, "higher is narrower (1: about 1.4 octaves)") \
	X (Mid2Freq, "mid2_freq", 20.0f, 20000.0f, 1500.0f, 1.06f, "Hz", 0, FlagLog, "Hz, peak 2's centre") \
	X (Mid2Gain, "mid2_gain", -24.0f, 24.0f, 0.0f, 0.5f, "dB", 0, FlagNone, "dB (0: off)") \
	X (Mid2Q, "mid2_q", 0.1f, 10.0f, 1.0f, 1.12f, "", 0, FlagLog, "higher is narrower (1: about 1.4 octaves)") \
	X (Mid3Freq, "mid3_freq", 20.0f, 20000.0f, 5000.0f, 1.06f, "Hz", 0, FlagLog, "Hz, peak 3's centre") \
	X (Mid3Gain, "mid3_gain", -24.0f, 24.0f, 0.0f, 0.5f, "dB", 0, FlagNone, "dB (0: off)") \
	X (Mid3Q, "mid3_q", 0.1f, 10.0f, 1.0f, 1.12f, "", 0, FlagLog, "higher is narrower (1: about 1.4 octaves)") \
	X (HighFreq, "high_freq", 20.0f, 20000.0f, 8000.0f, 1.06f, "Hz", 0, FlagLog, "Hz, the high shelf's midpoint (half its gain)") \
	X (HighGain, "high_gain", -24.0f, 24.0f, 0.0f, 0.5f, "dB", 0, FlagNone, "dB (0: off)")

class CEqualizer final : public CInsert
{
public:
	// Each is clamped to its range. A gain of 0 dB turns its band off.
	enum TParameter { EQ_PARAMETERS (EFFECT_ENUM) ParameterUnknown };

	static const TEffectParameter Parameters[ParameterUnknown];

	CEqualizer (float fSampleRate);

	void SetParameter (unsigned nParam, float fValue) override;
	float GetParameter (unsigned nParam) const override;

	// Every band's gain is 0 dB: nothing is to be heard of it
	bool IsFlat (void) const;
	bool IsSet (void) const override { return !IsFlat (); }
	// And has been for a block: Process need not be called
	bool IsOff (void) const override { return m_nBandsOn == 0; }

	// From silence: what is set is heard at once
	void Clear (void) override;

	// Filters pL and pR in place (nFrames in each)
	void Process (float *pL, float *pR, unsigned nFrames) override;

private:
	enum TBand { BandLow, BandMid1, BandMid2, BandMid3, BandHigh, BandUnknown };

	// A band: a state variable filter (Andrew Simper's, cytomic.com/technical-papers). Its state
	// is of the signal's own size, so the filter may change at any time (a biquad's means
	// something else to the next coefficients: a jump of the frequency was a thump far over full
	// scale). What comes out is so much of the input and of each state; a change of those
	// shares goes in a line over a block.
	struct TOutput { float fIn, fState1, fState2; };
	struct TFilter
	{
		bool bOn;			// to be processed: heard, or about to stop
		float a, b, c;			// how the state goes on
		TOutput Output, Applied;	// as set, and as the last block ended
		float z[2][2];			// the state, per channel
	};

	bool IsFlat (TBand Band) const;
	void ApplyBand (TBand Band);
	template <bool bMoving> static void Filter (TFilter &rFilter, float *pL, float *pR, unsigned nFrames);

private:
	float m_fSampleRate;
	float m_fParameter[ParameterUnknown];
	TFilter m_Band[BandUnknown];
	unsigned m_nBandsOn;
};

#endif
