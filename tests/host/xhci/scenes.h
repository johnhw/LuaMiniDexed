// What plug-test.cpp, pad-test.cpp and audio-test.cpp share: a scene is a process of its own, and one that halts, or takes over a minute,
// fails.
#pragma once
#include "devices.h"
#include <stdio.h>
#include <sys/wait.h>
#include <unistd.h>

inline int s_nFailed = 0;		// in a scene's process
#define CHECK(c, ...) do { if (!(c)) { s_nFailed++; printf ("%s: ", #c); printf (__VA_ARGS__); printf ("\n"); } } while (0)

// Nothing plugged in: the hub's slot and its request are left, and nothing else
static void CheckNothingLeft (void)
{
	CHECK (SlotsUsed () == 1, "%u", SlotsUsed ());
	CHECK (g_nRequests == 1, "%d", g_nRequests);
}

// A byte that is likely to be trouble; and one to three such changes in v, from its byte nFrom on
static u8 Odd (void)
{
	static const u8 v[] = { 0, 1, 2, 7, 8, 9, 0x20, 0x21, 0x40, 0x7F, 0x80, 0x81, 0xFF };
	return rand () % 3 ? v[rand () % sizeof v] : (u8) rand ();
}

static void Damage (TBytes &v, int nFrom)
{
	for (int n = 1 + rand () % 3; n > 0 && (int) v.size () > nFrom; n--)
	{
		int i = nFrom + rand () % (v.size () - nFrom);
		switch (rand () % 5)
		{
		case 0: v.erase (v.begin () + i); break;
		case 1: v.insert (v.begin () + i, Odd ()); break;
		case 2: v[i] ^= 1 << rand () % 8; break;
		default: v[i] = Odd ();
		}
	}
}

typedef void TScene (int, int, int);
struct TRun { const char *pName; TScene *pScene; int a, b, c; };
struct TCount { int nRuns = 0, nFailed = 0; };

// main's: all of them, or (a number as its argument) that one with its log. nSeconds: what one may take
static int RunScenes (const std::vector<TRun> &Runs, int argc, char **argv, unsigned nSeconds = 60)
{
	const bool bOne = argc > 1;
	std::map<pid_t, std::pair<size_t, int>> Running;	// the run, the pipe its words come through
	std::map<std::string, TCount> Counts;
	int nFailed = 0;
	for (size_t i = bOne ? atoi (argv[1]) : 0, nEnd = bOne ? i + 1 : Runs.size (); i < nEnd || !Running.empty ();)
	{
		if (i < nEnd && Running.size () < 6)
		{
			int Pipe[2];
			assert (pipe (Pipe) == 0);
			fflush (stdout);
			pid_t nPID = fork ();
			if (nPID == 0)
			{
				alarm (nSeconds);
				if (!bOne) dup2 (Pipe[1], 1);
				g_bLog = bOne;
				Runs[i].pScene (Runs[i].a, Runs[i].b, Runs[i].c);
				fflush (stdout);
				_exit (s_nFailed != 0);
			}
			close (Pipe[1]);
			Running[nPID] = { i++, Pipe[0] };
			continue;
		}
		int nStatus;
		pid_t nPID = wait (&nStatus);
		auto [nRun, nPipe] = Running[nPID];
		Running.erase (nPID);
		char Text[4000];
		int n = read (nPipe, Text, sizeof Text - 1);
		close (nPipe);
		const TRun &R = Runs[nRun];
		TCount &C = Counts[R.pName];
		C.nRuns++;
		if (nStatus == 0) continue;
		C.nFailed++;
		if (++nFailed <= 12)
		{
			Text[std::max (n, 0)] = 0;
			printf ("FAILED %s (%zu: %d %d %d)%s\n%s", R.pName, nRun, R.a, R.b, R.c,
				WIFSIGNALED (nStatus) ? ": it does not end, or crashed" : "", Text);
		}
	}
	for (auto &C : Counts) printf ("%s: %s, %d of %d\n", C.second.nFailed ? "FAILED" : "ok", C.first.c_str (), C.second.nRuns - C.second.nFailed, C.second.nRuns);
	return nFailed != 0;
}
