//
// effect_chorus.h
//
// A three-voice chorus, stereo in and out. Each tap's delay is swept by the
// same LFO, a third of a cycle apart (as the string ensembles' choruses
// do), and the taps are spread left, centre and right. Each channel has its
// own delay line: the left one is read at the left tap and the centre's,
// the right one at the right tap and the centre's, so a sound panned to one
// side keeps its chorus on that side. A centred sound comes out as from one
// line read at all three taps. An insert: it adds the wet signal to the
// buffers it is given, at its level.
//
// Cheap: per sample, two writes, four interpolated reads and the LFO (four
// multiplies for the three phases).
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
#ifndef _effect_chorus_h
#define _effect_chorus_h

#include "effect_param.h"
#include "delayline.h"
#include "ramp.h"

// X (id, name, least, most, default, step, unit, choices, flags, doc): effect_param.h
#define CHORUS_PARAMETERS(X)								\
	X (Rate, "rate", 0.05f, 5.0f, 0.6f, 1.06f, "Hz", 0, FlagLog, "Hz, the sweep") \
	X (Depth, "depth", 0.0f, 10.0f, 2.0f, 0.1f, "ms", 0, FlagNone, "ms, each voice's sweep either side of the delay") \
	X (Delay, "delay", 5.0f, 30.0f, 12.0f, 0.5f, "ms", 0, FlagNone, "ms, the voices' centre") \
	X (Level, "level", 0.0f, 2.0f, 0.0f, 0.01f, "", 0, FlagNone, "the voices' level (0: off; 1: as loud as the dry)")

class CChorus final : public CInsert
{
public:
	// Each is clamped to its range
	enum TParameter { CHORUS_PARAMETERS (EFFECT_ENUM) ParameterUnknown };

	static const TEffectParameter Parameters[ParameterUnknown];

	CChorus (float fSampleRate);
	~CChorus (void);

	void SetParameter (unsigned nParam, float fValue) override;
	float GetParameter (unsigned nParam) const override;

	// Off: the level is 0 and has ramped there; Process need not be called.
	// Turned on again, it starts from silence.
	bool IsOff (void) const override
	{
		return m_fLevel == 0.0f && m_fLevelApplied == 0.0f;
	}
	bool IsSet (void) const override { return m_fParameter[ParameterLevel] > 0.0f; }

	void Clear (void) override;

	// Adds the wet signal to pL and pR (nFrames in each)
	void Process (float *pL, float *pR, unsigned nFrames) override;

private:
	void ApplyDelay (void);

private:
	float m_fSampleRate;
	CDelayLine m_Line[2];		// left, right

	float m_fParameter[ParameterUnknown];

	// The values the audio uses (from the parameters)
	float m_fDelay, m_fDelayTo;		// samples: now, and where it glides to
	float m_fExcursion, m_fExcursionTo;
	float m_fLFOStep;		// 2 sin (pi f / fs)
	float m_fLevel;
	float m_fLevelApplied;	// ramps to m_fLevel over a block
	CFadeIn m_Fresh;	// cleared: the lines' input comes in

	// The LFO, in quadrature
	float m_fSin;
	float m_fCos;
};

#endif
