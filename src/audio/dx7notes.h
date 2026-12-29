//
// dx7notes.h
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
// (After Synth_Dexed's env.cpp, pitchenv.cpp, lfo.cpp and dx7note.cpp, Copyright 2012 Google Inc. and 2017 Pascal
// Gauthier, under the Apache License 2.0: dx7tables.h)
//
#ifndef _dx7notes_h
#define _dx7notes_h

#include "dx7tables.h"
#include "notemod.h"

// What shapes and moves each note as a DX7's operator is, for a core that has it in place of what notemod.h has (CTGNotes'
// last argument; envelopes = "dx7" in its description):
//
//	env		the amplitude: four rates and four levels, in dB; the output level; the level by the key (a breakpoint, two depths, two
//			curves), the rates by the key, the level by the velocity; how far LFO 1 moves it
//	pitch_eg	the pitch envelope, with the DX7II's ranges
//	lfo1		the DX7's LFO, one for all of the TG's notes: to the pitch, to the amplitude, and a source of the routes
//	eg1, eg2	sources of the routes, of the same four rates and levels: in a straight line, 0 to 1
//	lfo2, route	as notemod.h has them
//
// The envelopes and the LFO go as the DX7's go here (the core dexed), to the bit: the host test dx7notes compares them. The
// core takes a note's level from CTGNotes' EnvelopeLevel, its pitch with Vibrato's added, and ends it when IsNoteOver says so:
// a last level above 0 sounds on, as on the DX7.
class CDX7Notes : public CNoteMod
{
	enum
	{
		// (an envelope: its four rates, then its four levels)
		ParamEnv = 0, ParamOutputLevel = 8, ParamBreakpoint, ParamLeftDepth, ParamRightDepth, ParamLeftCurve, ParamRightCurve,
		ParamRateScaling, ParamAmpModSens, ParamVelocitySens,
		ParamPitchEG, ParamPitchRange = ParamPitchEG + 8,
		ParamEG,
		ParamWave = ParamEG + 8 * EGs, ParamSpeed, ParamDelay, ParamSync, ParamPitchDepth, ParamAmpDepth, ParamPitchModSens,
		ParamLFO2, ParamLFO2Sync = ParamLFO2 + 4,
		ParamRoutes,
	};

public:
	static const unsigned Params = ParamRoutes + 4 * Routes;

	static const char *Name (unsigned n)
	{
		static const char *const pName[ParamRoutes] =
		{
			"env.rate1", "env.rate2", "env.rate3", "env.rate4", "env.level1", "env.level2", "env.level3", "env.level4",
			"env.output_level", "env.breakpoint", "env.left_depth", "env.right_depth", "env.left_curve", "env.right_curve",
			"env.rate_scaling", "env.amp_mod_sens", "env.velocity_sens",
			"pitch_eg.rate1", "pitch_eg.rate2", "pitch_eg.rate3", "pitch_eg.rate4",
			"pitch_eg.level1", "pitch_eg.level2", "pitch_eg.level3", "pitch_eg.level4", "pitch_eg.range",
			"eg1.rate1", "eg1.rate2", "eg1.rate3", "eg1.rate4", "eg1.level1", "eg1.level2", "eg1.level3", "eg1.level4",
			"eg2.rate1", "eg2.rate2", "eg2.rate3", "eg2.rate4", "eg2.level1", "eg2.level2", "eg2.level3", "eg2.level4",
			"lfo1.wave", "lfo1.speed", "lfo1.delay", "lfo1.sync", "lfo1.pitch_depth", "lfo1.amp_depth", "lfo1.pitch_mod_sens",
			"lfo2.shape", "lfo2.rate", "lfo2.fade", "lfo2.start", "lfo2.sync",
		};
		return n < ParamRoutes ? pName[n] : CNoteMod::Name (n - ParamRoutes + BaseRoutes);
	}

	// An envelope of four rates and levels. The level is 2^24 a doubling (6 dB), 15 of them at level 99; the pitch's, 2^24 an octave
	struct TStages { uint8_t Rate[4], Level[4]; };
	struct TEG
	{
		int32_t nLevel = 0, nTarget = 0, nStep = 0;
		int32_t nHold = 0;		// frames yet at a level that was there already
		uint8_t nStage = 4;		// 0 to 2, held at 2's end (3); 3 again as it is let go, 4: done
		uint8_t uchHeld = 0;		// level 3 as it was reached
		bool bRising = false, bDown = false;
	};
	struct TNote : CNoteMod::TNote
	{
		TEG Amp, Pitch, Own[EGs];
		uint8_t uchKey = 0, uchVelocity = 0;
		int32_t nOutLevel = 0;		// what level 99 is for its key and velocity (99 * 32, a DX7's most: 1/256 of a doubling)
		int nRates = 0;			// what the key adds to its rates
		uint32_t nEdit = 0;		// the voice's, as it was last seen
	};

