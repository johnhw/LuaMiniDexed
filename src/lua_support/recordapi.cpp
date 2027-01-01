//
// recordapi.cpp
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
// The recorder's part of the Lua API (see luaapi.h; core/recording.h).
//
#include "luaapi.h"
#include "minidexed.h"
#include <circle/synchronize.h>
#include <circle/sched/scheduler.h>
#include <circle/timer.h>
#include <math.h>
#include <stddef.h>
#include <string.h>

static CMiniDexed *Synth (void)	{ return CLuaAPI::GetSynthesizer (); }

// Recording (core/recording.h): 0 before there is a synthesizer (Lua that
// runs early: config.load, screen.boot_splash)
static CRecording *Recording (void)
{
	return Synth () != 0 ? Synth ()->GetRecording () : 0;
}

// The frames for some seconds at the output's rate
static size_t RecordFrames (double fSeconds)
{
	if (!(fSeconds > 0.0))			// (NaN too)
	{
		return 0;
	}
	double fFrames = fSeconds * Synth ()->GetSampleRate ();
	return fFrames > 4e9 ? (size_t) 4e9 : (size_t) fFrames;
}

double md_record_alloc (double fSeconds, int nReserveMB)
{
	if (Recording () == 0)
	{
		return 0.0;
	}
	size_t nFrames = Recording ()->Allocate (Synth ()->GetOutChannels (), RecordFrames (fSeconds),
						 nReserveMB < 0 ? CRecording::ThirdForOthers : (size_t) nReserveMB << 20);
	return (double) nFrames / Synth ()->GetSampleRate ();
}

int md_record_configure (int bLoop, double fSeconds)
{
	if (Recording () == 0 || Recording ()->IsReading ())	// (the save reads the buffer)
	{
		return 0;
	}
	return Synth ()->GetRecording ()->GetRecorder ()->Configure (!!bLoop, RecordFrames (fSeconds)) ? 1 : 0;
}

int md_record_dry (int bDry)
{
	return Synth () != 0 && Synth ()->SetRecordDry (bDry != 0) ? 1 : 0;
}

int md_record_start (void)
{
	if (Recording () == 0 || Recording ()->IsReading ())
	{
		return 0;
	}
	return Recording ()->GetRecorder ()->Start () ? 1 : 0;
}

void md_record_stop (void)
{
	if (Recording () != 0)
	{
		Recording ()->GetRecorder ()->Stop ();
	}
}

void md_record_clear (void)
{
	if (Recording () != 0 && !Recording ()->IsReading ())
	{
		Recording ()->GetRecorder ()->Clear ();
	}
}

void md_record_status (md_record_info *pInfo)
{
	if (pInfo == 0)
	{
		return;
	}
	CRecording *pRec = Recording ();
	if (pRec == 0)
	{
		memset (pInfo, 0, sizeof *pInfo);	// (idle, nothing held)
		return;
	}
	CRecorder *pR = pRec->GetRecorder ();
	pInfo->state = pR->GetState ();
	pInfo->loop = pR->IsLoop ();
	pInfo->channels = pR->GetChannels () != 0 ? pR->GetChannels () : Synth ()->GetOutChannels ();
	pInfo->rate = Synth ()->GetSampleRate ();
	pInfo->capacity = (double) pR->GetCapacity ();
	pInfo->limit = (double) pR->GetLimit ();
	pInfo->frames = (double) pR->GetFrames ();
	pInfo->total = (double) pR->GetTotalFrames ();
	pInfo->clips = pR->GetClips ();
	pInfo->peak = pR->GetPeak ();
	pInfo->save = pRec->GetSave ();
	pInfo->save_error = pRec->GetSaveError ();
	pInfo->save_done = (double) pRec->GetSaveDone ();
	pInfo->save_total = (double) pRec->GetSaveTotal ();
	pInfo->save_reserved = (double) pRec->GetSaveReserved ();
	pInfo->save_clips = pRec->GetSaveClips ();
	pInfo->save_runs = pRec->GetSaveRuns ();
	pInfo->save_us = pRec->GetSaveMicros ();
	pInfo->held_start = pR->GetState () != CRecorder::StateRecording
			    ? (double) pR->GetHeldStart () : 0.0;
	pInfo->clock = (double) pR->GetClock ();

	CTakeWriter *pTake = pRec->GetTake ();
	pInfo->take = !pRec->IsBackground () ? 0 : pTake->IsMend () ? 2 : 1;
	pInfo->take_from = (double) pTake->GetFrom ();
	pInfo->take_frames = (double) pTake->GetFrames ();
	pInfo->take_good = (double) pTake->GetGoodFrames ();
	if (pInfo->take != 0)
	{
		pInfo->save = pTake->GetState ();	// (the same numbers)
		pInfo->save_error = pTake->GetError ();
		pInfo->save_done = (double) pTake->GetBytes ();
		pInfo->save_total = (double) pTake->GetBytesAsked ();
		pInfo->save_reserved = 0.0;
		pInfo->save_clips = pTake->GetClips ();
		pInfo->save_runs = 1;
		pInfo->save_us = 0;
	}
	pInfo->take_rate = pInfo->take != 0 ? pTake->GetRate () : 0;
}

