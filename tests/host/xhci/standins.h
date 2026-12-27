// What Circle's USB stack includes of the rest of Circle, for plug-test.cpp:
// xhci-test.sh makes each of those headers one that includes this. world.cpp has
// the functions.
#pragma once
#include <ctype.h>
#include <new>
#include <stdarg.h>
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/types.h>

extern "C" void assertion_failed (const char *pExpr, const char *pFile, int nLine);
#undef assert
#define assert(e) ((e) ? (void) 0 : assertion_failed (#e, __FILE__, __LINE__))
#define ASSERT_STATIC(c) static_assert (c)

typedef unsigned char u8; typedef unsigned short u16; typedef unsigned int u32; typedef unsigned long u64;
typedef signed char s8; typedef signed short s16; typedef signed int s32; typedef signed long s64;
typedef long intptr; typedef unsigned long uintptr;
typedef bool boolean;
#define FALSE false
#define TRUE true
#include <circle/macros.h>

// sysconfig.h (the drivers left out are the build's: xhci-test.sh)
#define NO_BUSY_WAIT
#define ARM_ALLOW_MULTI_CORE
#define REALTIME
#define USE_USB_SOF_INTR
#define DEFAULT_KEYMAP "US"
#define MEM_KERNEL_END 0x1000
#define HEAP_DMA30 1
#define PAGE_SIZE 4096
enum { TASK_LEVEL, IRQ_LEVEL, FIQ_LEVEL };

// synchronize.h, spinlock.h
#define DataMemBarrier()
#define DataSyncBarrier()
#define PeripheralEntry()
#define PeripheralExit()
#define CleanAndInvalidateDataCacheRange(a, n)
#define DATA_CACHE_LINE_LENGTH_MAX 64
#define DMA_BUFFER(type, name, num) \
	type name[((num) * sizeof (type) + 63) / 64 * 64 / sizeof (type)] __attribute__ ((aligned (64)))
#define IS_CACHE_ALIGNED(ptr, size) ((((uintptr) (ptr)) & 63) == 0 && ((size) & 63) == 0)
void EnterCritical (unsigned nLevel = IRQ_LEVEL);
void LeaveCritical (void);
unsigned CurrentExecutionLevel (void);

class CSpinLock
{
public:
	CSpinLock (unsigned nLevel = IRQ_LEVEL) : m_nLevel (nLevel), m_bHeld (false) {}
	void Acquire (void) { if (m_nLevel) EnterCritical (); assert (!m_bHeld); m_bHeld = true; }
	void Release (void) { assert (m_bHeld); m_bHeld = false; if (m_nLevel) LeaveCritical (); }

private:
	unsigned m_nLevel;
	bool m_bHeld;
};

// classallocator.h: the requests are counted (Circle has 256, then halts)
extern int g_nRequests;
#define DECLARE_CLASS_ALLOCATOR public:							\
	void *operator new (size_t n)							\
	{										\
		if (++g_nRequests > 256) assertion_failed ("a request is left", "", 0);	\
		return malloc (n);							\
	}										\
	void operator delete (void *p) { if (p) g_nRequests--; free (p); }
#define IMPLEMENT_CLASS_ALLOCATOR(c)
#define INIT_PROTECTED_CLASS_ALLOCATOR(a, b, c)

// new.h, memory.h, memio.h
void *operator new (size_t n, int);
void *operator new[] (size_t n, int);
enum { COHERENT_SLOT_XHCI_START = 0, COHERENT_SLOT_XHCI_END = 3 * 1024 * 1024 / PAGE_SIZE - 1 };
struct CMemorySystem { static uintptr GetCoherentPage (unsigned nSlot); };
static inline u16 read16 (uintptr) { return 0x100; }