	CDX7Notes (unsigned nTargets, unsigned nBlockFrames, unsigned nSampleRate)
	:	CNoteMod (nTargets, nBlockFrames, nSampleRate),
		m_nFrames (nBlockFrames),
		m_nRate ((uint32_t) (44100.0 / nSampleRate * (1 << 24))),
		m_nPitchUnit ((int32_t) (nBlockFrames * (1 << 24) / (21.3 * nSampleRate) + 0.5)),
		m_nLFOUnit ((uint32_t) (nBlockFrames * 25190424.0 / nSampleRate + 0.5))
	{
		float f[Params];
		Init (f);
		for (unsigned n = 0; n < Params; n++) Set (n, f[n]);
	}
	// A plain voice's, until it is given one
	static void Init (float *p)
	{
		for (unsigned n = 0; n < Params; n++) p[n] = 0;
		for (unsigned n = 0; n < 4; n++) p[ParamEnv + n] = p[ParamPitchEG + n] = 99, p[ParamPitchEG + 4 + n] = 50;
		for (unsigned n = 0; n < 3; n++) p[ParamEnv + 4 + n] = 99;
		p[ParamOutputLevel] = 99;
	}

	void Set (unsigned n, float f)
	{
		if (n < ParamWave) m_nEdit++;
		const uint8_t uch = (uint8_t) Whole (f, 99);
		if (n < ParamOutputLevel) SetStage (m_Env, n, uch);
		else if (n < ParamPitchEG) m_uchScale[n - ParamOutputLevel] = n == ParamLeftCurve || n == ParamRightCurve || n == ParamAmpModSens ? Whole (f, 3)
										: n >= ParamRateScaling ? Whole (f, 7) : uch;
		else if (n < ParamPitchRange) SetStage (m_PitchEG, n - ParamPitchEG, uch);
		else if (n == ParamPitchRange)
		{
			static const float Octaves[] = { 8, 2, 1, 0.5f };	// (all the way)
			m_fPitchEG = Octaves[Whole (f, 3)] * (12.0f / 8.0f / (1 << 24));
		}
		else if (n < ParamWave) SetStage (m_EG[(n - ParamEG) / 8], (n - ParamEG) % 8, uch);
		else if (n == ParamWave) m_nWave = Whole (f, WaveHold);
		else if (n == ParamSpeed) m_nLFOStep = m_nLFOUnit * SpeedOf (uch);
		else if (n == ParamDelay) SetDelay (uch);
		else if (n == ParamSync) m_bLFOSync = f >= 0.5f;
		else if (n == ParamPitchDepth) m_fPitchDepth = (uch * 165 >> 6) * (1.0f / 256.0f);
		else if (n == ParamAmpDepth) m_fAmpDepth = (uch * 165 >> 6) * (1.0f / 256.0f);
		else if (n == ParamPitchModSens) m_fPitchSens = pitchmodsenstab[Whole (f, 7)] * (12.0f / 256.0f);
		else if (n < ParamLFO2Sync) CNoteMod::Set (BaseLFO2 + n - ParamLFO2, f);
		else if (n == ParamLFO2Sync) CNoteMod::Set (BaseLFO2Sync, f);
		else CNoteMod::Set (n - ParamRoutes + BaseRoutes, f);
	}

	void Step (void)
	{
		CNoteMod::Step ();
		StepLFO ();
	}
	void Start (TNote &rN, bool bIdle, uint8_t uchKey, uint8_t uchVelocity)
	{
		CNoteMod::Start (rN, bIdle);
		rN.uchKey = uchKey;
		rN.uchVelocity = uchVelocity;
		rN.nEdit = m_nEdit;
		Scale (rN);
		if (bIdle) rN.Amp.nLevel = 0;		// (else from where it is: a DX7's starts from nothing, and clicks)
		Begin (rN.Amp, m_Env, rN.nOutLevel, rN.nRates);
		for (unsigned n = 0; n < EGs; n++)
		{
			if (bIdle) rN.Own[n].nLevel = 0;
			Begin (rN.Own[n], m_EG[n], Straight, 0);
		}
		rN.Pitch.nLevel = PitchOf (m_PitchEG.Level[3]);
		rN.Pitch.bDown = true;
		EnterPitch (rN.Pitch, 0);
		if (m_bLFOSync) m_nLFOPhase = (1u << 31) - 1;
		m_nLFODelay = 0;
		StepLFO ();
	}

