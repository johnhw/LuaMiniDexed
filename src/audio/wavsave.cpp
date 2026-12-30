//
// wavsave.cpp
//
// MiniDexed - Dexed FM synthesizer for bare metal Raspberry Pi
// Copyright (C) 2026  The MiniDexed Team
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
#include "wavsave.h"
#include <string.h>

// The subformats of WAVE_FORMAT_EXTENSIBLE (more than 2 channels): the
// format's tag, then this GUID's remaining 14 bytes
static const uint8_t s_GUIDTail[14] =
	{ 0x00, 0x00, 0x00, 0x00, 0x10, 0x00, 0x80, 0x00, 0x00, 0xAA, 0x00, 0x38, 0x9B, 0x71 };

static const unsigned FormatPCM = 1;
static const unsigned FormatIEEEFloat = 3;
static const unsigned FormatExtensible = 0xFFFE;

static uint8_t *Put4CC (uint8_t *p, const char *pCode)
{
	memcpy (p, pCode, 4);
	return p + 4;
}

static uint8_t *Put16 (uint8_t *p, unsigned n)
{
	p[0] = (uint8_t) n;
	p[1] = (uint8_t) (n >> 8);
	return p + 2;
}

static uint8_t *Put32 (uint8_t *p, uint32_t n)
{
	p[0] = (uint8_t) n;
	p[1] = (uint8_t) (n >> 8);
	p[2] = (uint8_t) (n >> 16);
	p[3] = (uint8_t) (n >> 24);
	return p + 4;
}

CWavSave::CWavSave (void)
:	m_nChannels (0),
	m_nSampleRate (0),
	m_bUnsaid (false),
	m_bBroadcast (false),
	m_Format (FormatFloat32),
	m_pStaging (0),
	m_nStagingBytes (0),
	m_nFileBytes (0),
	m_nBytesDone (0),
	m_nPiece (0),
	m_nSampleInPiece (0),
	m_bFailed (false),
	m_nClips (0),
	m_nRandom (0x12345678)
{
	m_pPiece[0] = m_pPiece[1] = 0;
	memset (&m_Broadcast, 0, sizeof m_Broadcast);
	m_nPieceSamples[0] = m_nPieceSamples[1] = 0;
}

// A string into a fixed field of n bytes (the rest left zero)
static uint8_t *PutText (uint8_t *p, const char *pText, size_t n)
{
	size_t nLen = strlen (pText);
	memcpy (p, pText, nLen < n ? nLen : n);
	return p + n;
}

void CWavSave::MakeHeader (uint8_t *pHeader, unsigned nChannels, unsigned nSampleRate,
			   TFormat Format, uint64_t nFrames, const TBroadcast *pBroadcast)
{
	unsigned nBits = Format == FormatPCM16 ? 16 : 32;
	unsigned nBlockAlign = nChannels * nBits / 8;
	uint32_t nDataBytes = (uint32_t) (nFrames * nBlockAlign);
	bool bFloat = Format == FormatFloat32;
	bool bExtensible = nChannels > 2;

	memset (pHeader, 0, HeaderBytes);
	uint8_t *p = pHeader;
	p = Put4CC (p, "RIFF");
	p = Put32 (p, HeaderBytes - 8 + nDataBytes);
	p = Put4CC (p, "WAVE");

	p = Put4CC (p, "fmt ");
	p = Put32 (p, bExtensible ? 40 : bFloat ? 18 : 16);
	p = Put16 (p, bExtensible ? FormatExtensible : bFloat ? FormatIEEEFloat : FormatPCM);
	p = Put16 (p, nChannels);
	p = Put32 (p, nSampleRate);
	p = Put32 (p, nSampleRate * nBlockAlign);
	p = Put16 (p, nBlockAlign);
	p = Put16 (p, nBits);
	if (bExtensible)
	{
		p = Put16 (p, 22);		// the extension's size
		p = Put16 (p, nBits);		// valid bits
		p = Put32 (p, 0);		// no speaker positions: the channels are TGs
		p = Put16 (p, bFloat ? FormatIEEEFloat : FormatPCM);
		memcpy (p, s_GUIDTail, sizeof s_GUIDTail);
		p += sizeof s_GUIDTail;
	}
	else if (bFloat)
	{
		p = Put16 (p, 0);		// no extension
	}

	if (bFloat)				// (every format but PCM has one)
	{
		p = Put4CC (p, "fact");
		p = Put32 (p, 4);
		p = Put32 (p, (uint32_t) nFrames);
	}

	if (pBroadcast != 0)			// 602 bytes, version 1, no coding history
	{
		p = Put4CC (p, "bext");
		p = Put32 (p, 602);
		uint8_t *pChunk = p;
		p = PutText (p, pBroadcast->Description, 256);
		p = PutText (p, pBroadcast->Originator, 32);
		p = PutText (p, pBroadcast->OriginatorReference, 32);
		p = PutText (p, pBroadcast->Date, 10);
		p = PutText (p, pBroadcast->Time, 8);
		p = Put32 (p, (uint32_t) pBroadcast->nTimeReference);
		p = Put32 (p, (uint32_t) (pBroadcast->nTimeReference >> 32));
		p = Put16 (p, 1);		// the version
		p = pChunk + 602;		// (the UMID and the reserved bytes: zeros)
	}

	// JUNK to the header's end, less the data chunk's own 8 bytes
	unsigned nUsed = (unsigned) (p - pHeader);
	p = Put4CC (p, "JUNK");
	p = Put32 (p, HeaderBytes - nUsed - 16);
	p = pHeader + HeaderBytes - 8;
	p = Put4CC (p, "data");
	Put32 (p, nDataBytes);
}

