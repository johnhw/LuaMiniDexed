//
// screenconsole.cpp
//
// The HDMI console (screenconsole.h, notes/hdmi.md)
//
// MiniDexed - Dexed FM synthesizer for bare metal Raspberry Pi
// Copyright (C) 2026  The MiniDexed Team
// (written for MiniDexed's Lua version; the font: consolefont.cpp)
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
#include "screenconsole.h"
#include "../support/bootguard.h"
#include "cp437.h"
#include <circle/bcmframebuffer.h>
#include <circle/dmachannel.h>
#include <circle/interrupt.h>
#include <circle/synchronize.h>
#include <circle/timer.h>
#include <circle/logger.h>
#include <string.h>
#include <stddef.h>
#include <math.h>
#include <assert.h>

// The VGA colours, in ANSI order (notes/hdmi.md), as RGB
static const u32 VGAColours[16] =
{
	0x000000, 0xAA0000, 0x00AA00, 0xAA5500, 0x0000AA, 0xAA00AA, 0x00AAAA, 0xAAAAAA,
	0x555555, 0xFF5555, 0x55FF55, 0xFFFF55, 0x5555FF, 0xFF55FF, 0x55FFFF, 0xFFFFFF
};

// A log line's colours until Lua sets them (md_screen_log_colours): its
// text's by severity (panic, error, warning, notice, debug; a notice, 0, in
// the pane's own colours, the others on the pane's background but a
// panic), and the time and source's before it
static const u16 DefaultLogColours[] =
{
	CScreenConsole::Attr (CScreenConsole::BrightWhite, CScreenConsole::Red),
	CScreenConsole::BrightRed, CScreenConsole::BrightYellow, 0, CScreenConsole::Grey,
	CScreenConsole::Grey
};
static const u16 NormalAttr = CScreenConsole::White;
static const u16 BlackPixel = 0;		// (RGB565 black, not the palette's: a blank is drawn
						//  by memset, all bytes 0)

#if RASPPI >= 4
// DMA4: its own engine, fast, and the audio does not mind it (notes/hdmi.md)
static const unsigned DMAKind = DMA_CHANNEL_EXTENDED, DMABurst = 4;
#else
static const unsigned DMAKind = DMA_CHANNEL_NORMAL, DMABurst = 1;	// longer bursts hung it
#endif

// SetLayout's refusals: (the reason << 8) | the pane (from 1) (luaapi.h)
enum { LayoutTooMany = 1, LayoutKind, LayoutOutside, LayoutOverlap };

static u16 RGB565 (u32 nRGB)
{
	return (u16) (  (nRGB >> 8 & 0xF800)
		      | (nRGB >> 5 & 0x07E0)
		      | (nRGB >> 3 & 0x001F));
}

// A palette place's own colour: the VGA 16, then xterm's 6 x 6 x 6 cube
// and its 24 greys (as ANSI art's 38;5;n has them)
static u32 DefaultColour (unsigned i)
{
	if (i < 16)
	{
		return VGAColours[i];
	}
	if (i < 232)
	{
		static const u8 Level[6] = { 0x00, 0x5F, 0x87, 0xAF, 0xD7, 0xFF };
		i -= 16;
		return (u32) Level[i / 36] << 16 | (u32) Level[i / 6 % 6] << 8 | Level[i % 6];
	}
	u32 nGrey = 8 + 10 * (i - 232);
	return nGrey << 16 | nGrey << 8 | nGrey;
}

static void CopyString (char *pTo, const char *pFrom, unsigned nSize)
{
	unsigned i = 0;
	if (pFrom != 0)
	{
		for (; i + 1 < nSize && pFrom[i] != '\0'; i++)
		{
			pTo[i] = pFrom[i];
		}
	}
	pTo[i] = '\0';
}

unsigned CScreenConsole::Cells (char *pTo, unsigned nSize, const char *pFrom, unsigned nBytes,
				char chMissing)
{
	unsigned n = 0;
	const u8 *p = (const u8 *) pFrom;
	const u8 *pEnd = p + nBytes;
	while (p < pEnd && n < nSize)
	{
		u8 c = *p;
		if (c < 0x80)
		{
			pTo[n++] = c < ' ' || c == 0x7F ? ' ' : (char) c;	// (a tab, say)
			p++;
			continue;
		}
		unsigned nLength =   c >= 0xC2 && c < 0xE0 ? 2
				   : c >= 0xE0 && c < 0xF0 ? 3
				   : c >= 0xF0 && c < 0xF5 ? 4 : 1;
		u32 nChar = c & (nLength == 2 ? 0x1F : nLength == 3 ? 0x0F : 0x07);
		unsigned i = 1;
		for (; i < nLength && p + i < pEnd && (p[i] & 0xC0) == 0x80; i++)
		{
			nChar = nChar << 6 | (p[i] & 0x3F);
		}
		char Cell = chMissing;
		if (nLength > 1 && i == nLength && nChar >= 0x80)
		{
			for (unsigned b = 1; b < 256; b++)
			{
				if (CP437Unicode[b] == nChar)
				{
					Cell = (char) b;
					break;
				}
			}
		}
		pTo[n++] = Cell;
		p += i;
	}
	return n;
}

// The log's text as cells
static void CopyCells (char *pTo, const char *pFrom, unsigned nSize)
{
	unsigned nCells = pFrom != 0
			? CScreenConsole::Cells (pTo, nSize - 1, pFrom, strlen (pFrom), '?') : 0;
	pTo[nCells] = '\0';
}

CScreenConsole::CScreenConsole (void)
:	m_pLogger (0),
	m_pFrameBuffer (0),
	m_pDMA (0),
	m_pPixels (0),
	m_pPixelMemory (0),
	m_bRunning (false),
	m_bBooting (false),
	m_nLogIn (0),
	m_nLogOut (0),
	m_bTakeLines (false),
	m_bHold (false),
	m_bInPanic (false),
	m_nRawLength (0),
	m_Freeze (FreezeNone),
	m_nFreezeMillis (0),
	m_nFreezeDeadline (0),
	m_Blank (BlankNone),
	m_nHistory (0),
	m_nHistoryIn (0),
	m_nPlaces (0),
	m_nLayouts (0),
	m_nPanes (0),
	m_nNextFrame (0),
	m_nFrameStart (0),
	m_nDrawFrom (0),
	m_nChangedY1 (Height),
	m_nChangedY2 (0),
	m_bNeedCopy (false),
	m_bScrolled (false),
	m_nJobs (0),
	m_nJobNext (0),
	m_bCopyBusy (false),
	m_nCopyStart (0)
{
	ResetColours ();
	memset (m_Pane, 0, sizeof m_Pane);
	memset (m_Places, 0, sizeof m_Places);
	memset (m_nPrinted, 0, sizeof m_nPrinted);
	memset (&m_Stats, 0, sizeof m_Stats);
	m_Stats.columns = Columns;
	m_Stats.rows = Rows;
	SetRate (DefaultFPS, DefaultBudgetMicros);
	DefaultLayout ();			// every cell drawn at the first frame
}

CScreenConsole::~CScreenConsole (void)
{
	Stop ();
}

void CScreenConsole::AttachLogger (CLogger *pLogger)
{
	m_pLogger = pLogger;
	if (m_pLogger != 0)
	{
		m_bTakeLines = true;
		m_pLogger->RegisterLineHandler (LineHandler, this);
	}
}