	void Release (TNote &rN) const
	{
		LetGo (rN.Amp, m_Env, rN.nOutLevel, rN.nRates);
		for (unsigned n = 0; n < EGs; n++) LetGo (rN.Own[n], m_EG[n], Straight, 0);
		if (rN.Pitch.bDown)
		{
			rN.Pitch.bDown = false;
			EnterPitch (rN.Pitch, 3);
		}
	}

	// Each of these three once a block for a note; fWheel: how much of the modulation the wheel and the others
	// ask for, 0 to 1.
	// What is added to its pitch, semitones
	float Vibrato (TNote &rN, float fWheel)
	{
		See (rN);
		MovePitch (rN.Pitch);
		const float fDepth = m_fPitchDepth * m_fDelay;
		fWheel *= 127.0f / 128.0f;
		return rN.Pitch.nLevel * m_fPitchEG + m_fPitchSens * m_fLFO * (fWheel > fDepth ? fWheel : fDepth);
	}
	// What the routes add to its parameters
	void Add (TNote &rN, const TPlayed &rPlayed, float *pParam)
	{
		See (rN);
		float S[Sources];
		for (unsigned n = 0; n < EGs; n++) if (IsSource (SourceEG + n))
		{
			Move (rN.Own[n], m_EG[n], Straight, 0);
			S[SourceEG + n] = rN.Own[n].nLevel * (1.0f / Top);
		}
		S[SourceLFO] = GetLFO (rN, 0);
		if (IsSource (SourceLFO + 1)) S[SourceLFO + 1] = GetLFO (rN, 1);
		AddRoutes (S, rN, rPlayed, pParam);
	}
	// Its level: 1 is level 99, at a velocity of 100
	float Level (TNote &rN, float fWheel)
	{
		See (rN);
		Move (rN.Amp, m_Env, rN.nOutLevel, rN.nRates);
		float f = rN.Amp.nLevel * (1.0f / (1 << 24));
		if (const unsigned nSens = m_uchScale[ParamAmpModSens - ParamOutputLevel])
		{
			const float fDepth = m_fAmpDepth * m_fDelay;
			fWheel *= 127.0f / 128.0f;
			const float fBy = (fWheel > fDepth ? fWheel : fDepth) * (0.5f - 0.5f * m_fLFO) * (ampmodsenstab[nSens] * (1.0f / (1 << 24)));
			f -= f * fminf (1.0f, expf (4.48f * fBy - 4.4355f));
		}
		return exp2f (f - 15.0f);
	}
	// It is silent, and will be
	bool IsOver (const TNote &rN) const
	{
		const TEG &r = rN.Amp;
		if (r.nLevel > Quiet) return false;
		for (unsigned n = r.bDown && r.nStage < 3 ? r.nStage : 3; n < 4; n++) if (LevelOf (m_Env.Level[n], rN.nOutLevel) > Quiet) return false;
		return true;
	}
	float GetLFO (const TNote &rN, unsigned n) const	{ return n == 0 ? m_fLFO * m_fDelay : CNoteMod::GetLFO (rN, n); }

private:
	enum { WaveTriangle, WaveSawDown, WaveSawUp, WaveSquare, WaveSine, WaveHold };
	static const unsigned BaseLFO2 = 4 * (EGs + 1), BaseRoutes = 4 * (EGs + LFOs), BaseLFO2Sync = BaseRoutes + 4 * Routes + 1;
	static const int32_t Top = 15 << 24;		// level 99
	static const int32_t Quiet = 1 << 24;		// 84 dB below
	static const int32_t Straight = -1;		// an output level that is none: levels 0 to 99 as they are, not in dB

	static void SetStage (TStages &r, unsigned n, uint8_t uch)	{ (n < 4 ? r.Rate[n] : r.Level[n - 4]) = uch; }
	static int32_t PitchOf (uint8_t uchLevel)			{ return pitchenv_tab[uchLevel] * (1 << 19); }
	static int OutLevel (unsigned nLevel)				{ return nLevel >= 20 ? 28 + nLevel : levellut[nLevel]; }
	static int32_t LevelOf (unsigned nLevel, int32_t nOutLevel)
	{
		if (nOutLevel < 0) return nLevel * (Top / 99);
		const int32_t n = (OutLevel (nLevel) >> 1 << 6) + nOutLevel - 4256;
		return (n < 16 ? 16 : n) << 16;
	}

