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
// Blanked (Blank), the frames draw every cell black and send that out
// once; then they only take the log's lines into the history until it is
// shown again, when every cell is drawn again and sent out once all are.
// A frame that comes while the DMA still runs waits for the next. The CPU
// never copies to the framebuffer (it competes with the audio for memory:
// notes/hdmi.md), but in a panic.
//
// Without Start (screen.enabled false, or no framebuffer) nothing of this
// runs: Update () is one test, the log is not taken, and the Lua calls do
// nothing.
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
#ifndef _screenconsole_h
#define _screenconsole_h

#include "consolefont.h"
#include "screeninfo.h"
#include <circle/device.h>
#include <circle/logger.h>
#include <circle/spinlock.h>
#include <circle/types.h>

class CBcmFrameBuffer;
class CDMAChannel;

class CScreenConsole : public CDevice
{
public:
	static const unsigned Width = 1920;		// pixels (notes/hdmi.md)
	static const unsigned Height = 1080;
	static const unsigned CellWidth = ConsoleFontWidth;
	static const unsigned CellHeight = ConsoleFontHeight;
	// (a row of pixels is whole cache lines: the DMA's copies clean and
	// invalidate rows, which then share no line with another's: G5)
	static_assert (Width * sizeof (u16) % 64 == 0, "a pixel row is not whole cache lines");
	static_assert (Width % CellWidth == 0, "whole cells across the width");
	static const unsigned Columns = Width / CellWidth;
	static const unsigned Rows = Height / CellHeight;
	static const unsigned MaxPanes = 16;		// pane 1 to 16; 0 is the background
	// Until Lua lays the screen out (at boot, and after Reset): one log
	// pane within these margins, in cells (a TV may not show the
	// picture's edges); and until it sets the rate (at boot; Reset keeps
	// it), this rate. Lua's own come from the settings (screen.margin_x,
	// _y, screen.fps, screen.budget_us). SetRate clamps to the limits.
	static const unsigned DefaultMarginX = 4;
	static const unsigned DefaultMarginY = 2;
	static const unsigned DefaultSourceWidth = 12;	// a log pane's source column
	static const unsigned DefaultFPS = 30;
	static const unsigned DefaultBudgetMicros = 4000;
	static const unsigned MinFPS = 1, MaxFPS = 60;
	static const unsigned MinBudgetMicros = 200, MaxBudgetMicros = 30000;

	static const unsigned MaxText = 224;		// a line's cells, and its '\0'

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
	bool Start (void);
	// The screen not used (screen.enabled false): the log is let go
	void Stop (void);
	bool IsRunning (void) const	{ return m_bRunning; }

	// fps MinFPS to MaxFPS, the budget MinBudgetMicros to MaxBudgetMicros
	// (clamped)
	void SetRate (unsigned nFPS, unsigned nBudgetMicros);

	// From the main loop on core 0, every pass (nothing if not started)
	void Update (void);

	// In a panic: everything drawn at once and copied by the CPU
	void Panic (void);

	// Everything waiting drawn and sent out now, past the frame's budget,
	// before the main loop stops for a while (the boot's USB start), so
	// the screen is not left half drawn meanwhile; nothing while blanked
	// or a freeze is drawn or held (they go out whole as they are)
	void Flush (void);

	// Raw text (stdio): its lines go to the log as notices
	int Write (const void *pBuffer, size_t nCount) override;

