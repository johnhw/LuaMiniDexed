// tgsafe-test.cpp: what keeps a TG's sound safe (tgsafe-test.sh)
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
#include <atomic>
#include <algorithm>
#include <functional>
#include <thread>
#include "synthengine.h"
#include "tonegenerator.h"
#include "freqlut.h"

volatile unsigned g_nTraceMask = 0;
void TraceWrite (unsigned, const char *, ...) {}

static int s_nFailed = 0;
static void Check (bool bOK, const char *pWhat)
{
	printf ("%s: %s\n", bOK ? "ok" : "FAILED", pWhat);
	if (!bOK) s_nFailed++;
}

static const unsigned Frames = 128;

static dexed::CToneGenerator *Synth (CSynthEngine *pEngine, unsigned nTG)
{
	return static_cast<dexed::CToneGenerator *> (pEngine->GetTG (nTG));
}

// One operator, a sine held; or six in a row, bright
static void Voice (CSynthEngine *pEngine, unsigned nTG, uint8_t uchTranspose = 24)
{
	uint8_t V[156] = { 0 };
	for (unsigned op = 0; op < 6; op++)
	{
		const uint8_t Op[21] = { 99, 99, 99, 99, 99, 99, 99, 0, 0, 0, 0, 0, 0, 0, 0, 0,
					 (uint8_t) (op == 5 ? 99 : 0), 0, 1, 0, 7 };
		memcpy (V + 21 * op, Op, 21);
	}
	const uint8_t Rest[19] = { 99, 99, 99, 99, 50, 50, 50, 50, 0, 0, 0, 35, 0, 0, 0, 1, 0, 3, uchTranspose };
	memcpy (V + 126, Rest, 19);
	Synth (pEngine, nTG)->LoadVoice (V);
}

static CSynthEngine *Make (unsigned nTGs, unsigned nRate, unsigned nOver = 1)
{
	Freqlut::initDone = false;		// (each its own rate)
	CSynthEngine *pEngine = new CSynthEngine (nTGs, 16, nRate, Frames, 0, nOver);
	for (unsigned t = 0; t < nTGs; t++) Voice (pEngine, t);
	pEngine->SetMasterVolume (1.0f);
	return pEngine;
}

// Chunks: the output's peak and each TG's (inf if any sample is not finite)
struct TPeaks { float fOut, fTG[2]; };
static TPeaks Run (CSynthEngine *pEngine, unsigned nChunks)
{
	static float Out[2 * Frames];
	TPeaks P = { 0, { 0, 0 } };
	const unsigned nTGs = pEngine->GetToneGenerators ();
	auto Peak = [] (float &rTo, const float *p, unsigned n)
	{
		for (unsigned i = 0; i < n; i++) rTo = isfinite (p[i]) ? std::max (rTo, fabsf (p[i])) : INFINITY;
	};
	for (unsigned c = 0; c < nChunks; c++)
	{
		pEngine->BeginChunk (Frames);
		for (unsigned t = 0; t < nTGs; t++)
		{
			pEngine->RenderTG (t, Frames);
			Peak (P.fTG[t], pEngine->m_OutputLevel[t], Frames);
		}
		pEngine->MixStereo (Out, Frames, false);
		Peak (P.fOut, Out, 2 * Frames);
	}
	return P;
}

static void LowRates (void)
{
	for (unsigned nRate : { 22050u, 24000u, 32000u })
	{
		float fWorst = 0;
		for (int nCutoff = 70; nCutoff <= 98; nCutoff += 2)
			for (int nReso : { 0, 50, 99 })
			{
				CSynthEngine *pEngine = Make (1, nRate);
				pEngine->SetTGParam (TGParamCutoff, nCutoff, 0);
				pEngine->SetTGParam (TGParamResonance, nReso, 0);
				pEngine->KeyDown (60, 100, 0, 0);
				fWorst = std::max (fWorst, Run (pEngine, 100).fTG[0]);
				delete pEngine->m_pTG[0];	// (the engine itself: a little, left)
				if (pEngine->GetNotFinite () != 0) fWorst = INFINITY;
			}
		char What[80];
		snprintf (What, sizeof What, "%u Hz: the classic filter's loudest: %.3g", nRate, fWorst);
		Check (fWorst < 10, What);
	}
}

