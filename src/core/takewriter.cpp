//
// takewriter.cpp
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
#include "takewriter.h"
#include <circle/logger.h>
#include <stdio.h>
#include <string.h>
#include <new>

LOGMODULE ("take");

const char CTakeWriter::UnfinishedName[] = "recording-unfinished.txt";

CTakeWriter::CTakeWriter (CRecorder *pRecorder)
:	m_pRecorder (pRecorder),
	m_Format (CWavSave::FormatFloat32),
	m_nChannels (2),
	m_nRate (48000),
	m_nFrameBytes (8),
	m_pMemory (0),
	m_pPiece (0),
	m_State (StateNone),
	m_bAbort (false),
	m_nTo (0),
	m_bMend (false),
	m_bInStep (false),
	m_Phase (PhaseOpen),
	m_bLaying (false),
	m_nError (0),
	m_nFrom (0),
	m_nPos (0),
	m_nMost (0),
	m_nSaid (0)
{
	m_Path[0] = m_Unfinished[0] = '\0';
}

CTakeWriter::~CTakeWriter (void)
{
	delete [] m_pMemory;
}

// The note's path, on the volume of a path ("SD:/a/b.wav")
static bool NotePath (char *pTo, size_t nSize, const char *pPath)
{
	const char *pColon = strchr (pPath, ':');
	if (pColon == 0 || (size_t) (pColon - pPath) + 3 + sizeof CTakeWriter::UnfinishedName > nSize)
	{
		return false;
	}
	const size_t n = pColon - pPath + 1;
	memcpy (pTo, pPath, n);
	pTo[n] = '/';
	strcpy (pTo + n + 1, CTakeWriter::UnfinishedName);

	return true;
}

int CTakeWriter::Begin (const char *pPath, CWavSave::TFormat Format, unsigned nChannels, unsigned nSampleRate,
			uint64_t nFrom, uint64_t nTo, const CWavSave::TBroadcast *pBroadcast)
{
	if (IsRunning ())
	{
		return -101;			// (CRecording::ErrorBusy)
	}
	if (   pPath == 0 || strlen (pPath) >= sizeof m_Path || pBroadcast == 0 || Format >= CWavSave::FormatUnknown
	    || nChannels == 0 || nSampleRate == 0 || nTo <= nFrom || !m_pRecorder->IsLoop ()
	    || PieceBytes % (nChannels * CWavSave::SampleBytes (Format)) != 0
	    || !NotePath (m_Unfinished, sizeof m_Unfinished, pPath))
	{
		return -102;			// (ErrorFormat)
	}
	if (m_pMemory == 0)			// (made once, kept)
	{
		m_pMemory = new (std::nothrow) uint8_t[2 * PieceBytes];
		if (m_pMemory == 0)
		{
			return -103;		// (ErrorMemory)
		}
		m_pPiece = (uint8_t *) (((uintptr_t) m_pMemory + PieceBytes - 1) & ~(uintptr_t) (PieceBytes - 1));
	}
	strcpy (m_Path, pPath);
	m_Broadcast = *pBroadcast;
	m_Format = Format;
	m_nChannels = nChannels;
	m_nRate = nSampleRate;
	m_nFrameBytes = nChannels * CWavSave::SampleBytes (Format);
	m_Wav.Start (Format);
	m_nFrom = m_nPos = nFrom;
	m_nTo = nTo;
	// (whole pieces after the header, so that the last is whole sectors too)
	m_nMost = nFrom + (0xFFFFFFFFu - PieceBytes) / PieceBytes * (PieceBytes / m_nFrameBytes);
	m_nSaid = 0;
	m_nError = 0;
	m_bAbort = m_bMend = m_bLaying = false;
	m_Phase = PhaseOpen;
	m_State = StateRunning;

	return 0;
}

int CTakeWriter::BeginMend (const char *pVolume)
{
	if (IsRunning ())
	{
		return -101;
	}
	if (pVolume == 0 || !NotePath (m_Unfinished, sizeof m_Unfinished, pVolume))
	{
		return -102;
	}
	m_Path[0] = '\0';
	m_nFrom = m_nPos = m_nSaid = 0;
	m_nTo = Open;
	m_nError = 0;
	m_bAbort = false;
	m_bMend = true;
	m_State = StateRunning;

	return 0;
}

void CTakeWriter::EndAt (uint64_t nTo)
{
	if (IsRunning () && nTo < m_nTo)
	{
		m_nTo = nTo > m_nFrom ? nTo : m_nFrom;
	}
}

