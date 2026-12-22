// Host test of the extended algorithms (synth-dexed-extalg.diff:
// FmCore::set_extended, render_ext, FmOpKernel::compute_loop), with the
// programs lua/algorithms.lua compiles (extalg-gen.lua, on stdin):
//
//   dx7 1-32      each DX7 algorithm in the extended mode plays its
//                 samples exactly as the DX7's own (msfa), a voice with
//                 every operator sounding and feedback 7, two notes
//   loop          compute_loop of one operator is compute_fb_wave (the
//                 sine, W3, a blend); of three, a reference
//   loop3-off     algorithm 4's shape, its loop at level 0: algorithm 4 at
//                 feedback 0, exactly
//   loop3         ... at the voice's feedback: sounds, differs from the
//                 one-operator feedback, stays bounded
//   pairs, upward shapes only the extended mode plays: sound, bounded
//   refused       programs set_extended refuses
//   back          set_algorithm takes a slot back: as algorithm 1 again
//
// Run by extalg-test.sh. Exit status 0 if all hold.

#include "dexed.h"
#include "fm_core.h"
#include "fm_op_kernel.h"
#include "sin.h"
#include <stdio.h>
#include <stdarg.h>
#include <string.h>
#include <math.h>
#include <map>
#include <string>
#include <vector>

static const unsigned Rate = 48000, Chunk = 256, Chunks = 60;
static int s_nFailed = 0;

static void Check (bool bOK, const char *pWhat, ...)
{
	char Buf[200];
	va_list a;
	va_start (a, pWhat);
	vsnprintf (Buf, sizeof Buf, pWhat, a);
	va_end (a);
	printf ("%s: %s\n", bOK ? "ok" : "FAILED", Buf);
	if (!bOK) s_nFailed++;
}

class CDexed : public Dexed
{
public:
	CDexed (uint8_t nNotes, uint32_t nRate) : Dexed (nNotes, nRate) {}
	using Dexed::getSamples;
};

static void Voice (uint8_t *pVoice, int nAlgorithm, int nFeedback)
{
	Dexed Init (1, Rate);
	Init.loadInitVoice ();
	Init.getVoiceData (pVoice);
	static const uint8_t Level[6] = { 80, 75, 85, 90, 80, 99 };	// OP6 .. OP1
	static const uint8_t Coarse[6] = { 1, 2, 3, 1, 3, 1 };
	static const uint8_t Rates[6] = { 70, 80, 60, 90, 75, 99 };
	for (unsigned op = 0; op < 6; op++)
	{
		pVoice[op * 21 + 16] = Level[op];
		pVoice[op * 21 + 18] = Coarse[op];
		pVoice[op * 21 + 1] = Rates[op];	// (decays: the levels move)
		pVoice[op * 21 + 5] = 60;
	}
	pVoice[134] = (uint8_t) nAlgorithm;
	pVoice[135] = (uint8_t) nFeedback;
	pVoice[139] = pVoice[140] = 0;
}

// A note, then a second over it, then both let go: the samples
static std::vector<float> Play (int nAlgorithm, int nFeedback)
{
	uint8_t V[156];
	Voice (V, nAlgorithm, nFeedback);
	CDexed D (8, Rate);
	D.setEngineType (MSFA);
	D.seedPhase (12345);
	D.activate ();
	D.loadVoiceParameters (V);
	std::vector<float> Out (Chunk * Chunks);
	for (unsigned i = 0; i < Chunks; i++)
	{
		if (i == 0) D.keydown (57, 100);
		if (i == 10) D.keydown (64, 80);
		if (i == 40) { D.keyup (57); D.keyup (64); }
		D.getSamples (&Out[i * Chunk], Chunk);
	}
	return Out;
}

static bool Same (const std::vector<float> &a, const std::vector<float> &b, unsigned *pAt)
{
	for (unsigned i = 0; i < a.size (); i++)
		if (a[i] != b[i]) { *pAt = i; return false; }
	return true;
}

static float Peak (const std::vector<float> &a)
{
	float p = 0;
	for (float x : a) { if (!(fabsf (x) < 1e9f)) return INFINITY; p = fmaxf (p, fabsf (x)); }
	return p;
}

