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
// ratios. A harmonic table (build_table; waves 16 and up) is checked the
// same way against the sum of its harmonics, and its DFT against them;
// a table wave without a table is the sine. The noise wave: the sine at
// amount 0 or without its state, the same noise for the same seed, its
// level steady whatever the width, its peaks held, its band around the
// operator's frequency, wider as the width is, and steady (no buzz at
// twice the frequency). Exit status 0 if all hold.

#include "synth.h"
#include "sin.h"
#include "fm_op_kernel.h"
#include <math.h>
#include <stdio.h>
#include <string.h>
#include <algorithm>
#include <cstdlib>

static const double One = 1 << 24;	// a cycle of phase; full gain

// An operator's tables with table t alone (FmOpTables; t NULL: none)
static FmOpTables *T (const int32_t *t)
{
	static FmOpTables s[4];
	static int n;
	FmOpTables *p = &s[n++ & 3];
	p->a = t; p->b = NULL; p->mix = -1;
	return p;
}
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

// A harmonic table: n harmonics' amplitudes and phases (radians)
struct THarmonics { const char *name; int n; float amps[16], phases[16]; };

static double Harmonics (const THarmonics &H, double t)
{
	double y = 0;
	for (int k = 0; k < H.n; k++) y += H.amps[k] * sin (2 * M_PI * (k + 1) * t + H.phases[k]);
	return y;
}

static double HarmonicsPeak (const THarmonics &H)
{
	double peak = 0;			// (as build_table: at the table's points)
	for (int i = 0; i < FmOpKernel::TableSize; i++)
		peak = fmax (peak, fabs (Harmonics (H, i / (double) FmOpKernel::TableSize)));
	return peak;
}

// A wave: w (0-7 W1-W8, 8-10 a blend, 16 a table) and its amount (0-99),
// or its harmonics and table
struct TWave { int w, amount; double scale; const int32_t *table; const THarmonics *h; };

static double ShapeOf (const TWave &W, double t)
{
	if (W.h) return Harmonics (*W.h, t) * W.scale;
	if (W.w < 8) return Shape (W.w, t);
	return Blend (W.w, W.amount / 99.0, t) * W.scale;
}

// The noise wave (FmOpKernel::WaveNoise) as a carrier at full gain, n
// samples at f cycles a sample, from seed, into out (scaled to 1)
static void Noise (double *out, int n, double f, int amount, int width, uint64_t seed)
{
	FmNoise state;
	FmOpKernel::seed_noise (&state, seed);
	int32_t block[_N_];
	int32_t freq = (int32_t) (f * One), phase = 0;
	for (int i = 0; i < n; i += _N_)
	{
		FmOpKernel::compute_wave (FmOpKernel::WaveNoise, amount, NULL, block, NULL, phase, freq,
					  1 << 24, 1 << 24, false, &state, width);
		for (int j = 0; j < _N_ && i + j < n; j++) out[i + j] = block[j] / One;
		phase = (int32_t) ((uint32_t) phase + ((uint32_t) freq << LG_N));
	}
}

// The spread of x's power about f (cycles a sample): the root of the
// mean square distance, by a DFT of each 2048 samples, and the share of
// the power within f +- within
static void Spread (const double *x, int n, double f, double within, double *pSpread, double *pShare)
{
	const int M = 2048;
	static double c[M], s[M], power[M / 2];
	for (int k = 0; k < M; k++) { c[k] = cos (2 * M_PI * k / M); s[k] = sin (2 * M_PI * k / M); }
	memset (power, 0, sizeof power);
	for (int seg = 0; seg + M <= n; seg += M)
	{
		for (int k = 0; k < M / 2; k++)
		{
			double re = 0, im = 0;
			for (int t = 0; t < M; t++)
			{
				int m = (k * t) & (M - 1);
				re += x[seg + t] * c[m];
				im -= x[seg + t] * s[m];
			}
			power[k] += re * re + im * im;
		}
	}
	double total = 0, moment = 0, in = 0;
	for (int k = 0; k < M / 2; k++)
	{
		double d = (double) k / M - f;
		total += power[k];
		moment += power[k] * d * d;
		if (fabs (d) <= within) in += power[k];
	}
	*pSpread = sqrt (moment / total);
	*pShare = in / total;
}

