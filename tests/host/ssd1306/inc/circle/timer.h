#pragma once
extern unsigned long g_nDelayUs;
class CTimer { public: static void SimpleusDelay (unsigned n) { g_nDelayUs += n; } static void SimpleMsDelay (unsigned n) { g_nDelayUs += 1000ul * n; } };
