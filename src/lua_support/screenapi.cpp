//
// screenapi.cpp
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
// The HDMI console's part of the Lua API (see luaapi.h; core/screenconsole.h,
// notes/hdmi.md). None of these does anything if the console does not run.
//
#include "luaapi.h"
#include "luaengine.h"
#include "screenconsole.h"
#include <circle/logger.h>
#include <circle/timer.h>
#include <string.h>

static CScreenConsole *s_pScreenConsole = 0;

void CLuaAPI::SetScreenConsole (CScreenConsole *pConsole)	{ s_pScreenConsole = pConsole; }

void md_screen_stats (md_screen_info *pStats, int bReset)
{
	md_screen_info Info;
	memset (&Info, 0, sizeof Info);
	if (s_pScreenConsole != 0)
	{
		s_pScreenConsole->GetStats (&Info, bReset != 0);
	}
	if (pStats != 0) *pStats = Info;
}

void md_screen_rate (unsigned nFPS, unsigned nBudgetMicros)
{
	if (s_pScreenConsole != 0) s_pScreenConsole->SetRate (nFPS, nBudgetMicros);
}

int md_screen_layout (const md_pane_spec *pSpecs, unsigned nCount)
{
	return s_pScreenConsole != 0 ? s_pScreenConsole->SetLayout (pSpecs, nCount) : 0;
}

void md_screen_palette (unsigned nIndex, uint32_t nRGB)
{
	if (s_pScreenConsole != 0) s_pScreenConsole->SetPalette (nIndex, nRGB);
}

void md_screen_log_colours (const uint16_t *pAttrs, unsigned nCount)
{
	if (s_pScreenConsole != 0 && pAttrs != 0) s_pScreenConsole->SetLogColours (pAttrs, nCount);
}

void md_screen_reset (void)
{
	if (s_pScreenConsole != 0) s_pScreenConsole->Reset ();
}

void md_screen_freeze (unsigned nMillis, const char *pChars, const uint16_t *pAttrs, unsigned nCells)
{
	bool bCells = nCells == CScreenConsole::Rows * CScreenConsole::Columns;
	if (s_pScreenConsole != 0)
	{
		s_pScreenConsole->Freeze (nMillis, bCells ? pChars : 0, bCells ? pAttrs : 0);
	}
}

void md_screen_freeze_codes (unsigned nMillis, const uint16_t *pCodes, const uint16_t *pAttrs,
			     unsigned nCells)
{
	bool bCells = nCells == CScreenConsole::Rows * CScreenConsole::Columns;
	if (s_pScreenConsole != 0)
	{
		s_pScreenConsole->Freeze (nMillis, 0, bCells ? pAttrs : 0, bCells ? pCodes : 0);
	}
}

unsigned md_cells (const char *pText, unsigned nBytes, char *pCells, unsigned nSize, int nMissing)
{
	return pText != 0 && pCells != 0 ? CScreenConsole::Cells (pCells, nSize, pText, nBytes, nMissing) : 0;
}

void md_screen_blank (int bBlank)
{
	if (s_pScreenConsole != 0) s_pScreenConsole->Blank (bBlank != 0);
}

int md_screen_fade (unsigned nFadeMillis, unsigned nHoldMillis, unsigned nEaseMilli, unsigned nWhiteMillis)
{
	bool bFaded =    s_pScreenConsole != 0
		      && s_pScreenConsole->FadeIn (nFadeMillis, nHoldMillis, nEaseMilli, nWhiteMillis);
	CLuaEngine::Get ()->KickWatchdog ();	// (up to 30 s in C, timed on its own)
	return bFaded ? 1 : 0;
}

void md_pane_put (unsigned nPane, unsigned nCol, unsigned nRow, const char *pChars,
		  unsigned nLength, const uint16_t *pAttrs, unsigned nAttr)
{
	if (s_pScreenConsole != 0)
	{
		s_pScreenConsole->Put (nPane, nCol, nRow, pChars, nLength, pAttrs, nAttr);
	}
}

