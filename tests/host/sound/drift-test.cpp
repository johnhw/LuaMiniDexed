// A second output's drift resampler (src/core/driftresampler.h) against
// simulated clocks: the DAC's chunks (128 frames, and the other sizes,
// written up to 1.5 ms late) feed a queue a DMA empties 192 frames at a time
// at another rate, sized as the Pi's (CDriftResampler::TargetFrames,
// QueueFrames); or a USB audio interface, 1 to 3 ms at a time. For each rate: the queue never runs dry or overflows once
// settled, the correction settles on the rate's difference, and a 1 kHz sine
// comes out clean. Written up to a whole chunk's time late (a full load),
// only the first is checked: the loop then follows the noisy fill, and its
// correction wobbles (+-150 ppm at 1024 frames: a quarter of a cent).
// Build and run: tests/host/sound/drift-test.sh
#include "../../../src/core/driftresampler.h"
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <vector>
#include <algorithm>

static const double Rate = 48000.0, Freq = 1000.0;

static int run (unsigned Chunk, double ppm, bool stall, unsigned jitterUs, bool quality = true,
		unsigned DMAChunk = CDriftResampler::DMAFrames)
{
	const unsigned Target = CDriftResampler::TargetFrames (Chunk, DMAChunk);
	const unsigned Queue = CDriftResampler::QueueFrames (Chunk, DMAChunk);
	CDriftResampler R;
	R.Reset (Target);
	unsigned fill = 0;			// (primed by the first Refill)
	double tWrite = 0, tDMA = 0, phase = 0;
	double dmaPeriod = DMAChunk / (Rate * (1 + ppm * 1e-6));
	unsigned dry = 0, over = 0, minFill = Queue, maxFill = 0;
	unsigned nSettled = ~0u;		// the dry spells before settling (the start's)
	srand (1);
	std::vector<float> in (Chunk * 2), out (CDriftResampler::MaxOut (Chunk) * 2);
	std::vector<float> rec; std::vector<double> steps; double adjSum = 0, wobble = 0; unsigned adjN = 0;
	const double Seconds = 300, Settle = 60;
	for (unsigned k = 0; tWrite < Seconds; k++)
	{
		double tw = k * Chunk / Rate + (rand () % (jitterUs + 1)) * 1e-6;	// the main loop's lateness
		tw = std::max (tw, tWrite);				// (in order)
		if (stall && tw > 150 && tw < 150.05) continue;		// (a 50 ms stall: no writes)
		// the DMA's chunks up to this write
		while (tDMA <= tw)
		{
			if (fill < DMAChunk) { if (tDMA > Settle && !(stall && tDMA > 150 && tDMA < 151)) dry++; fill = 0; }
			else fill -= DMAChunk;
			tDMA += dmaPeriod;
		}
		tWrite = tw;
		if (tWrite > Settle && nSettled == ~0u) nSettled = R.DrySpells ();
		if (tWrite > Settle) { minFill = std::min (minFill, fill); maxFill = std::max (maxFill, fill); }
		for (unsigned i = 0; i < Chunk; i++)
		{
			float v = (float) (0.5 * sin (phase)); phase += 2 * M_PI * Freq / Rate;
			in[2 * i] = v; in[2 * i + 1] = -v;
		}
		fill += R.Refill (fill);
		// what the loop sees (as WriteHDMI): the frames waiting, and what
		// is left of the DMA's chunk playing, since it was taken
		double played = (tw - (tDMA - dmaPeriod)) * Rate * (1 + ppm * 1e-6);
		unsigned seen = CDriftResampler::SmoothFill (fill, (unsigned) std::max (0.0, played), DMAChunk);
		unsigned n = R.Process (in.data (), Chunk, out.data (), CDriftResampler::MaxOut (Chunk), seen);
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
	bool ok = R.DrySpells () - nSettled == (stall ? 1u : 0u) && dry == 0 && over == 0
		  && (!quality || (std::abs (adj + (int) ppm) <= (stall ? 8 : 3) && snr > 70 && wobble <= 20));
	printf ("%s: %4u frames, writes %5u us late at most: %u at a time, %+6.1f ppm%s: correction %+5d ppm (+-%.0f), fill %u-%u (target %u, queue %u), dry %u, overflows %u, sine %.1f dB\n",
		ok ? "ok  " : "FAIL", Chunk, jitterUs, DMAChunk, ppm, stall ? " (a 50 ms stall)" : "", adj, wobble, minFill, maxFill, Target, Queue, dry, over, snr);
	return ok ? 0 : 1;
}

int main (void)
{
	int failed = 0;
	for (unsigned jitter : { 100u, 1500u })
	{
		for (double ppm : { 0.0, 1.0, -1.0, 20.0, -20.0, 64.0, -64.0, 150.0, -150.0 })
		{
			failed += run (128, ppm, false, jitter);
		}
	}
	failed += run (128, 64.0, true, 1500);
	failed += run (128, -150.0, true, 100);
	// the other chunk sizes (sound.chunk_size / 2, up to its most)
	for (unsigned chunk : { 64u, 256u, 512u, 1024u, 2048u })
	{
		unsigned chunkUs = (unsigned) (chunk * 1e6 / Rate);
		for (double ppm : { 0.0, 64.0, -150.0 })
		{
			failed += run (chunk, ppm, false, 1500);
			failed += run (chunk, ppm, false, chunkUs, false);
		}
		failed += run (chunk, 64.0, true, 1500);
		failed += run (chunk, -150.0, true, chunkUs, false);
	}
	// a main device far slower than HDMI (PWM at 176400 Hz on a Pi 4: HDMI
	// +540 ppm), and far faster: after a dry spell the loop must not wind
	// further the wrong way
	for (unsigned chunk : { 128u, 1024u })
	{
		unsigned chunkUs = (unsigned) (chunk * 1e6 / Rate);
		for (double ppm : { 400.0, 540.0, 768.0, -400.0, -540.0, -768.0 })
		{
			failed += run (chunk, ppm, false, 1500);
			failed += run (chunk, ppm, true, chunkUs, false);
		}
	}
	// a USB audio interface's transfers (sound.usb_transfer: 1 to 3 ms)
	for (unsigned ms : { 1u, 2u, 3u })
	{
		for (unsigned chunk : { 64u, 128u, 1024u })
		{
			for (double ppm : { 0.0, 200.0, -200.0 }) failed += run (chunk, ppm, false, 1500, true, 48 * ms);
			failed += run (chunk, 200.0, true, 100, false, 48 * ms);
		}
	}
	printf ("%d failed\n", failed);
	return failed != 0;
}
