//
// screenconsole.h
//
// The HDMI console (notes/hdmi.md): a text screen of cells in panes, drawn
// at a fixed frame rate within a budget, and sent to the framebuffer by DMA.
//
// Panes (md_screen_layout): up to MaxPanes rectangles of cells that do not
// overlap, each a text pane (written by Lua) or a log pane (the log's lines
// that its filter takes, and lines printed to it, scrolling). Pane 0 is the
// background: every cell no pane has. With no layout, one log pane fills
// the screen.
//
// The log comes in from any core (CLogger's line handler: a ring of lines,
// spinlocked); only core 0 reads it, in Update (), from the main loop. Each
// frame (screen.fps a second, on fixed times):
//   1. the new lines go into the history (for redraws and paging back) and
//      are wrapped into the rows of the log panes that take them,
//   2. each log pane is scrolled once by all of its new rows: its cells
//      moved, and its pixels by DMA (one move a pane, chained); a flood,
//      more rows than the pane has, is written again instead,
//   3. the frame after a scroll, the changed cells are drawn into the
//      off-screen pixels until the budget (screen.budget_us) is spent (the
//      rest waits for the next frame), and if anything changed, one DMA
//      copy sends the whole frame out.
// A frame that comes while the DMA still runs waits for the next. The CPU
// never copies to the framebuffer (it competes with the audio for memory:
// notes/hdmi.md §9.5), but in a panic.
//
// Without Start (screen.enabled false, or no framebuffer) nothing of this
// runs: Update () is one test, the log is not taken, and the Lua calls do
// nothing.
//
#ifndef _screenconsole_h
#define _screenconsole_h

#include <circle/device.h>
#include <circle/logger.h>
#include <circle/spinlock.h>
#include <circle/types.h>
#include "consolefont.h"
#include "luaapi.h"

class CBcmFrameBuffer;
class CDMAChannel;

class CScreenConsole : public CDevice
{
public:
	static const unsigned Width = 1920;		// pixels (notes/hdmi.md §3.1)
	static const unsigned Height = 1080;
	static const unsigned CellWidth = CONSOLE_FONT_WIDTH;
	static const unsigned CellHeight = CONSOLE_FONT_HEIGHT;
	static const unsigned Columns = Width / CellWidth;
	static const unsigned Rows = Height / CellHeight;
	static const unsigned MaxPanes = 16;		// pane 1 to 16; 0 is the background
	// The default layout's margins, in cells: a TV may not show the
	// picture's edges (overscan). Lua's default takes screen.margin_x, _y.
	static const unsigned DefaultMarginX = 4;
	static const unsigned DefaultMarginY = 2;

	// The palette (256 places: the first 16 the ANSI colours, in their
	// order, then xterm's) and a cell's attribute: the foreground's place in
	// the low byte, the background's in the high
	static const unsigned Colours = 256;
	enum { Black, Red, Green, Yellow, Blue, Magenta, Cyan, White,
	       Grey, BrightRed, BrightGreen, BrightYellow, BrightBlue,
	       BrightMagenta, BrightCyan, BrightWhite };
	static u16 Attr (unsigned nFore, unsigned nBack) { return (u16) (nBack << 8 | nFore); }

	CScreenConsole (void);
	~CScreenConsole (void);

	// From boot: the log's lines are kept (the last LogLines) until Start
	// or Stop. Call once, after the logger has started.
	void AttachLogger (CLogger *pLogger);

	// Makes the framebuffer (1920x1080, 16 bits) and starts the frames.
	// False if there is no screen.
	boolean Start (unsigned nFPS, unsigned nBudgetMicros);
	// The screen not used (screen.enabled false): the log is let go
	void Stop (void);
	boolean IsRunning (void) const	{ return m_bRunning; }

	// fps 1 to 60, the budget 200 us to 30 ms (clamped)
	void SetRate (unsigned nFPS, unsigned nBudgetMicros);

	// From the main loop on core 0, every pass
	void Update (void);

	// In a panic: everything drawn at once and copied by the CPU
	void Panic (void);

	// Raw text (stdio): its lines go to the log as notices
	int Write (const void *pBuffer, size_t nCount);