bool CScreenConsole::Start (void)
{
	if (m_bRunning)
	{
		return true;
	}

	m_pFrameBuffer = new CBcmFrameBuffer (Width, Height, 16);
	if (   m_pFrameBuffer == 0
	    || !m_pFrameBuffer->Initialize ()
	    || m_pFrameBuffer->GetWidth () != Width
	    || m_pFrameBuffer->GetHeight () != Height
	    || m_pFrameBuffer->GetDepth () != 16
	    // (the three above are what was asked for: the firmware's own
	    // reply is the pitch and the size. A smaller framebuffer, as
	    // config.txt's max_framebuffer_width gives, had each frame's DMA
	    // write past its end)
	    || m_pFrameBuffer->GetPitch () < Width * sizeof (u16)
	    || m_pFrameBuffer->GetSize () < m_pFrameBuffer->GetPitch () * Height)
	{
		unsigned nPitch = m_pFrameBuffer != 0 ? m_pFrameBuffer->GetPitch () : 0;
		unsigned nSize = m_pFrameBuffer != 0 ? m_pFrameBuffer->GetSize () : 0;
		delete m_pFrameBuffer;
		m_pFrameBuffer = 0;
		Stop ();
		CLogger::Get ()->Write ("screen", LogWarning,
					"No framebuffer of %ux%u (pitch %u, %u bytes): no screen",
					Width, Height, nPitch, nSize);
		return false;
	}

	m_pPixelMemory = new u8[Width * Height * sizeof (u16) + 64];
	m_pDMA = new CDMAChannel (DMAKind, CInterruptSystem::Get ());
	if (m_pPixelMemory == 0 || m_pDMA == 0)
	{
		Stop ();
		return false;
	}
	m_pPixels = (u16 *) (((uintptr) m_pPixelMemory + 63) & ~(uintptr) 63);
	for (unsigned i = 0; i < Width * Height; i++)
	{
		m_pPixels[i] = m_Palette[Black];
	}
	CleanAndInvalidateDataCacheRange ((uintptr) m_pPixels, Width * Height * sizeof (u16));

	m_Stats.available = 1;
	m_Stats.width = Width;
	m_Stats.height = Height;
	m_nNextFrame = CTimer::GetClockTicks ();
	m_bRunning = true;
	m_bBooting = true;

	return true;
}

void CScreenConsole::Stop (void)
{
	if (m_pLogger != 0)
	{
		m_pLogger->RegisterLineHandler (0, 0);
	}
	m_bTakeLines = false;
	m_bRunning = false;
	m_bBooting = false;
	if (m_pDMA != 0)
	{
		WaitDMA ();			// the last copy finishes
		delete m_pDMA;
		m_pDMA = 0;
	}
	delete [] m_pPixelMemory;
	m_pPixelMemory = 0;
	m_pPixels = 0;
	delete m_pFrameBuffer;
	m_pFrameBuffer = 0;
	m_Stats.available = 0;
}

void CScreenConsole::SetRate (unsigned nFPS, unsigned nBudgetMicros)
{
	if (nFPS < MinFPS) nFPS = MinFPS;
	if (nFPS > MaxFPS) nFPS = MaxFPS;
	if (nBudgetMicros < MinBudgetMicros) nBudgetMicros = MinBudgetMicros;
	if (nBudgetMicros > MaxBudgetMicros) nBudgetMicros = MaxBudgetMicros;
	m_nPeriod = 1000000 / nFPS;
	m_nBudget = nBudgetMicros;
	m_Stats.fps = nFPS;
	m_Stats.budget_us = nBudgetMicros;
}

// The log's way in: any core, task or IRQ level (no parameter: a line
// that met the handler being unregistered, Stop)
void CScreenConsole::LineHandler (TLogSeverity Severity, const char *pSource,
				  const char *pMessage, const char *pTime, void *pParam)
{
	CScreenConsole *pThis = static_cast<CScreenConsole *> (pParam);
	if (pThis != 0 && !pThis->m_bHold)
	{
		pThis->PushLine ((unsigned) Severity, 0, 0, pTime, pSource, pMessage);
	}
}

// A line into the ring, made outside the lock (the UTF-8 to cells takes
// a while); a printed line (nPane > 0) belongs to its pane's place
void CScreenConsole::PushLine (unsigned nSeverity, unsigned nPane, unsigned nAttr,
			       const char *pTime, const char *pSource, const char *pText, u32 nKey)
{
	TLine Line;
	Line.Severity = (u8) (nSeverity <= LogDebug ? nSeverity : LogNotice);
	Line.Pane = (u8) nPane;
	Line.Attr = (u16) nAttr;
	Line.Key = nPane != 0 ? nKey : 0;
	Line.Place = nPane != 0 ? m_Pane[nPane].Place : 0;
	CopyString (Line.Time, pTime, MaxTime);
	CopyCells (Line.Source, pSource, MaxSource);
	if (nPane == 0)
	{
		CopyCells (Line.Text, pText, MaxText);
	}
	else
	{
		CopyString (Line.Text, pText, MaxText);	// (a pane's print is cells)
	}

	m_LogLock.Acquire ();
	if (m_nLogIn - m_nLogOut >= LogLines)
	{
		m_nLogOut++;			// the oldest goes
		m_Stats.lines_dropped++;
	}
	m_Log[m_nLogIn % LogLines] = Line;
	m_nLogIn++;
	m_LogLock.Release ();
}

int CScreenConsole::Write (const void *pBuffer, size_t nCount)
{
	const char *p = static_cast<const char *> (pBuffer);
	for (size_t i = 0; i < nCount; i++)
	{
		char c = p[i];
		if (c == '\n' || m_nRawLength + 1 >= MaxText)
		{
			m_RawLine[m_nRawLength] = '\0';
			if (m_bTakeLines && !m_bHold)
			{
				PushLine (LogNotice, 0, 0, "", "", m_RawLine);
			}
			m_nRawLength = 0;
		}
		if (c != '\n' && c != '\r')
		{
			m_RawLine[m_nRawLength++] = c;
		}
	}
	return (int) nCount;
}

void CScreenConsole::Hold (bool bHold)
{
	m_bHold = bHold;
}

void CScreenConsole::InjectLine (unsigned nSeverity, const char *pTime, const char *pSource,
				 const char *pText)
{
	PushLine (nSeverity, 0, 0, pTime, pSource, pText);
}

// The layout: the panes' cells, the owner map, every cell cleared (and
// drawn again: a pixel move of the old layout may still be running). Log
// panes show the history their filters take, and the lines printed to a
// pane in the same place (the same rectangle and kind) before.
// The place a log pane takes: the one there, or a new one instead of that
// unused the longest (a layout has at most half of them)
CScreenConsole::TPlace &CScreenConsole::GetPlace (const md_pane_spec &rSpec)
{
	const u64 nKey =   (u64) rSpec.x | (u64) rSpec.y << 8		// (each < 256: cells)
			 | (u64) rSpec.w << 16 | (u64) rSpec.h << 24;
	unsigned nOldest = 0;
	for (unsigned i = 0; i < MaxPlaces; i++)
	{
		if (m_Places[i].Key == nKey)
		{
			m_Places[i].nLayout = m_nLayouts;
			return m_Places[i];
		}
		if (m_nLayouts - m_Places[i].nLayout > m_nLayouts - m_Places[nOldest].nLayout)
		{
			nOldest = i;
		}
	}
	TPlace &rPlace = m_Places[nOldest];
	rPlace.Key = nKey;
	if (++m_nPlaces == 0) m_nPlaces = 1;			// (0: none)
	rPlace.Id = m_nPlaces;
	rPlace.nLayout = m_nLayouts;
	rPlace.Kept = TKept ();
	return rPlace;
}

int CScreenConsole::SetLayout (const md_pane_spec *pSpecs, unsigned nCount)
{
	if (nCount > MaxPanes)
	{
		return LayoutTooMany << 8 | (MaxPanes + 1);
	}
	if (pSpecs == 0 && nCount > 0)
	{
		return LayoutKind << 8 | 1;
	}
	for (unsigned i = 0; i < nCount; i++)
	{
		const md_pane_spec &r = pSpecs[i];
		if (r.kind != KindText && r.kind != KindLog)
		{
			return LayoutKind << 8 | (i + 1);
		}
		if (   r.w == 0 || r.h == 0
		    || (unsigned) r.x + r.w > Columns || (unsigned) r.y + r.h > Rows)
		{
			return LayoutOutside << 8 | (i + 1);
		}
		for (unsigned j = 0; j < i; j++)
		{
			const md_pane_spec &s = pSpecs[j];
			if (   r.x < s.x + s.w && s.x < r.x + r.w
			    && r.y < s.y + s.h && s.y < r.y + r.h)
			{
				return LayoutOverlap << 8 | (i + 1);
			}
		}
	}

	for (unsigned i = 1; i <= m_nPanes; i++)	// (for the same place again: SC4)
	{
		for (unsigned k = 0; m_Pane[i].Kind == KindLog && k < MaxPlaces; k++)
		{
			if (m_Places[k].Id == m_Pane[i].Place)
			{
				m_Places[k].Kept = m_Pane[i].Kept;
			}
		}
	}
	m_nLayouts++;
	m_nPanes = nCount;
	memset (m_Owner, 0, sizeof m_Owner);
	for (unsigned y = 0; y < Rows; y++)
	{
		for (unsigned x = 0; x < Columns; x++)
		{
			m_Cells[y][x].Char = ' ';
			m_Cells[y][x].Attr = NormalAttr;
		}
	}
	for (unsigned i = 1; i <= MaxPanes; i++)
	{
		TPane &rPane = m_Pane[i];
		memset (&rPane, 0, sizeof rPane);
		if (i > nCount)
		{
			continue;
		}
		const md_pane_spec &r = pSpecs[i - 1];
		if (r.kind == KindLog)		// a log pane there before: its clear, paging
		{				// and last line stay (SC4)
			const TPlace &rPlace = GetPlace (r);
			rPane.Place = rPlace.Id;
			rPane.Kept = rPlace.Kept;
		}
		rPane.Kind = r.kind;
		rPane.Attr = r.attr;
		rPane.Level = r.level;
		rPane.Wrap = r.wrap != 0;
		rPane.SourceWidth = r.source_width;
		CopyString (rPane.Source, r.source, PaneSources);
		rPane.X = r.x;
		rPane.Y = r.y;
		rPane.W = r.w;
		rPane.H = r.h;
		rPane.Redraw = r.kind == KindLog;
		for (unsigned y = rPane.Y; y < rPane.Y + rPane.H; y++)
		{
			for (unsigned x = rPane.X; x < rPane.X + rPane.W; x++)
			{
				m_Owner[y][x] = (u8) i;
				m_Cells[y][x].Attr = rPane.Attr;
			}
		}
	}
	MarkAllDirty ();
	return 0;
}

