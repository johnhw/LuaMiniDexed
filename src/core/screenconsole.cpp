//
// screenconsole.cpp
//
// The HDMI console (screenconsole.h, notes/hdmi.md)
//
#include "screenconsole.h"
#include <circle/bcmframebuffer.h>
#include <circle/dmachannel.h>
#include <circle/interrupt.h>
#include <circle/synchronize.h>
#include <circle/timer.h>
#include <string.h>
#include <assert.h>

// The VGA colours, in ANSI order (notes/hdmi.md §3.7), as RGB
static const u32 VGAColours[16] =
{
	0x000000, 0xAA0000, 0x00AA00, 0xAA5500, 0x0000AA, 0xAA00AA, 0x00AAAA, 0xAAAAAA,
	0x555555, 0xFF5555, 0x55FF55, 0xFFFF55, 0x5555FF, 0xFF55FF, 0x55FFFF, 0xFFFFFF
};

// A log line's colours: by severity (panic, error, warning, notice, debug),
// and the time and source before it
static const u8 SeverityAttr[5] =
{
	(u8) (CScreenConsole::Red << 4 | CScreenConsole::BrightWhite),
	CScreenConsole::BrightRed, CScreenConsole::BrightYellow,
	CScreenConsole::White, CScreenConsole::Grey
};
static const u8 PrefixAttr = CScreenConsole::Grey;
static const u8 NormalAttr = CScreenConsole::White;

#if RASPPI >= 4
static const unsigned DMABurst = 4;		// DMA4 (notes/hdmi.md §9.5)
#else
static const unsigned DMABurst = 1;		// longer bursts hung the legacy engine
#endif

static u16 RGB565 (u32 nRGB)
{
	return (u16) (  (nRGB >> 8 & 0xF800)
		      | (nRGB >> 5 & 0x07E0)
		      | (nRGB >> 3 & 0x001F));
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

CScreenConsole::CScreenConsole (void)
:	m_pLogger (0),
	m_pFrameBuffer (0),
	m_pDMA (0),
	m_pPixels (0),
	m_pPixelMemory (0),
	m_bRunning (FALSE),
	m_nLogIn (0),
	m_nLogOut (0),
	m_bHold (FALSE),
	m_nRawLength (0),
	m_nPaneX (0),
	m_nPaneY (0),
	m_nPaneW (Columns),
	m_nPaneH (Rows),
	m_nPendingFirst (0),
	m_nPendingCount (0),
	m_bPendingFlood (FALSE),
	m_nPeriod (1000000 / 30),
	m_nBudget (4000),
	m_nNextFrame (0),
	m_nFrameStart (0),
	m_nDrawFrom (0),
	m_nChangedY1 (Height),
	m_nChangedY2 (0),
	m_bNeedCopy (FALSE),
	m_bScrolled (FALSE),
	m_bCopyBusy (FALSE),
	m_nCopyStart (0)
{
	for (unsigned i = 0; i < 16; i++)
	{
		m_Palette[i] = RGB565 (VGAColours[i]);
	}
	for (unsigned y = 0; y < Rows; y++)
	{
		for (unsigned x = 0; x < Columns; x++)
		{
			m_Cells[y][x].Char = ' ';
			m_Cells[y][x].Attr = NormalAttr;
		}
		m_DirtyX1[y] = 0;		// every cell drawn at the first frame
		m_DirtyX2[y] = Columns - 1;
	}
	memset (&m_Stats, 0, sizeof m_Stats);
	m_Stats.columns = Columns;
	m_Stats.rows = Rows;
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
		m_pLogger->RegisterLineHandler (LineHandler, this);
	}
}

