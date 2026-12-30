//
// luaapi.cpp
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
// The generic part of the Lua API: event queue, console, tracing, time and
// files. The natives by area are in synthapi.cpp, sysapi.cpp, netapi.cpp, screenapi.cpp and recordapi.cpp.
//
#include "luaapi.h"
#include "trace.h"
#include "luaengine.h"
#include "inflate.h"
#include "blackbox.h"
#include "filetask.h"
#include "filework.h"
#include "net/ftpworker.h"
#include "net/telnet.h"
#include <circle/device.h>
#include <circle/koptions.h>
#include <circle/startup.h>
#include <circle/logger.h>
#include <circle/synchronize.h>
#include <circle/timer.h>
#include <circle/string.h>
#include <fatfs/ff.h>
#include <fatfs/diskio.h>
#include <assert.h>
#include <string.h>
#include <stdarg.h>
#include <stdio.h>

extern "C"
{
#include <lua.h>
#include <lauxlib.h>
}

LOGMODULE ("luaapi");

// The event queue's devices, and its ring for long messages (SysEx): Lua
// has the ring's size as a constant (LongBufferSize)
static const unsigned MaxDevices = 16;
static const unsigned LongBufferSize = 16384;		// power of 2

// ---------------------------------------------------------------------------
// Registration

// The trace categories (trace.h's bits) by name: the lines' prefix, and
// Lua's (native.constants.trace)
static const struct { unsigned nBit; const char *pName; } TraceCategories[] =
{
	{TraceSynth, "synth"}, {TraceMIDI, "midi"}, {TraceLCD, "lcd"}, {TraceMenu, "menu"},
	{TraceEvent, "event"}, {TraceDisplay, "display"}, {TraceNet, "net"}, {TraceGPIO, "gpio"},
};

