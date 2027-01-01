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
	const bool bHole = pThis->m_nPos < pThis->m_nHoleAt + pThis->m_nHole && pThis->m_nPos + nBytes > pThis->m_nHoleAt && pThis->m_nHole > 0;
	if (nBytes > pThis->m_nSize - pThis->m_nPos || bHole)	// (past its end; or in what is not there)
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
			memcpy (p, pThis->m_pMemory + pThis->m_nPos - (pThis->m_nPos >= pThis->m_nHoleAt ? pThis->m_nHole : 0), n);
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
	if (pThis->m_pMemory != 0 && !pThis->m_bMade) return (short *) (pThis->m_pMemory + pThis->m_nPos);
	uint8_t *p = (uint8_t *) CArena::Large ().Allocate ((size_t) nBytes + 512);
	if (p == 0)
	{
		s_bNoMemory = true;
		pThis->m_nSampleBytes = 0;
		pThis->m_nPos = pThis->m_nSize;
		return 0;
	}
	pThis->m_pSamples = p;
	return (short *) (pThis->m_bMade ? p : p + pThis->m_nPos % 512);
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

// A place for one: 0, if there is none
CFont *CFont::Free (unsigned &rNumber)
{
	s_pError = "";
	s_bNoMemory = false;
	for (rNumber = 1; rNumber <= MaxFonts; rNumber++) if (!s_Font[rNumber].m_bOpen) return &s_Font[rNumber];
	rNumber = 0;
	s_pError = "too many soundfonts";
	s_bNoMemory = true;			// (one not used can be given up for it)
	return 0;
}

// One that is made

unsigned CFont::New (void)
{
	unsigned n;
	CFont *pFont = Free (n);
	if (pFont != 0) pFont->m_bOpen = pFont->m_bMade = true;
	return n;
}

bool CFont::Image (unsigned n, const uint8_t *pImage, uint32_t nSize, uint32_t nHoleAt, uint32_t nHole)
{
	s_pError = "";
	s_bNoMemory = false;
	if (!IsOpen (n) || !s_Font[n].m_bMade || s_Font[n].m_pSynth != 0 || nHoleAt > nSize || nHole > ~0u - nSize - 1024) return false;
	CFont &rFont = s_Font[n];
	rFont.m_pMemory = pImage;
	rFont.m_nSize = nSize + nHole;
	rFont.m_nHoleAt = nHoleAt;
	rFont.m_nHole = nHole;
	rFont.m_nPos = 0;
	const bool bOK = rFont.Load () && rFont.m_pSamples != 0;
	rFont.m_pMemory = 0;			// (it is the caller's)
	if (!bOK) s_pError = s_bNoMemory ? "there is no memory for it" : "no soundfont can be made of it";
	return bOK;
}

bool CFont::Part (unsigned n, const char *pPath, const TPart &rPart)
{
	s_pError = "";
	s_bNoMemory = false;
	if (!IsOpen (n) || !s_Font[n].m_bMade || s_Font[n].m_bReady || s_Font[n].m_pSamples == 0) return false;
	CFont &rFont = s_Font[n];
	if (rFont.m_bFile) f_close (&rFont.m_File);
	rFont.m_bFile = false;
	const uint32_t nMost = rFont.m_nSampleBytes / 2;
	auto Fits = [&] (int32_t nTo) { return (uint32_t) nTo <= nMost && rPart.nFrames <= nMost - (uint32_t) nTo; };
	if (   rPart.nFormat < 1 || rPart.nFormat > 5 || rPart.nChannels < 1 || rPart.nChannels > 64
	    || rPart.nTo < 0 || !Fits (rPart.nTo) || (rPart.nToRight >= 0 && !Fits (rPart.nToRight)))
	{
		s_pError = "it is damaged";
		return false;
	}
	if (f_open (&rFont.m_File, pPath, FA_READ) != FR_OK)
	{
		s_pError = "it is not on the card";
		return false;
	}
	rFont.m_bFile = true;
	rFont.m_Part = rPart;
	rFont.m_nFramesRead = 0;
	return true;
}

