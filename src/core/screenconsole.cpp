//
// screenconsole.cpp
//
// The HDMI console (screenconsole.h, notes/hdmi.md)
//
#include "screenconsole.h"
#include "cp437.h"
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

// A log line's colours: its text's by severity (panic, error, warning,
// notice, debug; a notice is in the pane's own colours, the others on the
// pane's background but a panic), and the time and source before it
static const u8 SeverityFore[5] =
{
	CScreenConsole::BrightWhite, CScreenConsole::BrightRed, CScreenConsole::BrightYellow,
	CScreenConsole::White, CScreenConsole::Grey
};
static const u16 PanicAttr = (u16) (CScreenConsole::Red << 8 | CScreenConsole::BrightWhite);
static const u8 PrefixFore = CScreenConsole::Grey;
static const u16 NormalAttr = CScreenConsole::White;

#if RASPPI >= 4
static const unsigned DMABurst = 4;		// DMA4 (notes/hdmi.md §9.5)
#else
static const unsigned DMABurst = 1;		// longer bursts hung the legacy engine
#endif

// SetLayout's refusals: (the reason << 8) | the pane (from 1)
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

// The log's text (UTF-8) as cells: each character code page 437 has its
// byte, any other (or a broken sequence) '?', a control character a
// space, as screen.lua's cells()
static void CopyCells (char *pTo, const char *pFrom, unsigned nSize)
{
	unsigned n = 0;
	const u8 *p = (const u8 *) (pFrom != 0 ? pFrom : "");
	while (*p != 0 && n + 1 < nSize)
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
		for (; i < nLength && (p[i] & 0xC0) == 0x80; i++)	// (stops at the '\0')
		{
			nChar = nChar << 6 | (p[i] & 0x3F);
		}
		char Cell = '?';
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
	pTo[n] = '\0';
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
	m_bInPanic (FALSE),
	m_bFrozen (FALSE),
	m_nFreezeEnd (0),
	m_nRawLength (0),
	m_nHistoryIn (0),
	m_nHistoryFloor (0),
	m_nPanes (0),
	m_nPeriod (1000000 / 30),
	m_nBudget (4000),
	m_nNextFrame (0),
	m_nFrameStart (0),
	m_nDrawFrom (0),
	m_nChangedY1 (Height),
	m_nChangedY2 (0),
	m_bNeedCopy (FALSE),
	m_bScrolled (FALSE),
	m_nJobs (0),
	m_nJobNext (0),
	m_bCopyBusy (FALSE),
	m_nCopyStart (0)
{
	for (unsigned i = 0; i < Colours; i++)
	{
		m_PaletteRGB[i] = DefaultColour (i);
		m_Palette[i] = RGB565 (m_PaletteRGB[i]);
	}
	memset (m_Pane, 0, sizeof m_Pane);
	memset (&m_Stats, 0, sizeof m_Stats);
	m_Stats.columns = Columns;
	m_Stats.rows = Rows;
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
		pThis->PushLine ((unsigned) Severity, 0, 0, pTime, pSource, pMessage);
	}
}

