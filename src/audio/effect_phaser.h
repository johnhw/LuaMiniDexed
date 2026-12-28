//
// effect_phaser.h
//
// A phaser or a flanger, stereo in and out, on each channel by itself. Both sweep a set of
// notches up and down by an LFO; the right channel's LFO is ahead of the left's by the spread,
// so that the notches move across the field.
//
//   phaser    first-order allpass stages (2 to 12), swept exponentially, up to three octaves
//             either side of freq: the notches are spread out, as an analogue phaser's are
//   flanger   a short delay, swept from (1 - depth) to (1 + depth) times its delay: the notches
//             are evenly spaced, a comb, as a tape flanger's are (read with a cubic, so that its
//             highs do not come and go with the sweep)
//
// Feedback, from its output to its input, deepens the notches and makes the peaks between them
// ring; negative turns the comb over (a flanger's "hollow" sound). The wet signal is scaled so
// that the peaks are not much louder than the dry. Mix 0.5 is the classic sound (dry and wet
// alike: the notches cancel all); 1 is the wet alone (a vibrato, from the sweep's pitch).
//
// The LFO and the sweep are worked out every Step frames and moved in a line between; a change
// of a parameter glides. A change of type fades it out, clears it and fades it in (IsChanging,
// as the reverb's does). Mix 0 (the default) is off.
//
// Cheap: per frame and channel, a phaser's stage is two multiplies; a flanger's read four.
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
#ifndef _effect_phaser_h
#define _effect_phaser_h

#include "effect_param.h"
#include "delayline.h"

// X (id, name, least, most, default, step, unit, choices, flags, doc): effect_param.h
#define PHASER_PARAMETERS(X)								\
	X (Type, "type", 0.0f, 1.0f, 0.0f, 1.0f, "", "phaser,flanger", FlagNone, "phaser: allpass stages, notches spread out; flanger: a short delay, a comb of evenly spaced notches") \
	X (Rate, "rate", 0.02f, 10.0f, 0.3f, 1.06f, "Hz", 0, FlagLog, "Hz, the sweep") \
	X (Depth, "depth", 0.0f, 1.0f, 0.7f, 0.05f, "", 0, FlagNone, "how far it sweeps: the phaser's notches up to three octaves either side of freq, the flanger's delay from 0 to twice delay") \
	X (Freq, "freq", 100.0f, 4000.0f, 600.0f, 1.06f, "Hz", 0, FlagLog, "Hz, the phaser's sweep's middle") \
	X (Delay, "delay", 0.5f, 10.0f, 2.5f, 0.1f, "ms", 0, FlagNone, "ms, the flanger's sweep's middle") \
	X (Stages, "stages", 2.0f, 12.0f, 6.0f, 2.0f, "", 0, FlagNone, "the phaser's allpass stages, an even number (half as many notches): 4 is gentle, 12 deep") \
	X (Feedback, "feedback", -0.9f, 0.9f, 0.5f, 0.05f, "", 0, FlagNone, "fed back from the output to the input: deeper notches and ringing peaks; negative turns them over") \
	X (Spread, "spread", 0.0f, 180.0f, 90.0f, 5.0f, "", 0, FlagNone, "degrees the right channel's sweep is ahead of the left's (0: both alike)") \
	X (Mix, "mix", 0.0f, 1.0f, 0.0f, 0.05f, "", 0, FlagNone, "how much of it is heard: 0 off, 0.5 the deepest notches, 1 the wet alone (a vibrato)")

class CPhaser final : public CInsert
{
public:
	// Each is clamped to its range
	enum TParameter { PHASER_PARAMETERS (EFFECT_ENUM) ParameterUnknown };
	enum TType { TypePhaser, TypeFlanger };

	static const TEffectParameter Parameters[ParameterUnknown];

	CPhaser (float fSampleRate);
	~CPhaser (void);

	void SetParameter (unsigned nParam, float fValue) override;
	float GetParameter (unsigned nParam) const override;

	// Off: the mix is 0 and has ramped there; Process need not be called. Turned on again, it
	// starts from silence
	bool IsOff (void) const override { return m_fMix == 0.0f && m_fMixApplied == 0.0f; }
	bool IsSet (void) const override { return m_fParameter[ParameterMix] > 0.0f; }
	// Another type was set: the route fades it out, then Clear takes it
	bool IsChanging (void) const override { return m_nType != m_nWantType; }

	// From silence, with the type set and the glides at their ends
	void Clear (void) override;

	// pL and pR in place (nFrames in each)
	void Process (float *pL, float *pR, unsigned nFrames) override;

private:
	static const unsigned Step = 16;	// frames between the LFO's points
	static const unsigned MaxStages = 12;
	static const unsigned FreshFrames = 256;	// cleared: the input comes in over these (the
						// flanger's delay would bring it at once)

	void Targets (float *pFreq, float *pDelay, float *pDepth) const;
	void Phaser (unsigned nChannel, float *pBuffer, unsigned nFrames, float fCoef, float fMix, float fMixStep);
	void Flanger (unsigned nChannel, float *pBuffer, unsigned nFrames, float fDelay, float fMix, float fMixStep);
	float Fresh (unsigned nFrame) const;

private:
	float m_fSampleRate;
	float m_fParameter[ParameterUnknown];
	unsigned m_nType;		// the type in use
	unsigned m_nWantType;		// and the one set
	unsigned m_nStages;
	float m_fMix;
	float m_fMixApplied;		// ramps to m_fMix over a block

	// The audio's: the sweep's middle and depth, gliding to the settings'
	float m_fFreq, m_fDelay, m_fDepth;	// Hz, samples, 0..1
	float m_fGlide;			// the share of the way a Step goes
	float m_fPhase;			// the LFO's, 0..1 (the left's)
	unsigned m_nFresh;		// frames since it was cleared, up to FreshFrames

	// Each channel's
	float m_fCoef[2];		// the allpass's at the last point
	float m_fAt[2];			// the flanger's delay at the last point, samples
	float m_fState[2][MaxStages];	// the allpass stages'
	float m_fLast[2];		// the last output, fed back
	CDelayLine m_Line[2];
};

#endif
