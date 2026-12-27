//
// effect_plate.h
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
// The plate reverb at any sample rate. Its delay lines and filters are in samples, for 44.1 or 48 kHz:
// at 96 kHz its tail was half as long and brighter. So at a higher rate it runs at a half or a quarter
// of it, between a half-band filter down and one up. At 44.1 and 48 kHz it is the plate alone.
//
#ifndef _effect_plate_h
#define _effect_plate_h

#include "effect_platervbstereo.h"
#include "halfband.h"

class CPlateReverb : public AudioEffectPlateReverb
{
public:
	CPlateReverb (float fSampleRate)
	:	AudioEffectPlateReverb (fSampleRate / (1 << Halvings (fSampleRate))),
		m_nHalvings (Halvings (fSampleRate))
	{
	}

	// How often the rate is halved, to be the nearest to 48 kHz
	static unsigned Halvings (float fSampleRate)
	{
		return fSampleRate > 135000.0f ? 2 : fSampleRate > 68000.0f ? 1 : 0;
	}

	// Writes the wet signal for the send's input; nFrames is a multiple of 4 (a chunk is of whole
	// blocks: config.lua, sound.chunk_size), at most MaxFrames
	static const unsigned MaxFrames = 4096;
	void Process (const float *pInL, const float *pInR, float *pOutL, float *pOutR, unsigned nFrames)
	{
		if (m_nHalvings == 0)
		{
			doReverb (pInL, pInR, pOutL, pOutR, nFrames);
			return;
		}
		const float *pIn[2] = { pInL, pInR };
		float *pOut[2] = { pOutL, pOutR };
		const unsigned nLow = nFrames >> m_nHalvings;
		for (unsigned c = 0; c < 2; c++)
		{
			m_Down[c][0].Process (pIn[c], m_Low[c], nFrames / 2);
			if (m_nHalvings == 2) m_Down[c][1].Process (m_Low[c], m_Low[c], nLow);
		}
		doReverb (m_Low[0], m_Low[1], m_Low[0], m_Low[1], nLow);
		for (unsigned c = 0; c < 2; c++)
		{
			const float *pLow = m_Low[c];
			if (m_nHalvings == 2)
			{
				m_Up[c][1].Up (pLow, m_Middle, nLow);
				pLow = m_Middle;
			}
			m_Up[c][0].Up (pLow, pOut[c], nFrames / 2);
		}
	}

	void Clear (void)
	{
		clear ();
		for (unsigned c = 0; c < 2; c++)
		{
			for (CHalfBand &r : m_Down[c]) r.Clear ();
			for (CHalfBand &r : m_Up[c]) r.Clear ();
		}
	}

private:
	const unsigned m_nHalvings;
	CHalfBand m_Down[2][2], m_Up[2][2];		// each channel's, the outer and the inner
	float m_Low[2][MaxFrames / 2];
	float m_Middle[MaxFrames / 2];
};

#endif
