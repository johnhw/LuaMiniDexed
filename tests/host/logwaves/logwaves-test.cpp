// Host test of the TX81Z's waves in Synth_Dexed's log-domain engines,
// mki and opl (EngineMkI, EngineOpl: wave, compute_wave, compute_fb_wave;
// notes/waveforms-plan.md §4.2). Run by logwaves-test.sh.
//
// - each wave W2..W8, one sample at a time (wave), against its shape
//   computed here, at full level, 6 dB down (the level is still the
//   envelope's: half), and near silence (squared waves must not wrap);
// - W1, and every wave these engines have not (the blends, the tables, a
//   script's), is the sine, sample for sample;
// - the kernels are wave sample for sample: as a carrier, modulated, added
//   to a bus, and with feedback;
// - mki's own 2- and 3-operator feedback loops (DX7 algorithms 6 and 4,
//   through render) with a wave on each operator.
// Exit status 0 if all hold.

#include "synth.h"
#include "fm_op_kernel.h"
#include "EngineMkI.h"
#include "EngineOpl.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <algorithm>

static int s_nFailed = 0;

static void Check (bool bOK, const char *pWhat, double fError = -1)
{
	if (fError >= 0)
		printf ("%s: %s (largest difference %.2e)\n", bOK ? "ok" : "FAILED", pWhat, fError);
	else
		printf ("%s: %s\n", bOK ? "ok" : "FAILED", pWhat);
	if (!bOK)
		s_nFailed++;
}

// Wave w (0..7: W1..W8) at x (a cycle: 0..1), peak 1
static double Ideal (int w, double x)
{
	if (w >= 2 && x >= 0.5)
		return 0;
	if (w >= 4)
		x = fmod (2 * x, 1.0);
	double s = sin (2 * M_PI * x);
	if (w >= 6)
		s = fabs (s);
	if (w & 1)
		s = s * fabs (s);
	return s;
}

// The two engines, to test alike: a sample of wave w at phase (a cycle
// of 1 << 24) and level (0: full; Half: 6 dB down; Quiet: near silence)
struct Engine
{
	const char *pName;
	int nCycle;			// the phase's resolution: points a cycle
	int32_t nHalf, nQuiet;		// attenuations
	double fTolerance;		// of the shape, of the peak
	int32_t (*pWave) (uint8_t w, int32_t nPhase, int32_t nEnv);
	FmCore *pCore;
};

static int32_t MkiWave (uint8_t w, int32_t nPhase, int32_t nEnv) { return EngineMkI::wave (w, nPhase, nEnv); }
static int32_t OplWave (uint8_t w, int32_t nPhase, int32_t nEnv) { return EngineOpl::wave (w, nPhase >> 14, nEnv) << 14; }

static EngineMkI s_Mki;
static EngineOpl s_Opl;

// A block through compute_wave (pIn NULL: pure) or compute_fb_wave (pFb)
static void Kernel (Engine &e, uint8_t w, int32_t *pOut, const int32_t *pIn, int32_t nPhase, int32_t nFreq,
		    int32_t nGain, bool bAdd, int32_t *pFb = NULL, int32_t nShift = 0)
{
	if (e.pCore == &s_Mki) {
		if (pFb)
			s_Mki.compute_fb_wave (w, pOut, nPhase, nFreq, nGain, nGain, pFb, nShift, bAdd);
		else
			s_Mki.compute_wave (w, pOut, pIn, nPhase, nFreq, nGain, nGain, bAdd);
	} else {
		if (pFb)
			s_Opl.compute_fb_wave (w, pOut, nPhase, nFreq, nGain, nGain, pFb, nShift, bAdd);
		else
			s_Opl.compute_wave (w, pOut, pIn, nPhase, nFreq, nGain, nGain, bAdd);
	}
}

