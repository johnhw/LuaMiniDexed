//
// font.h (the core sampler)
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
// The soundfonts in memory, shared by every TG: number 0 is the kernel's own, always
// there; the others are read from the card in steps (lua/fonts.lua asks for them, by
// lua/prepare.lua). A file is not trusted: TinySoundFont's tables are checked before they
// are used, and all of it is in the arena (support/arena.h), so it can only be refused.
//
// Core 0 only, but for Get's font, which the audio cores read once it is ready.
//
#ifndef _font_h
#define _font_h

#include <stddef.h>
#include <stdint.h>
#include <fatfs/ff.h>

struct tsf;

namespace sampler
{

class CFont
{
public:
	static const unsigned MaxFonts = 64;		// from the card

	// Font n if it is ready, else the kernel's own (0)
	static CFont *Get (unsigned n);
	// Every font made ready plays at this rate
	static void SetSampleRate (unsigned nHz);

	// A file opened: its number, 1 to MaxFonts; 0 if it cannot be, and why (GetError)
	static unsigned Open (const char *pPath);
	// One step on, of a few ms: to the tables, which are at the file's end (FatFs goes to a
	// place cluster by cluster); then they are read, and room is taken for the samples; then
	// about nBytes of those. How much is there, 0 to 1 (1: ready); below 0: it failed, and why
	// (NoMemory: it is memory that is missing)
	static float Step (unsigned n, unsigned nBytes);
	// Or one that is made, of WAV files: an empty one, its number as Open's; then the file that a soundfont of them would be,
	// but for its samples' nHole bytes at nHoleAt; then each part of those, from a file: nFormat is the bytes of a sample, 5 for a
	// float; nTo, nToRight: where its first goes, counted in samples (nToRight below 0: mono). Step reads it: 1 is the part's end. False: it
	// failed, as in Step. Then it is ready
	struct TPart
	{
		uint32_t nAt, nFrames;
		unsigned nFormat, nChannels;
		int32_t nTo, nToRight;
		bool bReversed;
	};
	static unsigned New (void);
	static bool Image (unsigned n, const uint8_t *pImage, uint32_t nSize, uint32_t nHoleAt, uint32_t nHole);
	static bool Part (unsigned n, const char *pPath, const TPart &rPart);
	static bool Made (unsigned n);
	static const unsigned After = 46;		// zeros after a part, which the format asks for

	// Given up, ready or not. The caller knows that no TG has it (CToneGenerator::IsFontUsed)
	static void Close (unsigned n);
	static bool IsOpen (unsigned n)	{ return n >= 1 && n <= MaxFonts && s_Font[n].m_bOpen; }
	static bool IsReady (unsigned n)	{ return IsOpen (n) && s_Font[n].m_bReady; }
	static const char *GetError (void)	{ return s_pError; }
	static bool NoMemory (void)		{ return s_bNoMemory; }

	const tsf *GetSynth (void) const	{ return m_pSynth; }

private:
	friend void *FontAllocate (size_t nBytes);
	friend void FontFree (void *p);

	// A font's memory: large blocks each from the arena, the small ones out of a few of it
	static const size_t PoolBytes = 256 * 1024;
	void *Allocate (size_t nBytes);

	// What tsf_load reads through, with a buffer: it asks for a few bytes at a time
	static int Read (void *pParam, void *pTo, unsigned nBytes);
	static int Skip (void *pParam, unsigned nBytes);
	static short *Samples (void *pParam, unsigned nBytes);

	static CFont *Free (unsigned &rNumber);
	bool Load (void);
	float StepPart (unsigned nBytes);
	void Clear (void);

	static CFont s_Font[MaxFonts + 1];
	static CFont *s_pLoading;		// whose memory FontAllocate gives
	static const char *s_pError;
	static bool s_bNoMemory;
	static unsigned s_nSampleRate;
	static uint8_t s_Buffer[4096];		// Read's (the file is read here by one at a time: Load)

	tsf *m_pSynth = 0;

	// SHARED: core 0 loads it, and says so; the rendering cores get it through their TG's lock; guard: flag m_bReady + lock m_SpinLock
	bool m_bOpen = false, m_bReady = false;

	FIL m_File, m_Tail;			// the same file, at two places: its samples, its tables
	uint32_t m_nTailAt = 0;			// the tables' place (a buffer's start)
	static const uint32_t WalkBytes = 4 << 20;	// gone through in a step, on the way there
	uint8_t *m_pPool = 0;			// the pool's last block (its first bytes: the one before)
	size_t m_nPoolUsed = 0;

	// the file, or (the kernel's own) memory
	const uint8_t *m_pMemory = 0;
	uint32_t m_nSize = 0, m_nPos = 0;	// where Read is
	uint32_t m_nBufferAt = 0, m_nBuffered = 0;

	uint8_t *m_pSamples = 0;		// where they go
	uint32_t m_nSamplesAt = 0, m_nSampleBytes = 0, m_nSamplesRead = 0;

	bool m_bMade = false, m_bFile = false;	// it is made, of parts; m_File is open for one
	uint32_t m_nHoleAt = 0, m_nHole = 0;	// (what m_pMemory leaves out)
	TPart m_Part;
	uint32_t m_nFramesRead = 0;
};

}

#endif
