//
// fileapi.cpp
//
// Files for Lua by a task of their own: see filetask.h, and luaapi.h (md_file_...)
//
// This file is part of MiniDexed (GPL v3 or later).
//
#include "filetask.h"
#include "filework.h"
#include "luaapi.h"
#include "net/ftpworker.h"
#include <circle/sched/scheduler.h>
#include <circle/sched/synchronizationevent.h>
#include <circle/sched/task.h>

void CopyFileInfo (const FILINFO *pFileInfo, md_fileinfo *pInfo);	// (luaapi.cpp)

static void Entry (const FILINFO *pInfo, void *pEntry)
{
	CopyFileInfo (pInfo, (md_fileinfo *) pEntry);
}

// All below is core 0's, the main loop's and the task's, which take turns only where one yields (filework.h)
static CFileWork s_Work (sizeof (md_fileinfo), Entry);
static void (*volatile s_pCall) (void) = 0;		// SHARED: the main loop sets it, the task takes it; guard: no yield; the last one set is the one done

bool CFileTask::Step (void)
{
	if (s_pCall != 0)
	{
		void (*pCall) (void) = s_pCall;
		s_pCall = 0;
		(*pCall) ();
		return true;
	}
	return s_Work.Step ();
}

#ifndef HOST_KERNEL
static CSynchronizationEvent *s_pWanted = 0;

class CWorker : public CTask
{
public:
	CWorker (void)		{ SetName ("files"); }

	void Run (void)
	{
		while (true)
		{
			s_pWanted->Clear ();
			while (s_pCall != 0 || s_Work.IsRunning ())
			{
				{
					CFTPWorker::CWithCard Card;
					CFileTask::Step ();
				}
				CScheduler::Get ()->Yield ();
			}
			s_pWanted->Wait ();
		}
	}
};
#endif

static void Wake (void)
{
#ifndef HOST_KERNEL
	if (s_pWanted == 0)
	{
		s_pWanted = new CSynchronizationEvent;
		new CWorker;
	}
	s_pWanted->Set ();
#endif
}

static void Yield (void)
{
	CScheduler::Get ()->Yield ();
}

void CFileTask::Call (void (*pCall) (void))
{
	s_pCall = pCall;
	Wake ();
}

void CFileTask::Finish (void)
{
	s_Work.Finish (Yield);
	s_Work.Drop ();
}

int md_file_ask (int nWork, const char *pPath, const char *pOther, const void *pData, unsigned nSize)
{
	const int nResult = s_Work.Ask ((CFileWork::TWork) nWork, pPath, pOther, pData, nSize);
	if (nResult == 1)
	{
		Wake ();
	}
	return nResult;
}

int md_file_result (void)		{ return s_Work.GetResult (); }
const void *md_file_data (void)		{ return s_Work.GetData (); }
unsigned md_file_size (void)		{ return s_Work.GetSize (); }
void md_file_drop (void)		{ s_Work.Drop (); }
void md_file_finish (void)		{ s_Work.Finish (Yield); }