static void Damaged (void)
{
	static const struct { const char *pName; void (*pSet) (CSynthEngine *); void (*pHurt) (dexed::CToneGenerator *); } Cases[] =
	{
		{ "the DC filter", [] (CSynthEngine *) {},
		  [] (dexed::CToneGenerator *p) { p->fx.dc_od = NAN; } },
		{ "the DC filter (inf)", [] (CSynthEngine *) {},
		  [] (dexed::CToneGenerator *p) { p->fx.dc_id = INFINITY; } },
		{ "the classic filter", [] (CSynthEngine *p) { p->SetTGParam (TGParamCutoff, 80, 0); },
		  [] (dexed::CToneGenerator *p) { p->fx.s3 = NAN; } },
		{ "the ladder", [] (CSynthEngine *p) { p->SetTGParam (TGParamFilterMode, 2, 0); p->SetTGParam (TGParamCutoff, 80, 0); },
		  [] (dexed::CToneGenerator *p) { p->fx_nl.ns[2] = NAN; } },
		{ "the overdrive", [] (CSynthEngine *p) { p->SetTGParam (TGParamOverdrive, 20, 0); },
		  [] (dexed::CToneGenerator *p) { p->fx_drive.level = NAN; } },
		{ "the compressor's level", [] (CSynthEngine *p) { p->SetTGParam (TGParamCompressor, 1, 0); },
		  [] (dexed::CToneGenerator *p) { p->compressor->prev_level_lp_pow = NAN; } },
		{ "the compressor's gain", [] (CSynthEngine *p) { p->SetTGParam (TGParamCompressor, 1, 0); },
		  [] (dexed::CToneGenerator *p) { p->compressor->prev_gain_dB = NAN; } },
		{ "the compressor's high pass", [] (CSynthEngine *p) { p->SetTGParam (TGParamCompressor, 1, 0); },
		  [] (dexed::CToneGenerator *p) { p->compressor->hp_state[3] = NAN; } },
	};
	for (const auto &Case : Cases)
	{
		CSynthEngine *pEngine = Make (2, 48000);
		Case.pSet (pEngine);
		pEngine->KeyDown (60, 100, 0, 0);
		pEngine->KeyDown (64, 100, 1, 0);
		TPeaks Before = Run (pEngine, 100);
		Case.pHurt (Synth (pEngine, 0));
		TPeaks Hurt = Run (pEngine, 1);
		TPeaks After = Run (pEngine, 400);
		char What[120];
		snprintf (What, sizeof What, "a NaN in %s: the other TG plays on, the TG after a chunk (%g, %g; %g, %g)",
			  Case.pName, Hurt.fTG[0], Hurt.fTG[1], After.fTG[0], After.fTG[1]);
		Check (   Before.fTG[0] > 0.01f && Hurt.fTG[0] == 0 && Hurt.fTG[1] > 0.01f && Hurt.fOut > 0.01f
		       && After.fTG[0] > 0.01f && After.fTG[0] < 10 && After.fTG[1] > 0.01f && isfinite (After.fOut)
		       && pEngine->GetNotFinite () == 1 && pEngine->GetEffects ()->GetNotFinite () == 0, What);
	}
}

// A curve that is silent at the top of the keyboard, the voice transposed up
static void KeyCurve (void)
{
	int8_t Curve[128];
	for (int i = 0; i < 128; i++) Curve[i] = i < 40 ? 0 : -(i - 40);
	dx7_key_curve_set (1, Curve);
	float fPeak[2];
	for (unsigned i = 0; i < 2; i++)
	{
		CSynthEngine *pEngine = Make (1, 48000);
		Voice (pEngine, 0, i == 0 ? 24 : 36);
		uint8_t Ext[OP_EXT_SIZE] = { 0 };
		Ext[OP_EXT_KEY_CURVE] = 1;
		Synth (pEngine, 0)->setOpExt (0, Ext);
		pEngine->KeyDown (120, 100, 0, 0);
		fPeak[i] = Run (pEngine, 40).fTG[0];
	}
	char What[80];
	snprintf (What, sizeof What, "a key curve above note 127: %g, at 120 %g", fPeak[1], fPeak[0]);
	Check (fPeak[1] <= fPeak[0], What);
}