	// Lua (md_screen_*, md_pane_*: luaapi.h), core 0
	int SetLayout (const md_pane_spec *pSpecs, unsigned nCount);
	void Put (unsigned nPane, unsigned nCol, unsigned nRow, const char *pChars,
		  unsigned nLength, const u16 *pAttrs, unsigned nAttr);
	unsigned Read (unsigned nPane, unsigned nCol, unsigned nRow, char *pChars,
		       u16 *pAttrs, unsigned nLength) const;
	boolean Print (unsigned nPane, const char *pText, unsigned nAttr);
	void ClearPane (unsigned nPane, unsigned nAttr);
	int ScrollBack (unsigned nPane, int nRows);
	void SetPalette (unsigned nIndex, u32 nRGB);
	// The screen as it is now drawn and shown at once, then held for
	// nMillis (at most MaxFreezeMillis; 0: let go now): the cells, the log
	// and layouts change as ever behind it, and show when it ends (a
	// splash at boot)
	void Freeze (unsigned nMillis);
	// At boot, before the sound starts: the cells faded in from white
	// over nFadeMillis (each colour white + (it - white) * t^ease, ease
	// nEaseMilli / 1000), then held for nHoldMillis; returns when done.
	// Every frame is drawn and copied out in full, as fast as it can be
	void FadeIn (unsigned nFadeMillis, unsigned nHoldMillis, unsigned nEaseMilli);
	// As at the start: one log pane, the colours, the log let in (a full
	// reset, before Lua starts again)
	void Reset (void);
	void GetStats (md_screen_info *pInfo, boolean bReset);
	u32 Hash (void) const;

	// Tests: bHold stops the log's lines reaching the panes (only
	// InjectLine's do); Clear empties every pane, the background and the
	// history; PixelHash draws every cell, then hashes the pixels; Verify
	// counts the cells whose pixels are wrong
	void Hold (boolean bHold);
	void InjectLine (unsigned nSeverity, const char *pTime, const char *pSource,
			 const char *pText);
	void Clear (void);
	u32 PixelHash (void);
	unsigned Verify (boolean bScreen);

private:
	static const unsigned LogLines = 64;		// lines kept between frames
	static const unsigned HistoryLines = 256;	// the log panes' scrollback
	static const unsigned MaxFreezeMillis = 10000;
	static const unsigned MaxFadeMillis = 10000;
	// The cells a frame draws at most: the CPU's writes to RAM in a burst
	// (360 bytes a cell), which the audio cores feel (notes/hdmi.md §9.6);
	// 12 rows (830 KB): a whole screen takes 5 frames
	static const unsigned MaxCellsPerFrame = Columns * 12;
	static const unsigned MaxTime = 12, MaxSource = 24, MaxText = 224;
	enum { KindNone, KindText, KindLog };
	struct TLine
	{
		u8 Severity;
		u8 Pane;			// 0: a log line; else printed to that pane
		u16 Attr;			// a printed line's
		char Time[MaxTime];
		char Source[MaxSource];
		char Text[MaxText];
	};
	struct TCell
	{
		u8 Char;
		u16 Attr;
	};
	struct TPane
	{
		u8 Kind;
		u16 Attr;			// its normal attribute
		u8 Level;			// log: the log's lines up to this severity
		boolean Wrap;			// log: long lines wrap (else are cut)
		char Source[MaxSource];		// log: the sources taken ("a,b"; "": all)
		unsigned X, Y, W, H;		// its cells
		// log: the rows waiting to scroll in, a ring in its own cells of
		// m_Pending; a flood: more came than it has rows
		unsigned PendingFirst, PendingCount;
		boolean Flood;
		unsigned Back;			// rows paged back (0: following)
		boolean Redraw;			// written again from the history
		unsigned Since;			// the history before this is cleared
	};
	struct TJob				// a pixel move
	{
		void *pTo;
		const void *pFrom;
		unsigned nBytes, nCount, nStride;
	};

