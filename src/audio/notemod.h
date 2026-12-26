//
// notemod.h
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
#ifndef _notemod_h
#define _notemod_h

#include <math.h>
#include <stdint.h>

// An attack in a straight line, then a decay towards the sustain and a release, both to 1/1000 (-60 dB)
// in the time given: 0..99 as 1 ms to 30 s. A step is a block
struct TEnvelopeTimes
{
	float fAttack = 1, fDecay = 0, fSustain = 0, fRelease = 0;

	// n: 0 attack, 1 decay, 2 sustain (0..99 as 0 to 1), 3 release
	void Set (unsigned n, float f, float fBlocksASecond)
	{
		f = f < 0 ? 0 : f > 99 ? 99 : f;
		const float fBlocks = Seconds (f) * fBlocksASecond;
		if (n == 0) fAttack = 1.0f / fBlocks;
		else if (n == 1) fDecay = expf (-6.9f / fBlocks);
		else if (n == 2) fSustain = f * (1.0f / 99.0f);
		else fRelease = expf (-6.9f / fBlocks);
	}
	static float Seconds (float f)	{ return 0.001f * powf (30000.0f, f * (1.0f / 99.0f)); }
};

struct TEnvelope
{
	float f = 0;
	bool bAttack = false;

	void Start (bool bIdle)		{ if (bIdle) f = 0; bAttack = true; }	// (else from where it is)
	float Move (const TEnvelopeTimes &rTimes, bool bReleased)
	{
		if (bReleased) bAttack = false;
		if (bAttack)
		{
			f += rTimes.fAttack;
			if (f >= 1.0f) f = 1.0f, bAttack = false;
		}
		else if (bReleased)	f *= rTimes.fRelease;
		else			f = rTimes.fSustain + (f - rTimes.fSustain) * rTimes.fDecay;
		return f;
	}
};

// The beat, for the LFOs that keep to it: one for every TG. The engine takes it on a chunk at a time, and Lua
// says what it is (lua/notemod.lua): where they differ by a little it is drawn after, so that it is as
// smooth as the sound; by more (a song started, moved), it is there at once.
class CBeat
{
public:
	// Core 0. fBeats: where it is now, if bFollow; else it runs on at that tempo
	static void Set (float fBPM, double fBeats, bool bFollow)
	{
		TBeat &r = Get ();
		const unsigned n = (r.nTold + 1) & 1;		// (the one that the audio does not read)
		r.Told[n].fASecond = fBPM * (1.0 / 60);
		r.Told[n].fBeats = fBeats;
		r.Told[n].bFollow = bFollow;
		__atomic_store_n (&r.nTold, r.nTold + 1, __ATOMIC_RELEASE);
	}
	// The audio, before a chunk
	static void Advance (unsigned nFrames, unsigned nSampleRate)
	{
		TBeat &r = Get ();
		const unsigned nTold = __atomic_load_n (&r.nTold, __ATOMIC_ACQUIRE);
		const TTold &rTold = r.Told[nTold & 1];
		r.fNow += nFrames * r.fAFrame;
		r.fAFrame = rTold.fASecond / nSampleRate;
		if (nTold == r.nTaken) return;
		r.nTaken = nTold;
		if (!rTold.bFollow) return;
		const double fOff = rTold.fBeats - r.fNow;
		r.fNow = fabs (fOff) > 0.125 ? rTold.fBeats : r.fNow + 0.05 * fOff;
	}
	static double Now (void)	{ return Get ().fNow; }		// (at the chunk's first frame)
	static double AFrame (void)	{ return Get ().fAFrame; }

private:
	struct TTold { double fASecond = 2, fBeats = 0; bool bFollow = false; };
	struct TBeat
	{
		TTold Told[2];
		unsigned nTold = 0, nTaken = 0;
		double fNow = 0, fAFrame = 2.0 / 48000;
	};
	static TBeat &Get (void)
	{
		static TBeat Beat;
		return Beat;
	}
};