// One log pane, the whole screen within the default margins, every line
void CScreenConsole::DefaultLayout (void)
{
	md_pane_spec Spec;
	memset (&Spec, 0, sizeof Spec);
	Spec.x = DefaultMarginX;
	Spec.y = DefaultMarginY;
	Spec.w = Columns - 2 * DefaultMarginX;
	Spec.h = Rows - 2 * DefaultMarginY;
	Spec.kind = KindLog;
	Spec.attr = NormalAttr;
	Spec.level = LogDebug;
	Spec.wrap = 1;
	Spec.source_width = DefaultSourceWidth;
	SetLayout (&Spec, 1);
}

// A pane's cells (pane 0: the whole screen's)
void CScreenConsole::GetRect (unsigned nPane, unsigned &rX, unsigned &rY,
			      unsigned &rW, unsigned &rH) const
{
	rX = 0; rY = 0; rW = Columns; rH = Rows;
	if (nPane > 0)
	{
		const TPane &rPane = m_Pane[nPane];
		rX = rPane.X; rY = rPane.Y; rW = rPane.W; rH = rPane.H;
	}
}

// Fine tiles use a 3 x 4 mask (left to right, then top to bottom). The high
// nibble names its CP437 approximation for pane:read. The usual CP437
// characters stay in 0..255 and never enter the tile drawing path.
static char ReadChar (u16 nCode)
{
	static const u8 Fallback[16] = { 32, 219, 223, 220, 221, 222, 176, 177,
					32, 32, 32, 32, 32, 32, 32, 32 };
	return nCode < 256 ? (char) nCode : (char) Fallback[nCode >> 12];
}

static const u16 *Glyph (u16 nCode, u16 *pTile)
{
	if (nCode < 256) return ConsoleFont[nCode];
	static_assert (ConsoleFontWidth == 10 && ConsoleFontHeight == 18, "fine tile geometry");
	static const u16 Bands[8] = { 0, 0xE000, 0x1E00, 0xFE00, 0x01C0, 0xE1C0, 0x1FC0, 0xFFC0 };
	static const unsigned Heights[4] = { 4, 5, 5, 4 };
	unsigned y = 0;
	for (unsigned nHeight : Heights)
	{
		u16 nBits = Bands[nCode & 7];
		for (unsigned i = 0; i < nHeight; i++) pTile[y++] = nBits;
		nCode >>= 3;
	}
	return pTile;
}

void CScreenConsole::SetCell (unsigned nRow, unsigned nCol, u16 nChar, u16 nAttr)
{
	TCell &rCell = m_Cells[nRow][nCol];
	if (rCell.Char != nChar || rCell.Attr != nAttr)
	{
		rCell.Char = nChar;
		rCell.Attr = nAttr;
		MarkDirty (nRow, nCol, nCol);
	}
}

// Raw bytes at a place in a pane (in the background, pane 0: the screen's
// place, skipping the panes' cells), cut at its edge
void CScreenConsole::Put (unsigned nPane, unsigned nCol, unsigned nRow, const char *pChars,
			  unsigned nLength, const u16 *pAttrs, unsigned nAttr, const u16 *pCodes)
{
	if (nPane > m_nPanes || (pChars == 0 && pCodes == 0))
	{
		return;
	}
	unsigned nX, nY, nW, nH;
	GetRect (nPane, nX, nY, nW, nH);
	if (nRow >= nH)
	{
		return;
	}
	for (unsigned i = 0; i < nLength && nCol + i < nW; i++)
	{
		unsigned x = nX + nCol + i, y = nY + nRow;
		if (m_Owner[y][x] == nPane)
		{
			u16 nChar = pCodes != 0 ? pCodes[i] : (u8) pChars[i];
			SetCell (y, x, nChar, pAttrs != 0 ? pAttrs[i] : (u16) nAttr);
		}
	}
}

// What is at a place in a pane (pane 0: the screen's), cut at its edge:
// the number of cells read
unsigned CScreenConsole::ReadCells (unsigned nPane, unsigned nCol, unsigned nRow, char *pChars,
				    u16 *pAttrs, unsigned nLength, u16 *pCodes) const
{
	if (nPane > m_nPanes)
	{
		return 0;
	}
	unsigned nX, nY, nW, nH;
	GetRect (nPane, nX, nY, nW, nH);
	if (nRow >= nH)
	{
		return 0;
	}
	unsigned i = 0;
	for (; i < nLength && nCol + i < nW; i++)
	{
		const TCell &rCell = m_Cells[nY + nRow][nX + nCol + i];
		if (pChars != 0) pChars[i] = ReadChar (rCell.Char);
		if (pCodes != 0) pCodes[i] = rCell.Char;
		if (pAttrs != 0) pAttrs[i] = rCell.Attr;
	}
	return i;
}

// A line into a log pane, as the log's come (in order with them)
bool CScreenConsole::Print (unsigned nPane, const char *pText, unsigned nAttr, u32 nKey)
{
	if (nPane == 0 || nPane > m_nPanes || m_Pane[nPane].Kind != KindLog)
	{
		return false;
	}
	// (a script's print is a line of the log's and one of the console's: a
	// long listing lost its start. Read without the lock: a hint)
	if (m_nLogIn - m_nLogOut >= LogLines / 2)
	{
		DrainLog ();
	}
	PushLine (LogNotice, nPane, nAttr, "", "", pText, nKey);
	return true;
}

// A pane's cells cleared to nAttr, which becomes its own; a log pane
// forgets the lines before (pane 0: the background's cells)
void CScreenConsole::ClearPane (unsigned nPane, unsigned nAttr)
{
	if (nPane > m_nPanes)
	{
		return;
	}
	if (nPane > 0)
	{
		TPane &rPane = m_Pane[nPane];
		if (rPane.Kind == KindLog) DrainLog ();		// (what was printed before is before)
		rPane.Attr = (u16) nAttr;
		rPane.PendingFirst = 0;
		rPane.PendingCount = 0;
		rPane.Kept.Back = 0;
		rPane.Redraw = false;
		rPane.Kept.Since = m_nHistoryIn;
		rPane.Kept.LastKey = 0;
	}
	ClearCells (nPane, (u16) nAttr);
}

void CScreenConsole::ClearCells (unsigned nPane, u16 nAttr)
{
	unsigned nX, nY, nW, nH;
	GetRect (nPane, nX, nY, nW, nH);
	for (unsigned y = nY; y < nY + nH; y++)
	{
		for (unsigned x = nX; x < nX + nW; x++)
		{
			if (m_Owner[y][x] == nPane)
			{
				SetCell (y, x, ' ', nAttr);
			}
		}
	}
}