static void TestNoise (void)
{
	const int32_t Freq = 1 << 18;
	int32_t in[_N_], out[_N_], ref[_N_];
	for (int i = 0; i < _N_; i++) in[i] = (int32_t) floor (0.3 * One * sin (2 * M_PI * 3 * i / _N_));

	// amount 0, or no state: the sine's kernels
	{
		FmNoise state;
		FmOpKernel::seed_noise (&state, 1);
		FmOpKernel::compute (ref, in, 123, Freq, 1 << 23, 1 << 24, false);
		FmOpKernel::compute_wave (FmOpKernel::WaveNoise, 0, NULL, out, in, 123, Freq, 1 << 23, 1 << 24, false, &state, 50);
		bool bSame = memcmp (out, ref, sizeof out) == 0;
		FmOpKernel::compute_wave (FmOpKernel::WaveNoise, 50, NULL, out, in, 123, Freq, 1 << 23, 1 << 24, false, NULL, 50);
		bSame = bSame && memcmp (out, ref, sizeof out) == 0;
		int32_t fb1[2] = { 1000, -2000 }, fb2[2] = { 1000, -2000 };
		FmOpKernel::compute_fb (ref, 123, Freq, 1 << 23, 1 << 24, fb1, 3, false);
		FmOpKernel::compute_fb_wave (FmOpKernel::WaveNoise, 0, NULL, out, 123, Freq, 1 << 23, 1 << 24, fb2, 3, false, &state, 50);
		bSame = bSame && memcmp (out, ref, sizeof out) == 0;
		Check (bSame, "noise at amount 0, or without its state: the sine's kernels, sample for sample");
	}

	// the same seed, the same noise; another seed, another
	{
		const int N = 4096;
		static double a[N], b[N], c[N];
		Noise (a, N, 0.01, 99, 50, 7);
		Noise (b, N, 0.01, 99, 50, 7);
		Noise (c, N, 0.01, 99, 50, 8);
		Check (memcmp (a, b, sizeof a) == 0 && memcmp (a, c, sizeof a) != 0,
		       "noise: the same for the same seed, not for the next");
	}

	// with a modulator and with feedback: the same noise, bounded
	{
		FmNoise s1, s2;
		FmOpKernel::seed_noise (&s1, 3);
		FmOpKernel::seed_noise (&s2, 3);
		static const int32_t zero[_N_] = { 0 };
		FmOpKernel::compute_wave (FmOpKernel::WaveNoise, 99, NULL, ref, NULL, 0, Freq, 1 << 24, 1 << 24, false, &s1, 40);
		FmOpKernel::compute_wave (FmOpKernel::WaveNoise, 99, NULL, out, zero, 0, Freq, 1 << 24, 1 << 24, false, &s2, 40);
		bool bOK = memcmp (out, ref, sizeof out) == 0;
		int32_t fb[2] = { 0, 0 };
		for (int k = 0; k < 100 && bOK; k++)
		{
			FmOpKernel::compute_fb_wave (FmOpKernel::WaveNoise, 99, NULL, out, k * (Freq << LG_N), Freq,
						     1 << 24, 1 << 24, fb, 2, false, &s1, 99);
			for (int i = 0; i < _N_; i++) bOK = bOK && abs (out[i]) <= 2.2 * (1 << 24);
		}
		Check (bOK, "noise: a zero modulator is none; with feedback, held to 2.2 times the sine's peak");
	}

	// the level, the peaks and the band, at widths 0 to 99
	const int N = 1 << 17;
	static double x[N];
	const double F = 0.02;			// 960 Hz at 48 kHz
	static const int Widths[] = { 0, 30, 60, 99 };
	double last = 0;
	bool bWider = true;
	for (int width : Widths)
	{
		char what[160];
		Noise (x, N, F, 99, width, 100 + width);
		double sum = 0, peak = 0;
		for (int i = 0; i < N; i++) { sum += x[i] * x[i]; peak = fmax (peak, fabs (x[i])); }
		double rms = sqrt (sum / N), want = sqrt (0.5);	// (the sine's)
		snprintf (what, sizeof what, "noise, width %d: its level (RMS %.3f; %.3f wanted)", width, rms, want);
		Check (fabs (rms / want - 1) < (width == 0 ? 0.25 : 0.1), what);
		snprintf (what, sizeof what, "noise, width %d: its peaks held (%.2f)", width, peak);
		Check (peak <= 2.2, what);
		// steady: x^2's line at twice the frequency (a single noise times
		// the sine would be gated by it: 1 here), against its mean
		double re = 0, im = 0;
		for (int i = 0; i < N; i++)
		{
			re += x[i] * x[i] * cos (4 * M_PI * F * i);
			im += x[i] * x[i] * sin (4 * M_PI * F * i);
		}
		double buzz = 2 * sqrt (re * re + im * im) / sum;
		snprintf (what, sizeof what, "noise, width %d: steady, no buzz at twice the frequency (%.3f)", width, buzz);
		Check (width == 0 || buzz < 0.05, what);
		double rate = F * 0.02 * exp2 (width / 9.0), spread, share;	// (the band: about +- rate)
		Spread (x, N, F, 2 * rate + 2.0 / 2048, &spread, &share);
		snprintf (what, sizeof what, "noise, width %d: spread %.4f cycles a sample about its frequency", width, spread);
		Check (spread > last, what);
		bWider = bWider && spread > last;
		last = spread;
		if (width <= 30)
		{
			snprintf (what, sizeof what, "noise, width %d: %.0f%% of its power within twice its rate of its frequency", width, 100 * share);
			Check (share > 0.9, what);
		}
	}
	Check (bWider, "noise: the band wider as the width is");

	// amount 50: the sine's line stays, the band around it
	{
		Noise (x, N, F, 50, 60, 9);
		double spread, share;
		Spread (x, N, F, 1.0 / 2048, &spread, &share);
		char what[160];
		snprintf (what, sizeof what, "noise at amount 50: %.0f%% of the power in the sine's line", 100 * share);
		Check (share > 0.3 && share < 0.9, what);
	}
}