	void Scale (TNote &rN) const
	{
		const uint8_t *p = m_uchScale;
		const int n = OutLevel (p[0]) + ScaleLevel (rN.uchKey, p[1], p[2], p[3], p[4], p[5]);
		const int nOut = (n < 127 ? n : 127) * 32 + ScaleVelocity (rN.uchVelocity, p[8]);
		rN.nOutLevel = nOut > 0 ? nOut : 0;
		rN.nRates = ScaleRate (rN.uchKey, p[6]);
	}

	// A stage begins
	void Enter (TEG &r, unsigned nStage, const TStages &rStages, int32_t nOutLevel, int nRates) const
	{
		r.nStage = nStage;
		if (nStage >= 4) return;
		const unsigned nLevel = rStages.Level[nStage], nRate = rStages.Rate[nStage] + nRates;
		r.nTarget = LevelOf (nLevel, nOutLevel);
		r.bRising = r.nTarget > r.nLevel;
		if (nStage == 2) r.uchHeld = nLevel;
		int n = (rStages.Rate[nStage] * 41 >> 6) + nRates;
		if (n > 63) n = 63;
		r.nStep = (int32_t) ((int64_t) (((4 + (n & 3)) << (2 + (n >> 2))) * (int32_t) m_nFrames) * m_nRate >> 24);
		r.nHold = 0;
		const bool bFromNothing = nStage == 0 && nLevel == 0;
		if (r.nTarget == r.nLevel || bFromNothing)
		{
			r.nHold = nRate < 77 ? statics[nRate] : 20 * (99 - (int) (nRate < 99 ? nRate : 99));
			if (nRate < 77 && bFromNothing) r.nHold /= 20;
			r.nHold = (int32_t) ((int64_t) r.nHold * m_nRate >> 24);
		}
	}
	void Begin (TEG &r, const TStages &rStages, int32_t nOutLevel, int nRates) const
	{
		r.bDown = true;
		Enter (r, 0, rStages, nOutLevel, nRates);
	}
	void LetGo (TEG &r, const TStages &rStages, int32_t nOutLevel, int nRates) const
	{
		if (!r.bDown) return;
		r.bDown = false;
		Enter (r, 3, rStages, nOutLevel, nRates);
	}
	// A block
	void Move (TEG &r, const TStages &rStages, int32_t nOutLevel, int nRates) const
	{
		if (r.nHold > 0)
		{
			r.nHold -= m_nFrames;
			if (r.nHold <= 0)
			{
				r.nHold = 0;
				Enter (r, r.nStage + 1, rStages, nOutLevel, nRates);
			}
		}
		if (r.nHold > 0 || r.nStage > 3 || (r.nStage == 3 && r.bDown)) return;
		if (r.bRising)
		{
			// (in dB fast at first, and at once out of what nobody hears)
			const int32_t nFrom = 1716 << 16;
			if (nOutLevel >= 0 && r.nLevel < nFrom) r.nLevel = nFrom;
			r.nLevel += (((17 << 24) - r.nLevel) >> 24) * r.nStep;
		}
		else r.nLevel -= r.nStep;
		if (r.bRising ? r.nLevel < r.nTarget : r.nLevel > r.nTarget) return;
		r.nLevel = r.nTarget;
		Enter (r, r.nStage + 1, rStages, nOutLevel, nRates);
	}
	void EnterPitch (TEG &r, unsigned nStage) const
	{
		r.nStage = nStage;
		if (nStage >= 4) return;
		r.nTarget = PitchOf (m_PitchEG.Level[nStage]);
		r.bRising = r.nTarget > r.nLevel;
		r.nStep = pitchenv_rate[m_PitchEG.Rate[nStage]] * m_nPitchUnit;
	}
	void MovePitch (TEG &r) const
	{
		if (r.nStage > 3 || (r.nStage == 3 && r.bDown)) return;
		r.nLevel += r.bRising ? r.nStep : -r.nStep;
		if (r.bRising ? r.nLevel < r.nTarget : r.nLevel > r.nTarget) return;
		r.nLevel = r.nTarget;
		EnterPitch (r, r.nStage + 1);
	}