// A log pane paged back (nRows > 0) or forward (< 0), at most to its
// oldest line; returns the rows it is back (0: following the log)
int CScreenConsole::ScrollBack (unsigned nPane, int nRows)
{
	if (nPane == 0 || nPane > m_nPanes || m_Pane[nPane].Kind != KindLog)
	{
		return 0;
	}
	TPane &rPane = m_Pane[nPane];
	if (nRows > 0xFFFF) nRows = 0xFFFF;	// (Back + nRows must not overflow)
	if (nRows < -0xFFFF) nRows = -0xFFFF;

	// at most its history's rows less its height
	unsigned nTotal = 0;
	for (unsigned n = m_nHistory; n > 0; n--)
	{
		const TLine &rLine = m_History[m_Order[n - 1]];
		if (!IsKept (rPane, rLine))
		{
			break;
		}
		if (Takes (rPane, rLine))
		{
			nTotal += CountRows (rPane, rLine);
		}
	}
	int nMost = nTotal > rPane.H ? (int) (nTotal - rPane.H) : 0;
	// (Back may be past it: lines have come since, and the oldest gone)
	int nBack = (rPane.Kept.Back < (unsigned) nMost ? (int) rPane.Kept.Back : nMost) + nRows;
	if (nBack < 0) nBack = 0;
	if (nBack > nMost) nBack = nMost;

	if ((unsigned) nBack != rPane.Kept.Back || nBack > 0)
	{
		rPane.Kept.Back = (unsigned) nBack;
		rPane.Redraw = true;
	}
	return nBack;
}

void CScreenConsole::Reset (void)
{
	ResetColours ();
	m_bHold = false;
	CancelFreeze ();
	m_Blank = BlankNone;
	for (unsigned i = 1; i <= MaxPanes; i++)
	{
		m_Pane[i].Kept.Back = 0;	// (paged back: the new start would not show)
	}
	for (unsigned i = 0; i < MaxPlaces; i++)
	{
		m_Places[i].Kept.Back = 0;
	}
	DefaultLayout ();			// (every cell drawn again)
}

// The palette's own colours, and the log's
void CScreenConsole::ResetColours (void)
{
	for (unsigned i = 0; i < Colours; i++)
	{
		m_PaletteRGB[i] = DefaultColour (i);
		m_Palette[i] = RGB565 (m_PaletteRGB[i]);
	}
	memcpy (m_LogColours, DefaultLogColours, sizeof m_LogColours);
}

// An RGB colour a fraction e (0-256) of the way from white to it, as
// RGB565 (blended at 8 bits a channel: greys stay grey)
static u16 FromWhite (u32 nRGB, unsigned e)
{
	unsigned r = nRGB >> 16, g = (nRGB >> 8) & 0xFF, b = nRGB & 0xFF;
	r = 255 - ((255 - r) * e >> 8);
	g = 255 - ((255 - g) * e >> 8);
	b = 255 - ((255 - b) * e >> 8);
	return RGB565 (r << 16 | g << 8 | b);
}

bool CScreenConsole::FadeIn (unsigned nFadeMillis, unsigned nHoldMillis, unsigned nEaseMilli,
			     unsigned nWhiteMillis)
{
	if (!m_bBooting)
	{
		return false;
	}
	if (nFadeMillis > MaxFadeMillis) nFadeMillis = MaxFadeMillis;
	if (nHoldMillis > MaxFadeMillis) nHoldMillis = MaxFadeMillis;
	if (nWhiteMillis > MaxFadeMillis) nWhiteMillis = MaxFadeMillis;
	float fEase = nEaseMilli / 1000.0f;
	if (fEase < 0.1f) fEase = 0.1f;
	if (fEase > MaxEase) fEase = MaxEase;

	auto ShowAll = [this] ()		// (drawn, and sent out: the boot waits)
	{
		MarkAllDirty ();
		DrawDirty (0, true);
		m_bNeedCopy = true;
		StartCopy ();
		WaitDMA ();
		m_Stats.frames++;
		CBootGuard::Kick ();		// (the boot's watchdog: the splash is no hang)
	};
	auto HoldFor = [] (unsigned nMillis)
	{
		unsigned nFrom = CTimer::GetClockTicks ();
		while (CTimer::GetClockTicks () - nFrom < nMillis * 1000)
		{
			CBootGuard::Kick ();
		}
	};

	Settle ();				// (what is waiting, before the colours change)
	u16 Saved[Colours];
	memcpy (Saved, m_Palette, sizeof Saved);
	if (nWhiteMillis > 0)			// all white, drawn once, then waited on
	{
		for (unsigned i = 0; i < Colours; i++)
		{
			m_Palette[i] = RGB565 (0xFFFFFF);
		}
		ShowAll ();
		HoldFor (nWhiteMillis);
	}
	unsigned nStart = CTimer::GetClockTicks ();
	unsigned nFade = nFadeMillis * 1000;
	for (;;)
	{
		unsigned nNow = CTimer::GetClockTicks () - nStart;
		float t = nFade > 0 && nNow < nFade ? (float) nNow / nFade : 1.0f;
		unsigned ne = t >= 1.0f ? 256 : (unsigned) (powf (t, fEase) * 256.0f);
		for (unsigned i = 0; i < Colours; i++)
		{
			m_Palette[i] = FromWhite (m_PaletteRGB[i], ne);
		}
		ShowAll ();
		if (t >= 1.0f)
		{
			break;
		}
	}
	memcpy (m_Palette, Saved, sizeof Saved);	// (exactly as they were)
	HoldFor (nHoldMillis);			// (the sound starts after the splash)
	return true;
}

// The cells kept as they are now, or as given; the frames draw them, and once
// they are sent out (Update), the hold begins
void CScreenConsole::Freeze (unsigned nMillis, const char *pChars, const u16 *pAttrs, const u16 *pCodes)
{
	CancelFreeze ();
	if (nMillis == 0 || IsBlank ())
	{
		return;
	}
	memcpy (m_FreezeCells, m_Cells, sizeof m_FreezeCells);
	for (unsigned i = 0; pAttrs != 0 && (pChars != 0 || pCodes != 0) && i < Rows * Columns; i++)
	{
		TCell &rCell = m_FreezeCells[i / Columns][i % Columns];
		rCell.Char = pCodes != 0 ? pCodes[i] : (u8) pChars[i];
		rCell.Attr = pAttrs[i];
	}
	m_nFreezeMillis = nMillis < MaxFreezeMillis ? nMillis : MaxFreezeMillis;
	m_Freeze = FreezeDrawing;
	m_nFreezeDeadline = CTimer::GetClockTicks () + MaxFreezeDrawMicros;
	MarkAllDirty ();
}

void CScreenConsole::Blank (bool bBlank)
{
	if (bBlank == IsBlank ())
	{
		return;
	}
	if (bBlank)
	{
		CancelFreeze ();
		m_Blank = BlankDrawing;
		RedrawLogPanes ();		// (until shown: the lines only into the history)
	}
	else
	{
		m_Blank = BlankWaking;
		for (unsigned i = 1; i <= m_nPanes; i++)
		{
			if (m_Pane[i].Kind == KindLog)
			{
				RedrawPane (i);	// (cells only: no rows waiting to scroll)
			}
		}
	}
	MarkAllDirty ();
	m_nDrawFrom = 0;
}

void CScreenConsole::Flush (void)
{
	if (!m_bRunning || m_Blank != BlankNone || m_Freeze != FreezeNone)
	{
		return;
	}
	// As frames, each within the budget and sent out by the DMA, a little
	// apart: not every cell drawn and every pane scrolled by the CPU at once,
	// which made the audio late (SC7: ~8 MB of RAM traffic, notes/hdmi.md)
	for (unsigned n = 0; n < MaxFlushFrames && HasWork (); n++)
	{
		WaitDMA ();
		m_nNextFrame = CTimer::GetClockTicks ();
		Update ();
		WaitDMA ();
		CTimer::SimpleusDelay (FlushGapUs);
	}
	WaitDMA ();
}

// Rows to draw, or to scroll in, or the log to take
bool CScreenConsole::HasWork (void) const
{
	if (m_bScrolled)		// (drawn by the next frame)
	{
		return true;
	}
	for (unsigned y = 0; y < Rows; y++)
	{
		if (m_DirtyX1[y] <= m_DirtyX2[y])
		{
			return true;
		}
	}
	for (unsigned i = 1; i <= m_nPanes; i++)
	{
		if (m_Pane[i].PendingCount > 0 || m_Pane[i].Redraw)
		{
			return true;
		}
	}
	return m_nLogIn != m_nLogOut;
}

// A copy whose completion IRQ never came: the channel stopped, and every
// cell drawn again and sent out (the pixels may be half moved)
void CScreenConsole::LostCopy (void)
{
	EnterCritical (IRQ_LEVEL);		// (CopyDone may yet come)
	if (!m_bCopyBusy)			// (it just did)
	{
		LeaveCritical ();
		return;
	}
	m_pDMA->Cancel ();
	m_nJobs = 0;
	m_nJobNext = 0;
	m_bScrolled = false;
	m_bCopyBusy = false;
	LeaveCritical ();
	if (m_Blank == BlankOut)
	{
		m_Blank = BlankDrawing;		// (the black never went out)
	}
	MarkAllDirty ();
	m_bNeedCopy = true;
	m_Stats.copies_lost++;
}

