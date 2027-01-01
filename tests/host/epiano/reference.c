/* Made with the original by reference.sh: what it makes of cases.h. Written out: the sum of its strikes' numbers, then for each case
 * and window the peak, a float, and the samples as parts of it, int16. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "rhodes-nodither.c"
#include "knobs.h"
#include "cases.h"

static void fresh(const float *c, int type)
{
	epiano_params_t p = { 0 };
	epiano_knobs_t k;
	memset(rv, 0, sizeof rv); memset(rh_st, 0, sizeof rh_st); memset(&rh_txf, 0, sizeof rh_txf);
	rh_quiet_blocks = 0; ev_r = ev_w;
	p.type = type; p.tone = c[1]; p.bark = c[2]; p.bell = c[3]; p.hammer = c[4]; p.decay = c[5]; p.release = c[6];
	epiano_knobs(&k, &p);			/* (ours: the same knobs for both) */
	rh_type = k.type; rh_tone_off = k.tone_off; rh_bark_s = k.bark_s; rh_bark_g = k.bark_g; rh_bell = k.bell; rh_ham = k.ham;
	rh_k_decay = (int32_t)(k.k_decay * 65536.0f); rh_k_rel = (int32_t)(k.k_rel * 65536.0f);
	rh_thump = rh_felt = rh_knock = rh_pnz = 0;
}

int main(void)
{
	static int32_t b[LetGo + Window];
	uint32_t h = 0x811C9DC5u;
	FOR_STRIKES
	{
		const rh_voice_t *v = &rv[0];
		float f;
		int m;
		fresh(Case[k], type);
		rh_init(&rv[0], key, vel);
		for (m = 0; m < 4; m++) { int32_t n; f = (float)v->m[m].b * (v->m[m].live ? 1.0f / 1073741824.0f : 0); memcpy(&n, &f, 4); h = Sum(h, n); }
		h = Sum(Sum(Sum(Sum(Sum(Sum(Sum(h, v->gain), v->kl), v->okl), v->pamp), v->prate), v->pphys), v->off);
	}
	fwrite(&h, 4, 1, stdout);
	for (int k = 0; k < Cases; k++)
	{
		const float *c = Case[k];
		fresh(c, (int)c[0]);
		for (int i = 0; i < LetGo + Window; i += Chunk)
		{
			if (i == 0) rh_note_on((int)c[7], (int)c[8]);
			if (i == Again && c[9] > 0) rh_note_on((int)c[7], (int)c[9]);
			if (i == LetGo) rh_note_off((int)c[7], 64);
			rh_render(b + i, Chunk);
		}
		for (int w = 0; w < Windows; w++)
		{
			int32_t peak = 1;
			float f;
			for (int i = 0; i < Window; i++) { int32_t a = abs(b[At[w] + i]); if (a > peak) peak = a; }
			f = (float)peak / 1048576.0f;
			fwrite(&f, 4, 1, stdout);
			for (int i = 0; i < Window; i++) { int16_t s = (int16_t)((int64_t)b[At[w] + i] * 32767 / peak); fwrite(&s, 2, 1, stdout); }
		}
	}
	return 0;
}