	static void LineHandler (TLogSeverity Severity, const char *pSource,
				 const char *pMessage, const char *pTime, void *pParam);
	void PushLine (unsigned nSeverity, unsigned nPane, unsigned nAttr, const char *pTime,
		       const char *pSource, const char *pText);
	void DrainLog (void);
	boolean Takes (const TPane &rPane, unsigned nPane, const TLine &rLine) const;
	template <typename TEmit> void WrapLine (const TPane &rPane, const TLine &rLine,
						 TEmit Emit) const;
	unsigned CountRows (const TPane &rPane, const TLine &rLine) const;
	unsigned Oldest (const TPane &rPane) const;
	void AddRow (TPane &rPane, const TCell *pRow);
	void RedrawPane (unsigned nPane);
	boolean ApplyScroll (unsigned nPane, boolean bDMA);
	void SetCell (unsigned nRow, unsigned nCol, u8 nChar, u16 nAttr);
	void ClearCells (unsigned nPane, u16 nAttr);
	void DefaultLayout (void);
	boolean DrawDirty (unsigned nStart, boolean bNoBudget);
	void DrawRow (unsigned nRow, unsigned nX1, unsigned nX2);
	void MarkDirty (unsigned nRow, unsigned nX1, unsigned nX2);
	void MarkAllDirty (void);
	void ChangedPixels (unsigned nY1, unsigned nY2);
	void StartJob (const TJob &rJob);
	void StartCopy (void);
	void WaitDMA (unsigned nMaxMicros);
	void Settle (void);
	static void CopyDone (unsigned nChannel, unsigned nBuffer, boolean bStatus, void *pParam);

private:
	CLogger *m_pLogger;
	CBcmFrameBuffer *m_pFrameBuffer;
	CDMAChannel *m_pDMA;
	u16 *m_pPixels;				// Width x Height, cached memory (64-byte aligned)
	u8 *m_pPixelMemory;			// (what was allocated)
	u16 m_Palette[Colours];		// RGB565
	u32 m_PaletteRGB[Colours];	// the same, 0xRRGGBB (FadeIn blends these)
	boolean m_bRunning;

	// the log ring (any core writes, core 0 reads)
	CSpinLock m_LogLock;
	TLine m_Log[LogLines];
	unsigned m_nLogIn, m_nLogOut;		// m_nLogIn - m_nLogOut lines waiting
	volatile boolean m_bHold;
	boolean m_bInPanic;			// (a panic in the panic's drawing)
	boolean m_bFrozen;			// Freeze: no copies out until m_nFreezeEnd
	unsigned m_nFreezeEnd;
	char m_RawLine[MaxText];		// Write: the line so far
	unsigned m_nRawLength;

	// the recent lines, for redrawing and paging back (core 0)
	TLine m_History[HistoryLines];
	unsigned m_nHistoryIn;			// lines ever added
	unsigned m_nHistoryFloor;		// the lines before it are forgotten (Clear)

	// the cells, the pane each belongs to, and the changed column range of
	// each row (x1 > x2: none)
	TCell m_Cells[Rows][Columns];
	u8 m_Owner[Rows][Columns];
	u16 m_DirtyX1[Rows], m_DirtyX2[Rows];

	// the panes (m_Pane[0] unused: the background)
	TPane m_Pane[MaxPanes + 1];
	unsigned m_nPanes;
	TCell m_Pending[Rows][Columns];		// the log panes' rows waiting

	// the frame clock
	unsigned m_nPeriod;			// us
	unsigned m_nBudget;			// us
	unsigned m_nNextFrame;			// clock ticks (us)
	unsigned m_nFrameStart;			// clock ticks: this frame's start (the budget's)
	unsigned m_nDrawFrom;			// the row the next frame's drawing starts at
	unsigned m_nChangedY1, m_nChangedY2;	// pixel rows changed since the last copy
	boolean m_bNeedCopy;			// pixels changed since the last copy out
	boolean m_bScrolled;			// the DMA moved pixels this frame

	// the DMA: the copy out, or this frame's pixel moves, one after
	// another (the next started from the last one's completion)
	TJob m_Jobs[MaxPanes];
	volatile unsigned m_nJobs, m_nJobNext;
	volatile boolean m_bCopyBusy;
	volatile unsigned m_nCopyStart;

	md_screen_info m_Stats;			// the console's fields
};

#endif
