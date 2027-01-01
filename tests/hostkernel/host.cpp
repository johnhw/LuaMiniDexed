// host.cpp: what stands for Circle's drivers, and a small kernel.cpp: the
// boot, the main loop, a clock that only the code itself moves
#define _GNU_SOURCE 1
#define MAINPROC CirclesMain			// (startup.h: main() is ours here)
#include "luaapi.h"
#include "luaengine.h"
#include "filetask.h"
#include "minidexed.h"
#include "screenconsole.h"
#include "config.h"
#include "bootguard.h"
#include "bootmark.h"
#include "keptram.h"
#include "execmem.h"
#include "arena.h"
#include "trace.h"
#include "host.h"
#include "nullsoundbasedevice.h"
#include <execinfo.h>
#include <circle/bcmframebuffer.h>
#include <circle/bcmrandom.h>
#include <circle/dmachannel.h>
#include <circle/koptions.h>
#include <circle/logger.h>
#include <circle/memory.h>
#include <circle/nulldevice.h>
#include <circle/devicenameservice.h>
#include <circle/machineinfo.h>
#include <circle/sched/scheduler.h>
#include <fatfs/ff.h>
#include <stdio.h>
#include <stdlib.h>
#include <stdarg.h>
#include <errno.h>
#include <fcntl.h>
#include <unistd.h>
#include <sys/mman.h>
#include <sys/time.h>
#include <termios.h>
#include <signal.h>
#include <string>
#include <lua.h>
#include <luajit.h>

// ------------------------------------------------------------------ the clock
static u64 s_nNow = 1000000;
static CMiniDexed *s_pSynth = 0;
static TPeriodicTimerHandler *s_Periodic[4];
static unsigned s_nPeriodic = 0;
struct TKTimer { u64 nAt; TKernelTimerHandler *pHandler; void *pParam, *pContext; bool bOn; };
static TKTimer s_Timers[64];
static bool s_bInAdvance = false;
static void Advance (unsigned nUs);
static unsigned s_nLocks = 0;		// spin locks held now
u64 HostNow (void) { return s_nNow; }
void HostAdvance (unsigned nUs) { Advance (nUs); }

static void Advance (unsigned nUs)
{
	// (a lock is held: the interrupts are off, and another core that wants it would wait. What was due comes with the next step)
	if (s_bInAdvance || s_nLocks != 0) { s_nNow += nUs; return; }
	s_bInAdvance = true;
	u64 nEnd = s_nNow + nUs;
	while (s_nNow < nEnd)
	{
		u64 nNext = (s_nNow / 1000 + 1) * 1000;		// (a step of 1 ms)
		if (nNext > nEnd) { s_nNow = nEnd; break; }
		s_nNow = nNext;
		PanelTick (s_nNow);
		if (nNext % 10000 == 0)
		{
			for (unsigned i = 0; i < s_nPeriodic; i++) (*s_Periodic[i]) ();
			for (auto &T : s_Timers) if (T.bOn && T.nAt <= s_nNow)
			{
				T.bOn = false;
				(*T.pHandler) ((TKernelTimerHandle) (&T - s_Timers + 1), T.pParam, T.pContext);
			}
		}
		// (the sound device takes what is due each millisecond, as a DAC's DMA would: at the timer's 10 ms, a
		// queue shorter than that, as the release's settings make it, ran dry each time)
		if (CNullSoundBaseDevice::s_pThis != 0) CNullSoundBaseDevice::s_pThis->Update ();
		if (s_pSynth != 0 && s_pSynth->m_pSoundDevice != 0) s_pSynth->ProcessSound ();	// (this core makes it all)
	}
	s_bInAdvance = false;
}

