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
// Reference functions for the equivalence tests (tests/lua/*.lua): they
// run the C++ code that a Lua module replaces, so the test can compare the
// results. Each goes when its C++ code is removed (Step 4).
//
#include "luaapi.h"
#include "performanceconfig.h"
#include "sysexfileloader.h"
#include "mididevice.h"
#include "uibuttons.h"
#include "midipin.h"
#include "userinterface.h"
#include <circle/timer.h>
#include <string.h>
#include <stdio.h>

static int CopyString (const std::string &String, char *pBuffer, unsigned nSize)
{
	if (nSize == 0)
	{
		return 0;
	}

	size_t nLength = String.length () < nSize - 1 ? String.length () : nSize - 1;
	memcpy (pBuffer, String.c_str (), nLength);
	pBuffer[nLength] = '\0';

	return (int) nLength;
}

// A new CPerformanceConfig for each test: after a failed Load its settings
// are not initialized, so only the result counts then.
static CPerformanceConfig *NewPerformanceConfig (void)
{
	return new CPerformanceConfig (0);	// the FATFS pointer is not used
}

// Loads a performance file with CPerformanceConfig::Load. Returns -1 if
// Load failed (no file, syntax error), else its result (1 if any TG has a
// MIDI channel). pDump receives CPerformanceConfig::Dump (meaningless
// if -1 is returned).
int md_test_perf_load (const char *pPath, char *pDump, unsigned nSize)
{
	CPerformanceConfig *pConfig = NewPerformanceConfig ();

	bool bResult = pConfig->LoadFile (pPath);

	CopyString (pConfig->Dump (), pDump, nSize);

	delete pConfig;

	// Load returns false both on failure and when no TG has a channel:
	// tell them apart by whether the file can be parsed
	if (!bResult)
	{
		CPropertiesFatFsFile Properties (pPath, 0);
		return Properties.Load () ? 0 : -1;
	}

	return 1;
}

// Loads pIn and saves it to pOut with CPerformanceConfig::Save for nTGs
// tone generators. Returns 1 on success.
int md_test_perf_save (const char *pIn, const char *pOut, unsigned nTGs)
{
	CPerformanceConfig *pConfig = NewPerformanceConfig ();

	pConfig->LoadFile (pIn);
	bool bResult = pConfig->SaveFile (pOut, nTGs);

	delete pConfig;

	return bResult ? 1 : 0;
}

// Lists performance banks and the performances in each, as
// CPerformanceConfig::Init and SetNewPerformanceBank see them.
// Returns the length of the dump.
int md_test_perf_list (unsigned nTGs, char *pDump, unsigned nSize)
{
	CPerformanceConfig *pConfig = NewPerformanceConfig ();
	pConfig->Init (nTGs);

	std::string Dump;
	char Line[100];

	unsigned nBanks = 0;
	for (unsigned nBank = 0; nBank < NUM_PERFORMANCE_BANKS; nBank++)
	{
		if (pConfig->IsValidPerformanceBank (nBank))
		{
			nBanks++;
		}
	}
	snprintf (Line, sizeof Line, "banks dir=%d count=%u last=%u\n",
		  pConfig->GetInternalFolderOk () ? 1 : 0, nBanks,
		  pConfig->GetLastPerformanceBank ());
	Dump += Line;

	// After Init, before any bank is selected again
	for (unsigned nID = 0; nID < NUM_PERFORMANCES; nID++)
	{
		if (pConfig->IsValidPerformance (nID))
		{
			Dump += "init " + std::to_string (nID) + " "
				+ pConfig->GetPerformanceName (nID) + "\n";
		}
	}
	Dump += "init last=" + std::to_string (pConfig->GetLastPerformance ()) + "\n";

	for (unsigned nBank = 0; nBank < NUM_PERFORMANCE_BANKS; nBank++)
	{
		if (!pConfig->IsValidPerformanceBank (nBank))
		{
			continue;
		}

		Dump += "bank " + std::to_string (nBank) + " "
			+ pConfig->GetPerformanceBankName (nBank) + "\n";

		pConfig->SetNewPerformanceBank (nBank);
		for (unsigned nID = 0; nID < NUM_PERFORMANCES; nID++)
		{
			if (pConfig->IsValidPerformance (nID))
			{
				Dump += "perf " + std::to_string (nBank) + " "
					+ std::to_string (nID) + " "
					+ pConfig->GetPerformanceName (nID) + "\n";
			}
		}
		Dump += "last " + std::to_string (nBank) + " "
			+ std::to_string (pConfig->GetLastPerformance ()) + "\n";
	}

	delete pConfig;

	return CopyString (Dump, pDump, nSize);
}