// No freeze, or the end of one: the cells as they are now drawn again
// (spread over frames by the budget) and sent out
void CScreenConsole::CancelFreeze (void)
{
	if (m_Freeze != FreezeNone)
	{
		m_Freeze = FreezeNone;
		MarkAllDirty ();
		m_bNeedCopy = true;
	}
}

void CScreenConsole::SetPalette (unsigned nIndex, u32 nRGB)
{
	if (nIndex >= Colours)
	{
		return;
	}
	if (nRGB == OwnColour)
	{
		nRGB = DefaultColour (nIndex);
	}
	m_PaletteRGB[nIndex] = nRGB & 0xFFFFFF;
	u16 nColour = RGB565 (nRGB);
	if (m_Palette[nIndex] != nColour)
	{
		m_Palette[nIndex] = nColour;
		MarkAllDirty ();		// (spread over frames by the budget)
	}
}

void CScreenConsole::SetLogColours (const u16 *pAttrs, unsigned nCount)
{
	for (unsigned i = 0; i < nCount && i < LogColours; i++)
	{
		m_LogColours[i] = pAttrs[i];
	}
	RedrawLogPanes ();
}

// Every log pane written again from the history (at the next frame)
void CScreenConsole::RedrawLogPanes (void)
{
	for (unsigned i = 1; i <= m_nPanes; i++)
	{
		if (m_Pane[i].Kind == KindLog)
		{
			m_Pane[i].Redraw = true;
		}
	}
}

// Whether a log pane takes a line: one printed to it (or to a pane in its
// place before), or one of the log's at its level or more severe, from one
// of its sources
bool CScreenConsole::Takes (const TPane &rPane, const TLine &rLine) const
{
	if (rLine.Pane != 0)
	{
		return rLine.Place != 0 && rLine.Place == rPane.Place;
	}
	if (rPane.Level == 0 || rLine.Severity > rPane.Level)
	{
		return false;
	}
	if (rPane.Source[0] == '\0')
	{
		return true;
	}
	unsigned nLength = strlen (rLine.Source);
	for (const char *p = rPane.Source; *p != '\0'; )
	{
		const char *pEnd = strchr (p, ',');
		unsigned n = pEnd != 0 ? (unsigned) (pEnd - p) : strlen (p);
		if (n == nLength && strncmp (p, rLine.Source, n) == 0)
		{
			return true;
		}
		if (pEnd == 0)
		{
			break;
		}
		p = pEnd + 1;
	}
	return false;
}

// A line as a log pane shows it, a row at a time (Emit (const TCell *)):
// "time source: text", the prefix dim, the text by severity; wrapped at
// the pane's width, or cut
template <typename TEmit>
void CScreenConsole::WrapLine (const TPane &rPane, const TLine &rLine, TEmit Emit) const
{
	TCell Row[Columns];
	unsigned x = 0;
	unsigned nIndent = 0;			// where wrapped rows start
	bool bCut = false;
	u16 nBack = rPane.Attr & 0xFF00;
	auto Append = [&] (const char *s, u16 nAttr)
	{
		for (; *s != '\0' && !bCut; s++)
		{
			if (x == rPane.W)
			{
				if (!rPane.Wrap)
				{
					bCut = true;
					return;
				}
				Emit (Row);
				for (x = 0; x < nIndent; x++)
				{
					Row[x].Char = ' ';
					Row[x].Attr = rPane.Attr;
				}
			}
			u8 c = (u8) *s;
			Row[x].Char = c;		// (already cells: CopyCells)
			Row[x].Attr = nAttr;
			x++;
		}
	};
	if (rLine.Pane != 0)
	{
		Append (rLine.Text, rLine.Attr);
	}
	else
	{
		u16 nPrefix = nBack | (m_LogColours[LogColourPrefix] & 0xFF);
		if (rLine.Time[0] != '\0')
		{
			Append (rLine.Time, nPrefix);
			Append (" ", nPrefix);
		}
		unsigned nWidth = rPane.SourceWidth;
		if (nWidth == 0 || rLine.Time[0] == '\0')	// (a raw line: no columns)
		{
			if (rLine.Source[0] != '\0')
			{
				Append (rLine.Source, nPrefix);
				Append (": ", nPrefix);
			}
		}
		else
		{
			// the source cut to its column (its ": " kept), then spaces
			char Field[MaxSource + 2];
			unsigned n = strlen (rLine.Source);
			unsigned nRoom = nWidth > 2 ? nWidth - 2 : 0;
			if (n > nRoom) n = nRoom;
			memcpy (Field, rLine.Source, n);
			unsigned nAt = n;
			if (n > 0)
			{
				Field[nAt++] = ':';
			}
			while (nAt < nWidth && nAt < sizeof Field - 1)
			{
				Field[nAt++] = ' ';
			}
			Field[nAt] = '\0';
			Append (Field, nPrefix);
			if (x + MinWrapText <= rPane.W)	// (wrapped rows under the text)
			{
				nIndent = x;
			}
		}
		u16 nFore = m_LogColours[rLine.Severity] & 0xFF;
		u16 nAttr =   rLine.Severity == LogPanic ? m_LogColours[LogPanic]
			    : rLine.Severity == LogNotice && nFore == 0 ? rPane.Attr
			    : (u16) (nBack | nFore);
		Append (rLine.Text, nAttr);
	}
	for (; x < rPane.W; x++)
	{
		Row[x].Char = ' ';
		Row[x].Attr = rPane.Attr;
	}
	Emit (Row);
}

// Whether a line of the history came since a log pane was cleared (the
// numbers wrap: a difference, not a size)
bool CScreenConsole::IsKept (const TPane &rPane, const TLine &rLine) const
{
	return (int) (rLine.Number - rPane.Kept.Since) >= 0;
}

// A line at the history's end; full, the oldest line of the pane (or the
// log) with the most goes
CScreenConsole::TLine &CScreenConsole::AddHistory (const TLine &rLine)
{
	unsigned nPlace = m_nHistory;
	if (m_nHistory == HistoryLines)
	{
		unsigned nMost = 0;
		for (unsigned i = 1; i <= MaxPanes; i++)
		{
			if (m_nPrinted[i] > m_nPrinted[nMost]) nMost = i;
		}
		unsigned nAt = 0;
		while (m_OrderPane[nAt] != nMost) nAt++;
		nPlace = m_Order[nAt];
		m_nPrinted[nMost]--;
		m_nHistory--;
		memmove (&m_Order[nAt], &m_Order[nAt + 1], (m_nHistory - nAt) * sizeof m_Order[0]);
		memmove (&m_OrderPane[nAt], &m_OrderPane[nAt + 1], (m_nHistory - nAt) * sizeof m_OrderPane[0]);
	}
	m_Order[m_nHistory] = (u16) nPlace;
	m_OrderPane[m_nHistory] = rLine.Pane;
	m_nHistory++;
	m_nPrinted[rLine.Pane]++;
	m_History[nPlace] = rLine;
	m_History[nPlace].Number = m_nHistoryIn++;
	return m_History[nPlace];
}

// The rows WrapLine makes of a line (counted by making them: only when
// paging or redrawing a pane)
unsigned CScreenConsole::CountRows (const TPane &rPane, const TLine &rLine) const
{
	if (!rPane.Wrap)
	{
		return 1;
	}
	unsigned nRows = 0;
	WrapLine (rPane, rLine, [&nRows] (const TCell *) { nRows++; });
	return nRows;
}

// The lines waiting: into the history, and wrapped into the rows of the
// log panes that take them (core 0)
void CScreenConsole::DrainLog (void)
{
	// those there now only: lines from the other cores, as fast as they
	// come, cannot hold up the main loop
	m_LogLock.Acquire ();
	unsigned nEnd = m_nLogIn;
	m_LogLock.Release ();
	TLine Line;
	while (true)
	{
		m_LogLock.Acquire ();
		bool bAny = (int) (nEnd - m_nLogOut) > 0;	// (m_nLogOut may pass nEnd: PushLine)
		if (bAny)
		{
			Line = m_Log[m_nLogOut % LogLines];
			m_nLogOut++;
		}
		m_LogLock.Release ();
		if (!bAny)
		{
			return;
		}
		m_Stats.lines++;
		if (Replaces (Line))
		{
			continue;
		}
		const TLine &rLine = AddHistory (Line);

		for (unsigned i = 1; i <= m_nPanes; i++)
		{
			TPane &rPane = m_Pane[i];
			if (rPane.Kind != KindLog || !Takes (rPane, rLine))
			{
				continue;
			}
			rPane.Kept.LastLine = rLine.Number;
			rPane.Kept.LastKey = rLine.Key;
			if (rPane.Kept.Back > 0)	// (paged back: the same rows stay)
			{
				rPane.Kept.Back += CountRows (rPane, rLine);
			}
			else if (!rPane.Redraw)
			{
				WrapLine (rPane, rLine, [&] (const TCell *pRow) { AddRow (rPane, pRow); });
			}
		}
	}
}