uint64_t CTakeWriter::GetBytesAsked (void) const
{
	return m_nTo == Open ? 0 : CWavSave::HeaderBytes + (m_nTo - m_nFrom) * m_nFrameBytes;
}

bool CTakeWriter::Step (void)
{
	if (!IsRunning () || m_bInStep)
	{
		return false;
	}
	m_bInStep = true;
	const bool bMore = m_bMend ? Mend () : Work ();
	m_bInStep = false;

	return bMore;
}

// STEPS: 1 a note names the file, 2 room and a header of 0 frames, 3 sound, 4 now and then the header (its first sector, then the one that has data), 5 its end, 6 the note goes; cut after 2: Mend at the next start; retry: another file, not over a note that is there
bool CTakeWriter::Work (void)
{
	if (m_bAbort)
	{
		m_nError = Discard ();
		m_State = StateAborted;
		return false;
	}

	int r;
	switch (m_Phase)
	{
	case PhaseOpen:
		r = MakeNote ();		// (no take without it: a power cut would cost 16 MB of the volume)
		if (r != 0)
		{
			return Fail (r);
		}
		r = m_File.Open (m_Path);
		if (r != FR_OK)
		{
			RemoveNote ();
			return Fail (-r);
		}
		m_Phase = PhaseLay;
		return true;

	// The first of it, its header written before the folder says that there is a file: what was on the card
	// before is never taken for sound
	case PhaseLay:
		r = m_File.Grow ();
		if (r < 0)
		{
			return Fail (r);
		}
		if (m_File.GetGrown () < CWavSave::HeaderBytes)
		{
			return m_File.IsFull () ? Fail (ErrorRoom) : true;
		}
		CWavSave::MakeHeader (m_pPiece, m_nChannels, m_nRate, m_Format, 0, &m_Broadcast);
		if (!m_File.Write (m_pPiece, CWavSave::HeaderBytes))
		{
			return Fail (ErrorWrite);
		}
		r = m_File.Sync ();
		if (r != FR_OK)
		{
			return Fail (-r);
		}
		m_Phase = PhaseWrite;
		return true;

	case PhaseWrite:
		break;
	}

	// How far it goes, as is known now
	const uint64_t nEnd = m_nTo < m_nMost ? m_nTo : m_nMost;
	if (m_nPos >= nEnd)
	{
		return Finish (nEnd < m_nTo ? ErrorLength : 0);
	}
	if (!m_pRecorder->Holds (m_nPos))
	{
		return Finish (ErrorSlow);
	}
	const uint64_t nLeft = nEnd - m_nPos;
	const uint64_t nTotal = m_pRecorder->GetTotalFrames ();
	const uint64_t nThere = nTotal > m_nPos ? nTotal - m_nPos : 0;
	const size_t nPiece = PieceBytes / m_nFrameBytes;
	const size_t nNext = nLeft < nPiece ? (size_t) nLeft : nPiece;
	const uint64_t nNextBytes = (nNext * m_nFrameBytes + CGrowFile::SectorBytes - 1)
				    / CGrowFile::SectorBytes * CGrowFile::SectorBytes;

	// Room ahead: so much at least, and no more than the end asks for
	const uint64_t nAhead = m_File.GetGrown () - m_File.GetWritten ();
	const uint64_t nNeed = m_nTo == Open ? ~0ull : nLeft * m_nFrameBytes;
	if (nAhead < LowBytes) m_bLaying = true;
	if (nAhead >= HighBytes || nAhead >= nNeed || !m_File.CanGrow ()) m_bLaying = false;

	const bool bWrite = nThere >= nNext && m_File.GetRoom () >= nNextBytes;
	if (bWrite && !WritePiece (nNext))
	{
		// (the loop came round as it was read, or the card failed)
		return m_pRecorder->Holds (m_nPos) ? Fail (ErrorWrite) : Finish (ErrorSlow);
	}
	if (m_bLaying)
	{
		r = m_File.Grow ();
		if (r < 0)
		{
			return Fail (r);
		}
	}
	// (the folder told once all is laid out, or as soon as there is nowhere to write)
	if (   !m_File.IsSynced ()
	    && (!m_bLaying || m_File.GetRoom () < nNextBytes))
	{
		r = m_File.Sync ();
		if (r != FR_OK)
		{
			return Fail (-r);
		}
	}
	else if (!bWrite && !m_bLaying && nThere >= nNext)
	{
		return Finish (ErrorRoom);	// (nothing more to have: the volume is full)
	}
	// (after a second, two, four, and so on up to every HeaderSeconds)
	const uint64_t nEvery = (uint64_t) HeaderSeconds * m_nRate;
	const uint64_t nWait = m_nSaid == 0 ? m_nRate : m_nSaid < nEvery ? m_nSaid : nEvery;
	if (GetFrames () >= m_nSaid + nWait && !Header (GetFrames ()))
	{
		return Fail (ErrorWrite);
	}

	return bWrite || m_bLaying;
}

