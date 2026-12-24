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
#include <circle/devicenameservice.h>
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
	CBenchDexed (uint8_t nNotes, int nRate, unsigned nOver)	// (0: as the engine)
	: Dexed (nNotes, nRate, nOver != 0 ? nOver : Engine ()->GetOversampling ()) {}
	using Dexed::getSamples;
	using Dexed::use_quick;
};

unsigned md_test_synth_bench (const uint8_t *pVoice, unsigned nNotes, unsigned nEngine,
			      unsigned nBlocks, unsigned nRate, unsigned nOver, uint32_t *pHash)
{
	if (pVoice == 0 || nNotes == 0 || nNotes > CConfig::MaxNotes || nEngine > 2 || nRate == 0) return 0;
	// (only the engine's rate: Dexed's constructor sets the rate tables
	// every TG shares, which another left wrong until a reboot: E6)
	if (Engine () == 0 || nRate != Engine ()->GetSampleRate ()) return 0;
	CBenchDexed *pDexed = new CBenchDexed ((uint8_t) nNotes, nRate, nOver);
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

// The two engines of md_test_quick_notes get the same calls
static uint32_t Random (uint32_t *pState)
{
	uint32_t x = *pState;
	x ^= x << 13; x ^= x >> 17; x ^= x << 5;
	return *pState = x;
}

unsigned md_test_quick_notes (unsigned nSeed, unsigned nCalls, unsigned nRate, unsigned nOver,
			      uint32_t *pHash)
{
	// (each of the DX7 voice's bytes, an operator's and then the rest: one
	// more than the most it may be)
	static const uint8_t OpTop[21] = { 100, 100, 100, 100, 100, 100, 100, 100, 100, 100, 100, 4, 4, 8, 4, 8, 100, 2, 32, 100, 15 };
	static const uint8_t Top[19] = { 100, 100, 100, 100, 100, 100, 100, 100, 32, 8, 2, 100, 100, 100, 100, 2, 6, 8, 49 };
	if (nCalls == 0 || nRate == 0) return ~0u;
	if (Engine () == 0 || nRate != Engine ()->GetSampleRate ()) return ~0u;	// (as md_test_synth_bench)
	uint32_t nState = nSeed * 2654435761u + 12345;
	if (nState == 0) nState = 1;
	for (unsigned i = 0; i < 8; i++) Random (&nState);

	uint8_t Voice[NUM_VOICE_PARAMETERS] = { 0 };
	for (unsigned op = 0; op < 6; op++)
	{
		for (unsigned i = 0; i < 21; i++) Voice[op * 21 + i] = Random (&nState) % OpTop[i];
		// (loud enough to be heard, most of them; the rest of any level)
		if (Random (&nState) % 6) Voice[op * 21 + 16] = 75 + Random (&nState) % 25;
		if (Random (&nState) % 3) Voice[op * 21 + 14] = 0;
		if (Random (&nState) % 2) Voice[op * 21 + 4] = Voice[op * 21 + 5] = 99;
	}
	for (unsigned i = 0; i < 19; i++) Voice[126 + i] = Random (&nState) % Top[i];
	if (Random (&nState) % 2) memset (Voice + 130, 50, 4);		// (no pitch EG)
	Voice[134] = nSeed % 32;
	Voice[NUM_VOICE_PARAMETERS - 1] = 0x3f;

	const uint8_t nNotes = 1 + Random (&nState) % 12;
	CBenchDexed *pDexed[2];
	for (unsigned k = 0; k < 2; k++)
	{
		CBenchDexed *p = pDexed[k] = new CBenchDexed (nNotes, nRate, nOver);
		if (p == 0) { if (k) delete pDexed[0]; return ~0u; }
		p->use_quick = k == 0;
		p->setEngineType (0);
		p->seedPhase (1);
		p->setMWController (99, 1, 0);
		p->setFCController (99, 0, 0);
		p->setBCController (99, 0, 0);
		p->setATController (99, 0, 0);
		p->resetControllers ();
		p->loadVoiceParameters (Voice);
	}
	#define BOTH(call) (pDexed[0]->call, pDexed[1]->call)
	static float Buffer[2][256];
	for (unsigned i = 0; i < 2; i++) pDexed[i]->getSamples (Buffer[i], 64);
	for (unsigned i = 0; i < nNotes; i++) BOTH (keydown (36 + 3 * i, 30 + 97 * i / nNotes));
	const unsigned nChange = nSeed / 32 % 4;		// (what else moves, by the seed)
	unsigned nDiffer = 0;
	uint32_t nHash = 2166136261u;
	for (unsigned c = 0; c < nCalls; c++)
	{
		uint32_t r = Random (&nState), v = Random (&nState);
		if (r % 4 == 0) BOTH (keydown (20 + v % 90, 1 + (v >> 8) % 127));
		if (r % 5 == 0) BOTH (keyup (20 + v % 90));
		if (nChange == 1 && r % 3 == 0) BOTH (setNoteGain (36 + 3 * (v % nNotes), (v >> 8) % 5 * 0.25f));
		// (oversampled, only down: a gain past full does not fit a float
		// exactly, and the quick path's longer runs then round apart)
		if (nChange == 2 && r % 3 == 0) BOTH (setOpGain (v % 6, (int) (v >> 8) % 40 - (nOver == 1 ? 20 : 39)));
		if (nChange == 3 && r % 3 == 0) { BOTH (setPitchbend ((int16_t) ((int) (v % 16383) - 8192))); BOTH (setModWheel (v >> 24 & 127)); BOTH (ControllersRefresh ()); }
		if (nChange == 3 && r % 7 == 0) BOTH (setOPAll (v & 0x3f));
		if (c == nCalls * 3 / 4) for (unsigned i = 0; i < 128; i++) BOTH (keyup (i));
		const unsigned nFrames = 64 * (1 + (r >> 16) % 4);
		for (unsigned k = 0; k < 2; k++) pDexed[k]->getSamples (Buffer[k], nFrames);
		if (memcmp (Buffer[0], Buffer[1], nFrames * sizeof (float))) nDiffer++;
		for (unsigned j = 0; j < nFrames; j++)
		{
			uint32_t nBits;
			memcpy (&nBits, &Buffer[0][j], sizeof nBits);
			nHash = (nHash ^ nBits) * 16777619u;
		}
	}
	#undef BOTH
	for (unsigned k = 0; k < 2; k++) delete pDexed[k];
	if (pHash) *pHash = nHash;
	return nDiffer;
}

unsigned md_test_filter_bench (unsigned nMode, unsigned nCutoff, unsigned nReso, unsigned nDrive,
			       unsigned nOut, unsigned nBlocks, uint32_t *pHash)
{
	if (nMode > 3 || Engine () == 0) return 0;
	PluginFx *pFx = new PluginFx;
	PluginFxNL *pNL = new PluginFxNL;
	PluginFxDrive *pDrive = new PluginFxDrive;
	if (pFx == 0 || pNL == 0 || pDrive == 0) { delete pFx; delete pNL; delete pDrive; return 0; }
	pDrive->init (Engine ()->GetSampleRate ());
	pDrive->Want = nDrive;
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
		if (nMode == 3)					// (as Dexed::getSamples)
		{
			if (pDrive->active ()) pDrive->process (Buffer, (uint16_t) nFrames);
		}
		else
		{
			pFx->process (Buffer, (uint16_t) nFrames);
			if (pFx->Mode != 0) pNL->process (*pFx, Buffer, (uint16_t) nFrames);
		}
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
	delete pDrive;
	if (pHash) *pHash = nHash;
	return nTotal;
}