CTimer *CTimer::s_pThis = 0;
CTimer::CTimer (CInterruptSystem *) : m_nMinutesDiff (0) { s_pThis = this; }
CTimer::~CTimer (void) {}
CTimer *CTimer::Get (void) { return s_pThis; }
static unsigned s_nCallUs = getenv ("CALL_US") ? atoi (getenv ("CALL_US")) : 1;
unsigned CTimer::GetClockTicks (void) { Advance (s_nCallUs); return (unsigned) s_nNow; }
u64 CTimer::GetClockTicks64 (void) { Advance (s_nCallUs); return s_nNow; }
unsigned CTimer::GetTicks (void) const { return s_nNow / 10000; }
unsigned CTimer::GetUptime (void) const { return s_nNow / 1000000; }
unsigned CTimer::GetTime (void) const { return s_nNow / 1000000; }
unsigned CTimer::GetUniversalTime (void) const { return s_nNow / 1000000; }
int CTimer::GetTimeZone (void) const { return 0; }
boolean CTimer::GetLocalTime (unsigned *pS, unsigned *pU) { *pS = s_nNow / 1000000; *pU = s_nNow % 1000000; return TRUE; }
boolean CTimer::GetUniversalTime (unsigned *pS, unsigned *pU) { return GetLocalTime (pS, pU); }
CString *CTimer::GetTimeString (void)
{
	CString *p = new CString;
	unsigned c = s_nNow / 10000;
	p->Format ("%02u:%02u:%02u.%02u", c / 360000, c / 6000 % 60, c / 100 % 60, c % 100);
	return p;
}
void CTimer::SimpleMsDelay (unsigned n) { Advance (n * 1000); }
void CTimer::SimpleusDelay (unsigned n) { Advance (n); }
void CTimer::RegisterPeriodicHandler (TPeriodicTimerHandler *p) { s_Periodic[s_nPeriodic++] = p; }
TKernelTimerHandle CTimer::StartKernelTimer (unsigned nDelay, TKernelTimerHandler *p, void *pParam, void *pContext)
{
	for (auto &T : s_Timers) if (!T.bOn)
	{
		T = { s_nNow + nDelay * 10000, p, pParam, pContext, true };
		return &T - s_Timers + 1;
	}
	abort ();
}
void CTimer::CancelKernelTimer (TKernelTimerHandle h) { s_Timers[h - 1].bOn = false; }

// ------------------------------------------------------------- locks and memory
extern "C" { void EnterCritical (unsigned) {} void LeaveCritical (void) {} unsigned CurrentExecutionLevel (void) { return 0; } }
CSpinLock::CSpinLock (unsigned n) : m_nTargetLevel (n), m_nLocked (0) {}
CSpinLock::~CSpinLock (void) {}
// One thread is all the cores: a lock that is held already is one its own holder takes again, where a Pi hangs
void CSpinLock::Acquire (void)
{
	if (m_nLocked != 0)
	{
		fprintf (stderr, "hostkernel: a spin lock is taken again by who holds it: a Pi hangs here\n");
		void *Calls[40];		// (who: addr2line -Cfe hostkernel ADDRESS)
		backtrace_symbols_fd (Calls, backtrace (Calls, 40), 2);
		abort ();
	}
	m_nLocked = 1;
	s_nLocks++;
}
void CSpinLock::Release (void) { if (m_nLocked) s_nLocks--; m_nLocked = 0; }
CMemorySystem *CMemorySystem::s_pThis = 0;
CMultiCoreSupport *CMultiCoreSupport::s_pThis = 0;
CMultiCoreSupport::CMultiCoreSupport (CMemorySystem *) {}
CMultiCoreSupport::~CMultiCoreSupport (void) {}
boolean CMultiCoreSupport::Initialize (void) { return TRUE; }
void CMultiCoreSupport::IPIHandler (unsigned, unsigned) {}
unsigned char *CExecutableMemory::s_pPool = 0;
size_t CExecutableMemory::s_nPoolSize = 0;
unsigned CExecutableMemory::s_nBlocks, CExecutableMemory::s_nUsedBlocks;
unsigned char *CExecutableMemory::s_pBlockUsed;
bool CExecutableMemory::Initialize (size_t n)
{
	s_pPool = (unsigned char *) mmap (0, n, PROT_READ | PROT_WRITE | PROT_EXEC, MAP_PRIVATE | MAP_ANONYMOUS | MAP_32BIT, -1, 0);
	s_nPoolSize = n; s_nBlocks = n / BlockSize;
	s_pBlockUsed = (unsigned char *) calloc (1, s_nBlocks);
	return true;
}
void *CExecutableMemory::Alloc (size_t n)		// (execmem.cpp's)
{
	unsigned nNeeded = (n + BlockSize - 1) / BlockSize, nRun = 0;
	for (unsigned i = 0; i < s_nBlocks; i++)
	{
		nRun = s_pBlockUsed[i] ? 0 : nRun + 1;
		if (nRun != nNeeded) continue;
		memset (s_pBlockUsed + i + 1 - nNeeded, 1, nNeeded);
		return s_pPool + (i + 1 - nNeeded) * BlockSize;
	}
	return 0;
}
void CExecutableMemory::Free (void *p, size_t n)
{ if (p) memset (s_pBlockUsed + ((unsigned char *) p - s_pPool) / BlockSize, 0, (n + BlockSize - 1) / BlockSize); }
extern "C" void *lj_mcode_ext_alloc (size_t n) { return CExecutableMemory::Alloc (n); }
extern "C" void lj_mcode_ext_free (void *p, size_t n) { CExecutableMemory::Free (p, n); }
extern "C" { void lj_dispatch_ext_lock (void) {} void lj_dispatch_ext_unlock (void) {} }	// (no interrupt here)

