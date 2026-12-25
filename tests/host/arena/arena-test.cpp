// The arena (support/arena.h; arena-test.sh): a million random blocks taken and given
// back, against a map of the memory kept here
#include "arena.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
static int s_nFailed = 0;
static void Check (bool bOK, const char *p) { if (!bOK) { printf ("FAILED: %s\n", p); s_nFailed++; } }
int main (void)
{
	const size_t P = CArena::Page, N = 2000;
	uint8_t *pMem = (uint8_t *) malloc ((N + 1) * P + 100);
	static CArena A;
	Check (A.Allocate (1) == 0 && A.GetFree () == 0, "nothing before Setup");
	A.Setup (pMem + 100, N * P + P - 1);
	const size_t nAll = A.GetSize ();
	Check (nAll / P >= N - 1 && A.GetFree () == nAll && A.GetLargest () == nAll, "all of it free");
	Check (A.Allocate (0) == 0 && A.Allocate (nAll + 1) == 0 && !A.Free (pMem + (N + 2) * P) && !A.Free (0), "refused");
	void *pWhole = A.Allocate (nAll);
	Check (pWhole != 0 && A.GetFree () == 0 && A.Allocate (1) == 0, "the whole");
	Check (A.Free (pWhole) && !A.Free (pWhole), "given back once");
	static int Owner[N + 2];
	struct { uint8_t *p; size_t n; } Live[700] = {};
	srand (1);
	size_t nUsed = 0;
	unsigned nTaken = 0, nNone = 0;
	for (unsigned k = 1; k <= 1000000 && s_nFailed == 0; k++)
	{
		auto &rL = Live[rand () % (k % 100000 < 50000 ? 700 : 60)];
		if (rL.p != 0)
		{
			Check (A.Free (rL.p), "given back");
			for (size_t i = 0; i < rL.n; i++) Owner[(rL.p - pMem) / P + i] = 0;
			nUsed -= rL.n; rL.p = 0;
			continue;
		}
		const size_t nBytes = 1 + rand () % ((rand () % 20 == 0 ? 400 : 6) * P);
		const size_t n = (nBytes + P - 1) / P, nMost = A.GetLargest ();
		uint8_t *p = (uint8_t *) A.Allocate (nBytes);
		Check ((p != 0) == (nMost >= n * P), "it gives what it says it has");
		if (p == 0) { nNone++; continue; }
		nTaken++;
		Check ((uintptr_t) p % P == 0 && A.Has (p + nBytes - 1), "at a page, inside");
		for (size_t i = 0; i < n; i++)
		{
			int &rO = Owner[(p - pMem) / P + i];
			Check (rO == 0, "nobody else's");
			rO = 1;
		}
		rL = { p, n }; nUsed += n;
		Check (A.GetFree () == nAll - nUsed * P, "the count of what is free");
	}
	for (auto &rL : Live) if (rL.p) A.Free (rL.p);
	Check (A.GetLargest () == nAll, "one free block at the end");
	// Its list written over, anywhere, with anything: nothing given that was given already
	unsigned nCaught = 0;
	for (unsigned k = 0; k < 20000; k++)
	{
		CArena B;
		B.Setup (pMem, N * P);
		uint8_t *p[8];
		for (auto &q : p) q = (uint8_t *) B.Allocate ((1 + rand () % 20) * P);
		B.Free (p[2]); B.Free (p[5]);
		// (the list: after the base and the size)
		uint8_t *pList = (uint8_t *) &B + sizeof (void *) + sizeof (size_t);
		pList[rand () % (11 * 3 * sizeof (size_t))] ^= 1 << (rand () % 8);
		const bool bSound = B.IsSound ();
		nCaught += !bSound;
		uint8_t *q = (uint8_t *) B.Allocate (P);
		Check (bSound || (q == 0 && !B.Free (p[0])), "a list that is not whole gives and takes nothing");
		Check (q == 0 || (q >= pMem && q + P <= pMem + (N + 1) * P), "never outside");
	}
	Check (nCaught > 10000, "most of what is written over is seen");
	printf ("arena: %u blocks taken, %u refused, %d failed\n", nTaken, nNone, s_nFailed);
	return s_nFailed != 0;
}
