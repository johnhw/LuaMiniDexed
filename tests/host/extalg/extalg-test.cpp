// Host test of a script's algorithms (33-128) (synth_dexed's extalg:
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
//   pairs, upward shapes the DX7 has not: sound, bounded
//   morph         compute_loop's morph as compute_wave's; a glide ends exactly
//   morph edit    a voice edit under a held note glides its morph too
//   many          compute_loops as compute_loop one by one: each wave, inputs,
//                 oversampled
//   together      four notes at once (FmCore::render) as one at a time, sample
//                 for sample
//   several       two loops of three, each alone (the other at 0) as that
//                 loop by itself; both at 0 as algorithm 4 at 0; operators
//                 on themselves; all six; sound, bounded
//   switch        a held note between the extended and classic path, each
//                 engine: no jump in level
//   redefine      a slot redefined under a playing note: heard from the next block
//   torn          ext_read while another thread redefines: never torn
//   refused       programs set_extended refuses
//   back          a slot taken back (set_extended NULL), and one never defined:
//                 as algorithm 1, on each engine
//   carriers      get_carrier_operators: the operators heard, no modulator, in
//                 the DX7's 32; a modulator held by its level 4 neither keeps
//                 a finished note counted as playing nor its voice from the
//                 next note, which takes it and not one still ringing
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
#include <atomic>
#include <thread>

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
	using Dexed::voices;
	void Run (unsigned nChunks) { float B[Chunk]; while (nChunks--) getSamples (B, Chunk); }
};