static void LongChunk (void)
{
	static float a[4096], b[4096];
	for (unsigned i = 0; i < 4096; i++) a[i] = b[i] = sinf (i * 0.05f);
	Compressor Whole (48000), Parts (48000);
	Whole.doCompression (a, 4096);
	Parts.doCompression (b, 2048);
	Parts.doCompression (b + 2048, 2048);
	Check (memcmp (a, b, sizeof a) == 0 && a[4000] != sinf (4000 * 0.05f), "the compressor on 4096 samples");
}

// The controllers' settings change while a TG renders: what they come to is never
// half made to one that has the TG's lock (the render); and a source's target set
// by core 0 stays as a curve moves its range
static void ControllersWhole (void)
{
	CSynthEngine *pEngine = Make (1, 48000);
	dexed::CToneGenerator *p = Synth (pEngine, 0);
	pEngine->SetTGParam (TGParamMWRange, 99, 0);
	pEngine->SetTGParam (TGParamMWAmplitude, 1, 0);
	pEngine->SetTGControl (0, CTG::ControlModWheel, 127);
	pEngine->SetTGControl (0, CTG::ControlRefresh, 0);
	Run (pEngine, 1);
	std::atomic<bool> bStop {false};
	unsigned nLooks = 0, nHalf = 0;
	std::thread Render ([&]
	{
		while (!bStop)
		{
			p->m_SpinLock.Acquire ();
			for (int i = 0; i < 20; i++)
			{
				const volatile ::Controllers &c = p->controllers;
				if (c.eg_mod != 127 || c.amp_mod == 0) nHalf++;
			}
			nLooks++;
			p->m_SpinLock.Release ();
		}
	});
	for (int i = 0; i < 1000000; i++) pEngine->SetTGParam (TGParamPortaTime, i % 100, 0);
	bStop = true;
	Render.join ();
	char What[120];
	snprintf (What, sizeof What, "the controllers, seen under the lock: half made in %u of %u looks", nHalf, nLooks);
	Check (nLooks > 0 && nHalf == 0, What);

	const int N = 20000;
	std::atomic<int> nGo {0}, nDone {0};
	unsigned nLost = 0;
	std::thread Curve ([&]
	{
		for (int i = 1; i <= N; i++)
		{
			while (nGo < i) std::this_thread::yield ();
			pEngine->ApplyCurve (CCurves::TargetTGParam, TGParamMWRange << 8, 50);
			nDone = i;
		}
	});
	for (int i = 1; i <= N; i++)
	{
		nGo = i;
		pEngine->SetTGParam (TGParamMWPitch, i & 1, 0);
		while (nDone < i) std::this_thread::yield ();
		if ((p->getModWheelTarget () & 1) != (i & 1)) nLost++;
	}
	Curve.join ();
	snprintf (What, sizeof What, "a target set as a curve moves the range: lost in %u of %d", nLost, N);
	Check (nLost == 0, What);
}

