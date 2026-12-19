// The HDMI output's drift resampler (src/core/driftresampler.h) against
// simulated clocks: the DAC's chunks (128 frames, written up to 1.5 ms late)
// feed a queue a DMA empties 192 frames at a time at another rate. For each
// rate: the queue never runs dry or overflows once settled, the correction
// settles on the rate's difference, and a 1 kHz sine comes out clean.
// Build and run: tests/host/sound/drift-test.sh
#include "../../../src/core/driftresampler.h"
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <vector>
#include <algorithm>

static const double Rate = 48000.0, Freq = 1000.0;
static const unsigned Chunk = 128, DMAChunk = 192, Queue = 1024, Target = 384;

static int run (double ppm, bool stall, unsigned jitterUs, bool smooth)
{
	CDriftResampler R;
	R.Reset (Target);
	unsigned fill = Target;			// (primed with silence)
	double tWrite = 0, tDMA = 0, phase = 0;
	double dmaPeriod = DMAChunk / (Rate * (1 + ppm * 1e-6));
	unsigned dry = 0, over = 0, minFill = Queue, maxFill = 0;
	srand (1);
	float in[Chunk * 2], out[(Chunk + 2) * 2];
	std::vector<float> rec; std::vector<double> steps; double adjSum = 0, wobble = 0; unsigned adjN = 0;
	const double Seconds = 300, Settle = 60;
	for (unsigned k = 0; tWrite < Seconds; k++)
	{
		double tw = k * Chunk / Rate + (rand () % (jitterUs + 1)) * 1e-6;	// the main loop's lateness
		if (stall && tw > 150 && tw < 150.05) continue;		// (a 50 ms stall: no writes)
		// the DMA's chunks up to this write
		while (tDMA <= tw)
		{
			if (fill < DMAChunk) { if (tDMA > Settle && !(stall && tDMA > 150 && tDMA < 151)) dry++; fill = 0; }
			else fill -= DMAChunk;
			tDMA += dmaPeriod;
		}
		tWrite = tw;
		if (tWrite > Settle) { minFill = std::min (minFill, fill); maxFill = std::max (maxFill, fill); }
		for (unsigned i = 0; i < Chunk; i++)
		{
			float v = (float) (0.5 * sin (phase)); phase += 2 * M_PI * Freq / Rate;
			in[2 * i] = v; in[2 * i + 1] = -v;
		}
		fill += R.Refill (fill);
		// what the loop sees: the frames waiting, or (smooth) those and
		// what is left of the DMA's buffer playing, since its last refill
		double played = (tw - (tDMA - dmaPeriod)) * Rate * (1 + ppm * 1e-6);
		unsigned seen = smooth ? fill + DMAChunk - (unsigned) std::min ((double) DMAChunk, std::max (0.0, played)) : fill;
		unsigned n = R.Process (in, Chunk, out, Chunk + 2, seen);
		if (fill + n > Queue) { if (tWrite > Settle) over++; n = Queue - fill; }
		fill += n;
		if (tWrite > Seconds - 30) { adjSum += R.Adjust (); adjN++; }
		if (tWrite > Seconds - 2) { for (unsigned i = 0; i < n; i++) { rec.push_back (out[2 * i]); steps.push_back (1 + R.Adjust ()); } }
	}
	// a sine fitted to each 4800 frames, at the frequency the step gives
	double err = 0, sig = 0;
	for (size_t w = 0; w + 4800 <= rec.size (); w += 4800)
	{
		double step = steps[w + 2400], f = 2 * M_PI * Freq / Rate * step;
		double ss = 0, sc = 0, cc = 0, ys = 0, yc = 0;
		for (unsigned i = 0; i < 4800; i++)
		{
			double s = sin (f * i), c = cos (f * i), y = rec[w + i];
			ss += s * s; sc += s * c; cc += c * c; ys += y * s; yc += y * c;
		}
		double det = ss * cc - sc * sc, A = (ys * cc - yc * sc) / det, B = (yc * ss - ys * sc) / det;
		for (unsigned i = 0; i < 4800; i++)
		{
			double e = rec[w + i] - (A * sin (f * i) + B * cos (f * i));
			err += e * e; sig += rec[w + i] * rec[w + i];
		}
	}
	double snr = 10 * log10 (sig / err);
	int adj = (int) lround (adjSum / adjN * 1e6);
	for (double st : steps) wobble = std::max (wobble, std::fabs ((st - 1) - adjSum / adjN) * 1e6);
	bool ok = R.Refills () == (stall ? 1u : 0u) && dry == 0 && over == 0 && std::abs (adj + (int) ppm) <= 3
		  && snr > 70 && (!smooth || wobble <= 20);
	printf ("%s: %s, writes %4u us late at most: HDMI %+6.1f ppm%s: correction %+5d ppm (+-%.0f), fill %u-%u (target %u), dry %u, overflows %u, sine %.1f dB\n",
		ok ? "ok  " : "FAIL", smooth ? "smooth fill" : "queue only ", jitterUs, ppm, stall ? " (a 50 ms stall)" : "", adj, wobble, minFill, maxFill, Target, dry, over, snr);
	return ok ? 0 : 1;
}

int main (void)
{
	int failed = 0;
	// (queue only: what the loop saw first; on the Pi, PWM 64 ppm away
	// wobbled +-50 ppm, a beat between the writes and the DMA's refills.
	// Shown, not checked)
	run (64.0, false, 100, false);
	for (unsigned jitter : { 100u, 1500u })
	{
		for (double ppm : { 0.0, 1.0, -1.0, 20.0, -20.0, 64.0, -64.0, 150.0, -150.0 })
		{
			failed += run (ppm, false, jitter, true);
		}
	}
	failed += run (64.0, true, 1500, true);
	failed += run (-150.0, true, 100, true);
	printf ("%d failed\n", failed);
	return failed != 0;
}