// ------------------------------------------------------- the options, the console
static const char *Opt (const char *p, const char *d) { std::string s = std::string ("OPT_") + p; const char *e = getenv (s.c_str ()); return e ? e : d; }
static char s_Options[2048];
CKernelOptions *CKernelOptions::s_pThis = (CKernelOptions *) s_Options;
CKernelOptions *CKernelOptions::Get (void) { return s_pThis; }
const char *CKernelOptions::GetAppOptionString (const char *p, const char *d) const { return !strcmp (p, "exit") ? "semihost" : Opt (p, d); }
unsigned CKernelOptions::GetAppOptionDecimal (const char *p, unsigned d) const { const char *e = Opt (p, 0); return e ? atoi (e) : d; }

// The command file "-" (run.sh -I): this terminal or pipe is the console, read as the Pi's serial one is, a key
// at a time and never waited for; and the clock goes no faster than the wall's. For a person or an agent to use
// it with no Pi: it plays no sound, and it is no test of speed
static bool s_bInteractive = false;
static struct termios s_Tty;
static bool s_bTtySet = false;
static void RestoreTty (void) { if (s_bTtySet) tcsetattr (0, TCSANOW, &s_Tty); }
static void OnSignal (int nSig) { RestoreTty (); signal (nSig, SIG_DFL); raise (nSig); }

class CConsoleFile : public CDevice		// the command file, as if typed
{
public:
	CConsoleFile (const char *p) : m_f (p ? Open (p) : -1) {}
	int Read (void *p, size_t n) override
	{
		if (m_f < 0) return 0;
		int r = read (m_f, p, n);
		return r < 0 && errno == EAGAIN ? 0 : PanelFilter ((char *) p, r);	// (the panel's keys taken out)
	}
	int Write (const void *p, size_t n) override { return fwrite (p, 1, n, stdout); }
	int m_f;
private:
	static int Open (const char *p)
	{
		if (strcmp (p, "-")) return open (p, O_RDONLY);
		s_bInteractive = true;
		setvbuf (stdout, 0, _IONBF, 0);
		fcntl (0, F_SETFL, fcntl (0, F_GETFL) | O_NONBLOCK);
		if (tcgetattr (0, &s_Tty) == 0)		// (a key at a time, and no echo: lineedit.lua does both, as on the Pi)
		{
			struct termios Raw = s_Tty;
			Raw.c_lflag &= ~(ICANON | ECHO);
			Raw.c_cc[VMIN] = 0; Raw.c_cc[VTIME] = 0;
			s_bTtySet = tcsetattr (0, TCSANOW, &Raw) == 0;
			atexit (RestoreTty);
			signal (SIGINT, OnSignal); signal (SIGTERM, OnSignal); signal (SIGHUP, OnSignal);
		}
		return 0;
	}
};

// (interactive: the clock waits for the wall's)
static u64 s_nPaceStart, s_nWallStart;
static u64 WallNow (void) { struct timeval tv; gettimeofday (&tv, 0); return (u64) tv.tv_sec * 1000000 + tv.tv_usec; }
static void KeepPace (void)
{
	u64 nWall = WallNow ();
	if (!s_nWallStart) { s_nWallStart = nWall; s_nPaceStart = s_nNow; return; }
	u64 nAhead = s_nNow - s_nPaceStart, nPast = nWall - s_nWallStart;
	if (nAhead > nPast) usleep (nAhead - nPast > 20000 ? 20000 : nAhead - nPast);
}

