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
// command); a task that fails (tests/run-bootguard.sh); the operator kernels,
// a synth and the filters alone, for tests and benches.
//
#include "luaapi.h"
#include "mididevice.h"
#include "minidexed.h"
#include "fm_op_kernel.h"
#include "fm_core.h"
#include <circle/logger.h>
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

void md_test_task_fail (int bStack)
{
	s_pHaltHook = g_pHaltHook;
	g_pHaltHook = HaltHook;
	new CFailingTask (bStack != 0);
}

// The synth's engine, or 0 before there is one
static CSynthEngine *Engine (void)
{
	CMiniDexed *pSynth = CLuaAPI::GetSynthesizer ();
	return pSynth != 0 ? pSynth->GetEngine () : 0;
}

// The test kernels' noise state (one, as one note's operator)
static FmNoise *TestNoise (void)
{
	static FmNoise Noise;
	static bool bSeeded = false;
	if (!bSeeded)
	{
		FmOpKernel::seed_noise (&Noise, 1);
		bSeeded = true;
	}
	return &Noise;
}

static uint8_t Byte (unsigned n) { return (uint8_t) (n < 256 ? n : 255); }

void md_test_op_kernel (unsigned nWave, unsigned nAmount, unsigned nWidth, int nSlot, const int32_t *pIn,
			int nPhase, int nFreq, int nGain, int32_t *pOut)
{
	if (pOut == 0) return;
	FmOpTables Tables = { FmOpKernel::table (nSlot - 1), 0, -1 };
	FmOpKernel::compute_wave (Byte (nWave), Byte (nAmount), &Tables, pOut, pIn,
				  nPhase, nFreq, nGain, nGain, false, TestNoise (), Byte (nWidth));
}

// One block of the feedback kernel (FmOpKernel::compute_fb_wave), at a
// cycle a block and full gain, from feedback state pFb (2 samples)
void md_test_op_kernel_fb (unsigned nWave, unsigned nAmount, unsigned nWidth, int nSlot, int nShift,
			   int32_t *pFb, int32_t *pOut)
{
	if (pFb == 0 || pOut == 0) return;
	FmOpTables Tables = { FmOpKernel::table (nSlot - 1), 0, -1 };
	FmOpKernel::compute_fb_wave (Byte (nWave), Byte (nAmount), &Tables,
				     pOut, 0, (1 << 24) / 64,
				     1 << 24, 1 << 24, pFb, nShift, false, TestNoise (), Byte (nWidth));
}

// (Dexed's render is CDexedAdapter's to call)
class CBenchDexed : public Dexed
{
public:
	CBenchDexed (uint8_t nNotes, int nRate) : Dexed (nNotes, nRate) {}
	using Dexed::getSamples;
};

unsigned md_test_synth_bench (const uint8_t *pVoice, unsigned nNotes, unsigned nEngine,
			      unsigned nBlocks, unsigned nRate, uint32_t *pHash)
{
	if (pVoice == 0 || nNotes == 0 || nNotes > CConfig::MaxNotes || nEngine > 2 || nRate == 0) return 0;
	// (only the engine's rate: Dexed's constructor sets the rate tables
	// every TG shares, which another left wrong until a reboot: E6)
	if (Engine () == 0 || nRate != Engine ()->GetSampleRate ()) return 0;
	CBenchDexed *pDexed = new CBenchDexed ((uint8_t) nNotes, nRate);
	if (pDexed == 0) return 0;
	uint8_t Voice[NUM_VOICE_PARAMETERS];
	memcpy (Voice, pVoice, sizeof Voice);
	pDexed->setEngineType ((uint8_t) nEngine);
	pDexed->seedPhase (1);
	pDexed->setMWController (99, 1, 0);	// the controllers set (no EG bias: else quiet)
	pDexed->setFCController (99, 0, 0);
	pDexed->setBCController (99, 0, 0);
	pDexed->setATController (99, 0, 0);
	pDexed->resetControllers ();
	pDexed->loadVoiceParameters (Voice);
	float Buffer[128];
	pDexed->getSamples (Buffer, 64);		// the load's refresh done (CDexedAdapter)
	for (unsigned i = 0; i < nNotes; i++)
		pDexed->keydown ((uint8_t) (36 + i), 100);
	for (unsigned i = 0; i < 8; i++)		// the attacks begun, the caches warm
		pDexed->getSamples (Buffer, 64);
	uint32_t nHash = 2166136261u;
	unsigned nTotal = 0;
	// (two blocks a call where it can, as a chunk of the audio's: the same
	// samples as one at a time)
	for (unsigned i = 0; i < nBlocks; )
	{
		unsigned nFrames = i + 1 < nBlocks ? 128 : 64;
		unsigned nStart = CTimer::GetClockTicks ();
		pDexed->getSamples (Buffer, (uint16_t) nFrames);
		nTotal += CTimer::GetClockTicks () - nStart;
		i += nFrames / 64;
		for (unsigned j = 0; j < nFrames; j++)
		{
			uint32_t nBits;
			memcpy (&nBits, &Buffer[j], sizeof nBits);
			nHash = (nHash ^ nBits) * 16777619u;
		}
	}
	delete pDexed;
	if (pHash) *pHash = nHash;
	return nTotal;
}

unsigned md_test_filter_bench (unsigned nMode, unsigned nCutoff, unsigned nReso, unsigned nDrive,
			       unsigned nOut, unsigned nBlocks, uint32_t *pHash)
{
	if (nMode > 2 || Engine () == 0) return 0;
	PluginFx *pFx = new PluginFx;
	PluginFxNL *pNL = new PluginFxNL;
	if (pFx == 0 || pNL == 0) { delete pFx; delete pNL; return 0; }
	pFx->init (Engine ()->GetSampleRate ());
	pNL->init (Engine ()->GetSampleRate ());
	pFx->Cutoff = nCutoff >= 99 ? 1.0f : nCutoff / 99.0f;
	pFx->Reso = nReso / 99.0f;
	pFx->Mode = (uint8_t) nMode;			// (as Dexed::setFilterMode)
	pNL->Drive = nDrive / 99.0f;
	pNL->Output = (uint8_t) (nOut & 3);
	pNL->Poles = (uint8_t) (nOut < 1 ? 1 : nOut > 4 ? 4 : nOut);
	float Buffer[128];
	uint32_t nNoise = 1, nHash = 2166136261u;
	unsigned nTotal = 0;
	for (unsigned i = 0; i < nBlocks; )		// (two blocks a call, as the TGs have them)
	{
		unsigned nFrames = i + 1 < nBlocks ? 128 : 64;
		for (unsigned j = 0; j < nFrames; j++)
		{
			nNoise = nNoise * 1664525u + 1013904223u;
			Buffer[j] = (int32_t) nNoise * (0.5f / 2147483648.0f);
		}
		unsigned nStart = CTimer::GetClockTicks ();
		pFx->process (Buffer, (uint16_t) nFrames);	// (as Dexed::getSamples)
		if (pFx->Mode != 0)
			pNL->process (*pFx, Buffer, (uint16_t) nFrames);
		nTotal += CTimer::GetClockTicks () - nStart;
		i += nFrames / 64;
		for (unsigned j = 0; j < nFrames; j++)
		{
			uint32_t nBits;
			memcpy (&nBits, &Buffer[j], sizeof nBits);
			nHash = (nHash ^ nBits) * 16777619u;
		}
	}
	delete pFx;
	delete pNL;
	if (pHash) *pHash = nHash;
	return nTotal;
}
