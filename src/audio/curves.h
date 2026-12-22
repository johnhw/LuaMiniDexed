//
// curves.h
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
#ifndef _curves_h
#define _curves_h

#include <circle/spinlock.h>
#include <circle/types.h>

// Curves: a parameter follows a table of points (time in ms, value) in
// the audio loop, once per audio buffer (a few ms), with step, linear or
// cubic (Hermite, through the points) interpolation, once or looping.
// Gains are smoothed within the buffer by the mixer (and Dexed), so a
// curve on a level does not step. Lua starts and stops them (lua/
// curves.lua); the audio core runs them (Process). The values are in the
// target's own range (CSynthEngine::ApplyCurve):
//   a TG parameter (core/tgparam.h): its row's (cutoff 0..99, pitch bend
//   -8192..8191); master volume: 0..1; an effect parameter: its own
//   (CEffects); an operator's amount offset: -99..99.
class CCurves
{
public:
	static const unsigned MaxCurves = 64;	// (an idle one costs a test a buffer)
	static const unsigned MaxPoints = 64;

	enum TTarget
	{
		TargetNone,
		TargetTGParam,		// a TG parameter: nTG is parameter * 256 + TG
		TargetMasterVolume,	// global
		TargetFX,		// an effect parameter: nTG is effect * 256 + parameter
		TargetOp1Amount,	// per TG: the modulation of OP1's amount (a
		TargetOp2Amount,	// blend's), -99..99: CSynthEngine::SetOpAmountOffset
		TargetOp3Amount,
		TargetOp4Amount,
		TargetOp5Amount,
		TargetOp6Amount,
		TargetOp1Gain,		// per TG: OP1's level, -99..99 steps of 0.75 dB
		TargetOp2Gain,		// (CSynthEngine::SetOpGain)
		TargetOp3Gain,
		TargetOp4Gain,
		TargetOp5Gain,
		TargetOp6Gain,
		TargetUnknown
	};

	enum TInterp
	{
		InterpStep,
		InterpLinear,
		InterpCubic,
		InterpUnknown
	};

	enum TState
	{
		StateNone,		// never started, or stopped
		StateRunning,
		StateEnded		// a curve that does not loop, at its last value
	};

	// Sets a target to a value (from Process, on the audio core)
	typedef void TApplyHandler (unsigned nTarget, unsigned nTG, float fValue, void *pParam);

	CCurves (TApplyHandler *pHandler, void *pParam);

	// Starts curve nSlot, replacing the one there. nPoints 1..MaxPoints, the
	// times in ms from 0, ascending. A looping curve lasts until the last
	// point's time and starts again (make its last value its first for no
	// jump). Returns false if an argument is wrong.
	bool Start (unsigned nSlot, unsigned nTarget, unsigned nTG, unsigned nInterp,
		    bool bLoop, unsigned nPoints, const float *pTimes, const float *pValues);

	// Stops curve nSlot; its target keeps the last value. Returns its
	// target and TG (to restore them) if it was running or ended.
	bool Stop (unsigned nSlot, unsigned *pTarget, unsigned *pTG);

	TState GetState (unsigned nSlot, float *pValue, float *pTime);

	// Runs every curve for one audio buffer of nFrames at nSampleRate
	void Process (unsigned nFrames, unsigned nSampleRate);

	// The value of a table of points at time fTime (ms)
	static float Evaluate (unsigned nInterp, bool bLoop, unsigned nPoints,
			       const float *pTimes, const float *pValues, float fTime);

private:
	struct TCurve
	{
		TState State;
		unsigned nTarget;
		unsigned nTG;
		unsigned nInterp;
		bool bLoop;
		unsigned nPoints;
		float Times[MaxPoints];
		float Values[MaxPoints];
		double fTime;		// ms since the start (a float's steps, added
				// up, ran slow or fast after an hour, and
				// stopped after 9 hours: 64 frames a buffer)
		float fValue;		// the value applied last
	};

	TApplyHandler *m_pHandler;
	void *m_pParam;

	TCurve m_Curves[MaxCurves];

	CSpinLock m_SpinLock;		// the audio core against Lua
};

#endif
