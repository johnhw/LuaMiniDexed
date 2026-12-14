// Host test of the operators' waves in Synth_Dexed's operator kernel
// (fm_op_kernel.cpp: FmOpKernel::compute_wave, compute_fb_wave), its C
// code: on the Pi the plain kernels are NEON (tests/lua/waves.lua checks
// them in QEMU), but feedback always runs this code. Run by waves-test.sh.
//
// Each wave (the TX81Z's W1-W8; the blends even, odd and rich at a few
// amounts) is checked against its shape computed here, as a carrier, as a
// carrier modulated, and with feedback (as the DX7's feedback 1..7); W1,
// and a blend at amount 0, must be exactly the sine's kernels. A blend's
// harmonics (a DFT of a cycle) are only the 1st to 3rd, at the amount's
// ratios. Exit status 0 if all hold.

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

// The blends (wave 8-10) at amount x (0-1), before scaling to peak 1
static double Blend (int w, double x, double t)
{
	double p = 2 * M_PI * t;
	switch (w)
	{
	case 8:	return sin (p) + x * sin (2 * p);
	case 9:	return sin (p) + x * sin (3 * p);
	default:	return sin (p) + x * sin (2 * p) + x * x * sin (3 * p);
	}
}

static double BlendPeak (int w, double x)
{
	double peak = 0;
	for (int i = 0; i < 1 << 18; i++) peak = fmax (peak, fabs (Blend (w, x, i / (double) (1 << 18))));
	return peak;
}

// A wave: w (0-7 W1-W8, 8-10 a blend) and its amount (0-99)
struct TWave { int w, amount; double scale; };

