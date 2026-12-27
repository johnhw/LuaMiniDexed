//
// wavsave.h
//
// A recording (CRecorder's pieces) written out as a WAV file, a piece at a
// time, so the main loop can do other things between pieces
// (notes/recording.md). 32-bit float as recorded, or 16-bit PCM converted
// as it is written (TPDF dither; what is over full scale clipped and
// counted). The header fills the first 512-byte sector exactly (a JUNK
// chunk pads it), so the samples start on a sector and every write of
// them is whole sectors, straight to the card.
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
#ifndef _wavsave_h
#define _wavsave_h

#include <stddef.h>
#include <stdint.h>

// Where the file's bytes go: whole sectors, in order (the last padded
// with zeros past the file's end)
class CRecordSink
{
public:
	virtual ~CRecordSink (void) {}
	virtual bool Write (const void *pData, size_t nBytes) = 0;
};

class CWavSave
{
public:
	enum TFormat
	{
		FormatFloat32,
		FormatPCM16,
		FormatUnknown
	};

	static const unsigned SectorBytes = 512;
	static const unsigned HeaderBytes = 2 * SectorBytes;	// (room for bext)

	// Broadcast WAV's bext chunk (EBU Tech 3285, version 1): where the file
	// sits in time (a DAW places it there), and who made it. Strings are
	// cut to the chunk's fields; empty ones are left zero.
	struct TBroadcast
	{
		char Description[257];
		char Originator[33];
		char OriginatorReference[33];
		char Date[11];			// yyyy-mm-dd, or empty
		char Time[9];			// hh:mm:ss, or empty
		uint64_t nTimeReference;	// the first sample, in samples since a start
	};

	CWavSave (void);

	// The samples: up to two pieces in order (pPiece1 0 for none), of
	// nChannels interleaved. pStaging: the caller's buffer for each write,
	// a multiple of SectorBytes (at least HeaderBytes). pBroadcast: a bext
	// chunk, or 0 for none. false if the file would be over WAV's 4 GB, or
	// an argument is wrong.
	bool Begin (const float *pPiece0, size_t nFrames0, const float *pPiece1, size_t nFrames1,
		    unsigned nChannels, unsigned nSampleRate, TFormat Format,
		    uint8_t *pStaging, size_t nStagingBytes, const TBroadcast *pBroadcast = 0);

	// The most frames a file of floats may have
	static size_t MostFrames (unsigned nChannels)
	{
		return (0xFFFFFFFFu - HeaderBytes) / (nChannels * 4);
	}

	// The file's size (the header and the samples), and what is written:
	// that rounded up to a whole sector
	uint64_t GetFileBytes (void) const	{ return m_nFileBytes; }
	uint64_t GetWriteBytes (void) const	{ return (m_nFileBytes + SectorBytes - 1) / SectorBytes * SectorBytes; }
	uint64_t GetBytesDone (void) const	{ return m_nBytesDone; }

	// One write of up to the staging buffer: 1 if there is more, 0 if the
	// file is all written, -1 if the sink failed (and from then on)
	int Step (CRecordSink *pSink);

	unsigned GetClips (void) const		{ return m_nClips; }	// 16-bit: samples clipped

	// The header: HeaderBytes at pHeader, for nFrames frames of samples
	static void MakeHeader (uint8_t *pHeader, unsigned nChannels, unsigned nSampleRate,
				TFormat Format, uint64_t nFrames, const TBroadcast *pBroadcast = 0);

	// A header of MakeHeader's as a file has it whose writing was cut: false, if it is none. It says how long the sound is
	// in three places, two of them in its first sector, which is written first: they may be of two times
	struct THeader
	{
		unsigned nRate, nAlign;		// (nAlign: a frame's bytes)
		bool bEmpty;			// it says that there is no sound
		uint64_t nFrames;		// the fewest that any of them says, and that a file of nFileBytes has
	};
	static bool ReadHeader (const uint8_t *pHeader, uint64_t nFileBytes, THeader *pInfo);
	// All of them made nFrames; the rest stays as it is. Whether that changed anything
	static bool SetFrames (uint8_t *pHeader, uint64_t nFrames);

	// The samples as they are in a file, from one that Begin was not called for (core/takewriter.h:
	// written while it is recorded). Start: the clips counted, and the dither, from the beginning
	void Start (TFormat Format)		{ m_Format = Format; m_nClips = 0; m_nRandom = 0x12345678; }
	void Convert (uint8_t *pTo, const float *pFrom, size_t nSamples);
	static unsigned SampleBytes (TFormat Format)	{ return Format == FormatPCM16 ? 2 : 4; }

private:
	unsigned SampleBytes (void) const	{ return SampleBytes (m_Format); }
	// Converts up to nSamples into pTo; the samples taken
	size_t Fill (uint8_t *pTo, size_t nSamples);
	int16_t ToPCM16 (float fSample);

private:
	const float *m_pPiece[2];
	uint64_t m_nPieceSamples[2];
	unsigned m_nChannels;
	unsigned m_nSampleRate;
	bool m_bBroadcast;
	TBroadcast m_Broadcast;
	TFormat m_Format;
	uint8_t *m_pStaging;
	size_t m_nStagingBytes;

	uint64_t m_nFileBytes;
	uint64_t m_nBytesDone;
	unsigned m_nPiece;			// where Fill is: the piece and the sample in it
	uint64_t m_nSampleInPiece;
	bool m_bFailed;
	unsigned m_nClips;
	uint32_t m_nRandom;			// the dither's (xorshift32)
};

#endif
