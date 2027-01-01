// The core sampler (sampler-test.sh): the loader (a file read in steps, its memory given back,
// damaged files, no memory), and the sound: against upstream's TinySoundFont, and what is ours.
//	sampler-test names			the parameters' names
//	sampler-test play FONT < voices		renders voices (RENDER in sampler-test.sh)
//	sampler-test loop FONT...		each one's first voice sounds on past its sample's end (lastloop.py's)
//	sampler-test FONT [N]			the test, with N damaged files
#include "tsfsynth.h"		// (to look inside)
#include "font.h"
#include "tonegenerator.h"
using namespace sampler;
namespace sampler { extern const TCoreInfo Info; }
#include "../cores/everycore.h"
#include "../cores/tonesettings.h"
#include "tgparam.h"
#include "arena.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <complex>
#include <string>
#include <vector>

void *UpstreamLoad (const void *p, int n);
int UpstreamPresets (void *f);
void UpstreamNote (void *f, int nPreset, int nKey, float fV);
void UpstreamOff (void *f);
void UpstreamRender (void *f, float *p, int n);
void UpstreamLowpass (double fQInv, float fFc, float *p, int n);

const uint8_t *ff_file = 0;
uint32_t ff_size = 0, ff_fail_at = ~0u;
int ff_open_files = 0;
extern "C" const uint8_t BuiltinFont[], BuiltinFontEnd[];

typedef std::vector<uint8_t> File;
typedef std::vector<float> Sound;
static int s_nFailed = 0;
static void Check (bool bOK, const char *pWhat, double fGot = 0)
{
	printf ("%s: %s (%g)\n", bOK ? "ok" : "FAILED", pWhat, fGot);
	if (!bOK) s_nFailed++;
}

static double RMS (const Sound &rX, size_t nFrom = 0, size_t nTo = ~(size_t) 0)
{
	double f = 0;
	if (nTo > rX.size ()) nTo = rX.size ();
	for (size_t i = nFrom; i < nTo; i++) f += rX[i] * rX[i];
	return sqrt (f / (nTo - nFrom));
}
static double Decibels (double f)	{ return 20 * log10 (f + 1e-12); }

struct TStereo { Sound L, R; };
static void Play (CToneGenerator &rTG, TStereo &rTo, unsigned nFrames)
{
	float B[256];
	for (unsigned n = 0; n < nFrames; n += 128)
	{
		rTG.Render (B, 128);
		rTo.L.insert (rTo.L.end (), B, B + 128);
		rTo.R.insert (rTo.R.end (), B + 128, B + 256);
	}
}

// A file loaded as the kernel does: its number, or 0
static unsigned Load (const File &rFile)
{
	ff_file = rFile.data (), ff_size = rFile.size ();
	const unsigned n = CFont::Open ("x");
	if (n == 0) return 0;
	for (float f = 0; f < 1;)
	{
		f = CFont::Step (n, 65536);
		if (f < 0) { CFont::Close (n); return 0; }
	}
	return n;
}

// How far a sound is from a sine of fHz, dB: the best sine taken out of it
static double Residue (const Sound &rX, double fHz)
{
	double c = 0, s = 0, e = 0;
	const size_t N = rX.size ();
	std::vector<double> W (N);
	double fW = 0;
	for (size_t i = 0; i < N; i++) W[i] = .5 - .5 * cos (2 * M_PI * i / N), fW += W[i] * W[i];
	for (size_t i = 0; i < N; i++) c += W[i] * W[i] * rX[i] * cos (2 * M_PI * fHz * i / 48000), s += W[i] * W[i] * rX[i] * sin (2 * M_PI * fHz * i / 48000);
	c *= 2 / fW, s *= 2 / fW;
	for (size_t i = 0; i < N; i++)
	{
		const double d = W[i] * (rX[i] - c * cos (2 * M_PI * fHz * i / 48000) - s * sin (2 * M_PI * fHz * i / 48000));
		e += d * d;
	}
	return 10 * log10 (e / (0.5 * (c * c + s * s) * fW));
}

static uint32_t s_nRandom = 1;
static unsigned Random (unsigned n)	{ s_nRandom = s_nRandom * 1664525 + 1013904223; return (s_nRandom >> 8) % n; }

// Fonts whose sample loops: a second and more of it, and as loud as at first
static int LoopsOf (int nFiles, char **ppPath)
{
	const size_t nArena = 16 << 20;
	CArena::Large ().Setup (aligned_alloc (4096, nArena), nArena);
	for (; nFiles-- > 0; ppPath++)
	{
		FILE *p = fopen (*ppPath, "rb");
		File F (1 << 20);
		F.resize (p != 0 ? fread (F.data (), 1, F.size (), p) : 0);
		if (p != 0) fclose (p);
		const unsigned n = Load (F);
		CToneGenerator TG ({ 32, 48000 });
		TG.SetVoiceParam (ParamFontFile, n);
		TG.keydown (69, 127);
		TStereo X;
		Play (TG, X, 72000);
		const double fFirst = RMS (X.L, 960, 4320), fLast = RMS (X.L, 60000);
		Check (n > 0 && fFirst > 0.01 && fabs (Decibels (fLast / fFirst)) < 0.5, "a loop to the sample's last frame goes on, dB", Decibels (fLast / fFirst));
	}
	return s_nFailed != 0;
}

// The quick ways (tsf-quick.diff) against the plain ones, to the bit: a block read many samples at a time against one at
// a time, through loops and ends of every kind; and powers that are kept against worked out each time
static unsigned Any (unsigned nMost)
{
	static unsigned nSeed = 11;
	nSeed = nSeed * 1103515245 + 12345;
	return (nSeed >> 8) % nMost;
}
static void Quick (void)
{
	const unsigned N = 3000;
	static short Samples[N + 1];
	for (short &r : Samples) r = Any (8) == 0 ? (Any (2) ? 32767 : -32768) : (int) Any (65536) - 32768;
	bool bRead = true, bKept = true;
	unsigned nWraps = 0, nEnds = 0;
	for (unsigned nCase = 0; nCase < 6000; nCase++)
	{
		struct tsf_region Region = { 0 };
		struct tsf_voice x = { 0 };
		x.region = &Region;
		Region.end = 1 + Any (N);
		x.sourceSamplePosition = Any (Region.end) / (Any (2) ? 1.0 : 3.0);
		if (Any (3) != 0 && Region.end > 3)
		{
			x.loopStart = Any (Region.end - 1);
			x.loopEnd = Any (4) == 0 ? Region.end : x.loopStart + 1 + Any (Any (2) ? 5 : Region.end - x.loopStart);
			if (x.loopEnd > Region.end) x.loopEnd = Region.end;
		}
		struct tsf_voice y = x;
		const double fRatio = Any (6) == 0 ? 1 : Any (6) == 0 ? Any (5000) : pow (2, (Any (6000) - 3000.0) / 1000);
		for (unsigned nBlock = 0; nBlock < 12; nBlock++)
		{
			const int n = Any (3) ? 64 : 1 + Any (64);
			float Got[64], Want[64];
			const int nGot = tsf_voice_read (Samples, &x, fRatio, Got, n);
			int nWant = 0;
			while (nWant < n && tsf_voice_read (Samples, &y, fRatio, Want + nWant, 1) == 1) nWant++;
			bRead = bRead && nGot == nWant && memcmp (Got, Want, nGot * sizeof (float)) == 0
				&& x.sourceSamplePosition == y.sourceSamplePosition && x.looped == y.looped;
			if (nGot < n) { nEnds++; break; }
		}
		nWraps += x.looped;
	}
	for (unsigned nCase = 0; nCase < 500; nCase++)
	{
		struct tsf_envelope P = { 0, Any (100) / 1e4f, Any (100) / 1e4f, Any (100) / 200.0f, Any (100) / 100.0f, Any (100) / 500.0f, 0, 0 };
		struct tsf_voice_envelope x, y;
		tsf_voice_envelope_setup (&x, &P, 60, 100, nCase & 1, 48000);
		tsf_voice_envelope_setup (&y, &P, 60, 100, nCase & 1, 48000);
		for (unsigned nBlock = 0; nBlock < 300; nBlock++)
		{
			const int n = Any (20) ? 64 : 1 + Any (63);
			if (nBlock == 200) for (struct tsf_voice_envelope *p : { &x, &y }) tsf_voice_envelope_nextsegment (p, TSF_SEGMENT_SUSTAIN, 48000);
			tsf_unknown (&y.factor), y.factorSamples = 0;
			tsf_voice_envelope_process (&x, n, 48000);
			tsf_voice_envelope_process (&y, n, 48000);
			bKept = bKept && x.level == y.level && x.segment == y.segment;
		}
	}
	Check (bRead && nWraps > 1000 && nEnds > 500, "read many at a time: the same samples as one at a time", nWraps);
	Check (bKept, "an envelope's power kept: the same levels");
}