void CLuaAPI::Register (lua_State *L)
{
	lua_newtable (L);

	lua_pushstring (L, LUAAPI_STR (LUAAPI_TYPES SCREENINFO_TYPES FEATURE_TYPES));
	lua_setfield (L, -2, "cdef");

	int i = 1;
#define LUAAPI_ENTRY(type, name, params)				\
	lua_createtable (L, 3, 0);					\
	lua_pushstring (L, #name);					\
	lua_rawseti (L, -2, 1);						\
	lua_pushlightuserdata (L, (void *) name);			\
	lua_rawseti (L, -2, 2);						\
	lua_pushstring (L, LUAAPI_STR (type (*) params));		\
	lua_rawseti (L, -2, 3);						\
	lua_rawseti (L, -2, i++);
	LUAAPI_FUNCTIONS (LUAAPI_ENTRY)

	lua_newtable (L);
	i = 1;
	LUAAPI_TEST_FUNCTIONS (LUAAPI_ENTRY)
	lua_setfield (L, -2, "test");
#undef LUAAPI_ENTRY

	// The numbers Lua must agree with C++ on, by name
	lua_newtable (L);
	lua_pushnumber (L, LOGGER_BUFSIZE);	// md_log_read's most
	lua_setfield (L, -2, "LogSize");
	lua_pushnumber (L, LongBufferSize);	// the longest message queued (SysEx)
	lua_setfield (L, -2, "LongBufferSize");
	lua_pushstring (L, RecoveryTempSuffix);	// (ftpworker.h)
	lua_setfield (L, -2, "RecoveryTempSuffix");
	lua_pushstring (L, RecoveryOldSuffix);
	lua_setfield (L, -2, "RecoveryOldSuffix");
	lua_newtable (L);			// trace = { synth = 1, ... } (lua/trace.lua)
	for (const auto &C : TraceCategories)
	{
		lua_pushnumber (L, C.nBit);
		lua_setfield (L, -2, C.pName);
	}
	lua_setfield (L, -2, "trace");
	lua_pushnumber (L, CBlackBox::Events + CBlackBox::AudioEvents);	// md_box_events' and md_box_log's most
	lua_setfield (L, -2, "BoxEvents");
	lua_pushnumber (L, CBlackBox::LogSize);
	lua_setfield (L, -2, "BoxLogSize");
	lua_pushnumber (L, CLuaEngine::RebootLatestSeconds);	// s; card.lua's RebootWait is within it
	lua_setfield (L, -2, "RebootLatest");
	// (md_file_ask's nWork, and the results that are not FatFs's: lua/files.lua)
	static const struct { const char *pName; int nValue; } FileNames[] =
	{
		{"write", CFileWork::WorkWrite}, {"read", CFileWork::WorkRead}, {"list", CFileWork::WorkList},
		{"stat", CFileWork::WorkStat}, {"mkdir", CFileWork::WorkMakeDir}, {"remove", CFileWork::WorkRemove},
		{"replace", CFileWork::WorkReplace}, {"Full", -CFileWork::ErrorFull}, {"Large", -CFileWork::ErrorLarge},
	};
	lua_newtable (L);
	for (const auto &F : FileNames)
	{
		lua_pushnumber (L, F.nValue);
		lua_setfield (L, -2, F.pName);
	}
	lua_setfield (L, -2, "files");
	SetConstants (L);
	lua_setfield (L, -2, "constants");

	lua_setglobal (L, "_NATIVE");
}

// ---------------------------------------------------------------------------
// Event queue
//
// Producers run on core 0, in IRQ handlers (USB MIDI) or in tasks and the
// main loop (network, console). The consumer is Lua in the main loop on core
// 0. A critical section (IRQs off on core 0) is enough to protect the queue.
// Messages longer than 4 bytes (SysEx) go into a separate byte ring.

static const unsigned EventQueueSize = 512;		// power of 2
// The queue's last entries take only the messages that end sound (below):
// a burst of other messages (a controller sweep, say) that fills the queue
// cannot leave notes stuck
static const unsigned EventReserve = 64;

static const unsigned MaxDeviceName = 32;
static char s_DeviceNames[MaxDevices][MaxDeviceName];
static char s_DeviceProducts[MaxDevices][MaxDeviceName];
static unsigned s_nDevices = 0;

// SHARED: interrupts, tasks and the main loop push, Lua takes; guard: irq off
static md_event s_EventQueue[EventQueueSize];
static unsigned s_nEventIn = 0;
static unsigned s_nEventOut = 0;

// SHARED: as the queue; guard: irq off
static uint8_t s_LongBuffer[LongBufferSize];
static unsigned s_nLongIn = 0;
static unsigned s_nLongOut = 0;
static unsigned s_nLongPending = 0;	// bytes of the last popped event, still unread

static unsigned s_nDropped = 0;

// A message that ends sound was dropped even so (over EventReserve of them
// behind a full queue; or CLuaAPI::TGEndLost): md_ev_pop says it, once the
// queue is empty, as an event MD_EV_LOST, and Lua lets every note go. Not
// again within LostEveryUs, as the TGs' queues may be full for a chunk yet.
// SHARED: as the queue; guard: irq off
static bool s_bEndLost = false;
static unsigned s_nLastLost = 0;
static const unsigned LostEveryUs = 50000;

unsigned CLuaAPI::RegisterDevice (const char *pName)
{
	assert (pName != 0);

	for (unsigned i = 0; i < s_nDevices; i++)
	{
		if (strcmp (s_DeviceNames[i], pName) == 0)
		{
			return i;
		}
	}

	if (s_nDevices >= MaxDevices)
	{
		LOGWARN ("Too many event devices, %s not registered", pName);

		return MaxDevices;
	}

	strncpy (s_DeviceNames[s_nDevices], pName, MaxDeviceName - 1);

	return s_nDevices++;
}

void CLuaAPI::SetDeviceProduct (const char *pName, const char *pProduct)
{
	assert (pName != 0);

	for (unsigned i = 0; i < s_nDevices; i++)
	{
		if (strcmp (s_DeviceNames[i], pName) == 0)
		{
			strncpy (s_DeviceProducts[i], pProduct != 0 ? pProduct : "", MaxDeviceName - 1);
		}
	}
}

bool CLuaAPI::PushMIDI (unsigned nDevice, const uint8_t *pMessage,
			size_t nLength, unsigned nCable)
{
	return Push (nDevice, MD_EV_MIDI, pMessage, nLength, nCable);
}

bool CLuaAPI::PushRaw (unsigned nDevice, unsigned nKind, const uint8_t *pData, size_t nLength)
{
	return Push (nDevice, nKind, pData, nLength, 0);
}

// Note off (or on with velocity 0), a pedal let go (CC 64, 66, 67 or 69
// under 64), the panic CCs (120, 121, 123), System Reset; and any PC
// keyboard report, as only Lua knows which keys it lets go (it comes once a
// key changes: unplugged, its last, with no key down)
static bool EndsSound (unsigned nKind, const uint8_t *pMessage, size_t nLength)
{
	if (nKind == MD_EV_KEYS)
	{
		return true;
	}
	if (nKind != MD_EV_MIDI)
	{
		return false;
	}

	uint8_t uchStatus = pMessage[0];
	switch (uchStatus & 0xF0)
	{
	case 0x80:
		return true;

	case 0x90:
		return nLength >= 3 && pMessage[2] == 0;

	case 0xB0:
		if (nLength < 3)
		{
			return false;
		}
		switch (pMessage[1])
		{
		case 120: case 121: case 123:
			return true;

		case 64: case 66: case 67: case 69:
			return pMessage[2] < 64;

		default:
			return false;
		}

	default:
		return uchStatus == 0xFF;
	}
}

bool CLuaAPI::Push (unsigned nDevice, unsigned nKind, const uint8_t *pMessage,
		    size_t nLength, unsigned nCable)
{
	if (nDevice >= MaxDevices || nLength == 0 || nLength > 0xFFFF)
	{
		return false;
	}

	EnterCritical ();

	bool bLong = nLength > sizeof (((md_event *) 0)->data);
	unsigned nUsed = s_nEventIn - s_nEventOut;
	if (   nUsed >= EventQueueSize
	    || (   nUsed >= EventQueueSize - EventReserve
		&& !EndsSound (nKind, pMessage, nLength))
	    || (bLong && s_nLongIn - s_nLongOut + nLength > LongBufferSize))
	{
		s_nDropped++;
		if (EndsSound (nKind, pMessage, nLength))
		{
			s_bEndLost = true;
		}

		LeaveCritical ();

		return false;
	}

	md_event *pEvent = &s_EventQueue[s_nEventIn % EventQueueSize];
	pEvent->time = CTimer::GetClockTicks ();
	pEvent->length = (uint16_t) nLength;
	pEvent->device = (uint8_t) nDevice;
	pEvent->cable = (uint8_t) nCable;
	pEvent->kind = (uint8_t) nKind;
	pEvent->late = 0;
	memset (pEvent->data, 0, sizeof pEvent->data);

	if (bLong)
	{
		for (size_t i = 0; i < nLength; i++)
		{
			s_LongBuffer[s_nLongIn++ % LongBufferSize] = pMessage[i];
		}
	}
	else
	{
		memcpy (pEvent->data, pMessage, nLength);
	}

	s_nEventIn++;

	LeaveCritical ();

	return true;
}

// Skips the bytes of a long event that Lua did not read
static void SkipPendingLong (void)
{
	s_nLongOut += s_nLongPending;
	s_nLongPending = 0;
}

int md_ev_pop (md_event *pEvent)
{
	if (pEvent == 0)
	{
		return 0;
	}

	EnterCritical ();

	SkipPendingLong ();

	if (s_nEventOut == s_nEventIn)
	{
		bool bLost =    (s_bEndLost || CLuaAPI::TGEndLost ())
			     && CTimer::GetClockTicks () - s_nLastLost >= LostEveryUs;
		if (bLost)
		{
			s_bEndLost = CLuaAPI::TGEndLost () = false;
			s_nLastLost = CTimer::GetClockTicks ();
			memset (pEvent, 0, sizeof *pEvent);
			pEvent->time = s_nLastLost;
			pEvent->length = 1;
			pEvent->kind = MD_EV_LOST;
		}

		LeaveCritical ();

		return bLost ? 1 : 0;
	}

	*pEvent = s_EventQueue[s_nEventOut++ % EventQueueSize];
	if (pEvent->length > sizeof pEvent->data)
	{
		s_nLongPending = pEvent->length;
	}

	LeaveCritical ();

	return 1;
}

// Copies the bytes of the last popped long event (up to nSize bytes)
unsigned md_ev_read_long (uint8_t *pBuffer, unsigned nSize)
{
	if (pBuffer == 0)
	{
		nSize = 0;		// (the message is still used up)
	}

	EnterCritical ();

	unsigned nCount = s_nLongPending < nSize ? s_nLongPending : nSize;
	for (unsigned i = 0; i < nCount; i++)
	{
		pBuffer[i] = s_LongBuffer[(s_nLongOut + i) % LongBufferSize];
	}

	SkipPendingLong ();

	LeaveCritical ();

	return nCount;
}

const char *md_ev_device_name (unsigned nDevice)
{
	return nDevice < s_nDevices ? s_DeviceNames[nDevice] : "";
}

const char *md_ev_device_product (unsigned nDevice)
{
	return nDevice < s_nDevices ? s_DeviceProducts[nDevice] : "";
}

unsigned md_ev_dropped (void)
{
	return s_nDropped + CLuaAPI::GetTGEventsDropped ();
}

void CLuaAPI::MarkLateNoteOns (unsigned nMaxAgeUs)
{
	EnterCritical ();

	unsigned nNow = CTimer::GetClockTicks ();
	for (unsigned i = s_nEventOut; i != s_nEventIn; i++)
	{
		md_event *pEvent = &s_EventQueue[i % EventQueueSize];
		if (   pEvent->kind == MD_EV_MIDI && pEvent->length >= 3
		    && (pEvent->data[0] & 0xF0) == 0x90 && pEvent->data[2] != 0
		    && nNow - pEvent->time > nMaxAgeUs)
		{
			pEvent->late = 1;
		}
	}

	LeaveCritical ();
}

static void CloseDirs (void);

void CLuaAPI::ClearQueue (void)
{
	EnterCritical ();

	s_nEventOut = s_nEventIn;
	s_nLongOut = s_nLongIn;
	s_nLongPending = 0;

	LeaveCritical ();

	CloseDirs ();		// (the Lua that listed them is gone)
	CFileTask::Finish ();	// (and what it was writing is written)
}

// ---------------------------------------------------------------------------
// Serial console

static CDevice *s_pConsole = 0;

void CLuaAPI::SetConsole (CDevice *pDevice)
{
	s_pConsole = pDevice;
}

static CLuaEngine *s_pEngine = 0;

void CLuaAPI::SetEngine (CLuaEngine *pEngine)
{
	s_pEngine = pEngine;
}

bool CLuaAPI::CallHook (const char *pModule, const char *pFunction)
{
	// (no state: a restart that failed, which Reset's hook still meets)
	return    s_pEngine != 0 && s_pEngine->GetState () != 0
	       && s_pEngine->CallFunction (pModule, pFunction, 0, 0);
}

// Reads the bytes received so far, without waiting. Returns their number.
static char s_Unread[4096];
static unsigned s_nUnread = 0;
static unsigned s_nUnreadPos = 0;

// The text goes before what is still unread (an earlier reset's)
void md_con_unread (const char *pText, unsigned nLength)
{
	if (pText == 0)
	{
		return;
	}
	static char Rest[sizeof s_Unread];
	unsigned nRest = s_nUnread - s_nUnreadPos;
	memcpy (Rest, s_Unread + s_nUnreadPos, nRest);

	if (nLength > sizeof s_Unread)
	{
		nLength = sizeof s_Unread;
	}
	if (nRest > sizeof s_Unread - nLength)
	{
		nRest = sizeof s_Unread - nLength;
	}
	memcpy (s_Unread, pText, nLength);
	memcpy (s_Unread + nLength, Rest, nRest);
	s_nUnread = nLength + nRest;
	s_nUnreadPos = 0;
}

static int s_nConSource = 0;		// where md_con_read's last bytes came from

int md_con_source (void)
{
	return s_nConSource;
}

int md_con_read (uint8_t *pBuffer, unsigned nSize)
{
	s_nConSource = 0;
	if (pBuffer == 0)
	{
		return 0;
	}

	if (s_nUnreadPos < s_nUnread)
	{
		unsigned n = s_nUnread - s_nUnreadPos;
		if (n > nSize)
		{
			n = nSize;
		}
		memcpy (pBuffer, s_Unread + s_nUnreadPos, n);
		s_nUnreadPos += n;

		return n;
	}

	// the telnet console's lines (whole lines: they do not mix with the
	// serial console's, which come a few bytes at a time)
	int nResult = CTelnetConsole::Read (pBuffer, nSize);
	if (nResult > 0 || s_pConsole == 0)
	{
		s_nConSource = nResult > 0 ? 1 : 0;
		return nResult;
	}

	nResult = s_pConsole->Read (pBuffer, nSize);

	return nResult > 0 ? nResult : 0;
}

// ---------------------------------------------------------------------------
// Tracing

volatile unsigned g_nTraceMask = 0;		// SHARED: core 0 sets it, any core reads; guard: atomic

static const char *TraceCategoryName (unsigned nCategory)
{
	for (const auto &C : TraceCategories)
	{
		if (C.nBit == nCategory)
		{
			return C.pName;
		}
	}

	return "?";
}

// Trace lines are collected in a ring buffer and written to the log from the
// main loop (md_trace_flush), because the serial driver drops what is written
// with IRQs disabled: from IRQ handlers (USB MIDI) and under spin locks.
// Lines are dropped (and the number logged) only if the ring fills between
// two flushes; it is large enough for the bursts of the menu tests. It is
// allocated when tracing is first switched on: static data and the kernel
// image together must fit in KERNEL_MAX_SIZE.
static const unsigned TraceBufferSize = 262144;		// power of 2
static const unsigned MaxTraceLine = 200;
// SHARED: interrupts and the main loop add a line, the main loop writes them out; guard: irq off
static char *s_TraceBuffer = 0;
static unsigned s_nTraceIn = 0;
static unsigned s_nTraceOut = 0;
static unsigned s_nTraceDropped = 0;

static void TracePush (const char *pLine)
{
	size_t nLength = strlen (pLine);

	EnterCritical ();

	if (s_TraceBuffer == 0 || s_nTraceIn - s_nTraceOut + nLength + 1 > TraceBufferSize)
	{
		s_nTraceDropped++;
	}
	else
	{
		for (size_t i = 0; i < nLength; i++)
		{
			s_TraceBuffer[s_nTraceIn++ % TraceBufferSize] = pLine[i];
		}
		s_TraceBuffer[s_nTraceIn++ % TraceBufferSize] = '\0';
	}

	LeaveCritical ();
}

// May be called from IRQ handlers: formats on the stack, does not allocate
void TraceWrite (unsigned nCategory, const char *pFormat, ...)
{
	char Line[MaxTraceLine];
	int nPrefix = snprintf (Line, sizeof Line, "%s ", TraceCategoryName (nCategory));

	va_list var;
	va_start (var, pFormat);
	vsnprintf (Line + nPrefix, sizeof Line - nPrefix, pFormat, var);
	va_end (var);

	TracePush (Line);
}

// Writes the collected trace lines to the log (main loop only)
void md_trace_flush (void)
{
	char Line[MaxTraceLine];

	for (;;)
	{
		EnterCritical ();

		if (s_nTraceOut == s_nTraceIn)
		{
			unsigned nDropped = s_nTraceDropped;
			s_nTraceDropped = 0;

			LeaveCritical ();

			if (nDropped > 0)
			{
				CLogger::Get ()->Write ("trace", LogWarning,
							"%u trace lines dropped", nDropped);
			}

			return;
		}

		unsigned i = 0;
		char c;
		while ((c = s_TraceBuffer[s_nTraceOut++ % TraceBufferSize]) != '\0')
		{
			if (i < sizeof Line - 1)
			{
				Line[i++] = c;
			}
		}
		Line[i] = '\0';

		LeaveCritical ();

		CLogger::Get ()->Write ("trace", LogNotice, "%s", Line);
	}
}

void md_trace_set_mask (unsigned nMask)
{
	if (nMask != 0 && s_TraceBuffer == 0)
	{
		s_TraceBuffer = new char[TraceBufferSize];
	}

	g_nTraceMask = nMask;
}

unsigned md_trace_get_mask (void)
{
	return g_nTraceMask;
}

// Adds a line from Lua, which has already added the category name
void md_trace_write (const char *pText)
{
	if (pText != 0) TracePush (pText);
}

// ---------------------------------------------------------------------------
// Time and system

// A double, not uint64_t: LuaJIT boxes a 64-bit integer it is given (a
// garbage cdata a call: the main loop made 1 MB/s of them); a double holds
// the microseconds exactly for 285 years
double md_clock_us (void)
{
	return (double) CTimer::GetClockTicks64 ();
}

// Ends QEMU through semihosting, when the kernel command line has
// "exit=semihost" (qemu/run.sh passes it, with -semihosting). Otherwise (real
// hardware: no debugger catches the call, which would fault) it reboots, so
// a test run on hardware ends with a fresh start.
void md_exit (int nCode)
{
	LOGNOTE ("Exit (%d)", nCode);
	CTimer::SimpleMsDelay (100);		// let the log reach the UART

	const char *pExit = CKernelOptions::Get ()->GetAppOptionString ("exit", "");
	if (strcmp (pExit, "semihost") != 0)
	{
		md_reboot ();		// (after the network has sent the log)
	}

#if defined (HOST_KERNEL)		// (tests/hostkernel)
	extern void HostExit (int nCode);
	HostExit (nCode);
#elif AARCH == 64
	// SYS_EXIT (0x18) with { ADP_Stopped_ApplicationExit, code }
	static uint64_t Block[2];
	Block[0] = 0x20026;
	Block[1] = (uint64_t) nCode;
	register uint64_t x0 asm ("x0") = 0x18;
	register uint64_t x1 asm ("x1") = (uint64_t) Block;
	asm volatile ("hlt #0xF000" : : "r" (x0), "r" (x1) : "memory");
#endif

	for (;;)
	{
		CTimer::SimpleMsDelay (1000);
	}
}

// ---------------------------------------------------------------------------
// Files and directories (FatFs). Handles index a small pool of directories.

static const unsigned MaxOpenDirs = 8;
static DIR s_Dirs[MaxOpenDirs];
static bool s_bDirOpen[MaxOpenDirs];

void CopyFileInfo (const FILINFO *pFileInfo, md_fileinfo *pInfo)
{
	pInfo->size = (double) pFileInfo->fsize;
	pInfo->date = pFileInfo->fdate;
	pInfo->time = pFileInfo->ftime;
	pInfo->attrib = pFileInfo->fattrib;
	strncpy (pInfo->name, pFileInfo->fname, sizeof pInfo->name - 1);
	pInfo->name[sizeof pInfo->name - 1] = '\0';
	strncpy (pInfo->altname, pFileInfo->altname, sizeof pInfo->altname - 1);
	pInfo->altname[sizeof pInfo->altname - 1] = '\0';
}

// Returns a handle >= 0, or -1 if the directory cannot be opened
int md_fs_dir_open (const char *pPath)
{
	if (pPath == 0)
	{
		return -1;
	}
	for (unsigned i = 0; i < MaxOpenDirs; i++)
	{
		if (!s_bDirOpen[i])
		{
			if (f_opendir (&s_Dirs[i], pPath) != FR_OK)
			{
				return -1;
			}

			s_bDirOpen[i] = true;

			return (int) i;
		}
	}

	LOGWARN ("Too many open directories");

	return -1;
}

// Returns 1 and the next entry, 0 at the end of the directory, or FatFs's
// error negated: what was listed is not all there is
int md_fs_dir_next (int nHandle, md_fileinfo *pInfo)
{
	if (nHandle < 0 || nHandle >= (int) MaxOpenDirs || !s_bDirOpen[nHandle] || pInfo == 0)
	{
		return 0;
	}

	FILINFO FileInfo;
	FRESULT Result = f_readdir (&s_Dirs[nHandle], &FileInfo);
	if (Result != FR_OK)
	{
		return -(int) Result;
	}
	if (FileInfo.fname[0] == '\0')
	{
		return 0;
	}

	CopyFileInfo (&FileInfo, pInfo);

	return 1;
}

// Every directory still open: those of a listing left part way (a
// break, an error, the watchdog), at a reset
static void CloseDirs (void)
{
	for (unsigned i = 0; i < MaxOpenDirs; i++)
	{
		md_fs_dir_close ((int) i);
	}
}

void md_fs_dir_close (int nHandle)
{
	if (nHandle >= 0 && nHandle < (int) MaxOpenDirs && s_bDirOpen[nHandle])
	{
		f_closedir (&s_Dirs[nHandle]);
		s_bDirOpen[nHandle] = false;
	}
}

int md_inflate (void *pOut, unsigned nOutSize, const void *pIn, unsigned nInSize)
{
	if (pOut == 0 || pIn == 0) return -1;
	long nResult = Inflate (pOut, nOutSize, pIn, nInSize);
	return nResult < 0 ? -1 : (int) nResult;
}

// Returns 1 and the file's information, 0 if there is none, or FatFs's error negated: it is not known
int md_fs_stat (const char *pPath, md_fileinfo *pInfo)
{
	FILINFO FileInfo;
	if (pPath == 0 || pInfo == 0)
	{
		return 0;
	}
	switch (const FRESULT Result = f_stat (pPath, &FileInfo))
	{
	case FR_OK:
		break;
	case FR_NO_FILE: case FR_NO_PATH: case FR_INVALID_NAME: case FR_INVALID_DRIVE: case FR_NOT_ENABLED:
		return 0;
	default:
		return -(int) Result;
	}

	CopyFileInfo (&FileInfo, pInfo);

	return 1;
}

// 1, or FatFs's error negated
static int FSResult (FRESULT Result)
{
	return Result == FR_OK ? 1 : -(int) Result;
}

int md_fs_mkdir (const char *pPath)
{
	return pPath != 0 ? FSResult (f_mkdir (pPath)) : -FR_INVALID_NAME;
}

int md_fs_unlink (const char *pPath)
{
	return pPath != 0 ? FSResult (f_unlink (pPath)) : -FR_INVALID_NAME;
}

int md_fs_replace (const char *pTemp, const char *pPath)
{
	return pTemp != 0 && pPath != 0 ? FSResult (f_replace (pTemp, pPath)) : -FR_INVALID_NAME;
}

// The files others wrote or deleted, for Lua (lua/live.lua): a queue the
// FTP server fills. When it is full, the oldest change goes.
static const unsigned FileChanges = 16;
static const unsigned FileChangePath = 512;	// (NET-15: 128 lost deep folders' long names)
// SHARED: FTP's task adds, the main loop takes; guard: no yield
static struct { char nOp; char Path[FileChangePath]; } s_FileChange[FileChanges];
static unsigned s_nFileChangeIn = 0, s_nFileChangeOut = 0;

void md_fs_note (int nOp, const char *pPath)
{
	if (pPath == 0 || strlen (pPath) >= FileChangePath)
	{
		return;			// (cut short it would name another file)
	}
	if (s_nFileChangeIn - s_nFileChangeOut >= FileChanges)
	{
		s_nFileChangeOut++;
	}
	auto &Change = s_FileChange[s_nFileChangeIn++ % FileChanges];
	Change.nOp = (char) nOp;
	strcpy (Change.Path, pPath);
}

int md_fs_changed (char *pPath, unsigned nSize)
{
	if (pPath == 0) return 0;
	while (s_nFileChangeOut != s_nFileChangeIn)
	{
		auto &Change = s_FileChange[s_nFileChangeOut++ % FileChanges];
		if (strlen (Change.Path) < nSize)
		{
			strcpy (pPath, Change.Path);
			return Change.nOp;
		}
	}
	return 0;
}


// USB drives' volumes (FatFs's "USB:", "USB2:", "USB3:": diskio's umsd1-3)
static FATFS s_USBVolume[3];

int md_fs_mount (const char *pVolume, int bMount)
{
	static const char *Names[] = { "USB:", "USB2:", "USB3:" };
	if (pVolume == 0)
	{
		return -FR_INVALID_DRIVE;
	}
	for (unsigned i = 0; i < 3; i++)
	{
		if (strcmp (pVolume, Names[i]) == 0)
		{
			// Mounted already, its drive still in (Lua has started again):
			// left as it is, as a recording may be being saved there
			if (   bMount && s_USBVolume[i].fs_type != 0
			    && !(disk_status (s_USBVolume[i].pdrv) & STA_NOINIT))
			{
				return 1;
			}
			return FSResult (bMount ? f_mount (&s_USBVolume[i], Names[i], 1)
						: f_mount (0, Names[i], 0));
		}
	}

	return -FR_INVALID_DRIVE;
}

double md_fs_free_kb (const char *pVolume)
{
	const FATFS *pFS = 0;
	if (pVolume == 0)
	{
		return -1;
	}
	if (strcmp (pVolume, "SD:") == 0)
	{
		// (the kernel's own, mounted once and for good: asked of FatFs the first time)
		static const FATFS *s_pCard = 0;
		DIR Root;
		if (s_pCard == 0 && f_opendir (&Root, "SD:/") == FR_OK)
		{
			s_pCard = Root.obj.fs;
			f_closedir (&Root);
		}
		pFS = s_pCard;
	}
	else
	{
		static const char *Names[] = { "USB:", "USB2:", "USB3:" };
		for (unsigned i = 0; i < 3; i++)
		{
			if (strcmp (pVolume, Names[i]) == 0) pFS = &s_USBVolume[i];
		}
	}

	// (f_getfree would count all the FAT where this is not known)
	if (pFS == 0 || pFS->fs_type == 0 || pFS->n_fatent < 2 || pFS->free_clst > pFS->n_fatent - 2)
	{
		return -1;
	}
	return (double) pFS->free_clst * pFS->csize * FF_MAX_SS / 1024;
}

#include <SDCard/emmc.h>
#include <circle/devicenameservice.h>

unsigned md_card_mhz (void)
{
	CEMMCDevice *pCard = (CEMMCDevice *) CDeviceNameService::Get ()->GetDevice ("emmc1", TRUE);
	if (pCard == 0)
	{
		return 0;
	}

	return pCard->IsHighSpeed () ? 50 : 25;
}