	// Lua (md_screen_*, md_pane_*: luaapi.h), core 0; Lua reaches the
	// console only once it has started (CLuaAPI::SetScreenConsole), and
	// nothing stops it after
	int SetLayout (const md_pane_spec *pSpecs, unsigned nCount);
	void Put (unsigned nPane, unsigned nCol, unsigned nRow, const char *pChars,
		  unsigned nLength, const u16 *pAttrs, unsigned nAttr, const u16 *pCodes = 0);
	unsigned ReadCells (unsigned nPane, unsigned nCol, unsigned nRow, char *pChars,
			    u16 *pAttrs, unsigned nLength, u16 *pCodes = 0) const;
	// A line into log pane nPane; with nKey (not 0) the same as its last
	// line's, it takes that line's place (a value changing: in place, not
	// a line each), if no other line came to the pane between
	bool Print (unsigned nPane, const char *pText, unsigned nAttr, u32 nKey = 0);
	void ClearPane (unsigned nPane, unsigned nAttr);
	int ScrollBack (unsigned nPane, int nRows);
	void SetPalette (unsigned nIndex, u32 nRGB);	// (OwnColour: as at the start)
	static const u32 OwnColour = 0xFFFFFFFF;
	// The log panes' colours (md_screen_log_colours): LogColours of them,
	// in TLogColour's order; nCount given, the rest kept
	void SetLogColours (const u16 *pAttrs, unsigned nCount);
	// Text (UTF-8, nBytes) as cells: each character code page 437 has its
	// byte, any other (or a broken sequence) chMissing, a control character
	// a space. How many there are, nSize at most
	static unsigned Cells (char *pTo, unsigned nSize, const char *pFrom, unsigned nBytes,
			       char chMissing);
	// The screen as it is now, or (pChars and pAttrs, not 0) these cells,
	// Rows * Columns of them, held for nMillis (at most MaxFreezeMillis;
	// 0: let go now), once the frames have drawn it (within their budget;
	// not drawn within MaxFreezeDrawMicros: let go) and sent it out: the
	// cells, the log and layouts change as ever behind it, and show when
	// it ends (a splash)
	// (While blanked: no freeze; while being shown again, one may start.)
	void Freeze (unsigned nMillis, const char *pChars, const u16 *pAttrs, const u16 *pCodes = 0);
	// The screen black (bBlank; burn-in on a stage TV or an OLED panel):
	// the frames draw it black (within their budget), send that out, and
	// then draw and send nothing; the cells, the log and layouts change as
	// ever behind it. Shown again (!bBlank): the log panes written again
	// from the history, every cell drawn, and sent out once all are
	void Blank (bool bBlank);
	// At boot only (until the kernel has run the boot's splash:
	// SetBooting (false); false if not): the screen held white for
	// nWhiteMillis (a monitor may take seconds to show a new signal), the cells
	// faded in from white over nFadeMillis (each colour white + (it -
	// white) * t^ease, ease nEaseMilli / 1000, 0.1 to MaxEase), then held
	// for nHoldMillis; returns when done, before the sound starts. Every
	// frame is drawn and copied out in full, as fast as it can be
	bool FadeIn (unsigned nFadeMillis, unsigned nHoldMillis, unsigned nEaseMilli,
		     unsigned nWhiteMillis = 0);
	// As at the start: one log pane, the palette's and the log's colours,
	// the log let in (a full reset, before Lua starts again)
	void Reset (void);
	void GetStats (md_screen_info *pInfo, bool bReset);
	u32 Hash (void) const;