static uint32_t Get32 (const uint8_t *p)
{
	return p[0] | p[1] << 8 | p[2] << 16 | (uint32_t) p[3] << 24;
}

static const unsigned FormatAt = 12;			// (the chunk "fmt ")
static const unsigned DataSizeAt = CWavSave::HeaderBytes - 4;

bool CWavSave::ReadHeader (const uint8_t *pHeader, THeader *pSays)
{
	const uint8_t *pFormat = pHeader + FormatAt + 8;
	const uint32_t nFormat = Get32 (pFormat - 4);
	if (   memcmp (pHeader, "RIFF", 4) != 0 || memcmp (pHeader + 8, "WAVEfmt ", 8) != 0
	    || memcmp (pHeader + DataSizeAt - 4, "data", 4) != 0
	    || (nFormat != 16 && nFormat != 18 && nFormat != 40))
	{
		return false;
	}
	const unsigned nChannels = Get32 (pFormat) >> 16, nBits = Get32 (pFormat + 12) >> 16;
	pSays->nRate = Get32 (pFormat + 4);
	pSays->nFrameBytes = Get32 (pFormat + 12) & 0xFFFF;
	pSays->nDataBytes = Get32 (pHeader + DataSizeAt);

	return pSays->nFrameBytes != 0 && pSays->nFrameBytes == nChannels * nBits / 8;
}

bool CWavSave::SetFrames (uint8_t *pHeader, uint32_t nFrames)
{
	THeader Says;
	if (!ReadHeader (pHeader, &Says))
	{
		return false;
	}
	uint8_t Was[HeaderBytes];
	memcpy (Was, pHeader, HeaderBytes);
	const uint32_t nDataBytes = nFrames * Says.nFrameBytes;
	Put32 (pHeader + 4, HeaderBytes - 8 + nDataBytes);
	uint8_t *pNext = pHeader + FormatAt + 8 + Get32 (pHeader + FormatAt + 4);
	if (memcmp (pNext, "fact", 4) == 0)
	{
		Put32 (pNext + 8, nFrames);
	}
	Put32 (pHeader + DataSizeAt, nDataBytes);

	return memcmp (Was, pHeader, HeaderBytes) != 0;
}

bool CWavSave::Begin (const float *pPiece0, size_t nFrames0, const float *pPiece1, size_t nFrames1,
		      unsigned nChannels, unsigned nSampleRate, TFormat Format,
		      uint8_t *pStaging, size_t nStagingBytes, const TBroadcast *pBroadcast, bool bUnsaid)
{
	if (   nChannels == 0 || nChannels > 32 || nSampleRate == 0 || Format >= FormatUnknown
	    || pStaging == 0 || nStagingBytes < HeaderBytes || nStagingBytes % SectorBytes != 0
	    || (pPiece0 == 0 && nFrames0 != 0) || (pPiece1 == 0 && nFrames1 != 0))
	{
		return false;
	}
	m_Format = Format;
	m_bUnsaid = bUnsaid;
	m_bBroadcast = pBroadcast != 0;
	if (m_bBroadcast)
	{
		m_Broadcast = *pBroadcast;
	}
	uint64_t nFrames = (uint64_t) nFrames0 + nFrames1;
	uint64_t nDataBytes = nFrames * nChannels * SampleBytes ();
	if (HeaderBytes + nDataBytes > 0xFFFFFFFFu)
	{
		return false;
	}

	m_pPiece[0] = pPiece0;
	m_nPieceSamples[0] = (uint64_t) nFrames0 * nChannels;
	m_pPiece[1] = pPiece1;
	m_nPieceSamples[1] = (uint64_t) nFrames1 * nChannels;
	m_nChannels = nChannels;
	m_nSampleRate = nSampleRate;
	m_pStaging = pStaging;
	m_nStagingBytes = nStagingBytes;
	m_nFileBytes = HeaderBytes + nDataBytes;
	m_nBytesDone = 0;
	m_nPiece = 0;
	m_nSampleInPiece = 0;
	m_bFailed = false;
	m_nClips = 0;
	m_nRandom = 0x12345678;

	return true;
}

