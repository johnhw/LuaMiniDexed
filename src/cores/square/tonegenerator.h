//
// tonegenerator.h (the core square)
//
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
// A TG that plays a pulse wave with one envelope a note: the least that is a whole
// synth core (cores/README.md), and nothing of the DX7's. It is there to show that
// the seam holds, and to start another core from.
//
#ifndef _tonegenerator_h
#define _tonegenerator_h

#include "tgnotes.h"

// The voice: one set of numbers for all the TG's notes, in the order of VoiceParamName
enum TSquareParam { ParamAttack, ParamDecay, ParamSustain, ParamRelease, ParamWidth, ParamCount };

#ifndef SQUARE_VOICES
#define SQUARE_VOICES	64			// (the tests build it with 3, and 1)
#endif

class CToneGenerator : public CTGNotes<CToneGenerator, 64, ParamCount, SQUARE_VOICES>
{
public:
	static const char *const VoiceParamName[ParamCount];

	// (no oversampling: the edges are smoothed; and only one engine type)
	CToneGenerator (unsigned nMaxNotes, unsigned nSampleRate, unsigned nOversampling = 1,
			unsigned nTG = 0, unsigned nType = 0);

	// A chunk: whole, so nothing is left to finish
	bool Render (float *pBuffer, unsigned nFrames);
	unsigned Dump (char *pBuffer, unsigned nSize);

private:
	friend CTGBase<CToneGenerator, 64, ParamCount>;
	friend CTGNotes<CToneGenerator, 64, ParamCount, SQUARE_VOICES>;
	void OnVoiceParam (unsigned n, float fValue);
	void StartNote (unsigned i, bool bIdle);
	void ReleaseNote (unsigned i)		{ m_Pulse[i].bAttack = false; }
	void StopNote (unsigned i)		{ m_Pulse[i].fEnv = 0; }
	float GetLevel (unsigned i) const	{ return m_Pulse[i].fEnv * m_Pulse[i].fVelocity; }

	void RenderNote (unsigned i, float *pBuffer, unsigned nFrames, float fShared);
	void UpdateEnvelope (void);

	struct TPulse
	{
		bool bAttack;
		uint32_t nPhase;
		float fEnv, fVelocity;
		float fGainNow;			// the note's own, as last rendered
	};
	TPulse m_Pulse[MaxVoices];
	float m_Voice[ParamCount];
	float m_fAttack, m_fDecay, m_fSustain, m_fRelease;	// (steps and factors a frame)
	uint32_t m_nLFO = 0;
};

#endif