// A printed line with a key, its pane's last line's: in that line's place
// in the history, the pane written again from it (only its changed cells
// are drawn); true if so
bool CScreenConsole::Replaces (const TLine &rLine)
{
	if (rLine.Key == 0 || rLine.Pane == 0 || rLine.Pane > m_nPanes)
	{
		return false;
	}
	TPane &rPane = m_Pane[rLine.Pane];
	if (   rPane.Kind != KindLog || rPane.Kept.LastKey != rLine.Key
	    || !Takes (rPane, rLine))
	{
		return false;
	}
	for (unsigned n = m_nHistory; n > 0; n--)
	{
		TLine &rLast = m_History[m_Order[n - 1]];
		if (rLast.Number == rPane.Kept.LastLine && IsKept (rPane, rLast))
		{
			rLast = rLine;
			rLast.Number = rPane.Kept.LastLine;
			rPane.Redraw = true;
			return true;
		}
		if ((int) (rLast.Number - rPane.Kept.LastLine) <= 0)
		{
			break;
		}
	}
	return false;				// (gone from the history)
}

// A row to scroll into a log pane at the next frame. More rows than the
// pane has: only its last rows are seen, so the oldest go (a flood)
void CScreenConsole::AddRow (TPane &rPane, const TCell *pRow)
{
	if (rPane.PendingCount == rPane.H)
	{
		rPane.PendingFirst = (rPane.PendingFirst + 1) % rPane.H;
		rPane.PendingCount--;
	}
	unsigned nRing = (rPane.PendingFirst + rPane.PendingCount) % rPane.H;
	memcpy (&m_Pending[rPane.Y + nRing][rPane.X], pRow, rPane.W * sizeof (TCell));
	rPane.PendingCount++;
}

// A log pane written again from the history: its last rows (less those it
// is paged back: at most to the oldest), at the bottom; only the cells that
// change are drawn
void CScreenConsole::RedrawPane (unsigned nPane)
{
	TPane &rPane = m_Pane[nPane];
	rPane.Redraw = false;
	rPane.PendingFirst = 0;
	rPane.PendingCount = 0;
	m_Stats.redraws++;

	// back from the newest line until the rows fill the pane and the rows
	// paged back
	unsigned nNeed = rPane.H + rPane.Kept.Back;
	unsigned nRows = 0, nFirst = m_nHistory;
	while (nFirst > 0 && nRows < nNeed)
	{
		const TLine &rLine = m_History[m_Order[nFirst - 1]];
		if (!IsKept (rPane, rLine))
		{
			break;
		}
		if (Takes (rPane, rLine))
		{
			nRows += CountRows (rPane, rLine);
		}
		nFirst--;
	}
	unsigned nSkip = 0;					// of the first line's
	if (nRows >= nNeed) nSkip = nRows - nNeed;
	else rPane.Kept.Back = nRows > rPane.H ? nRows - rPane.H : 0;	// (gone: the oldest)
	unsigned y = rPane.H - (nRows - nSkip - rPane.Kept.Back);	// the first row's

	for (unsigned i = 0; i < y; i++)			// above: empty
	{
		for (unsigned x = 0; x < rPane.W; x++)
		{
			SetCell (rPane.Y + i, rPane.X + x, ' ', rPane.Attr);
		}
	}
	unsigned nRow = 0;					// rows made
	for (unsigned n = nFirst; n < m_nHistory && y < rPane.H; n++)
	{
		const TLine &rLine = m_History[m_Order[n]];
		if (!Takes (rPane, rLine))
		{
			continue;
		}
		WrapLine (rPane, rLine, [&] (const TCell *pRow)
		{
			if (nRow++ >= nSkip && y < rPane.H)
			{
				for (unsigned x = 0; x < rPane.W; x++)
				{
					SetCell (rPane.Y + y, rPane.X + x, pRow[x].Char, pRow[x].Attr);
				}
				y++;
			}
		});
	}
}

// The log panes' waiting rows and redraws, at a frame: the pixels moved by
// DMA (bDMA: this frame's chain) or by the CPU
void CScreenConsole::ApplyPanes (bool bDMA)
{
	for (unsigned i = 1; i <= m_nPanes; i++)
	{
		if (m_Pane[i].Kind != KindLog)
		{
			continue;
		}
		if (m_Pane[i].Redraw)
		{
			RedrawPane (i);
		}
		else
		{
			ApplyScroll (i, bDMA);
		}
	}
}

// A log pane's pending rows in: one move of its cells and pixels by all of
// them, or (a full pane's worth: a flood) every row written again. The
// pixels move by DMA (bDMA: a job for this frame's chain; the new rows are
// drawn by the next frame), or by the CPU (a panic, the tests): a move of
// the whole screen by the CPU is 8 MB of RAM traffic in a few ms, which
// makes the audio late (notes/hdmi.md)
void CScreenConsole::ApplyScroll (unsigned nPane, bool bDMA)
{
	TPane &rPane = m_Pane[nPane];
	unsigned n = rPane.PendingCount;	// (at most H: AddRow)
	if (n == 0)
	{
		return;
	}

	unsigned nKeep = rPane.H - n;
	if (nKeep > 0)
	{
		// the cells, and the pane's part of each row's changed range (a
		// row's range may be wider than the pane: it stays, harmless)
		for (unsigned y = 0; y < nKeep; y++)
		{
			unsigned nTo = rPane.Y + y, nFrom = nTo + n;
			memcpy (&m_Cells[nTo][rPane.X], &m_Cells[nFrom][rPane.X],
				rPane.W * sizeof (TCell));
			unsigned nX1 = m_DirtyX1[nFrom], nX2 = m_DirtyX2[nFrom];
			if (nX1 < rPane.X) nX1 = rPane.X;
			if (nX2 > rPane.X + rPane.W - 1) nX2 = rPane.X + rPane.W - 1;
			if (nX1 <= nX2)
			{
				MarkDirty (nTo, nX1, nX2);
			}
		}
		// the pixels: the pane's columns, a block a pixel row, moved up
		// (the destination before the source, so a forward copy is safe;
		// the strides skip the other columns)
		unsigned nX = rPane.X * CellWidth;
		unsigned nBytes = rPane.W * CellWidth * sizeof (u16);
		unsigned nY0 = rPane.Y * CellHeight;
		unsigned nShift = n * CellHeight;
		if (bDMA)
		{
			assert (m_nJobs < MaxPanes);
			TJob &rJob = m_Jobs[m_nJobs++];
			rJob.pTo = m_pPixels + nY0 * Width + nX;
			rJob.pFrom = m_pPixels + (nY0 + nShift) * Width + nX;
			rJob.nBytes = nBytes;
			rJob.nCount = nKeep * CellHeight;
			rJob.nToStride = Width * sizeof (u16) - nBytes;
			rJob.nFromStride = rJob.nToStride;
		}
		else
		{
			// (the cache's lines may be older than what DMA wrote)
			CleanAndInvalidateDataCacheRange ((uintptr) (m_pPixels + nY0 * Width),
							  rPane.H * CellHeight * Width * sizeof (u16));
			for (unsigned y = 0; y < nKeep * CellHeight; y++)
			{
				memmove (m_pPixels + (nY0 + y) * Width + nX,
					 m_pPixels + (nY0 + y + nShift) * Width + nX, nBytes);
			}
			ChangedPixels (nY0, nY0 + nKeep * CellHeight - 1);
		}
		m_bNeedCopy = true;
		m_Stats.scrolls++;
	}
	else
	{
		m_Stats.redraws++;
	}

	// the new rows at the bottom, each drawn whole
	for (unsigned i = 0; i < n; i++)
	{
		unsigned y = rPane.Y + nKeep + i;
		memcpy (&m_Cells[y][rPane.X],
			&m_Pending[rPane.Y + (rPane.PendingFirst + i) % rPane.H][rPane.X],
			rPane.W * sizeof (TCell));
		MarkDirty (y, rPane.X, rPane.X + rPane.W - 1);
	}

	rPane.PendingFirst = 0;
	rPane.PendingCount = 0;
}