// What moves the parameters of each note by itself: envelopes, LFOs, and the routes from them, and
// from what the note is played with, to the parameters whose row in the core's description says
// move = "note" (cores/api.md). A core has it by CTGNotes' (tgnotes.h) last argument, and reads a
// note's parameters from NoteParams. The parameters here are the voice's, after the core's own: their
// rows, which every such core has alike, are in lua/notemod.lua. With no route there is nothing to do.
class CNoteMod
{
public:
	static const unsigned EGs = 2, LFOs = 2, Routes = 8;
	static const unsigned Params = 4 * (EGs + LFOs + Routes) + LFOs;

	// (in the order of lua/notemod.lua's Sources. 0 to 1, but for the LFOs', the key's, an octave
	// 0.2 above and below middle C's 0, and by chance: -1 to 1)
	enum TSource : uint8_t
	{
		SourceOff,
		SourceEG,
		SourceLFO = SourceEG + EGs,
		SourceVelocity = SourceLFO + LFOs,
		SourceKey,
		SourceRandom,
		SourceControllers,			// the mod wheel, foot, breath, pressure
		Sources = SourceControllers + 4
	};

	static const char *Name (unsigned n)
	{
		static const char *const pName[Params] =
		{
			"eg1.attack", "eg1.decay", "eg1.sustain", "eg1.release",
			"eg2.attack", "eg2.decay", "eg2.sustain", "eg2.release",
			"lfo1.shape", "lfo1.rate", "lfo1.fade", "lfo1.start",
			"lfo2.shape", "lfo2.rate", "lfo2.fade", "lfo2.start",
			"route1.source", "route1.by", "route1.target", "route1.depth",
			"route2.source", "route2.by", "route2.target", "route2.depth",
			"route3.source", "route3.by", "route3.target", "route3.depth",
			"route4.source", "route4.by", "route4.target", "route4.depth",
			"route5.source", "route5.by", "route5.target", "route5.depth",
			"route6.source", "route6.by", "route6.target", "route6.depth",
			"route7.source", "route7.by", "route7.target", "route7.depth",
			"route8.source", "route8.by", "route8.target", "route8.depth",
			"lfo1.sync", "lfo2.sync",
		};
		return n < Params ? pName[n] : 0;
	}

	struct TNote
	{
		TEnvelope EG[EGs];
		uint64_t nPhase[LFOs] = { 0 };		// against the TG's: cycles, 32 bits of them parts of one
		uint32_t nStart = 0;			// the block it started in
		float fRandom = 0;
	};
	// What a note is played with, now
	struct TPlayed
	{
		bool bReleased;
		float fVelocity, fPitch;		// 0 to 1; semitones
		float fController[4];			// 0 to 1
	};

	// nTargets: the core's own parameters
	CNoteMod (unsigned nTargets, unsigned nBlockFrames, unsigned nSampleRate)
	:	m_nTargets (nTargets), m_nBlockFrames (nBlockFrames), m_fBlocksASecond ((float) nSampleRate / nBlockFrames), m_nRandom (NextSeed ())
	{
		for (unsigned n = 0; n < Params; n++) Set (n, 0);
	}

