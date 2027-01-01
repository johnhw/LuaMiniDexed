// The core pad (pad-test.sh): the waves (a shape's harmonics, a file's: its pitch and its
// harmonics; damaged files, no memory), and the notes that play them.
//	pad-test names			the parameters' names
//	pad-test play < voices		renders voices (RENDER, TONE in pad-test.sh): a name, the wave's nine numbers and the rest
//	pad-test find FILE.wav...	what pitch is found in each
//	pad-test nomemory		the kernel's own wave with no memory for it
//	pad-test [N]			the test, with N damaged files
#include "wave.h"
#include "tonegenerator.h"
using namespace pad;
namespace pad { extern const TCoreInfo Info; }
#include "../cores/everycore.h"
#include "../cores/tonesettings.h"
#include "tgparam.h"
#include "arena.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/wait.h>
#include <unistd.h>
#include <string.h>
#include <complex>
#include <new>
#include <string>
#include <vector>

#define TG_PARAM_INFO(id, name, min, max, def, setting)	{ name, min, max, def, setting },
const TTGParamInfo TGParamInfo[TGParamCount] = { TG_PARAMETERS (TG_PARAM_INFO) };

const uint8_t *ff_file = 0;
uint32_t ff_size = 0, ff_fail_at = ~0u;
int ff_open_files = 0;
int malloc_left = 1 << 30;

struct File : std::vector<uint8_t>		// (and what its head says, which is Lua's to read)
{
	TWaveFile Head = { "x", 0, 0, 0, 0, 0 };
};
typedef std::vector<float> Sound;
static int s_nFailed = 0;
static void Check (bool bOK, const std::string &rWhat, double fGot = 0)
{
	printf ("%s: %s (%g)\n", bOK ? "ok" : "FAILED", rWhat.c_str (), fGot);
	if (!bOK) s_nFailed++;
}
static double Decibels (double f)	{ return 20 * log10 (f + 1e-12); }
static double RMS (const Sound &rX, size_t nFrom = 0, size_t nTo = ~(size_t) 0)
{
	double f = 0;
	if (nTo > rX.size ()) nTo = rX.size ();
	for (size_t i = nFrom; i < nTo; i++) f += rX[i] * rX[i];
	return sqrt (f / (nTo - nFrom));
}

static std::vector<double> Spectrum (const float *pX, unsigned N)	// power (N a power of 2), Blackman-Harris
{
	std::vector<std::complex<double>> A (N);
	for (unsigned i = 0; i < N; i++)
	{
		const double t = 2 * M_PI * i / N;
		A[i] = pX[i] * (.35875 - .48829 * cos (t) + .14128 * cos (2 * t) - .01168 * cos (3 * t));
	}
	for (unsigned i = 1, j = 0; i < N; i++)
	{
		unsigned b = N >> 1;
		for (; j & b; b >>= 1) j ^= b;
		j ^= b;
		if (i < j) std::swap (A[i], A[j]);
	}
	for (unsigned l = 2; l <= N; l <<= 1)
	{
		std::vector<std::complex<double>> W (l / 2);
		for (unsigned k = 0; k < l / 2; k++) W[k] = std::polar (1., -2 * M_PI * k / l);
		for (unsigned i = 0; i < N; i += l) for (unsigned k = 0; k < l / 2; k++)
		{
			const std::complex<double> u = A[i + k], v = A[i + k + l / 2] * W[k];
			A[i + k] = u + v;
			A[i + k + l / 2] = u - v;
		}
	}
	std::vector<double> P (N / 2);
	for (unsigned i = 0; i < N / 2; i++) P[i] = norm (A[i]);
	return P;
}
// The power between two frequencies
static double Band (const std::vector<double> &rP, double fFrom, double fTo)
{
	const double fBin = 24000. / rP.size ();
	double f = 0;
	for (size_t k = (size_t) ceil (fFrom / fBin); k < rP.size () && k * fBin < fTo; k++) f += rP[k];
	return f;
}

struct TStereo { Sound L, R; };
static void Play (CToneGenerator &rTG, TStereo &rTo, unsigned nFrames)
{
	float B[256];
	for (unsigned n = 0; n < nFrames; n += 128)
	{
		rTG.Render (B, 128);
		for (float f : B) if (!(fabsf (f) < 50)) { Check (false, "a finite sample", f); exit (1); }
		rTo.L.insert (rTo.L.end (), B, B + 128);
		rTo.R.insert (rTo.R.end (), B + 128, B + 256);
	}
}

static unsigned Make (const TWaveSpec &rSpec, const File *pFile = 0)
{
	if (pFile != 0) ff_file = pFile->data (), ff_size = pFile->size ();
	const unsigned n = CWave::Open (pFile != 0 ? &pFile->Head : 0, rSpec);
	if (n == 0) return 0;
	for (float f = 0; f < 1;)
	{
		f = CWave::Step (n);
		if (f < 0) { CWave::Close (n); return 0; }
	}
	return n;
}

static bool Refused (const TWaveSpec &rSpec, const File *pFile, const char *pWhy)
{
	return Make (rSpec, pFile) == 0 && !strcmp (CWave::GetError (), pWhy) && ff_open_files == 0;
}

