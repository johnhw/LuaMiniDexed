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