	// The voice edited under a note: it goes on in its stage, by what is there now, as a DX7's does here (Env::update);
	// and one let go moves to a last level that has moved, so that none is left hanging at the last voice's
	void See (TNote &rN) const
	{
		if (rN.nEdit == m_nEdit) return;
		rN.nEdit = m_nEdit;
		const int32_t nWas = rN.nOutLevel;
		Scale (rN);
		Edited (rN.Amp, m_Env, rN.nOutLevel, rN.nRates, (rN.nOutLevel - nWas) * (1 << 16));
		for (unsigned n = 0; n < EGs; n++) Edited (rN.Own[n], m_EG[n], Straight, 0, 0);
		EnterPitch (rN.Pitch, !rN.Pitch.bDown ? 3 : rN.Pitch.nStage < 2 ? rN.Pitch.nStage : 2);
	}
	void Edited (TEG &r, const TStages &rStages, int32_t nOutLevel, int nRates, int32_t nMoved) const
	{
		const int32_t nLeast = 16 << 16;
		if (r.bDown && r.nStage >= 3 && rStages.Level[2] == r.uchHeld)		// (held)
		{
			Enter (r, 2, rStages, nOutLevel, nRates);
			r.nLevel = r.nTarget;
			r.nHold = 0;
			return;
		}
		if (r.nLevel > nLeast)
		{
			// (no louder than it may be: a note that took a louder one's place may still come down from there)
			const int32_t nMost = nOutLevel < 0 ? r.nLevel : LevelOf (99, nOutLevel), n = r.nLevel + nMoved;
			r.nLevel = n < nLeast ? nLeast : nMoved > 0 && n > nMost ? (r.nLevel > nMost ? r.nLevel : nMost) : n;
		}
		const int32_t nLeft = r.nHold;
		Enter (r, !r.bDown ? 3 : r.nStage < 2 ? r.nStage : 2, rStages, nOutLevel, nRates);
		if (nLeft > 0 && r.nHold > nLeft) r.nHold = nLeft;
	}

	static uint32_t SpeedOf (unsigned nSpeed)
	{
		const uint32_t n = nSpeed == 0 ? 1 : 165 * nSpeed >> 6;
		return n * (n < 160 ? 11 : 11 + ((n - 160) >> 4));
	}
	void SetDelay (unsigned nDelay)
	{
		if (nDelay == 0) { m_nDelayStep[0] = m_nDelayStep[1] = ~0u; return; }
		uint32_t n = 99 - nDelay;
		n = (16 + (n & 15)) << (1 + (n >> 4));
		m_nDelayStep[0] = m_nLFOUnit * n;			// (none of it; then more and more)
		n &= 0xff80;
		m_nDelayStep[1] = m_nLFOUnit * (n > 0x80 ? n : 0x80);
	}
	// A block of LFO 1: m_fLFO, -1 to 1, and m_fDelay, how much of it has come in
	void StepLFO (void)
	{
		m_nLFOPhase += m_nLFOStep;
		const float fHalf = 1.0f / (1u << 31);
		const uint32_t n = m_nLFOPhase;
		switch (m_nWave)
		{
		case WaveTriangle:	m_fLFO = (n < 1u << 31 ? n : ~n) * (2 * fHalf) - 1;	break;
		case WaveSawDown:	m_fLFO = (int32_t) ~n * fHalf;				break;
		case WaveSawUp:		m_fLFO = (int32_t) n * fHalf;				break;
		case WaveSquare:	m_fLFO = n < 1u << 31 ? 1 : -1;				break;
		case WaveSine:		m_fLFO = sinf (n * (3.14159265f * fHalf));		break;
		default:
			if (n < m_nLFOStep) m_uchHeld = m_uchHeld * 179 + 17;
			m_fLFO = ((m_uchHeld ^ 0x80) + 1) * (1.0f / 128.0f) - 1;
		}
		const uint64_t nDelay = (uint64_t) m_nLFODelay + m_nDelayStep[m_nLFODelay >> 31];
		if (nDelay > ~0u) { m_fDelay = 1; return; }
		m_nLFODelay = (uint32_t) nDelay;
		m_fDelay = m_nLFODelay < 1u << 31 ? 0 : (m_nLFODelay & 0x7fffffff) * fHalf;
	}

	const unsigned m_nFrames;
	const uint32_t m_nRate;				// 44.1 kHz against the audio rate, 2^24
	const int32_t m_nPitchUnit;
	const uint32_t m_nLFOUnit;

	TStages m_Env, m_PitchEG, m_EG[EGs];
	uint8_t m_uchScale[ParamPitchEG - ParamOutputLevel];	// output level, breakpoint, depths, curves, rates by the key, sensitivities
	uint32_t m_nEdit = 0;
	float m_fPitchEG;				// semitones of one of its levels' 2^-24ths

	unsigned m_nWave = 0;
	uint32_t m_nLFOPhase = 0, m_nLFOStep = 0, m_nLFODelay = 0, m_nDelayStep[2];
	uint8_t m_uchHeld = 0;
	bool m_bLFOSync = false;
	float m_fPitchDepth = 0, m_fAmpDepth = 0, m_fPitchSens = 0;	// (of 0 to 1; semitones)
	float m_fLFO = 0, m_fDelay = 0;
};

#endif