// Up to four voices at once (the quick filters and mix) against each alone the plain way, which the interleaved output has
static void Four (void)
{
	const unsigned N = 2000;
	static short Samples[N + 1];
	for (short &r : Samples) r = (int) Any (65536) - 32768;
	bool bSame = true;
	unsigned nEnded = 0;
	for (unsigned nCase = 0; nCase < 3000; nCase++)
	{
		tsf Quick, Plain;
		memset (&Quick, 0, sizeof Quick);
		Quick.fontSamples = Samples, Quick.outSampleRate = 48000, Quick.outputmode = TSF_STEREO_UNWEAVED;
		Plain = Quick, Plain.outputmode = TSF_STEREO_INTERLEAVED;
		const int nVoices = 1 + Any (4);
		struct tsf_region Region[4];
		struct tsf_voice x[4], y[4], *pX[4];
		tsf *pQuick[4] = { &Quick, &Quick, &Quick, &Quick };
		for (int k = 0; k < nVoices; k++)
		{
			struct tsf_region &r = Region[k];
			memset (&r, 0, sizeof r);
			r.offset = Any (N - 10), r.end = r.offset + 5 + Any (N - r.offset - 5);
			r.loop_mode = Any (3), r.loop_start = r.offset + Any (r.end - r.offset), r.loop_end = r.loop_start + Any (r.end - r.loop_start + 1);
			r.sample_rate = 44100, r.pitch_keycenter = 60, r.pitch_keytrack = 100, r.pan = Any (101) / 100.0f - 0.5f;
			r.initialFilterFc = Any (3) ? 3000 + Any (10000) : 13600, r.initialFilterQ = Any (300);
			r.ampenv.attack = Any (3) / 100.0f, r.ampenv.sustain = 0.8f, r.ampenv.release = 0.01f, r.modenv.decay = 0.1f;
			if (Any (3) == 0) r.modEnvToFilterFc = (int) Any (6000) - 3000;
			if (Any (3) == 0) r.vibLfoToPitch = Any (200), r.freqVibLFO = 1000;
			if (Any (3) == 0) r.modLfoToVolume = Any (100), r.modLfoToFilterFc = Any (2000), r.freqModLFO = 2000;
			memset (&x[k], 0, sizeof x[k]);
			tsf_voice_start (&Quick, &x[k], &r, 40 + Any (50), 1, 100);
			y[k] = x[k], pX[k] = &x[k];
		}
		for (unsigned nChunk = 0; nChunk < 6; nChunk++)
		{
			const int n = 64 * (1 + Any (3));
			float Got[384] = { 0 }, Want[384] = { 0 };
			int nOn = 0;
			for (int k = 0; k < nVoices; k++) if (x[k].playingPreset >= 0) pX[nOn++] = &x[k];
			if (nOn == 0) break;
			tsf_voices_render (pQuick, pX, nOn, Got, n);
			for (int k = 0; k < nVoices; k++)
			{
				if (y[k].playingPreset >= 0) tsf_voice_render (&Plain, &y[k], Want, n);
				bSame = bSame && x[k].playingPreset == y[k].playingPreset;
				nEnded += y[k].playingPreset < 0;
				if (nChunk == 2 && x[k].playingPreset >= 0) tsf_voice_end (&Quick, &x[k]), tsf_voice_end (&Quick, &y[k]);
				x[k].move.filterFc = y[k].move.filterFc = (float) Any (2000) - 1000;
				x[k].move.gain = y[k].move.gain = Any (100) / 100.0f;
			}
			for (int i = 0; i < n; i++) bSame = bSame && Got[i] == Want[2 * i] && Got[n + i] == Want[2 * i + 1];
		}
	}
	Check (bSame && nEnded > 500, "one to four voices at once: the same samples as one after another", nEnded);
}