// FNV-1a of an unpacked voice, for the voice bank dump
static unsigned VoiceHash (const uint8_t *pVoice)
{
	unsigned nHash = 2166136261U;
	for (unsigned i = 0; i < CSysExFileLoader::SizeSingleVoice; i++)
	{
		nHash = (nHash ^ pVoice[i]) * 16777619U;
	}

	return nHash;
}

// Loads the voice banks in pDir/voice with CSysExFileLoader and dumps what
// the rest of MiniDexed sees: for every bank index that is valid or probed,
// its name, the next bank up and down, and the name and a hash of each
// unpacked voice. Returns the length of the dump.
int md_test_voices (const char *pDir, int bHeaderless, char *pDump, unsigned nSize)
{
	CSysExFileLoader *pLoader = new CSysExFileLoader (pDir);
	pLoader->Load (bHeaderless != 0);

	std::string Dump;
	char Line[200];
	uint8_t Voice[CSysExFileLoader::SizeSingleVoice];

	snprintf (Line, sizeof Line, "highest=%u\n", pLoader->GetNumHighestBank ());
	Dump += Line;

	static const unsigned Probes[] = {0, 1, 2, 100, CSysExFileLoader::MaxVoiceBankID};
	for (unsigned nBank = 0; nBank <= CSysExFileLoader::MaxVoiceBankID; nBank++)
	{
		bool bProbe = false;
		for (unsigned nProbe : Probes)
		{
			bProbe = bProbe || nProbe == nBank;
		}
		if (!pLoader->IsValidBank (nBank) && !bProbe)
		{
			continue;
		}

		snprintf (Line, sizeof Line, "bank %u valid=%d up=%u down=%u %s\n", nBank,
			  pLoader->IsValidBank (nBank) ? 1 : 0,
			  pLoader->GetNextBankUp (nBank), pLoader->GetNextBankDown (nBank),
			  pLoader->GetBankName (nBank).c_str ());
		Dump += Line;

		for (unsigned nVoice = 0; nVoice < CSysExFileLoader::VoicesPerBank; nVoice++)
		{
			pLoader->GetVoice (nBank, nVoice, Voice);
			snprintf (Line, sizeof Line, "voice %u %u %08X %s\n", nBank, nVoice,
				  VoiceHash (Voice), pLoader->GetVoiceName (nBank, nVoice).c_str ());
			Dump += Line;
		}
	}

	// Out of range: the init voice
	pLoader->GetVoice (CSysExFileLoader::MaxVoiceBankID+1, 0, Voice);
	snprintf (Line, sizeof Line, "outside %08X\n", VoiceHash (Voice));
	Dump += Line;

	delete pLoader;

	return CopyString (Dump, pDump, nSize);
}

// A MIDI source in IRQ context, like a USB MIDI device: a kernel timer that
// injects nCount messages into a device's handler, one every nPeriodMs
// (rounded to timer ticks, at least one), alternating note on and note off
// on channel 1. For measuring latency (phase D0).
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

// Returns 0 if a generator is still running
int md_test_midi_gen (const char *pDevice, unsigned nPeriodMs, unsigned nCount)
{
	if (s_Generator.nRemaining > 0)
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

// Steps a CUIButton through a sequence of pin levels (0: pressed) and
// writes the event it returns at each step. pConfig: double click and long
// press timeouts (in steps), then the click, double click and long press
// events (CUIButton::BtnEvent, 0: none). The button reads a MIDI pin, which
// takes the levels.
int md_test_button (const unsigned *pConfig, const uint8_t *pLevels, unsigned nSteps,
		    uint8_t *pEvents)
{
	CUIButton *pButton = new CUIButton;
	pButton->Initialize (ccToMidiPin (1), pConfig[0], pConfig[1]);
	pButton->setClickEvent ((CUIButton::BtnEvent) pConfig[2]);
	pButton->setDoubleClickEvent ((CUIButton::BtnEvent) pConfig[3]);
	pButton->setLongPressEvent ((CUIButton::BtnEvent) pConfig[4]);

	for (unsigned i = 0; i < nSteps; i++)
	{
		pButton->Write (pLevels[i] == 0 ? 127 : 0);
		pEvents[i] = (uint8_t) pButton->Read ();
	}

	delete pButton;

	return 1;
}

// Formats a display write as CUserInterface::DisplayWrite does, for a display
// of nColumns columns. Returns the length of the bytes (copied to pOut).
int md_test_display (unsigned nColumns, const char *pMenu, const char *pParam,
		     const char *pValue, int bArrowDown, int bArrowUp,
		     char *pOut, unsigned nSize)
{
	CString Msg;
	CUserInterface::FormatDisplay (&Msg, nColumns, pMenu, pParam, pValue,
				       !!bArrowDown, !!bArrowUp);

	return CopyString ((const char *) Msg, pOut, nSize);
}
