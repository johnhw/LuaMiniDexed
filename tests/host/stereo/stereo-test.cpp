//
// stereo-test.cpp: properties of CStereo (tests/host/stereo/stereo-test.sh)
//
#include "effect_stereo.h"
#include <stdio.h>
#include <math.h>
#include <time.h>
#include <vector>

typedef CStereo C;

static const unsigned Block = 256;
static int failures = 0;

static void check (bool ok, const char *what)
{
	printf ("%s: %s\n", ok ? "ok" : "FAILED", what);
	if (!ok) failures++;
}

static void Set (C &c, float w, float p)
{
	c.SetParameter (C::ParameterWidth, w);
	c.SetParameter (C::ParameterPosition, p);
	c.Clear ();
}

// One frame (l, r) through the settled matrix
static void Frame (C &c, float l, float r, float *pL, float *pR)
{
	c.Process (&l, &r, 1);
	*pL = l;
	*pR = r;
}

static bool Near (float x, float y) { return fabsf (x - y) < 1e-5f; }

int main (void)
{
	C c;
	float l, r;

	check (c.IsOff (), "the defaults: out of the path");
	Set (c, 1, 0);
	Frame (c, 0.3f, -0.7f, &l, &r);
	check (l == 0.3f && r == -0.7f, "width 1, position 0: exactly as it is");
	c.SetParameter (C::ParameterWidth, 5);
	check (c.GetParameter (C::ParameterWidth) == 2.0f, "a value kept to its range");

	// width
	Set (c, 0, 0);
	Frame (c, 1.0f, 0.2f, &l, &r);
	printf ("  width 0: (1, 0.2) -> (%.3f, %.3f)\n", l, r);
	check (Near (l, 0.6f) && Near (r, 0.6f), "width 0: mono, (L+R)/2");
	Set (c, 2, 0);
	Frame (c, 1.0f, 0.0f, &l, &r);
	printf ("  width 2: (1, 0) -> (%.3f, %.3f)\n", l, r);
	check (Near (l, 1.5f) && Near (r, -0.5f), "width 2: the side doubled");
	bool centred = true;
	for (float w = 0; w <= 2.0f; w += 0.25f)
	{
		Set (c, w, 0);
		Frame (c, 0.5f, 0.5f, &l, &r);
		centred = centred && Near (l, 0.5f) && Near (r, 0.5f);
	}
	check (centred, "a centred sound keeps its level at any width");

	// position
	Set (c, 1, 1);
	Frame (c, 0.4f, 0.1f, &l, &r);
	printf ("  position 1: (0.4, 0.1) -> (%.3f, %.3f)\n", l, r);
	check (Near (l, 0) && Near (r, 0.5f), "position 1: all right, nothing lost");
	Set (c, 1, -1);
	Frame (c, 0.4f, 0.1f, &l, &r);
	check (Near (l, 0.5f) && Near (r, 0), "position -1: all left");
	bool power = true;
	for (float p = -1; p <= 1.0f; p += 0.125f)
	{
		Set (c, 1, p);
		Frame (c, p >= 0 ? 1.0f : 0.0f, p >= 0 ? 0.0f : 1.0f, &l, &r);
		power = power && Near (l * l + r * r, 1.0f);
	}
	check (power, "the channel that crosses over keeps its power");
	Set (c, 0, 0.5f);
	Frame (c, 1.0f, 1.0f, &l, &r);
	printf ("  mono at position 0.5: (%.3f, %.3f)\n", l, r);
	check (l < r && l > 0, "a narrowed field moves as a whole");

	// a change ramps across the buffer, then settles
	{
		Set (c, 1, 0);
		c.SetParameter (C::ParameterPosition, 1);
		check (!c.IsOff (), "a change to make: in the path");
		std::vector<float> L (Block, 1.0f), R (Block, 0.0f);
		c.Process (&L[0], &R[0], Block);
		float jump = fabsf (L[0] - 1.0f);
		for (unsigned i = 1; i < Block; i++) jump = fmaxf (jump, fabsf (L[i] - L[i - 1]));
		printf ("  ramp: left %.4f .. %.4f, largest step %.4f\n", L[0], L[Block - 1], jump);
		check (jump < 0.01f && Near (L[Block - 1], 0) && Near (R[Block - 1], 1), "a change ramps over the buffer, to the setting at its end");
		c.SetParameter (C::ParameterPosition, 0);
		check (!c.IsOff (), "back to neutral: ramps there first");
		c.Process (&L[0], &R[0], Block);
		check (c.IsOff (), "then out of the path");
	}

	// the cost
	{
		Set (c, 0.5f, 0.3f);
		std::vector<float> L (Block, 0.0f), R (Block, 0.0f);
		unsigned blocks = 100000;
		clock_t t0 = clock ();
		for (unsigned b = 0; b < blocks; b++)
		{
			c.Process (&L[0], &R[0], Block);
			L[0] = 0.5f; R[0] = 0.25f;	// (kept finite)
		}
		double ns = (double) (clock () - t0) / CLOCKS_PER_SEC * 1e9 / (blocks * Block);
		printf ("  cost: %.2f ns a frame (host; %.3f)\n", ns, L[Block - 1]);
	}

	printf ("%s\n", failures ? "FAILED" : "all passed");
	return failures ? 1 : 0;
}
