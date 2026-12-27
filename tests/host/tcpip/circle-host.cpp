// circle-host.cpp: see circle-host.h
#include "circle-host.h"
#include <circle/net/dnsclient.h>
#include <circle/netdevice.h>
#include <sanitizer/common_interface_defs.h>

void assertion_failed (const char *pExpr, const char *pFile, unsigned nLine)
{
	const char *pName = strrchr (pFile, '/');
	printf ("HALT: %s(%u): %s\n", pName ? pName + 1 : pFile, nLine, pExpr);
	__sanitizer_print_stack_trace ();
	abort ();
}

// The clock moves a step each time the test itself (task 0) has its turn
u64 g_nMicros = 1000000;
unsigned g_nStep = 1000;

struct TTimer { u64 nAt; TKernelTimerHandler *pHandler; void *pParam, *pContext; TKernelTimerHandle hTimer; };
static std::vector<TTimer> s_Timers;
static CTimer s_Timer;
CTimer *CTimer::Get () { return &s_Timer; }

// (a handle comes back at once, as Circle's: it is the block's address)
TKernelTimerHandle CTimer::StartKernelTimer (unsigned nDelay, TKernelTimerHandler *pHandler, void *pParam, void *pContext)
{
	TKernelTimerHandle h = 1;
	for (size_t i = 0; i < s_Timers.size (); )
		if (s_Timers[i++].hTimer == h) { h++; i = 0; }
	s_Timers.push_back ({ g_nMicros + nDelay * 10000ull, pHandler, pParam, pContext, h });
	return h;
}

void CTimer::CancelKernelTimer (TKernelTimerHandle h)
{
	for (size_t i = 0; i < s_Timers.size (); i++)
		if (s_Timers[i].hTimer == h) { s_Timers.erase (s_Timers.begin () + i); return; }
}

static void Tick ()
{
	g_nMicros += g_nStep;
	for (size_t i = 0; i < s_Timers.size (); )
	{
		if (s_Timers[i].nAt > g_nMicros) { i++; continue; }
		TTimer t = s_Timers[i];
		s_Timers.erase (s_Timers.begin () + i);
		(*t.pHandler) (t.hTimer, t.pParam, t.pContext);
		i = 0;
	}
}

static std::vector<CTask *> s_Tasks;		// 0: the test
static size_t s_nCurrent;
static CScheduler s_Scheduler;
CScheduler *CScheduler::Get () { return &s_Scheduler; }

static void Entry ()
{
	__sanitizer_finish_switch_fiber (nullptr, nullptr, nullptr);
	s_Tasks[s_nCurrent]->Run ();
	s_Tasks[s_nCurrent]->m_State = TaskStateTerminated;
	s_Scheduler.Yield ();
}

CTask::CTask (unsigned nStack, boolean bSuspended)
:	m_State (TaskStateReady), m_nWake (0), m_bSuspended (bSuspended), m_pWaitListNext (0),
	m_pStack (new char[TASK_STACK_SIZE])
{
	getcontext (&m_Context);
	m_Context.uc_stack.ss_sp = m_pStack;
	m_Context.uc_stack.ss_size = TASK_STACK_SIZE;
	m_Context.uc_link = 0;
	makecontext (&m_Context, Entry, 0);
	if (s_Tasks.empty ()) s_Tasks.push_back (nullptr);
	s_Tasks.push_back (this);
}

CTask::~CTask () { delete[] m_pStack; }

struct CMainTask : CTask {};
static CMainTask *MainTask ()
{
	static CMainTask *s_p = nullptr;
	if (!s_p)
	{
		s_p = new CMainTask;			// (its context is main's own)
		s_Tasks.pop_back ();
		s_Tasks[0] = s_p;
	}
	return s_p;
}

void CScheduler::Yield ()
{
	MainTask ();
	size_t n = s_nCurrent;
	CTask *pOld = s_Tasks[s_nCurrent];
	while (true)
	{
		n = (n + 1) % s_Tasks.size ();
		if (n == 0) Tick ();
		CTask *p = s_Tasks[n];
		if (!p || p->m_bSuspended) continue;
		if (   (p->m_State == TaskStateSleeping || p->m_State == TaskStateBlockedWithTimeout)
		    && (int) (p->m_nWake - (unsigned) g_nMicros) <= 0)
		{
			if (p->m_State == TaskStateBlockedWithTimeout) p->m_nWake = 0;
			p->m_State = TaskStateReady;
		}
		if (p->m_State == TaskStateTerminated && p != pOld)
		{
			delete p;
			s_Tasks[n] = nullptr;
			continue;
		}
		if (p->m_State != TaskStateReady) continue;
		s_nCurrent = n;
		if (p != pOld)
		{
			void *pFake;
			__sanitizer_start_switch_fiber (&pFake, n ? p->m_pStack : nullptr, n ? TASK_STACK_SIZE : 0);
			swapcontext (&pOld->m_Context, &p->m_Context);
			__sanitizer_finish_switch_fiber (pFake, nullptr, nullptr);
		}
		return;
	}
}