// The morph waves (FmOpTables): a table wave with a second table plays the two
// mixed by its amount, the mix moving in a line across each block from
// where the last ended; without one (or with no state), the table alone,
// sample for sample
static void TestMorph (void)
{
	const int32_t Freq = 1 << 18;
	float sine[1] = { 1 }, saw[8];
	for (int k = 0; k < 8; k++) saw[k] = 1.0f / (k + 1);
	FmOpKernel::build_table (40, sine, NULL, 1);
	FmOpKernel::build_table (41, saw, NULL, 8);
	const int32_t *A = FmOpKernel::table (40), *B = FmOpKernel::table (41);
	int32_t ya[_N_], yb[_N_], out[_N_], ref[_N_];
	FmOpKernel::compute_wave (16, 0, T (A), ya, NULL, 77, Freq, 1 << 24, 1 << 24, false);
	FmOpKernel::compute_wave (16, 0, T (B), yb, NULL, 77, Freq, 1 << 24, 1 << 24, false);

	// no second table: the first's kernel
	bool bSame = true;
	FmOpTables none = { A, NULL, -1 };
	FmOpKernel::compute_wave (16, 50, &none, out, NULL, 77, Freq, 1 << 23, 1 << 24, false);
	FmOpKernel::compute_wave (16, 50, T (A), ref, NULL, 77, Freq, 1 << 23, 1 << 24, false);
	bSame = bSame && memcmp (out, ref, sizeof out) == 0;
	int32_t fb1[2] = { 1000, -2000 }, fb2[2] = { 1000, -2000 };
	FmOpKernel::compute_fb_wave (16, 50, T (A), ref, 77, Freq, 1 << 23, 1 << 24, fb1, 3, false);
	FmOpKernel::compute_fb_wave (16, 50, &none, out, 77, Freq, 1 << 23, 1 << 24, fb2, 3, false);
	bSame = bSame && memcmp (out, ref, sizeof out) == 0 && fb1[0] == fb2[0] && fb1[1] == fb2[1];
	Check (bSame && none.mix == -1, "morph: without a second table, the table's kernel, sample for sample");

	// a steady amount (a new note's: no state yet) at 0, 50 and 99
	static const int Amounts[] = { 0, 50, 99 };
	for (int a : Amounts)
	{
		FmOpTables m = { A, B, -1 };
		FmOpKernel::compute_wave (20, a, &m, out, NULL, 77, Freq, 1 << 24, 1 << 24, false);
		int32_t mix = (a * 65536 + 49) / 99;
		bool bOK = m.mix == mix;
		for (int i = 0; i < _N_; i++)
			bOK = bOK && out[i] == ya[i] + (int32_t) (((int64_t) (yb[i] - ya[i]) * mix) >> 16);
		if (a == 0) bOK = bOK && memcmp (out, ya, sizeof out) == 0;
		if (a == 99) bOK = bOK && memcmp (out, yb, sizeof out) == 0;
		char what[100];
		snprintf (what, sizeof what, "morph: amount %d, the two tables mixed (0: the first, 99: the second)", a);
		Check (bOK, what);
	}

	// from 0 to 99 in a block: the mix a line, sample by sample, and the
	// next block from where it ended
	{
		FmOpTables m = { A, B, 0 };
		FmOpKernel::compute_wave (20, 99, &m, out, NULL, 77, Freq, 1 << 24, 1 << 24, false);
		bool bOK = m.mix == 65536;
		for (int i = 0; i < _N_; i++)
			bOK = bOK && out[i] == ya[i] + (int32_t) (((int64_t) (yb[i] - ya[i]) * (1024 * (i + 1))) >> 16);
		FmOpKernel::compute_wave (20, 99, &m, out, NULL, 77, Freq, 1 << 24, 1 << 24, false);
		bOK = bOK && memcmp (out, yb, sizeof out) == 0 && m.mix == 65536;
		Check (bOK, "morph: a change of amount moves the mix in a line across the block");
	}

	// with feedback: at 0 the first table's, at 99 the second's
	{
		bool bOK = true;
		for (int a = 0; a <= 99; a += 99)
		{
			FmOpTables m = { A, B, -1 };
			int32_t f1[2] = { 1000, -2000 }, f2[2] = { 1000, -2000 };
			FmOpKernel::compute_fb_wave (16, 0, T (a ? B : A), ref, 77, Freq, 1 << 23, 1 << 24, f1, 3, false);
			FmOpKernel::compute_fb_wave (20, a, &m, out, 77, Freq, 1 << 23, 1 << 24, f2, 3, false);
			bOK = bOK && memcmp (out, ref, sizeof out) == 0 && f1[0] == f2[0] && f1[1] == f2[1];
		}
		Check (bOK, "morph: with feedback, at 0 the first table, at 99 the second");
	}
}