void CScreenConsole::MarkDirty (unsigned nRow, unsigned nX1, unsigned nX2)
{
	if (m_DirtyX1[nRow] > m_DirtyX2[nRow])		// none yet
	{
		m_DirtyX1[nRow] = (u16) nX1;
		m_DirtyX2[nRow] = (u16) nX2;
		return;
	}
	if (nX1 < m_DirtyX1[nRow]) m_DirtyX1[nRow] = (u16) nX1;
	if (nX2 > m_DirtyX2[nRow]) m_DirtyX2[nRow] = (u16) nX2;
}

void CScreenConsole::MarkAllDirty (void)
{
	for (unsigned y = 0; y < Rows; y++)
	{
		m_DirtyX1[y] = 0;
		m_DirtyX2[y] = Columns - 1;
	}
}

void CScreenConsole::ChangedPixels (unsigned nY1, unsigned nY2)
{
	if (nY1 < m_nChangedY1) m_nChangedY1 = nY1;
	if (nY2 > m_nChangedY2) m_nChangedY2 = nY2;
}

// A row's cells drawn: as they are, or as they were at a Freeze, until
// that is sent out
void CScreenConsole::DrawRow (unsigned nRow, unsigned nX1, unsigned nX2)
{
	// none of the row's lines kept in the cache from before a DMA wrote it
	// (a write to part of a line would put the old rest back)
	CleanAndInvalidateDataCacheRange ((uintptr) (m_pPixels + nRow * CellHeight * Width),
					  CellHeight * Width * sizeof (u16));
	u16 *pRowPixels = m_pPixels + nRow * CellHeight * Width;
	if (m_Blank == BlankDrawing)		// (black: no glyphs to draw)
	{
		for (unsigned y = 0; y < CellHeight; y++)
		{
			memset (pRowPixels + y * Width + nX1 * CellWidth, 0,
				(nX2 - nX1 + 1) * CellWidth * sizeof (u16));
		}
	}
	else
	{
		const TCell *pRow = m_Freeze == FreezeDrawing ? m_FreezeCells[nRow] : m_Cells[nRow];
		for (unsigned x = nX1; x <= nX2; x++)
		{
			const TCell &Cell = pRow[x];
			u16 Tile[CellHeight];
			const u16 *pGlyph = Glyph (Cell.Char, Tile);
			u16 nFore = m_Palette[Cell.Attr & 0xFF];
			u16 nBack = m_Palette[Cell.Attr >> 8];
			u16 *p = pRowPixels + x * CellWidth;
			for (unsigned y = 0; y < CellHeight; y++, p += Width)
			{
				u16 nBits = pGlyph[y];
				for (unsigned i = 0; i < CellWidth; i++, nBits <<= 1)
				{
					p[i] = (nBits & 0x8000) ? nFore : nBack;
				}
			}
		}
	}
	m_Stats.cells += nX2 - nX1 + 1;
	m_bNeedCopy = true;
	ChangedPixels (nRow * CellHeight, nRow * CellHeight + CellHeight - 1);
}

// The changed cells drawn, from row nStart round, until the budget is spent
// or MaxCellsPerFrame drawn (unless bNoBudget). True if all were drawn.
bool CScreenConsole::DrawDirty (unsigned nStart, bool bNoBudget)
{
	unsigned nCells = 0;
	for (unsigned i = 0; i < Rows; i++)
	{
		unsigned y = (nStart + i) % Rows;
		if (m_DirtyX1[y] > m_DirtyX2[y])
		{
			continue;
		}
		if (   !bNoBudget && nCells > 0		// (a row at least: a frame gets on)
		    && (   nCells >= MaxCellsPerFrame
			|| CTimer::GetClockTicks () - m_nFrameStart > m_nBudget))
		{
			m_nDrawFrom = y;		// the next frame starts here
			return false;
		}
		DrawRow (y, m_DirtyX1[y], m_DirtyX2[y]);
		nCells += m_DirtyX2[y] - m_DirtyX1[y] + 1;
		m_DirtyX1[y] = Columns;
		m_DirtyX2[y] = 0;
	}
	return true;
}

// What the CPU drew, from the cache to RAM, where the DMA reads it. Every
// pixel the CPU writes is in m_nChangedY1..Y2 (DrawRow, ApplyScroll's
// moves), and it writes none while the DMA runs: so the DMA's sources
// need no clean of their own (circle-dma-source-stride.diff's
// bCleanSource), which would be the whole screen each time, and in the
// DMA's IRQ for a chain's later moves
void CScreenConsole::CleanChanged (void)
{
	if (m_nChangedY1 <= m_nChangedY2)
	{
		CleanAndInvalidateDataCacheRange ((uintptr) (m_pPixels + m_nChangedY1 * Width),
						  (m_nChangedY2 - m_nChangedY1 + 1) * Width * sizeof (u16));
		m_nChangedY1 = Height;
		m_nChangedY2 = 0;
	}
}

// One 2D copy by DMA
void CScreenConsole::StartJob (const TJob &rJob)
{
	m_pDMA->SetCompletionRoutine (CopyDone, this);
	m_pDMA->SetupMemCopy2D (rJob.pTo, rJob.pFrom, rJob.nBytes, rJob.nCount,
				rJob.nToStride, DMABurst, rJob.nFromStride, false);
	m_pDMA->Start ();
}

// m_Jobs[0..nJobs-1] by DMA, each started from the last one's IRQ
void CScreenConsole::StartChain (unsigned nJobs)
{
	m_nJobs = nJobs;
	m_nJobNext = 1;
	m_bCopyBusy = true;
	m_nCopyStart = CTimer::GetClockTicks ();
	StartJob (m_Jobs[0]);
}

// The off-screen pixels sent out to the framebuffer, if they changed: a
// block a pixel row, always (one 4 MB block, SetupMemCopy, makes the
// audio late where this does not: notes/hdmi.md)
void CScreenConsole::StartCopy (void)
{
	if (!m_bNeedCopy)
	{
		return;
	}
	m_bNeedCopy = false;
	CleanChanged ();

	TJob &rJob = m_Jobs[0];
	rJob.pTo = (void *) (uintptr) m_pFrameBuffer->GetBuffer ();
	rJob.pFrom = m_pPixels;
	rJob.nBytes = Width * sizeof (u16);
	rJob.nCount = Height;
	rJob.nToStride = m_pFrameBuffer->GetPitch () - Width * sizeof (u16);
	rJob.nFromStride = 0;
	StartChain (1);
	m_Stats.copies++;
}

// The copy (or chain) under way finished; its IRQ lost (CopyTimeoutMicros
// after it started), cancelled
void CScreenConsole::WaitDMA (void)
{
	while (m_bCopyBusy && CTimer::GetClockTicks () - m_nCopyStart < CopyTimeoutMicros)
	{
		// (a whole frame: a few ms)
	}
	if (m_bCopyBusy)
	{
		LostCopy ();			// (the channel is free for the next)
	}
}

// The DMA's completion (IRQ): the chain's next copy, or the end
void CScreenConsole::CopyDone (unsigned nChannel, unsigned nBuffer, boolean bStatus, void *pParam)
{
	CScreenConsole *pThis = static_cast<CScreenConsole *> (pParam);
	if (pThis->m_nJobNext < pThis->m_nJobs)
	{
		pThis->StartJob (pThis->m_Jobs[pThis->m_nJobNext++]);
		return;
	}
	unsigned nTime = CTimer::GetClockTicks () - pThis->m_nCopyStart;
	if (nTime > pThis->m_Stats.copy_worst_us)
	{
		pThis->m_Stats.copy_worst_us = nTime;
	}
	pThis->m_nJobs = 0;
	pThis->m_bCopyBusy = false;
}

void CScreenConsole::Update (void)
{
	if (!m_bRunning)
	{
		return;
	}
	unsigned nNow = CTimer::GetClockTicks ();
	if (!FrameDue (nNow))
	{
		return;
	}

	m_nFrameStart = nNow;
	m_Stats.frames++;
	DrainLog ();
	// a frame after a scroll draws and copies out before the next scroll;
	// none while a freeze's cells are drawn (it would move them), nor
	// while blanked (the panes are written again when shown)
	bool bScroll =    !m_bScrolled && m_Freeze != FreezeDrawing && m_Blank == BlankNone
		       && StartScrolls ();
	m_bScrolled = bScroll;		// (the DMA moves the pixels: the next frame draws)
	if (!bScroll)
	{
		DrawFrame ();
	}

	unsigned nTime = CTimer::GetClockTicks () - nNow;
	m_Stats.total_us += nTime;
	if (nTime > m_Stats.worst_us)
	{
		m_Stats.worst_us = nTime;
	}
}

