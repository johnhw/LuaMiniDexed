// panel.h: the simulated Pi's hardware in the host kernel (panel.cpp): what host.cpp calls
#ifndef _panel_h
#define _panel_h

#include <circle/types.h>

// From HOST_PANEL and the rest (panel.cpp's top). False: no panel, as in the tests
bool PanelStart (void);

// The bytes read from the console, nCount of them: those that are the panel's are taken out.
// Returns how many are left for the console
int PanelFilter (char *pBuffer, int nCount);

// Each millisecond of the clock: the keys' pin changes and notes that are due, the display drawn
void PanelTick (u64 nNowUs);

// The run ends (HostExit, and at exit)
void PanelEnd (void);

// The null sound device's words (two to a frame, 24 bits in 32), at nRate frames a second: HOST_WAV's
void HostSound (const u32 *pWords, unsigned nWords, unsigned nRate);

#endif