// A held note takes its operator's frequency from the extension, and back from the voice
static void Extension (void)
{
	CSynthEngine *pEngine = Make (1, 48000);
	pEngine->KeyDown (60, 100, 0, 0);
	auto Crossings = [&]
	{
		unsigned n = 0;
		float fLast = 0;
		for (unsigned c = 0; c < 200; c++)
		{
			Run (pEngine, 1);
			for (unsigned i = 0; i < Frames; i++)
			{
				const float f = pEngine->m_OutputLevel[0][i];
				if (fLast < 0 && f >= 0) n++;
				fLast = f;
			}
		}
		return n;
	};
	uint8_t Ext[OP_EXT_SIZE] = { 0 };
	const unsigned nPlain = Crossings ();
	Ext[OP_EXT_FREQ_SYSTEM] = 1; Ext[OP_EXT_TX_COARSE] = 8;
	Synth (pEngine, 0)->setOpExt (0, Ext);
	const unsigned nTX = Crossings ();
	Ext[OP_EXT_FREQ_SYSTEM] = 0;
	Synth (pEngine, 0)->setOpExt (0, Ext);
	const unsigned nBack = Crossings ();
	char What[120];
	snprintf (What, sizeof What, "a held note takes a TX81Z ratio, and the DX7's back (%u, %u, %u periods)", nPlain, nTX, nBack);
	Check (nTX > nPlain + 20 && nBack + 1 >= nPlain && nBack <= nPlain + 1, What);
}

// The compressor on and off, and another filter, output and slope: none clicks under a held sine. The bend of
// the sound (its second difference) is next to none for a low sine; a fade of 256 frames begins and ends with 0.004
// of the peak at most, and a switch at once has far more
static void Switches (void)
{
	static const struct { const char *pName; unsigned nParam; int nFrom, nTo; } Cases[] =
	{
		{ "the compressor", TGParamCompressor, 0, 1 },
		{ "the filter's mode, to the SVF", TGParamFilterMode, 0, 1 },
		{ "the filter's mode, to the ladder", TGParamFilterMode, 0, 2 },
		{ "the SVF's output", TGParamFilterOutput, 0, 2 },
		{ "the ladder's slope", TGParamFilterPoles, 4, 1 },
	};
	for (unsigned nOver : { 1u, 2u })
		for (const auto &r : Cases)
		{
			CSynthEngine *pEngine = Make (1, 48000, nOver);
			Voice (pEngine, 0, 12);			// (an octave down)
			const int nMode = r.nParam == TGParamFilterOutput ? 1 : r.nParam == TGParamFilterPoles ? 2 : 0;
			pEngine->SetTGParam (TGParamFilterMode, nMode, 0);
			pEngine->SetTGParam (TGParamCompressor, 0, 0);
			pEngine->SetTGParam (TGParamCompressorThreshold, -30, 0);
			pEngine->SetTGParam (TGParamCutoff, 75, 0);
			pEngine->SetTGParam (r.nParam, r.nFrom, 0);
			pEngine->KeyDown (48, 100, 0, 0);
			Run (pEngine, 200);
			float a = 0, b = 0, fBend = 0, fPeak = 0;
			unsigned nSeen = 0;
			auto Listen = [&] (unsigned nChunks)
			{
				for (unsigned c = 0; c < nChunks; c++)
				{
					Run (pEngine, 1);
					for (unsigned i = 0; i < Frames; i++, nSeen++)
					{
						const float x = pEngine->m_OutputLevel[0][i];
						if (nSeen >= 2) fBend = std::max (fBend, fabsf (x - 2 * a + b));
						fPeak = std::max (fPeak, fabsf (x));
						b = a; a = x;
					}
				}
			};
			Listen (50);
			const float fQuiet = fBend / fPeak;
			fBend = 0;
			for (unsigned i = 0; i < 6; i++)
			{
				pEngine->SetTGParam (r.nParam, i % 2 == 0 ? r.nTo : r.nFrom, 0);
				Listen (23);
			}
			char What[120];
			snprintf (What, sizeof What, "%s, switched at %ux, does not click: a bend of %.2g of the peak, %.2g before",
				  r.pName, nOver, fBend / fPeak, fQuiet);
			Check (fPeak > 0.01f && fBend / fPeak < 0.01f, What);
			delete pEngine->m_pTG[0];
		}
}

int main (void)
{
	Switches ();
	LowRates ();
	Damaged ();
	KeyCurve ();
	ControllersWhole ();
	Extension ();
	LongChunk ();
	printf (s_nFailed ? "tgsafe: %d FAILED\n" : "tgsafe: all passed\n", s_nFailed);
	return s_nFailed ? 1 : 0;
}