int CWavSave::Step (CRecordSink *pSink)
{
	if (m_bFailed || pSink == 0)
	{
		m_bFailed = true;
		return -1;
	}
	uint64_t nWriteBytes = GetWriteBytes ();
	if (m_nBytesDone >= nWriteBytes)
	{
		return 0;
	}

	size_t nBytes = 0;
	if (m_nBytesDone == 0)
	{
		MakeHeader (m_pStaging, m_nChannels, m_nSampleRate, m_Format,
			    m_bUnsaid ? 0 : (m_nPieceSamples[0] + m_nPieceSamples[1]) / m_nChannels,
			    m_bBroadcast ? &m_Broadcast : 0);
		nBytes = HeaderBytes;
	}
	// the samples (the staging buffer and the header are whole samples)
	size_t nRoom = (m_nStagingBytes - nBytes) / SampleBytes ();
	nBytes += Fill (m_pStaging + nBytes, nRoom) * SampleBytes ();

	// the last write: zeros to the sector's end
	uint64_t nLeft = nWriteBytes - m_nBytesDone;
	if (nBytes < m_nStagingBytes && nBytes < nLeft)
	{
		size_t nPad = (size_t) (nLeft < m_nStagingBytes ? nLeft : m_nStagingBytes) - nBytes;
		memset (m_pStaging + nBytes, 0, nPad);
		nBytes += nPad;
	}

	if (!pSink->Write (m_pStaging, nBytes))
	{
		m_bFailed = true;
		return -1;
	}
	m_nBytesDone += nBytes;

	return m_nBytesDone < nWriteBytes ? 1 : 0;
}

const uint8_t *CWavSave::HeaderSoFar (void)
{
	const uint64_t nAll = (m_nPieceSamples[0] + m_nPieceSamples[1]) / m_nChannels;
	const uint64_t nSound = m_nBytesDone > HeaderBytes ? m_nBytesDone - HeaderBytes : 0;
	const uint64_t nFrames = nSound / (m_nChannels * SampleBytes ());
	MakeHeader (m_pStaging, m_nChannels, m_nSampleRate, m_Format, nFrames < nAll ? nFrames : nAll,
		    m_bBroadcast ? &m_Broadcast : 0);

	return m_pStaging;
}

size_t CWavSave::Fill (uint8_t *pTo, size_t nSamples)
{
	size_t nDone = 0;
	while (nDone < nSamples && m_nPiece < 2)
	{
		uint64_t nLeft = m_nPieceSamples[m_nPiece] - m_nSampleInPiece;
		if (nLeft == 0)
		{
			m_nPiece++;
			m_nSampleInPiece = 0;
			continue;
		}
		size_t nRun = nSamples - nDone;
		if (nRun > nLeft)
		{
			nRun = (size_t) nLeft;
		}
		const float *pFrom = m_pPiece[m_nPiece] + m_nSampleInPiece;
		Convert (pTo + nDone * SampleBytes (), pFrom, nRun);
		m_nSampleInPiece += nRun;
		nDone += nRun;
	}

	return nDone;
}

void CWavSave::Convert (uint8_t *pTo, const float *pFrom, size_t nSamples)
{
	if (m_Format == FormatFloat32)
	{
		memcpy (pTo, pFrom, nSamples * 4);	// (little-endian, as WAV)
		return;
	}
	for (size_t i = 0; i < nSamples; i++)
	{
		int16_t n = ToPCM16 (pFrom[i]);
		pTo[2*i] = (uint8_t) n;
		pTo[2*i + 1] = (uint8_t) ((uint16_t) n >> 8);
	}
}

// TPDF dither: two uniform randoms of one step each, so the error is the
// same whatever the signal (no distortion of quiet notes' tails)
int16_t CWavSave::ToPCM16 (float fSample)
{
	uint32_t r = m_nRandom;
	r ^= r << 13; r ^= r >> 17; r ^= r << 5;
	uint32_t r2 = r;
	r2 ^= r2 << 13; r2 ^= r2 >> 17; r2 ^= r2 << 5;
	m_nRandom = r2;
	float fDither = ((float) (r >> 8) + (float) (r2 >> 8)) * (1.0f / 16777216.0f) - 1.0f;

	float f = fSample * 32768.0f + fDither;
	if (f >= 32767.5f)
	{
		m_nClips++;
		return 32767;
	}
	if (f <= -32768.5f)
	{
		m_nClips++;
		return -32768;
	}
	// to the nearest step (f is between -32768.5 and 32767.5 here)
	int n = (int) (f + 32768.5f) - 32768;
	return (int16_t) n;
}
