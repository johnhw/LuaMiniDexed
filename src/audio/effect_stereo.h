//
// effect_stereo.h
//
// The stereo field of the mix: its width and its position.
//
//   width     0..2: the side signal's gain, the mix as mid (L+R)/2 and
//             side (L-R)/2: 0 mono, 1 as it is, 2 twice as wide. A centred
//             sound keeps its level as the field narrows.
//   position  -1..1: the field moved left or right. Moving right, the left
//             channel crosses into the right at constant power (at 1 it is
//             all in the right, nothing lost); moving left, the other way.
//
// Both make one 2x2 matrix, which a change ramps to across a buffer (no
// zipper noise: a curve or an LFO may move either). At width 1, position 0
// the matrix is the identity and the effect is out of the path.
//
// Per frame: four multiplies (and, while a change ramps, four adds).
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
#ifndef _effect_stereo_h
#define _effect_stereo_h

#include <arm_math.h>
#include "effect_param.h"

class CStereo
{
public:
	// Each is clamped to its range
	enum TParameter
	{
		ParameterWidth,		// 0..2 (1: as it is)
		ParameterPosition,	// -1..1 (0: as it is; -1 all left, 1 all right)
		ParameterUnknown
	};

	// Each parameter's name, range, default, step and unit (effect_param.h)
	static const TEffectParameter Parameters[ParameterUnknown];

	CStereo (void);

	void SetParameter (TParameter Parameter, float fValue);
	float GetParameter (TParameter Parameter) const;

	// The field is as it is, and no change is ramping: Process need not
	// be called
	bool IsOff (void) const { return m_bIdentity && m_bSettled; }

	// The matrix in use jumps to the settings' (nothing to ramp from)
	void Clear (void);

	// pL and pR in place (nFrames in each)
	void Process (float32_t *pL, float32_t *pR, unsigned nFrames);

	// The matrix: out left = a * L + b * R, out right = c * L + d * R (tests)
	void GetMatrix (float *pA, float *pB, float *pC, float *pD) const;

private:
	void Update (void);

private:
	float m_fParameter[ParameterUnknown];
	float m_Target[4];		// a, b, c, d: the settings'
	float m_Applied[4];		// those in use at the end of the last buffer
	bool m_bIdentity;		// the target is the identity
	bool m_bSettled;		// applied is the target
};

#endif
