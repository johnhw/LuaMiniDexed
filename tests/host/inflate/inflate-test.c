// Host test driver for src/support/inflate.c (inflate-test.sh runs it): on
// stdin, lines "ok BASE" (BASE.z must inflate to BASE.out) and "bad BASE"
// (BASE.z is damaged: anything but a crash).
#include "inflate.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static unsigned char *ReadFile (const char *pPath, size_t *pSize)
{
	FILE *f = fopen (pPath, "rb");
	if (!f) { perror (pPath); exit (2); }
	fseek (f, 0, SEEK_END);
	long n = ftell (f);
	fseek (f, 0, SEEK_SET);
	unsigned char *p = malloc (n + 1);
	if (fread (p, 1, n, f) != (size_t) n) { perror (pPath); exit (2); }
	fclose (f);
	*pSize = n;
	return p;
}

// 0 if BASE.z inflates to BASE.out; bBad: anything will do
static int Test (const char *pBase, int bBad)
{
	char Path[512];
	size_t nIn, nExpected = 0;
	snprintf (Path, sizeof Path, "%s.z", pBase);
	unsigned char *pIn = ReadFile (Path, &nIn);
	unsigned char *pExpected = 0;
	if (!bBad)
	{
		snprintf (Path, sizeof Path, "%s.out", pBase);
		pExpected = ReadFile (Path, &nExpected);
	}

	size_t nOutSize = bBad ? 1 << 20 : nExpected;
	unsigned char *pOut = malloc (nOutSize + 1);
	long nResult = Inflate (pOut, nOutSize, pIn, nIn);

	int nFailed = 0;
	if (!bBad && (nResult != (long) nExpected || memcmp (pOut, pExpected, nExpected) != 0))
	{
		fprintf (stderr, "%s: got %ld, want %zu\n", pBase, nResult, nExpected);
		nFailed = 1;
	}
	// One byte less room must fail, not overflow
	else if (!bBad && nExpected > 0 && Inflate (pOut, nExpected - 1, pIn, nIn) >= 0)
	{
		fprintf (stderr, "%s: no error with a short output buffer\n", pBase);
		nFailed = 1;
	}
	free (pIn);
	free (pExpected);
	free (pOut);
	return nFailed;
}

int main (void)
{
	char Kind[8], Base[400];
	unsigned nOK = 0, nBad = 0, nFailed = 0;
	while (scanf ("%7s %399s", Kind, Base) == 2)
	{
		int bBad = strcmp (Kind, "bad") == 0;
		if (Test (Base, bBad)) nFailed++;
		else if (bBad) nBad++;
		else nOK++;
	}
	printf ("inflate: %u streams match, %u corrupt streams handled, %u failed\n", nOK, nBad, nFailed);
	return nFailed > 0 || nOK == 0;
}