// Of the part, about nBytes of its file: from any form of sample to 16 bits
float CFont::StepPart (unsigned nBytes)
{
	const TPart &r = m_Part;
	const unsigned nSample = r.nFormat == 5 ? 4 : r.nFormat, nFrame = nSample * r.nChannels;
	short *const pTo = m_pSynth->fontSamples;
	auto Value = [&] (const uint8_t *p) -> short
	{
		switch (r.nFormat)
		{
		case 1:	return (short) ((p[0] - 128) * 256);	// (8 bits have no sign)
		case 2:	return (short) (p[0] | p[1] << 8);
		case 3:	return (short) (p[1] | p[2] << 8);
		case 4:	return (short) (p[2] | p[3] << 8);
		}
		float f;
		memcpy (&f, p, sizeof f);
		return (short) (f > -1.0f ? (f < 1.0f ? f * 32767.0f : 32767.0f) : -32767.0f);	// (no number: -32767)
	};
	for (unsigned nDone = 0; nDone < nBytes && m_nFramesRead < r.nFrames;)
	{
		const uint32_t nAt = r.nAt + m_nFramesRead * nFrame, nLeft = r.nFrames - m_nFramesRead;
		uint32_t nFrames = (sizeof s_Buffer - nAt % 512) / nFrame;
		if (nFrames == 0) nFrames = sizeof s_Buffer / nFrame;
		if (nFrames > nLeft) nFrames = nLeft;
		UINT nRead = 0;
		if (   (f_tell (&m_File) != nAt && f_lseek (&m_File, nAt) != FR_OK)
		    || f_read (&m_File, s_Buffer, nFrames * nFrame, &nRead) != FR_OK || nRead != nFrames * nFrame)
		{
			s_pError = "it cannot be read";
			return -1;
		}
		for (unsigned c = 0; c < (r.nToRight >= 0 ? 2u : 1u); c++)
		{
			short *p = pTo + (c == 0 ? r.nTo : r.nToRight) + (r.bReversed ? r.nFrames - 1 - m_nFramesRead : m_nFramesRead);
			const uint8_t *pFrom = s_Buffer + (c < r.nChannels ? c * nSample : 0);
			for (unsigned k = 0; k < nFrames; k++, pFrom += nFrame) *p = Value (pFrom), p += r.bReversed ? -1 : 1;
		}
		m_nFramesRead += nFrames;
		nDone += nFrames * nFrame;
	}
	if (m_nFramesRead < r.nFrames) return (float) m_nFramesRead / r.nFrames * 0.999f;
	const uint32_t nMost = m_nSampleBytes / 2;
	for (unsigned c = 0; c < 2; c++)
	{
		const int32_t nEnd = c == 0 ? r.nTo : r.nToRight;
		for (unsigned k = 0; nEnd >= 0 && k < After && nEnd + r.nFrames + k < nMost; k++) pTo[nEnd + r.nFrames + k] = 0;
	}
	f_close (&m_File);
	m_bFile = false;
	return 1;
}

bool CFont::Made (unsigned n)
{
	if (!IsOpen (n) || !s_Font[n].m_bMade || s_Font[n].m_bFile || s_Font[n].m_pSamples == 0) return false;
	__atomic_store_n (&s_Font[n].m_bReady, true, __ATOMIC_RELEASE);
	return true;
}

// One of the card's

unsigned CFont::Open (const char *pPath)
{
	unsigned n;
	CFont *pFont = Free (n);
	if (pFont == 0) return 0;
	CFont &rFont = *pFont;
	if (f_open (&rFont.m_File, pPath, FA_READ) != FR_OK)
	{
		s_pError = "it is not on the card";
		return 0;
	}
	rFont.m_bOpen = rFont.m_bFile = true;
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
	if (rFont.m_bMade)
	{
		if (rFont.m_bFile) return rFont.StepPart (nBytes);
		s_pError = "it has no part";
		return -1;
	}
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
	rFont.m_bFile = false;
	__atomic_store_n (&rFont.m_bReady, true, __ATOMIC_RELEASE);
	return 1;
}

void CFont::Close (unsigned n)
{
	if (!IsOpen (n)) return;
	CFont &rFont = s_Font[n];
	if (rFont.m_bFile) f_close (&rFont.m_File);
	rFont.m_bReady = rFont.m_bFile = rFont.m_bMade = false;
	rFont.m_nHoleAt = rFont.m_nHole = 0;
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