unsigned md_pane_read (unsigned nPane, unsigned nCol, unsigned nRow, char *pChars,
		       uint16_t *pAttrs, unsigned nLength)
{
	return s_pScreenConsole != 0
	       ? s_pScreenConsole->ReadCells (nPane, nCol, nRow, pChars, pAttrs, nLength) : 0;
}

void md_pane_put_codes (unsigned nPane, unsigned nCol, unsigned nRow, const uint16_t *pCodes,
			unsigned nLength, const uint16_t *pAttrs, unsigned nAttr)
{
	if (s_pScreenConsole != 0)
	{
		s_pScreenConsole->Put (nPane, nCol, nRow, 0, nLength, pAttrs, nAttr, pCodes);
	}
}

unsigned md_pane_read_codes (unsigned nPane, unsigned nCol, unsigned nRow, uint16_t *pCodes,
			    uint16_t *pAttrs, unsigned nLength)
{
	return s_pScreenConsole != 0
	       ? s_pScreenConsole->ReadCells (nPane, nCol, nRow, 0, pAttrs, nLength, pCodes) : 0;
}

int md_pane_print (unsigned nPane, const char *pText, unsigned nAttr, uint32_t nKey)
{
	return s_pScreenConsole != 0 && pText != 0
	       && s_pScreenConsole->Print (nPane, pText, nAttr, nKey) ? 1 : 0;
}

void md_pane_clear (unsigned nPane, unsigned nAttr)
{
	if (s_pScreenConsole != 0) s_pScreenConsole->ClearPane (nPane, nAttr);
}

int md_pane_scroll (unsigned nPane, int nRows)
{
	return s_pScreenConsole != 0 ? s_pScreenConsole->ScrollBack (nPane, nRows) : 0;
}

uint32_t md_test_screen_hash (void)
{
	return s_pScreenConsole != 0 ? s_pScreenConsole->Hash () : 0;
}

void md_test_screen_boot (int bOn)
{
	if (s_pScreenConsole != 0) s_pScreenConsole->SetBooting (bOn != 0);
}

void md_test_screen_hold (int bHold)
{
	if (s_pScreenConsole != 0) s_pScreenConsole->Hold (bHold != 0);
}

void md_test_screen_line (unsigned nSeverity, const char *pTime, const char *pSource, const char *pText)
{
	if (s_pScreenConsole != 0)
	{
		s_pScreenConsole->InjectLine (nSeverity, pTime, pSource, pText);	// (NULL: "")
	}
}

void md_test_screen_clear (void)
{
	if (s_pScreenConsole != 0) s_pScreenConsole->Clear ();
}

unsigned md_test_screen_run (unsigned nMillis, unsigned nStallMillis)
{
	if (s_pScreenConsole == 0 || nMillis > 10000 || nStallMillis > 10000) return 0;
	unsigned nStart = CTimer::GetClockTicks ();
	while (CTimer::GetClockTicks () - nStart < nStallMillis * 1000)
	{
		// a stall: no Update
	}
	md_screen_info Before, After;
	s_pScreenConsole->GetStats (&Before, false);
	nStart = CTimer::GetClockTicks ();
	while (CTimer::GetClockTicks () - nStart < nMillis * 1000)
	{
		s_pScreenConsole->Update ();
	}
	s_pScreenConsole->GetStats (&After, false);
	return After.frames - Before.frames;
}

void md_test_screen_panic (void)
{
	if (s_pScreenConsole != 0) s_pScreenConsole->Panic ();
}

uint32_t md_test_screen_pixels (void)
{
	return s_pScreenConsole != 0 ? s_pScreenConsole->PixelHash () : 0;
}

unsigned md_test_screen_verify (int bScreen)
{
	return s_pScreenConsole != 0 ? s_pScreenConsole->Verify (bScreen != 0) : 0;
}