void CScheduler::usSleep (unsigned n)
{
	MainTask ();
	CTask *p = s_Tasks[s_nCurrent];
	p->m_nWake = (unsigned) g_nMicros + n;
	p->m_State = TaskStateSleeping;
	Yield ();
}

boolean CScheduler::BlockTask (CTask **ppList, unsigned nMicros)
{
	CTask *p = s_Tasks[s_nCurrent];
	p->m_pWaitListNext = *ppList;
	*ppList = p;
	p->m_nWake = (unsigned) g_nMicros + nMicros;
	p->m_State = nMicros ? TaskStateBlockedWithTimeout : TaskStateBlocked;
	Yield ();
	// (as Circle's: the list is looked at again, in the event's memory)
	for (CTask **pp = ppList; *pp; pp = &(*pp)->m_pWaitListNext)
		if (*pp == p) { *pp = p->m_pWaitListNext; break; }
	p->m_pWaitListNext = 0;
	return nMicros != 0 && p->m_nWake == 0;
}

void CScheduler::WakeTasks (CTask **ppList)
{
	CTask *p = *ppList;
	*ppList = 0;
	while (p)
	{
		CTask *pNext = p->m_pWaitListNext;
		p->m_State = TaskStateReady;
		p->m_pWaitListNext = 0;
		p = pNext;
	}
}

// The network device: the test's (tcpip-test.cpp)
unsigned CNetDevice::s_nDeviceNumber = 0;
CNetDevice *CNetDevice::s_pDevice[MAX_NET_DEVICES];
void CNetDevice::AddNetDevice () { s_pDevice[s_nDeviceNumber++] = this; }
CNetDevice *CNetDevice::GetNetDevice (TNetDeviceType) { return s_pDevice[0]; }
CNetDevice *CNetDevice::GetNetDevice (unsigned) { return s_pDevice[0]; }
const char *CNetDevice::GetSpeedString (TNetDeviceSpeed) { return ""; }
CDNSClient::CDNSClient (CNetSubSystem *) {}
CDNSClient::~CDNSClient () {}
boolean CDNSClient::Resolve (const char *, CIPAddress *) { return FALSE; }

std::map<std::string, std::string> g_Disk;
std::string g_BadFile;
void md_fs_note (char, const char *) {}

FRESULT f_open (FIL *p, const char *pName, int nMode)
{
	if (nMode & FA_CREATE_ALWAYS) g_Disk[pName] = "";
	else if (!g_Disk.count (pName)) return FR_NO_FILE;
	p->Name = pName;
	p->nAt = 0;
	return FR_OK;
}

FRESULT f_read (FIL *p, void *pBuffer, UINT nSize, UINT *pRead)
{
	*pRead = g_Disk[p->Name].copy ((char *) pBuffer, nSize, p->nAt);
	p->nAt += *pRead;
	return FR_OK;
}

FRESULT f_write (FIL *p, const void *pBuffer, UINT nSize, UINT *pWritten)
{
	g_Disk[p->Name].append ((const char *) pBuffer, nSize);
	*pWritten = nSize;
	return FR_OK;
}

FRESULT f_stat (const char *pName, FILINFO *p)
{
	p->fattrib = 0;
	return g_Disk.count (pName) ? FR_OK : FR_NO_FILE;
}

FRESULT f_unlink (const char *pName) { return g_Disk.erase (pName) ? FR_OK : FR_NO_FILE; }

FRESULT f_rename (const char *pFrom, const char *pTo)
{
	if (!g_Disk.count (pFrom)) return FR_NO_FILE;
	// (as FatFs: the new name's volume is not looked at)
	std::string From = pFrom, To = From.substr (0, From.find (':')) + strchr (pTo, ':');
	if (g_Disk.count (To)) return FR_EXIST;
	g_Disk[To] = g_Disk[pFrom];
	g_Disk.erase (pFrom);
	return FR_OK;
}

FRESULT f_findnext (DIR *pDir, FILINFO *p)
{
	auto i = g_Disk.upper_bound (pDir->After);
	p->fname[0] = 0;
	if (i == g_Disk.end () || i->first.compare (0, pDir->Path.size (), pDir->Path) != 0) return FR_OK;
	if (i->first == g_BadFile) return FR_DISK_ERR;
	pDir->After = i->first;
	strcpy (p->fname, i->first.c_str () + pDir->Path.size ());
	p->fattrib = p->fdate = p->ftime = 0;
	p->fsize = i->second.size ();
	return FR_OK;
}

FRESULT f_findfirst (DIR *pDir, FILINFO *p, const char *pPath, const char *)
{
	pDir->Path = pDir->After = std::string (pPath) + (pPath[strlen (pPath) - 1] == '/' ? "" : "/");
	auto i = g_Disk.upper_bound (pDir->Path);
	if (i == g_Disk.end () || i->first.compare (0, pDir->Path.size (), pDir->Path) != 0) return FR_NO_PATH;
	return f_findnext (pDir, p);
}

FRESULT f_replace (const char *pFrom, const char *pTo)
{
	if (!g_Disk.count (pFrom)) return FR_NO_FILE;
	g_Disk.erase (pTo);
	return f_rename (pFrom, pTo);
}