// Fonts made of WAV files: what waves.lua wrote down of wavfont.lua's calls, for waves.py's files
static File Read (const std::string &rPath)
{
	File F;
	if (FILE *f = fopen (rPath.c_str (), "rb"))
	{
		uint8_t B[65536];
		for (size_t n; (n = fread (B, 1, sizeof B, f)) > 0;) F.insert (F.end (), B, B + n);
		fclose (f);
	}
	return F;
}
static unsigned Make (const std::string &rName)
{
	static std::vector<File> Parts;			// (one is read while it is in ff_file)
	const unsigned n = CFont::New ();
	FILE *f = fopen ((rName + ".parts").c_str (), "r");
	char Line[2000], Path[1500];
	while (f != 0 && fgets (Line, sizeof Line, f))
	{
		unsigned nAt, nFrames, nFormat, nChannels, nHole;
		int nTo, nToRight, nReversed;
		if (sscanf (Line, "image %u %u", &nAt, &nHole) == 2)
		{
			const File Image = Read (rName + ".image");
			if (!CFont::Image (n, Image.data (), Image.size (), nAt, nHole)) { Check (false, CFont::GetError ()); break; }
		}
		else if (sscanf (Line, "part %u %u %u %u %d %d %d %1400[^\n]", &nAt, &nFrames, &nFormat, &nChannels, &nTo, &nToRight, &nReversed, Path) == 8)
		{
			Parts.push_back (Read (Path));
			ff_file = Parts.back ().data (), ff_size = Parts.back ().size ();
			if (!CFont::Part (n, Path, { nAt, nFrames, nFormat, nChannels, nTo, nToRight, nReversed != 0 })) { Check (false, CFont::GetError ()); break; }
			Check (!CFont::Made (n), "a font is not ready with a part to come");
			for (float fDone = 0; fDone < 1;)
			{
				fDone = CFont::Step (n, 5000);
				if (fDone < 0) { Check (false, CFont::GetError ()); break; }
			}
		}
	}
	if (f != 0) fclose (f);
	Check (CFont::Made (n) && CFont::IsReady (n), rName.c_str ());
	return n;
}
static int Waves (const std::string &rDir)
{
	const size_t nArena = 64 << 20;
	CArena &rArena = CArena::Large ();
	rArena.Setup (aligned_alloc (4096, nArena), nArena);
	const size_t nFree = rArena.GetFree ();
	CToneGenerator TG ({ 32, 48000 });
	TPlaying ().Apply (&TG);
	TG.SetGain (1);
	// (a key's sound: a voice of the font, moved by what Set gives)
	auto Key = [&] (unsigned nFont, int nKey, unsigned nFrames, std::vector<std::pair<unsigned, float>> Set = {}, unsigned nHeld = ~0u)
	{
		float V[CToneGenerator::VoiceParams] = { 0 };
		V[ParamFontFile] = nFont, V[ParamWidth] = V[ParamSampleFinish] = 100;
		for (auto &r : Set) V[r.first] = r.second;
		TG.ClearSound ();
		TG.LoadVoiceParams (V);
		TStereo X;
		TG.Render (std::vector<float> (256).data (), 128);	// (the gain is there)
		TG.keydown (nKey, 127);
		if (nHeld < nFrames) { Play (TG, X, nHeld); TG.keyup (nKey); nFrames -= nHeld; }
		Play (TG, X, nFrames);
		return X;
	};
	auto Hz = [] (const Sound &X, unsigned nFrom, unsigned nTo)		// (rising zeros, each between two samples)
	{
		double fFirst = -1, fLast = -1;
		int n = -1;
		for (unsigned i = nFrom + 1; i < nTo; i++)
		{
			if (X[i - 1] >= 0 || X[i] < 0) continue;
			fLast = i - X[i] / (double) (X[i] - X[i - 1]);
			if (n++ < 0) fFirst = fLast;
		}
		return n > 0 ? 48000.0 * n / (fLast - fFirst) : 0;
	};
	const double C3 = 261.6255653, Level = 0.4 * 1.41421356 * 0.5 / sqrt (2);	// (a sine of 0.5, on a side: rms)
	char Text[200];
	for (const char *p : { "form8", "form16", "form24", "form32", "formfloat" })
	{
		const unsigned n = Make (rDir + p);
		const TStereo X = Key (n, 60, 12000);
		const double l = RMS (X.L, 1000, 11000) / Level, r = RMS (X.R, 1000, 11000) / Level, f = Hz (X.L, 1000, 11000);
		snprintf (Text, sizeof Text, "%s: its sides %.3f and %.3f, at Hz", p, l, r);
		Check (fabs (l - 1) < 0.02 && fabs (r - 0.5) < 0.02 && fabs (f - C3) < 0.1, Text, f);
		Check (Residue (X.L, C3) < (p[4] == '8' ? -35 : -60), "and what is beside the sine, dB", Residue (X.L, C3));
		CToneGenerator::ClearFonts ();
		CFont::Close (n);
	}
	{
		const unsigned n = Make (rDir + "mono"), nCut = Make (rDir + "cut"), nFast = Make (rDir + "fast");
		TStereo X = Key (n, 72, 9000);
		Check (fabs (Hz (X.L, 1000, 8000) - 2 * C3) < 0.2 && X.L == X.R, "mono, an octave up: Hz", Hz (X.L, 1000, 8000));
		Check (fabs (RMS (X.L, 1000, 8000) / Level - 0.7071) < 0.02, "in the middle each side has 0.71 of it", RMS (X.L, 1000, 8000) / Level);
		X = Key (n, 60, 30000);
		Check (RMS (X.L, 23000, 23900) > 0.1 && RMS (X.L, 24200, 30000) == 0, "it ends with its file");
		X = Key (n, 60, 24000, {}, 6400);
		Check (RMS (X.L, 10000, 20000) < 1e-3, "and when its key goes up", RMS (X.L, 10000, 20000));
		X = Key (n, 60, 24000, { { ParamSampleOneShot, 1 } }, 6400);
		Check (RMS (X.L, 10000, 20000) > 0.1, "but for To Its End", RMS (X.L, 10000, 20000));
		X = Key (n, 60, 60000, { { ParamSampleOneShot, 1 }, { ParamSampleLoop, 1 } }, 48000);
		Check (RMS (X.L, 40000, 47000) > 0.1 && RMS (X.L, 55000, 60000) < 1e-3, "a loop of all of it goes on till its key is up");
		X = Key (nCut, 60, 24000);
		Check (RMS (X.L, 10000, 11900) > 0.1 && RMS (X.L, 12100, 24000) == 0, "a file cut short has what there is");
		X = Key (nFast, 60, 9000);
		Check (fabs (Hz (X.L, 1000, 8000) - C3) < 0.1, "a file of 96 kHz: Hz", Hz (X.L, 1000, 8000));
		CToneGenerator::ClearFonts ();
		for (unsigned k : { n, nCut, nFast }) CFont::Close (k);
	}
	{
		const unsigned n = Make (rDir + "looped");
		TStereo X = Key (n, 83, 48000);
		Check (fabs (Hz (X.L, 1000, 47000) - 1000) < 0.05 && Residue (X.L, 1000) < -50, "the file's own loop and key: Hz", Hz (X.L, 1000, 47000));
		X = Key (n, 83, 24000, { { ParamSampleLoop, 2 } });
		Check (RMS (X.L, 5000, 24000) == 0, "and with Loop off");
		static const struct { const char *pName; int nKey; double fHz; const char *pWhat; } Roots[] = {
			{ "root1", 83, 1000, "SFZ: pitch_keycenter=sample, over its group's" }, { "root2", 83, 1000, "SFZ: ... a group's, over all's" },
			{ "root3", 71, 1000, "SFZ: ... a number, over its group's sample" }, { "root4", 60, C3, "SFZ: ... and a file that says none" } };
		for (const auto &r : Roots)
		{
			const unsigned nRoot = Make (rDir + r.pName);
			X = Key (nRoot, r.nKey, 24000);
			Check (fabs (Hz (X.L, 1000, 20000) - r.fHz) < 0.5, r.pWhat, Hz (X.L, 1000, 20000));
			CToneGenerator::ClearFonts ();
			CFont::Close (nRoot);
		}
		CToneGenerator::ClearFonts ();
		CFont::Close (n);
	}
	{
		const unsigned n = Make (rDir + "steps"), nBack = Make (rDir + "backwards");
		auto Steps = [&] (const TStereo &X, std::vector<int> Want, const char *pWhat)
		{
			bool bOK = true;
			for (size_t i = 0; i < Want.size (); i++)
			{
				const int nIs = (int) lround (X.L[4800 * i + 2400] / (0.4 * 0.1));
				if (nIs != Want[i]) bOK = false, printf ("step %zu: %d, not %d\n", i, nIs, Want[i]);
			}
			Check (bOK, pWhat);
		};
		Steps (Key (n, 60, 30000), { 1, 2, 3, 4, 5, 0 }, "a file in steps");
		Steps (Key (nBack, 60, 30000), { 5, 4, 3, 2, 1, 0 }, "backwards");
		Steps (Key (n, 60, 30000, { { ParamSampleStart, 40 } }), { 3, 4, 5, 0 }, "from Start");
		Steps (Key (n, 60, 30000, { { ParamSampleStart, 20 }, { ParamSampleFinish, 60 } }), { 2, 3, 0 }, "to End");
		Steps (Key (n, 60, 36000, { { ParamSampleStart, 20 }, { ParamSampleFinish, 60 }, { ParamSampleLoop, 1 } }), { 2, 3, 2, 3, 2, 3 }, "round and round");
		Key (n, 60, 3000, { { ParamSampleStart, 99 }, { ParamSampleFinish, 1 }, { ParamSampleLoop, 1 } });
		Key (n, 127, 3000, { { ParamSampleStart, NAN }, { ParamSampleFinish, NAN }, { ParamSampleLoop, 9 } });
		Check (true, "an End before its Start");
		CToneGenerator::ClearFonts ();
		const unsigned nLoop = Make (rDir + "loopsteps");		// (its second and third step)
		Steps (Key (nLoop, 60, 30000), { 1, 2, 3, 2, 3, 2 }, "a file's loop");
		Steps (Key (nLoop, 60, 30000, { { ParamSampleStart, 20 } }), { 2, 3, 2, 3, 2, 3 }, "from where its loop starts");
		Steps (Key (nLoop, 60, 30000, { { ParamSampleFinish, 60 } }), { 1, 2, 3, 2, 3, 2 }, "to where its loop ends");
		Steps (Key (nLoop, 60, 30000, { { ParamSampleStart, 40 } }), { 3, 4, 5, 0, 0, 0 }, "from inside its loop: nothing before Start is heard");
		Steps (Key (nLoop, 60, 30000, { { ParamSampleStart, 80 } }), { 5, 0, 0, 0 }, "from after its loop");
		Steps (Key (nLoop, 60, 30000, { { ParamSampleFinish, 40 } }), { 1, 2, 0, 0 }, "to inside its loop");
		Steps (Key (nLoop, 60, 30000, { { ParamSampleFinish, 20 } }), { 1, 0, 0 }, "to before its loop");
		Steps (Key (nLoop, 60, 30000, { { ParamSampleStart, 40 }, { ParamSampleLoop, 1 } }), { 3, 4, 5, 3, 4, 5 }, "Loop on, from inside it");
		Steps (Key (nLoop, 60, 30000, { { ParamSampleLoop, 2 } }), { 1, 2, 3, 4, 5, 0 }, "Loop off");
		CToneGenerator::ClearFonts ();
		CFont::Close (nLoop);
		CFont::Close (n), CFont::Close (nBack);
	}
	{
		const unsigned n = Make (rDir + "kit"), nTuned = Make (rDir + "tuned");
		for (int k = 0; k < 5; k++)
		{
			const TStereo X = Key (n, 36 + k, 14000, {}, 640);
			snprintf (Text, sizeof Text, "a kit's key %d, let go at once: to its end, Hz", 36 + k);
			Check (fabs (Hz (X.L, 1000, 13000) - (200 + 100 * k)) < 0.5, Text, Hz (X.L, 1000, 13000));
		}
		Check (RMS (Key (n, 41, 3000).L) == 0 && RMS (Key (n, 35, 3000).L) == 0, "and the others are silent");
		TStereo X = Key (n, 39, 1280);
		TG.keydown (38, 127);
		X = TStereo ();
		Play (TG, X, 4800);
		Check (fabs (Hz (X.L, 1500, 4500) - 400) < 1, "the closed hi-hat ends the open one: Hz", Hz (X.L, 1500, 4500));
		for (int nKey : { 40, 48, 60, 61, 72 })
		{
			X = Key (nTuned, nKey, 7000);
			const double fWant = C3 * exp2 ((nKey - 60) / 12.0), fLevel = RMS (X.L, 1000, 6000) / Level / 0.7071;
			snprintf (Text, sizeof Text, "an instrument's key %d, from the nearer file (%.2f): Hz", nKey, fLevel);
			Check (fabs (Hz (X.L, 1000, 6000) / fWant - 1) < 0.001 && fabs (fLevel - (nKey > 60 ? 0.5 : 1)) < 0.03, Text, Hz (X.L, 1000, 6000));
		}
		CToneGenerator::ClearFonts ();
		CFont::Close (n), CFont::Close (nTuned);
	}
	{
		// An SFZ file (waves.lua's rig.sfz): notes in turn and by chance, layers, groups, what each region says of itself
		const unsigned n = Make (rDir + "rig");
		auto Heard = [&] (int nKey) { return Hz (Key (n, nKey, 6000).L, 1000, 5500); };
		bool bOK = true;
		for (unsigned i = 0; i < 9; i++) bOK = bOK && fabs (Heard (36) - (const double[]) { 200, 300, 600 }[i % 3]) < 0.5;
		Check (bOK, "SFZ: round robin, one after another");
		unsigned nCount[2] = { 0, 0 };
		for (unsigned i = 0; i < 100; i++)
		{
			const double f = Heard (38);
			nCount[f > 250]++;
			bOK = bOK && (fabs (f - 200) < 0.5 || fabs (f - 300) < 0.5);
		}
		Check (bOK && nCount[0] > 30 && nCount[1] > 30, "by chance one of two, never both", nCount[0]);
		auto Soft = [&] (int nKey, int nVelocity)	// (Key's, at another velocity; the voice's own Velocity is there)
		{
			Key (n, nKey, 0, { { ParamVelocity, 99 } });
			TG.ClearSound ();
			TStereo X;
			TG.keydown (nKey, nVelocity);
			Play (TG, X, 6000);
			return X;
		};
		const double fFull = Level * 0.7071;
		TStereo X = Soft (40, 20);
		Check (fabs (Hz (X.L, 1000, 5500) - 200) < 0.5 && fabs (RMS (X.L, 1000, 5500) / fFull - 1) < 0.03, "a soft layer, as loud at any velocity", RMS (X.L, 1000, 5500) / fFull);
		X = Soft (40, 100);
		const double fWant = pow (10, 0.3) * 100 * 100 / (127.0 * 127);
		Check (fabs (Hz (X.L, 1000, 5500) - 300) < 0.5 && fabs (RMS (X.L, 1000, 5500) / fFull / fWant - 1) < 0.03, "a hard one, 6 dB up", RMS (X.L, 1000, 5500) / fFull);
		Key (n, 46, 1280);
		TG.keydown (42, 127);
		X = TStereo ();
		Play (TG, X, 4800);
		Check (fabs (Hz (X.L, 1500, 4500) - 400) < 1, "off_by: the closed hi-hat ends the open one: Hz", Hz (X.L, 1500, 4500));
		Key (n, 42, 1280);
		TG.keydown (46, 127);
		X = TStereo ();
		Play (TG, X, 4800);
		Check (fabs (RMS (X.L, 1500, 4500) / fFull - sqrt (2)) < 0.05, "and the open one leaves it alone", RMS (X.L, 1500, 4500) / fFull);
		Check (RMS (Key (n, 47, 3000).L) == 0 && RMS (Key (n, 48, 3000).L) > 0.1, "what a pedal, a switch or a key let go would choose is not played; what is so at rest is");
		Check (fabs (Heard (72 - 12) - 2 * C3) < 0.2 && RMS (Key (n, 59, 3000).L) == 0, "keys by name, transposed: Hz", Heard (60));
		auto Steps = [&] (int nKey, std::vector<int> Want)
		{
			X = Key (n, nKey, 30000);
			bool bIs = true;
			for (size_t i = 0; i < Want.size (); i++) bIs = bIs && lround (X.L[4800 * i + 2400] / (0.4 * 0.1)) == Want[i];
			return bIs;
		};
		Check (Steps (90, { 2, 3, 0 }), "from offset to end");
		Check (Steps (92, { 1, 2, 2, 2, 2 }), "the region's own loop");
		X = Key (n, 94, 6000);
		Check (RMS (X.L, 1000, 5500) < 1e-5 && RMS (X.R, 1000, 5500) > 0.05, "two sides, panned to one");
		X = Key (n, 95, 6000);
		Check (RMS (X.L, 3000, 5500) / fFull < 0.1, "a filter and an envelope", RMS (X.L, 3000, 5500) / fFull);
		CToneGenerator::ClearFonts ();
		CFont::Close (n);
		for (unsigned i = 0; i < 20; i++)		// (damaged ones: whatever they say, played)
		{
			const unsigned k = Make (rDir + "hurt" + std::to_string (i));
			for (int nKey = 20; nKey < 100; nKey += 3) Key (k, nKey, 300);
			CToneGenerator::ClearFonts ();
			CFont::Close (k);
		}
	}
	// What cannot be: parts outside it, a card's error, one given up half way, no memory
	{
		const unsigned n = CFont::New ();
		const File Image = Read (rDir + "mono.image"), Mono = Read (rDir + "mono.wav");
		unsigned nAt = 0, nHole = 0;
		if (FILE *f = fopen ((rDir + "mono.parts").c_str (), "r")) { if (fscanf (f, "image %u %u", &nAt, &nHole) != 2) nAt = 0; fclose (f); }
		Check (!CFont::Part (n, "x", { 44, 10, 2, 1, 0, -1, false }) && !CFont::Made (n) && CFont::Step (n, 1000) < 0, "a part before its tables");
		Check (CFont::Image (n, Image.data (), Image.size (), nAt, nHole) && !CFont::Image (n, Image.data (), Image.size (), nAt, nHole), "its tables, once");
		ff_file = Mono.data (), ff_size = Mono.size ();
		Check (   !CFont::Part (n, "x", { 44, 24047, 2, 1, 0, -1, false }) && !CFont::Part (n, "x", { 44, 10, 2, 1, 24040, -1, false })
		       && !CFont::Part (n, "x", { 44, 10, 2, 2, 0, 24040, false }) && !CFont::Part (n, "x", { 44, 10, 2, 1, -5, -1, false })
		       && !CFont::Part (n, "x", { 44, 10, 6, 1, 0, -1, false }) && !CFont::Part (n, "x", { 44, 10, 2, 0, 0, -1, false }), "parts outside it");
		ff_fail_at = 20000;
		Check (CFont::Part (n, "x", { 44, 24000, 2, 1, 0, -1, true }) && CFont::Step (n, 1000) >= 0, "a part begun");
		float f = 0;
		for (int i = 0; i < 100 && f >= 0; i++) f = CFont::Step (n, 1000);
		ff_fail_at = ~0u;
		Check (f < 0 && !CFont::NoMemory (), "a card error");
		CFont::Close (n);
		const unsigned m = CFont::New ();
		File Large = Image;			// (200 MB, as its chunks say too)
		const uint32_t nMore = (200 << 20) - nHole;
		for (unsigned nSizeAt : { 4u, nAt - 16, nAt - 4 })
		{
			uint32_t nSize;
			memcpy (&nSize, &Large[nSizeAt], 4);
			nSize += nMore;
			memcpy (&Large[nSizeAt], &nSize, 4);
		}
		Check (!CFont::Image (m, Large.data (), Large.size (), nAt, 200 << 20) && CFont::NoMemory (), "no memory");
		CFont::Close (m);
		const unsigned k = CFont::New ();
		File Half = Image;
		Half.resize (Half.size () / 2);
		Check (!CFont::Image (k, Half.data (), Half.size (), nAt, nHole), "half its tables");
		CFont::Close (k);
	}
	Check (rArena.GetFree () == nFree && rArena.IsSound () && ff_open_files == 0, "nothing is left of them", (double) nFree - rArena.GetFree ());
	return s_nFailed != 0;
}