// (interactive, and the card read: the clock catches the wall's up. On a Pi time goes on while Lua runs, and the
// timers, the sound and the tasks with it: the telnet console, which sleeps between its sends, wakes at a read
// and sends what a long run of Lua logs, where its 16 KB ran over. The tests' runs are not interactive: as before)
static void CatchUp (void)
{
	if (!s_bInteractive || !s_nWallStart || s_bInAdvance) return;
	u64 nAhead = s_nNow - s_nPaceStart, nPast = WallNow () - s_nWallStart;
	if (nPast > nAhead) Advance (nPast - nAhead > 100000 ? 100000 : nPast - nAhead);
}

void HostExit (int nCode) { PanelEnd (); fflush (0); RestoreTty (); _exit (nCode); }

// ---------------------------------------------------- the card: the image, under support/diskio.cpp
// HOST_CARD_FAIL="R W" in the environment: one read in R, one write in W fails (0: none), from
// HOST_CARD_FAIL_FROM_MS (default 1500: after the boot) on. Counted, not drawn: a run is the same again
// (tests/run-fuzz.sh --cardfail; what comes after a failure is what is tested: agents.md)
static unsigned s_nFailRead, s_nFailWrite;
static u64 s_nFailFrom = (getenv ("HOST_CARD_FAIL_FROM_MS") ? atoi (getenv ("HOST_CARD_FAIL_FROM_MS")) : 1500) * 1000ULL;
static bool s_bFailSet = getenv ("HOST_CARD_FAIL") && sscanf (getenv ("HOST_CARD_FAIL"), "%u %u", &s_nFailRead, &s_nFailWrite) >= 1;
static bool CardFails (unsigned &nCount, unsigned nEvery)
{
	return s_bFailSet && nEvery != 0 && s_nNow >= s_nFailFrom && ++nCount % nEvery == 0;
}

