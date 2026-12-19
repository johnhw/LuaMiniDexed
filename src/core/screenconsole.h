//
// screenconsole.h
//
// The HDMI console (notes/hdmi.md): a text screen of cells, drawn at a fixed
// frame rate within a budget, and sent to the framebuffer by DMA.
//
// The log comes in from any core (CLogger's line handler: a ring of lines,
// spinlocked); only core 0 reads it, in Update (), from the main loop. Each
// frame (screen.fps a second, on fixed times):
//   1. the new lines are wrapped into the log pane's rows,
//   2. the pane is scrolled once by all of them (its cells and its pixels
//      moved; a flood, more rows than the pane has, is redrawn instead),
//   3. the changed cells are drawn into the off-screen pixels, until the
//      budget (screen.budget_us) is spent: the rest waits for the next frame,
//   4. if anything changed, one DMA copy sends the whole frame out; a frame
//      that comes while the last copy still runs waits for the next.
// The CPU never copies to the framebuffer (it competes with the audio for
// memory: notes/hdmi.md §9.5), but in a panic.
//
// Without Start (screen.enabled false, or no framebuffer) nothing of this
// runs: Update () is one test, and the log is not taken.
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

	// The palette's places (ANSI order) and the attribute byte: the
	// foreground in the low 4 bits, the background in the high 4
	enum { Black, Red, Green, Yellow, Blue, Magenta, Cyan, White,
	       Grey, BrightRed, BrightGreen, BrightYellow, BrightBlue,
	       BrightMagenta, BrightCyan, BrightWhite };
	static u8 Attr (unsigned nFore, unsigned nBack) { return (u8) (nBack << 4 | nFore); }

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

	// Raw text (stdio): its lines go to the log pane as notices
	int Write (const void *pBuffer, size_t nCount);

	// Lua (md_screen_*): the console's part of the stats (bReset: start
	// again), a hash of the cells
	void GetStats (md_screen_info *pInfo, boolean bReset);
	u32 Hash (void) const;
	u32 PixelHash (void);		// every cell drawn first (tests)

	// Tests: bHold stops the log's lines reaching the pane (only
	// InjectLine's do); Clear empties the screen; SetPane moves the log
	// pane (and clears); Verify counts the cells whose pixels are wrong
	void Hold (boolean bHold);
	void InjectLine (unsigned nSeverity, const char *pTime, const char *pSource,
			 const char *pText);
	void Clear (void);
	boolean SetPane (unsigned nX, unsigned nY, unsigned nW, unsigned nH);
	unsigned Verify (boolean bScreen);

private:
	static const unsigned LogLines = 64;		// lines kept between frames
	// The cells a frame draws at most: the CPU's writes to RAM in a burst
	// (360 bytes a cell), which the audio cores feel (notes/hdmi.md §9.6);
	// 12 rows (830 KB): a whole screen takes 5 frames
	static const unsigned MaxCellsPerFrame = Columns * 12;
	static const unsigned MaxTime = 12, MaxSource = 24, MaxText = 224;
	struct TLine
	{
		u8 Severity;
		char Time[MaxTime];
		char Source[MaxSource];
		char Text[MaxText];
	};
	struct TCell
	{
		u8 Char;
		u8 Attr;
	};

	static void LineHandler (TLogSeverity Severity, const char *pSource,
				 const char *pMessage, const char *pTime, void *pParam);
	void PushLine (unsigned nSeverity, const char *pTime, const char *pSource,
		       const char *pText);
	void DrainLog (void);
	void AddRow (const TCell *pRow);
	boolean ApplyScroll (boolean bDMA);
	boolean DrawDirty (unsigned nStart, boolean bNoBudget);
	void DrawRow (unsigned nRow, unsigned nX1, unsigned nX2);
	void MarkDirty (unsigned nRow, unsigned nX1, unsigned nX2);
	void ChangedPixels (unsigned nY1, unsigned nY2);
	void StartCopy (void);
	void WaitDMA (unsigned nMaxMicros);
	static void CopyDone (unsigned nChannel, unsigned nBuffer, boolean bStatus, void *pParam);

private:
	CLogger *m_pLogger;
	CBcmFrameBuffer *m_pFrameBuffer;
	CDMAChannel *m_pDMA;
	u16 *m_pPixels;				// Width x Height, cached memory (64-byte aligned)
	u8 *m_pPixelMemory;			// (what was allocated)
	u16 m_Palette[16];			// RGB565
	boolean m_bRunning;

	// the log ring (any core writes, core 0 reads)
	CSpinLock m_LogLock;
	TLine m_Log[LogLines];
	unsigned m_nLogIn, m_nLogOut;		// m_nLogIn - m_nLogOut lines waiting
	volatile boolean m_bHold;
	char m_RawLine[MaxText];		// Write: the line so far
	unsigned m_nRawLength;

	// the cells, and the changed column range of each row (x1 > x2: none)
	TCell m_Cells[Rows][Columns];
	u16 m_DirtyX1[Rows], m_DirtyX2[Rows];

	// the log pane: the whole screen for now (notes/hdmi.md stage 3: more)
	unsigned m_nPaneX, m_nPaneY, m_nPaneW, m_nPaneH;
	TCell m_Pending[Rows][Columns];		// rows waiting to scroll in (a ring)
	unsigned m_nPendingFirst, m_nPendingCount;
	boolean m_bPendingFlood;		// more came than the pane has rows

	// the frame clock
	unsigned m_nPeriod;			// us
	unsigned m_nBudget;			// us
	unsigned m_nNextFrame;			// clock ticks (us)
	unsigned m_nFrameStart;			// clock ticks: this frame's start (the budget's)
	unsigned m_nDrawFrom;			// the row the next frame's drawing starts at
	unsigned m_nChangedY1, m_nChangedY2;	// pixel rows changed since the last copy
	boolean m_bNeedCopy;
	boolean m_bScrolled;			// the DMA moved the pixels this frame
	volatile boolean m_bCopyBusy;		// the DMA runs: a scroll, or the copy out
	volatile unsigned m_nCopyStart;

	md_screen_info m_Stats;			// the console's fields
};

#endif