void CScreenConsole::PushLine (unsigned nSeverity, unsigned nPane, unsigned nAttr,
			       const char *pTime, const char *pSource, const char *pText)
{
	m_LogLock.Acquire ();
	if (m_nLogIn - m_nLogOut >= LogLines)
	{
		m_nLogOut++;			// the oldest goes
		m_Stats.lines_dropped++;
	}
	TLine *pLine = &m_Log[m_nLogIn % LogLines];
	pLine->Severity = (u8) (nSeverity <= LogDebug ? nSeverity : LogNotice);
	pLine->Pane = (u8) nPane;
	pLine->Attr = (u16) nAttr;
	CopyString (pLine->Time, pTime, MaxTime);
	CopyCells (pLine->Source, pSource, MaxSource);
	if (nPane == 0)
	{
		CopyCells (pLine->Text, pText, MaxText);	// (a pane's print is cells)
	}
	else
	{
		CopyString (pLine->Text, pText, MaxText);
	}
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

void CScreenConsole::Hold (boolean bHold)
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
// panes show the history their filters take.
int CScreenConsole::SetLayout (const md_pane_spec *pSpecs, unsigned nCount)
{
	if (pSpecs == 0)			// (no list; an empty one: no panes)
	{
		DefaultLayout ();
		return 0;
	}
	if (nCount > MaxPanes)
	{
		return LayoutTooMany << 8 | (MaxPanes + 1);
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
		rPane.Kind = r.kind;
		rPane.Attr = r.attr;
		rPane.Level = r.level;
		rPane.Wrap = r.wrap ? TRUE : FALSE;
		CopyString (rPane.Source, r.source, MaxSource);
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
	SetLayout (&Spec, 1);
}

void CScreenConsole::SetCell (unsigned nRow, unsigned nCol, u8 nChar, u16 nAttr)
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
			  unsigned nLength, const u16 *pAttrs, unsigned nAttr)
{
	if (nPane > m_nPanes || pChars == 0)
	{
		return;
	}
	unsigned nX = 0, nY = 0, nW = Columns, nH = Rows;
	if (nPane > 0)
	{
		const TPane &rPane = m_Pane[nPane];
		nX = rPane.X; nY = rPane.Y; nW = rPane.W; nH = rPane.H;
	}
	if (nRow >= nH)
	{
		return;
	}
	for (unsigned i = 0; i < nLength && nCol + i < nW; i++)
	{
		unsigned x = nX + nCol + i, y = nY + nRow;
		if (m_Owner[y][x] == nPane)
		{
			SetCell (y, x, (u8) pChars[i], pAttrs != 0 ? pAttrs[i] : (u16) nAttr);
		}
	}
}

// What is at a place in a pane (pane 0: the screen's), cut at its edge:
// the number of cells read
unsigned CScreenConsole::Read (unsigned nPane, unsigned nCol, unsigned nRow, char *pChars,
			       u16 *pAttrs, unsigned nLength) const
{
	if (nPane > m_nPanes)
	{
		return 0;
	}
	unsigned nX = 0, nY = 0, nW = Columns, nH = Rows;
	if (nPane > 0)
	{
		const TPane &rPane = m_Pane[nPane];
		nX = rPane.X; nY = rPane.Y; nW = rPane.W; nH = rPane.H;
	}
	if (nRow >= nH)
	{
		return 0;
	}
	unsigned i = 0;
	for (; i < nLength && nCol + i < nW; i++)
	{
		const TCell &rCell = m_Cells[nY + nRow][nX + nCol + i];
		if (pChars != 0) pChars[i] = (char) rCell.Char;
		if (pAttrs != 0) pAttrs[i] = rCell.Attr;
	}
	return i;
}

// A line into a log pane, as the log's come (in order with them)
boolean CScreenConsole::Print (unsigned nPane, const char *pText, unsigned nAttr)
{
	if (nPane == 0 || nPane > m_nPanes || m_Pane[nPane].Kind != KindLog)
	{
		return FALSE;
	}
	PushLine (LogNotice, nPane, nAttr, "", "", pText);
	return TRUE;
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
		rPane.Attr = (u16) nAttr;
		rPane.PendingFirst = 0;
		rPane.PendingCount = 0;
		rPane.Flood = FALSE;
		rPane.Back = 0;
		rPane.Redraw = FALSE;
		rPane.Since = m_nHistoryIn;
	}
	ClearCells (nPane, (u16) nAttr);
}

void CScreenConsole::ClearCells (unsigned nPane, u16 nAttr)
{
	unsigned nX = 0, nY = 0, nW = Columns, nH = Rows;
	if (nPane > 0)
	{
		const TPane &rPane = m_Pane[nPane];
		nX = rPane.X; nY = rPane.Y; nW = rPane.W; nH = rPane.H;
	}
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
	int nBack = (int) rPane.Back + nRows;
	if (nBack < 0)
	{
		nBack = 0;
	}

	// at most its history's rows less its height
	unsigned nTotal = 0;
	for (unsigned n = Oldest (rPane); n < m_nHistoryIn; n++)
	{
		const TLine &rLine = m_History[n % HistoryLines];
		if (Takes (rPane, nPane, rLine))
		{
			nTotal += CountRows (rPane, rLine);
		}
	}
	unsigned nMost = nTotal > rPane.H ? nTotal - rPane.H : 0;
	if ((unsigned) nBack > nMost)
	{
		nBack = (int) nMost;
	}

	if ((unsigned) nBack != rPane.Back || nBack > 0)
	{
		rPane.Back = (unsigned) nBack;
		rPane.Redraw = TRUE;
	}
	return nBack;
}

