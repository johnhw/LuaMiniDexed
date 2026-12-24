// The engine's EG (Synth_Dexed's env.cpp) for dx7eg-test.lua: reads cases
// from stdin, one a line: R1-R4 L1-L4 OUTLEVEL RATE_SCALING SAMPLE_RATE
// KEYUP_BLOCK BLOCKS; prints each case's level at each block, one a line.
#include <stdio.h>
#include "env.h"

int main (void)
{
	int32_t r[4], l[4];
	int ol, rs, up, n;
	double rate;
	while (scanf ("%d %d %d %d %d %d %d %d %d %d %lf %d %d", &r[0], &r[1], &r[2], &r[3],
		      &l[0], &l[1], &l[2], &l[3], &ol, &rs, &rate, &up, &n) == 13)
	{
		Env::init_sr (rate);
		EnvCold c;
		Env e;
		uint8_t rl[8];
		for (int i = 0; i < 4; i++) { rl[i] = r[i]; rl[4 + i] = l[i]; }
		e.init (c, rl, ol, rs);
		for (int k = 0; k < n; k++)
		{
			if (k == up) e.keydown (c, false);
			printf ("%d\n", e.getsample (c));
		}
	}
	return 0;
}