static bool Set (int nSlot, const std::vector<int> &Bytes)
{
	FmCore::ExtAlgorithm a;
	memset (&a, 0, sizeof a);
	a.steps = Bytes[0], a.level = Bytes[1], a.trim = (int8_t) (Bytes[2] - 8);
	if (Bytes.size () != 3 + 16u * a.steps) return false;
	for (unsigned i = 0; i < a.steps; i++)
	{
		const int *p = &Bytes[3 + 16 * i];
		FmCore::ExtStep &s = a.step[i];
		s.n = p[0], s.loop = p[1], s.out = p[2], s.fresh = p[3];
		for (int k = 0; k < 6; k++) s.ops[k] = p[4 + k], s.in[k] = p[10 + k];
	}
	return FmCore::set_extended (nSlot, &a);
}

int main (void)
{
	Sin::init ();
	std::map<std::string, std::vector<int> > Prog;
	char Line[1024];
	while (fgets (Line, sizeof Line, stdin))
	{
		char *p = strtok (Line, " \n");
		if (!p) continue;
		std::string Name = p;
		std::vector<int> B;
		while ((p = strtok (NULL, " \n"))) B.push_back (atoi (p));
		Prog[Name] = B;
	}
	const int Slot = 32;		// (algorithm 33)

	// The DX7's 32
	int nSame = 0;
	for (int n = 1; n <= 32; n++)
	{
		char Name[16];
		snprintf (Name, sizeof Name, "dx7-%d", n);
		if (!Set (Slot, Prog[Name])) { Check (false, "%s: set_extended takes it", Name); continue; }
		std::vector<float> A = Play (n - 1, 7), B = Play (Slot, 7);
		unsigned at = 0;
		bool bSame = Same (A, B, &at);
		if (!bSame) Check (false, "%s: as the DX7's (differs at sample %u: %g, %g)", Name, at, A[at], B[at]);
		nSame += bSame;
	}
	Check (nSame == 32, "the DX7's 32 in the extended mode, sample for sample: %d of 32", nSame);

	// compute_loop of one operator: compute_fb_wave
	{
		int32_t A[_N_], B[_N_], fa[2] = { 0, 0 }, fb[2] = { 0, 0 };
		bool bOK = true;
		const uint8_t Waves[3] = { 0, 3, FmOpKernel::WaveEven };
		for (int w = 0; w < 3; w++)
		{
			fa[0] = fa[1] = fb[0] = fb[1] = 0;
			FmOpKernel::LoopOp o = { Waves[w], 40, 0, NULL, NULL, NULL, 0, 1 << 20, 1 << 22, 1 << 23 };
			for (int blk = 0; blk < 20; blk++)
			{
				FmOpKernel::compute_fb_wave (Waves[w], 40, NULL, A, o.phase, o.freq, o.gain1, o.gain2, fa, 2, false);
				FmOpKernel::compute_loop (1, &o, B, false, fb, 2);
				bOK = bOK && !memcmp (A, B, sizeof A) && !memcmp (fa, fb, sizeof fa);
				o.phase += o.freq << LG_N;
			}
		}
		Check (bOK, "compute_loop of one operator: as compute_fb_wave (the sine, W3, even)");
	}

	// compute_loop of three: a reference
	{
		FmOpKernel::LoopOp o[3] = {
			{ 0, 0, 0, NULL, NULL, NULL, 0, 1 << 19, 1 << 22, 1 << 23 },
			{ 0, 0, 0, NULL, NULL, NULL, 1 << 20, 3 << 19, 1 << 23, 1 << 22 },
			{ 0, 0, 0, NULL, NULL, NULL, 1 << 21, 1 << 19, 1 << 24, 1 << 24 } };
		int32_t In[_N_], Out[_N_], Ref[_N_], fb[2] = { 100, -50 };
		for (int i = 0; i < _N_; i++) In[i] = (i * 70001) % (1 << 22) - (1 << 21);
		o[1].input = In;
		int32_t y0 = fb[0], y = fb[1];
		int32_t ph[3], g[3], dg[3];
		for (int k = 0; k < 3; k++)
		{
			ph[k] = o[k].phase, g[k] = o[k].gain1;
			dg[k] = (o[k].gain2 - o[k].gain1 + (_N_ >> 1)) >> LG_N;
		}
		for (int i = 0; i < _N_; i++)
		{
			int32_t x = (y0 + y) >> 4;	// (fb_shift 3)
			for (int k = 0; k < 3; k++)
			{
				g[k] += dg[k];
				int32_t v = Sin::lookup (ph[k] + x + (k == 1 ? In[i] : 0));
				x = (int32_t) (((int64_t) v * g[k]) >> 24);
				ph[k] += o[k].freq;
			}
			y0 = y, y = x;
			Ref[i] = x;
		}
		FmOpKernel::compute_loop (3, o, Out, false, fb, 3);
		Check (!memcmp (Out, Ref, sizeof Out) && fb[0] == y0 && fb[1] == y,
		       "compute_loop of three, an input on the second: as the reference");
	}

	// Algorithm 4's shape, its loop off: algorithm 4 at feedback 0
	{
		Check (Set (Slot, Prog["loop3-off"]), "loop3-off: set_extended takes it");
		unsigned at = 0;
		std::vector<float> A = Play (3, 0), B = Play (Slot, 7);
		Check (Same (A, B, &at), "loop3-off: algorithm 4 at feedback 0, sample for sample");
	}
	{
		Check (Set (Slot, Prog["loop3"]), "loop3: set_extended takes it");
		std::vector<float> B = Play (Slot, 7), C = Play (3, 7), D = Play (3, 0);
		unsigned at = 0;
		float p = Peak (B);
		Check (p > 0.01f && p < 8.0f, "loop3: sounds, bounded (peak %g)", p);
		Check (!Same (B, C, &at) && !Same (B, D, &at), "loop3: not the one-operator feedback, nor none");
	}
	for (const char *Name : { "pairs", "upward" })
	{
		Check (Set (Slot, Prog[Name]), "%s: set_extended takes it", Name);
		std::vector<float> B = Play (Slot, 7);
		float p = Peak (B);
		Check (p > 0.01f && p < 8.0f, "%s: sounds, bounded (peak %g)", Name, p);
	}

	// Refused
	{
		std::vector<int> Good = Prog["loop3"];
		auto Bad = [&] (const char *pWhat, int nAt, int nValue)
		{
			std::vector<int> B = Good;
			B[nAt] = nValue;
			Check (!Set (Slot + 1, B), "refused: %s", pWhat);
		};
		// (step 1 of loop3: the loop: bytes 3.. n loop out fresh ops[6] in[6])
		Bad ("no steps", 0, 0);
		Bad ("level 9", 1, 9);
		Bad ("trim past 8", 2, 17);
		Bad ("an operator twice", 3 + 4 + 1, Good[3 + 4]);
		Bad ("an operator past OP1", 3 + 4, 6);
		Bad ("n > 1 without the loop", 3 + 1, 0);
		Bad ("no output", 3 + 2, 0);
		Bad ("fresh output", 3 + 3, 1);
		Bad ("a signal before it is written", 3 + 10, 1);
		Bad ("a signal past 6", 3 + 10, 7);
		std::vector<int> Two = Good;		// the second step a loop too
		Two[3 + 16 + 1] = 1;
		Check (!Set (Slot + 1, Two), "refused: two loops");
		Check (!FmCore::set_extended (FmCore::Algorithms, 0) && !FmCore::set_extended (5, 0),
		       "refused: a slot not 33-64");
	}

	// Back: set_algorithm, as algorithm 1 again
	{
		Set (Slot, Prog["pairs"]);
		FmCore::set_algorithm (Slot, NULL);
		unsigned at = 0;
		std::vector<float> A = Play (0, 7), B = Play (Slot, 7);
		Check (Same (A, B, &at), "back: set_algorithm (NULL), as algorithm 1, sample for sample");
	}

	printf ("%s\n", s_nFailed ? "FAILED" : "all passed");
	return s_nFailed ? 1 : 0;
}