int main (int argc, char **argv)
{
	if (argc > 2 && !strcmp (argv[1], "waves")) return Waves (argv[2]);
	if (argc > 1 && !strcmp (argv[1], "loop")) return LoopsOf (argc - 2, argv + 2);
	if (argc > 1 && !strcmp (argv[1], "names"))
	{
		for (unsigned n = 0; n < Info.nVoiceParams; n++) printf ("%s ", Info.GetParamName (n));
		return 0;
	}
	const size_t nArena = 64 << 20;
	void *pMemory = aligned_alloc (4096, nArena);
	CArena &rArena = CArena::Large ();
	rArena.Setup (pMemory, nArena);

	File Font;
	const char *pFont = argc > 2 && !strcmp (argv[1], "play") ? argv[2] : argc > 1 ? argv[1] : "";
	if (FILE *f = fopen (pFont, "rb"))
	{
		uint8_t B[65536];
		for (size_t n; (n = fread (B, 1, sizeof B, f)) > 0;) Font.insert (Font.end (), B, B + n);
		fclose (f);
	}
	if (argc > 1 && strcmp (argv[1], "play")) Quick (), Four ();
	CToneGenerator &rTG = *new CToneGenerator ({ 32, 48000 });
	float V[CToneGenerator::VoiceParams] = { 0 };
	V[ParamWidth] = V[ParamSampleFinish] = 100, V[ParamVelocity] = 99;

	if (argc > 2 && !strcmp (argv[1], "play"))	// each line: a name and the parameters
	{
		const unsigned nFont = Font.empty () ? 0 : Load (Font);
		static const int Phrase[][3] = { { 0, 60, 70 }, { 1, 64, 90 }, { 2, 67, 110 }, { 3, 72, 120 }, { 4, 48, 100 }, { 4, 55, 90 }, { 4, 64, 90 }, { 4, 70, 90 }, { -1, 0, 0 } };
		static const int Beat[][3] = { { 0, 36, 120 }, { 0, 42, 90 }, { 1, 42, 60 }, { 2, 38, 110 }, { 2, 46, 90 }, { 3, 42, 80 }, { 4, 36, 120 }, { 4, 49, 100 }, { 5, 39, 90 }, { 6, 45, 100 }, { 7, 41, 110 }, { -1, 0, 0 } };
		SetTone (rTG);
		char Name[64];
		while (scanf ("%63s", Name) == 1)
		{
			for (float &r : V) if (scanf ("%f", &r) != 1) return 1;
			V[ParamFontFile] = nFont;
			rTG.ClearSound ();
			rTG.LoadVoiceParams (V);
			TStereo X;
			const auto *pNote = V[ParamFontBank] == 128 ? Beat : Phrase;
			for (int t = 0; t < 14; t++)
			{
				for (const int (*p)[3] = pNote; (*p)[0] >= 0; p++)
				{
					if ((*p)[0] == t) rTG.keydown ((*p)[1], (*p)[2], 0);
					if ((*p)[0] == t - 1 && t <= 4) rTG.keyup ((*p)[1], 0);
					if (t == 10) rTG.keyup ((*p)[1], 0);
				}
				Play (rTG, X, 48 * 180);
			}
			float fPeak = 0;
			for (size_t i = 0; i < X.L.size (); i++)
			{
				fPeak = fmaxf (fPeak, fmaxf (fabsf (X.L[i]), fabsf (X.R[i])));
				for (float f : { X.L[i], X.R[i] })
				{
					const short n = (short) lrintf (32767 * (f < -1 ? -1 : f > 1 ? 1 : f));
					fwrite (&n, 2, 1, stdout);
				}
			}
			fprintf (stderr, "%-22s peak %.2f, %.1f dB\n", Name, fPeak, Decibels (RMS (X.L)));
		}
		return 0;
	}

	// The kernel's own font, against upstream: as loud, preset by preset (none of them has its
	// attenuation wrong there: it is taken out below), and the notes end
	const File Builtin (BuiltinFont, BuiltinFontEnd);
	for (const File *pFile : { &Builtin, (const File *) &Font })
	{
		if (pFile->empty ()) continue;
		const bool bCard = pFile == &Font;
		const size_t nFree = rArena.GetFree ();
		const unsigned nFont = bCard ? Load (*pFile) : 0;
		Check (!bCard || nFont == 1, bCard ? "a file is loaded" : "the kernel's font", nFont);
		void *pUp = UpstreamLoad (pFile->data (), pFile->size ());
		const tsf *pSynth = CFont::Get (nFont)->GetSynth ();
		Check (pUp != 0 && UpstreamPresets (pUp) == pSynth->presetNum, "as many presets as upstream", pSynth->presetNum);
		double fWorst = 0, fQuiet = 0;
		std::string Worst;
		for (int p = 0; p < pSynth->presetNum; p++)
		{
			V[ParamFontFile] = nFont, V[ParamFontBank] = pSynth->presets[p].bank, V[ParamFontProgram] = pSynth->presets[p].preset;
			rTG.LoadVoiceParams (V);
			for (int nKey : { 41, 60, 76 })
			{
				rTG.ClearSound ();
				double fMore = 1000;	// what our attenuation takes that upstream's does not
				unsigned nRegions = 0;
				for (int r = 0; r < pSynth->presets[p].regionNum; r++)
				{
					const tsf_region &rRegion = pSynth->presets[p].regions[r];
					if (nKey < rRegion.lokey || nKey > rRegion.hikey || rRegion.lovel > 127 || rRegion.hivel < 127) continue;
					fMore = fmin (fMore, rRegion.attenuation * 0.75);
					nRegions++;
				}
				rTG.keydown (nKey, 127, 0);
				TStereo X, Y;
				Play (rTG, X, 128 * 150);
				UpstreamNote (pUp, p, nKey, 1.0f);
				float B[256];
				for (unsigned n = 0; n < 150; n++)
				{
					UpstreamRender (pUp, B, 128);
					Y.L.insert (Y.L.end (), B, B + 128);
					Y.R.insert (Y.R.end (), B + 128, B + 256);
				}
				const double fOurs = Decibels (hypot (RMS (X.L), RMS (X.R)) / (0.4 * sqrt (2)));
				const double fTheirs = Decibels (hypot (RMS (Y.L), RMS (Y.R)));
				const double d = nRegions > 0 && fTheirs > -90 ? fabs (fOurs - (fTheirs - fMore)) : 0;
				if (nRegions == 1 && d > fWorst) fWorst = d, Worst = pSynth->presets[p].presetName;
				if (nRegions > 0 && fOurs < -70 && fTheirs > -60) fQuiet++;
				rTG.keyup (nKey, 0);
			}
		}
		Check (fWorst < 1, ("as loud as upstream, its attenuation aside: " + Worst).c_str (), fWorst);
		Check (fQuiet == 0, "none silent that is not there", fQuiet);
		if (bCard)
		{
			Check (CToneGenerator::IsFontUsed (CFont::Get (nFont)), "a font in use is known");
			CToneGenerator::ClearFonts ();
			// A TG that has just come to this synth, a note, and then a voice with another font, all before its next chunk
			for (int i = 0; i < 9; i++) CTap::Begin ();
			rTG.ClearSound ();
			rTG.SetVoiceParam (ParamFontFile, nFont), rTG.keydown (60, 100, 0), rTG.SetVoiceParam (ParamFontFile, 0);
			Check (rTG.HasFile (CFont::Get (nFont), true) == CToneGenerator::IsFontUsed (CFont::Get (nFont)) && CToneGenerator::IsFontUsed (CFont::Get (nFont)),
			       "and one that a note has before the synth's first chunk");
			CToneGenerator::ClearFonts ();
			Check (!CToneGenerator::IsFontUsed (CFont::Get (nFont)), "and one that is not");
			CFont::Close (nFont);
			Check (rArena.GetFree () == nFree && ff_open_files == 0, "all its memory given back", (double) nFree - rArena.GetFree ());
		}
	}

	// A sine's loop of 32 samples, played off its own pitch: what the interpolation adds,
	// against a straight line between two samples (upstream's)
	{
		short Sine[64 + 3];
		tsf_region Region;
		memset (&Region, 0, sizeof Region);
		for (int i = 0; i < 67; i++) Sine[i] = (short) lrint (30000 * sin (2 * M_PI * i / 32));
		Region.end = 66;
		for (double fRatio : { 0.71, 1.37 })
		{
			tsf_voice Voice;
			memset (&Voice, 0, sizeof Voice);
			Voice.region = &Region;
			Voice.loopStart = 16, Voice.loopEnd = 47;
			Sound X, Y;
			double fAt = 0;
			for (int n = 0; n < 500; n++)
			{
				float B[64];
				tsf_voice_read (Sine, &Voice, fRatio, B, 64);
				X.insert (X.end (), B, B + 64);
			}
			for (size_t n = 0; n < X.size (); n++, fAt = fmod (fAt + fRatio, 32))
			{
				const int k = (int) fAt;
				Y.push_back (Sine[k] + (fAt - k) * (Sine[k + 1] - Sine[k]));
			}
			const double f = Residue (X, 48000 / 32. * fRatio), g = Residue (Y, 48000 / 32. * fRatio);
			printf ("a sine at %.2f: %.1f dB beside it, a line's %.1f\n", fRatio, f, g);
			Check (f < g - 12, "cleaner than a line, round its loop too", f - g);
		}
	}

	// Pitch: bend, tuning, coarse, fine; the drums keep theirs
	auto Hz = [&] (int nKey)			// by its zero crossings
	{
		rTG.ClearSound ();
		rTG.keydown (nKey, 100, 0);
		TStereo X, Y;
		Play (rTG, X, 9600);
		Play (rTG, Y, 48000);
		double fFirst = 0, fLast = 0;
		int n = 0;
		for (size_t i = 1; i < Y.L.size (); i++) if (Y.L[i - 1] < 0 && Y.L[i] >= 0)
		{
			const double t = i - Y.L[i] / (Y.L[i] - Y.L[i - 1]);
			if (n++ == 0) fFirst = t;
			fLast = t;
		}
		return (n - 1) * 48000 / (fLast - fFirst);
	};
	V[ParamFontFile] = 0, V[ParamFontBank] = 0, V[ParamFontProgram] = 80, V[ParamVelocity] = 0;
	rTG.LoadVoiceParams (V);
	Check (fabs (Hz (69) - 440) < 0.1, "A4 is 440 Hz", Hz (69));
	V[ParamCoarse] = 12, V[ParamFine] = 100;
	rTG.LoadVoiceParams (V);
	Check (fabs (Hz (57) / 466.164 - 1) < 3e-4, "coarse and fine", Hz (57));
	V[ParamCoarse] = V[ParamFine] = 0;
	rTG.LoadVoiceParams (V);
	float P[TGParamCount] = { 0 };
	P[TGParamPitchBend] = 8191, P[TGParamPitchBendRange] = 2;
	rTG.ApplyParam (TGParamPitchBendRange, P), rTG.ApplyParam (TGParamPitchBend, P);
	Check (fabs (Hz (69) / 493.883 - 1) < 3e-4, "bent up two semitones", Hz (69));
	P[TGParamPitchBend] = 0;
	rTG.ApplyParam (TGParamPitchBend, P);
	int32_t Tuning[128];
	for (int n = 0; n < 128; n++) Tuning[n] = (int32_t) (log2 (440 * pow (2, (n - 69) / 19.)) * (1 << 24));
	rTG.SetTuning (Tuning);
	Check (fabs (Hz (76) / (440 * pow (2, 7 / 19.)) - 1) < 3e-4, "a tuning of 19 steps", Hz (76));
	rTG.SetTuning (0);

	// Gains that ramp: no step in the sound larger than its own slope, over a change of level,
	// the end of a note, and one stopped
	V[ParamFontProgram] = 72, V[ParamFontBank] = 0;
	rTG.LoadVoiceParams (V);
	{
		auto Step = [] (const Sound &rX) { double f = 0; for (size_t i = 2; i < rX.size (); i++) f = fmax (f, fabs (rX[i] - 2 * rX[i - 1] + rX[i - 2])); return f; };
		rTG.ClearSound ();
		rTG.keydown (69, 100, 0);
		TStereo X, Y, Z;
		Play (rTG, X, 24000);
		const double fSteady = Step (Sound (X.L.begin () + 12000, X.L.end ()));
		rTG.SetVoiceParam (ParamLevel, -20);
		Play (rTG, Y, 9600);
		rTG.SetVoiceParam (ParamLevel, 0);
		Play (rTG, Y, 9600);
		rTG.SetVoices (1);
		rTG.keydown (71, 100, 0);
		Play (rTG, Y, 9600);
		rTG.keyup (71, 0);
		Play (rTG, Y, 48000);
		rTG.SetVoices (32);
		Check (Step (Y.L) < 6 * fSteady, "no clicks: levels, a note taken over, an end", Step (Y.L) / fSteady);
		unsigned nDown, nPedals;
		Check (rTG.GetVoiceCount (nDown, nPedals) == 0 && nDown == 0, "and it ended");
		Check (RMS (Y.L, Y.L.size () - 2000) == 0, "in silence");
	}

	// Stereo: the strings' sides differ, not at width 0
	V[ParamFontProgram] = 48, V[ParamFontBank] = 0;
	rTG.LoadVoiceParams (V);
	{
		rTG.ClearSound ();
		rTG.keydown (60, 100, 0);
		TStereo X, Y;
		Play (rTG, X, 48000);
		rTG.SetVoiceParam (ParamWidth, 0);
		Play (rTG, Y, 256);
		Y.L.clear (), Y.R.clear ();
		Play (rTG, Y, 9600);
		double fX = 0, fY = 0;
		for (size_t i = 0; i < Y.L.size (); i++) fX += fabs (X.L[i + 20000] - X.R[i + 20000]), fY += fabs (Y.L[i] - Y.R[i]);
		Check (fX > 10 && fY == 0, "stereo, and mono at width 0", fX);
	}

	// The filter: held, as upstream's; its cutoff moved by an LFO in one go, no louder than the
	// chord (it was up to 600,000 times full scale)
	{
		double fWorst = 0;
		for (float fHz : { 20.f, 300.f, 4000.f, 20000.f }) for (double fdB : { 0., 14., 40. })
		{
			tsf_voice_lowpass F;
			F.QInv = 1 / pow (10, fdB / 20), F.z1 = F.z2 = 0;
			tsf_voice_lowpass_setup (&F, fHz / 48000);
			Sound X (48000), Y;
			for (float &r : X) r = Random (20001) / 10000.f - 1;
			Y = X;
			UpstreamLowpass (F.QInv, fHz / 48000, Y.data (), Y.size ());
			float fMost = 0, fOff = 0;
			for (size_t i = 0; i < X.size (); i++)
			{
				fMost = fmaxf (fMost, fabsf (Y[i]));
				fOff = fmaxf (fOff, fabsf (tsf_voice_lowpass_process (&F, X[i]) - Y[i]));
			}
			fWorst = fmax (fWorst, fOff / fMost);
		}
		Check (fWorst < 1e-6, "the filter held, against upstream's", fWorst);

		static const struct { const char *pWhat; float fProgram, fCutoff, fQ, fShape, fRate, fDepth; } Case[] =
		{
			{ "a saw LFO on the cutoff", 81, -30, 0, 2, 4, 72 },
			{ "a square one, with resonance", 81, -30, 14, 3, 4, 48 },
			{ "a fast sine at the most resonance", 80, -46, 32, 0, 20.6f, -127 },
		};
		auto Named = [] (const char *p) { unsigned n = 0; while (strcmp (Info.GetParamName (n), p)) n++; return n; };
		for (const auto &r : Case)
		{
			float fPeak[2];
			for (int bMoved = 0; bMoved < 2; bMoved++)
			{
				float W[CToneGenerator::VoiceParams] = { 0 };
				W[ParamWidth] = W[ParamSampleFinish] = 100, W[ParamFontProgram] = r.fProgram;
				if (bMoved)
				{
					W[ParamFilterCutoff] = r.fCutoff, W[ParamFilterResonance] = r.fQ;
					W[Named ("lfo1.shape")] = r.fShape, W[Named ("lfo1.rate")] = r.fRate;
					W[Named ("route1.source")] = 3, W[Named ("route1.target")] = ParamFilterCutoff + 1;
					W[Named ("route1.depth")] = r.fDepth;
				}
				rTG.LoadVoiceParams (W);
				rTG.ClearSound ();
				for (int nKey : { 48, 55, 60, 64 }) rTG.keydown (nKey, 100, 0);
				TStereo X;
				Play (rTG, X, 3 * 48000);
				fPeak[bMoved] = 0;
				for (float f : X.L) fPeak[bMoved] = fmaxf (fPeak[bMoved], fabsf (f));
				for (int nKey : { 48, 55, 60, 64 }) rTG.keyup (nKey, 0);
			}
			// (resonance itself makes a harmonic louder, by its dB at the most)
			Check (fPeak[1] < fPeak[0] * (r.fQ > 20 ? 20 : 1.5f), r.pWhat, fPeak[1] / fPeak[0]);
		}
	}

	// More notes than it has voices, layered: all are heard of, none is lost; a hi-hat's group
	V[ParamWidth] = V[ParamSampleFinish] = 100, V[ParamVelocity] = 99;
	rTG.LoadVoiceParams (V);
	for (int n = 0; n < 500; n++) rTG.keydown (20 + n * 7 % 88, 60 + n % 60, 0), rTG.keyup (20 + n * 5 % 88, 0);
	{
		TStereo X;
		Play (rTG, X, 4800);
		for (float f : X.L) if (!(fabsf (f) < 20)) { Check (false, "500 notes", f); break; }
	}
	V[ParamFontBank] = 128, V[ParamFontProgram] = 0;
	rTG.LoadVoiceParams (V);
	rTG.ClearSound ();
	{
		TStereo X, Y, Z;
		rTG.keydown (46, 100, 0);
		Play (rTG, X, 128 * 20);
		rTG.keydown (44, 1, 0);			// (soft: what is heard is what is left of the open one)
		Play (rTG, Y, 128 * 6);
		Play (rTG, Z, 128 * 10);
		Check (RMS (Z.L) < 0.05 * RMS (X.L), "a hi-hat closes the open one", RMS (Z.L) / RMS (X.L));
		unsigned nDown, nPedals;
		Play (rTG, Z, 96000);
		Check (rTG.GetVoiceCount (nDown, nPedals) == 0, "drums end by themselves", rTG.GetVoiceCount (nDown, nPedals));
	}

	// Wild parameters: any value, and it stays a sound
	{
		const float Wild[] = { -1e30f, 1e30f, -1, 0, 1, 127, 1e6f, -300, 4000 };
		bool bFinite = true;
		for (int n = 0; n < 400; n++)
		{
			float W[CToneGenerator::VoiceParams];
			for (unsigned k = 0; k < ParamCount; k++) W[k] = Random (3) ? V[k] : Wild[Random (9)];
			W[ParamFontFile] = Random (70);
			rTG.LoadVoiceParams (W);
			for (int k = 0; k < 4; k++) rTG.keydown (Random (128), 1 + Random (127), 0);
			TStereo X;
			Play (rTG, X, 512);
			for (float f : X.L) if (!(fabsf (f) < 1e5f)) bFinite = false;
			for (int k = 0; k < 128; k++) rTG.keyup (k, 0);
		}
		Check (bFinite, "any value of a parameter is safe");
	}
	rTG.ClearSound ();
	rTG.LoadVoiceParams (V);

	// The files that are refused, each with its reason and no memory lost
	const File &rBase = Font.empty () ? Builtin : Font;
	const size_t nFree = rArena.GetFree ();
	auto Refused = [&] (const char *pWhat, const File &rFile, const char *pWhy, bool bMemory = false)
	{
		const unsigned n = Load (rFile);
		Check (n == 0 && strstr (CFont::GetError (), pWhy) != 0 && CFont::NoMemory () == bMemory
		       && rArena.GetFree () == nFree && ff_open_files == 0, pWhat);
		if (n > 0) CFont::Close (n);
	};
	File F = rBase;
	F.resize (F.size () / 2);
	Refused ("half a file", F, "missing");
	Refused ("no soundfont", File (5000, 'x'), "no soundfont");
	Refused ("an empty file", File (1, 'x'), "no soundfont");
	F = rBase;
	for (size_t i = F.size () - 46 * 2; i >= 44; i--) if (!memcmp (&F[i], "shdr", 4)) { F[i + 8 + 44] |= 0x10; break; }
	Refused ("compressed samples", F, "compressed");
	ff_fail_at = rBase.size () / 3;
	Refused ("a card error", rBase, "cannot be read");
	ff_fail_at = ~0u;
	void *pMost = rArena.Allocate (rArena.GetLargest () - 200 * 1024);
	{
		const unsigned n = Load (rBase);
		Check (n == 0 && CFont::NoMemory () && ff_open_files == 0, "no memory");
	}
	rArena.Free (pMost);
	Check (rArena.GetFree () == nFree, "and none lost", (double) nFree - rArena.GetFree ());

	// Damaged files: whatever they hold, nothing is read or written outside (the sanitisers say)
	const int nDamaged = argc > 2 ? atoi (argv[2]) : 300;
	int nPlayed = 0;
	size_t nTables = 0;
	for (size_t i = 0; i + 4 < rBase.size (); i++) if (!memcmp (&rBase[i], "phdr", 4)) nTables = i;
	for (int k = 0; k < nDamaged; k++)
	{
		File D = rBase;
		if (Random (8) == 0) D.resize (12 + Random (D.size () - 12));
		for (int n = 1 + Random (6); n > 0; n--)
		{
			const size_t nAt = Random (4) == 0 ? Random (300) : nTables + Random (rBase.size () - nTables);
			if (nAt >= D.size ()) continue;
			switch (Random (3))
			{
			case 0: D[nAt] = Random (256); break;
			case 1: D[nAt] = 255; break;
			case 2: D[nAt] ^= 1 << Random (8); break;
			}
		}
		const unsigned n = Load (D);
		if (n == 0) continue;
		nPlayed++;
		const tsf *pSynth = CFont::Get (n)->GetSynth ();
		for (int p = 0; p < pSynth->presetNum && p < 20; p++)
		{
			V[ParamFontFile] = n, V[ParamFontBank] = pSynth->presets[p].bank, V[ParamFontProgram] = pSynth->presets[p].preset;
			rTG.LoadVoiceParams (V);
			for (int i = 0; i < 4; i++) rTG.keydown ((k * 7 + i * 19 + p) % 128, 90, 0);
			TStereo X;
			Play (rTG, X, 512);
			for (int i = 0; i < 4; i++) rTG.keyup ((k * 7 + i * 19 + p) % 128, 0);
		}
		CToneGenerator::ClearFonts ();
		CFont::Close (n);
	}
	Check (rArena.GetFree () == nFree && rArena.IsSound () && ff_open_files == 0, "damaged files: none did harm; played", nPlayed);
	printf ("%d failed\n", s_nFailed);

	// Mono legato: the next key's own samples, if it has others; else the sample goes on
	{
		auto After = [&] (unsigned nBank, uint8_t uchFirst, uint8_t uchThen)	// (uchFirst 0: the key alone)
		{
			CToneGenerator *p = new CToneGenerator ({ 32, 48000 });
			TPlaying ().Set (p, TGParamMono, 1);
			p->SetVoiceParam (ParamFontBank, nBank);
			TStereo Skipped, X;
			if (uchFirst != 0) { p->keydown (uchFirst, 100); Play (*p, Skipped, 4800); }
			p->keydown (uchThen, 100);
			Play (*p, X, 9600);
			delete p;
			return X.L;
		};
		auto Beside = [] (const Sound &a, const Sound &b)	// (once the first has faded: 10 ms)
		{
			Sound d (a);
			for (size_t i = 0; i < d.size (); i++) d[i] -= b[i];
			return Decibels (RMS (d, 1920) / RMS (b, 1920));
		};
		const Sound Snare = After (128, 0, 38);
		const double fDrum = Beside (After (128, 36, 38), Snare);
		Check (RMS (Snare, 1920) > 0.001 && fDrum < -60, "legato in a drum kit: the other drum, dB beside it alone", fDrum);
		const double fSame = Beside (After (0, 60, 61), After (0, 0, 61));
		Check (fSame > -20, "legato in a sample's keys: not struck again, dB", fSame);
	}

	auto MakeTG = []
	{
		CToneGenerator *p = new CToneGenerator ({ 32, 48000 });
		p->SetVoiceParam (ParamFontProgram, 48);
		p->SetVoiceParam (ParamEnvRelease, -99);
		p->SetVoiceParam (ParamFilterCutoff, -40);
		return p;
	};
	GivenUp (MakeTG, true, Check);
	Obeys (MakeTG, Check);
	Keys (MakeTG, Check);
	return s_nFailed != 0;
}