	// Under the lock, as all below. A choice is its place, from 0; a target the parameter's number,
	// from 1 (0: none)
	void Set (unsigned n, float f)
	{
		const unsigned k = n / 4, nField = n % 4;
		if (k < EGs) m_Times[k].Set (nField, f, m_fBlocksASecond);
		else if (k < EGs + LFOs)
		{
			TLFO &rLFO = m_LFO[k - EGs];
			if (nField == 0) rLFO.nShape = Whole (f, Shapes - 1);
			else if (nField == 1) rLFO.nStep = (uint32_t) (4294967296.0f * Within (f, 0, 100) / m_fBlocksASecond);
			else if (nField == 2) rLFO.fFade = f > 0 ? 1.0f / (m_fBlocksASecond * TEnvelopeTimes::Seconds (Within (f, 0, 99))) : 1;
			else rLFO.nStart = Whole (f, StartTogether);
		}
		else if (k < EGs + LFOs + Routes)
		{
			TRoute &rRoute = m_Route[k - EGs - LFOs];
			if (nField == 0) rRoute.uchSource = Whole (f, Sources - 1);
			else if (nField == 1) rRoute.uchBy = Whole (f, Sources - 1);
			else if (nField == 2) rRoute.nTarget = Whole (f, m_nTargets);
			else rRoute.fDepth = Within (f, -100000, 100000);
			m_nActive = 0;
			m_nUsed = 0;
			for (const TRoute &r : m_Route)
			{
				if (r.uchSource == SourceOff || r.nTarget == 0) continue;
				m_Active[m_nActive++] = r;
				m_nUsed |= 1 << r.uchSource | 1 << r.uchBy;
			}
		}
		else if (n < Params)
		{
			// How many beats a cycle takes (as lua/notemod.lua's Syncs; 0: the rate's)
			static const float Beats[] = { 0, 1 / 8.0f, 1 / 6.0f, 1 / 4.0f, 1 / 3.0f, 3 / 8.0f, 1 / 2.0f, 2 / 3.0f, 3 / 4.0f, 1,
						       4 / 3.0f, 3 / 2.0f, 2, 3, 4, 8, 16, 32 };
			const float fBeats = Beats[Whole (f, sizeof Beats / sizeof Beats[0] - 1)];
			m_LFO[n % 4].fCycles = fBeats > 0 ? 1 / fBeats : 0;
		}
	}

	// For the TG, once a chunk; and once a block
	void BeginChunk (void)		{ m_nInChunk = 0; Place (); }
	void Step (void)
	{
		m_nBlock++;
		m_nInChunk++;
		for (TLFO &rLFO : m_LFO) rLFO.nPhase += rLFO.nStep;
		Place ();
	}
	// A note starts; bIdle: it was silent
	void Start (TNote &rN, bool bIdle)
	{
		for (TEnvelope &rEG : rN.EG) rEG.Start (bIdle);
		for (unsigned n = 0; n < LFOs; n++)
		{
			const uint64_t nAny = (uint64_t) Random () << 32;	// (its own steps of a random shape)
			rN.nPhase[n] =   m_LFO[n].nStart == StartFree ? nAny | Random ()
				       : m_LFO[n].nStart == StartKey ? nAny - m_LFO[n].nPhase : 0;
		}
		rN.nStart = m_nBlock;
		rN.fRandom = Signed (Random ());
	}

