//
// font.cpp (the core sampler)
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
#include "tsfsynth.h"
#include "font.h"
#include "arena.h"
#include <stdlib.h>

namespace sampler
{

extern "C" const uint8_t BuiltinFont[], BuiltinFontEnd[];	// (builtin.S)

CFont CFont::s_Font[MaxFonts + 1];
CFont *CFont::s_pLoading = 0;
const char *CFont::s_pError = "";
bool CFont::s_bNoMemory = false;
unsigned CFont::s_nSampleRate = 48000;
uint8_t CFont::s_Buffer[4096];

void CFont::SetSampleRate (unsigned nHz)
{
	if (nHz == s_nSampleRate) return;		// (another TG's synth is made, and these play)
	s_nSampleRate = nHz;
	for (CFont &rFont : s_Font) if (rFont.m_pSynth != 0) tsf_set_output (rFont.m_pSynth, TSF_STEREO_UNWEAVED, nHz, 0);
}

// The memory. The kernel's own font is loaded before there is an arena, and has the heap's.
// What of the arena's is not the start of a block is in a pool: that is given back whole

void *FontAllocate (size_t nBytes)
{
	CFont *pFont = CFont::s_pLoading;
	return pFont == 0 ? 0 : pFont == &CFont::s_Font[0] ? malloc (nBytes > 0 ? nBytes : 1) : pFont->Allocate (nBytes);
}

void FontFree (void *p)
{
	if (p == 0) return;
	if (CArena::Large ().Has (p)) CArena::Large ().Free (p);
	else if (p < (const void *) BuiltinFont || p >= (const void *) BuiltinFontEnd) free (p);
}

void *CFont::Allocate (size_t nBytes)
{
	const size_t nHeader = 16;
	void *p = 0;
	nBytes = (nBytes + 15) & ~(size_t) 15;
	if (nBytes > PoolBytes / 4)
	{
		p = CArena::Large ().Allocate (nBytes);
	}
	else
	{
		if (m_pPool == 0 || m_nPoolUsed + nBytes > PoolBytes)
		{
			uint8_t *pNew = (uint8_t *) CArena::Large ().Allocate (PoolBytes);
			if (pNew != 0)
			{
				*(uint8_t **) pNew = m_pPool;
				m_pPool = pNew;
				m_nPoolUsed = nHeader;
			}
		}
		if (m_pPool != 0 && m_nPoolUsed + nBytes <= PoolBytes)
		{
			p = m_pPool + m_nPoolUsed;
			m_nPoolUsed += nBytes;
		}
	}
	if (p == 0) s_bNoMemory = true;
	return p;
}

// The file, a buffer at a time

int CFont::Read (void *pParam, void *pTo, unsigned nBytes)
{
	CFont *pThis = (CFont *) pParam;
	if (nBytes > pThis->m_nSize - pThis->m_nPos)
	{
		memset (pTo, 0, nBytes);
		pThis->m_nPos = pThis->m_nSize;
		return 0;
	}
	uint8_t *p = (uint8_t *) pTo;
	for (unsigned n = nBytes; n > 0;)
	{
		if (pThis->m_pMemory != 0)
		{
			memcpy (p, pThis->m_pMemory + pThis->m_nPos, n);
			pThis->m_nPos += n;
			break;
		}
		const uint32_t nOffset = pThis->m_nPos - pThis->m_nBufferAt;
		if (nOffset >= pThis->m_nBuffered)
		{
			UINT nRead = 0;
			pThis->m_nBufferAt = pThis->m_nPos & ~(uint32_t) (sizeof s_Buffer - 1);
			pThis->m_nBuffered = 0;
			FIL *pFile = pThis->m_nBufferAt >= pThis->m_nTailAt ? &pThis->m_Tail : &pThis->m_File;
			if (   f_lseek (pFile, pThis->m_nBufferAt) != FR_OK
			    || f_read (pFile, s_Buffer, sizeof s_Buffer, &nRead) != FR_OK
			    || pThis->m_nPos - pThis->m_nBufferAt >= nRead)
			{
				s_pError = "it cannot be read";
				memset (p, 0, n);
				pThis->m_nPos = pThis->m_nSize;
				return 0;
			}
			pThis->m_nBuffered = nRead;
			continue;
		}
		const unsigned nNow = n < pThis->m_nBuffered - nOffset ? n : pThis->m_nBuffered - nOffset;
		memcpy (p, s_Buffer + nOffset, nNow);
		p += nNow;
		n -= nNow;
		pThis->m_nPos += nNow;
	}
	return nBytes;
}

int CFont::Skip (void *pParam, unsigned nBytes)
{
	CFont *pThis = (CFont *) pParam;
	if (nBytes > pThis->m_nSize - pThis->m_nPos) return 0;
	pThis->m_nPos += nBytes;
	return 1;
}

// Room for the samples, at Read's place in the file. Their address keeps to the file's
// sectors as their place does, so that the card's driver can put them there itself
short *CFont::Samples (void *pParam, unsigned nBytes)
{
	CFont *pThis = (CFont *) pParam;
	if (nBytes > pThis->m_nSize - pThis->m_nPos || pThis->m_nPos % 2 != 0)
	{
		pThis->m_nPos = pThis->m_nSize;		// (damaged: no more of it)
		return 0;
	}
	pThis->m_nSamplesAt = pThis->m_nPos;
	pThis->m_nSampleBytes = nBytes & ~1u;
	if (pThis->m_pMemory != 0) return (short *) (pThis->m_pMemory + pThis->m_nPos);
	uint8_t *p = (uint8_t *) CArena::Large ().Allocate ((size_t) nBytes + 512);
	if (p == 0)
	{
		s_bNoMemory = true;
		pThis->m_nSampleBytes = 0;
		pThis->m_nPos = pThis->m_nSize;
		return 0;
	}
	pThis->m_pSamples = p;
	return (short *) (p + pThis->m_nPos % 512);
}

bool CFont::Load (void)
{
	struct tsf_stream Stream = { this, Read, Skip, Samples };
	CFont *pWas = s_pLoading;
	s_pLoading = this;
	m_pSynth = tsf_load (&Stream);
	s_pLoading = pWas;
	if (m_pSynth == 0) return false;
	tsf_set_output (m_pSynth, TSF_STEREO_UNWEAVED, s_nSampleRate, 0);
	return true;
}

CFont *CFont::Get (unsigned n)
{
	CFont &rBuiltin = s_Font[0];
	if (!rBuiltin.m_bOpen)
	{
		rBuiltin.m_bOpen = true;
		rBuiltin.m_pMemory = BuiltinFont;
		rBuiltin.m_nSize = BuiltinFontEnd - BuiltinFont;
		rBuiltin.m_bReady = rBuiltin.Load ();
	}
	return n >= 1 && n <= MaxFonts && s_Font[n].m_bReady ? &s_Font[n] : &rBuiltin;
}

unsigned CFont::Open (const char *pPath)
{
	s_pError = "";
	s_bNoMemory = false;
	unsigned n = 1;
	while (n <= MaxFonts && s_Font[n].m_bOpen) n++;
	if (n > MaxFonts)
	{
		s_pError = "too many soundfonts";
		s_bNoMemory = true;		// (one not used can be given up for it)
		return 0;
	}
	CFont &rFont = s_Font[n];
	if (f_open (&rFont.m_File, pPath, FA_READ) != FR_OK)
	{
		s_pError = "it is not on the card";
		return 0;
	}
	rFont.m_bOpen = true;
	rFont.m_nSize = f_size (&rFont.m_File) < 0xFFFFF000 ? (uint32_t) f_size (&rFont.m_File) : 0;
	rFont.m_nTailAt = ~0u;
	uint32_t Head[3];			// a chunk's name, its size and (a list's) what it is
	auto Chunk = [&] (uint32_t nAt)
	{
		rFont.m_nPos = nAt < rFont.m_nSize ? nAt : rFont.m_nSize;
		return Read (&rFont, Head, sizeof Head) != 0;
	};
	rFont.m_nBufferAt = rFont.m_nBuffered = 0;
	if (!Chunk (0) || memcmp (&Head[0], "RIFF", 4) != 0 || memcmp (&Head[2], "sfbk", 4) != 0)
	{
		if (s_pError[0] == 0) s_pError = "it is no soundfont (SF2)";
	}
	else if (Head[1] > rFont.m_nSize - 8)	// (or a table's length could be anything)
	{
		s_pError = "a part of it is missing";
	}
	else
	{
		// What comes after the samples (none: all is read from the front)
		uint32_t nAt = 12;
		for (unsigned i = 0; i < 16 && Chunk (nAt); i++)
		{
			const uint32_t nNext = Head[1] < rFont.m_nSize - nAt ? nAt + 8 + Head[1] : rFont.m_nSize;
			if (memcmp (&Head[2], "sdta", 4) == 0)
			{
				rFont.m_nTailAt = nNext & ~(uint32_t) (sizeof s_Buffer - 1);
				break;
			}
			nAt = nNext;
		}
		rFont.m_Tail = rFont.m_File;	// (read only: its place, and the cluster that it is in)
		return n;
	}
	Close (n);
	return 0;
}

float CFont::Step (unsigned n, unsigned nBytes)
{
	if (!IsOpen (n)) return -1;
	CFont &rFont = s_Font[n];
	if (rFont.m_bReady) return 1;
	s_pError = "";
	s_bNoMemory = false;
	if (rFont.m_pSynth == 0)
	{
		const uint32_t nPos = f_tell (&rFont.m_Tail);
		if (rFont.m_nTailAt < rFont.m_nSize && nPos < rFont.m_nTailAt)
		{
			const uint32_t nLeft = rFont.m_nTailAt - nPos;
			if (f_lseek (&rFont.m_Tail, nPos + (nLeft < WalkBytes ? nLeft : WalkBytes)) == FR_OK) return 0;
			s_pError = "it cannot be read";
			return -1;
		}
		rFont.m_nPos = rFont.m_nBuffered = 0;
		if (rFont.Load () && rFont.m_pSamples != 0) return 0;
		if (s_bNoMemory) s_pError = "there is no memory for it";
		else if (s_pError[0] == 0) s_pError = "it is damaged, or its samples are compressed (SF3)";
		return -1;
	}
	const uint32_t nAt = rFont.m_nSamplesAt + rFont.m_nSamplesRead;
	uint32_t nNow = rFont.m_nSampleBytes - rFont.m_nSamplesRead;
	nBytes = nBytes < 1024 ? 1024 : nBytes & ~511u;
	if (nNow > nBytes) nNow = nBytes - nAt % 512;		// (then whole sectors)
	UINT nRead = 0;
	if (   nNow > 0
	    && (   f_lseek (&rFont.m_File, nAt) != FR_OK
		|| f_read (&rFont.m_File, (uint8_t *) rFont.m_pSynth->fontSamples + rFont.m_nSamplesRead, nNow, &nRead) != FR_OK
		|| nRead != nNow))
	{
		s_pError = "it cannot be read";
		return -1;
	}
	rFont.m_nSamplesRead += nNow;
	if (rFont.m_nSamplesRead < rFont.m_nSampleBytes) return (float) rFont.m_nSamplesRead / rFont.m_nSampleBytes * 0.999f;
	f_close (&rFont.m_File);
	__atomic_store_n (&rFont.m_bReady, true, __ATOMIC_RELEASE);
	return 1;
}

void CFont::Close (unsigned n)
{
	if (!IsOpen (n)) return;
	CFont &rFont = s_Font[n];
	if (!rFont.m_bReady) f_close (&rFont.m_File);
	rFont.m_bReady = false;
	if (rFont.m_pSynth != 0)
	{
		rFont.m_pSynth->fontSamples = 0;	// (its block starts before them)
		tsf_close (rFont.m_pSynth);
	}
	rFont.m_pSynth = 0;
	FontFree (rFont.m_pSamples);
	rFont.m_pSamples = 0;
	rFont.m_nSampleBytes = rFont.m_nSamplesRead = 0;
	while (rFont.m_pPool != 0)
	{
		uint8_t *pBefore = *(uint8_t **) rFont.m_pPool;
		CArena::Large ().Free (rFont.m_pPool);
		rFont.m_pPool = pBefore;
	}
	rFont.m_bOpen = false;
}

}