// The frame clock: frames are due at fixed times; a late one is drawn once
// and the times it missed are skipped, never made up (notes/hdmi.md).
// One that comes while the last frame still goes out waits for the next
bool CScreenConsole::FrameDue (unsigned nNow)
{
	if ((int) (nNow - m_nNextFrame) < 0)
	{
		return false;
	}
	m_nNextFrame += m_nPeriod;
	if ((int) (nNow - m_nNextFrame) >= 0)		// a frame time or more missed
	{
		unsigned nMissed = (nNow - m_nNextFrame) / m_nPeriod + 1;
		m_Stats.skipped += nMissed;
		m_Stats.late++;
		m_nNextFrame += nMissed * m_nPeriod;
	}
	if (m_bCopyBusy)
	{
		m_Stats.copy_waits++;
		if (nNow - m_nCopyStart < CopyTimeoutMicros)
		{
			return false;
		}
		LostCopy ();
	}
	return true;
}

// The log panes' waiting rows in, their pixels moved by DMA (this frame's
// chain): true if any moved
bool CScreenConsole::StartScrolls (void)
{
	ApplyPanes (true);			// (m_nJobs is 0 while no chain runs)
	if (m_nJobs == 0)
	{
		return false;
	}
	CleanChanged ();			// (the DMA reads RAM)
	StartChain (m_nJobs);
	return true;
}

// The changed cells drawn (within the budget) and sent out; a freeze's
// cells, once all drawn, sent out and then held; blanking or shown again,
// sent out once all are drawn; blanked, nothing
void CScreenConsole::DrawFrame (void)
{
	if (m_Blank == BlankOut)
	{
		return;
	}
	bool bAll = DrawDirty (m_nDrawFrom, false);
	if (!bAll)
	{
		m_Stats.over_budget++;
	}
	else
	{
		m_nDrawFrom = 0;
	}

	if (m_Blank != BlankNone)
	{
		if (bAll)
		{
			StartCopy ();
			m_Blank = m_Blank == BlankDrawing ? BlankOut : BlankNone;
		}
		return;
	}

	unsigned nNow = CTimer::GetClockTicks ();
	switch (m_Freeze)
	{
	case FreezeNone:
		StartCopy ();
		break;

	case FreezeDrawing:
		if (bAll)			// the freeze's cells are drawn: out, and held
		{
			StartCopy ();
			m_Freeze = FreezeHeld;
			m_nFreezeDeadline = nNow + m_nFreezeMillis * 1000;
			MarkAllDirty ();	// (the cells now, drawn behind the hold)
		}
		else if ((int) (nNow - m_nFreezeDeadline) >= 0)
		{
			CancelFreeze ();	// (never all drawn: redrawn each frame from elsewhere)
		}
		break;

	case FreezeHeld:
		if ((int) (nNow - m_nFreezeDeadline) >= 0)
		{
			m_Freeze = FreezeNone;	// (what changed behind it goes out)
			StartCopy ();
		}
		break;
	}
}

// Everything waiting applied and drawn at once, the pixels moved by the CPU
// (a panic, the boot's fade, the tests); a freeze not yet held is dropped
void CScreenConsole::Settle (void)
{
	WaitDMA ();
	if (m_Freeze == FreezeDrawing)
	{
		CancelFreeze ();
	}
	DrainLog ();
	ApplyPanes (false);
	DrawDirty (0, true);
}

// In a panic: the last lines, everything drawn, copied by the CPU (the
// other cores are stopped; a crash must show)
void CScreenConsole::Panic (void)
{
	if (!m_bRunning || m_bInPanic)
	{
		return;
	}
	m_bInPanic = true;
	Blank (false);
	Settle ();
	u8 *pScreen = (u8 *) (uintptr) m_pFrameBuffer->GetBuffer ();
	unsigned nPitch = m_pFrameBuffer->GetPitch ();
	for (unsigned y = 0; y < Height; y++)
	{
		memcpy (pScreen + y * nPitch, m_pPixels + y * Width, Width * sizeof (u16));
	}
	m_bInPanic = false;
}

// Every pane, the background and the history emptied (tests)
void CScreenConsole::Clear (void)
{
	m_LogLock.Acquire ();
	m_nLogOut = m_nLogIn;
	m_LogLock.Release ();
	m_nHistory = 0;
	memset (m_nPrinted, 0, sizeof m_nPrinted);
	ClearCells (0, NormalAttr);
	for (unsigned i = 1; i <= m_nPanes; i++)
	{
		ClearPane (i, m_Pane[i].Attr);
	}
}

void CScreenConsole::GetStats (md_screen_info *pInfo, bool bReset)
{
	if (pInfo != 0)
	{
		*pInfo = m_Stats;
	}
	if (bReset)				// the counts: the fields from frames on
	{
		memset (&m_Stats.frames, 0, sizeof m_Stats - offsetof (md_screen_info, frames));
	}
}

// FNV-1a over the cells, characters and attributes (tests)
u32 CScreenConsole::Hash (void) const
{
	u32 nHash = 2166136261u;
	for (unsigned y = 0; y < Rows; y++)
	{
		for (unsigned x = 0; x < Columns; x++)
		{
			nHash = (nHash ^ m_Cells[y][x].Char) * 16777619u;
			nHash = (nHash ^ (m_Cells[y][x].Attr & 0xFF)) * 16777619u;
			nHash = (nHash ^ m_Cells[y][x].Attr >> 8) * 16777619u;
		}
	}
	return nHash;
}

// The cells whose pixels are not their glyph in their colours (black, in
// the framebuffer once a blank is sent out), in the off-screen pixels or
// (bScreen) the framebuffer: 0 once the console has settled (tests).
// Draws nothing.
unsigned CScreenConsole::Verify (bool bScreen)
{
	WaitDMA ();
	const u8 *pBase = bScreen ? (const u8 *) (uintptr) m_pFrameBuffer->GetBuffer ()
				  : (const u8 *) m_pPixels;
	unsigned nPitch = bScreen ? m_pFrameBuffer->GetPitch () : Width * sizeof (u16);
	if (!bScreen)
	{
		// (cleaned too: rows drawn while a freeze holds the copies are
		// still in the cache only)
		CleanAndInvalidateDataCacheRange ((uintptr) m_pPixels, Width * Height * sizeof (u16));
	}
	bool bBlack = bScreen && m_Blank == BlankOut;
	unsigned nBad = 0;
	for (unsigned nRow = 0; nRow < Rows; nRow++)
	{
		for (unsigned x = 0; x < Columns; x++)
		{
			const TCell &Cell = m_Cells[nRow][x];
			u16 Tile[CellHeight];
			const u16 *pGlyph = Glyph (Cell.Char, Tile);
			u16 nFore = bBlack ? BlackPixel : m_Palette[Cell.Attr & 0xFF];
			u16 nBack = bBlack ? BlackPixel : m_Palette[Cell.Attr >> 8];
			bool bBad = false;
			for (unsigned y = 0; y < CellHeight && !bBad; y++)
			{
				const u16 *p = (const u16 *) (pBase + (nRow * CellHeight + y) * nPitch)
					       + x * CellWidth;
				u16 nBits = pGlyph[y];
				for (unsigned i = 0; i < CellWidth; i++, nBits <<= 1)
				{
					if (p[i] != ((nBits & 0x8000) ? nFore : nBack))
					{
						bBad = true;
						break;
					}
				}
			}
			nBad += bBad;
		}
	}
	return nBad;
}

// Every cell drawn, then FNV-1a over the off-screen pixels (tests)
u32 CScreenConsole::PixelHash (void)
{
	Settle ();
	CleanAndInvalidateDataCacheRange ((uintptr) m_pPixels, Width * Height * sizeof (u16));
	u32 nHash = 2166136261u;
	for (unsigned i = 0; i < Width * Height; i++)
	{
		nHash = (nHash ^ (m_pPixels[i] & 0xFF)) * 16777619u;
		nHash = (nHash ^ (m_pPixels[i] >> 8)) * 16777619u;
	}
	return nHash;
}
