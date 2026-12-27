//
// effect_compressor.h
//
// A compressor on the stereo mix, with the parameters (and the method) of
// each TG's own, Synth_Dexed's Compressor: a DC blocker (a 20 Hz high
// pass), the pre-gain, then the level (the signal's power, smoothed) in
// dB; above the threshold the gain brings it down by the ratio, and moves
// to that gain at the attack's time constant (down) or the release's (up).
// The two channels are linked: one level (their mean power), one gain, so
// the image does not move. Never louder: no make-up gain.
//
// Per frame: two biquads, a log and an exponential.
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
#ifndef _effect_compressor_h
#define _effect_compressor_h

#include "effect_param.h"

// X (id, name, least, most, default, step, unit, choices, flags, doc): effect_param.h
#define COMPRESSOR_PARAMETERS(X)								\
	X (PreGain, "pre_gain", -24.0f, 24.0f, 0.0f, 0.5f, "dB", 0, FlagNone, "dB before it") \
	X (Threshold, "threshold", -60.0f, 0.0f, -12.0f, 0.5f, "dB", 0, FlagNone, "dBFS: compression starts above it (the mix's level, before the master volume)") \
	X (Ratio, "ratio", 1.0f, 20.0f, 2.0f, 1.06f, "", 0, FlagLog, "dB in for each dB out above the threshold (1: none)") \
	X (Attack, "attack", 1.0f, 1000.0f, 5.0f, 1.12f, "ms", 0, FlagLog, "ms, the gain's time constant down") \
	X (Release, "release", 10.0f, 5000.0f, 200.0f, 1.12f, "ms", 0, FlagLog, "ms, and up")

class CCompressor final : public CInsert
{
public:
	// Each is clamped to its range (the TGs' compressors have the same:
	// core/tgparam.h, in whole steps)
	enum TParameter { COMPRESSOR_PARAMETERS (EFFECT_ENUM) ParameterUnknown };

	static const TEffectParameter Parameters[ParameterUnknown];

	CCompressor (float fSampleRate);

	void SetParameter (unsigned nParam, float fValue) override;
	float GetParameter (unsigned nParam) const override;

	// The gain now, in dB (0 or less; tests)
	float GetGain (void) const { return m_fGain; }

	void Clear (void) override;

	// Compresses pL and pR in place (nFrames in each)
	void Process (float *pL, float *pR, unsigned nFrames) override;

private:
	void Update (void);

private:
	float m_fSampleRate;
	float m_fParameter[ParameterUnknown];

	// derived (Update)
	float m_fPreGain;		// linear
	float m_fPreGainApplied;	// goes to it over a block
	float m_fSlope;			// 1 / ratio - 1: dB of gain per dB above
	float m_fAttack;		// the one-pole constants: the gain's
	float m_fRelease;
	float m_fLevelConst;		// the level's (a fifth of the shorter, 2 ms at least)

	// the DC blocker: a second-order Butterworth high pass at 20 Hz
	float m_b0, m_b1, m_b2, m_a1, m_a2;
	float m_z[2][2];		// its state, per channel (direct form II transposed)

	float m_fPower;			// the level, smoothed (power, not dB)
	float m_fGain;			// dB
};

#endif