// FmCore's table: the operators that write to neither bus are heard
struct CFlags : public FmCore
{
	static uint8_t Heard (int nAlgorithm)
	{
		uint8_t m = 0;
		for (int op = 0; op < 6; op++) m |= ((algorithms[nAlgorithm].ops[op] & 3) == 0) << op;
		return m;
	}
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
static std::vector<float> Play (int nAlgorithm, int nFeedback, int nEngine = MSFA)
{
	uint8_t V[156];
	Voice (V, nAlgorithm, nFeedback);
	CDexed D (8, Rate);
	D.setEngineType (nEngine);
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
	a.steps = Bytes[0];
	if (Bytes.size () != 1 + 18u * a.steps) return false;
	for (unsigned i = 0; i < a.steps; i++)
	{
		const int *p = &Bytes[1 + 18 * i];
		FmCore::ExtStep &s = a.step[i];
		s.n = p[0], s.loop = p[1], s.level = p[2], s.trim = (int8_t) (p[3] - 8);
		s.out = p[4], s.fresh = p[5];
		for (int k = 0; k < 6; k++) s.ops[k] = p[6 + k], s.in[k] = p[12 + k];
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

	// compute_loop's morph as the block kernel's (a loop of one, its
	// feedback off: compute_wave), the mix written back the same; a glide
	// from 50 to 0, and on to 99, ends at its amount exactly
	{
		float a[3] = { 1, 0.5f, 0.3f }, b[4] = { 0.2f, 1, 0, 0.6f };
		FmOpKernel::build_table (60, a, NULL, 3);
		FmOpKernel::build_table (61, b, NULL, 4);
		FmOpTables ta = { FmOpKernel::table (60), FmOpKernel::table (61), -1 }, tb = ta;
		int32_t A[_N_], B[_N_], fb[2] = { 0, 0 };
		uint32_t phase = 0;		// (it wraps: unsigned, where that is defined)
		const int32_t freq = 1 << 20;
		bool bOK = true;
		for (int blk = 0; blk < 300; blk++)
		{
			uint8_t amount = blk < 10 ? 50 : blk < 150 ? 0 : 99;
			FmOpKernel::compute_wave (FmOpKernel::FirstTableWave, amount, &ta, A, NULL, (int32_t) phase, freq,
						  1 << 23, 1 << 23, false);
			FmOpKernel::LoopOp o = { FmOpKernel::FirstTableWave, amount, 0, &tb, NULL, NULL, (int32_t) phase, freq,
						 1 << 23, 1 << 23 };
			FmOpKernel::compute_loop (1, &o, B, false, fb, 16);
			bOK = bOK && !memcmp (A, B, sizeof A) && ta.mix == tb.mix;
			phase += (uint32_t) freq << LG_N;
			if (blk == 149) Check (ta.mix == 0, "a morph's glide to 0 ends at 0 (mix %d)", ta.mix);
		}
		Check (ta.mix == 65536, "a morph's glide to 99 ends at 99 (mix %d)", ta.mix);
		Check (bOK, "compute_loop's morph as compute_wave's, the mix the same at each block");
	}

	// A morph's amount moved by a voice edit under a held note glides across
	// the block, as a modulated one does: at the first sample it has hardly
	// left the note without the edit
	{
		uint8_t V[156];
		Voice (V, 31, 0);
		for (int op = 0; op < 5; op++) V[op * 21 + 16] = 0;	// OP1 alone
		V[5 * 21 + 5] = 99;
		float a[1] = { 1 }, b[3] = { 0, 1, 0.5f }, First = 0, Most = 0;
		FmOpKernel::build_table (60, a, NULL, 1);
		FmOpKernel::build_table (61, b, NULL, 3);
		for (int n = 40; n < 64; n++)
		{
			float Out[2][_N_];
			for (int edit = 0; edit < 2; edit++)
			{
				CDexed D (1, Rate);
				uint8_t Ext[OP_EXT_SIZE] = { FmOpKernel::FirstTableWave };
				D.setEngineType (MSFA);
				D.seedPhase (1);
				D.loadVoiceParameters (V);
				D.setOpExt (0, Ext);
				static const int8_t Slots[] = { 60, 61 };
				D.setOpTables (0, Slots, 2);
				D.keydown (57, 100);
				for (int blk = 0; blk < n; blk++) D.getSamples (Out[edit], _N_);
				Ext[OP_EXT_P1] = edit ? 99 : 0;
				D.setOpExt (0, Ext);
				D.doRefreshVoice ();
				D.getSamples (Out[edit], _N_);
			}
			First = fmaxf (First, fabsf (Out[1][0] - Out[0][0]));
			for (int i = 0; i < _N_; i++) Most = fmaxf (Most, fabsf (Out[1][i] - Out[0][i]));
		}
		Check (Most > 0.01f && First < 0.1f * Most, "a voice edit moves a held note's morph in a glide "
		       "(the first sample by %g, the block's by up to %g)", First, Most);
	}

	// A list of tables made shorter under a held note at its far end (another
	// wave chosen): its place is held to the new list, so it plays the new
	// last table at once, no louder than full scale
	{
		uint8_t V[156];
		Voice (V, 31, 0);
		for (int op = 0; op < 5; op++) V[op * 21 + 16] = 0;	// OP1 alone
		V[5 * 21 + 5] = 99;
		static const int8_t Slots[] = { 60, 61, 60, 61, 60, 61, 60, 61 };
		float a[1] = { 1 }, b[3] = { 0, 1, 0.5f }, Out[2][_N_], Most = 0;
		FmOpKernel::build_table (60, a, NULL, 1);
		FmOpKernel::build_table (61, b, NULL, 3);
		for (int t = 0; t < 2; t++)
		{
			CDexed D (1, Rate);
			uint8_t Ext[OP_EXT_SIZE] = { FmOpKernel::FirstTableWave, 99 };
			D.setEngineType (MSFA);
			D.seedPhase (1);
			D.loadVoiceParameters (V);
			D.setOpExt (0, Ext);
			D.setOpTables (0, Slots, t ? 8 : 2);
			D.keydown (57, 100);
			for (int blk = 0; blk < 50; blk++) D.getSamples (Out[t], _N_);
			D.setOpTables (0, Slots, 2);
			D.getSamples (Out[t], _N_);
		}
		for (int i = 0; i < _N_; i++) Most = fmaxf (Most, fabsf (Out[1][i] - Out[0][i]));
		Check (Most == 0, "8 tables made 2 under a held note at the last: the second, at once (off by %g)", Most);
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

	// compute_loops: as compute_loop one by one, for each length and
	// several counts (played four side by side), with feedback and without, each
	// wave (the tables' glides and the noises go on alike), inputs, and oversampled.
	// One loop in five has waves of its own: it is not played with the others
	{
		int nBad = 0;
		uint32_t r = 2463534242u;
		auto Rand = [&r] () { r ^= r << 13; r ^= r >> 17; r ^= r << 5; return (int32_t) (r >> 1); };
		static const uint8_t Waves[] = { 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 16, 17, 18, 99 };
		static const FmTableSeq List = { { 50, 51, 52, 53 }, 4 };
		for (int t = 0; t < 4; t++)
		{
			float a[5];
			for (float &f : a) f = 0.2f + (Rand () & 0xffff) / 65536.0f;
			FmOpKernel::build_table (50 + t, a, NULL, 5);
		}
		static int32_t In[3][_N_];
		for (auto &rIn : In) for (int32_t &n : rIn) n = Rand () % (1 << 24) - (1 << 23);
		for (int n = 1; n <= 6; n++)
			for (int count = 1; count <= 9; count++)
			for (int over = 1; over <= 32; over *= 4)
			{
				struct TSide
				{
					FmOpKernel::Loop L[9];
					int32_t Out[9][_N_], Fb[9][64];
					FmOpTables Tables[9][6];
					FmNoise Noise[9][6];
				};
				static TSide A, B;
				uint8_t Wave[6];
				for (uint8_t &w : Wave) w = Waves[Rand () % sizeof Waves];
				for (int c = 0; c < count; c++)
				{
					FmOpKernel::Loop &l = A.L[c];
					l.n = n;
					l.add = Rand () % 2;
					l.fb_shift = c % 4 == 3 ? 16 : 1 + Rand () % 8;
					for (int32_t &x : A.Out[c]) x = Rand () % (1 << 24);
					for (int32_t &x : A.Fb[c]) x = Rand () % (1 << 24) - (1 << 23);
					const bool bOwn = Rand () % 5 == 0;
					for (int k = 0; k < n; k++)
					{
						const uint8_t w = bOwn ? Waves[Rand () % sizeof Waves] : Wave[k];
						A.Tables[c][k] = { w == 99 ? NULL : FmOpKernel::table (50),
								   w > 16 ? FmOpKernel::table (51) : NULL, Rand () % 65536,
								   0, w == 18 ? &List : NULL };
						FmOpKernel::seed_noise (&A.Noise[c][k], Rand ());
						l.op[k] = { w, (uint8_t) (Rand () % 4 ? Rand () % 100 : 0), (uint8_t) (Rand () % 100),
							    NULL, NULL, Rand () % 3 ? NULL : In[Rand () % 3],
							    Rand (), Rand () % (1 << 22), Rand () % (1 << 24), Rand () % (1 << 24) };
					}
				}
				B = A;
				for (TSide *p : { &A, &B })
					for (int c = 0; c < count; c++)
					{
						p->L[c].output = p->Out[c];
						p->L[c].fb_buf = p->Fb[c];
						for (int k = 0; k < n; k++)
						{
							p->L[c].op[k].tables = &p->Tables[c][k];
							p->L[c].op[k].noise = &p->Noise[c][k];
						}
					}
				for (int blk = 0; blk < 3; blk++)
				{
					FmOpKernel::compute_loops (A.L, count, over);
					for (int c = 0; c < count; c++)
					{
						const FmOpKernel::Loop &l = B.L[c];
						FmOpKernel::compute_loop (n, l.op, l.output, l.add, l.fb_buf, l.fb_shift, over);
						bool bSame = !memcmp (A.Out[c], B.Out[c], sizeof A.Out[c])
							     && !memcmp (A.Fb[c], B.Fb[c], sizeof A.Fb[c]);
						for (int k = 0; k < n; k++)
							bSame = bSame && A.Tables[c][k].mix == B.Tables[c][k].mix
								&& !memcmp (A.Noise[c][k].rng, B.Noise[c][k].rng, sizeof A.Noise[c][k].rng);
						if (!bSame && nBad++ < 5)
							Check (false, "loop %d of %d, %d operators, %dx: not as alone", c, count, n, over);
					}
				}
			}
		Check (nBad == 0, "compute_loops: as compute_loop, 1-6 operators, 1-9 loops at once, every wave");
	}

	// Four notes at once (FmCore::render), and one: the same samples
	{
		int nSame = 0, nAll = 0;
		for (const char *Name : { "loop3", "loop3-off", "dx7-4", "dx7-6", "dx7-32", "upward",
					  "two3", "two3-a", "two3-b", "selfs", "six" })
		{
			Check (Set (Slot, Prog[Name]), "%s: set_extended takes it", Name);
			FmCore::together = 1;
			std::vector<float> A = Play (Slot, 7);
			FmCore::together = FmCore::Together;
			std::vector<float> B = Play (Slot, 7);
			unsigned at = 0;
			bool bSame = Same (A, B, &at);
			if (!bSame) Check (false, "%s: together as alone (differs at sample %u: %g, %g)", Name, at, A[at], B[at]);
			nSame += bSame, nAll++;
		}
		Check (nSame == nAll, "four notes at once, as one by one: %d of %d", nSame, nAll);
	}

	// Several loops
	{
		auto Is = [&] (const char *a, const char *b, int nFb)
		{
			Set (Slot, Prog[a]);
			std::vector<float> A = Play (Slot, nFb);
			Set (Slot, Prog[b]);
			std::vector<float> B = Play (Slot, nFb);
			unsigned at = 0;
			return Same (A, B, &at);
		};
		Check (Is ("two3-a", "one3-a", 7), "two3, the second loop at 0: as the first alone, sample for sample");
		Check (Is ("two3-b", "one3-b", 7), "two3, the first loop at 0: as the second alone, sample for sample");
		Check (Is ("selfs-off", "selfs-none", 7), "two operators on themselves at 0: as none");
		Set (Slot, Prog["two3-off"]);
		std::vector<float> A = Play (Slot, 7), B = Play (3, 0);
		unsigned at = 0;
		Check (Same (A, B, &at), "two3, both loops at 0: algorithm 4 at feedback 0, sample for sample");
		for (const char *Name : { "two3", "selfs", "six" })
		{
			Set (Slot, Prog[Name]);
			std::vector<float> C = Play (Slot, 7);
			float p = Peak (C);
			Check (p > 0.01f && p < 8.0f, "%s: sounds, bounded (peak %g)", Name, p);
		}
		Check (!Is ("two3", "one3-a", 7) && !Is ("two3", "one3-b", 7), "two3: neither loop alone");
		Check (!Is ("selfs", "selfs-none", 7), "selfs: not as none");
	}

	// A held note moved between the extended and the classic path on each
	// engine (its voice's algorithm switched, the DX7's 32 and its copy in
	// the extended mode): no jump in level at the switch (mki and opl keep
	// their gains in scales of their own: FmCore::gain_scale)
	{
		Check (Set (Slot, Prog["dx7-32"]), "dx7-32: set_extended takes it");
		for (int engine = 0; engine < 3; engine++)
		{
			uint8_t V[156];
			Voice (V, 31, 0);
			for (unsigned op = 0; op < 6; op++) V[op * 21 + 1] = V[op * 21 + 5] = 99, V[op * 21 + 16] = 90;
			CDexed D (8, Rate);
			D.setEngineType (engine);
			D.activate ();
			D.loadVoiceParameters (V);
			D.keydown (57, 100);
			std::vector<float> B (_N_);
			float steady = 0, worst = 1;
			for (int blk = 0; blk < 400; blk++)
			{
				if (blk >= 100 && blk % 50 == 0) D.setAlgorithm (blk % 100 == 0 ? 31 : Slot);
				D.getSamples (B.data (), _N_);
				float p = Peak (B);
				if (blk == 99) steady = p;
				if (blk >= 100 && blk % 50 == 0 && steady > 0)
					worst = fminf (worst, fminf (p / steady, steady / p));
			}
			Check (steady > 0.01f && worst > 0.9f, "engine %d: the extended and the classic path in turn, "
			       "no jump at a switch (worst %.2f of the level)", engine, worst);
		}
	}

	// A slot redefined while a note plays it: the engine's copy of the
	// program (FmCore::ext_program) follows, from the next block
	{
		auto Run = [&] (bool redefine)
		{
			Set (Slot + 3, Prog["two3"]);
			uint8_t V[156];
			Voice (V, Slot + 3, 5);
			CDexed D (1, Rate);
			D.activate ();
			D.loadVoiceParameters (V);
			D.keydown (57, 100);
			std::vector<float> B (_N_), Out;
			for (int blk = 0; blk < 40; blk++)
			{
				if (blk == 20 && redefine) Set (Slot + 3, Prog["six"]);
				D.getSamples (B.data (), _N_);
				if (blk == 19 || blk >= 21) Out.insert (Out.end (), B.begin (), B.end ());
			}
			return Out;
		};
		std::vector<float> X = Run (true), Z = Run (false);
		bool before = !memcmp (X.data (), Z.data (), _N_ * sizeof (float));
		bool after = memcmp (X.data () + _N_, Z.data () + _N_, (X.size () - _N_) * sizeof (float)) != 0;
		Check (before && after, "a slot redefined while a note plays it: the same before, the new program after");
	}

	// The program copied whole while another core redefines it (ext_read):
	// each copy is one program or the other, never half of each
	{
		FmCore::ExtAlgorithm a, b;
		std::vector<int> pa = Prog["two3"], pb = Prog["six"];
		Check (Set (Slot + 2, pa), "two3: set_extended takes it");
		auto Parse = [] (const std::vector<int> &B, FmCore::ExtAlgorithm &x)
		{
			memset (&x, 0, sizeof x);
			x.steps = B[0];
			for (unsigned i = 0; i < x.steps; i++)
			{
				const int *p = &B[1 + 18 * i]; FmCore::ExtStep &s = x.step[i];
				s.n = p[0], s.loop = p[1], s.level = p[2], s.trim = (int8_t) (p[3] - 8), s.out = p[4], s.fresh = p[5];
				for (int k = 0; k < 6; k++) s.ops[k] = p[6 + k], s.in[k] = p[12 + k];
			}
		};
		Parse (pa, a); Parse (pb, b);
		std::atomic<bool> stop (false);
		std::thread w ([&] { for (int i = 0; !stop; i++) FmCore::set_extended (Slot + 2, (i & 1) ? &b : &a); });
		long reads = 0, torn = 0, failed = 0;
		for (int i = 0; i < 2000000; i++)
		{
			FmCore::ExtAlgorithm c;
			if (!FmCore::ext_read (Slot + 2 - FmCore::ClassicAlgorithms, &c)) { failed++; continue; }
			reads++;
			torn += memcmp (&c, &a, sizeof c) != 0 && memcmp (&c, &b, sizeof c) != 0;
		}
		stop = true;
		w.join ();
		Check (torn == 0 && reads > 0, "ext_read while it is redefined: %ld copies, %ld torn (%ld waited out)",
		       reads, torn, failed);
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
		// (step 1 of loop3, the loop, from byte 1: n loop level trim out
		// fresh ops[6] in[6])
		Bad ("no steps", 0, 0);
		Bad ("level 9", 1 + 2, 9);
		Bad ("trim past 8", 1 + 3, 17);
		Bad ("an operator twice", 1 + 6 + 1, Good[1 + 6]);
		Bad ("an operator past OP1", 1 + 6, 6);
		Bad ("n > 1 without the loop", 1 + 1, 0);
		Bad ("no output", 1 + 4, 0);
		Bad ("fresh output", 1 + 5, 1);
		Bad ("a signal before it is written", 1 + 12, 1);
		Bad ("a signal past 6", 1 + 12, 7);
		std::vector<int> Two = Good;		// the second step a loop too: fine
		Two[1 + 18 + 1] = 1;
		Check (Set (Slot + 1, Two), "taken: two loops");
		Two[1 + 18 + 2] = 9;
		Check (!Set (Slot + 1, Two), "refused: the second loop's level 9");
		Check (!FmCore::set_extended (FmCore::Algorithms, 0) && !FmCore::set_extended (5, 0),
		       "refused: a slot not 33-128");
	}

	// Back: set_extended (NULL), and a slot never defined: as algorithm 1
	{
		Set (Slot, Prog["pairs"]);
		Check (FmCore::get_carrier_operators (Slot) == 0x38, "a script's carriers: OP1, OP2 and OP3");
		Check (FmCore::set_extended (Slot, NULL) && !FmCore::set_extended (5, NULL), "back: a script's slot, not the DX7's");
		Check (FmCore::get_carrier_operators (Slot) == FmCore::get_carrier_operators (0), "back: algorithm 1's carriers");
		for (int engine = 0; engine < 3; engine++)
		{
			unsigned at = 0;
			std::vector<float> A = Play (0, 7, engine), B = Play (Slot, 7, engine), C = Play (127, 7, engine);
			Check (Same (A, B, &at) && Same (A, C, &at) && Peak (A) > 0.01f,
			       "engine %d: taken back, and never defined (128): as algorithm 1, sample for sample", engine);
		}
	}

	// Carriers
	{
		int nRight = 0;
		for (int a = 0; a < 32; a++) nRight += FmCore::get_carrier_operators (a) == CFlags::Heard (a);
		Check (nRight == 32, "the carriers are the operators heard: %d of 32", nRight);
		for (int a : { 0, 6, 12, 15, 19 })	// 1; 7, 13, 16, 20: a modulator adds to a bus
		{
			uint8_t V[156];
			Voice (V, a, 0);
			for (int op = 0; op < 6; op++)
			{
				bool bHeard = CFlags::Heard (a) >> op & 1;
				uint8_t *p = V + op * 21;
				p[0] = p[1] = p[2] = p[4] = p[5] = p[6] = 99;
				p[3] = bHeard ? 60 : 99;	// a carrier rings a while,
				p[7] = bHeard ? 0 : 99;		// a modulator stays up
				p[16] = bHeard ? 99 : 80;
			}
			CDexed D (2, Rate);
			D.setEngineType (MSFA);
			D.loadVoiceParameters (V);
			D.keydown (60, 100);
			D.keydown (48, 100);
			D.Run (4);
			D.keyup (48);
			D.Run (3000);
			D.keyup (60);
			D.Run (40);			// 60 rings, 48 has long finished
			D.keydown (72, 100);
			bool bRight = false;
			for (int v = 0; v < 2; v++) if (D.voices[v].key == 60) bRight = true;
			D.keyup (72);
			D.Run (3000);
			Check (bRight && D.getNumNotesPlaying () == 0,
			       "algorithm %d, its modulators held: a new note takes the finished voice, not the ringing one%s; "
			       "none counted after the release (%d)", a + 1, bRight ? "" : " (it took it)", D.getNumNotesPlaying ());
		}
	}

	printf ("%s\n", s_nFailed ? "FAILED" : "all passed");
	return s_nFailed ? 1 : 0;
}