// nFrames from the loop to the file; the last of a take is filled up to a sector
bool CTakeWriter::WritePiece (size_t nFrames)
{
	size_t nDone = 0;
	while (nDone < nFrames)
	{
		const float *pSamples = 0;
		const size_t n = m_pRecorder->GetSpan (m_nPos + nDone, nFrames - nDone, &pSamples);
		if (n == 0)
		{
			return false;
		}
		m_Wav.Convert (m_pPiece + nDone * m_nFrameBytes, pSamples, n * m_nChannels);
		nDone += n;
	}
	if (!m_pRecorder->Holds (m_nPos))
	{
		return false;
	}
	size_t nBytes = nFrames * m_nFrameBytes;
	while (nBytes % CGrowFile::SectorBytes != 0) m_pPiece[nBytes++] = 0;
	if (!m_File.Write (m_pPiece, nBytes))
	{
		return false;
	}
	m_nPos += nFrames;

	return true;
}

bool CTakeWriter::Header (uint64_t nFrames)
{
	uint8_t Header[CWavSave::HeaderBytes] __attribute__ ((aligned (64)));
	CWavSave::MakeHeader (Header, m_nChannels, m_nRate, m_Format, nFrames, &m_Broadcast);
	if (!m_File.WriteStart (Header))
	{
		return false;
	}
	m_nSaid = nFrames;

	return true;
}

// The file ends with what is written (nError: before it was asked to)
bool CTakeWriter::Finish (int nError)
{
	if (m_nPos == m_nFrom)			// (nothing in it: no file)
	{
		const int r = Discard ();
		m_nError = r != 0 ? r : nError != 0 ? nError : ErrorNothing;
		m_State = StateFailed;
		return false;
	}
	if (!Header (GetFrames ()))
	{
		return Fail (ErrorWrite);
	}
	const FRESULT r = m_File.End (GetBytes ());
	if (r != FR_OK)
	{
		return Fail (-(int) r);
	}
	RemoveNote ();
	m_nError = nError;
	m_State = StateDone;

	return false;
}

// What there is of it stays, if anything does: the header says how much. (The note stays too, for a mend: the
// tail may be there still)
bool CTakeWriter::Fail (int nError)
{
	if (m_File.IsOpen ())
	{
		if (m_nPos > m_nFrom && Header (GetFrames ()) && m_File.End (GetBytes ()) == FR_OK)
		{
			RemoveNote ();
		}
		else if (m_nPos == m_nFrom)
		{
			Discard ();		// (nothing is in it)
		}
		m_File.Leave ();
	}
	m_nError = nError;
	m_State = StateFailed;

	return false;
}

// The note only once the file has gone: it is what a mend finds the file by. No file yet (an abort before the first step):
// no note either, and one that is there is another take's
int CTakeWriter::Discard (void)
{
	if (!m_File.IsOpen ())
	{
		return 0;
	}
	const FRESULT r = m_File.Remove ();
	if (r != FR_OK)
	{
		LOGWARN ("Cannot remove %s (%d)", m_Path, (int) r);
		return -(int) r;
	}
	RemoveNote ();

	return 0;
}

// Never over one that is there: it may be all that says which file an earlier cut left
// STEPS: 1 made, if there is none, 2 written, 3 closed; cut after 1: a note that names no file, which Mend takes away; retry: a new recording
int CTakeWriter::MakeNote (void)
{
	FIL File;
	FRESULT r = f_open (&File, m_Unfinished, FA_WRITE | FA_CREATE_NEW);
	if (r != FR_OK)
	{
		// (a folder of that name, or one that is read-only, is FR_DENIED, as no room is)
		FILINFO Info;
		return r == FR_EXIST || (r == FR_DENIED && f_stat (m_Unfinished, &Info) == FR_OK) ? ErrorUnmended : -(int) r;
	}
	static const char Text[] = "\r\n(This recording is being written. If the power went, MiniDexed mends it at its next start.)\r\n";
	const UINT nPath = strlen (m_Path), nText = sizeof Text - 1;
	UINT nWritten = 0, n = 0;
	r = f_write (&File, m_Path, nPath, &nWritten);
	if (r == FR_OK)
	{
		r = f_write (&File, Text, nText, &n);
	}
	const FRESULT nClosed = f_close (&File);
	r = r != FR_OK ? r : nClosed;
	if (r == FR_OK && nWritten + n == nPath + nText)
	{
		return 0;
	}
	RemoveNote ();

	return r != FR_OK ? -(int) r : ErrorRoom;	// (written in part, and no error: FatFs's way to say full)
}