static class CCard : public CDevice
{
public:
	// (each waits for the card as the Pi's does, built with NO_BUSY_WAIT: the other tasks run meanwhile, as the
	// network's. A long run of reads lets the telnet console send the log. With no network there are none)
	int Read (void *p, size_t n) override { CatchUp (); CScheduler::Get ()->Yield (); return CardFails (m_nReads, s_nFailRead) ? -1 : Done (pread (m_f, p, n, m_nOffset), n); }
	int Write (const void *p, size_t n) override { CatchUp (); CScheduler::Get ()->Yield (); return CardFails (m_nWrites, s_nFailWrite) ? -1 : Done (pwrite (m_f, p, n, m_nOffset), n); }
	u64 Seek (u64 n) override { return m_nOffset = n; }
	u64 GetSize (void) const override { return lseek (m_f, 0, SEEK_END); }
	int Done (ssize_t r, size_t n) { return r == (ssize_t) n ? (int) n : -1; }
	int m_f = -1;
	u64 m_nOffset = 0;
	unsigned m_nReads = 0, m_nWrites = 0;
}
s_Card;
extern "C" {
DWORD get_fattime (void) { return (DWORD) (2026 - 1980) << 25 | 12 << 21 | 27 << 16; }
void *ff_memalloc (UINT n) { return malloc (n); }
void ff_memfree (void *p) { free (p); }
int ff_mutex_create (int) { return 1; }
void ff_mutex_delete (int) {}
// A real lock, as Circle's ffsystem.cpp has it: the card gives way to the other tasks in a transfer, and an FTP
// upload beside a save destroyed the file system without one
static unsigned s_nHeld[8], s_nUsers[8];		// (its task may take one again, as Circle's CMutex lets it)
static CTask *s_pHolder[8];
static void Take (int v)
{
	CTask *const pTask = CScheduler::Get ()->GetCurrentTask ();
	while (s_nHeld[v] != 0 && s_pHolder[v] != pTask) CScheduler::Get ()->Yield ();
	s_nHeld[v]++;
	s_pHolder[v] = pTask;
}
int ff_mutex_take (int v) { s_nUsers[v]++; Take (v); return 1; }
void ff_mutex_give (int v) { s_nUsers[v]--; s_nHeld[v]--; }
int ff_mutex_busy (int v) { return s_nUsers[v] != 0; }
void ff_mutex_let (int v)
{
	s_nHeld[v]--;
	CScheduler::Get ()->Yield ();
	Take (v);
}

// C's files on it (as circle-newlib's io.cpp has them: the same errno)
static int Errno (FRESULT r)
{
	switch (r)
	{
	case FR_OK: return 0;
	case FR_EXIST: return EEXIST;
	case FR_NO_FILE: case FR_INVALID_NAME: return ENOENT;
	case FR_NO_PATH: case FR_INVALID_DRIVE: return ENOTDIR;
	case FR_NOT_ENOUGH_CORE: return ENOMEM;
	case FR_TOO_MANY_OPEN_FILES: return ENFILE;
	default: return EACCES;
	}
}
static ssize_t CRead (void *c, char *p, size_t n)
{ UINT k; FRESULT r = f_read ((FIL *) c, p, n, &k); if (r) { errno = EIO; return -1; } return k; }
static ssize_t CWrite (void *c, const char *p, size_t n)
{ UINT k; FRESULT r = f_write ((FIL *) c, p, n, &k); if (r || k != n) { errno = r ? EIO : ENOSPC; return 0; } return k; }
static int CSeek (void *c, off64_t *o, int w)
{
	FIL *f = (FIL *) c;
	off64_t n = *o + (w == SEEK_CUR ? (off64_t) f_tell (f) : w == SEEK_END ? (off64_t) f_size (f) : 0);
	if (n < 0 || f_lseek (f, n) != FR_OK) { errno = EINVAL; return -1; }
	*o = n;
	return 0;
}
static int CClose (void *c) { FRESULT r = f_close ((FIL *) c); delete (FIL *) c; errno = Errno (r); return r ? -1 : 0; }
FILE *__real_fopen (const char *, const char *);
FILE *__wrap_fopen (const char *pPath, const char *pMode)
{
	if (pPath[0] == '/') return __real_fopen (pPath, pMode);
	bool bPlus = strchr (pMode, '+') != 0;
	BYTE m =   pMode[0] == 'r' ? (bPlus ? FA_READ | FA_WRITE : FA_READ)
		 : pMode[0] == 'w' ? FA_CREATE_ALWAYS | FA_WRITE | (bPlus ? FA_READ : 0)
		 : FA_OPEN_APPEND | FA_WRITE | (bPlus ? FA_READ : 0);
	FIL *f = new FIL;
	memset (f, 0, sizeof *f);
	FRESULT r = f_open (f, pPath, m);
	if (r != FR_OK) { delete f; errno = Errno (r); return 0; }
	return fopencookie (f, pMode, cookie_io_functions_t { CRead, CWrite, CSeek, CClose });
}
int __real_fclose (FILE *);
int __wrap_fclose (FILE *f) { return __real_fclose (f); }
int __wrap_remove (const char *p) { errno = Errno (f_unlink (p)); return errno ? -1 : 0; }
int __wrap_rename (const char *a, const char *b) { errno = Errno (f_rename (a, b)); return errno ? -1 : 0; }

extern uintptr_t lj_cstack_floor;
int char2int (char c) { return c; }
void assertion_failed (const char *p, const char *f, unsigned l) { printf ("assert %s %s:%u\n", p, f, l); HostExit (3); }
// (a reboot ends the run, as it ends QEMU's test: the stub that nothing stood for returned, from a function that may not)
// (HOST_REBOOT, the simulated Pi's: it comes back, as a Pi does, on the same card and console. The kept RAM does
// not: a power cycle's)
static char **s_argv;
void reboot (void)
{
	printf ("reboot\n");
	PanelEnd ();
	fflush (0);
	if (getenv ("HOST_REBOOT")) { RestoreTty (); execv ("/proc/self/exe", s_argv); }
	_exit (5);
}
}

// ------------------------------------------------------------------- the screen
// (0, so that a run is the same each time; sim.sh's are new)
u32 CBcmRandomNumberGenerator::GetNumber (void)
{
	u32 n = 0;
	if (getenv ("HOST_RANDOM")) getentropy (&n, sizeof n);
	return n;
}

