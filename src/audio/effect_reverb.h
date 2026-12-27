//
// effect_reverb.h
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
// The reverb of the route: the plate or Dattorro's, one at a time, with the settings that both take, and the level.
// (Dattorro's own are an effect of their own in core/effects.h, which owns it.)
//
#ifndef _effect_reverb_h
#define _effect_reverb_h

#include "effect_param.h"
#include "effect_plate.h"
#include "effect_dattorro.h"
#include "ramp.h"

// X (id, name, least, most, default, step, unit, choices, flags, doc): effect_param.h
#define REVERB_PARAMETERS(X)								\
	X (Type, "type", 0.0f, 1.0f, 0.0f, 1.0f, "", "plate,dattorro", FlagNone, "plate, or dattorro (Jon Dattorro's, from his 1997 paper)") \
	X (Size, "size", 0.0f, 1.0f, 0.7f, 0.01f, "", 0, FlagNone, "each of the reverb's settings (both types take them)") \
	X (HighDamp, "high_damp", 0.0f, 1.0f, 0.5f, 0.01f, "", 0, FlagNone, "the loss of highs in the tail") \
	X (LowDamp, "low_damp", 0.0f, 1.0f, 0.5f, 0.01f, "", 0, FlagNone, "the loss of lows in the tail: the plate only") \
	X (LowPass, "low_pass", 0.0f, 1.0f, 0.3f, 0.01f, "", 0, FlagNone, "darkens the reverb: the plate's output filter, Dattorro's input bandwidth (lower is darker)") \
	X (Diffusion, "diffusion", 0.0f, 1.0f, 0.65f, 0.01f, "", 0, FlagNone, "lower makes the tail more echoey (the plate's best: 0.65)") \
	X (Level, "level", 0.0f, 4.0f, 1.0f, 0.01f, "", 0, FlagNone, "the tail's level (0: off)")

class CReverb final : public CReturn
{
public:
	enum TParameter { REVERB_PARAMETERS (EFFECT_ENUM) ParameterUnknown };

	static const TEffectParameter Parameters[ParameterUnknown];	// (core/effects.cpp)

	CReverb (float fSampleRate, CDattorroReverb *pDattorro)
	:	m_Plate (fSampleRate),
		m_pDattorro (pDattorro)
	{
	}

	// (what the plate or Dattorro's lacks, it does not take)
	void SetParameter (unsigned nParam, float fValue) override
	{
		m_fParameter[nParam] = fValue;
		switch (nParam)
		{
		case ParameterType:		// (ClearSome takes it, once the other has faded)
			break;
		case ParameterSize:
			m_Plate.size (fValue);
			m_pDattorro->SetSize (fValue);
			break;
		case ParameterHighDamp:
			m_Plate.hidamp (fValue);
			m_pDattorro->SetHighDamp (fValue);
			break;
		case ParameterLowDamp:
			m_Plate.lodamp (fValue);
			break;
		case ParameterLowPass:
			m_Plate.lowpass (fValue);
			m_pDattorro->SetLowPass (fValue);
			break;
		case ParameterDiffusion:
			m_Plate.diffusion (fValue);
			m_pDattorro->SetDiffusion (fValue);
			break;
		case ParameterLevel:
			m_Plate.level (fValue);
			break;
		}
	}

	float GetParameter (unsigned nParam) const override
	{
		return nParam == ParameterLevel ? m_Plate.get_level () : m_fParameter[nParam];
	}

	bool IsOff (void) const override	{ return m_Plate.get_level () == 0.0f && m_fLevelApplied == 0.0f; }
	bool IsChanging (void) const override	{ return (unsigned) m_fParameter[ParameterType] != m_nType; }

	void Clear (void) override		{ while (!ClearSome ()) {} }
	bool ClearSome (void) override		// (Dattorro's lines take several chunks)
	{
		m_nType = (unsigned) m_fParameter[ParameterType];
		m_fLevelApplied = 0.0f;
		if (m_bUsed[m_nType])
		{
			if (m_nType == 1)
			{
				m_bUsed[1] = !m_pDattorro->ClearSome ();
			}
			else
			{
				m_Plate.Clear ();
				m_bUsed[0] = false;
			}
		}
		return !m_bUsed[m_nType];
	}

	void Process (const float *pInL, const float *pInR, float *pOutL, float *pOutR, unsigned nFrames) override
	{
		m_bUsed[m_nType] = true;
		if (m_nType == 1)
		{
			m_pDattorro->Process (pInL, pInR, pOutL, pOutR, nFrames);
		}
		else
		{
			m_Plate.Process (pInL, pInR, pOutL, pOutR, nFrames);
		}
	}

	// (a change ramps over the buffer)
	void ApplyLevel (float *pOutL, float *pOutR, unsigned nFrames) override
	{
		const float fLevel = m_Plate.get_level ();
		ScaleRamp (pOutL, nFrames, m_fLevelApplied, fLevel);
		ScaleRamp (pOutR, nFrames, m_fLevelApplied, fLevel);
		m_fLevelApplied = fLevel;
	}

	void GetPlateState (float State[10])	{ m_Plate.get_state (State); }		// (the engine's dump)

private:
	CPlateReverb m_Plate;
	CDattorroReverb *m_pDattorro;
	unsigned m_nType = 0;			// that plays (the one set: m_fParameter's)
	bool m_bUsed[2] = { true, false };	// since it was cleared (the plate does not start so)
	float m_fParameter[ParameterUnknown] = {};
	float m_fLevelApplied = 0.0f;		// the ramp's start in the next buffer
};

#endif
