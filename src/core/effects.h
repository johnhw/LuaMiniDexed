//
// effects.h
//
// The effects and their route. Each effect describes its parameters
// (effect_param.h); here they are set by number, in one table per effect
// that leaves out those another sets (FlagHidden) and adds "enabled" to
// each effect in the route. lua/fx.lua names them, and builds the
// settings, performances, menus, MIDI learn and curves on that.
//
// The route is a list of steps, each an effect from one bus to another:
//   main     the TGs' mix (by their volume and pan)
//   reverb   each TG by its reverb send
//   delay    each TG by its delay send
// An effect that changes its input (the chorus, the EQ) is an insert: from
// a bus to the same bus. One that makes a wet signal (the delay, the
// reverb) adds it to its "to" bus, at its level; the delay also adds it to
// the reverb bus, at its reverb_send. The default is lua/fx.lua's DefaultRoute (fromlua.h's
// DEFAULT_ROUTE is made from it): the inserts that colour the sound first, the delay and the
// reverb, then those on the whole mix. (An insert on main hears the main bus alone: the reverb and
// the delay are fed by the TGs' sends, and add their sound when their step comes.)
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
#ifndef _effects_h
#define _effects_h

#include <math.h>
#ifndef M_PI				// effect_mixer.hpp needs it
#define M_PI 3.14159265358979323846
#endif
#include <circle/spinlock.h>
#include "config.h"
#include "common.h"
#include "effect_param.h"
#include "mailbox.h"
#include "effect_mixer.hpp"
#include "effect_reverb.h"
#include "effect_delay.h"
#include "effect_chorus.h"
#include "effect_eq.h"
#include "effect_stereo.h"
#include "effect_compressor.h"
#include "effect_drive.h"
#include "effect_phaser.h"

class CEffects
{
public:
	enum TEffect
	{
		EffectReverb,		// the plate or Dattorro's: the type, and what both take
		EffectDattorro,		// Dattorro's own (reverb.dattorro); not in the route
		EffectDelay,
		EffectChorus,
		EffectEQ,
		EffectStereo,
		EffectCompressor,
		EffectDrive,		// (new ones last: the others keep their numbers)
		EffectPhaser,
		EffectUnknown
	};

	enum TBus
	{
		BusMain,
		BusReverb,
		BusDelay,
		BusUnknown
	};

	struct TStep
	{
		uint8_t nEffect;	// TEffect
		uint8_t nFrom;		// TBus
		uint8_t nTo;
	};
	static const unsigned MaxSteps = EffectUnknown;	// (each effect once at most)
	static const unsigned MaxParameters = 16;

	CEffects (float fSampleRate, unsigned nChunkFrames);
	~CEffects (void);

	// The effects' names, and the settings section each is in ("reverb.dattorro")
	static const char *GetName (unsigned nEffect);
	static const char *GetSection (unsigned nEffect);
	// In the route (not Dattorro's, which goes with the reverb); an insert, which changes a bus in
	// place: its step is from a bus to the same bus
	static bool IsRouted (unsigned nEffect);
	static bool IsInsert (unsigned nEffect);
	static const char *GetBusName (unsigned nBus);

	// The parameters by number, 0 .. GetParameterCount () - 1
	unsigned GetParameterCount (unsigned nEffect) const;
	const TEffectParameter *GetParameterInfo (unsigned nEffect, unsigned nParam) const;

	// Concurrency: Lua (core 0) sets parameters, the route and clears; the
	// audio core runs the effects. A change goes into a mailbox under the
	// spin lock (a copy), and BeginSends takes the mailbox's changes at its
	// start and applies them itself: the lock is never held for DSP or for
	// clearing buffers. The effect objects are the audio core's alone. The
	// send gains and pans (SetSend, SetPan) are not: single words the send
	// mixers ramp to, written directly (from core 0, and a curve's from the
	// audio core) and not through the mailbox.

	// The setting: clamped (and whole, for choices), kept, and applied from
	// the next buffer
	void SetParameter (unsigned nEffect, unsigned nParam, float fValue);
	// The tempo that what is in time with it follows (the delay). It comes from Lua, steady
	// (tempo.lua): each change bends the echoes
	void SetTempo (float fBPM);
	float GetParameter (unsigned nEffect, unsigned nParam) const;
	// A value applied, not kept (curves, on the audio core); RestoreParameter
	// applies the setting again; GetApplied: the value in use, or the one
	// waiting to be (NAN: unknown)
	void ApplyParameter (unsigned nEffect, unsigned nParam, float fValue);
	void RestoreParameter (unsigned nEffect, unsigned nParam);
	float GetApplied (unsigned nEffect, unsigned nParam) const;

	// The route: false if a step is wrong (then nothing changes); GetRoute:
	// the route set last
	bool SetRoute (const TStep *pSteps, unsigned nSteps);
	unsigned GetRoute (TStep *pSteps, unsigned nMax) const;
	void SetDefaultRoute (void);