// The longer morphs (FmOpTables' seq): 3 to 8 tables gone through by the amount
static void TestSequence (void)
{
	const int32_t Freq = 1 << 18;
	FmTableSeq Seq = { { 0 }, 8 };
	int32_t y[8][_N_], out[_N_], ref[_N_];
	for (int i = 0; i < 8; i++)
	{
		float amps[8] = { 1 };		// (each its own: the sine and harmonic i + 1)
		amps[i] += 0.9f;
		FmOpKernel::build_table (40 + i, amps, NULL, 8);
		Seq.slots[i] = 40 + i;
		FmOpKernel::compute_wave (16, 0, T (FmOpKernel::table (40 + i)), y[i], NULL, 77, Freq,
					  1 << 24, 1 << 24, false);
	}
	const int32_t *A = FmOpKernel::table (40), *B = FmOpKernel::table (41);
	auto At = [&] (int i, int32_t place)	// sample i with the mix at place
	{
		int k = place >> 16;
		if (k > Seq.n - 2) k = Seq.n - 2;
		return y[k][i] + (int32_t) (((int64_t) (y[k + 1][i] - y[k][i]) * (place - (k << 16))) >> 16);
	};

	// a list of 2 is the morph, sample for sample, whatever the glide, and
	// with feedback
	{
		FmTableSeq Two = { { 40, 41 }, 2 };
		FmOpTables m = { A, B, -1 }, q = { A, B, -1, 0, &Two }, mf = m, qf = q;
		int32_t f1[2] = { 1000, -2000 }, f2[2] = { 1000, -2000 };
		bool bOK = true;
		for (int b = 0; b < 400; b++)
		{
			int a = rand () % 100;
			m.runs = q.runs = mf.runs = qf.runs = rand () % 5;
			FmOpKernel::compute_wave (20, a, &m, ref, NULL, b * 999, Freq, 1 << 23, 1 << 24, false);
			FmOpKernel::compute_wave (20, a, &q, out, NULL, b * 999, Freq, 1 << 23, 1 << 24, false);
			bOK = bOK && !memcmp (out, ref, sizeof out) && m.mix == q.mix;
			FmOpKernel::compute_fb_wave (20, a, &mf, ref, b * 999, Freq, 1 << 23, 1 << 24, f1, 3, false);
			FmOpKernel::compute_fb_wave (20, a, &qf, out, b * 999, Freq, 1 << 23, 1 << 24, f2, 3, false);
			bOK = bOK && !memcmp (out, ref, sizeof out) && !memcmp (f1, f2, sizeof f1);
		}
		Check (bOK, "sequence: of 2 tables, the morph bit for bit, with feedback too");
	}

	// a steady amount: the tables themselves at the ends, two neighbours mixed
	// between; for every length
	bool bEnds = true, bMix = true;
	for (int n = 3; n <= 8; n++)
	{
		Seq.n = n;
		for (int a = 0; a <= 99; a++)
		{
			FmOpTables q = { A, B, -1, 0, &Seq };
			FmOpKernel::compute_wave (20, a, &q, out, NULL, 77, Freq, 1 << 24, 1 << 24, false);
			int32_t place = (a * 65536 * (n - 1) + 49) / 99;
			bMix = bMix && q.mix == place;
			for (int i = 0; i < _N_; i++) bMix = bMix && out[i] == At (i, place);
			if (a == 0) bEnds = bEnds && !memcmp (out, y[0], sizeof out);
			if (a == 99) bEnds = bEnds && !memcmp (out, y[n - 1], sizeof out);
			// (at a table's own place, that table)
			if (a * (n - 1) % 99 == 0) bEnds = bEnds && !memcmp (out, y[a * (n - 1) / 99], sizeof out);
		}
	}
	Check (bEnds, "sequence: at each table's place, that table alone (3 to 8 tables)");
	Check (bMix, "sequence: between, its two neighbours mixed");

	// glides over several tables in a block, either way, and in the runs of
	// an oversampled block: each sample at its place on the line
	Seq.n = 8;
	bool bLine = true;
	int nCrossed = 0;
	for (int t = 0; t < 2000; t++)
	{
		int32_t from = rand () % (7 * 65536 + 1), a = rand () % 100, runs = t % 3 == 0 ? 0 : 1 + rand () % 32;
		if (t < 20) from = t % 2 ? 7 * 65536 : 0, a = t % 2 ? 0 : 99, runs = 0;
		FmOpTables q = { A, B, from, runs, &Seq };
		int32_t to = (a * 65536 * 7 + 49) / 99;
		FmOpKernel::compute_wave (20, a, &q, out, NULL, 77, Freq, 1 << 24, 1 << 24, false);
		if (abs (to - from) < _N_) from = to;
		int32_t step = (to - from) / (_N_ * (runs > 1 ? runs : 1));
		for (int i = 0; i < _N_; i++) bLine = bLine && out[i] == At (i, from + (i + 1) * step);
		bLine = bLine && q.mix == from + _N_ * step;
		nCrossed += (from >> 16) != (q.mix >> 16);
	}
	Check (bLine && nCrossed > 500, "sequence: a glide over the tables, each sample at its place on the line");

	// feedback: as the table's own at a table's place
	{
		bool bOK = true;
		for (int k = 0; k < 8; k += 7)
		{
			FmOpTables q = { A, B, -1, 0, &Seq };
			int32_t f1[2] = { 1000, -2000 }, f2[2] = { 1000, -2000 };
			FmOpKernel::compute_fb_wave (16, 0, T (FmOpKernel::table (40 + k)), ref, 77, Freq, 1 << 23, 1 << 24, f1, 3, false);
			FmOpKernel::compute_fb_wave (20, k ? 99 : 0, &q, out, 77, Freq, 1 << 23, 1 << 24, f2, 3, false);
			bOK = bOK && !memcmp (out, ref, sizeof out) && !memcmp (f1, f2, sizeof f1);
		}
		Check (bOK, "sequence: with feedback, at each end that table");
	}

	// in a loop (compute_loop) as alone
	{
		FmOpTables q1 = { A, B, -1, 0, &Seq }, q2 = q1;
		int32_t fb[2] = { 0, 0 };
		bool bOK = true;
		for (int b = 0; b < 300; b++)
		{
			uint8_t a = rand () % 100;
			FmOpKernel::compute_wave (20, a, &q1, ref, NULL, b * 999, Freq, 1 << 23, 1 << 23, false);
			FmOpKernel::LoopOp o = { 20, a, 0, &q2, NULL, NULL, b * 999, Freq, 1 << 23, 1 << 23 };
			FmOpKernel::compute_loop (1, &o, out, false, fb, 16);
			bOK = bOK && !memcmp (out, ref, sizeof out) && q1.mix == q2.mix;
		}
		Check (bOK, "sequence: in a feedback loop's kernel, as alone");
	}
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
				       { 12, 50 }, { 16, 0 }, { 127, 0 } };
	for (const TWave &W : Sines)
	{
		FmOpKernel::compute_pure (ref, 123, Freq, 1 << 23, 1 << 24, false);
		FmOpKernel::compute_wave (W.w, W.amount, T (W.table), out, NULL, 123, Freq, 1 << 23, 1 << 24, false);
		bSame = bSame && memcmp (out, ref, sizeof out) == 0;
		FmOpKernel::compute (ref, in, 123, Freq, 1 << 23, 1 << 24, false);
		FmOpKernel::compute_wave (W.w, W.amount, T (W.table), out, in, 123, Freq, 1 << 23, 1 << 24, false);
		bSame = bSame && memcmp (out, ref, sizeof out) == 0;
		int32_t fb1[2] = { 1000, -2000 }, fb2[2] = { 1000, -2000 };
		FmOpKernel::compute_fb (ref, 123, Freq, 1 << 23, 1 << 24, fb1, 3, false);
		FmOpKernel::compute_fb_wave (W.w, W.amount, T (W.table), out, 123, Freq, 1 << 23, 1 << 24, fb2, 3, false);
		bSame = bSame && memcmp (out, ref, sizeof out) == 0 && fb1[0] == fb2[0] && fb1[1] == fb2[1];
	}
	Check (bSame, "W1, blends at 0, unknown waves and tables without one: the sine's kernels, sample for sample");

	// build_table refuses what it cannot make
	{
		float one[1] = { 1 }, none[2] = { 0, 0 }, many[65] = { 1 };
		Check (!FmOpKernel::build_table (-1, one, NULL, 1) && !FmOpKernel::build_table (FmOpKernel::TableSlots, one, NULL, 1)
		       && !FmOpKernel::build_table (0, one, NULL, 0) && !FmOpKernel::build_table (0, many, NULL, 65)
		       && !FmOpKernel::build_table (0, none, NULL, 2) && !FmOpKernel::build_table (0, NULL, NULL, 1)
		       && FmOpKernel::table (-1) == NULL && FmOpKernel::table (FmOpKernel::TableSlots) == NULL,
		       "build_table: no such slot, 0 or 65 harmonics, all silent: refused");
		Check (FmOpKernel::build_table (0, one, NULL, 1) && FmOpKernel::build_table (FmOpKernel::TableSlots - 1, many, NULL, 64),
		       "build_table: slots 0 and the last, 1 and 64 harmonics");
	}

	// The tables: a slope over 8 harmonics; the odd ones, with phases; the
	// 3rd alone; 16 equal (the most the catalogue makes: the most
	// interpolation error)
	static const THarmonics Tables[] = {
		{ "slope", 8, { 1, 0.5f, 0.25f, 0.125f, 0.0625f, 0.03125f, 0.015625f, 0.0078125f } },
		{ "odd, phases", 7, { 1, 0, 0.5f, 0, 0.25f, 0, 0.125f }, { 0, 0, 1, 0, 2, 0, 3 } },
		{ "3rd", 3, { 0, 0, 1 } },
		{ "16 equal", 16, { 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1 } },
	};
	const int nTables = sizeof Tables / sizeof Tables[0];
	char what[100];
	TWave Waves[8 + 3 * 4 + nTables];
	int nWaves = 0;
	for (int n = 0; n < nTables; n++)
	{
		FmOpKernel::build_table (n + 1, Tables[n].amps, Tables[n].phases, Tables[n].n);
		Waves[nWaves++] = { 16 + n, 0, 1 / HarmonicsPeak (Tables[n]), FmOpKernel::table (n + 1), &Tables[n] };
	}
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
		// (the sine table, or the wave's: 1024 points, interpolated; a
		// table of 16 harmonics: the 16th has 64 points a cycle)
		const double Tolerance = W.h && W.h->n > 8 ? 2e-3 : 1e-4;
		char name[30];
		if (W.h) snprintf (name, sizeof name, "table %s", W.h->name);
		else if (W.w < 8) snprintf (name, sizeof name, "W%d", W.w + 1);
		else snprintf (name, sizeof name, "%s %d", BlendNames[W.w - 8], W.amount);
		// as a carrier (the gain ramps as the kernel's: gain1 + (i + 1) dgain)
		FmOpKernel::compute_wave (W.w, W.amount, T (W.table), out, NULL, 0, Freq, 1 << 24, 1 << 24, false);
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
		Check (fabs (peak - want) < Tolerance && (W.h || want > 0.99), what);
		if (W.h)			// (a sharp one peaks between the block's samples)
		{
			int32_t top = 0;
			for (int i = 0; i < FmOpKernel::TableSize; i++) top = std::max (top, std::abs (W.table[2 * i + 1]));
			snprintf (what, sizeof what, "%s: its table peaks at 1", name);
			Check (top == 1 << 24, what);
		}

		// modulated, at half gain, added to what is there
		for (int i = 0; i < _N_; i++) out[i] = 1000;
		FmOpKernel::compute_wave (W.w, W.amount, T (W.table), out, in, 0, Freq, 1 << 23, 1 << 23, true);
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
				FmOpKernel::compute_fb_wave (W.w, W.amount, T (W.table), out, phase, Freq, 1 << 24, 1 << 24, fb, shift, false);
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
		// a blend's or a table's harmonics: a DFT of a cycle (a block, at
		// full gain)
		FmOpKernel::compute_wave (W.w, W.amount, T (W.table), out, NULL, 0, Freq, 1 << 24, 1 << 24, false);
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
		if (W.h)
		{
			double worst = 0, others = 0;
			for (int k = 1; k < _N_ / 2; k++)
			{
				double want = k <= W.h->n ? W.h->amps[k - 1] * W.scale : 0;
				if (k <= W.h->n) worst = fmax (worst, fabs (h[k] - want));
				else others = fmax (others, h[k]);
			}
			snprintf (what, sizeof what, "%s: its harmonics, at their amplitudes", name);
			Check (worst < 10 * Tolerance, what, worst);
			snprintf (what, sizeof what, "%s: no others", name);
			Check (others < 10 * Tolerance, what, others);
			continue;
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

	TestNoise ();
	TestMorph ();
	TestSequence ();
	return s_nFailed == 0 ? 0 : 1;
}