	// Tests: bHold stops the log's lines reaching the panes (only
	// InjectLine's do); Clear empties every pane, the background and the
	// history; PixelHash draws every cell, then hashes the pixels; Verify
	// counts the cells whose pixels are wrong; SetBooting lets FadeIn run
	// again (as at boot)
	void Hold (bool bHold);
	void InjectLine (unsigned nSeverity, const char *pTime, const char *pSource,
			 const char *pText);
	void Clear (void);
	u32 PixelHash (void);
	unsigned Verify (bool bScreen);
	void SetBooting (bool bBooting)	{ m_bBooting = bBooting; }

private:
	static const unsigned LogLines = 64;		// lines kept between frames
	static const unsigned HistoryLines = 512;	// the log panes' scrollback, together
	static const unsigned MaxFreezeMillis = 10000;
	static const unsigned MaxFreezeDrawMicros = 2000000;	// drawn by then, or let go
	// a copy (or chain) not done this long after it started (it takes a
	// few ms): its IRQ lost, the channel cancelled
	static const unsigned CopyTimeoutMicros = 200000;
	static const unsigned MaxFadeMillis = 10000;
	// a log pane's wrapped rows start under the text only if this much
	// is left for it (else at the left)
	static const unsigned MinWrapText = 24;
	static constexpr float MaxEase = 8.0f;
	// The cells a frame draws at most: the CPU's writes to RAM in a burst
	// (360 bytes a cell), which the audio cores feel (notes/hdmi.md);
	// 12 rows (830 KB): a whole screen takes 5 frames
	static const unsigned MaxCellsPerFrame = Columns * 12;
	static const unsigned MaxTime = 12, MaxSource = 24;
	static const unsigned PaneSources = sizeof (md_pane_spec::source);
	enum { KindNone, KindText, KindLog };
	// The log's colours (m_LogColours): by severity (Circle's TLogSeverity,
	// LogPanic to LogDebug), then the time and source's
	enum TLogColour { LogColourPrefix = LogDebug + 1, LogColours };
	struct TLine
	{
		u8 Severity;
		u8 Pane;			// 0: a log line; else printed to that pane
		u16 Attr;			// a printed line's
		u16 Place;			// a printed line's: its pane's TPane::Place then
		u32 Key;			// a printed line's (Print): 0, or as its pane's last
		unsigned Number;		// in the history: lines ever added before it
		char Time[MaxTime];
		char Source[MaxSource];
		char Text[MaxText];
	};
	struct TCell
	{
		u16 Char;			// CP437 byte, or a fine tile over the same cell
		u16 Attr;
	};
	static_assert (sizeof (TCell) == 4, "the cell code reuses the padding of the CP437 byte");
	struct TKept				// a log pane's state, kept for its place
	{
		unsigned Since;			// the history before this is cleared
		unsigned Back;			// rows paged back (0: following)
		// the last line it took (a history number) and its key (0:
		// none, or none since: a line in its place, Print)
		unsigned LastLine;
		u32 LastKey;
	};
	struct TPane
	{
		u8 Kind;
		u16 Attr;			// its normal attribute
		u8 Level;			// log: the log's lines up to this severity
		bool Wrap;			// log: long lines wrap (else are cut)
		u8 SourceWidth;			// log: the source's column (0: as long as it is)
		char Source[PaneSources];	// log: the sources taken ("a,b"; "": all)
		unsigned X, Y, W, H;		// its cells
		// log: the rows waiting to scroll in (at most H: the oldest go),
		// a ring in its own cells of m_Pending
		unsigned PendingFirst, PendingCount;
		bool Redraw;			// written again from the history
		u16 Place;			// log: its place's Id (TPlace)
		TKept Kept;			// log
	};
	struct TPlace				// where a log pane is, or was
	{
		u64 Key;			// its rectangle (0: none)
		u16 Id;				// a new one for each new place
		unsigned nLayout;		// the last layout that had it (m_nLayouts)
		TKept Kept;
	};
	struct TJob				// a 2D pixel copy: nCount blocks of nBytes,
	{					// each stride skipped after each block
		void *pTo;
		const void *pFrom;
		unsigned nBytes, nCount, nToStride, nFromStride;
	};
	enum TFreeze { FreezeNone, FreezeDrawing, FreezeHeld };
	// Blank: drawing the cells black, the black sent out, drawing the
	// cells again (sent out once all are drawn)
	enum TBlank { BlankNone, BlankDrawing, BlankOut, BlankWaking };
	bool IsBlank (void) const { return m_Blank == BlankDrawing || m_Blank == BlankOut; }

	static void LineHandler (TLogSeverity Severity, const char *pSource,
				 const char *pMessage, const char *pTime, void *pParam);
	void PushLine (unsigned nSeverity, unsigned nPane, unsigned nAttr, const char *pTime,
		       const char *pSource, const char *pText, u32 nKey = 0);
	bool Replaces (const TLine &rLine);
	void DrainLog (void);
	bool Takes (const TPane &rPane, const TLine &rLine) const;
	TPlace &GetPlace (const md_pane_spec &rSpec);
	template <typename TEmit> void WrapLine (const TPane &rPane, const TLine &rLine,
						 TEmit Emit) const;
	unsigned CountRows (const TPane &rPane, const TLine &rLine) const;
	bool IsKept (const TPane &rPane, const TLine &rLine) const;
	TLine &AddHistory (const TLine &rLine);
	void AddRow (TPane &rPane, const TCell *pRow);
	void RedrawPane (unsigned nPane);
	void RedrawLogPanes (void);
	void ApplyPanes (bool bDMA);
	void ApplyScroll (unsigned nPane, bool bDMA);
	void GetRect (unsigned nPane, unsigned &rX, unsigned &rY, unsigned &rW, unsigned &rH) const;
	void SetCell (unsigned nRow, unsigned nCol, u16 nChar, u16 nAttr);
	void ClearCells (unsigned nPane, u16 nAttr);
	void DefaultLayout (void);
	void ResetColours (void);
	bool DrawDirty (unsigned nStart, bool bNoBudget);
	void DrawRow (unsigned nRow, unsigned nX1, unsigned nX2);
	void MarkDirty (unsigned nRow, unsigned nX1, unsigned nX2);
	void MarkAllDirty (void);
	void ChangedPixels (unsigned nY1, unsigned nY2);
	void CleanChanged (void);
	bool FrameDue (unsigned nNow);
	bool StartScrolls (void);
	bool HasWork (void) const;
	static const unsigned MaxFlushFrames = 40, FlushGapUs = 2000;	// (Flush)
	void DrawFrame (void);
	void StartJob (const TJob &rJob);
	void StartChain (unsigned nJobs);
	void StartCopy (void);
	void WaitDMA (void);
	void Settle (void);
	void CancelFreeze (void);
	void LostCopy (void);
	static void CopyDone (unsigned nChannel, unsigned nBuffer, boolean bStatus, void *pParam);

private:
	// Who touches what: everything is core 0's (the main loop, and the
	// Lua calls from it), but for the log ring (any core, any level:
	// m_LogLock), the raw line (Write: newlib's stdio through CConsole,
	// whichever core prints; no code in src/ does, so core 0 in practice)
	// and the DMA's chain (its completion IRQ, on core 0: the volatile
	// members below, which core 0 leaves alone while m_bCopyBusy)
	CLogger *m_pLogger;
	CBcmFrameBuffer *m_pFrameBuffer;
	CDMAChannel *m_pDMA;
	u16 *m_pPixels;				// Width x Height, cached memory (64-byte aligned)
	u8 *m_pPixelMemory;			// (what was allocated)
	u16 m_Palette[Colours];		// RGB565
	u32 m_PaletteRGB[Colours];	// the same, 0xRRGGBB (FadeIn blends these)
	u16 m_LogColours[LogColours];	// TLogColour's: fg | bg << 8 (a panic's), else fg
	bool m_bRunning;
	bool m_bBooting;			// FadeIn may run: from Start to the boot's splash