boolean CScreenConsole::Start (unsigned nFPS, unsigned nBudgetMicros)
{
	if (m_bRunning)
	{
		return TRUE;
	}

	m_pFrameBuffer = new CBcmFrameBuffer (Width, Height, 16);
	if (   m_pFrameBuffer == 0
	    || !m_pFrameBuffer->Initialize ()
	    || m_pFrameBuffer->GetWidth () != Width
	    || m_pFrameBuffer->GetHeight () != Height
	    || m_pFrameBuffer->GetDepth () != 16)
	{
		delete m_pFrameBuffer;
		m_pFrameBuffer = 0;
		Stop ();
		return FALSE;
	}

	m_pPixelMemory = new u8[Width * Height * sizeof (u16) + 64];
	m_pPixels = (u16 *) (((uintptr) m_pPixelMemory + 63) & ~(uintptr) 63);
#if RASPPI >= 4
	// DMA4: its own engine, fast, and the audio does not mind it (§9.5)
	m_pDMA = new CDMAChannel (DMA_CHANNEL_EXTENDED, CInterruptSystem::Get ());
#else
	m_pDMA = new CDMAChannel (DMA_CHANNEL_NORMAL, CInterruptSystem::Get ());
#endif
	if (m_pPixels == 0 || m_pDMA == 0)
	{
		Stop ();
		return FALSE;
	}
	for (unsigned i = 0; i < Width * Height; i++)
	{
		m_pPixels[i] = m_Palette[Black];
	}
	CleanAndInvalidateDataCacheRange ((uintptr) m_pPixels, Width * Height * sizeof (u16));

	SetRate (nFPS, nBudgetMicros);
	m_Stats.available = 1;
	m_Stats.width = Width;
	m_Stats.height = Height;
	m_nNextFrame = CTimer::GetClockTicks ();
	m_bRunning = TRUE;

	return TRUE;
}