void CScreenConsole::Reset (void)
{
	for (unsigned i = 0; i < Colours; i++)
	{
		m_PaletteRGB[i] = DefaultColour (i);
		m_Palette[i] = RGB565 (m_PaletteRGB[i]);
	}
	m_bHold = FALSE;
	m_bFrozen = FALSE;
	DefaultLayout ();			// (every cell drawn again)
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

void CScreenConsole::FadeIn (unsigned nFadeMillis, unsigned nHoldMillis, unsigned nEaseMilli)
{
	if (!m_bRunning)
	{
		return;
	}
	if (nFadeMillis > MaxFadeMillis) nFadeMillis = MaxFadeMillis;
	if (nHoldMillis > MaxFadeMillis) nHoldMillis = MaxFadeMillis;
	float fEase = nEaseMilli / 1000.0f;
	if (fEase < 0.1f) fEase = 0.1f;

	Settle ();				// (what is waiting, before the colours change)
	WaitDMA (100000);
	u16 Saved[Colours];
	memcpy (Saved, m_Palette, sizeof Saved);
	unsigned nStart = CTimer::GetClockTicks ();
	unsigned nFade = nFadeMillis * 1000;
	for (;;)
	{
		unsigned nNow = CTimer::GetClockTicks () - nStart;
		float t = nFade > 0 && nNow < nFade ? (float) nNow / nFade : 1.0f;
		// t^ease (powf is not needed: the exponent's whole part by
		// multiplying, its fraction by a square-root step or two)
		float e = 1.0f;
		float x = t, f = fEase;
		while (f >= 1.0f) { e *= x; f -= 1.0f; }
		float r = x;			// x^(1/2), x^(1/4), ... for the fraction's bits
		for (int i = 0; i < 6 && f > 0.0f; i++)
		{
			r = __builtin_sqrtf (r);
			if (f >= 0.5f) { e *= r; f -= 0.5f; }
			f *= 2.0f;
		}
		unsigned ne = t >= 1.0f ? 256 : (unsigned) (e * 256.0f);
		for (unsigned i = 0; i < Colours; i++)
		{
			m_Palette[i] = FromWhite (m_PaletteRGB[i], ne);
		}
		MarkAllDirty ();
		DrawDirty (0, TRUE);
		m_bNeedCopy = TRUE;
		StartCopy ();
		WaitDMA (100000);
		m_Stats.frames++;
		if (t >= 1.0f)
		{
			break;
		}
	}
	memcpy (m_Palette, Saved, sizeof Saved);	// (exactly as they were)
	unsigned nHeld = CTimer::GetClockTicks ();
	while (CTimer::GetClockTicks () - nHeld < nHoldMillis * 1000)
	{
		// (the boot waits: the sound starts after the splash)
	}
}

void CScreenConsole::Freeze (unsigned nMillis)
{
	if (!m_bRunning)
	{
		return;
	}
	m_bFrozen = FALSE;
	m_bNeedCopy = TRUE;			// (what was drawn behind a freeze)
	if (nMillis == 0)
	{
		return;
	}
	if (nMillis > MaxFreezeMillis)
	{
		nMillis = MaxFreezeMillis;
	}
	Settle ();				// every cell drawn, now
	StartCopy ();
	m_bFrozen = TRUE;
	m_nFreezeEnd = CTimer::GetClockTicks () + nMillis * 1000;
}

void CScreenConsole::SetPalette (unsigned nIndex, u32 nRGB)
{
	if (nIndex < Colours)
	{
		m_PaletteRGB[nIndex] = nRGB & 0xFFFFFF;
	}
	if (nIndex < Colours && m_Palette[nIndex] != RGB565 (nRGB))
	{
		m_Palette[nIndex] = RGB565 (nRGB);
		MarkAllDirty ();		// (spread over frames by the budget)
	}
}

// Whether a log pane takes a line: one printed to it, or one of the log's
// at its level or more severe, from one of its sources
boolean CScreenConsole::Takes (const TPane &rPane, unsigned nPane, const TLine &rLine) const
{
	if (rLine.Pane != 0)
	{
		return rLine.Pane == nPane;
	}
	if (rPane.Level == 0 || rLine.Severity > rPane.Level)
	{
		return FALSE;
	}
	if (rPane.Source[0] == '\0')
	{
		return TRUE;
	}
	unsigned nLength = strlen (rLine.Source);
	for (const char *p = rPane.Source; *p != '\0'; )
	{
		const char *pEnd = strchr (p, ',');
		unsigned n = pEnd != 0 ? (unsigned) (pEnd - p) : strlen (p);
		if (n == nLength && strncmp (p, rLine.Source, n) == 0)
		{
			return TRUE;
		}
		if (pEnd == 0)
		{
			break;
		}
		p = pEnd + 1;
	}
	return FALSE;
}

// A line as a log pane shows it, a row at a time (Emit (const TCell *)):
// "time source: text", the prefix dim, the text by severity; wrapped at
// the pane's width, or cut
template <typename TEmit>
void CScreenConsole::WrapLine (const TPane &rPane, const TLine &rLine, TEmit Emit) const
{
	TCell Row[Columns];
	unsigned x = 0;
	boolean bCut = FALSE;
	u16 nBack = rPane.Attr & 0xFF00;
	auto Put = [&] (const char *s, u16 nAttr)
	{
		for (; *s != '\0' && !bCut; s++)
		{
			if (x == rPane.W)
			{
				if (!rPane.Wrap)
				{
					bCut = TRUE;
					return;
				}
				Emit (Row);
				x = 0;
			}
			u8 c = (u8) *s;
			Row[x].Char = c;		// (already cells: CopyCells)
			Row[x].Attr = nAttr;
			x++;
		}
	};
	if (rLine.Pane != 0)
	{
		Put (rLine.Text, rLine.Attr);
	}
	else
	{
		if (rLine.Time[0] != '\0')
		{
			Put (rLine.Time, nBack | PrefixFore);
			Put (" ", nBack | PrefixFore);
		}
		if (rLine.Source[0] != '\0')
		{
			Put (rLine.Source, nBack | PrefixFore);
			Put (": ", nBack | PrefixFore);
		}
		u16 nAttr =   rLine.Severity == LogPanic ? PanicAttr
			    : rLine.Severity == LogNotice ? rPane.Attr
			    : (u16) (nBack | SeverityFore[rLine.Severity]);
		Put (rLine.Text, nAttr);
	}
	for (; x < rPane.W; x++)
	{
		Row[x].Char = ' ';
		Row[x].Attr = rPane.Attr;
	}
	Emit (Row);
}

// The oldest line of the history a log pane may show
unsigned CScreenConsole::Oldest (const TPane &rPane) const
{
	unsigned nOldest = m_nHistoryIn > HistoryLines ? m_nHistoryIn - HistoryLines : 0;
	if (nOldest < m_nHistoryFloor) nOldest = m_nHistoryFloor;
	if (nOldest < rPane.Since) nOldest = rPane.Since;
	return nOldest;
}

// The rows WrapLine makes of a line
unsigned CScreenConsole::CountRows (const TPane &rPane, const TLine &rLine) const
{
	if (!rPane.Wrap)
	{
		return 1;
	}
	unsigned nLength = strlen (rLine.Text);
	if (rLine.Pane == 0)
	{
		if (rLine.Time[0] != '\0') nLength += strlen (rLine.Time) + 1;
		if (rLine.Source[0] != '\0') nLength += strlen (rLine.Source) + 2;
	}
	return nLength == 0 ? 1 : (nLength + rPane.W - 1) / rPane.W;
}

// The lines waiting: into the history, and wrapped into the rows of the
// log panes that take them (core 0)
void CScreenConsole::DrainLog (void)
{
	while (TRUE)
	{
		m_LogLock.Acquire ();
		boolean bAny = m_nLogIn != m_nLogOut;
		if (bAny)
		{
			m_History[m_nHistoryIn % HistoryLines] = m_Log[m_nLogOut % LogLines];
			m_nLogOut++;
		}
		m_LogLock.Release ();
		if (!bAny)
		{
			return;
		}
		const TLine &rLine = m_History[m_nHistoryIn % HistoryLines];
		m_nHistoryIn++;
		m_Stats.lines++;

		for (unsigned i = 1; i <= m_nPanes; i++)
		{
			TPane &rPane = m_Pane[i];
			if (   rPane.Kind == KindLog && rPane.Back == 0 && !rPane.Redraw
			    && Takes (rPane, i, rLine))
			{
				WrapLine (rPane, rLine, [&] (const TCell *pRow) { AddRow (rPane, pRow); });
			}
		}
	}
}

// A row to scroll into a log pane at the next frame. More rows than the
// pane has: only its last rows are seen, so the oldest go (a flood)
void CScreenConsole::AddRow (TPane &rPane, const TCell *pRow)
{
	if (rPane.PendingCount == rPane.H)
	{
		rPane.PendingFirst = (rPane.PendingFirst + 1) % rPane.H;
		rPane.PendingCount--;
		rPane.Flood = TRUE;
	}
	unsigned nRing = (rPane.PendingFirst + rPane.PendingCount) % rPane.H;
	memcpy (&m_Pending[rPane.Y + nRing][rPane.X], pRow, rPane.W * sizeof (TCell));
	rPane.PendingCount++;
}

// A log pane written again from the history: its last rows (less those it
// is paged back), at the bottom; only the cells that change are drawn
void CScreenConsole::RedrawPane (unsigned nPane)
{
	TPane &rPane = m_Pane[nPane];
	rPane.Redraw = FALSE;
	rPane.PendingFirst = 0;
	rPane.PendingCount = 0;
	rPane.Flood = FALSE;
	m_Stats.redraws++;
	unsigned nOldest = Oldest (rPane);

	// back from the newest line until the rows fill the pane and the rows
	// paged back
	unsigned nNeed = rPane.H + rPane.Back;
	unsigned nRows = 0, nFirst = m_nHistoryIn;
	while (nFirst > nOldest && nRows < nNeed)
	{
		const TLine &rLine = m_History[(nFirst - 1) % HistoryLines];
		if (Takes (rPane, nPane, rLine))
		{
			nRows += CountRows (rPane, rLine);
		}
		nFirst--;
	}
	unsigned nSkip = nRows > nNeed ? nRows - nNeed : 0;	// of the first line's
	unsigned nShown = nRows - nSkip > rPane.Back ? nRows - nSkip - rPane.Back : 0;
	unsigned y = rPane.H - (nShown < rPane.H ? nShown : rPane.H);	// the first row's

	for (unsigned i = 0; i < y; i++)			// above: empty
	{
		for (unsigned x = 0; x < rPane.W; x++)
		{
			SetCell (rPane.Y + i, rPane.X + x, ' ', rPane.Attr);
		}
	}
	unsigned nRow = 0;					// rows made
	for (unsigned n = nFirst; n < m_nHistoryIn && y < rPane.H; n++)
	{
		const TLine &rLine = m_History[n % HistoryLines];
		if (!Takes (rPane, nPane, rLine))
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

// A log pane's pending rows in: one move of its cells and pixels by all of
// them, or (a flood, or a full pane's worth) every row written again. The
// pixels move by DMA (bDMA: a job for this frame's chain, true returned;
// the new rows are drawn by the next frame), or by the CPU (a panic, the
// tests): a move of the whole screen by the CPU is 8 MB of RAM traffic in a
// few ms, which makes the audio late (notes/hdmi.md §9.6)
boolean CScreenConsole::ApplyScroll (unsigned nPane, boolean bDMA)
{
	TPane &rPane = m_Pane[nPane];
	unsigned n = rPane.PendingCount;
	if (n == 0)
	{
		return FALSE;
	}
	boolean bQueued = FALSE;

	unsigned nKeep = rPane.Flood || n >= rPane.H ? 0 : rPane.H - n;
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
			rJob.nStride = Width * sizeof (u16) - nBytes;
			bQueued = TRUE;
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
		m_bNeedCopy = TRUE;
		m_Stats.scrolls++;
	}
	else
	{
		m_Stats.redraws++;
	}

	// the new rows at the bottom (or all of them), each drawn whole
	unsigned nNew = rPane.H - nKeep;		// n, or the pane's height
	unsigned nFirst = n - (nNew < n ? nNew : n);
	for (unsigned i = 0; i < nNew; i++)
	{
		unsigned y = rPane.Y + nKeep + i;
		unsigned nIndex = nFirst + i;
		if (nIndex < n)
		{
			memcpy (&m_Cells[y][rPane.X],
				&m_Pending[rPane.Y + (rPane.PendingFirst + nIndex) % rPane.H][rPane.X],
				rPane.W * sizeof (TCell));
		}
		else
		{
			for (unsigned x = 0; x < rPane.W; x++)
			{
				m_Cells[y][rPane.X + x].Char = ' ';
				m_Cells[y][rPane.X + x].Attr = rPane.Attr;
			}
		}
		MarkDirty (y, rPane.X, rPane.X + rPane.W - 1);
	}

	rPane.PendingFirst = 0;
	rPane.PendingCount = 0;
	rPane.Flood = FALSE;
	return bQueued;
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
		u16 nFore = m_Palette[Cell.Attr & 0xFF];
		u16 nBack = m_Palette[Cell.Attr >> 8];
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

// One pixel move (a 2D DMA copy inside the off-screen pixels: the source
// and the destination skip the same bytes after each block)
void CScreenConsole::StartJob (const TJob &rJob)
{
	m_pDMA->SetCompletionRoutine (CopyDone, this);
	m_pDMA->SetupMemCopy2D (rJob.pTo, rJob.pFrom, rJob.nBytes, rJob.nCount,
				rJob.nStride, DMABurst, rJob.nStride);
	m_pDMA->Start ();
}

void CScreenConsole::StartCopy (void)
{
	if (!m_bNeedCopy)
	{
		return;
	}
	if (m_bFrozen)
	{
		if ((int) (CTimer::GetClockTicks () - m_nFreezeEnd) < 0)
		{
			return;			// (m_bNeedCopy kept: it goes at the end)
		}
		m_bFrozen = FALSE;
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
	m_nJobs = 0;
	m_bCopyBusy = TRUE;
	m_nCopyStart = CTimer::GetClockTicks ();
	m_pDMA->SetCompletionRoutine (CopyDone, this);
	// a block a pixel row, always: one 4 MB block (SetupMemCopy) makes the
	// audio late where this does not (notes/hdmi.md §9.6)
	m_pDMA->SetupMemCopy2D (pScreen, m_pPixels, Width * sizeof (u16), Height,
				nPitch - Width * sizeof (u16), DMABurst);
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

// The DMA's completion (IRQ): the frame's next pixel move, or the end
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
	else
	{
		m_nJobs = 0;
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
				ApplyScroll (i, TRUE);
			}
		}
		if (m_nJobs > 0)		// the DMA moves the pixels: the next frame draws
		{
			// from RAM: what the CPU drew goes there first
			if (m_nChangedY1 <= m_nChangedY2)
			{
				CleanAndInvalidateDataCacheRange ((uintptr) (m_pPixels + m_nChangedY1 * Width),
								  (m_nChangedY2 - m_nChangedY1 + 1) * Width * sizeof (u16));
				m_nChangedY1 = Height;
				m_nChangedY2 = 0;
			}
			m_bScrolled = TRUE;
			m_bCopyBusy = TRUE;
			m_nCopyStart = CTimer::GetClockTicks ();
			m_nJobNext = 1;
			StartJob (m_Jobs[0]);
		}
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

// Everything waiting applied and drawn at once, the pixels moved by the CPU
// (a panic, the tests)
void CScreenConsole::Settle (void)
{
	WaitDMA (100000);
	DrainLog ();
	for (unsigned i = 1; i <= m_nPanes; i++)
	{
		if (m_Pane[i].Kind == KindLog)
		{
			if (m_Pane[i].Redraw)
			{
				RedrawPane (i);
			}
			else
			{
				ApplyScroll (i, FALSE);
			}
		}
	}
	DrawDirty (0, TRUE);
}

// In a panic: the last lines, everything drawn, copied by the CPU (the
// other cores are stopped; a crash must show)
void CScreenConsole::Panic (void)
{
	if (!m_bRunning || m_bInPanic)
	{
		return;
	}
	m_bInPanic = TRUE;
	Settle ();
	u8 *pScreen = (u8 *) (uintptr) m_pFrameBuffer->GetBuffer ();
	unsigned nPitch = m_pFrameBuffer->GetPitch ();
	for (unsigned y = 0; y < Height; y++)
	{
		memcpy (pScreen + y * nPitch, m_pPixels + y * Width, Width * sizeof (u16));
	}
	m_bInPanic = FALSE;
}

// Every pane, the background and the history emptied (tests)
void CScreenConsole::Clear (void)
{
	m_LogLock.Acquire ();
	m_nLogOut = m_nLogIn;
	m_LogLock.Release ();
	m_nHistoryFloor = m_nHistoryIn;
	ClearCells (0, NormalAttr);
	for (unsigned i = 1; i <= m_nPanes; i++)
	{
		ClearPane (i, m_Pane[i].Attr);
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
			nHash = (nHash ^ (m_Cells[y][x].Attr & 0xFF)) * 16777619u;
			nHash = (nHash ^ m_Cells[y][x].Attr >> 8) * 16777619u;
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
			u16 nFore = m_Palette[Cell.Attr & 0xFF];
			u16 nBack = m_Palette[Cell.Attr >> 8];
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
