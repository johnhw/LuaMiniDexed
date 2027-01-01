// circle-host.h: what Circle's TCP/IP stack and our network services need of
// the rest of the kernel, on the host: a clock that runs only while the tasks
// give way (g_nMicros), kernel timers, the scheduler on ucontext, a network
// device that is two queues of frames, FatFs as a map of files.
// (tcpip-test.sh makes circle/timer.h and the others, which include this.)
#ifndef _circle_host_h
#define _circle_host_h

#include <assert.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <ucontext.h>
#include <deque>
#include <functional>
#include <map>
#include <string>
#include <vector>

typedef uint8_t u8;
typedef uint16_t u16;
typedef uint32_t u32;
typedef uint64_t u64;
typedef uintptr_t uintptr;
typedef int boolean;
#define FALSE 0
#define TRUE 1
#define TASK_LEVEL 0
#define IRQ_LEVEL 1
#define TASK_STACK_SIZE 0x40000			// (the sanitizers' frames are big)
#define DMA_BUFFER(type, name, size) type name[size]
#define DATA_CACHE_LINE_LENGTH_MAX 64
#define IS_CACHE_ALIGNED(ptr, size) (((uintptr) (ptr) & (DATA_CACHE_LINE_LENGTH_MAX-1)) == 0)
#define DEBUG_HEXDUMP_ASCII 1
static inline void DebugHexDump (const void *, unsigned, const char *, unsigned = 0) {}

static inline u16 le2be16 (u16 n) { return __builtin_bswap16 (n); }
static inline u16 be2le16 (u16 n) { return __builtin_bswap16 (n); }
static inline u32 le2be32 (u32 n) { return __builtin_bswap32 (n); }
static inline u32 be2le32 (u32 n) { return __builtin_bswap32 (n); }
static inline void EnableIRQs () {}
static inline void DataSyncBarrier () {}

class CString
{
public:
	CString (const char *p = "") : m_s (p ? p : "") {}
	operator const char * () const { return m_s.c_str (); }
	const char *operator= (const char *p) { m_s = p; return p; }
	size_t GetLength () const { return m_s.size (); }
	void Append (const char *p) { m_s += p; }
	void Format (const char *pFormat, ...)
	{
		char Buffer[2048];
		va_list v;
		va_start (v, pFormat);
		vsnprintf (Buffer, sizeof Buffer, pFormat, v);
		va_end (v);
		m_s = Buffer;
	}
private:
	std::string m_s;
};

class CSpinLock
{
public:
	CSpinLock (unsigned = IRQ_LEVEL) {}
	void Acquire () {}
	void Release () {}
};

class CDevice
{
public:
	virtual ~CDevice () {}
	virtual int Read (void *, size_t) { return -1; }
	virtual int Write (const void *, size_t n) { return n; }
};

class CBcmRandomNumberGenerator
{
public:
	u32 GetNumber () { return 0x12345678; }
};

// (LOG=1: the log is shown)
enum TLogSeverity { LogPanic, LogError, LogWarning, LogNotice, LogDebug };
class CLogger
{
public:
	static CLogger *Get () { static CLogger s; return &s; }
	void Write (const char *pSource, TLogSeverity Severity, const char *pFormat, ...)
	{
		if (Severity == LogPanic || getenv ("LOG"))
		{
			va_list v;
			va_start (v, pFormat);
			printf ("[%s] ", pSource);
			vprintf (pFormat, v);
			printf ("\n");
			va_end (v);
		}
		if (Severity == LogPanic) abort ();
	}
};
#define LOGMODULE(name) static const char From[] = name
#define LOGNOTE(...) CLogger::Get ()->Write (From, LogNotice, __VA_ARGS__)
#define LOGERR(...) CLogger::Get ()->Write (From, LogError, __VA_ARGS__)
#define LOGWARN(...) CLogger::Get ()->Write (From, LogWarning, __VA_ARGS__)
#define LOGDBG(...) CLogger::Get ()->Write (From, LogDebug, __VA_ARGS__)