	bool IsUsed (void) const	{ return m_nActive > 0; }
	// A note's block: what the routes add to its parameters, in pParam. Once a block, as the
	// envelopes go on
	void Add (TNote &rN, const TPlayed &rPlayed, float *pParam)
	{
		float S[Sources];
		for (unsigned n = 0; n < EGs; n++) if (m_nUsed & 1 << (SourceEG + n)) S[SourceEG + n] = rN.EG[n].Move (m_Times[n], rPlayed.bReleased);
		for (unsigned n = 0; n < LFOs; n++) if (m_nUsed & 1 << (SourceLFO + n)) S[SourceLFO + n] = GetLFO (rN, n);
		S[SourceOff] = 1;			// (by nothing: all of it)
		S[SourceVelocity] = rPlayed.fVelocity;
		S[SourceKey] = (rPlayed.fPitch - 60) * (1.0f / 60.0f);
		S[SourceRandom] = rN.fRandom;
		for (unsigned n = 0; n < 4; n++) S[SourceControllers + n] = rPlayed.fController[n];
		for (unsigned n = 0; n < m_nActive; n++)
		{
			const TRoute &r = m_Active[n];
			pParam[r.nTarget - 1] += S[r.uchSource] * S[r.uchBy] * r.fDepth;
		}
	}
	// Where an LFO is in a note, -1 to 1
	float GetLFO (const TNote &rN, unsigned n) const
	{
		const TLFO &rLFO = m_LFO[n];
		const uint64_t nPhase = rLFO.nPhase + rN.nPhase[n];
		const uint32_t nCycle = nPhase >> 32;
		const float f = (uint32_t) nPhase * (1.0f / 4294967296.0f);	// 0 to 1
		float y;
		switch (rLFO.nShape)
		{
		case ShapeSine:
			y = f < 0.5f ? 16 * f * (0.5f - f) : -16 * (f - 0.5f) * (1 - f);
			y += 0.225f * (y * fabsf (y) - y);			// (within 0.001)
			break;
		case ShapeTriangle:	y = f < 0.25f ? 4 * f : f < 0.75f ? 2 - 4 * f : 4 * f - 4;	break;
		case ShapeSaw:		y = 2 * f - 1;							break;
		case ShapeSquare:	y = f < 0.5f ? 1 : -1;						break;
		case ShapeRandom:	y = Signed (Mixed (nCycle));					break;
		default:	{	const float a = Signed (Mixed (nCycle)), b = Signed (Mixed (nCycle + 1));
					y = a + (b - a) * f * f * (3 - 2 * f);				break; }
		}
		const float fIn = (m_nBlock - rN.nStart + 1) * rLFO.fFade;
		return fIn < 1 ? y * fIn : y;
	}

private:
	enum { ShapeSine, ShapeTriangle, ShapeSaw, ShapeSquare, ShapeRandom, ShapeSmooth, Shapes };
	enum { StartFree, StartKey, StartTogether };
	struct TLFO { uint64_t nPhase = 0; uint32_t nStep = 0; float fFade = 1, fCycles = 0; uint8_t nShape = 0, nStart = 0; };	// (fCycles: a beat, if it keeps to it)
	struct TRoute { uint8_t uchSource = 0, uchBy = 0; uint16_t nTarget = 0; float fDepth = 0; };

	void Place (void)		// (those that keep to the beat)
	{
		for (TLFO &rLFO : m_LFO)
		{
			if (rLFO.fCycles == 0) continue;
			const double fBeat = CBeat::Now () + (double) (m_nInChunk * m_nBlockFrames) * CBeat::AFrame ();
			rLFO.nPhase = (uint64_t) (int64_t) (fBeat * rLFO.fCycles * 4294967296.0);
		}
	}

	static float Within (float f, float fMin, float fMax)	{ return f < fMin ? fMin : f > fMax ? fMax : f; }
	static unsigned Whole (float f, unsigned nMost)		{ return (unsigned) (Within (f, 0, nMost) + 0.5f); }
	static float Signed (uint32_t n)			{ return (int32_t) n * (1.0f / 2147483648.0f); }
	uint32_t Random (void)
	{
		m_nRandom ^= m_nRandom << 13, m_nRandom ^= m_nRandom >> 17, m_nRandom ^= m_nRandom << 5;
		return m_nRandom;
	}
	static uint32_t NextSeed (void)			// (another for each TG)
	{
		static uint32_t n = 0;
		return Mixed (++n) | 1;
	}
	static uint32_t Mixed (uint32_t n)		// (a number of its own for each cycle)
	{
		n = (n ^ n >> 16) * 0x45D9F3Bu;
		n = (n ^ n >> 16) * 0x45D9F3Bu;
		return n ^ n >> 16;
	}

	const unsigned m_nTargets, m_nBlockFrames;
	const float m_fBlocksASecond;
	uint32_t m_nRandom, m_nBlock = 0;
	unsigned m_nInChunk = 0;
	TEnvelopeTimes m_Times[EGs];
	TLFO m_LFO[LFOs];
	TRoute m_Route[Routes], m_Active[Routes];
	unsigned m_nActive = 0, m_nUsed = 0;		// the routes that do something; [bit] = a source of theirs
};

#endif
