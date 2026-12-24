//
// effect_delay.h
//
// A stereo feedback delay with a low pass in its loop, so each echo is
// darker than the one before (as tape and bucket-brigade delays sound). A
// send effect: it writes the wet signal only, at its level.
//
// Cheap: per sample and channel, one interpolated read, a one-pole low pass
// and a write. A change of time glides the read position (a short pitch
// bend, as a tape delay's), so it never clicks.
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
#ifndef _effect_delay_h
#define _effect_delay_h

#include <arm_math.h>
#include "effect_param.h"
#include "delayline.h"

class CFeedbackDelay
{
public:
	// Each is clamped to its range
	enum TParameter
	{
		ParameterTimeLeft,	// ms, 1..2000
		ParameterTimeRight,	// ms, 1..2000
		ParameterFeedback,	// 0..0.95, each echo's gain from the last
		ParameterTone,		// Hz, the loop's low pass, 100..20000
					// (20000: none)
		ParameterPingPong,	// 0..1: 1 crosses the feedback, so the
					// echoes alternate left and right
		ParameterLevel,		// 0..4, the wet output (0: off)
		ParameterReverbSend,	// 0..1, how much of the output goes on into
					// the reverb (CMiniDexed mixes it in)
		ParameterUnknown
	};

	// Each parameter's name, range, default, step and unit (effect_param.h)
	static const TEffectParameter Parameters[ParameterUnknown];

	CFeedbackDelay (float32_t fSampleRate);
	~CFeedbackDelay (void);

	void SetParameter (TParameter Parameter, float fValue);
	float GetParameter (TParameter Parameter) const;

	// Off: the level is 0 and has ramped there; Process need not be called.
	// Turned on again, it starts silent (the echoes from before are cleared).
	bool IsOff (void) const
	{
		return m_fLevel == 0.0f && m_fLevelApplied == 0.0f;
	}

	// Silences the echoes; the time is set at once. On the audio core, so
	// the lines (4 MB at 192 kHz) are not zeroed: Process takes what was
	// written before as silent
	void Clear (void);

	// Writes the wet signal for the send's input (nFrames in each)
	void Process (const float32_t *pInL, const float32_t *pInR,
		      float32_t *pOutL, float32_t *pOutR, unsigned nFrames);

private:
	// One channel
	struct TChannel
	{
		CDelayLine Line;
		float32_t fDelay;	// samples, gliding towards fTarget
		float32_t fTarget;
		float32_t fLowPass;	// the low pass's state: the line's output
	};

private:
	float32_t m_fSampleRate;
	TChannel m_Channel[2];
	unsigned m_nSince;		// samples written since Clear, at most a line's size

	float m_fParameter[ParameterUnknown];

	// The coefficients the audio uses (from the parameters)
	float32_t m_fFeedback;
	float32_t m_fTone;		// one-pole low pass: y += k * (x - y)
	float32_t m_fCross;		// the ping-pong
	float32_t m_fLevel;
	float32_t m_fLevelApplied;	// ramps to m_fLevel over a block
	float32_t m_fGlide;		// the time's glide per sample
};

#endif