#define HZ 100
#define CLOCKHZ 1000000
#define MSEC2HZ(ms) ((ms) * HZ / 1000)
typedef uintptr TKernelTimerHandle;
typedef void TKernelTimerHandler (TKernelTimerHandle, void *, void *);
extern u64 g_nMicros;
class CTimer
{
public:
	static CTimer *Get ();
	static unsigned GetClockTicks () { return (unsigned) g_nMicros; }
	static u64 GetClockTicks64 () { return g_nMicros; }
	unsigned GetTicks () const { return g_nMicros / 10000; }
	unsigned GetUptime () const { return g_nMicros / 1000000; }
	unsigned GetTime () const { return GetUptime (); }
	TKernelTimerHandle StartKernelTimer (unsigned nDelay, TKernelTimerHandler *, void * = 0, void * = 0);
	void CancelKernelTimer (TKernelTimerHandle);
};

enum TTaskState { TaskStateReady, TaskStateBlocked, TaskStateBlockedWithTimeout, TaskStateSleeping,
		  TaskStateTerminated };
class CTask
{
public:
	CTask (unsigned nStack = TASK_STACK_SIZE, boolean bSuspended = FALSE);
	virtual ~CTask ();
	virtual void Run () {}
	void Start () { m_bSuspended = FALSE; }
	void SetName (const char *) {}

	TTaskState m_State;
	unsigned m_nWake;
	boolean m_bSuspended;
	CTask *m_pWaitListNext;
	char *m_pStack;
	ucontext_t m_Context;
};

class CScheduler
{
public:
	static CScheduler *Get ();
	void Yield ();
	void Sleep (unsigned n) { usSleep (n * 1000000); }
	void MsSleep (unsigned n) { usSleep (n * 1000); }
	void usSleep (unsigned);
	boolean BlockTask (CTask **ppList, unsigned nMicros, const volatile boolean *pState = 0);
	void WakeTasks (CTask **ppList);
};

class CPHYTask
{
public:
	template <class T> CPHYTask (T) {}	// (the device's type)
};

// FatFs, as much as the FTP worker uses
typedef unsigned UINT;
enum FRESULT { FR_OK, FR_DISK_ERR, FR_NO_FILE, FR_NO_PATH, FR_EXIST, FR_INT_ERR };
#define FF_VOLUME_STRS "SD", "USB"
#define FF_MAX_LFN 255
#define FA_READ 1
#define FA_WRITE 2
#define FA_CREATE_ALWAYS 8
#define AM_DIR 16
extern std::map<std::string, std::string> g_Disk;
extern std::string g_BadFile;			// (a listing fails at this one)
struct FATFS { int ldrv; };
struct FIL { std::string Name; size_t nAt; struct { FATFS *fs; } obj; };
struct DIR { std::string Path, After; };		// (a folder is where files are)
struct FILINFO { u8 fattrib; unsigned fsize; u16 fdate, ftime; char fname[256]; };
FRESULT f_open (FIL *, const char *, int);
FRESULT f_read (FIL *, void *, UINT, UINT *);
FRESULT f_write (FIL *, const void *, UINT, UINT *);
FRESULT f_stat (const char *, FILINFO *);
FRESULT f_unlink (const char *);
FRESULT f_rename (const char *, const char *);
FRESULT f_replace (const char *, const char *);
static inline FRESULT f_close (FIL *) { return FR_OK; }
static inline int ff_mutex_take (int) { return 1; }
static inline void ff_mutex_give (int) {}
static inline FRESULT f_mkdir (const char *) { return FR_OK; }
static inline FRESULT f_opendir (DIR *, const char *) { return FR_OK; }
static inline FRESULT f_closedir (DIR *) { return FR_OK; }
FRESULT f_findfirst (DIR *, FILINFO *, const char *, const char *);
FRESULT f_findnext (DIR *, FILINFO *);

// Of ours
extern "C++" void md_fs_note (char, const char *);
struct CBootMode
{
	enum TMode { Normal, ReadOnly, Unknown };
	static bool IsLocked () { return false; }
	static TMode Get () { return Normal; }
	static const char *GetName (TMode) { return "normal"; }
};
struct CRAMCard
{
	static bool IsOn () { return false; }
	static bool Holds (const FIL &) { return true; }
	static unsigned GetUnwritten () { return 0; }
};
static inline const char *md_sdram_sync () { return 0; }
struct CLuaEngine
{
	static CLuaEngine *Get () { static CLuaEngine s; return &s; }
	void RequestReboot (CBootMode::TMode) {}
	bool IsInTick (void) const { return false; }
};

#endif
