//
// recording.cpp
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
#include "recording.h"
#include <circle/memory.h>
#include <circle/timer.h>
#include <circle/logger.h>
#include <circle/synchronize.h>
#include <new>

LOGMODULE ("recording");

static unsigned Micros (void)
{
	return CTimer::GetClockTicks ();
}

CRecording::CRecording (void)
:
#ifdef ARM_ALLOW_MULTI_CORE
	m_Recorder (Micros),
#endif
	m_pBuffer (0),
	m_nBufferBytes (0),
	m_pStaging (0),
	m_Save (SaveNone),
	m_bAbort (false),
	m_nSaveError (0),
	m_nSaveRuns (0),
	m_nSaveStart (0),
	m_nSaveMicros (0)
{
}

size_t CRecording::Allocate (unsigned nChannels, size_t nFrames, size_t nReserveBytes)
{
	// (below it Lua is refused every new block: CLuaEngine's MemoryReserve)
	static const size_t MinReserveBytes = 64 * 1024 * 1024;
	if (nReserveBytes < MinReserveBytes)
	{
		nReserveBytes = MinReserveBytes;
	}
	if (   m_Recorder.GetState () == CRecorder::StateRecording || IsSaving ()
	    || nChannels == 0)
	{
		return m_Recorder.GetCapacity ();
	}
	m_Recorder.Clear ();

	// The save's, before the big block takes the room: a save needs no more
	if (m_pStaging == 0 && nFrames != 0)
	{
		m_pStaging = new (std::nothrow) uint8_t[StagingBytes];
	}

	// The block there if it will do, else a new one, from the heap with the
	// room (above 1 GB on a Pi 4 with more, else below), leaving the reserve
	size_t nFrameBytes = nChannels * sizeof (float);
	size_t nWant = nFrames * nFrameBytes;
	if (nWant > m_nBufferBytes)
	{
		CMemorySystem *pMemory = CMemorySystem::Get ();
		size_t nHigh = pMemory->GetHeapFreeSpace (HEAP_HIGH);
		size_t nLow = pMemory->GetHeapFreeSpace (HEAP_LOW);
		int nHeap = nHigh > nLow ? HEAP_HIGH : HEAP_LOW;
		size_t nFree = nHigh > nLow ? nHigh : nLow;
		size_t nRoom = nFree > nReserveBytes ? nFree - nReserveBytes : 0;
		if (nWant > nRoom)
		{
			nWant = nRoom / nFrameBytes * nFrameBytes;
		}
		float *pBuffer = nWant > m_nBufferBytes		// (else no better than the one there)
			? (float *) CMemorySystem::HeapAllocate (nWant, nHeap) : 0;
		if (pBuffer != 0)
		{
			if (m_pBuffer != 0)
			{
				LOGNOTE ("%u MB set aside before is lost (the heap keeps no blocks this large)",
					 (unsigned) (m_nBufferBytes >> 20));
			}
			m_pBuffer = pBuffer;
			m_nBufferBytes = nWant;
			LOGNOTE ("%u MB for recording (%s 1 GB)", (unsigned) (nWant >> 20),
				 nHeap == HEAP_HIGH ? "above" : "below");
		}
		else if (nWant > m_nBufferBytes)
		{
			LOGWARN ("No memory for %u MB", (unsigned) (nWant >> 20));
		}
	}
	m_Recorder.SetBuffer (m_pBuffer, m_nBufferBytes / nFrameBytes, nChannels);

	return m_Recorder.GetCapacity ();
}

int CRecording::BeginSave (const char *pPath, CWavSave::TFormat Format, unsigned nSampleRate,
			     CWavSave::TBroadcast *pBroadcast)
{
	if (IsSaving ())
	{
		return ErrorBusy;
	}
	if (pPath == 0 || Format >= CWavSave::FormatUnknown)
	{
		return ErrorFormat;
	}
	m_Recorder.Stop ();
	const float *p0 = 0, *p1 = 0;
	size_t n0 = 0, n1 = 0;
	if (!m_Recorder.GetPiece (0, &p0, &n0))
	{
		return ErrorNothing;
	}
	m_Recorder.GetPiece (1, &p1, &n1);

	if (m_pStaging == 0)
	{
		return ErrorMemory;
	}
	pBroadcast->nTimeReference = m_Recorder.GetHeldStart ();
	if (!m_WavSave.Begin (p0, n0, p1, n1, m_Recorder.GetChannels (), nSampleRate, Format,
			      m_pStaging, StagingBytes, pBroadcast))
	{
		return ErrorFormat;
	}

	m_nSaveStart = Micros ();
	FRESULT r = m_File.Open (pPath, m_WavSave.GetWriteBytes ());
	if (r != FR_OK)
	{
		return -(int) r;
	}
	m_nSaveRuns = 0;			// (known once the space is reserved: Slice)
	m_nSaveError = 0;
	m_nSaveMicros = 0;
	m_bAbort = false;
	DataMemBarrier ();
	m_Save = SaveRunning;

	return 0;
}

bool CRecording::Slice (unsigned nMicros)
{
	if (m_Save != SaveRunning)
	{
		return false;
	}
	unsigned nStart = Micros ();
	do
	{
		DataMemBarrier ();
		if (m_bAbort)
		{
			m_File.Abort ();
			EndSave (SaveAborted, 0);

			return false;
		}
		if (!m_File.IsReady ())
		{
			int nReserved = m_File.Reserve ();
			if (nReserved < 0)
			{
				EndSave (SaveFailed, nReserved);

				return false;
			}
			if (nReserved > 0)
			{
				m_nSaveRuns = m_File.GetRuns ();
			}
			continue;
		}
		int r = m_WavSave.Step (&m_File);
		if (r < 0)
		{
			m_File.Abort ();
			EndSave (SaveFailed, ErrorWrite);

			return false;
		}
		if (r == 0)
		{
			FRESULT nClosed = m_File.Close ();
			if (nClosed != FR_OK)
			{
				EndSave (SaveFailed, -(int) nClosed);
			}
			else
			{
				EndSave (SaveDone, 0);
			}

			return false;
		}
	}
	while (Micros () - nStart < nMicros);

	return true;
}

void CRecording::EndSave (TSave Result, int nError)
{
	m_nSaveError = nError;
	m_nSaveMicros = Micros () - m_nSaveStart;
	m_bAbort = false;
	DataMemBarrier ();
	m_Save = Result;
}