static void TestEngine (Engine &e)
{
	char what[160];
	const int32_t nStep = (1 << 24) / e.nCycle;
	double fPeak = 0;
	for (int k = 0; k < e.nCycle; k++)
		fPeak = std::max (fPeak, (double) abs (e.pWave (0, k * nStep, 0)));

	// the shapes, at full level and 6 dB down
	for (int w = 1; w <= FmOpKernel::MaxWave; w++) {
		double fErr = 0, fErrHalf = 0, fQuiet = 0;
		for (int k = 0; k < e.nCycle; k++) {
			int32_t nPhase = k * nStep + nStep / 2;
			double x = (k + 0.5) / e.nCycle;
			double y = e.pWave (w, nPhase, 0) / fPeak;
			fErr = std::max (fErr, fabs (y - Ideal (w, x)));
			double yh = e.pWave (w, nPhase, e.nHalf) / fPeak;
			fErrHalf = std::max (fErrHalf, fabs (yh - y / 2));
			fQuiet = std::max (fQuiet, fabs (e.pWave (w, nPhase, e.nQuiet) / fPeak));
		}
		snprintf (what, sizeof what, "%s W%d: its shape", e.pName, w + 1);
		Check (fErr < e.fTolerance, what, fErr);
		snprintf (what, sizeof what, "%s W%d: 6 dB down, half", e.pName, w + 1);
		Check (fErrHalf < 2.0 / 4096, what, fErrHalf);
		snprintf (what, sizeof what, "%s W%d: near silence, quiet", e.pName, w + 1);
		Check (fQuiet < 0.002, what, fQuiet);
	}

	// the sine, for W1 and the waves these engines have not
	static const uint8_t Sines[] = { 8, 9, 10, 16, 19, 64, 127 };
	bool bSame = true;
	for (uint8_t w : Sines)
		for (int k = 0; k < e.nCycle; k++)
			bSame = bSame && e.pWave (w, k * nStep, 100) == e.pWave (0, k * nStep, 100);
	snprintf (what, sizeof what, "%s: the blends, tables and scripts' waves are the sine", e.pName);
	Check (bSame, what);

	// the kernels: wave, sample for sample
	int32_t in[_N_], out[_N_], ref[_N_], bus[_N_];
	srand (1);
	for (int i = 0; i < _N_; i++) {
		in[i] = (rand () % (1 << 24)) - (1 << 23);
		bus[i] = (rand () % (1 << 24)) - (1 << 23);
	}
	const int32_t nPhase0 = 12345678, nFreq = 98765, nGain = 300;
	for (uint8_t w : { 0, 1, 2, 3, 4, 5, 6, 7, 9, 17 }) {
		bool bPure = true, bMod = true, bAdd = true, bFb = true;
		Kernel (e, w, out, NULL, nPhase0, nFreq, nGain, false);
		for (int i = 0; i < _N_; i++)
			bPure = bPure && out[i] == e.pWave (w, nPhase0 + i * nFreq, nGain);
		Kernel (e, w, out, in, nPhase0, nFreq, nGain, false);
		for (int i = 0; i < _N_; i++)
			bMod = bMod && out[i] == e.pWave (w, nPhase0 + i * nFreq + in[i], nGain);
		std::copy (bus, bus + _N_, out);
		Kernel (e, w, out, in, nPhase0, nFreq, nGain, true);
		for (int i = 0; i < _N_; i++)
			bAdd = bAdd && out[i] == bus[i] + e.pWave (w, nPhase0 + i * nFreq + in[i], nGain);
		for (int32_t nShift = 1; nShift <= 7; nShift++) {
			int32_t fb[2] = { 1 << 20, -(3 << 20) };
			int32_t y0 = fb[0], y = fb[1];
			Kernel (e, w, out, NULL, nPhase0, nFreq, nGain, false, fb, nShift);
			for (int i = 0; i < _N_; i++) {
				int32_t nScaled = (y0 + y) >> (nShift + 1);
				y0 = y;
				y = e.pWave (w, nPhase0 + i * nFreq + nScaled, nGain);
				ref[i] = y;
			}
			bFb = bFb && std::equal (out, out + _N_, ref) && fb[0] == y0 && fb[1] == y;
		}
		snprintf (what, sizeof what, "%s wave %d: the kernels (pure, modulated, added, feedback 1..7)", e.pName, w);
		Check (bPure && bMod && bAdd && bFb, what);
	}
}

// mki's loop of nOps operators (DX7 algorithm 4: 3, algorithm 6: 2) with
// feedback, through render, against the loop computed here with wave
static void TestMkiLoop (int nOps, const uint8_t *pWaves)
{
	const int32_t EnvMax = 1 << 14;
	FmOpParams params[6] = {};
	static const int32_t Gains[3] = { 200, 900, 50 };
	for (int k = 0; k < 6; k++) {
		params[k].level_in = 0;			// (silent: not rendered)
		params[k].freq = 50000 + 7919 * k;
		params[k].phase = 1000003 * k;
	}
	for (int k = 0; k < nOps; k++) {
		params[k].level_in = (EnvMax - Gains[k]) << 14;
		params[k].gain_out = Gains[k];
		params[k].wave = pWaves[k];
	}
	FmOpParams start[6];
	std::copy (params, params + 6, start);
	int32_t out[_N_] = {}, fb[2] = { 1 << 21, 1 << 20 };
	const int32_t nShift = 3;			// (feedback 5: 8 - 5)
	s_Mki.render (out, params, nOps == 3 ? 3 : 5, fb, nShift);

	int32_t y0 = 1 << 21, y = 1 << 20, ph[3], ref[_N_];
	int32_t nLoopShift = std::min (nShift + 2, 16);
	for (int k = 0; k < nOps; k++)
		ph[k] = start[k].phase;
	for (int i = 0; i < _N_; i++) {
		int32_t nScaled = (y0 + y) >> (nLoopShift + 1);
		y0 = y;
		y = EngineMkI::wave (pWaves[0], ph[0] + nScaled, Gains[0]);
		ph[0] += start[0].freq;
		for (int k = 1; k < nOps; k++) {
			y = EngineMkI::wave (pWaves[k], ph[k] + y, Gains[k]);
			ph[k] += start[k].freq;
		}
		ref[i] = y;
	}
	char what[160];
	snprintf (what, sizeof what, "mki: algorithm %d's %d-operator loop, waves %d %d %d", nOps == 3 ? 4 : 6, nOps,
		  pWaves[0], pWaves[1], nOps == 3 ? pWaves[2] : -1);
	Check (std::equal (out, out + _N_, ref) && fb[0] == y0 && fb[1] == y, what);
}

int main (void)
{
	Engine mki = { "mki", 4096, 1024, 16000, 0.002, MkiWave, &s_Mki };
	Engine opl = { "opl", 1024, 32, 500, 0.006, OplWave, &s_Opl };
	TestEngine (mki);
	TestEngine (opl);

	static const uint8_t Loops[][3] = { { 0, 0, 0 }, { 4, 0, 0 }, { 0, 1, 7 }, { 6, 2, 3 }, { 9, 5, 16 } };
	for (auto &w : Loops) {
		TestMkiLoop (2, w);
		TestMkiLoop (3, w);
	}

	printf ("%s\n", s_nFailed ? "FAILED" : "all passed");
	return s_nFailed ? 1 : 0;
}