CBcmFrameBuffer::CBcmFrameBuffer (unsigned w, unsigned h, unsigned d, unsigned, unsigned, unsigned, boolean) : CDisplay (RGB565), m_DMAChannel (0)
{
	m_InitTags.SetDepth.nValue = d;
	m_nBufferPtr = (u32) (uintptr) mmap (0, w * h * 2, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS | MAP_32BIT, -1, 0);
	m_nWidth = w; m_nHeight = h; m_nDepth = d;
}
CBcmFrameBuffer::~CBcmFrameBuffer (void) {}
boolean CBcmFrameBuffer::Initialize (void) { return TRUE; }
u32 CBcmFrameBuffer::GetWidth (void) const { return m_nWidth; }
u32 CBcmFrameBuffer::GetHeight (void) const { return m_nHeight; }
u32 CBcmFrameBuffer::GetDepth (void) const { return m_nDepth; }
u32 CBcmFrameBuffer::GetPitch (void) const { return m_nWidth * 2; }
u32 CBcmFrameBuffer::GetSize (void) const { return m_nWidth * m_nHeight * 2; }
u32 CBcmFrameBuffer::GetBuffer (void) const { return m_nBufferPtr; }

static struct { char *pTo; const char *pFrom; size_t nBytes; unsigned nCount, nTo, nFrom; } s_DMA;
CDMAChannel::CDMAChannel (unsigned, CInterruptSystem *) {}
CDMAChannel::~CDMAChannel (void) {}
void CDMAChannel::Cancel (void) {}
void CDMAChannel::SetCompletionRoutine (TDMACompletionRoutine *p, void *q) { m_pCompletionRoutine = p; m_pCompletionParam = q; }
void CDMAChannel::SetupMemCopy2D (void *to, const void *from, size_t n, unsigned c, size_t nTo, unsigned, size_t nFrom, boolean)
{ s_DMA = { (char *) to, (const char *) from, n, c, (unsigned) nTo, (unsigned) nFrom }; }
void CDMAChannel::Start (void)			// (done at once, and its interrupt)
{
	auto D = s_DMA;
	for (unsigned i = 0; i < D.nCount; i++)
		memcpy (D.pTo + i * (D.nBytes + D.nTo), D.pFrom + i * (D.nBytes + D.nFrom), D.nBytes);
	Advance (D.nBytes * D.nCount / 1000);		// (1 GB/s)
	(*m_pCompletionRoutine) (0, 0, TRUE, m_pCompletionParam);
}
boolean CDMAChannel::GetStatus (void) { return TRUE; }

// ---------------------------------------------------------------- memory, pins, the rest
static size_t s_nUsed = 0;
CHeapAllocator::CHeapAllocator (const char *) {}
CHeapAllocator::~CHeapAllocator (void) {}
void *CHeapAllocator::Allocate (size_t n) { s_nUsed += n; return aligned_alloc (64, (n + 63) & ~63ul); }
void CHeapAllocator::Free (void *p) { free (p); }
size_t CHeapAllocator::GetFreeSpace (void) const { return (this == &CMemorySystem::s_pThis->m_HeapLow ? 800ul << 20 : 0) - s_nUsed; }
// (the pins, the I2C bus and its display: panel.cpp)

