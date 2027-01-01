//
// wave.h (the core pad)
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
// The waves in memory, shared by every TG, as Paul Nasca's PADsynth makes them: the harmonics
// of a sound, each spread over a band of frequencies, with phases by chance, and an inverse
// FFT: a long wave that loops without a seam and never sounds like a loop. A wave is ten
// tables, an octave apart (mipmaps), each with the harmonics that fit it. They are made for twice
// the audio rate: what is in one stays below the half of that when it is played up to half an
// octave higher, so nothing folds.
//
// The harmonics are those of a WAV file from the card (its pitch is found first; a file of
// one cycle is taken as that), or of a formula (TShape).
//
// Number 0 is the kernel's own, short and always there. The others are made in steps
// (lua/samples.lua asks for them, by lua/prepare.lua). Core 0 only, but for Get's wave,
// which the audio cores read once it is ready.
//
#ifndef _wave_h
#define _wave_h

#include <stdint.h>
#include "params.h"

namespace pad
{

static const double Pi = 3.14159265358979;	// (newlib has no M_PI)
static const float HalfPi = 1.57079633f;

// What a wave is made of (lua/pad.lua's group "wave" has the same, after the file's name)
struct TWaveSpec
{
	int nShape;		// TShape: with no file
	float fPlace;		// where in the file, 0 to 1
	int nRoot;		// the file's key; 0: found
	float fBandwidth;	// of the first harmonic, cents
	float fSpread;		// how the band grows with the harmonic, as a power of it: 1, all as many cents
	float fStretch;		// harmonic n is at n to the power of 1 more than this
	float fTilt;		// dB an octave
	float fOdd;		// 1: no even ones; -1: of the odd ones only the first
	float fFormants;	// 0: harmonic n is as loud at any pitch; 1: what is at a frequency is
};

// A WAV file, as its head says it (src/lua/wavhead.lua): nFormat: the bytes of a sample, 1 to 4; 5: a float
struct TWaveFile
{
	const char *pPath;
	uint32_t nAt, nFrames;
	unsigned nFormat, nChannels;
	float fRate;
};

class CWave
{
public:
	static const unsigned MaxWaves = 96;
	static const unsigned Tables = 10;

	// Wave n if it is ready, else the kernel's own
	static const CWave *Get (unsigned n);
	// Twice the audio rate: before any other call
	static void SetRate (float fHz)			{ s_fRate = fHz; }

	// One to be made; pFile: 0, of its shape. Its number, 1 to MaxWaves; 0 if it cannot be,
	// and why (GetError; NoMemory: it is memory that is missing). One is made at a time
	static unsigned Open (const TWaveFile *pFile, const TWaveSpec &rSpec);
	// A step on, a fraction of a ms on a Pi 4: how much is done, 0 to 1 (1: ready); below 0: it
	// failed, and why
	static float Step (unsigned n);
	// Given up, ready or not. The caller knows that no TG has it (CToneGenerator::IsWaveUsed)
	static void Close (unsigned n);
	static bool IsReady (unsigned n)	{ return n >= 1 && n <= MaxWaves && s_Wave[n].m_bReady; }
	static const char *GetError (void)	{ return s_pError; }
	static bool NoMemory (void)		{ return s_bNoMemory; }

	// To play table n: its samples (one before the first and two after the last are there too), how
	// many bits of a phase of 32 are not the sample's number, and its pitch, in cycles a table
	const int16_t *GetTable (unsigned n) const	{ return m_pTables + n * ((1u << m_nBits) + Guard) + 1; }
	unsigned GetPhaseShift (void) const		{ return 32 - m_nBits; }
	unsigned GetCycles (unsigned n) const		{ return m_nCycles[n]; }
	// The table for a pitch, in Hz. nNow: the one that plays now (-1: none), which stays for
	// a little past its half octave: a vibrato there does not go to and fro
	unsigned ChooseTable (float fHz, int nNow) const;
	// The highest pitch a table is played at: an octave above its own, past which its harmonics
	// fold down into what is heard. (The last table has all there is)
	static float GetMostHz (unsigned nTable)	{ return nTable + 1 < Tables ? s_MostHz[nTable] : 1e9f; }
	// What the file's pitch is, Hz (0: no file)
	float GetPitch (void) const			{ return m_fPitch; }

private:
	static const unsigned Guard = 3;
	static const unsigned BuiltinBits = 14, Bits = 18;	// a table's length; the largest
	friend class CMaker;

	bool Make (unsigned nBits, const TWaveFile *pFile, const TWaveSpec &rSpec, bool bHeap);

	static CWave s_Wave[MaxWaves + 1];
	static const float s_MostHz[Tables];
	static float s_fRate;
	static const char *s_pError;
	static bool s_bNoMemory;

	int16_t *m_pTables = 0;
	unsigned m_nBits = 0;
	unsigned m_nCycles[Tables];
	float m_fPitch = 0;

	// SHARED: core 0 makes it, and says so; the rendering cores get it through their TG's lock; guard: flag m_bReady + lock m_SpinLock
	bool m_bOpen = false, m_bReady = false;
};

}

#endif