	// Each TG's sends (BusReverb, BusDelay: 0..1, the gain its square: 0.5
	// is -12 dB) and pan (0..1, the sends follow the TG's pan)
	void SetSend (unsigned nBus, unsigned nTG, float fGain);
	void SetPan (unsigned nTG, float fPan);
	float GetSendMultiplier (unsigned nBus, unsigned nTG) const;	// tests, curves
	float GetSendPanorama (unsigned nBus, unsigned nTG, unsigned nSide) const;	// tests

	// The effects on the TGs' mix, in three (CSynthEngine's mixing as each
	// TG is ready): the changes taken and the send buses cleared, each
	// TG's sends in TG order, then the effects by their route on the mix
	// (pMainL, pMainR, in place)
	void BeginSends (unsigned nFrames);
	void AddSends (unsigned nTG, float *pLeft, float *pRight);	// (a mono TG: the same)
	void ProcessSteps (float *pMainL, float *pMainR, unsigned nFrames);

	// Silences the reverb's and the delay's tails, from the next buffer: they fade over it, and
	// hear nothing for RestTime, in which notes that were stopped just before end. bInserts: the
	// state of the others too, which a sound that goes on would show (its compressor's gain)
	void Clear (bool bInserts);
	static constexpr float RestTime = 0.015f;	// s (the longest a stopped note takes: the sampler's 10 ms)

	// The effects' state for the engine dump (tests): " reverb ..." and
	// each effect that is on
	unsigned Dump (char *pBuffer, unsigned nSize);

private:
	struct TParam
	{
		const TEffectParameter *pInfo;
		unsigned nIndex;		// in the effect's own table; Enabled: "enabled"
	};
	static const unsigned Enabled = ~0U;

	void Apply (unsigned nEffect, const TParam &Param, float fValue);
	void Post (unsigned nEffect, unsigned nParam, float fValue);
	void TakeChanges (void);		// the audio core: the mailbox's changes applied
	void ApplyRoute (const TStep *pSteps, unsigned nSteps);
	bool Prepare (unsigned nEffect);
	float Clamp (const TEffectParameter *pInfo, float fValue) const;

private:
	CEffect *m_pEffect[EffectUnknown];
	CReverb *m_pReverb;		// two of them once more, as what they are
	CFeedbackDelay *m_pDelay;
	AudioStereoMixer<CConfig::AllToneGenerators> *m_pSend[BusUnknown];	// [BusMain]: 0

	TParam m_Param[EffectUnknown][MaxParameters];	// (constant after the constructor)
	unsigned m_nParams[EffectUnknown];

	// Lua's (core 0) only
	float m_fSetting[EffectUnknown][MaxParameters];
	TStep m_SetRoute[MaxSteps];
	unsigned m_nSetSteps;

	// The mailbox
	// SHARED: core 0 puts, and core 1 for a curve, core 1 takes; guard: lock m_SpinLock
	mutable CSpinLock m_SpinLock;	// (GetApplied, const, takes it too)
	static const unsigned Tempo = EffectUnknown * MaxParameters;	// (the rest: effect * MaxParameters + parameter)
	CMailbox<Tempo + 1> m_Pending;
	TStep m_PendingRoute[MaxSteps];
	unsigned m_nPendingSteps;
	bool m_bRoutePending;
	bool m_bClearPending;
	bool m_bClearAllPending;
public:
	// Effects cleared as a NaN or inf reached them (ProcessSteps)
	unsigned GetNotFinite (void) const { return m_nNotFinite; }
private:
	// SHARED: core 1 counts, core 0 reads; guard: atomic
	volatile unsigned m_nNotFinite;

	// The audio core's (Process, TakeChanges; the constructor before it runs)
	// SHARED: core 1's; core 0 asks for one (GetApplied, Dump), at worst a chunk old; guard: atomic
	float m_fSampleRate;
	bool m_bEnabled[EffectUnknown];
	TStep m_Route[MaxSteps];
	unsigned m_nSteps;
	float m_fIn[EffectUnknown];	// how much of it is in the sound as the last chunk ended: 0 or 1
	float m_fTo[EffectUnknown];	// and as this one does (Prepare)
	bool m_bStale[EffectUnknown];	// what it holds is from before: it is cleared before it is heard
	unsigned m_nRest;		// frames until it may be (Clear)
	float m_Wet[2][CConfig::MaxChunkSize];	// a reverb's or delay's output
	float m_Before[2][CConfig::MaxChunkSize];	// an effect's input, as it comes or goes
	// BeginSends' for this chunk: the effects that run, the buses needed
	bool m_bActiveNow[EffectUnknown];
	bool m_bNeedNow[BusUnknown];
	float *m_pBus[BusUnknown][2];
};

#endif