static void Put (File &rTo, uint32_t n, unsigned nBytes)	{ for (; nBytes-- > 0; n >>= 8) rTo.push_back (n); }
static void Put (File &rTo, const char *p)			{ for (; *p; p++) rTo.push_back (*p); }
// A WAV file: nBits 8, 16, 24, 32, or -32 (floats)
static File WAV (const Sound &rX, unsigned nRate, int nBits = 16, unsigned nChannels = 1)
{
	File F;
	const unsigned nEach = abs (nBits) / 8, nBytes = rX.size () * nEach * nChannels;
	Put (F, "RIFF"), Put (F, 36 + 12 + nBytes, 4), Put (F, "WAVEfmt "), Put (F, 16, 4), Put (F, nBits < 0 ? 3 : 1, 2), Put (F, nChannels, 2);
	Put (F, nRate, 4), Put (F, nRate * nEach * nChannels, 4), Put (F, nEach * nChannels, 2), Put (F, abs (nBits), 2);
	Put (F, "LIST"), Put (F, 3, 4), Put (F, "abc"), Put (F, 0, 1);		// (an odd chunk, padded)
	Put (F, "data"), Put (F, nBytes, 4);
	F.Head = { "x", (uint32_t) F.size (), (uint32_t) rX.size (), nBits < 0 ? 5u : nEach, nChannels, (float) nRate };
	for (float f : rX) for (unsigned c = 0; c < nChannels; c++)
	{
		uint32_t n;
		if (nBits < 0) memcpy (&n, &f, 4);
		else if (nBits == 8) n = lrintf (f * 127) + 128;
		else n = (uint32_t) (int32_t) lrint (f * (nBits == 32 ? 2147483000. : (1u << (nBits - 1)) - 1.));
		Put (F, n, nEach);
	}
	return F;
}
// A sound of harmonics n = 1.. at fLevel (n), its phases by chance, dying away
template <class T> static Sound Tone (double fHz, double fRate, unsigned nFrames, double fDecay, T Level)
{
	Sound X (nFrames);
	double fMost = 0;
	std::vector<double> Y (nFrames);
	for (unsigned n = 1; n * fHz < 0.45 * fRate && n < 200; n++)
	{
		const double a = Level (n), p = n * n * 1.7;
		if (a == 0) continue;
		for (unsigned i = 0; i < nFrames; i++) Y[i] += a * sin (2 * M_PI * n * fHz * i / fRate + p) * exp (-fDecay * i / fRate);
	}
	for (double y : Y) fMost = fmax (fMost, fabs (y));
	for (unsigned i = 0; i < nFrames; i++) X[i] = 0.8 * Y[i] / fMost;
	return X;
}
static double Hertz (int nKey)	{ return 440 * pow (2, (nKey - 69) / 12.); }

static uint32_t s_nRandom = 1;
static unsigned Random (unsigned n)	{ s_nRandom = s_nRandom * 1664525 + 1013904223; return (s_nRandom >> 8) % n; }

// Harmonics 1 to nMost of a key played with wave n, dB against the first, on both sides; and what is
// between them, dB against them all, below 18 kHz
static double Harmonics (CToneGenerator &rTG, float *V, unsigned nWave, int nKey, unsigned nMost, std::vector<double> &rH, double fWidth = 0)
{
	V[ParamWaveFile] = nWave;
	rTG.ClearSound ();
	rTG.LoadVoiceParams (V);
	rTG.keydown (nKey, 127, 0);
	TStereo X;
	Play (rTG, X, 9600 + (1 << 17));
	const double fHz = Hertz (nKey);
	const std::vector<double> P = Spectrum (&X.L[9600], 1 << 17), Q = Spectrum (&X.R[9600], 1 << 17);
	rH.clear ();
	double fAll = 0, fIn = 0;
	fAll = Band (P, 10, 18000);
	const double w = fWidth > 0 ? fWidth : 5;
	for (unsigned n = 1; n * fHz < 18000; n++)
	{
		const double fUp = fWidth > 0 ? fWidth * n : w;
		const double f = Band (P, n * fHz - fUp, n * fHz + fUp);
		fIn += f;
		if (n <= nMost) rH.push_back (10 * log10 (f + Band (Q, n * fHz - fUp, n * fHz + fUp) + 1e-20));
	}
	for (unsigned n = rH.size (); n-- > 0;) rH[n] -= rH[0];
	return 10 * log10 ((fAll - fIn) / fAll + 1e-12);
}

