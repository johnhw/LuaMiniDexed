// Circle's, for tests/host/xhci: a tick passes each time it is read
#pragma once
#define HZ 100
#define USB_TIMEOUT_NONE 0
#define MSEC2HZ(ms) ((ms) * HZ / 1000)
extern unsigned g_nTicks;
class CTimer { public: static CTimer *Get () { static CTimer T; return &T; } unsigned GetTicks () { return g_nTicks++; } };
