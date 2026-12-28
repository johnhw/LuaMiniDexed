//
// effect_drive.h
//
// The overdrive on the whole mix: each TG's (overdrive.h), on each channel. An insert, early in
// the default route, so that the reverb, the EQ and the compressor come after it. Its gain is in
// dB; the level is made up again, so that it sounds about as loud driven as not. At 0 dB it is
// out of the path; a change of gain moves 2 dB a block at most, and it fades in and out.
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
#ifndef _effect_drive_h
#define _effect_drive_h

#include "effect_param.h"
#include "overdrive.h"

// X (id, name, least, most, default, step, unit, choices, flags, doc): effect_param.h
#define DRIVE_PARAMETERS(X)								\
	X (Gain, "gain", 0.0f, 60.0f, 0.0f, 1.0f, "dB", 0, FlagNone, "dB of gain into a warm saturation, the level made up again (as each TG's overdrive, on the whole mix); 0: off")

class CDrive final : public CInsert
{
public:
	// Each is clamped to its range
	enum TParameter { DRIVE_PARAMETERS (EFFECT_ENUM) ParameterUnknown };

	static const TEffectParameter Parameters[ParameterUnknown];

	CDrive (float fSampleRate);

	void SetParameter (unsigned nParam, float fValue) override;
	float GetParameter (unsigned nParam) const override;

	// At 0 dB, and faded out: Process need not be called
	bool IsOff (void) const override { return !m_Channel[0].active () && !m_Channel[1].active (); }
	bool IsSet (void) const override { return m_fParameter[ParameterGain] > 0.0f; }

	// From silence (it fades in again, if it is on)
	void Clear (void) override;

	// pL and pR in place (nFrames in each: whole blocks of 64, as the TGs render them; the rest
	// would be left as it is)
	void Process (float *pL, float *pR, unsigned nFrames) override;

private:
	float m_fParameter[ParameterUnknown];
	COverdrive m_Channel[2];		// left, right
};

#endif
