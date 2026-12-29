// host.h: what host.cpp and its parts share: the clock (host.cpp), the panel (panel.cpp), the network (net.cpp)
#ifndef _host_h
#define _host_h

#include <circle/types.h>

// The clock, read without moving it (as a read by the code does: 1 us), and moved
u64 HostNow (void);
void HostAdvance (unsigned nUs);

// From HOST_NET (net.cpp's top). False: no network, as in the tests
bool NetStart (void);

// From HOST_PANEL and the rest (panel.cpp's top). False: no panel, as in the tests
bool PanelStart (void);

// The bytes read from the console, nCount of them: those that are the panel's are taken out.
// Returns how many are left for the console
int PanelFilter (char *pBuffer, int nCount);

// Each millisecond of the clock: the keys' pin changes and notes that are due, the display drawn
void PanelTick (u64 nNowUs);

// The game pad (usbpad.cpp), with the panel only: each millisecond; whether one was plugged in or pulled since the
// last call (from the main loop, before CMiniDexed::Process); its console command, in a new Lua state
void PadTick (u64 nNowUs);
bool PadPlugged (void);
void PadCommandAdd (class CLuaEngine *pLua);

// The run ends (HostExit, and at exit)
void PanelEnd (void);

// The null sound device's words (two to a frame, 24 bits in 32), at nRate frames a second: HOST_WAV's
void HostSound (const u32 *pWords, unsigned nWords, unsigned nRate);

#endif
