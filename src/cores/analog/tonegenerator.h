//
// tonegenerator.h (the core analog)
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
// A TG that sounds as analogue synths do, by way of the DX7: a note has two oscillators, of which the second can push the first's phase as one of
// the DX7's operators does another's, a ladder filter (voices.h), and a DX7 operator's envelope and scaling. What else moves it is the
// host's (notemod.h). All of it is made at twice the audio rate at least. src/cores/analog/README.md.
//
#ifndef _tonegenerator_h
#define _tonegenerator_h

#include "tgnotes.h"
#include "dx7notes.h"
#include "voices.h"

namespace analog
{

// The voice, in the order of VoiceParamName
enum TAnalogParam
{
	OscWave, OscWidth, OscCoarse, OscFine, OscTrack, OscLevel, OscStack, OscSpread, OscParams,	// (osc2's are after osc1's)
	ParamPush = 2 * OscParams, ParamSync, ParamRing, ParamNoise, ParamKeySync, ParamDrift,
	ParamCoarse, ParamFine, ParamLevel,
	ParamFilterType, ParamCutoff, ParamResonance, ParamDrive, ParamTrack, ParamFilterVelocity,
	ParamCount
};
enum TFilter { FilterOff, FilterLow12, FilterLow24, FilterBand, FilterHigh, Filters };

// (its envelopes, their scaling and LFO 1 are a DX7 operator's: dx7notes.h)
class CToneGenerator : public CTGNotes<CToneGenerator, 64, ParamCount, 32, true, true, CDX7Notes>
{
public:
	static const char *const VoiceParamName[ParamCount];
	static const unsigned MostStack = 7;

	// (made at twice the rate at least; and only one engine type)
	CToneGenerator (unsigned nMaxNotes, unsigned nSampleRate, unsigned nOversampling = 1,
			unsigned nTG = 0, unsigned nType = 0);

	unsigned Dump (char *pBuffer, unsigned nSize);

	// What the base calls, under the lock
	void OnVoiceParam (unsigned, float)	{}
	void RenderBlock (float *pOut, unsigned nStride, unsigned nFrames);
	void StartNote (unsigned i, bool bIdle);
	float GetLevel (unsigned i) const	{ return m_Analog[i].f[Gain] * (1.0f / NoteLevel); }

private:
	static constexpr float NoteLevel = 0.12f;	// an oscillator's peak at full velocity (0 dBFS is 1)
	// What a note keeps from one block to the next, a number each, so that four notes' are a vector each
	enum TState
	{
		Phase, Phases = Phase + 2 * MostStack,	// (osc 1's, then osc 2's)
		Hold = Phases, Pushed = Hold + 2, Mean, Stage, Ramped = Stage + 4,
		// ... and what goes to a new value over a block
		Width = Ramped, Level1 = Width + 2, Level2, Ring, Noise, Push, Coeff, Back, Solve, In, Out, Gain, States
	};
	struct TAnalog
	{
		float f[States];
		float To[States];		// (Ramped on: where it is at the block's end)
		float fStep[2];			// each oscillator's pitch, turns a sample
		float fVelocity, fDrift[2];
		bool bFresh;
	};
	struct TFour;

	float Random (void);			// -1 to 1
	void SetNote (unsigned i, unsigned nFrames, float fShared);
	void Sound (TFour &rFour, unsigned nFrames);

	TAnalog m_Analog[MaxVoices];
	uint32_t m_nRandom;
	U4 m_nNoise;
	float m_fSpread[2][MostStack];		// what each of a stack's pitch is times
};

}

#endif
