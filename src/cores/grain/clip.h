//
// clip.h (the core grain)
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
// The sounds in memory that grains are cut from, shared by every TG: WAV files from the card or a drive, and some that are computed
// here. 16 bits a sample, a stereo file's two sides apart. Number 0 is the kernel's own, a plain tone, always there. The others
// are got ready in steps (lua/clips.lua, by lua/prepare.lua). One may be a ring, which its TG writes as it plays: another TG's sound. Core 0 only, but for Get's, which the audio cores read once it is ready.
//
#ifndef _clip_h
#define _clip_h

#include <stdint.h>

namespace grain
{

enum TShape { ShapeChoir, ShapeStrings, ShapeBells, ShapeDrops, ShapeWind, Shapes };

class CClip
{
public:
	static const unsigned MaxClips = 48;
	static const unsigned Guard = 4;		// zeros before its first sample, and after its last

	// Clip n if it is ready, else the kernel's own
	static const CClip *Get (unsigned n);

	// One to be made: its number, from 1; 0 if it cannot be, and why (GetError; NoMemory: it is memory that is missing).
	// Of a file: its samples' place, form (audio/wavsamples.h) and rate, and the key it was played at
	static unsigned Open (const char *pPath, uint32_t nAt, uint32_t nFrames, unsigned nFormat, unsigned nChannels, float fRate, unsigned nRoot);
	static unsigned Open (TShape Shape);
	// A ring for the last fSeconds at fRate, or somewhat more, for one TG alone: silence, until that TG writes
	static unsigned OpenRing (float fRate, float fSeconds);
	// About nBytes of the file, or as many samples computed: how much is done, 0 to 1 (1: ready); below 0: it failed, and why
	static float Step (unsigned n, unsigned nBytes);
	// Given up, ready or not. The caller knows that no TG has it (CToneGenerator::IsClipUsed)
	static void Close (unsigned n);
	static bool IsReady (unsigned n)	{ return n >= 1 && n <= MaxClips && __atomic_load_n (&s_Clip[n].m_bReady, __ATOMIC_ACQUIRE); }
	static const char *GetError (void)	{ return s_pError; }
	static bool NoMemory (void)		{ return s_bNoMemory; }

	// A ring: what comes next, -1 to 1, n frames (Guard at the least); by the core that renders its TG. Its samples are numbered from the
	// first written, and the newest is the one before GetEnd. True: they are numbered anew, from Renumber fewer on
	static CClip *GetRing (unsigned n)	{ return IsReady (n) && s_Clip[n].m_nMask != 0 ? &s_Clip[n] : 0; }
	static const int64_t Renumber = 1 << 30;
	bool Write (const float *pFrames, unsigned n);
	uint32_t GetMask (void) const			{ return m_nMask; }	// (its frames less one; 0: no ring)
	int64_t GetEnd (void) const			{ return m_nEnd; }

	const int16_t *GetSide (unsigned c) const	{ return m_pSide[c]; }
	unsigned GetSides (void) const			{ return m_pSide[1] != m_pSide[0] ? 2 : 1; }
	uint32_t GetFrames (void) const			{ return m_nFrames; }
	float GetRate (void) const			{ return m_fRate; }
	unsigned GetRoot (void) const			{ return m_nRoot; }

private:
	static CClip *Free (unsigned &rNumber);
	bool Room (uint32_t nFrames, unsigned nSides, float fRate);
	float Read (unsigned nBytes);
	float Compute (unsigned nFrames);
	float Silence (unsigned nFrames);

	static CClip s_Clip[MaxClips + 1];
	static const char *s_pError;
	static bool s_bNoMemory;

	int16_t *m_pMemory = 0;
	int16_t *m_pSide[2] = { 0, 0 };
	uint32_t m_nFrames = 0, m_nDone = 0;
	float m_fRate = 48000;
	unsigned m_nRoot = 60;
	uint32_t m_nMask = 0;
	int64_t m_nEnd = 2 * Renumber - (1 << 20);	// (so the first time is after some twenty seconds, where a test sees it)
	bool m_bOpen = false, m_bFile = false;
	int m_nShape = -1;
	uint32_t m_nAt = 0;
	unsigned m_nFormat = 0, m_nChannels = 0;
	// SHARED: core 0 makes it, and says so; the rendering cores get it through their TG's lock; guard: flag m_bReady + lock m_SpinLock
	bool m_bReady = false;
};

}

#endif
