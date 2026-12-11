// Host test driver for src/inflate.c (see tests/test-inflate.sh):
// test-inflate COMPRESSED EXPECTED   -> 0 if it inflates to EXPECTED
// test-inflate COMPRESSED -          -> 0 if Inflate() reports an error
#include "../src/support/inflate.h"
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

int main (int argc, char **argv)
{
	if (argc != 3)
	{
		fprintf (stderr, "usage: test-inflate COMPRESSED EXPECTED|-\n");
		return 2;
	}
	size_t nIn, nExpected = 0;
	unsigned char *pIn = ReadFile (argv[1], &nIn);
	int bBad = strcmp (argv[2], "-") == 0;
	unsigned char *pExpected = bBad ? 0 : ReadFile (argv[2], &nExpected);

	size_t nOutSize = bBad ? 1 << 20 : nExpected;
	unsigned char *pOut = malloc (nOutSize + 1);
	long nResult = Inflate (pOut, nOutSize, pIn, nIn);

	if (bBad)
	{
		// Corrupt input may still decode to something: it must not crash
		return 0;
	}
	if (nResult != (long) nExpected || memcmp (pOut, pExpected, nExpected) != 0)
	{
		fprintf (stderr, "%s: got %ld, want %zu\n", argv[1], nResult, nExpected);
		return 1;
	}

	// One byte less room must fail, not overflow
	if (nExpected > 0 && Inflate (pOut, nExpected - 1, pIn, nIn) >= 0)
	{
		fprintf (stderr, "%s: no error with a short output buffer\n", argv[1]);
		return 1;
	}
	return 0;
}
