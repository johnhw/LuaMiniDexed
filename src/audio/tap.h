//
// tap.h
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
// What a TG played in the last chunk, for another that makes its sound of it (the core grain: src/cores/grain/README.md). TGs are
// rendered side by side, so what is read is always the chunk before: all of it is there by then, whoever renders whom,
// and no TG waits for another. In mono, before the TG's volume (after its overdrive), so that it is there though the TG is turned
// down. Nothing is copied of a TG that nobody wants.
//
#ifndef _tap_h
#define _tap_h

#include <stdint.h>
#include <string.h>
#include <new>

class CTap
{
public:
	static const unsigned TGs = 64, MostFrames = 4096;	// (CConfig's; synthengine.cpp has it checked)

	// Core 0: memory for what TG nTG plays (from 0), which then stays. Not under a TG's lock. false: there is none
	static bool Room (unsigned nTG)
	{
		if (nTG >= TGs) return false;
		TTap &r = Tap (nTG);
		if (r.pFrames != 0) return true;
		float *const p = new (std::nothrow) float[2 * MostFrames];
		__atomic_store_n (&r.pFrames, p, __ATOMIC_RELEASE);
		return p != 0;
	}
	// Somebody wants it, or does not any more
	static void Want (unsigned nTG, bool bWant)
	{
		if (nTG < TGs) __atomic_fetch_add (&Tap (nTG).nWanted, bWant ? 1 : -1, __ATOMIC_RELEASE);
	}

	// The chunk's start, before any TG is rendered
	static void Begin (void)	{ __atomic_store_n (&Number (), Number () + 1, __ATOMIC_RELAXED); }
	static uint32_t Chunk (void)	{ return __atomic_load_n (&Number (), __ATOMIC_RELAXED); }	// (core 0 too: it may be one behind)

	// Whoever renders the TG: whether to give it, and nFrames of it from nFrom on (one side, or both), each the mean of nTimes samples
	static bool IsWanted (unsigned nTG)
	{
		return nTG < TGs && __atomic_load_n (&Tap (nTG).nWanted, __ATOMIC_ACQUIRE) > 0 && __atomic_load_n (&Tap (nTG).pFrames, __ATOMIC_ACQUIRE) != 0;
	}
	static void Give (unsigned nTG, const float *pL, const float *pR, unsigned nFrom, unsigned nFrames, unsigned nTimes = 1)
	{
		TTap &r = Tap (nTG);
		const unsigned nSlot = Number () & 1;
		if (nFrom + nFrames > MostFrames) return;
		float *const p = r.pFrames + nSlot * MostFrames + nFrom, fBy = (pR != 0 ? 0.5f : 1.0f) / nTimes;
		for (unsigned i = 0; i < nFrames; i++)
		{
			float f = 0;
			for (unsigned k = i * nTimes; k < (i + 1) * nTimes; k++) f += pR != 0 ? pL[k] + pR[k] : pL[k];
			p[i] = f * fBy;
		}
		r.nChunk[nSlot] = Number ();
		r.nFrames[nSlot] = nFrom + nFrames;
	}

	// The chunk before this one, nFrames from nFrom on; 0: it gave none (it has only now been asked for)
	static const float *Get (unsigned nTG, unsigned nFrom, unsigned nFrames)
	{
		if (!IsWanted (nTG)) return 0;
		const TTap &r = Tap (nTG);
		const uint32_t nLast = Number () - 1;
		const unsigned nSlot = nLast & 1;
		return r.nChunk[nSlot] == nLast && nFrom + nFrames <= r.nFrames[nSlot] ? r.pFrames + nSlot * MostFrames + nFrom : 0;
	}

private:
	struct TTap
	{
		unsigned nWanted;
		// SHARED: the core that renders the TG writes one chunk's slot, any reads the other's; guard: flag m_CoreStatus
		float *pFrames;
		uint32_t nChunk[2];
		unsigned nFrames[2];
	};
	static TTap &Tap (unsigned nTG)		{ static TTap s_Tap[TGs]; return s_Tap[nTG]; }
	// SHARED: core 1 counts before the others are given the chunk, core 0 reads it (one atomic word) when it likes; guard: flag m_CoreStatus
	static uint32_t &Number (void)		{ static uint32_t s_nNumber = 1; return s_nNumber; }
};

#endif