int CTakeWriter::RemoveNote (void)
{
	const FRESULT r = f_unlink (m_Unfinished);
	FILINFO Info;					// (an error after it has gone is none)
	if (r == FR_OK || r == FR_NO_FILE || f_stat (m_Unfinished, &Info) == FR_NO_FILE)
	{
		return FR_OK;
	}
	LOGWARN ("Cannot remove %s (%d)", m_Unfinished, (int) r);	// (a mend will, before the next take)

	return r;
}

// There is no such file, for certain: not that the card could not say
static bool IsNone (int r)
{
	return r == FR_NO_FILE || r == FR_NO_PATH || r == FR_INVALID_NAME;
}

// The mend's end: State if r is FR_OK
bool CTakeWriter::EndMend (int r, TState State)
{
	m_nError = -r;
	m_State = r == FR_OK ? State : StateFailed;

	return false;
}

// Cut at any point, or failed, it does the same again: the note goes last. The header's data size is the one that
// counts (its sector is written after the first's, and both after the sound); the others are made to agree with it
// STEPS: 1 the header's three sizes made one, 2 the file cut to that, 3 the note goes; cut after 1 or 2: again from 1, with the same length; retry: an error keeps the note, for the next start or the next recording there
bool CTakeWriter::Mend (void)
{
	FIL File;
	UINT n = 0;
	m_nRate = 0;
	int r = f_open (&File, m_Unfinished, FA_READ);
	if (r != FR_OK)				// (none: nothing was cut)
	{
		return EndMend (IsNone (r) ? FR_OK : r, StateNone);
	}
	r = f_read (&File, m_Path, sizeof m_Path - 1, &n);
	f_close (&File);
	m_Path[r == FR_OK ? n : 0] = '\0';
	m_Path[strcspn (m_Path, "\r\n")] = '\0';
	if (r != FR_OK)
	{
		return EndMend (r, StateNone);
	}

	// (a file of ours only, on this volume: the note may be anybody's)
	const size_t nVolume = strchr (m_Unfinished, ':') - m_Unfinished + 1;
	r = strncmp (m_Path, m_Unfinished, nVolume) == 0 ? f_open (&File, m_Path, FA_READ) : FR_NO_FILE;
	if (r != FR_OK)
	{
		return EndMend (IsNone (r) ? RemoveNote () : r, StateNone);
	}
	uint8_t Header[CWavSave::HeaderBytes] __attribute__ ((aligned (64)));
	r = f_read (&File, Header, sizeof Header, &n);
	const uint64_t nSize = f_size (&File);
	f_close (&File);
	if (r != FR_OK)
	{
		return EndMend (r, StateNone);
	}
	CWavSave::THeader Says;
	if (n != sizeof Header || !CWavSave::ReadHeader (Header, &Says))
	{
		return EndMend (RemoveNote (), StateNone);
	}

	// Whole frames that the file has
	const uint64_t nThere = nSize - sizeof Header;
	const uint32_t nFrames = (Says.nDataBytes < nThere ? Says.nDataBytes : (uint32_t) nThere) / Says.nFrameBytes;
	const uint64_t nNewSize = sizeof Header + (uint64_t) nFrames * Says.nFrameBytes;
	if (nFrames == 0)
	{
		r = f_unlink (m_Path);
	}
	else
	{
		if (CWavSave::SetFrames (Header, nFrames))
		{
			r = f_open (&File, m_Path, FA_WRITE);
			if (r == FR_OK)
			{
				r = f_write (&File, Header, sizeof Header, &n);
				const FRESULT nClosed = f_close (&File);
				r = r != FR_OK ? r : nClosed != FR_OK ? nClosed : n != sizeof Header ? FR_DISK_ERR : FR_OK;
			}
		}
		if (r == FR_OK && nSize > nNewSize)
		{
			r = CGrowFile::Cut (m_Path, nNewSize);
		}
	}
	if (r == FR_OK)
	{
		r = RemoveNote ();
	}
	m_nRate = Says.nRate;
	m_nPos = m_nSaid = nFrames;

	return EndMend (r, StateDone);
}