static_assert (   (int) CTakeWriter::StateRunning == CRecording::SaveRunning && (int) CTakeWriter::StateDone == CRecording::SaveDone
	       && (int) CTakeWriter::StateFailed == CRecording::SaveFailed && (int) CTakeWriter::StateAborted == CRecording::SaveAborted,
	       "md_record_info's save");

double md_record_clock_at (uint32_t nMicros)
{
	return Recording () != 0 ? Recording ()->GetRecorder ()->ClockAt (nMicros, Synth ()->GetSampleRate ()) : -1.0;
}

// The engine's event hook while the log is set up: each event at its frame
// (now, plus its delay: a note midi.play delayed sounds that much later)
static void RecordEventHook (void *pParam, unsigned nKind, unsigned nTG, unsigned nA, int nB,
			     unsigned nDelayUs)
{
	CRecording *pRec = (CRecording *) pParam;
	CEventLog *pLog = pRec->GetEventLog ();	// SHARED: the main loop, and an interrupt (a panic); guard: irq off
	if (!pLog->IsOn ())
	{
		return;
	}
	unsigned nRate = Synth ()->GetSampleRate ();
	double fFrame =   pRec->GetRecorder ()->ClockAt (CTimer::GetClockTicks (), nRate)
			+ (double) nDelayUs * nRate / 1000000.0;
	EnterCritical ();		// (the panics, from an interrupt, add too)
	pLog->Add (fFrame, nKind, nTG, nA, nB);
	LeaveCritical ();
}

static_assert (sizeof (md_tg_logged) == sizeof (TLoggedEvent), "md_tg_logged is not TLoggedEvent");
static_assert (offsetof (md_tg_logged, b) == offsetof (TLoggedEvent, nB), "md_tg_logged is not TLoggedEvent");

int md_record_tg_log (int nMode, unsigned nEvents)
{
	CRecording *pRec = Recording ();
	if (pRec == 0)
	{
		return 0;
	}
	CEventLog *pLog = pRec->GetEventLog ();
	if (nMode == 0)
	{
		pLog->Pause ();
		return 1;
	}
	if (pLog->GetCapacity () < nEvents && !pLog->SetCapacity (nEvents))
	{
		return 0;
	}
	Synth ()->GetEngine ()->SetEventHook (RecordEventHook, pRec);
	EnterCritical ();		// SHARED: as RecordEventHook's; guard: irq off
	pLog->Start ();
	LeaveCritical ();
	return pLog->IsOn () ? 1 : 0;
}

unsigned md_record_tg_log_count (void)
{
	return Recording () != 0 ? (unsigned) Recording ()->GetEventLog ()->GetCount () : 0;
}