int main (int argc, char **argv)
{
	if (argc > 1 && !strcmp (argv[1], "names"))
	{
		for (unsigned n = 0; n < Info.nVoiceParams; n++) printf ("%s ", Info.GetParamName (n));
		return 0;
	}
	const size_t nArena = 64 << 20;
	void *pMemory = aligned_alloc (4096, nArena);
	CArena &rArena = CArena::Large ();
	rArena.Setup (pMemory, nArena);
	const TWaveSpec Saw = { ShapeSaw, 0.25f, 0, 0, 1, 0, 0, 0, 0 };

	if (argc > 2 && !strcmp (argv[1], "find"))
	{
		for (int i = 2; i + 5 < argc; i += 6)		// (each with its head)
		{
			File F;
			if (FILE *f = fopen (argv[i], "rb"))
			{
				uint8_t B[65536];
				for (size_t n; (n = fread (B, 1, sizeof B, f)) > 0;) F.insert (F.end (), B, B + n);
				fclose (f);
			}
			F.Head = { "x", (uint32_t) atoll (argv[i + 1]), (uint32_t) atoll (argv[i + 2]), (unsigned) atoi (argv[i + 3]), (unsigned) atoi (argv[i + 4]), (float) atof (argv[i + 5]) };
			const unsigned n = Make (Saw, &F);
			if (n == 0) printf ("%s: %s\n", argv[i], CWave::GetError ());
			else printf ("%s: %.2f Hz, key %.2f\n", argv[i], CWave::Get (n)->GetPitch (), 69 + 12 * log2 (CWave::Get (n)->GetPitch () / 440));
			CWave::Close (n);
		}
		return 0;
	}

	if (argc > 1 && !strcmp (argv[1], "nomemory"))
	{
		for (int nLeft : { 0, 1 })		// (the tables'; what they are made in)
		{
			if (fork () == 0)
			{
				malloc_left = nLeft;
				CToneGenerator *p = new CToneGenerator ({ 32, 48000 });
				p->keydown (60, 127);
				TStereo X;
				Play (*p, X, 4800);
				Check (RMS (X.L) == 0, "no memory for the kernel's own wave: silence", RMS (X.L));
				fflush (stdout);
				_exit (s_nFailed != 0);
			}
			int nStatus = 1;
			wait (&nStatus);
			if (nStatus != 0) return 1;
		}
		return 0;
	}

	CToneGenerator &rTG = *new CToneGenerator ({ 32, 48000 });
	float V[CToneGenerator::VoiceParams] = { 0 };

	if (argc > 1 && !strcmp (argv[1], "play"))
	{
		static const int Phrase[][4] = { { 0, 9, 48, 90 }, { 0, 9, 60, 80 }, { 1, 9, 64, 80 }, { 2, 9, 67, 90 }, { 10, 16, 41, 100 }, { 10, 16, 57, 80 }, { 10, 16, 65, 80 }, { 11, 16, 72, 110 } };
		SetTone (rTG);
		char Name[64];
		while (scanf ("%63s", Name) == 1)
		{
			float S[9];
			for (float &r : S) if (scanf ("%f", &r) != 1) return 1;
			for (float &r : V) if (scanf ("%f", &r) != 1) return 1;
			const TWaveSpec Spec = { (int) S[0], S[1], (int) S[2], S[3], S[4], S[5], S[6], S[7], S[8] };
			rTG.ClearSound ();
			rTG.SetVoiceParam (ParamWaveFile, 0);
			for (unsigned n = 1; n <= CWave::MaxWaves; n++) CWave::Close (n);
			V[ParamWaveFile] = Make (Spec);
			rTG.LoadVoiceParams (V);
			TStereo X;
			for (int t = 0; t < 22; t++)
			{
				for (const auto &r : Phrase)
				{
					if (r[0] == t) rTG.keydown (r[2], r[3], 0);
					if (r[1] == t) rTG.keyup (r[2], 0);
				}
				Play (rTG, X, 48 * 400);
			}
			double fPeak = 0;
			for (size_t i = 0; i < X.L.size (); i++)
			{
				fPeak = fmax (fPeak, fmax (fabs (X.L[i]), fabs (X.R[i])));
				for (float f : { X.L[i], X.R[i] })
				{
					const int16_t n = lrintf (fmaxf (-1, fminf (1, f)) * 32767);
					fwrite (&n, 2, 1, stdout);
				}
			}
			fprintf (stderr, "%-18s peak %6.1f dB, mean %6.1f dB\n", Name, Decibels (fPeak), Decibels (RMS (X.L)));
		}
		return 0;
	}

	V[ParamWidth] = 100, V[ParamFilterCutoff] = 135;
	// (the host's, for each note: dx7notes.h)
	auto Named = [] (const char *pName) { unsigned n = 0; while (strcmp (Info.GetParamName (n), pName)) n++; return n; };
	CDX7Notes::Init (V + ParamCount);
	const unsigned ParamVelocity = Named ("env.velocity_sens"), ParamRate = Named ("env.rate1"), ParamLevel4 = Named ("env.level4");
	const unsigned ParamRoute = Named ("route1.source");
	float *const pEG = V + Named ("eg1.rate1"), *const pRoute = V + ParamRoute;
	auto Route = [&] (unsigned nSource, unsigned nBy, unsigned nTarget, float fDepth)
	{
		pRoute[0] = nSource, pRoute[1] = nBy, pRoute[2] = nTarget + 1, pRoute[3] = fDepth;
	};
	std::vector<double> H;
	const size_t nFree = rArena.GetFree ();
	char Text[200];

	// A plain saw at every key: its harmonics as loud as they are, in tune, and nothing between them
	const unsigned nSaw = Make (Saw);
	Check (nSaw > 0 && ff_open_files == 0, "a saw is made");
	for (int nKey = 24; nKey <= 108; nKey += 7)
	{
		const double fOther = Harmonics (rTG, V, nSaw, nKey, 16, H);
		double fOff = 0;
		for (unsigned n = 1; n <= H.size (); n++) fOff = fmax (fOff, fabs (H[n - 1] + 20 * log10 (n)));
		snprintf (Text, sizeof Text, "a saw at key %d: its harmonics, dB off; all else %.0f dB", nKey, fOther);
		Check (fOff < 0.1 && fOther < -58, Text, fOff);
	}
	// Between two tables both ways; and as loud at each key
	{
		double fLeast = 1e9, fMost = 0;
		for (int nKey = 20; nKey <= 115; nKey += 5)
		{
			rTG.ClearSound ();
			rTG.keydown (nKey, 127, 0);
			TStereo X;
			Play (rTG, X, 48000);
			const double f = RMS (X.L, 9600);
			fLeast = fmin (fLeast, f), fMost = fmax (fMost, f);
		}
		Check (Decibels (fMost / fLeast) < 1.5, "as loud at every key, dB", Decibels (fMost / fLeast));
	}

	// Wide harmonics: each has its power, over the band that it should be in
	{
		TWaveSpec Spec = Saw;
		Spec.fBandwidth = 60;
		const unsigned n = Make (Spec);
		Harmonics (rTG, V, n, 69, 6, H, 440 * (pow (2, 60 / 1200.) - 1));
		double fOff = 0;
		for (unsigned k = 1; k <= H.size (); k++) fOff = fmax (fOff, fabs (H[k - 1] + 20 * log10 (k)));
		Check (fOff < 2, "60 cents wide: each harmonic has its power, dB off", fOff);
		TStereo X;
		rTG.ClearSound ();
		rTG.keydown (57, 127, 0);
		Play (rTG, X, 480000);
		double c = 0;
		for (size_t i = 9600; i < X.L.size (); i++) c += X.L[i] * X.R[i];
		c /= RMS (X.L, 9600) * RMS (X.R, 9600) * (X.L.size () - 9600);
		Check (fabs (c) < 0.15, "the sides have little in common", c);
		double fLeast = 1e9, fMost = 0;
		for (size_t i = 9600; i + 9600 < X.L.size (); i += 9600)
		{
			const double f = RMS (X.L, i, i + 9600);
			fLeast = fmin (fLeast, f), fMost = fmax (fMost, f);
		}
		Check (Decibels (fMost / fLeast) < 14, "it lives, and never goes out, dB", Decibels (fMost / fLeast));
		V[ParamWidth] = 0;
		rTG.LoadVoiceParams (V);
		TStereo M;
		Play (rTG, M, 96000);
		double d = 0;
		for (size_t i = 9600; i < M.L.size (); i++) d = fmax (d, fabs (M.L[i] - M.R[i]));
		Check (d < 1e-6 && fabs (Decibels (RMS (M.L) / RMS (X.L, 9600))) < 3, "width 0: mono, and as loud, dB", Decibels (RMS (M.L) / RMS (X.L, 9600)));
		V[ParamWidth] = 100, V[ParamWaveFile] = 0;
		rTG.ClearSound ();
		rTG.LoadVoiceParams (V);
		CWave::Close (n);
	}
	// What a wave's numbers do
	{
		TWaveSpec Spec = Saw;
		Spec.fOdd = 1, Spec.fTilt = -6;
		unsigned n = Make (Spec);
		Harmonics (rTG, V, n, 69, 5, H);
		Check (H[1] < -60 && fabs (H[2] + 2 * 9.54) < 0.7, "no even ones, 6 dB an octave darker: the third, dB", H[2]);
		rTG.SetVoiceParam (ParamWaveFile, 0), rTG.ClearSound ();
		CWave::Close (n);
		Spec = Saw, Spec.nShape = ShapeAh, Spec.fFormants = 1;
		n = Make (Spec);
		for (int nKey : { 45, 57, 69 })		// the vowel's first formant, 660 Hz, against what is an octave below and above
		{
			Harmonics (rTG, V, n, nKey, 16, H);
			const double f = Hertz (nKey);
			const double a = H[(int) lround (660 / f) - 1], b = H[(int) lround (1760 / f) - 1];
			Check (a > b + 4, "formants stay where they are: 660 Hz over 1760, dB", a - b);
		}
		rTG.SetVoiceParam (ParamWaveFile, 0), rTG.ClearSound ();
		CWave::Close (n);
	}

	// A file: its pitch, whatever its form; and its harmonics as they are there
	auto Level = [] (unsigned n) { return n == 1 ? 0.3 : n % 3 == 0 ? 0.1 / n : 1.0 / n; };	// (the first is weak)
	static const struct { double fHz; unsigned nRate; int nBits; unsigned nChannels; } Files[] =
	{
		{ 440, 48000, 16, 1 }, { 65.9, 44100, 24, 2 }, { 131.3, 22050, 8, 1 }, { 1234.5, 48000, -32, 1 },
		{ 41.3, 48000, 16, 2 }, { 262.1, 96000, 32, 2 }, { 2210, 44100, 16, 1 },
	};
	for (const auto &r : Files)
	{
		const File F = WAV (Tone (r.fHz, r.nRate, r.nRate * 3, 0.8, Level), r.nRate, r.nBits, r.nChannels);
		const unsigned n = Make (Saw, &F);
		const double fCents = n > 0 ? 1200 * log2 (CWave::Get (n)->GetPitch () / r.fHz) : 9999;
		snprintf (Text, sizeof Text, "%g Hz, %u Hz of %d bits, %u channels: its pitch, cents off", r.fHz, r.nRate, r.nBits, r.nChannels);
		Check (fabs (fCents) < 3, Text, fCents);
		if (n == 0) { printf ("  %s\n", CWave::GetError ()); continue; }
		Harmonics (rTG, V, n, 60, 8, H);
		double fOff = 0;
		for (unsigned k = 2; k <= H.size () && k * r.fHz < 0.4 * r.nRate; k++) fOff = fmax (fOff, fabs (H[k - 1] - 20 * log10 (Level (k) / Level (1))));
		Check (fOff < 1.5, "  and its harmonics, dB off", fOff);
		Check (ff_open_files == 0, "  and the file is closed", ff_open_files);
		rTG.SetVoiceParam (ParamWaveFile, 0), rTG.ClearSound ();
		CWave::Close (n);
	}
	for (unsigned nFrames : { 600, 2048, 3000, 4096 })		// one cycle, whatever its pitch, with an offset
	{
		Sound X = Tone (48000. / nFrames, 48000, nFrames, 0, Level);
		for (float &f : X) f += 0.05f;
		const File F = WAV (X, 44100);
		const unsigned n = Make (Saw, &F);
		Harmonics (rTG, V, n, 69, 8, H);
		double fOff = 0;
		for (unsigned k = 2; k <= H.size (); k++) fOff = fmax (fOff, fabs (H[k - 1] - 20 * log10 (Level (k) / Level (1))));
		snprintf (Text, sizeof Text, "a file of one cycle of %u: its harmonics, dB off", nFrames);
		Check (n > 0 && fOff < 0.6, Text, fOff);
		rTG.SetVoiceParam (ParamWaveFile, 0), rTG.ClearSound ();
		CWave::Close (n);
	}
	{
		Sound Z (48000), N (96000);
		File Quiet = WAV (Z, 48000);
		Check (Refused (Saw, &Quiet, "it is silent"), "silence is refused");
		for (float &r : N) r = (Random (2000) - 1000.0f) / 1100;
		File Noise = WAV (N, 48000);
		TWaveSpec Spec = Saw;
		Spec.nRoot = 60;
		const unsigned m = Make (Spec, &Noise);
		Check (m > 0 && fabs (12 * log2 (CWave::Get (m)->GetPitch () / 261.63)) < 1.6, "noise, with a root given", m ? CWave::Get (m)->GetPitch () : 0);
		CWave::Close (m);
		const float fNone = nanf ("");
		for (const TWaveFile &r : { TWaveFile { "x", 0, 999, 0, 1, 48000 }, { "x", 0, 999, 6, 1, 48000 }, { "x", 0, 999, 2, 0, 48000 }, { "x", 0, 999, 2, 65, 48000 },
					    { "x", 0, 999, 2, 1, 0 }, { "x", 0, 999, 2, 1, fNone } })
		{
			File Nonsense = Quiet;
			Nonsense.Head = r;
			Check (Refused (Saw, &Nonsense, "it is no WAV file that can be read"), "what no head can say, too");
		}
		Quiet.Head.nFrames = 15;
		Check (Refused (Saw, &Quiet, "it is too short"), "and what is too short");
		ff_file = 0;
		const TWaveFile Gone = { "gone", 44, 4800, 2, 1, 48000 };
		Check (CWave::Open (&Gone, Saw) == 0 && !strcmp (CWave::GetError (), "it is not on the card"), "and one that is not there");
	}

	// Damaged files: refused or made, and nothing written where it should not be (the sanitisers)
	{
		const File Good = WAV (Tone (220, 48000, 40000, 1, Level), 48000, 24, 2);
		const unsigned nMany = argc > 1 ? atoi (argv[1]) : 200;
		unsigned nMade = 0;
		for (unsigned i = 0; i < nMany; i++)
		{
			File F = Good;
			for (unsigned k = 1 + Random (4); k-- > 0;) switch (Random (4))
			{
			case 0:	F.Head.nAt = Random (3) == 0 ? ~0u - Random (99) : Random (F.size () + 999); break;
			case 1:	F.Head.nFrames = Random (3) == 0 ? ~0u : Random (99999); break;
			case 2:	F.Head.nFormat = 1 + Random (5); break;
			default: F.Head.nChannels = 1 + Random (64); break;
			}
			if (Random (4) == 0) F.resize (Random (F.size ()));
			ff_fail_at = Random (8) == 0 ? Random (F.size ()) : ~0u;
			const unsigned n = Make (Saw, &F);
			nMade += n > 0;
			CWave::Close (n);
			if (ff_open_files != 0) { Check (false, "a file left open", i); break; }
		}
		ff_fail_at = ~0u;
		Check (true, "damaged files, of which made", nMade);
	}

	// Memory: all given back; none to be had; one given up half way
	{
		const unsigned n = CWave::Open (0, Saw);
		for (unsigned i = 0; i < 500; i++) CWave::Step (n);
		CWave::Close (n);
		const size_t nUsed = nFree - rArena.GetFree ();		// (the saw's)
		Check (nUsed > 5000000 && nUsed < 5400000, "all memory given back but one wave's", nUsed);
		std::vector<unsigned> All;
		unsigned m;
		while ((m = Make (Saw)) > 0) All.push_back (m);
		Check (All.size () >= 8 && CWave::NoMemory (), std::string ("as many as fit: ") + CWave::GetError (), All.size ());
		for (unsigned i : All) CWave::Close (i);
		Check (nFree - rArena.GetFree () == nUsed, "and given back");
	}

	// A held note goes from one wave to another, and from table to table: never quiet, no click
	{
		V[ParamWaveFile] = nSaw, V[ParamFilterCutoff] = 70, V[ParamFilterType] = 2;
		rTG.ClearSound ();
		rTG.LoadVoiceParams (V);
		rTG.keydown (50, 127, 0);
		TStereo X;
		Play (rTG, X, 48000);
		double fJump = 0, fLeast = 1e9;
		for (size_t i = 24000; i < 48000; i++) fJump = fmax (fJump, fabs (X.L[i] - X.L[i - 1]));
		const double fWas = RMS (X.L, 24000);
		TWaveSpec Spec = Saw;
		Spec.fBandwidth = 20;
		const unsigned n = Make (Spec);
		rTG.SetVoiceParam (ParamWaveFile, n);
		Check (CToneGenerator::IsWaveUsed (CWave::Get (nSaw)), "a note still has the wave that was changed");
		Play (rTG, X, 24000);
		Check (!CToneGenerator::IsWaveUsed (CWave::Get (nSaw)), "and then has it no more");
		rTG.SetVoiceParam (ParamWaveFile, nSaw);
		Play (rTG, X, 24000);
		double fMost = 0;
		for (size_t i = 48000; i < X.L.size (); i++) fMost = fmax (fMost, fabs (X.L[i] - X.L[i - 1]));
		for (size_t i = 48000; i + 2400 <= X.L.size (); i += 1200) fLeast = fmin (fLeast, RMS (X.L, i, i + 2400));
		Check (fMost < 2.2 * fJump, "no click as the wave changes: the largest step against before", fMost / fJump);
		Check (Decibels (fLeast / fWas) > -14, "nor a gap, dB", Decibels (fLeast / fWas));
		// Two octaves up in half a second, by an envelope
		Route (CNoteMod::SourceEG, 0, ParamCoarse, 24), pEG[0] = 40, pEG[4] = pEG[5] = pEG[6] = 99;
		rTG.ClearSound ();
		rTG.LoadVoiceParams (V);
		rTG.keydown (50, 127, 0);
		TStereo Y;
		Play (rTG, Y, 96000);
		fMost = 0;
		for (size_t i = 1; i < Y.L.size (); i++) fMost = fmax (fMost, fabs (Y.L[i] - Y.L[i - 1]));
		Check (fMost < 6 * fJump, "nor as the pitch goes through the tables", fMost / fJump);
		pRoute[0] = 0, V[ParamFilterCutoff] = 135, V[ParamFilterType] = 0;
		rTG.ClearSound (), rTG.SetVoiceParam (ParamWaveFile, 0);
		CWave::Close (n);
	}

	// What moves each note by itself: a note's level by its velocity, by its own key's pressure, by a
	// second source; and its pitch
	{
		auto Level = [&] (int nVelocity, int nPressure, int nWheel)
		{
			V[ParamWaveFile] = nSaw, V[ParamVelocity] = 0;
			rTG.ClearSound ();
			rTG.LoadVoiceParams (V);
			rTG.Control (CToneGenerator::ControlModWheel, nWheel);
			rTG.keydown (60, nVelocity, 0);
			TStereo X;
			Play (rTG, X, 1280);
			rTG.SetNotePressure (60, nPressure);
			Play (rTG, X, 24000);
			return Decibels (RMS (X.L, 12000));
		};
		pRoute[0] = 0;
		const double f = Level (127, 0, 0);
		Route (CNoteMod::SourceVelocity, 0, ParamLevel, -20);
		Check (fabs (Level (127, 0, 0) - f + 20) < 1.5, "a route from the velocity: 20 dB less", Level (127, 0, 0) - f);
		Check (fabs (Level (32, 0, 0) - f + 5) < 1.5, "of a softer note, 5 dB", Level (32, 0, 0) - f);
		Route (CNoteMod::SourceControllers + 3, 0, ParamLevel, -20);
		Check (fabs (Level (100, 0, 0) - f) < 1.5, "from the pressure: none yet", Level (100, 0, 0) - f);
		Check (fabs (Level (100, 127, 0) - f + 20) < 1.5, "its key pressed", Level (100, 127, 0) - f);
		Route (CNoteMod::SourceVelocity, CNoteMod::SourceControllers, ParamLevel, -20);
		Check (fabs (Level (127, 0, 0) - f) < 1.5, "by the wheel, at rest", Level (127, 0, 0) - f);
		Check (fabs (Level (127, 0, 127) - f + 20) < 1.5, "and up", Level (127, 0, 127) - f);
		rTG.Control (CToneGenerator::ControlModWheel, 0);
		rTG.ClearSound ();
		Route (CNoteMod::SourceKey, 0, ParamCoarse, 60);	// (E5, 16 up, goes another 16 up)
		rTG.LoadVoiceParams (V);
		rTG.keydown (76, 127, 0);
		TStereo X;
		Play (rTG, X, 9600 + 16384);
		const std::vector<double> P = Spectrum (&X.L[9600], 16384);
		const double fUp = Band (P, Hertz (92) - 10, Hertz (92) + 10) / Band (P, 10, Hertz (92) + 200);
		Check (fUp > 0.95, "a pitch by its key", fUp);
		// Whatever a file or a curve gives
		for (float w : { -1e30f, 1e30f, 1e9f, -1.0f })
		{
			for (unsigned n = ParamCount; n < CToneGenerator::VoiceParams; n++) rTG.SetVoiceParam (n, w);
			for (unsigned n = 0; n < CNoteMod::Routes; n++) rTG.SetVoiceParam (ParamRoute + 4 * n, 1 + n), rTG.SetVoiceParam (ParamRoute + 2 + 4 * n, 1 + n);
			Play (rTG, X, 1280);			// (it stops at what is no number)
		}
		pRoute[0] = 0;
		rTG.ClearSound ();
		V[ParamVelocity] = 0;
	}

	// An LFO that keeps to the beat (notemod.h): a saw of 1/8 (half a beat), all together, at 120 and then 90
	{
		CNoteMod Mod (1, 64, 48000);
		CNoteMod::TNote Note, Key;
		const unsigned nSync = 4 * (CNoteMod::EGs + CNoteMod::LFOs + CNoteMod::Routes);
		Check (!strcmp (CNoteMod::Name (nSync), "lfo1.sync") && !strcmp (CNoteMod::Name (nSync + 1), "lfo2.sync"), "the syncs' names");
		Mod.Set (8, 2), Mod.Set (11, 2), Mod.Set (nSync, 6);		// (saw, together, 1/8)
		Mod.Set (12, 2), Mod.Set (15, 1), Mod.Set (nSync + 1, 9);	// (saw, from the key, 1/4)
		double fMost = 0, fBack = 0, fBeat = 7.3, fBPM = 120, fKeyed = 0;
		Mod.Start (Note, true);
		float fWas = 0;
		for (unsigned c = 0; c < 4000; c++)
		{
			if (c == 2000) fBPM = 90;
			// (Lua says it every 4 chunks, up to 1 ms wrong)
			if (c % 4 == 0) CBeat::Set (fBPM, fBeat + (Random (2000) / 1e6 - 0.001) * fBPM / 60, true);
			CBeat::Advance (128, 48000);
			Mod.BeginChunk ();
			if (c == 1000) Mod.Start (Key, true), fKeyed = fBeat;
			for (unsigned b = 0; b < 2; b++, Mod.Step ())
			{
				const float f = Mod.GetLFO (Note, 0);
				const double fNow = fBeat + b * 64 / 48000. * fBPM / 60;
				double fOff = (f + 1) / 2 - (2 * fNow - floor (2 * fNow));
				fOff -= rint (fOff);
				if (c > 20) fMost = fmax (fMost, fabs (fOff));
				if (c > 20 && f < fWas && fWas < 0.98) fBack = fmax (fBack, fWas - f);
				fWas = f;
				if (c == 1400)
				{
					const double fPlace = fNow - fKeyed - floor (fNow - fKeyed);
					Check (fabs ((Mod.GetLFO (Key, 1) + 1) / 2 - fPlace) < 0.01, "from its key, on at the tempo", Mod.GetLFO (Key, 1));
				}
			}
			fBeat += 128 / 48000. * fBPM / 60;
		}
		Check (fMost < 0.01, "an LFO on the beat, a hundredth of a cycle", fMost);
		Check (fBack == 0, "never back, whatever Lua's clock does", fBack);
		CBeat::Set (120, 1000.25, true);
		CBeat::Advance (128, 48000);
		Check (fabs (CBeat::Now () - 1000.25) < 1e-6, "a song moved: there at once", CBeat::Now ());
		CBeat::Set (120, 0, false);
		for (unsigned c = 0; c < 375; c++) CBeat::Advance (128, 48000);
		Check (fabs (CBeat::Now () - 1002.25) < 0.02, "stopped: it runs on", CBeat::Now ());
	}

	// A pitch that jumps up, further than a table goes: what is not of the new note, 5 ms on
	for (int nUp : { 12, 24, 36, 48 })
	{
		V[ParamWaveFile] = nSaw, V[ParamFilterType] = 0;
		rTG.ClearSound ();
		rTG.LoadVoiceParams (V);
		rTG.keydown (60, 127, 0);
		TStereo X;
		Play (rTG, X, 24000);
		rTG.SetNotePitch (60, nUp);
		TStereo Y;
		Play (rTG, Y, 9600);
		const double f0 = 440 * pow (2, (60 + nUp - 69) / 12.);
		const std::vector<double> P = Spectrum (&Y.L[240], 2048);
		double fIn = 0, fOut = 0;
		for (unsigned k = 6; k < 2048 * 5 / 12; k++)		// (to 20 kHz)
		{
			const double f = k * 48000. / 2048;
			(fabs (f / f0 - round (f / f0)) * f0 < 130 ? fIn : fOut) += P[k];
		}
		snprintf (Text, sizeof Text, "%d semitones up at once: all that is not of the note, dB", nUp);
		Check (10 * log10 (fOut / (fIn + fOut)) < -75, Text, 10 * log10 (fOut / (fIn + fOut)));
	}

	// Notes end, and a panic is silence without a click
	{
		V[ParamWaveFile] = nSaw;
		rTG.ClearSound ();
		rTG.LoadVoiceParams (V);
		for (int k = 0; k < 40; k++) rTG.keydown (30 + 2 * k, 100, 0);
		TStereo X;
		Play (rTG, X, 9600);
		unsigned a, b;
		Check (rTG.GetVoiceCount (a, b) == 32, "32 notes, and no more", rTG.GetVoiceCount (a, b));
		for (int k = 0; k < 40; k++) rTG.keyup (30 + 2 * k, 0);
		Play (rTG, X, 48000);
		Check (rTG.GetVoiceCount (a, b) == 0 && RMS (X.L, X.L.size () - 4800) < 1e-6, "all end", rTG.GetVoiceCount (a, b));
	}

	// A last level above 0: a note let go sounds on, as on the DX7; and all that must end it does, without a click
	{
		CToneGenerator &rNew = *new CToneGenerator ({ 32, 48000 });
		float U[CToneGenerator::VoiceParams];
		memcpy (U, V, sizeof U);
		U[ParamWaveFile] = nSaw, U[ParamLevel4] = 90;
		unsigned a, b;
		auto Hang = [&] (unsigned nNotes)
		{
			rNew.LoadVoiceParams (U);
			TStereo X;
			for (unsigned n = 0; n < nNotes; n++) rNew.keydown (40 + n, 100, 0);
			Play (rNew, X, 4800);
			for (unsigned n = 0; n < nNotes; n++) rNew.keyup (40 + n, 0);
			Play (rNew, X, 96000);
			return rNew.GetVoiceCount (a, b) == nNotes && RMS (X.L, 90000) > 1e-3;
		};
		auto Quiet = [&] (unsigned nFrames)
		{
			TStereo X;
			Play (rNew, X, nFrames + 9600);
			return rNew.GetVoiceCount (a, b) == 0 && RMS (X.L, nFrames) == 0;
		};
		Check (Hang (4), "a last level: let go, they sound on", rNew.GetVoiceCount (a, b));
		rNew.Control (CToneGenerator::ControlNotesOff, 0);
		TStereo X;
		Play (rNew, X, 9600);
		Check (rNew.GetVoiceCount (a, b) == 4, "all notes off lets the keys go, no more", rNew.GetVoiceCount (a, b));
		rNew.Control (CToneGenerator::ControlPanic, 0);
		Check (Quiet (4800), "a panic (All Sound Off) ends them");
		Check (Hang (4), "again");
		for (int k = 0; k < 32; k++) rNew.keydown (60 + k, 100, 0);
		Play (rNew, X, 4800);
		uint8_t State[128] = { 0 };
		rNew.GetNotes (State, 0);
		Check (rNew.GetVoiceCount (a, b) == 32 && !State[40] && !State[41] && !State[42] && !State[43], "32 new keys take their places", rNew.GetVoiceCount (a, b));
		rNew.Control (CToneGenerator::ControlPanic, 0);
		Check (Quiet (4800) && Hang (4), "again");
		rNew.SetVoices (2);
		Play (rNew, X, 4800);
		Check (rNew.GetVoiceCount (a, b) == 2, "fewer voices: two are left", rNew.GetVoiceCount (a, b));
		rNew.SetVoices (32);
		U[ParamLevel4] = 0;
		rNew.LoadVoiceParams (U);
		Check (Quiet (48000), "another voice, with none: they end");
		U[ParamLevel4] = 90;
		Check (Hang (2), "again");
		rNew.ClearSound ();
		Check (Quiet (0), "the TG on another synth, and back: silence");
		delete &rNew;
	}

	// A note stopped before any of it is played: nothing left of it, whatever its memory had. And one held
	// that has died away is over
	{
		const size_t nBytes = sizeof (CToneGenerator);
		void *p = aligned_alloc (64, (nBytes + 63) & ~(size_t) 63);
		memset (p, 0xFF, nBytes);			// (every float in it is no number)
		CToneGenerator &rNew = *new (p) CToneGenerator ({ 32, 48000, 1, 1 });
		float U[CToneGenerator::VoiceParams];
		memcpy (U, V, sizeof U);
		U[ParamWaveFile] = nSaw, U[ParamFilterType] = 2, U[ParamFilterCutoff] = 80, U[ParamRate + 1] = 80, U[ParamRate + 5] = U[ParamRate + 6] = 0;
		rNew.LoadVoiceParams (U);
		rNew.keydown (60, 100, 0);
		rNew.Control (CToneGenerator::ControlPanic, 0);
		TStereo X;
		Play (rNew, X, 4800);				// (Play stops at what is no number)
		Check (RMS (X.L) == 0, "a note stopped at once", RMS (X.L));
		rNew.keydown (60, 100, 0);
		Play (rNew, X, 48000);
		unsigned a, b;
		Check (RMS (X.L, 4800) > 1e-4 && rNew.GetVoiceCount (a, b) == 0, "a held note that has died away is over", rNew.GetVoiceCount (a, b));
		rNew.~CToneGenerator ();
		free (p);
	}

	// The filter: a low one takes the top away, a resonance does not make it much louder
	{
		V[ParamFilterType] = 2, V[ParamFilterCutoff] = 69;
		Harmonics (rTG, V, nSaw, 57, 12, H);
		Check (H[7] < -18 - 40, "low, 24 dB an octave: harmonic 8, two octaves up, dB", H[7]);
		double fPlain = 0;
		for (int r : { 0, 50, 99 })
		{
			V[ParamFilterResonance] = r;
			rTG.ClearSound ();
			rTG.LoadVoiceParams (V);
			rTG.keydown (57, 127, 0);
			TStereo X;
			Play (rTG, X, 48000);
			const double f = RMS (X.L, 9600);
			if (r == 0) fPlain = f;
			else Check (Decibels (f / fPlain) < 9 && Decibels (f / fPlain) > -9, "resonance: how much louder, dB", Decibels (f / fPlain));
		}
		V[ParamFilterResonance] = 0;
	}

	// The TG's own overdrive, filter and compressor, after all its notes (the tone test has what they do): its volume is
	// between them, as on the DX7; and all of it moved with the notes' filter, resonance and routes, at full swing: no louder
	// than the DX7's most (synthengine.cpp's MostSample is 100)
	{
		float P[TGParamCount];
		for (unsigned i = 0; i < TGParamCount; i++) P[i] = TGParamInfo[i].nDefault;
		auto Loud = [&] (float fVolume, float fDrive, bool bComp)
		{
			CToneGenerator &rNew = *new CToneGenerator ({ 32, 48000 });
			P[TGParamOverdrive] = fDrive, P[TGParamCompressor] = bComp, P[TGParamCompressorThreshold] = -50;
			for (unsigned i = 0; i < TGParamCount; i++) rNew.ApplyParam (i, P);
			rNew.LoadVoiceParams (V);
			rNew.SetGain (fVolume);
			for (int nKey : { 45, 52, 57, 64 }) rNew.keydown (nKey, 127, 0);
			TStereo X;
			Play (rNew, X, 48000);
			delete &rNew;
			return Decibels (RMS (X.L, 9600));
		};
		const double fPlain = Loud (1, 0, false);
		Check (fabs (fPlain - Loud (0.25f, 0, false) - 12.04) < 0.01, "a quarter of the volume: 12 dB", fPlain - Loud (0.25f, 0, false));
		const double fDriven = Loud (1, 40, false) - Loud (0.25f, 40, false), fPressed = Loud (1, 0, true) - Loud (0.25f, 0, true);
		Check (fabs (fDriven - 12.04) < 0.01, "the drive is before the volume: 12 dB still", fDriven);
		Check (fPressed < 4, "and the compressor after it: less", fPressed);

		double fMost = 0;
		for (unsigned nSeed = 0; nSeed < 40; nSeed++)
		{
			CToneGenerator &rNew = *new CToneGenerator ({ 32, 48000 });
			rNew.LoadVoiceParams (V);
			for (unsigned c = 0; c < 400; c++)
			{
				if (c % 3 == 0)
				{
					unsigned n = TGParamCutoff + Random (TGParamCompressorRelease - TGParamCutoff + 2);
					if (n > TGParamCompressorRelease) n = TGParamOverdrive;
					P[n] = TGParamInfo[n].nMin + Random (1001) * 0.001f * (TGParamInfo[n].nMax - TGParamInfo[n].nMin);
					rNew.ApplyParam (n, P);
				}
				if (c % 7 == 0) rNew.SetVoiceParam (ParamFilterType, Random (5));
				if (c % 5 == 0) rNew.SetVoiceParam (ParamFilterCutoff, Random (136));
				if (c % 5 == 1) rNew.SetVoiceParam (ParamFilterResonance, Random (100));
				if (c % 11 == 0) rNew.SetVoiceParam (Named ("lfo1.speed"), Random (99));
				if (c % 11 == 1) for (unsigned i = 0; i < 4; i++)		// (LFO 1 to the cutoff, all the way)
				{
					const float Route[] = { CNoteMod::SourceLFO, 0, ParamFilterCutoff + 1, 135 };
					rNew.SetVoiceParam (ParamRoute + i, Route[i]);
				}
				if (c % 20 == 0) rNew.keydown (24 + Random (80), 1 + Random (127), 0);
				if (c % 31 == 0) rNew.keyup (24 + Random (80), 0);
				float B[256];
				rNew.Render (B, 128);
				for (float f : B) { if (!(fabsf (f) < 1e6f)) { Check (false, "a finite sample", f); exit (1); } fMost = fmax (fMost, fabs (f)); }
			}
			delete &rNew;
		}
		Check (fMost < 100, "everything moved at once: the most", fMost);
	}

	// Any value whatever, moved at random, with notes on and off: nothing but numbers
	for (unsigned i = 0; i < 4000; i++)
	{
		static const float Wild[] = { 0, 1, -1, 50, 99, 1e9f, -1e9f, 127, 0.5f, 135 };
		if (Random (3) == 0) rTG.SetVoiceParam (Random (ParamRoute), Wild[Random (10)]);
		if (Random (4) == 0) rTG.keydown (Random (128), 1 + Random (127), 0);
		if (Random (4) == 0) rTG.keyup (Random (128), 0);
		if (Random (400) == 0) rTG.Control (Random (CToneGenerator::ControlUnknown), Random (128));
		TStereo X;
		Play (rTG, X, 128);
	}
	Check (true, "wild values");
	rTG.ClearSound ();
	TStereo X;
	Play (rTG, X, 128 * 30);
	Check (RMS (X.L, 128 * 20) == 0, "silent again", RMS (X.L, 128 * 20));
	printf (s_nFailed ? "pad: %d FAILED\n" : "pad: all passed\n", s_nFailed);

	auto MakeTG = [&]
	{
		CToneGenerator *p = new CToneGenerator ({ 32, 48000 });
		for (unsigned i = 0; i < CToneGenerator::VoiceParams; i++) p->SetVoiceParam (i, V[i]);
		p->SetVoiceParam (ParamWaveFile, nSaw);
		p->SetVoiceParam (ParamFilterType, 1);
		p->SetVoiceParam (ParamFilterCutoff, 60);
		return p;
	};
	GivenUp (MakeTG, true, Check);
	Obeys (MakeTG, Check);
	Keys (MakeTG, Check);
	return s_nFailed != 0;
}