// timer.h, scheduler.h, interrupt.h
#define HZ 100
#define CLOCKHZ 1000000
#define MSEC2HZ(ms) ((ms) * HZ / 1000)
typedef uintptr TKernelTimerHandle;
typedef void TKernelTimerHandler (TKernelTimerHandle hTimer, void *pParam, void *pContext);
class CTimer
{
public:
	static CTimer *Get (void);
	unsigned GetTicks (void) const;
	static unsigned GetClockTicks (void);
	void MsDelay (unsigned n) { SimpleMsDelay (n); }
	void usDelay (unsigned n) { SimpleusDelay (n); }
	static void SimpleMsDelay (unsigned nMs);
	static void SimpleusDelay (unsigned nUs);
	TKernelTimerHandle StartKernelTimer (unsigned nDelay, TKernelTimerHandler *pHandler,
					     void *pParam = 0, void *pContext = 0);
	void CancelKernelTimer (TKernelTimerHandle hTimer);
};

class CScheduler
{
public:
	static CScheduler *Get (void);
	void Yield (void);
	void MsSleep (unsigned nMs) { CTimer::SimpleMsDelay (nMs); }
};

typedef void TIRQHandler (void *);
struct CInterruptSystem
{
	void ConnectIRQ (unsigned, TIRQHandler *pHandler, void *pParam);
	void DisconnectIRQ (unsigned);
};

// logger.h, debug.h
enum TLogSeverity { LogPanic, LogError, LogWarning, LogNotice, LogDebug, LogTrace };
struct CLogger
{
	static CLogger *Get (void);
	void Write (const char *pFrom, TLogSeverity Severity, const char *pMessage, ...);
	void WriteV (const char *pFrom, TLogSeverity Severity, const char *pMessage, va_list Args);
};
#define LOGMODULE(name) static const char From[] = name
#define LOGPANIC(...) CLogger::Get ()->Write (From, LogPanic, __VA_ARGS__)
#define LOGERR(...) CLogger::Get ()->Write (From, LogError, __VA_ARGS__)
#define LOGWARN(...) CLogger::Get ()->Write (From, LogWarning, __VA_ARGS__)
#define LOGNOTE(...) CLogger::Get ()->Write (From, LogNotice, __VA_ARGS__)
#define LOGDBG(...) CLogger::Get ()->Write (From, LogDebug, __VA_ARGS__)
#define LOGTRACE(...) CLogger::Get ()->Write (From, LogTrace, __VA_ARGS__)
#define debug_hexdump(p, n, from) ((void) 0)

// koptions.h, bcm2711.h, bcmpciehostbridge.h, bcmpropertytags.h
#define USB_MIDI_BOOST_NO_DELAY_ON_IDLE 1
#define USB_MIDI_BOOST_EARLY_RESUBMIT 2
#define USB_MIDI_BOOST_NO_COMPLETE_ON_NAK 4
struct CKernelOptions
{
	static CKernelOptions *Get (void) { static CKernelOptions s; return &s; }
	unsigned GetUSBPowerDelay (void) { return 0; }
	const char *GetUSBIgnore (void) { return ""; }
	unsigned GetUSBBoost (void) { return 0; }
	boolean GetUSBFullSpeed (void) { return FALSE; }
	const char *GetKeyMap (void) { return "US"; }
};

#define ARM_XHCI0_BASE 0x600000000UL
#define ARM_IRQ_PCIE_HOST_INTA 1
#define PCIE_BUS_ONBOARD 0
#define PCIE_BUS_XHCI 0
struct CBcmPCIeHostBridge
{
	CBcmPCIeHostBridge (unsigned, CInterruptSystem *) {}
	boolean Initialize (void) { return TRUE; }
	boolean EnableDevice (u32, unsigned, unsigned) { return TRUE; }
	static u64 GetDMAAddress (unsigned) { return 0; }
	void DumpStatus (unsigned, unsigned) {}
};

enum { PROPTAG_NOTIFY_XHCI_RESET, PROPTAG_GET_MAC_ADDRESS };
struct TPropertyTagMACAddress { u8 Address[6]; u8 Padding[2]; };
struct TPropertyTagSimple { u32 nValue; };
struct CBcmPropertyTags { boolean GetTag (u32, void *, unsigned, unsigned = 0) { return TRUE; } };

// util.h
static inline u16 bswap16 (u16 v) { return __builtin_bswap16 (v); }
static inline u32 bswap32 (u32 v) { return __builtin_bswap32 (v); }
#define le2be16 bswap16
#define le2be32 bswap32
#define be2le16 bswap16
#define be2le32 bswap32
static inline u32 ether_crc (size_t, const u8 *) { return 0; }