// ------------------------------------------------------------------ the little kernel
static char s_Machine[4096];
static CLuaEngine *s_pLua;
static CConfig *s_pConfig;
static CScreenConsole *s_pScreen;
int main (int argc, char **argv)
{
	s_argv = argv;
	setvbuf (stdout, 0, _IOLBF, 0);
	if (argc < 3 || (s_Card.m_f = open (argv[1], O_RDWR)) < 0) return 2;
	new CDeviceNameService;
	CDeviceNameService::Get ()->AddDevice ("emmc1", &s_Card, TRUE);
	static FATFS Volume;
	if (f_mount (&Volume, "SD:", 1) != FR_OK) { printf ("no card\n"); return 2; }
	bool bPanel = PanelStart ();		// (before the console: its keys)
	bool bNet = NetStart ();
	CConsoleFile Console (argv[2]);
	new CTimer (0);
	CMemorySystem::s_pThis = (CMemorySystem *) calloc (1, sizeof (CMemorySystem));
	uintptr nKept = ((uintptr) MEM_COHERENT_REGION - PAGE_SIZE) & ~0xFFFul;	// (the RAM that lasts through a restart)
	if (mmap ((void *) nKept, 2 * PAGE_SIZE + 0x400000, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS | MAP_FIXED_NOREPLACE, -1, 0) == MAP_FAILED) { perror ("kept"); return 2; }
	CKeptRAM::Install ();
	static CLogger Logger (getenv ("LOGLEVEL") ? atoi (getenv ("LOGLEVEL")) : 3, CTimer::Get ());
	Logger.Initialize (&Console);
	Logger.Write ("logger", LogNotice, "Circle (host) started");
	if (bPanel) Logger.Write ("host", LogNotice, "the panel: knobs, a display on I2C (Ctrl-T: its keys)");
	if (bNet) Logger.Write ("host", LogNotice, "the network: this computer's (%s)", getenv ("HOST_NET"));
	if (unsigned nTrace = CKernelOptions::Get ()->GetAppOptionDecimal ("trace", 0)) md_trace_set_mask (nTrace);	// (as kernel.cpp: run.sh -a trace=4, the display)
	s_pScreen = new CScreenConsole;
	s_pScreen->AttachLogger (&Logger);
	s_pConfig = new CConfig ("minidexed.lua");
	char Here; lj_cstack_floor = (uintptr_t) &Here - 96 * 1024;	// (the Pi's stack is 128 KB. Not the engine's: a reset kept it)
	s_pLua = new CLuaEngine;
	if (!s_pLua->Initialize ()) return 2;
	CLuaAPI::SetEngine (s_pLua);
	CLuaAPI::SetConsole (&Console);
	static md_loop_info Loop;
	CLuaAPI::SetLoopStats (&Loop);
	s_pConfig->Load (s_pLua);
	auto Watch = [] { s_pLua->StartWatchdog (s_pConfig->GetLuaLateNote (), s_pConfig->GetLuaWatchdogStop (), s_pConfig->GetLuaWatchdogReboot (), 0, 0, 0); };
	Watch ();
	if (s_pConfig->GetScreenEnabled () && s_pScreen->Start ()) CLuaAPI::SetScreenConsole (s_pScreen);
	s_pLua->RunString ("require('screen').boot_splash()", "=splash");
	s_pScreen->SetBooting (false);
	CMiniDexed *p = new CMiniDexed (s_pConfig, (CInterruptSystem *) s_Machine, (CGPIOManager *) s_Machine, (CI2CMaster *) s_Machine, 0);
	if (!p->Initialize ()) return 2;
	CLuaAPI::SetSynthesizer (s_pSynth = p);
	CArena::Large ().Setup (malloc (256 << 20), 256 << 20);
	CLuaEngine::SetMemoryLimit (s_pConfig->GetLuaMemoryLimit ());
	if (!s_pLua->Start ()) { printf ("Lua did not start\n"); return 2; }
	if (bPanel) PadCommandAdd (s_pLua);
	unsigned nPassUs = getenv ("PASS_US") ? atoi (getenv ("PASS_US")) : 200;
	for (;;)
	{
		Loop.passes++;
		p->Process (PadPlugged ());
		p->RecordSlice ();
		CFileTask::Step ();			// (a task on a Pi)
		s_pLua->Tick ();
		if (s_pLua->HasStopped ()) { printf ("Lua stopped\n"); HostExit (4); }
		CLuaEngine::TResetRequest R = s_pLua->TakeResetRequest ();
		if (R != CLuaEngine::ResetNone)
		{
			CLuaAPI::ClearQueue ();
			CLuaAPI::CallHook ("console", "before_reset");
			CLuaAPI::CloseUDPSockets ();
			s_pScreen->Reset ();
			s_pLua->Restart (R == CLuaEngine::ResetSafe);
			s_pConfig->Reload (s_pLua);
			if (!s_pLua->Start ()) { printf ("Lua did not start again\n"); return 2; }
			if (bPanel) PadCommandAdd (s_pLua);
		}
		if (CLuaAPI::USBRequested ()) CLuaAPI::SetUSBStarted (true);
		s_pScreen->Update ();
		Advance (nPassUs);
		if (s_bInteractive) KeepPace ();
	}
}
CMemorySystem *CMemorySystem::Get (void) { return s_pThis; }
CMachineInfo *CMachineInfo::Get (void) { return (CMachineInfo *) s_Machine; }
TMachineModel CMachineInfo::GetMachineModel (void) const { return MachineModel3B; }
const char *CMachineInfo::GetMachineName (void) const { return "Raspberry Pi 3 Model B"; }
void *operator new[] (size_t n, int) { return ::operator new[] (n); }
void *operator new (size_t n, int) { return ::operator new (n); }
extern "C" void HostStub (const char *pName)	// (a driver's function nobody stands for: said once)
{
	if (getenv ("STUBS")) printf ("host: no %s here\n", pName);
}
extern "C" FILE *__wrap_fopen64 (const char *p, const char *m) { return __wrap_fopen (p, m); }