	// SHARED: any core writes the log ring (PushLine), core 0 reads it (DrainLog); guard: lock m_LogLock
	CSpinLock m_LogLock;
	TLine m_Log[LogLines];
	unsigned m_nLogIn, m_nLogOut;		// m_nLogIn - m_nLogOut lines waiting

	// SHARED: core 0 sets them, any core that logs reads them; guard: atomic
	volatile bool m_bTakeLines;		// from AttachLogger until Stop
	volatile bool m_bHold;

	bool m_bInPanic;			// (a panic in the panic's drawing)
	char m_RawLine[MaxText];		// Write: the line so far
	unsigned m_nRawLength;

	// Freeze: m_FreezeCells (the cells then) drawn, while FreezeDrawing
	// (let go if not done by m_nFreezeDeadline), then sent out and no
	// copies out for m_nFreezeMillis, while FreezeHeld (until
	// m_nFreezeDeadline)
	TFreeze m_Freeze;
	unsigned m_nFreezeMillis;
	unsigned m_nFreezeDeadline;		// clock ticks

	TBlank m_Blank;				// (Blank: no scrolls, no freeze)

	// the recent lines, for redrawing and paging back: m_History's places in
	// the order the lines came, the oldest first, and the pane each was
	// printed to (0: the log). When it is full, the one with the most lines
	// loses its oldest: a pane printed to for every note leaves the others'
	TLine m_History[HistoryLines];
	u16 m_Order[HistoryLines];
	u8 m_OrderPane[HistoryLines];
	unsigned m_nHistory;			// lines there
	unsigned m_nPrinted[MaxPanes + 1];	// of them, those of each pane (0: the log)
	unsigned m_nHistoryIn;			// lines ever added
	// the log panes' places, kept while other layouts are shown: a line
	// printed to a pane is shown by the log pane in the same rectangle,
	// whatever its number, and by no other. The one unused the longest goes
	static const unsigned MaxPlaces = 2 * MaxPanes;
	TPlace m_Places[MaxPlaces];
	u16 m_nPlaces;				// Ids given
	unsigned m_nLayouts;

	// the cells, the pane each belongs to, and the changed column range of
	// each row (x1 > x2: none)
	TCell m_Cells[Rows][Columns];
	TCell m_FreezeCells[Rows][Columns];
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
	unsigned m_nChangedY1, m_nChangedY2;	// pixel rows drawn by the CPU, not yet cleaned
	bool m_bNeedCopy;			// pixels changed since the last copy out
	bool m_bScrolled;			// the DMA moved pixels this frame

	// the DMA: the copy out, or this frame's pixel moves, one after another (the next is started in the interrupt
	// that the last one ends in)
	// SHARED: core 0 sets them up while m_bCopyBusy is false, then the DMA's interrupt has them, till it clears it; guard: flag m_bCopyBusy + irq off
	TJob m_Jobs[MaxPanes];
	volatile unsigned m_nJobs, m_nJobNext;
	volatile bool m_bCopyBusy;
	volatile unsigned m_nCopyStart;

	md_screen_info m_Stats;			// (lines_dropped: PushLine's, under m_LogLock;
					// copy_worst_us: the IRQ's)
};

#endif