void CScreenConsole::Stop (void)
{
	if (m_pLogger != 0)
	{
		m_pLogger->RegisterLineHandler (0, 0);
	}
	m_bRunning = FALSE;
	if (m_pDMA != 0)
	{
		WaitDMA (100000);		// the last copy finishes (a few ms)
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
	if (nFPS < 1) nFPS = 1;
	if (nFPS > 60) nFPS = 60;
	if (nBudgetMicros < 200) nBudgetMicros = 200;
	if (nBudgetMicros > 30000) nBudgetMicros = 30000;
	m_nPeriod = 1000000 / nFPS;
	m_nBudget = nBudgetMicros;
	m_Stats.fps = nFPS;
	m_Stats.budget_us = nBudgetMicros;
}

// The log's way in: any core, task or IRQ level
void CScreenConsole::LineHandler (TLogSeverity Severity, const char *pSource,
				  const char *pMessage, const char *pTime, void *pParam)
{
	CScreenConsole *pThis = static_cast<CScreenConsole *> (pParam);
	assert (pThis != 0);
	if (!pThis->m_bHold)
	{
		pThis->PushLine ((unsigned) Severity, pTime, pSource, pMessage);
	}
}

void CScreenConsole::PushLine (unsigned nSeverity, const char *pTime, const char *pSource,
			       const char *pText)
{
	m_LogLock.Acquire ();
	if (m_nLogIn - m_nLogOut >= LogLines)
	{
		m_nLogOut++;			// the oldest goes
		m_Stats.lines_dropped++;
	}
	TLine *pLine = &m_Log[m_nLogIn % LogLines];
	pLine->Severity = (u8) (nSeverity <= LogDebug ? nSeverity : LogNotice);
	CopyString (pLine->Time, pTime, MaxTime);
	CopyString (pLine->Source, pSource, MaxSource);
	CopyString (pLine->Text, pText, MaxText);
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
			if (!m_bHold)
			{
				PushLine (LogNotice, "", "", m_RawLine);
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

void CScreenConsole::Hold (boolean bHold)
{
	m_bHold = bHold;
}

void CScreenConsole::InjectLine (unsigned nSeverity, const char *pTime, const char *pSource,
				 const char *pText)
{
	PushLine (nSeverity, pTime, pSource, pText);
}

void CScreenConsole::Clear (void)
{
	m_LogLock.Acquire ();
	m_nLogOut = m_nLogIn;
	m_LogLock.Release ();
	m_nPendingFirst = 0;
	m_nPendingCount = 0;
	m_bPendingFlood = FALSE;
	for (unsigned y = 0; y < Rows; y++)
	{
		for (unsigned x = 0; x < Columns; x++)
		{
			if (m_Cells[y][x].Char != ' ' || m_Cells[y][x].Attr != NormalAttr)
			{
				m_Cells[y][x].Char = ' ';
				m_Cells[y][x].Attr = NormalAttr;
				MarkDirty (y, x, x);
			}
		}
	}
}

boolean CScreenConsole::SetPane (unsigned nX, unsigned nY, unsigned nW, unsigned nH)
{
	if (nW == 0 || nH == 0 || nX + nW > Columns || nY + nH > Rows)
	{
		return FALSE;
	}
	m_nPaneX = nX;
	m_nPaneY = nY;
	m_nPaneW = nW;
	m_nPaneH = nH;
	Clear ();
	return TRUE;
}

// The lines waiting, wrapped into the pane's rows (core 0)
void CScreenConsole::DrainLog (void)
{
	while (TRUE)
	{
		TLine Line;
		m_LogLock.Acquire ();
		boolean bAny = m_nLogIn != m_nLogOut;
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

		// "time source: text", the prefix dim, the text by severity
		TCell Row[Columns];
		unsigned x = 0;
		auto Put = [&] (const char *s, u8 nAttr)
		{
			for (; *s != '\0'; s++)
			{
				if (x == m_nPaneW)
				{
					AddRow (Row);
					x = 0;
				}
				u8 c = (u8) *s;
				Row[x].Char = c < ' ' ? ' ' : c;
				Row[x].Attr = nAttr;
				x++;
			}
		};
		if (Line.Time[0] != '\0')
		{
			Put (Line.Time, PrefixAttr);
			Put (" ", PrefixAttr);
		}
		if (Line.Source[0] != '\0')
		{
			Put (Line.Source, PrefixAttr);
			Put (": ", PrefixAttr);
		}
		Put (Line.Text, SeverityAttr[Line.Severity]);
		for (; x < m_nPaneW; x++)
		{
			Row[x].Char = ' ';
			Row[x].Attr = NormalAttr;
		}
		AddRow (Row);
	}
}

// A row to scroll into the pane at the next frame. More rows than the pane
// has: only its last rows are seen, so the oldest go (a flood)
void CScreenConsole::AddRow (const TCell *pRow)
{
	if (m_nPendingCount == m_nPaneH)
	{
		m_nPendingFirst = (m_nPendingFirst + 1) % m_nPaneH;
		m_nPendingCount--;
		m_bPendingFlood = TRUE;
	}
	memcpy (m_Pending[(m_nPendingFirst + m_nPendingCount) % m_nPaneH], pRow,
		m_nPaneW * sizeof (TCell));
	m_nPendingCount++;
}

// The pending rows into the pane: one move of its cells and pixels by all of
// them, or (a flood, or a full pane's worth) every row written again. The
// pixels move by DMA (bDMA: the frame's; true is returned while it runs,
// and the new rows are drawn by the next frame), or by the CPU (a panic,
// the tests): a move of the whole screen by the CPU is 8 MB of RAM traffic
// in a few ms, which makes the audio late (notes/hdmi.md §9.6)
boolean CScreenConsole::ApplyScroll (boolean bDMA)
{
	unsigned n = m_nPendingCount;
	if (n == 0)
	{
		return FALSE;
	}
	boolean bStarted = FALSE;

	unsigned nKeep = m_bPendingFlood || n >= m_nPaneH ? 0 : m_nPaneH - n;
	if (nKeep > 0)
	{
		// the cells, and the pane's part of each row's changed range (a
		// row's range may be wider than the pane: it stays, harmless)
		for (unsigned y = 0; y < nKeep; y++)
		{
			unsigned nTo = m_nPaneY + y, nFrom = nTo + n;
			memcpy (&m_Cells[nTo][m_nPaneX], &m_Cells[nFrom][m_nPaneX],
				m_nPaneW * sizeof (TCell));
			unsigned nX1 = m_DirtyX1[nFrom], nX2 = m_DirtyX2[nFrom];
			if (nX1 < m_nPaneX) nX1 = m_nPaneX;
			if (nX2 > m_nPaneX + m_nPaneW - 1) nX2 = m_nPaneX + m_nPaneW - 1;
			if (nX1 <= nX2)
			{
				MarkDirty (nTo, nX1, nX2);
			}
		}
		// the pixels
		unsigned nX = m_nPaneX * CellWidth;
		unsigned nBytes = m_nPaneW * CellWidth * sizeof (u16);
		unsigned nY0 = m_nPaneY * CellHeight;
		unsigned nShift = n * CellHeight;
		if (bDMA)
		{
			// the pane's columns, a block a pixel row, moved up (the
			// destination before the source, so a forward copy is
			// safe; the strides skip the other columns), from RAM: what
			// the CPU drew goes there first
			if (m_nChangedY1 <= m_nChangedY2)
			{
				CleanAndInvalidateDataCacheRange ((uintptr) (m_pPixels + m_nChangedY1 * Width),
								  (m_nChangedY2 - m_nChangedY1 + 1) * Width * sizeof (u16));
				m_nChangedY1 = Height;
				m_nChangedY2 = 0;
			}
			m_bCopyBusy = TRUE;
			m_nCopyStart = CTimer::GetClockTicks ();
			m_pDMA->SetCompletionRoutine (CopyDone, this);
			// (a block a pixel row, as the copy out: see StartCopy)
			unsigned nStride = Width * sizeof (u16) - nBytes;
			m_pDMA->SetupMemCopy2D (m_pPixels + nY0 * Width + nX,
						m_pPixels + (nY0 + nShift) * Width + nX,
						nBytes, nKeep * CellHeight, nStride, DMABurst,
						nStride);
			m_pDMA->Start ();
			bStarted = TRUE;
		}
		else
		{
			// (the cache's lines may be older than what DMA wrote)
			CleanAndInvalidateDataCacheRange ((uintptr) (m_pPixels + nY0 * Width),
							  m_nPaneH * CellHeight * Width * sizeof (u16));
			for (unsigned y = 0; y < nKeep * CellHeight; y++)
			{
				memmove (m_pPixels + (nY0 + y) * Width + nX,
					 m_pPixels + (nY0 + y + nShift) * Width + nX, nBytes);
			}
			ChangedPixels (nY0, nY0 + nKeep * CellHeight - 1);
		}
		m_bNeedCopy = TRUE;
		m_Stats.scrolls++;
	}
	else
	{
		m_Stats.redraws++;
	}

	// the new rows at the bottom (or all of them), each drawn whole
	unsigned nNew = m_nPaneH - nKeep;		// n, or the pane's height
	unsigned nFirst = m_nPendingCount - (nNew < m_nPendingCount ? nNew : m_nPendingCount);
	for (unsigned i = 0; i < nNew; i++)
	{
		unsigned y = m_nPaneY + nKeep + i;
		unsigned nIndex = nFirst + i;
		if (nIndex < m_nPendingCount)
		{
			memcpy (&m_Cells[y][m_nPaneX],
				m_Pending[(m_nPendingFirst + nIndex) % m_nPaneH],
				m_nPaneW * sizeof (TCell));
		}
		else
		{
			for (unsigned x = 0; x < m_nPaneW; x++)
			{
				m_Cells[y][m_nPaneX + x].Char = ' ';
				m_Cells[y][m_nPaneX + x].Attr = NormalAttr;
			}
		}
		MarkDirty (y, m_nPaneX, m_nPaneX + m_nPaneW - 1);
	}

	m_nPendingFirst = 0;
	m_nPendingCount = 0;
	m_bPendingFlood = FALSE;
	return bStarted;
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

void CScreenConsole::ChangedPixels (unsigned nY1, unsigned nY2)
{
	if (nY1 < m_nChangedY1) m_nChangedY1 = nY1;
	if (nY2 > m_nChangedY2) m_nChangedY2 = nY2;
}

void CScreenConsole::DrawRow (unsigned nRow, unsigned nX1, unsigned nX2)
{
	// none of the row's lines kept in the cache from before a DMA wrote it
	// (a write to part of a line would put the old rest back)
	CleanAndInvalidateDataCacheRange ((uintptr) (m_pPixels + nRow * CellHeight * Width),
					  CellHeight * Width * sizeof (u16));
	for (unsigned x = nX1; x <= nX2; x++)
	{
		const TCell &Cell = m_Cells[nRow][x];
		const u16 *pGlyph = ConsoleFont.Glyphs[Cell.Char];
		u16 nFore = m_Palette[Cell.Attr & 0x0F];
		u16 nBack = m_Palette[Cell.Attr >> 4];
		u16 *p = m_pPixels + nRow * CellHeight * Width + x * CellWidth;
		for (unsigned y = 0; y < CellHeight; y++, p += Width)
		{
			u16 nBits = pGlyph[y];
			for (unsigned i = 0; i < CellWidth; i++, nBits <<= 1)
			{
				p[i] = (nBits & 0x8000) ? nFore : nBack;
			}
		}
	}
	m_Stats.cells += nX2 - nX1 + 1;
	m_bNeedCopy = TRUE;
	ChangedPixels (nRow * CellHeight, nRow * CellHeight + CellHeight - 1);
}

// The changed cells drawn, from row nStart round, until the budget is spent
// or MaxCellsPerFrame drawn (unless bNoBudget). True if all were drawn.
boolean CScreenConsole::DrawDirty (unsigned nStart, boolean bNoBudget)
{
	unsigned nCells = 0;
	for (unsigned i = 0; i < Rows; i++)
	{
		unsigned y = (nStart + i) % Rows;
		if (m_DirtyX1[y] > m_DirtyX2[y])
		{
			continue;
		}
		if (   !bNoBudget
		    && (   nCells >= MaxCellsPerFrame
			|| CTimer::GetClockTicks () - m_nFrameStart > m_nBudget))
		{
			m_nDrawFrom = y;		// the next frame starts here
			return FALSE;
		}
		DrawRow (y, m_DirtyX1[y], m_DirtyX2[y]);
		nCells += m_DirtyX2[y] - m_DirtyX1[y] + 1;
		m_DirtyX1[y] = Columns;
		m_DirtyX2[y] = 0;
	}
	return TRUE;
}

void CScreenConsole::StartCopy (void)
{
	if (!m_bNeedCopy)
	{
		return;
	}
	m_bNeedCopy = FALSE;
	if (m_nChangedY1 <= m_nChangedY2)
	{
		// what the CPU drew to RAM (the DMA reads RAM, not the cache)
		CleanAndInvalidateDataCacheRange ((uintptr) (m_pPixels + m_nChangedY1 * Width),
						  (m_nChangedY2 - m_nChangedY1 + 1) * Width * sizeof (u16));
		m_nChangedY1 = Height;
		m_nChangedY2 = 0;
	}

	void *pScreen = (void *) (uintptr) m_pFrameBuffer->GetBuffer ();
	unsigned nPitch = m_pFrameBuffer->GetPitch ();
	const unsigned nBurst = DMABurst;
	m_bCopyBusy = TRUE;
	m_nCopyStart = CTimer::GetClockTicks ();
	m_pDMA->SetCompletionRoutine (CopyDone, this);
	// a block a pixel row, always: one 4 MB block (SetupMemCopy) makes the
	// audio late where this does not (notes/hdmi.md §9.6)
	m_pDMA->SetupMemCopy2D (pScreen, m_pPixels, Width * sizeof (u16), Height,
				nPitch - Width * sizeof (u16), nBurst);
	m_pDMA->Start ();
	m_Stats.copies++;
}

void CScreenConsole::WaitDMA (unsigned nMaxMicros)
{
	unsigned nStart = CTimer::GetClockTicks ();
	while (m_bCopyBusy && CTimer::GetClockTicks () - nStart < nMaxMicros)
	{
		// (a whole frame: a few ms)
	}
}

void CScreenConsole::CopyDone (unsigned nChannel, unsigned nBuffer, boolean bStatus, void *pParam)
{
	CScreenConsole *pThis = static_cast<CScreenConsole *> (pParam);
	unsigned nTime = CTimer::GetClockTicks () - pThis->m_nCopyStart;
	if (nTime > pThis->m_Stats.copy_worst_us)
	{
		pThis->m_Stats.copy_worst_us = nTime;
	}
	pThis->m_bCopyBusy = FALSE;
}

// The frame clock: frames are due at fixed times; a late one is drawn once
// and the times it missed are skipped, never made up (notes/hdmi.md §3.2)
void CScreenConsole::Update (void)
{
	if (!m_bRunning)
	{
		return;
	}
	unsigned nNow = CTimer::GetClockTicks ();
	if ((int) (nNow - m_nNextFrame) < 0)
	{
		return;
	}
	m_nNextFrame += m_nPeriod;
	if ((int) (nNow - m_nNextFrame) >= 0)		// a frame time or more missed
	{
		unsigned nMissed = (nNow - m_nNextFrame) / m_nPeriod + 1;
		m_Stats.skipped += nMissed;
		m_Stats.late++;
		m_nNextFrame += nMissed * m_nPeriod;
	}
	if (m_bCopyBusy)			// the last frame still going out
	{
		m_Stats.copy_waits++;
		return;
	}

	m_nFrameStart = nNow;
	m_Stats.frames++;
	DrainLog ();
	// a frame after a scroll draws and copies out before the next scroll
	if (m_bScrolled)
	{
		m_bScrolled = FALSE;
	}
	else if (ApplyScroll (TRUE))		// the DMA moves the pixels: the next frame draws
	{
		m_bScrolled = TRUE;
	}
	if (!m_bScrolled)
	{
		if (!DrawDirty (m_nDrawFrom, FALSE))
		{
			m_Stats.over_budget++;
		}
		else
		{
			m_nDrawFrom = 0;
		}
		StartCopy ();
	}

	unsigned nTime = CTimer::GetClockTicks () - nNow;
	if (nTime > m_Stats.worst_us)
	{
		m_Stats.worst_us = nTime;
	}
}

// In a panic: the last lines, everything drawn, copied by the CPU (the
// other cores are stopped; a crash must show)
void CScreenConsole::Panic (void)
{
	if (!m_bRunning)
	{
		return;
	}
	WaitDMA (100000);
	DrainLog ();
	ApplyScroll (FALSE);
	DrawDirty (0, TRUE);
	u8 *pScreen = (u8 *) (uintptr) m_pFrameBuffer->GetBuffer ();
	unsigned nPitch = m_pFrameBuffer->GetPitch ();
	for (unsigned y = 0; y < Height; y++)
	{
		memcpy (pScreen + y * nPitch, m_pPixels + y * Width, Width * sizeof (u16));
	}
}

void CScreenConsole::GetStats (md_screen_info *pInfo, boolean bReset)
{
	if (pInfo != 0)
	{
		pInfo->available = m_Stats.available;
		pInfo->width = m_Stats.width;
		pInfo->height = m_Stats.height;
		pInfo->columns = m_Stats.columns;
		pInfo->rows = m_Stats.rows;
		pInfo->fps = m_Stats.fps;
		pInfo->budget_us = m_Stats.budget_us;
		pInfo->frames = m_Stats.frames;
		pInfo->late = m_Stats.late;
		pInfo->skipped = m_Stats.skipped;
		pInfo->copy_waits = m_Stats.copy_waits;
		pInfo->over_budget = m_Stats.over_budget;
		pInfo->worst_us = m_Stats.worst_us;
		pInfo->copies = m_Stats.copies;
		pInfo->copy_worst_us = m_Stats.copy_worst_us;
		pInfo->cells = m_Stats.cells;
		pInfo->scrolls = m_Stats.scrolls;
		pInfo->redraws = m_Stats.redraws;
		pInfo->lines = m_Stats.lines;
		pInfo->lines_dropped = m_Stats.lines_dropped;
	}
	if (bReset)
	{
		m_Stats.frames = m_Stats.late = m_Stats.skipped = m_Stats.copy_waits = 0;
		m_Stats.over_budget = m_Stats.worst_us = m_Stats.copies = m_Stats.copy_worst_us = 0;
		m_Stats.cells = m_Stats.scrolls = m_Stats.redraws = 0;
		m_Stats.lines = m_Stats.lines_dropped = 0;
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
			nHash = (nHash ^ m_Cells[y][x].Attr) * 16777619u;
		}
	}
	return nHash;
}

// The cells whose pixels are not their glyph in their colours, in the
// off-screen pixels or (bScreen) the framebuffer: 0 once the console has
// settled (tests). Draws nothing.
unsigned CScreenConsole::Verify (boolean bScreen)
{
	if (!m_bRunning)
	{
		return 0;
	}
	WaitDMA (100000);
	const u8 *pBase = bScreen ? (const u8 *) (uintptr) m_pFrameBuffer->GetBuffer ()
				  : (const u8 *) m_pPixels;
	unsigned nPitch = bScreen ? m_pFrameBuffer->GetPitch () : Width * sizeof (u16);
	if (!bScreen)
	{
		InvalidateDataCacheRange ((uintptr) m_pPixels, Width * Height * sizeof (u16));
	}
	unsigned nBad = 0;
	for (unsigned nRow = 0; nRow < Rows; nRow++)
	{
		for (unsigned x = 0; x < Columns; x++)
		{
			const TCell &Cell = m_Cells[nRow][x];
			const u16 *pGlyph = ConsoleFont.Glyphs[Cell.Char];
			u16 nFore = m_Palette[Cell.Attr & 0x0F];
			u16 nBack = m_Palette[Cell.Attr >> 4];
			boolean bBad = FALSE;
			for (unsigned y = 0; y < CellHeight && !bBad; y++)
			{
				const u16 *p = (const u16 *) (pBase + (nRow * CellHeight + y) * nPitch)
					       + x * CellWidth;
				u16 nBits = pGlyph[y];
				for (unsigned i = 0; i < CellWidth; i++, nBits <<= 1)
				{
					if (p[i] != ((nBits & 0x8000) ? nFore : nBack))
					{
						bBad = TRUE;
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
	if (!m_bRunning)
	{
		return 0;
	}
	WaitDMA (100000);
	ApplyScroll (FALSE);
	DrawDirty (0, TRUE);
	CleanAndInvalidateDataCacheRange ((uintptr) m_pPixels, Width * Height * sizeof (u16));
	u32 nHash = 2166136261u;
	for (unsigned i = 0; i < Width * Height; i++)
	{
		nHash = (nHash ^ (m_pPixels[i] & 0xFF)) * 16777619u;
		nHash = (nHash ^ (m_pPixels[i] >> 8)) * 16777619u;
	}
	return nHash;
}