static double ShapeOf (const TWave &W, double t)
{
	if (W.w < 8) return Shape (W.w, t);
	return Blend (W.w, W.amount / 99.0, t) * W.scale;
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

	// W1, a blend at amount 0 (and waves not done here): exactly the sine's
	// kernels
	bool bSame = true;
	static const TWave Sines[] = { { 0, 0 }, { 0, 50 }, { 8, 0 }, { 9, 0 }, { 10, 0 },
				       { 11, 50 }, { 127, 0 } };
	for (const TWave &W : Sines)
	{
		FmOpKernel::compute_pure (ref, 123, Freq, 1 << 23, 1 << 24, false);
		FmOpKernel::compute_wave (W.w, W.amount, out, NULL, 123, Freq, 1 << 23, 1 << 24, false);
		bSame = bSame && memcmp (out, ref, sizeof out) == 0;
		FmOpKernel::compute (ref, in, 123, Freq, 1 << 23, 1 << 24, false);
		FmOpKernel::compute_wave (W.w, W.amount, out, in, 123, Freq, 1 << 23, 1 << 24, false);
		bSame = bSame && memcmp (out, ref, sizeof out) == 0;
		int32_t fb1[2] = { 1000, -2000 }, fb2[2] = { 1000, -2000 };
		FmOpKernel::compute_fb (ref, 123, Freq, 1 << 23, 1 << 24, fb1, 3, false);
		FmOpKernel::compute_fb_wave (W.w, W.amount, out, 123, Freq, 1 << 23, 1 << 24, fb2, 3, false);
		bSame = bSame && memcmp (out, ref, sizeof out) == 0 && fb1[0] == fb2[0] && fb1[1] == fb2[1];
	}
	Check (bSame, "W1, blends at 0 and unknown waves: the sine's kernels, sample for sample");

	const double Tolerance = 1e-4;		// the sine table (1024 points, interpolated)
	char what[100];
	TWave Waves[8 + 3 * 4];
	int nWaves = 0;
	for (int w = 0; w < 8; w++) Waves[nWaves++] = { w, 0, 1 };
	for (int w = 8; w <= 10; w++)
	{
		static const int Amounts[] = { 1, 30, 70, 99 };
		for (int a : Amounts) Waves[nWaves++] = { w, a, 1 / BlendPeak (w, a / 99.0) };
	}
	static const char *BlendNames[] = { "even", "odd", "rich" };
	for (int n = 0; n < nWaves; n++)
	{
		const TWave &W = Waves[n];
		char name[30];
		if (W.w < 8) snprintf (name, sizeof name, "W%d", W.w + 1);
		else snprintf (name, sizeof name, "%s %d", BlendNames[W.w - 8], W.amount);
		// as a carrier (the gain ramps as the kernel's: gain1 + (i + 1) dgain)
		FmOpKernel::compute_wave (W.w, W.amount, out, NULL, 0, Freq, 1 << 24, 1 << 24, false);
		double err = 0, peak = 0, want = 0;	// (the samples' peak: a blend's
		for (int i = 0; i < _N_; i++)		// may fall between them)
		{
			err = fmax (err, fabs (out[i] / One - ShapeOf (W, (double) i / _N_)));
			peak = fmax (peak, fabs (out[i] / One));
			want = fmax (want, fabs (ShapeOf (W, (double) i / _N_)));
		}
		snprintf (what, sizeof what, "%s: a cycle, as a carrier", name);
		Check (err < Tolerance, what, err);
		snprintf (what, sizeof what, "%s: peaks at the sine's level", name);
		Check (fabs (peak - want) < Tolerance && want > 0.99, what);

		// modulated, at half gain, added to what is there
		for (int i = 0; i < _N_; i++) out[i] = 1000;
		FmOpKernel::compute_wave (W.w, W.amount, out, in, 0, Freq, 1 << 23, 1 << 23, true);
		err = 0;
		for (int i = 0; i < _N_; i++)
		{
			double t = (double) i / _N_ + in[i] / One;
			err = fmax (err, fabs ((out[i] - 1000) / One - 0.5 * ShapeOf (W, t)));
		}
		snprintf (what, sizeof what, "%s: modulated, at half gain, added", name);
		Check (err < Tolerance, what, err);

		// with feedback: y[n] = Shape (phase + (y[n-2] + y[n-1]) / 2^(shift+1)),
		// y[n-2] and y[n-1] the kernel's,
		// over 4 blocks, for the DX7's feedback 1 to 7 (shift 7 to 1)
		double worst = 0;
		for (int shift = 7; shift >= 1; shift--)
		{
			int32_t fb[2] = { 0, 0 };
			double y0 = 0, y1 = 0;
			int32_t phase = 0;
			for (int b = 0; b < 4; b++)
			{
				FmOpKernel::compute_fb_wave (W.w, W.amount, out, phase, Freq, 1 << 24, 1 << 24, fb, shift, false);
				for (int i = 0; i < _N_; i++)
				{
					double t = (phase + (double) i * Freq) / One
						 + (y0 + y1) / (1 << (shift + 1));
					double y = ShapeOf (W, t);
					// each step from the kernel's own samples (a strong
					// feedback is chaotic: two runs part)
					y0 = y1;
					y1 = out[i] / One;
					worst = fmax (worst, fabs (out[i] / One - y));
				}
				phase += Freq << LG_N;
			}
		}
		snprintf (what, sizeof what, "%s: with feedback 1 to 7", name);
		Check (worst < Tolerance, what, worst);

		if (W.w < 8) continue;
		// a blend's harmonics: a DFT of a cycle (a block, at full gain)
		FmOpKernel::compute_wave (W.w, W.amount, out, NULL, 0, Freq, 1 << 24, 1 << 24, false);
		double h[_N_ / 2];
		for (int k = 1; k < _N_ / 2; k++)
		{
			double re = 0, im = 0;
			for (int i = 0; i < _N_; i++)
			{
				re += out[i] / One * cos (2 * M_PI * k * i / _N_);
				im += out[i] / One * sin (2 * M_PI * k * i / _N_);
			}
			h[k] = 2 * sqrt (re * re + im * im) / _N_;
		}
		double x = W.amount / 99.0;
		double want2 = W.w == 9 ? 0 : x, want3 = W.w == 8 ? 0 : (W.w == 9 ? x : x * x);
		double others = 0;
		for (int k = 4; k < _N_ / 2; k++) others = fmax (others, h[k]);
		double ratio = fmax (fabs (h[2] / h[1] - want2), fabs (h[3] / h[1] - want3));
		snprintf (what, sizeof what, "%s: harmonics 2 and 3 at the amount's ratios", name);
		Check (ratio < 1e-3, what, ratio);
		snprintf (what, sizeof what, "%s: no harmonic above the 3rd", name);
		Check (others / h[1] < 1e-4, what, others / h[1]);
	}

	return s_nFailed == 0 ? 0 : 1;
}
