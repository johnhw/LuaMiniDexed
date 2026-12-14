// Host test of the TX81Z's waves W1-W8 in Synth_Dexed's operator kernel
// (fm_op_kernel.cpp: FmOpKernel::compute_wave, compute_fb_wave), its C
// code: on the Pi the plain kernels are NEON (tests/lua/waves.lua checks
// them in QEMU), but feedback always runs this code. Run by waves-test.sh.
//
// Each wave is checked against its shape computed here, as a carrier, as a
// carrier modulated, and with feedback (as the DX7's feedback 1..7); W1
// must be exactly the sine's kernels. Exit status 0 if all hold.

#include "synth.h"
#include "sin.h"
#include "fm_op_kernel.h"
#include <math.h>
#include <stdio.h>
#include <string.h>

static const double One = 1 << 24;	// a cycle of phase; full gain
static int s_nFailed = 0;

static void Check (bool bOK, const char *pWhat, double fError = -1)
{
	if (fError >= 0)
		printf ("%s: %s (largest difference %.1e)\n", bOK ? "ok" : "FAILED", pWhat, fError);
	else
		printf ("%s: %s\n", bOK ? "ok" : "FAILED", pWhat);
	if (!bOK) s_nFailed++;
}

// Wave w (0-7: W1-W8) at t (in cycles), peak 1: the sine with the second
// half silent (W3-W8), at twice the rate (W5-W8), its absolute value (W7,
// W8), squared with the sign kept (W2, W4, W6, W8)
static double Shape (int w, double t)
{
	t -= floor (t);
	if (w >= 2 && t >= 0.5) return 0;
	if (w >= 4) { t *= 2; t -= floor (t); }
	double y = sin (2 * M_PI * t);
	if (w >= 6) y = fabs (y);
	if (w & 1) y *= fabs (y);
	return y;
}

int main (void)
{
	Sin::init ();
	const int32_t Freq = 1 << 18;		// 64 samples a cycle
	int32_t in[_N_], out[_N_], ref[_N_];
	for (int i = 0; i < _N_; i++)		// a modulator: 0.3 cycles, 3 times a block
	{
		in[i] = (int32_t) floor (0.3 * One * sin (2 * M_PI * 3 * i / _N_));
	}

	// W1 (and waves not done here): exactly the sine's kernels
	bool bSame = true;
	static const int Sines[] = { 0, 8, 127 };
	for (int w : Sines)
	{
		FmOpKernel::compute_pure (ref, 123, Freq, 1 << 23, 1 << 24, false);
		FmOpKernel::compute_wave (w, out, NULL, 123, Freq, 1 << 23, 1 << 24, false);
		bSame = bSame && memcmp (out, ref, sizeof out) == 0;
		FmOpKernel::compute (ref, in, 123, Freq, 1 << 23, 1 << 24, false);
		FmOpKernel::compute_wave (w, out, in, 123, Freq, 1 << 23, 1 << 24, false);
		bSame = bSame && memcmp (out, ref, sizeof out) == 0;
		int32_t fb1[2] = { 1000, -2000 }, fb2[2] = { 1000, -2000 };
		FmOpKernel::compute_fb (ref, 123, Freq, 1 << 23, 1 << 24, fb1, 3, false);
		FmOpKernel::compute_fb_wave (w, out, 123, Freq, 1 << 23, 1 << 24, fb2, 3, false);
		bSame = bSame && memcmp (out, ref, sizeof out) == 0 && fb1[0] == fb2[0] && fb1[1] == fb2[1];
	}
	Check (bSame, "W1 and waves past W8: the sine's kernels, sample for sample");

	const double Tolerance = 1e-4;		// the sine table (1024 points, interpolated)
	char what[100];
	for (int w = 0; w < 8; w++)
	{
		// as a carrier (the gain ramps as the kernel's: gain1 + (i + 1) dgain)
		FmOpKernel::compute_wave (w, out, NULL, 0, Freq, 1 << 24, 1 << 24, false);
		double err = 0, peak = 0;
		for (int i = 0; i < _N_; i++)
		{
			err = fmax (err, fabs (out[i] / One - Shape (w, (double) i / _N_)));
			peak = fmax (peak, fabs (out[i] / One));
		}
		snprintf (what, sizeof what, "W%d: a cycle, as a carrier", w + 1);
		Check (err < Tolerance, what, err);
		snprintf (what, sizeof what, "W%d: peaks at the sine's level", w + 1);
		Check (fabs (peak - 1) < Tolerance, what);

		// modulated, at half gain, added to what is there
		for (int i = 0; i < _N_; i++) out[i] = 1000;
		FmOpKernel::compute_wave (w, out, in, 0, Freq, 1 << 23, 1 << 23, true);
		err = 0;
		for (int i = 0; i < _N_; i++)
		{
			double t = (double) i / _N_ + in[i] / One;
			err = fmax (err, fabs ((out[i] - 1000) / One - 0.5 * Shape (w, t)));
		}
		snprintf (what, sizeof what, "W%d: modulated, at half gain, added", w + 1);
		Check (err < Tolerance, what, err);

		// with feedback: y[n] = Shape (phase + (y[n-2] + y[n-1]) / 2^(shift+1)),
		// over 4 blocks, for the DX7's feedback 1 to 7 (shift 7 to 1)
		double worst = 0;
		for (int shift = 7; shift >= 1; shift--)
		{
			int32_t fb[2] = { 0, 0 };
			double y0 = 0, y1 = 0;
			int32_t phase = 0;
			for (int b = 0; b < 4; b++)
			{
				FmOpKernel::compute_fb_wave (w, out, phase, Freq, 1 << 24, 1 << 24, fb, shift, false);
				for (int i = 0; i < _N_; i++)
				{
					double t = (phase + (double) i * Freq) / One
						 + (y0 + y1) / (1 << (shift + 1));
					double y = Shape (w, t);
					y0 = y1;
					y1 = y;
					worst = fmax (worst, fabs (out[i] / One - y));
				}
				phase += Freq << LG_N;
			}
		}
		snprintf (what, sizeof what, "W%d: with feedback 1 to 7", w + 1);
		Check (worst < 1e-2, what, worst);
	}

	return s_nFailed == 0 ? 0 : 1;
}
