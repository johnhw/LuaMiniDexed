// Circle's, for tests/host/xhci
#pragma once
#include <stdio.h>
#include <stdarg.h>
enum TLogSeverity { LogPanic, LogError, LogWarning, LogNotice, LogDebug };
extern bool g_bLog;
class CLogger
{
public:
	static CLogger *Get () { static CLogger L; return &L; }
	void Write (const char *pFrom, TLogSeverity, const char *pMessage, ...)
	{
		if (!g_bLog) return;
		va_list Args; va_start (Args, pMessage);
		printf ("  %s: ", pFrom); vprintf (pMessage, Args); printf ("\n");
		va_end (Args);
	}
};