unsigned md_record_tg_log_read (md_tg_logged *pOut, unsigned nMax)
{
	if (Recording () == 0)
	{
		return 0;
	}
	CEventLog *pLog = Recording ()->GetEventLog ();
	if (pOut == 0)
	{
		return 0;
	}
	return (unsigned) pLog->Read ((TLoggedEvent *) pOut, nMax);
}

static CWavSave::TBroadcast *MakeBroadcast (const char *pDescription, const char *pReference)
{
	static CWavSave::TBroadcast Broadcast;		// (the main loop's alone)
	memset (&Broadcast, 0, sizeof Broadcast);
	strncpy (Broadcast.Description, pDescription ? pDescription : "", sizeof Broadcast.Description - 1);
	strncpy (Broadcast.Originator, "MiniDexed", sizeof Broadcast.Originator - 1);
	strncpy (Broadcast.OriginatorReference, pReference ? pReference : "", sizeof Broadcast.OriginatorReference - 1);
	return &Broadcast;
}

int md_record_save (const char *pPath, int b16, const char *pDescription, const char *pReference)
{
	if (pPath == 0 || Synth () == 0)
	{
		return CRecording::ErrorFormat;
	}
	return Synth ()->RecordSave (pPath, b16 ? CWavSave::FormatPCM16 : CWavSave::FormatFloat32,
				     MakeBroadcast (pDescription, pReference));
}

// A frame as Lua has it; below 0, or no number: the end is not known
static uint64_t ToFrame (double f)
{
	return f >= 0.0 && f < 9e15 ? (uint64_t) f : CTakeWriter::Open;
}

int md_record_take (const char *pPath, int b16, const char *pDescription, const char *pReference, double fFrom, double fTo)
{
	if (pPath == 0 || Recording () == 0 || !(fFrom >= 0.0 && fFrom < 9e15))
	{
		return CRecording::ErrorFormat;
	}
	return Recording ()->BeginTake (pPath, b16 ? CWavSave::FormatPCM16 : CWavSave::FormatFloat32,
					Synth ()->GetSampleRate (), ToFrame (fFrom), ToFrame (fTo),
					MakeBroadcast (pDescription, pReference));
}

void md_record_take_end (double fTo)
{
	if (Recording () != 0)
	{
		Recording ()->GetTake ()->EndAt (ToFrame (fTo));
	}
}

double md_record_mark (void)
{
	if (Recording () == 0)
	{
		return 0.0;
	}
	Recording ()->GetRecorder ()->ResetPeak ();
	return (double) Recording ()->GetRecorder ()->GetTotalFrames ();
}

int md_record_mend (const char *pVolume)
{
	return Recording () != 0 ? Recording ()->BeginMend (pVolume) : CRecording::ErrorFormat;
}

const char *md_record_save_file (void)
{
	CRecording *pRec = Recording ();
	return   pRec == 0 ? ""
	       : pRec->IsBackground () ? (pRec->GetTake ()->IsRunning () || pRec->GetTake ()->IsMend () ? pRec->GetTake ()->GetPath () : "")
	       : pRec->IsSaving () ? pRec->GetSavePath () : "";
}

void md_record_abort (void)
{
	if (Recording () != 0 && Recording ()->IsBackground ())
	{
		Recording ()->GetTake ()->Abort ();
	}
	else if (Recording () != 0)
	{
		Recording ()->RequestAbort ();
	}
}

void md_record_abort_on_panic (int bAbort)
{
	if (Synth () != 0)
	{
		Synth ()->SetRecordAbortOnPanic (!!bAbort);
	}
}

int md_test_record_slice (void)
{
	if (Synth () == 0)
	{
		return 0;
	}
	if (Recording ()->GetTake ()->IsRunning ())
	{
		if (Recording ()->GetTake ()->IsInStep ())
		{
			CScheduler::Get ()->Yield ();	// (the task's step waits for the card)
		}
		Recording ()->TakeStep ();
	}
	Synth ()->RecordSlice ();
	return Recording ()->IsBusy () ? 1 : 0;
}
