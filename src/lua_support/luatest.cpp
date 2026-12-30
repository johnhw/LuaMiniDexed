//
// luatest.cpp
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
// Test helpers: a MIDI source for the latency tests (the gen console
// command); a task that fails (tests/run-bootguard.sh); a reader of a USB drive.
// (The synth core has its own: coretest.cpp.)
//
#include "luaapi.h"
#include "dsp/selftest.h"
#include "mididevice.h"
#include "minidexed.h"
#include <circle/devicenameservice.h>
#include <circle/logger.h>
#include <circle/memory.h>
#ifdef ARM_ALLOW_MULTI_CORE
#include <circle/multicore.h>
#endif
#include <circle/sched/scheduler.h>
#include <circle/sched/task.h>
#include <circle/startup.h>
#include <circle/timer.h>
#include <math.h>
#include <string.h>

// A MIDI source in IRQ context, like a USB MIDI device: a kernel timer that
// injects nCount messages into a device's handler, one every nPeriodMs
// (rounded to timer ticks, at least one), alternating note on and note off
// on channel 1. For measuring latency.
static struct
{
	char Device[32];
	unsigned nTicks;
	unsigned nRemaining;
	unsigned nIndex;
}
s_Generator;

static void GeneratorHandler (TKernelTimerHandle hTimer, void *pParam, void *pContext)
{
	unsigned nNote = 48 + (s_Generator.nIndex / 2) % 24;
	u8 Message[3] = {(u8) (s_Generator.nIndex % 2 == 0 ? 0x90 : 0x80), (u8) nNote, 100};
	CMIDIDevice::InjectMessage (s_Generator.Device, Message, sizeof Message, 0);
	s_Generator.nIndex++;

	if (--s_Generator.nRemaining > 0)
	{
		CTimer::Get ()->StartKernelTimer (s_Generator.nTicks, GeneratorHandler);
	}
}

// Returns 0 if a generator is still running, or no device is given
int md_test_midi_gen (const char *pDevice, unsigned nPeriodMs, unsigned nCount)
{
	if (pDevice == 0 || s_Generator.nRemaining > 0)
	{
		return 0;
	}

	if (nCount == 0)
	{
		return 1;
	}

	strncpy (s_Generator.Device, pDevice, sizeof s_Generator.Device - 1);
	s_Generator.nTicks = MSEC2HZ (nPeriodMs) > 0 ? MSEC2HZ (nPeriodMs) : 1;
	s_Generator.nRemaining = nCount;
	s_Generator.nIndex = 0;
	CTimer::Get ()->StartKernelTimer (s_Generator.nTicks, GeneratorHandler);

	return 1;
}

// The halt hook (CBootGuard's), then 3 s of Yields as the card's driver does
// while it waits (QEMU's card never makes it wait): no other task may run
static void (*s_pHaltHook) (void) = 0;
static void HaltHook (void)
{
	if (s_pHaltHook != 0) (*s_pHaltHook) ();
#ifdef ARM_ALLOW_MULTI_CORE
	if (CMultiCoreSupport::ThisCore () != 0) return;
#endif
	unsigned nStart = CTimer::GetClockTicks ();
	while (CTimer::GetClockTicks () - nStart < 3 * CLOCKHZ)
	{
		CScheduler::Get ()->Yield ();
	}
}

// A Circle task that ends the system: a panic of its own, or its stack
// written over to the end, as one too deep would (found at the next Yield)
class CFailingTask : public CTask
{
public:
	CFailingTask (bool bStack) : m_bStack (bStack) { SetName ("failing"); }

	void Run (void)
	{
		if (!m_bStack)
		{
			CLogger::Get ()->Write ("failing", LogPanic, "A task's panic");
		}
		// (from a little below the stack's end: a local is within
		// 256 bytes of its top)
		volatile u8 Local = 0;
		volatile u8 *pLow = (volatile u8 *) ((uintptr) &Local - TASK_STACK_SIZE);
		for (unsigned i = 0; i < 512; i++)
		{
			pLow[i] = 0xAA;
		}
		CScheduler::Get ()->Yield ();
	}

private:
	bool m_bStack;
};

unsigned md_test_use_memory (unsigned nLeaveKB)
{
	CMemorySystem *pMemory = CMemorySystem::Get ();
	const size_t nLeave = (size_t) nLeaveKB << 10;
	for (size_t nBlock = 16 << 20; nBlock >= 64; nBlock /= 4)
	{
		while (pMemory->GetHeapFreeSpace (HEAP_LOW) > nLeave + nBlock + 1024)
		{
			if (CMemorySystem::HeapAllocate (nBlock, HEAP_LOW) == 0) break;
		}
	}
	return (unsigned) (pMemory->GetHeapFreeSpace (HEAP_LOW) >> 10);
}

void md_test_device_product (const char *pName, const char *pProduct)
{
	if (pName != 0)
	{
		CLuaAPI::SetDeviceProduct (pName, pProduct);
	}
}

void md_test_task_fail (int bStack)
{
	s_pHaltHook = g_pHaltHook;
	g_pHaltHook = HaltHook;
	new CFailingTask (bStack != 0);
}

// A Circle task that reads the USB drive until that fails
class CUSBReader : public CTask
{
public:
	CUSBReader (CDevice *pDevice) : m_pDevice (pDevice) { SetName ("usbreader"); }

	void Run (void)
	{
		static u8 Buffer[0x10000];
		unsigned nReads = 0;
		do
		{
			m_pDevice->Seek (0);
			nReads++;
		}
		while (m_pDevice->Read (Buffer, sizeof Buffer) == (int) sizeof Buffer);

		CLogger::Get ()->Write ("usbreader", LogNotice, "ended after %u reads", nReads);
	}

private:
	CDevice *m_pDevice;
};

int md_test_usb_reader (void)
{
	CDevice *pDevice = CDeviceNameService::Get ()->GetDevice ("umsd1", TRUE);
	if (pDevice == 0)
	{
		return 0;
	}
	new CUSBReader (pDevice);

	return 1;
}

int md_test_dsp (char *pWhy, unsigned nSize)
{
	return pWhy != 0 && nSize > 0 && dsp::SelfTest (pWhy, nSize) ? 1 : 0;
}
