/* SPDX-License-Identifier: GPL-3.0-only */
/* Copyright (C) 2026 Leonardo Mirabal (Frodhes)
 * Changed for LuaMiniDexed, January 2027: PROVENANCE.md says what and why.
 *
 * epiano.c: see epiano.h. Two parts. "The strike" is the original's (its functions' names are kept, so that the two can be compared):
 * what a key, a velocity and the knobs make of the tables, in integers. Its units: Q25 is a gap, the pickup's distance, times 2^25;
 * Q15, Q16, Q30 are 1 times that. "The sound" is ours, after the original's rh_voice_sub and what it calls: in floats, in gaps,
 * and each thing that goes by time goes by the rate. */
#include "epiano.h"
#include <math.h>
#include <string.h>

/* ---- The tables */
typedef struct { int32_t sh, ch, th, d, drel, cr, b; } rh_mode_t;	/* (th: half the angle a sample; d, drel: the decay a sample; b: the force) */
typedef struct
{
	rh_mode_t m[4];			/* V1, which is the note, V2, the tone bar's, O1, O2, the tine's overtones */
	int32_t off, gain, kill, hc, pk;
	uint16_t prate, life;
	uint8_t band, fam, res, pad;
} rh_key_t;
typedef struct { int32_t off_delta, bark, bark_g, bell, ham; uint8_t nbody, drive_row; } rh_type_t;
#define RH_MK_N 12
#include "tables.h"

/* ---- The strike */
#define Q30 (1 << 30)
static inline int32_t mul16(int32_t a, int32_t b) { return (int32_t)(((int64_t)a * b) >> 16); }
static inline int32_t lerp8(const uint16_t *t, uint32_t i, uint32_t f) { return (int32_t)t[i] + ((((int32_t)t[i + 1] - (int32_t)t[i]) * (int32_t)f) >> 8); }

#define RH_V1 0u
#define RH_V2 1u
#define RH_V2_GATE_LO 29u
#define RH_V2_GATE_HI 39u
#define RH_O1 2u
#define RH_O2 3u
#define RAMP_SUB 5u
#define RH_TOP_V1 110u
#define RH_TOP_SL 6u
#define RH_TOP_KA 15u
#define RH_TOP_KB 40u
#define RH_KU_DEF 1638u
#define RH_FELT_FULL 16384
#define RH_ATK_A 6200u
#define RH_ATK_V 96u
#define RH_DYN_V_HI 127u
#define RH_DYN_K_LO 82u
#define RH_DYN3_K_LO 99u
#define RH_BELL_K0 60u
#define RH_BELL_K1 72u
#define RH_BELL_M 22938u
#define RH_BELL_TQ 131072
#define RH_HAM_M_LO (48u - RH_KEY_LO)
#define RH_HAM_M_HI (82u - RH_KEY_LO)
#define RH_HD_SUBS 2
#define RH_HD_DS 20971520
#define RH_HD_RS (3 * RH_HD_SUBS)
#define RH_HD_DH (-20971520)
#define RH_HD_AH (1731000 * RH_HD_SUBS)
#define RH_HD_WAIT (552u / RH_HD_SUBS)
#define RH_HD_STEPS (16536u / RH_HD_SUBS)
#define RH_KAP_HI 48u

static const uint16_t RH_MK_F[32] = {32768,33486,34219,34968,35734,36516,37316,38133,38968,39821,40693,41584,42495,43425,44376,45348,46341,47356,48393,49452,50535,51642,52773,53928,55109,56316,57549,58809,60097,61413,62757,64132};
static const uint16_t RH_DYN_V[RH_DYN_V_HI] = {
	11627, 11627, 11627, 11627, 11627, 11627, 11627, 11627, 11627, 11627, 11627, 11666, 11781, 11969, 12227, 12554,
	12949, 13413, 13944, 14543, 15210, 15943, 16744, 17608, 18535, 19277, 19633, 19693, 19563, 19354, 19176, 19137,
	19343, 19699, 20028, 20315, 20548, 20714, 20798, 20789, 20675, 20510, 20356, 20213, 20085, 19973, 19877, 19801,
	19745, 19700, 19658, 19620, 19586, 19558, 19537, 19523, 19519, 19524, 19538, 19560, 19589, 19623, 19661, 19702,
	19745, 19802, 19884, 19982, 20089, 20196, 20296, 20379, 20439, 20479, 20514, 20544, 20571, 20597, 20621, 20647,
	20675, 20703, 20727, 20751, 20775, 20801, 20832, 20869, 20915, 20983, 21085, 21215, 21371, 21547, 21739, 21943,
	22154, 22394, 22685, 23014, 23372, 23748, 24129, 24503, 24857, 25194, 25529, 25863, 26197, 26533, 26873, 27218,
	27571, 27936, 28313, 28699, 29089, 29477, 29859, 30229, 30581, 30914, 31232, 31540, 31843, 32145, 32451};
static const uint16_t RH_DYN_K[RH_KEY_LO + RH_NKEY - RH_DYN_K_LO] = {
	32768, 32557, 31967, 31073, 29949, 28673, 27312, 25928, 24573, 23288, 22108, 21059, 20161, 19432, 18888, 18546,
	18427, 18427, 18427, 18427, 18427, 18427, 18427, 18427, 18427, 18427, 18427};
static const uint16_t RH_DYN_K3[RH_KEY_LO + RH_NKEY - 1u - RH_DYN3_K_LO] = {
	32058, 30663, 28858, 26793, 24576, 22294, 20017, 17800, 15684};
static const uint16_t RH_BELL_T[RH_BELL_K1 - RH_BELL_K0 - 1u] = {
	32123, 30341, 27648, 24273, 20442, 16384, 12326, 8495, 5120, 2427, 645};
static const uint8_t RH_HAM_M[] = {
	124, 104, 102, 143, 135, 128, 128, 128, 128, 128, 124, 114, 102, 153, 139, 128, 128, 128, 128,
	128, 117, 98, 76, 143, 135, 128, 128, 128, 128, 128, 128, 128, 128, 128, 97, 63, 29};
static const uint16_t RH_KAP[RH_KAP_HI - RH_KEY_LO] = {
	32477, 31715, 31865, 29582, 29786, 29854, 28789, 26940, 25860, 24895, 23983, 24132, 23168, 21530,
	20598, 19799, 16925, 14897, 12589, 10651, 8082, 6021, 4365, 3046, 1996, 1156, 508};

/* 2^(c / 32), by a table */
static uint32_t rh_mk_l(uint32_t c) { return ((uint32_t)RH_MK_F[c & 31u] << (c >> 5)) >> 7; }

/* a make-up of the level, Q12, by velocity: a row has one each 8 steps from 40 on */
static uint32_t rh_mk_q12(const uint8_t *row, uint32_t vel)
{
	uint32_t u = vel < 40u ? 0u : vel - 40u;
	const uint8_t *m = row + (u >> 3);
	uint32_t c = ((uint32_t)m[0] << 3) + (uint32_t)(((int32_t)m[1] - (int32_t)m[0]) * (int32_t)(u & 7u));
	int32_t x0 = (int32_t)rh_mk_l(c >> 3), x1 = (int32_t)rh_mk_l((c >> 3) + 1u);
	return (uint32_t)(x0 + (((x1 - x0) * (int32_t)(c & 7u)) >> 3));
}

static uint32_t rh_top_w(uint32_t key)
{
	uint32_t w = key - RH_TOP_KA;
	if (w >= RH_TOP_KB - RH_TOP_KA) return 0;
	w = w > RH_TOP_KB - key ? RH_TOP_KB - key : w;
	return w > 4u ? 4u : w;
}

/* the clean top: how much less the hardest strikes swing a high tine, so as not to alias; g8: and how much louder they are made for it (1/256 octave) */
static uint32_t rh_top_x(const epiano_knobs_t *R, uint32_t key, uint32_t vel, uint32_t *g8)
{
	uint32_t r = RH_TOP_R[R->type & 3u][key], span = RH_TOP_S[R->type & 3u][key], g = RH_TOP_G[R->type & 3u][key], u;
	*g8 = 0;
	r = (r * RH_TOP_K[key]) >> 7;
	g = (g * RH_TOP_K[key]) >> 7;
	if (span) {
		if (!r || vel + span <= 127u) return 0;
		u = vel + span - 127u;
		*g8 = (r * 8u * u) / span + (g * 8u * u * u) / (span * span);
		return (r * 8u * u) / span;
	}
	span = r + (r >> 2);
	if (!r || vel + span <= 127u) return 0;
	u = vel + span - 127u;
	{
		uint32_t v0 = 127u - span > RH_TOP_V1 ? 127u - span : RH_TOP_V1, w = rh_top_w(key);
		if (vel > v0 && w) {
			uint32_t c = (r * 8u * (u - (((vel - v0) * (16u - RH_TOP_SL) * w) >> 6))) / span;
			*g8 = c + (g * 8u * u) / span;
			return c;
		}
	}
	*g8 = ((r + g) * 8u * u) / span;
	return (r * 8u * u) / span;
}

static uint32_t rh_q12_of(uint32_t c8)
{
	uint32_t x0 = rh_mk_l(c8 >> 3), x1 = rh_mk_l((c8 >> 3) + 1u);
	return x0 + (((x1 - x0) * (c8 & 7u)) >> 3);
}

/* the swing's part of it, Q12 */
static uint32_t rh_top_q12(const epiano_knobs_t *R, uint32_t key, uint32_t vel)
{
	uint32_t g8, c8 = rh_top_x(R, key, vel, &g8);
	return c8 ? rh_q12_of(1024u - c8) : 4096u;
}

/* the level's */
static uint32_t rh_top_g12(const epiano_knobs_t *R, uint32_t key, uint32_t vel)
{
	uint32_t g8;
	return rh_top_x(R, key, vel, &g8) ? rh_q12_of(1024u + g8) : 4096u;
}

/* all that makes up the level, Q12 */
static uint32_t rh_drv_mkt(const epiano_knobs_t *R, uint32_t key, uint32_t vel)
{
	uint32_t m = rh_mk_q12(RH_DRV_MK[R->type & 3u][key], vel), g = rh_top_g12(R, key, vel);
	return g == 4096u ? m : (uint32_t)(((uint64_t)m * g) >> 12);
}

/* how much softer a soft strike is than its physics, Q15 */
static uint32_t rh_dyn(const epiano_knobs_t *R, uint32_t n, uint32_t vel, uint32_t lt)
{
	uint32_t g = vel < RH_DYN_V_HI && !lt ? RH_DYN_V[vel] : 32768u;
	if (n > RH_KEY_LO + RH_NKEY - 1u) n = RH_KEY_LO + RH_NKEY - 1u;
	if (n >= RH_DYN_K_LO) g = (g * RH_DYN_K[n - RH_DYN_K_LO]) >> 15;
	if (n > RH_DYN3_K_LO && R->type == 3u) g = (g * RH_DYN_K3[n - RH_DYN3_K_LO - 1u]) >> 15;
	return g;
}

/* Bell at key n: from key 60 up no more than the instrument has */
static int32_t rh_bell_at(const epiano_knobs_t *R, uint32_t n)
{
	int32_t b = R->bell;
	if (b <= 65536 || n <= RH_BELL_K0) return b;
	if (n >= RH_BELL_K1) return 65536;
	return 65536 + (int32_t)(((int64_t)(b - 65536) * RH_BELL_T[n - RH_BELL_K0 - 1u]) >> 15);
}

/* the type's own share of the overtones, with Bell and Tone as they are */
static int32_t rh_ty_bell(const epiano_knobs_t *R, int32_t tb)
{
	int32_t x = R->bell - RH_BELL_TQ, r = tb, to = R->tone_off;
	uint32_t t, f, k, p, d, sat, pe;
	if (tb <= 65536) return tb;
	if (x > 0) {
		x = (int32_t)(((uint32_t)x * 535u) >> 10);
		if (x > 65536) x = 65536;
		r = tb - (int32_t)((((int64_t)tb * 17039) >> 16) * x >> 16);
	}
	if (to >= 0 || R->bell <= 65536) return r;
	t = (uint32_t)(-to) >> 8;
	f = (uint32_t)(((uint64_t)t * (196608u - t)) >> 17);
	k = (uint32_t)R->bell;
	p = (uint32_t)(((uint64_t)(uint32_t)r * k) >> 16);
	d = (uint32_t)(((uint64_t)(uint32_t)tb * k) >> 16) - (uint32_t)tb;
	sat = (uint32_t)tb + (uint32_t)(((d >> 4) * (RH_BELL_M >> 4)) / ((d >> 4) + (RH_BELL_M >> 4)) << 4);
	if (sat >= p) return r;
	pe = p - (uint32_t)(((uint64_t)(p - sat) * f) >> 16);
	return (int32_t)((pe << 12) / (k >> 4));
}

static int32_t rh_dyn_gain(int32_t gain, uint32_t gd)
{
	return gd >= 32768u ? gain : (int32_t)(((int64_t)gain * gd) >> 15);
}

/* the output's gain for a strike, Q16: the swing has one law and the level another */
static int32_t rh_drive_g(const epiano_knobs_t *R, uint32_t key, uint32_t vel, uint32_t lt)
{
	uint32_t i = RH_VPOS_I[vel], f = RH_VPOS_F[vel];
	const uint16_t *pg = RH_PGF[key], *pd = RH_PDRV[key];
	int32_t q = (int32_t)pg[i] + ((((int32_t)pg[i + 1] - (int32_t)pg[i]) * (int32_t)f) >> 8);
	int32_t d = (int32_t)pd[i] + ((((int32_t)pd[i + 1] - (int32_t)pd[i]) * (int32_t)f) >> 8);
	uint32_t g = ((uint32_t)q << 15) / (uint32_t)(d < 1 ? 1 : d);
	if (g > 65535u) g = 65535u;
	g = (g * rh_dyn(R, key + RH_KEY_LO, vel, lt)) >> 15;
	return g < 1u ? 1 : (int32_t)g;
}

/* how hard the strike pushes the tine, Q15 */
static int32_t rh_pd(const epiano_knobs_t *R, uint32_t ki, uint32_t vel)
{
	uint32_t i = RH_VPOS_I[vel], f = RH_VPOS_F[vel], t = rh_top_q12(R, ki, vel);
	int32_t pd = (int32_t)RH_PDRV[ki][i] + ((((int32_t)RH_PDRV[ki][i + 1] - (int32_t)RH_PDRV[ki][i]) * (int32_t)f) >> 8);
	return t >= 4096u ? pd : (int32_t)(((uint32_t)pd * t) >> 12);
}

static int32_t rh_pdrv_at(const epiano_knobs_t *R, uint32_t ki, uint32_t vel)
{
	int32_t pd = rh_pd(R, ki, vel);
	return pd < 16 ? 16 : pd;
}

/* the type's own hammer */
static uint32_t rh_ty_ham(const epiano_knobs_t *R, uint32_t ki)
{
	int32_t h = RH_TYPE[R->type & 3u].ham;
	if (ki >= (h > 65536 ? RH_HAM_M_HI : RH_HAM_M_LO) && ki < RH_HAM_M_LO + sizeof RH_HAM_M)
		h = 65536 - (((65536 - h) * (int32_t)RH_HAM_M[ki - RH_HAM_M_LO]) >> 7);
	return (uint32_t)h;
}

/* how loud a note is with its tine resting at o, Q15 */
static int32_t rh_tone_a(const uint16_t *A, int32_t o)
{
	uint32_t u, i;
	int32_t f;
	if (o < RH_TG_O_LO) o = RH_TG_O_LO;
	u = (uint32_t)(o - RH_TG_O_LO);
	i = u >> RH_TG_SH; f = (int32_t)((u >> (RH_TG_SH - 15)) & 0x7FFFu);
	if (i >= RH_TG_N - 1u) return A[RH_TG_N - 1u];
	return A[i] + ((((int32_t)A[i + 1] - (int32_t)A[i]) * f) >> 15);
}

/* Tone above the middle: the gain that keeps the note as loud */
static int32_t rh_tone_gain(const epiano_knobs_t *R, int32_t gain, int32_t o64, int32_t o, uint32_t vel, uint32_t fam, uint32_t ki)
{
	const uint16_t *As = RH_TONE_A[fam & 1u][R->type & 3u][0], *Ah = RH_TONE_A[fam & 1u][R->type & 3u][1];
	int32_t a64, a, s, h;
	uint32_t g;
	const uint8_t *wt = RH_TONE_W[R->type & 3u][ki];
	uint32_t vi = RH_VPOS_I[vel], vf = RH_VPOS_F[vel] > 255u ? 255u : RH_VPOS_F[vel];
	int32_t w = (int32_t)wt[vi] + ((((int32_t)wt[vi + 1u] - (int32_t)wt[vi]) * (int32_t)vf) >> 8) - RH_TONE_W_Q;
	s = rh_tone_a(As, o64); h = rh_tone_a(Ah, o64); a64 = s + (h - s) * w / RH_TONE_W_Q;
	s = rh_tone_a(As, o); h = rh_tone_a(Ah, o); a = s + (h - s) * w / RH_TONE_W_Q;
	if (a64 < 1) a64 = 1;
	if (a64 > 0x3FFFF) a64 = 0x3FFFF;
	if (a < 1) a = 1;
	g = ((uint32_t)a64 << 14) / (uint32_t)a;
	if (g > (16u << 14)) g = 16u << 14;
	{
		int64_t r = ((int64_t)gain * g) >> 14;
		return r > 0x7FFFFFFF ? 0x7FFFFFFF : (int32_t)r;
	}
}

/* Bark on key ki: the low tines swing far as they are */
static inline int32_t rh_bark_key(const epiano_knobs_t *R, uint32_t ki)
{
	int32_t s = R->bark_s;
	return s > 65536 ? 65536 + (int32_t)(((uint32_t)(s - 65536) * RH_BARK_KW[ki]) >> 8) : s;
}

/* and the gain that makes up for it */
static inline int32_t rh_bark_gk(const epiano_knobs_t *R, uint32_t ki)
{
	return R->bark_s <= 65536 || RH_BARK_KW[ki] == 256u ? R->bark_g : (int32_t)(0xFFFFFFFFu / (uint32_t)rh_bark_key(R, ki));
}

/* the level of a strike at vel, which is the output's gain and not the swing's; and below what the note is over */
static void rh_drv_level(const epiano_knobs_t *R, epiano_voice_t *v, uint32_t ki, uint32_t vel)
{
	uint32_t kk = (uint32_t)(RH_KEYS[ki].kill >> 3), g = (uint32_t)rh_drive_g(R, ki, vel, v->light), q, mk = rh_drv_mkt(R, ki, vel), kl;
	int64_t gm;
	v->i_gq = (uint16_t)g;
	v->i_mk = mk;
	gm = ((((int64_t)v->i_gain0 * g) >> 16) * mk) >> 12;
	v->i_gain = gm > 0x7FFFFFFF ? 0x7FFFFFFF : (int32_t)gm;
	q = kk < 32768u ? (kk << 16) / g : kk / g;
	kl = kk < 32768u ? (q > 0x7FFFFFFFu ? 0x7FFFFFFFu : q) : q >= 32768u ? 0x7FFFFFFFu : q << 16;
	kl = kl < (1u << 19) ? (kl << 12) / mk : (kl / mk) << 12;
	v->i_kl = v->i_okl = (int32_t)kl;
	if (!v->light && vel < RH_DYN_V_HI) v->i_okl = (int32_t)(((int64_t)v->i_kl * RH_DYN_V[vel]) >> 15);
	if (RH_TOP_S[R->type & 3u][ki])
	{
		uint64_t o = ((uint64_t)(uint32_t)v->i_okl * rh_top_g12(R, ki, vel)) >> 12;
		v->i_okl = o > 0x7FFFFFFFu ? 0x7FFFFFFF : (int32_t)o;
	}
	v->kill = (float)v->i_kl * (8.0f / 33554432.0f);
	v->sleep = (float)v->i_okl * (1.0f / 33554432.0f);
}

/* a harder blow on a tine that swings: the output's gain becomes the new one's, so what swings is scaled for it to sound as it did */
static void rh_drv_restrike(const epiano_knobs_t *R, epiano_voice_t *v, uint32_t ki, uint32_t vel, uint32_t vel_old)
{
	uint32_t go = (uint32_t)v->i_gain, gn, mx, sh, r;
	int m;
	rh_drv_level(R, v, ki, vel);
	gn = (uint32_t)v->i_gain;
	if (go == gn || !gn) return;
	mx = go > gn ? go : gn;
	sh = mx >= 65536u ? 16u - (uint32_t)__builtin_clz(mx) : 0u;
	r = ((go >> sh) << 15) / ((gn >> sh) ? (gn >> sh) : 1u);
	if (r > 32768u)
	{
		uint32_t rc = ((uint32_t)rh_pdrv_at(R, ki, vel) << 15) / (uint32_t)rh_pdrv_at(R, ki, vel_old ? vel_old : vel);
		if (r > rc) r = rc > 32768u ? rc : 32768u;
	}
	for (m = 0; m < EPIANO_MODES; m++) { v->x[m] *= (float)r * (1.0f / 32768.0f); v->y[m] *= (float)r * (1.0f / 32768.0f); }
	v->level *= (float)r * (1.0f / 32768.0f); v->most *= (float)r * (1.0f / 32768.0f);
}

/* the hammer's pulse from the table, between two of its layers */
static void rh_pulse(epiano_voice_t *v, uint32_t ki, uint32_t l, int32_t w)
{
	const int16_t *a = RH_PULSE[ki][l], *b = RH_PULSE[ki][l + 1u < RH_NLAYER ? l + 1u : RH_NLAYER - 1u];
	int i;
	for (i = 0; i < EPIANO_PULSE + 2; i++) v->pulse[i] = (float)(a[i] + (((b[i] - a[i]) * w) >> 15)) * (1.0f / 32768.0f);
	v->pos = 0;
	v->pulsing = 1;
}

/* the push: its force, its speed. vel_old: 0, or this blow is upon another */
static void rh_load_pulse(const epiano_knobs_t *R, epiano_voice_t *v, uint32_t ki, uint32_t vel, uint32_t vel_old)
{
	uint32_t i = RH_VPOS_I[vel], f = RH_VPOS_F[vel], h;
	int32_t a = rh_pd(R, ki, vel), phys;
	rh_pulse(v, ki, RH_VLAY_I[vel], RH_VLAY_W[vel]);
	v->lift = (float)(vel <= RH_ATK_V ? RH_ATK_A : (RH_ATK_A * (127u - vel)) / (127u - RH_ATK_V)) * (1.0f / 32768.0f);
	v->i_pphys = lerp8(RH_PLEV[ki], i, f);
	v->i_prate = (uint32_t)((int32_t)RH_PRATE_B[ki] + lerp8(RH_PRATE[ki], i, f)) << 4;
	if (vel_old)
	{
		uint64_t num = (uint64_t)rh_drive_g(R, ki, vel, v->light) * rh_drv_mkt(R, ki, vel), den = (uint64_t)v->i_gq * v->i_mk;
		if (num != den && vel > vel_old) rh_drv_restrike(R, v, ki, vel, vel_old);
		else if (num < den && den)
		{
			uint32_t hi = (uint32_t)(den >> 32), sh;
			sh = hi ? 49u - (uint32_t)__builtin_clz(hi) : den >= 32768u ? 17u - (uint32_t)__builtin_clz((uint32_t)den) : 0u;
			a = (int32_t)(((uint32_t)a * (uint32_t)(num >> sh)) / (uint32_t)(den >> sh));
		}
	}
	a = a > 65535 ? 65535 : a < 1 ? 1 : a;
	h = (uint32_t)(((uint64_t)(uint32_t)R->ham * rh_ty_ham(R, ki)) >> 16);
	v->i_prate = (uint32_t)(((uint64_t)v->i_prate * h) >> 16);
	v->i_pamp = (int32_t)(((int64_t)a * h) >> 16);
	if (v->i_pamp > 32767) v->i_pamp = 32767;
	v->i_pphys = (int32_t)(((int64_t)v->i_pphys * h) >> 16);
	if (v->i_pphys > 32767) v->i_pphys = 32767;
	v->struck = (float)v->i_pphys * (1.0f / 32768.0f);
	v->force = (float)v->i_pamp * (1.0f / 32768.0f);
	v->rate = (float)v->i_prate * (1.0f / 65536.0f);

	/* the hammer's thunk, heard through the instrument's body: not on the stage piano, whose pickups hear none of it */
	phys = (int32_t)(((int64_t)lerp8(RH_PAMP[ki], i, f) * h) >> 16);
	if (phys > 32767) phys = 32767;
	v->knock = R->type == 0 ? 0 : (float)rh_dyn_gain((int32_t)(((int64_t)phys * R->knock) >> 10), rh_dyn(R, ki + RH_KEY_LO, vel, v->light)) * (1.0f / 1048576.0f);
}

/* The glide of the harmonics: as a soft note dies away, where the tine rests comes nearer the pickup's axis, and the second harmonic does not
 * die away twice as fast as the first */
static void rh_hd_target(epiano_voice_t *v, uint32_t n, uint32_t vel)
{
	const rh_key_t *k = &RH_KEYS[n - RH_KEY_LO];
	int32_t w, r, a1, to;
	r = n <= RH_HD_KLO ? 0 : n < RH_HD_KFULL ? (int32_t)(n - RH_HD_KLO) * 32768 / (int32_t)(RH_HD_KFULL - RH_HD_KLO)
	  : n <= 69u ? 32768 : n >= 72u ? 0 : (int32_t)(72u - n) * 32768 / 3;
	w = vel <= 40u ? 0 : vel >= 110u ? 32768 : ((int32_t)vel - 40) * 32768 / 70;
	a1 = k->m[RH_V1].d * RH_HD_RS;
	if (a1 > Q30 / 64) a1 = Q30 / 64;
	to = (int32_t)(((((int64_t)RH_HD_DS * (32768 - w) + (int64_t)RH_HD_DH * w) >> 15) * r) >> 15) >> RH_FAM_SH[k->fam];
	v->glide_to = (float)to * (1.0f / 33554432.0f);
	v->glide_a1 = (float)(((int64_t)a1 * (32768 - w) + (int64_t)RH_HD_AH * w) >> 15) * (1.0f / 1073741824.0f);
	v->glide_a2 = (float)(((int64_t)Q30 * (32768 - w) + (int64_t)RH_HD_AH * w) >> 15) * (1.0f / 1073741824.0f);
	v->glide_wait = RH_HD_WAIT * RH_HD_SUBS;		/* (the original's blocks of 32 samples) */
	v->glide_left = to ? RH_HD_STEPS * RH_HD_SUBS : 0;
	v->glide_1 = v->glide_2 = 0;
	v->off = v->glide_off0 = (float)v->i_off * (1.0f / 33554432.0f);
	v->gain = v->glide_gain0 = (float)v->i_gain * v->scale;
}

/* A note on a tine at rest */
static void rh_init(const epiano_knobs_t *R, epiano_voice_t *v, uint32_t n, uint32_t vel)
{
	const rh_type_t *ty = &RH_TYPE[R->type & 3];
	const uint32_t ki = n - RH_KEY_LO, t = (uint32_t)R->type & 3u;
	const rh_key_t *k = &RH_KEYS[ki];
	const int32_t bell = rh_bell_at(R, n);
	uint32_t m;
	for (m = 0; m < RH_NM; m++)
	{
		const rh_mode_t *km = &k->m[m];
		int64_t b = ((((int64_t)km->b * rh_bark_key(R, ki)) >> 16) * ty->bark) >> 16;
		if (n - RH_TSW_K0 < RH_TSW_N) b = (b * RH_TSW_T[t][n - RH_TSW_K0]) >> 7;
		if (m == RH_O1 || m == RH_O2) b = (((b * rh_ty_bell(R, ty->bell)) >> 16) * bell) >> 16;
		if (m == RH_V2 && t == 2u && n > 50u && n < 68u)
		{
			uint32_t e = n < 55u ? (n - 50u) * 4u : n > 64u ? (68u - n) * 5u : 20u;
			b = (b * (int64_t)(32768 - (int32_t)((3277u * e) / 20u))) >> 15;
		}
		if (km->th == 0 || (m == RH_V2 && n >= RH_V2_GATE_LO && n <= RH_V2_GATE_HI)) b = 0;	/* (none, or none to be heard) */
		b = b > 0x7FFFFFFF ? 0x7FFFFFFF : b < -0x7FFFFFFF ? -0x7FFFFFFF : b;
		v->b[m] = (float)b * (1.0f / 1073741824.0f);
		v->x[m] = v->y[m] = 0;
		v->w[m] = (float)km->th * (1.0f / 1073741824.0f);
		v->d0[m] = -expm1f(R->k_decay * log1pf((float)km->d * (-1.0f / 1073741824.0f)));
		v->d1[m] = -expm1f(R->k_rel * log1pf((float)km->drel * (-1.0f / 1073741824.0f)));
	}
	v->level = v->most = 0;
	{
		uint32_t sh = RH_FAM_SH[k->fam];
		int32_t mx = RH_OFF_MAX >> sh, tl = R->tone_off, td = ty->off_delta, bg = ty->bark_g, gain;
		if (tl < 0) tl = (tl >> 7) * (int32_t)RH_TONE_LO_T[t][ki];
		if (n - RH_TOFF_K0 < RH_TOFF_N)
		{
			const uint8_t *q = RH_TOFF_K_T[t][n - RH_TOFF_K0];
			int32_t w = vel <= 64u ? 0 : vel >= 120u ? 56 : (int32_t)vel - 64;
			td = (int32_t)(((int64_t)td * (q[0] + ((q[1] - q[0]) * w) / 56)) >> 7);
		}
		v->i_off = k->off + ((td + tl) >> sh);
		if (v->i_off > mx) v->i_off = mx;
		if (bg > 65536 && R->tone_off < 0)
		{
			uint32_t a = (uint32_t)(-R->tone_off) >> 8, f = (uint32_t)(((uint64_t)a * (196608u - a)) >> 17);
			f = (f * RH_DYT[ki]) >> 7;
			bg -= (int32_t)(((int64_t)(bg - 65536) * f) >> 16);
		}
		gain = mul16(mul16(mul16(k->gain, rh_bark_gk(R, ki)), bg), RH_TYPE_FG[t][k->fam]);
		gain = (int32_t)(((int64_t)gain * RH_TYPE_FGK_T[t][ki]) >> 14);
		gain = (int32_t)(((int64_t)gain * (16384 + RH_TYPE_VTK_T[t][ki] * ((int32_t)vel - 75))) >> 14);
		if (R->tone_off > 0)
		{
			int32_t o64 = k->off + (td >> sh);
			gain = rh_tone_gain(R, gain, o64 > mx ? mx : o64, v->i_off, vel, k->fam, ki);
		}
		v->i_gain0 = gain;
	}
	v->light = (uint8_t)(R->touch_mode != 0);
	rh_drv_level(R, v, ki, vel);
	v->kap = 0;
	if (n < RH_KAP_HI)			/* (a low tine's pitch is higher the further it swings) */
	{
		uint32_t g = (uint32_t)(((uint64_t)(uint32_t)rh_bark_key(R, ki) * (uint32_t)ty->bark) >> 16), ig, kap;
		if (g < 4096u) g = 4096u;
		ig = 0x80000000u / g;
		kap = (uint32_t)(((uint64_t)RH_KAP[ki] * ig * ig) >> 30) << (2u * RH_FAM_SH[k->fam]);
		v->kap = (float)(((uint64_t)kap * RH_KAP_X[ki]) >> 16) * (1.0f / 65536.0f);
	}
	/* the pickup: its pole's radius in gaps, and what the original's table of its curve was times */
	v->radius = k->fam ? 1.0f : 0.5f;
	v->scale = (k->fam ? 268435456.0f : 335544320.0f) * (1.0f / 17592186044416.0f);
	rh_load_pulse(R, v, ki, vel, 0);
	rh_hd_target(v, n, vel);
}

static uint32_t nearest(int key) { return key < RH_KEY_LO ? RH_KEY_LO : key > RH_KEY_LO + RH_NKEY - 1 ? RH_KEY_LO + RH_NKEY - 1u : (uint32_t)key; }

/* the note's level now as a strike's force, Q15 */
static int32_t rh_left(const epiano_voice_t *v)
{
	return v->most <= 0 || v->level >= v->most ? v->i_pphys : (int32_t)((float)v->i_pphys * (v->level / v->most));
}

void epiano_strike(epiano_voice_t *v, const epiano_knobs_t *k, int key, int velocity, uint32_t seed)
{
	const uint32_t n = nearest(key), vel = velocity < 1 ? 1u : velocity > 127 ? 127u : (uint32_t)velocity;
	if (v->alive && v->fade >= 1.0f && v->key == key)
	{
		const uint32_t old = v->vel;
		v->most = v->level;
		v->light = (uint8_t)(k->touch_mode != 0);
		v->damp = v->damp_step = 0;		/* (the felt is off before the hammer is there) */
		rh_load_pulse(k, v, n - RH_KEY_LO, vel, old);
		rh_hd_target(v, n, vel);
	}
	else
	{
		rh_init(k, v, n, vel);
		v->damp = v->damp_step = 0;
		v->fade = 1;
		v->made = -1;
		v->felt = v->felt_left = v->felt_low = 0;
		v->noise = seed | 1u;
		v->alive = 1;
		v->key = (uint8_t)key;
	}
	v->vel = (uint8_t)vel;
	v->ratio = 0;					/* (its coefficients are made as it is rendered) */
}

void epiano_release(epiano_voice_t *v, const epiano_knobs_t *R)
{
	const uint32_t n = nearest(v->key), ki = n - RH_KEY_LO;
	/* the felt takes longer to settle on a heavy tine, in blocks of 32 samples at 44.1 kHz */
	const uint32_t len = n < 48u ? RAMP_SUB + ((50u - n) >> 2 > 2u ? 2u : (50u - n) >> 2) : n < 72u ? RAMP_SUB : n < 84u ? RAMP_SUB - 1u : RAMP_SUB - 2u;
	if (!v->alive || v->damp_step > 0 || v->damp > 0) return;
	v->damp_step = 1.0f / (float)len;
	if (v->pulsing) return;				/* (let go before the hammer has left it) */
	if (R->thump)					/* the felt knocks on the tine, never louder than the note is by then */
	{
		uint32_t tq = (uint32_t)R->thump;
		int32_t th, pp = v->i_pphys < 1 ? 1 : v->i_pphys;
		if (tq > RH_KU_DEF) tq -= ((tq - RH_KU_DEF) * RH_KNQ[ki]) >> 8;
		th = (int32_t)(((uint32_t)rh_left(v) * tq) >> 15);
		th = th > 32767 ? 32767 : th;
		v->i_pphys = th;
		th = (int32_t)(((uint32_t)th * (uint32_t)v->i_pamp) / (uint32_t)pp);
		v->i_pamp = th > 32767 ? 32767 : th;
		rh_pulse(v, ki, 0, 0);
		v->force = (float)v->i_pamp * (1.0f / 32768.0f);
		v->rate = (float)((RH_PRATE_B[ki] + RH_PRATE[ki][1]) << 4) * (1.0f / 65536.0f);
		v->knock = 0;
	}
	if (R->felt)
	{
		int32_t g = rh_left(v) * (32768 / RH_FELT_FULL);
		g = rh_dyn_gain(g > 32768 ? 32768 : g, rh_dyn(R, v->key, v->vel, v->light));
		v->felt = (float)R->felt * (float)g * (1.0f / 1073741824.0f);
		v->felt_left = 353;
		v->felt_low = 0;
	}
}

void epiano_give_up(epiano_voice_t *v)
{
	if (v->fade >= 1.0f) v->fade = 0.9999f;
}

/* ---- The sound */
typedef float v4 __attribute__((vector_size(16)));
enum { Sub = 32 };				/* what moves slowly does so once in so many samples */

void epiano_rate(epiano_rate_t *r, float sample_rate)
{
	const float f = sample_rate >= 8000.0f && sample_rate <= 6200000.0f ? sample_rate : 48000.0f;
	r->step = 44100.0f / f;
	r->noise_pole = 1.0f - powf(1.0f - 0.125f, r->step);
	r->noise = 1.0f / sqrtf(r->step);
}

static float within(float f, float lo, float hi) { return f > lo ? (f < hi ? f : hi) : lo; }	/* (no number: lo) */

void epiano_knobs(epiano_knobs_t *k, const epiano_params_t *p)
{
	const float tone = within(p->tone, -1, 1), bark = within(p->bark, -1, 1), release = within(p->release, -1, 1);
	const float n = within(p->noise, 0, 1) * 127.0f - 48.0f, f = n <= -48.0f ? 0 : exp2f(0.0471f * n);
	k->type = p->type < 0 ? 0 : p->type > 3 ? 3 : p->type;
	k->tone_off = (int32_t)(tone * (tone < 0 ? 16777216.0f : 6817408.0f));
	k->bark_s = (int32_t)(65536.0f * exp2f(bark) + 0.5f);
	k->bark_g = (int32_t)(65536.0f * exp2f(-bark) + 0.5f);
	k->bell = (int32_t)(65536.0f * exp2f(2.0f * within(p->bell, -1, 1)) + 0.5f);
	k->ham = (int32_t)(65536.0f * exp2f(0.5f * within(p->hammer, -1, 1)) + 0.5f);
	k->k_decay = exp2f(-2.0f * within(p->decay, -1, 1));
	k->k_rel = exp2f(release < 0 ? -2.0f * release : -3.0f * release);
	k->thump = (int32_t)(1638.0f * (n > 0 ? exp2f(0.0527f * n) : f));
	k->felt = (int32_t)(16.0f * f + 0.5f);
	k->knock = (int32_t)(50.0f * f + 0.5f);
	k->touch_mode = p->light != 0;
}

/* Each mode is x += e y, y -= eps y + e x, which turns by w a sample and shrinks: what e and eps are at this pitch, rate and damping */
static void tune(epiano_voice_t *v, const epiano_rate_t *r)
{
	int m;
	for (m = 0; m < EPIANO_MODES; m++)
	{
		const float half = v->w[m] * v->ratio * r->step, h = half < 1.4f ? half : 1.4f, h2 = h * h;
		const float s = h * (1.0f - h2 * (1.0f / 6.0f) * (1.0f - h2 * (1.0f / 20.0f) * (1.0f - h2 * (1.0f / 42.0f) * (1.0f - h2 * (1.0f / 72.0f)))));
		const float eps = (v->d0[m] + (v->d1[m] - v->d0[m]) * v->damp) * r->step, lost = eps * 0.5f * (1.0f + eps * 0.25f);
		v->eps[m] = eps;
		v->e[m] = sqrtf(lost * lost + 4.0f * (1.0f - lost) * s * s);
		if (half > 1.4f) v->x[m] = v->y[m] = 0, v->e[m] = 0;	/* (too high for this rate) */
	}
}

/* the pickup's flux at a tine that is at b, less that at a, given how far it went */
static inline float flux(float a, float b, float went, float R)
{
	const float a1 = a + R, a2 = a - R, b1 = b + R, b2 = b - R;
	const float p = (a1 * a1 + 1.0f) * (b1 * b1 + 1.0f), q = (a2 * a2 + 1.0f) * (b2 * b2 + 1.0f);
	return went * ((1.0f - a1 * b1) * q - (1.0f - a2 * b2) * p) / (p * q);
}

static void glide(epiano_voice_t *v, float dt)		/* dt: blocks of 32 samples at 44.1 kHz */
{
	float o, a, s0, s1, r = 4.0f, a2;
	const float most = (float)RH_OFF_MAX * (1.0f / 33554432.0f) * v->radius;	/* (half as far where the gap is twice as wide, and R half) */
	if (v->glide_wait > 0) { v->glide_wait -= dt; return; }
	v->glide_left -= dt;
	v->glide_1 += (v->glide_to - v->glide_1) * within(v->glide_a1 * dt * 0.5f, 0, 1);
	v->glide_2 += (v->glide_1 - v->glide_2) * within(v->glide_a2 * dt * 0.5f, 0, 1);
	o = v->glide_off0 + v->glide_2;
	if (o > most)
	{
		o = most;
		v->glide_2 = most - v->glide_off0;
		if (v->glide_1 > v->glide_2) v->glide_1 = v->glide_2;
	}
	if (o == v->off) return;
	v->off = o;
	a2 = v->x[0] * v->x[0] + v->y[0] * v->y[0];
	a = within(sqrtf(a2), 1.0f / 64.0f, 2.0f);
	s0 = fabsf(flux(v->glide_off0 - a, v->glide_off0 + a, 2.0f * a, v->radius));
	s1 = fabsf(flux(o - a, o + a, 2.0f * a, v->radius));
	if (s1 * 4.0f > s0) r = s0 / s1;
	v->gain = v->glide_gain0 * r;			/* (the note itself stays as loud) */
}

static void render(epiano_voice_t *v, const epiano_rate_t *r, float *__restrict out, int n, float g, float gs)
{
	const float dt = (float)n * r->step * (1.0f / 32.0f);
	float at[Sub], went[Sub], f[Sub], e0, lvl = 0, k;
	v4 x, y, b, e, eps;
	int j, m, pulsing = v->pulsing;
	const float a2 = v->x[0] * v->x[0] + v->y[0] * v->y[0];

	if (v->damp_step > 0)
	{
		v->damp += v->damp_step * dt;
		if (v->damp >= 1.0f) v->damp = 1.0f, v->damp_step = -1.0f;	/* (it is down) */
		tune(v, r);
	}
	e0 = v->e[0];
	v->e[0] = within(e0 + e0 * within(a2 * v->kap, 0, 1.0f / 16.0f), 0, 1.97f);	/* (from 2 on it would grow without end) */
	memcpy(&x, v->x, sizeof x); memcpy(&y, v->y, sizeof y); memcpy(&e, v->e, sizeof e); memcpy(&eps, v->eps, sizeof eps);
	v->e[0] = e0;
	if (pulsing)
	{
		const float rate = v->rate * r->step, push = v->force * r->step;
		float pos = v->pos;
		memcpy(&b, v->b, sizeof b);
		for (j = 0; j < n; j++)
		{
			const int i = (int)pos;
			f[j] = i < EPIANO_PULSE ? v->pulse[i] + (v->pulse[i + 1] - v->pulse[i]) * (pos - (float)i) : 0;
			if (i < EPIANO_PULSE) pos += rate;
		}
		v->pos = pos;
		if (pos >= (float)EPIANO_PULSE) v->pulsing = 0;
		for (j = 0; j < n; j++)
		{
			const float p = f[j] * push;
			v4 d;
			y += b * p;
			d = e * y;
			x += d;
			y -= eps * y + e * x;
			at[j] = (x[0] + x[1]) + (x[2] + x[3]);
			went[j] = (d[0] + d[1]) + (d[2] + d[3]);
		}
	}
	else for (j = 0; j < n; j++)
	{
		const v4 d = e * y;
		x += d;
		y -= eps * y + e * x;
		at[j] = (x[0] + x[1]) + (x[2] + x[3]);
		went[j] = (d[0] + d[1]) + (d[2] + d[3]);
	}
	memcpy(v->x, &x, sizeof x); memcpy(v->y, &y, sizeof y);

	{
		/* (the flux is a difference between two samples, less at a higher rate, and more at a higher pitch: the note is as loud at any) */
		const float to = v->gain * (1.0f + v->lift) / (r->step * (v->ratio > 0.25f ? v->ratio : 0.25f)), from = v->made >= 0 ? v->made : to, by = (to - from) / (float)n;
		const float off = v->off, R = v->radius;
		for (j = 0; j < n; j++) went[j] = flux(off + at[j] - went[j], off + at[j], went[j], R) * (from + by * (float)(j + 1));
		v->made = to;
	}
	v->lift = v->lift > 0.002f ? v->lift * (1.0f - dt * (1.0f / 64.0f)) : 0;
	if (pulsing && v->knock > 0) for (j = 0; j < n; j++) went[j] += f[j] * v->knock;
	if (v->felt_left > 0)
	{
		const float level = v->felt * r->noise;
		for (j = 0; j < n; j++)
		{
			v->noise ^= v->noise << 13; v->noise ^= v->noise >> 17; v->noise ^= v->noise << 5;
			v->felt_low += ((float)(int32_t)v->noise * (1.0f / 2147483648.0f) - v->felt_low) * r->noise_pole;
			went[j] += v->felt_low * level;
		}
		v->felt_left -= (float)n * r->step;
	}
	if (v->fade < 1.0f)
	{
		const float step = r->step * (1.0f / 96.0f);
		for (j = 0; j < n; j++)
		{
			k = v->fade;
			went[j] *= k * k * (3.0f - 2.0f * k);
			v->fade = k > step ? k - step : 0;
		}
		if (v->fade == 0) v->alive = 0;
	}
	for (j = 0; j < n; j++) out[j] += went[j] * (g + gs * (float)(j + 1));

	for (m = 0; m < EPIANO_MODES; m++)
	{
		const float a = sqrtf(v->x[m] * v->x[m] + v->y[m] * v->y[m]);
		lvl += a;
		if (!(a < 8.0f)) v->x[m] *= 0.5f, v->y[m] *= 0.5f;	/* (struck again and again: no end to it else) */
		if (m > 0 && !v->pulsing && a < v->sleep) v->x[m] = v->y[m] = 0;
	}
	v->level = lvl;
	if (lvl > v->most) v->most = lvl;
	if (!v->pulsing && v->felt_left <= 0 && !(lvl >= v->kill)) v->alive = 0;
	if (v->glide_left > 0) glide(v, dt);
}

int epiano_render(epiano_voice_t *v, const epiano_rate_t *r, float ratio, float *out, unsigned frames, float gain, float gain_to)
{
	const float step = frames ? (gain_to - gain) / (float)frames : 0;
	ratio = within(ratio, 0.001f, 1000.0f);
	if (ratio != v->ratio) { v->ratio = ratio; tune(v, r); }
	while (frames && v->alive)
	{
		const unsigned n = frames < Sub ? frames : Sub;
		render(v, r, out, (int)n, gain, step);
		out += n; frames -= n;
		gain += step * (float)n;
	}
	return v->alive;
}

float epiano_level(const epiano_voice_t *v)
{
	return v->alive ? v->struck * (v->most > 0 && v->level < v->most ? v->level / v->most : 1.0f) : 0;
}

/* ---- After the sum: two-pole filters, each {b0 b1 b2 a1 a2} */
enum { Low, Peak, LowShelf, HighShelf };
static void design(float *c, const epiano_rate_t *r, int kind, float hz, float q, float db)
{
	const float fs = 44100.0f / r->step;
	if (hz > fs * 0.45f) hz = fs * 0.45f;
	if (kind == Low)
	{
		const float K = tanf(3.14159265f * hz / fs), n = 1.0f / (1.0f + K / q + K * K);
		c[0] = c[2] = K * K * n; c[1] = 2.0f * c[0];
		c[3] = 2.0f * (K * K - 1.0f) * n; c[4] = (1.0f - K / q + K * K) * n;
	}
	else
	{
		const float A = powf(10.0f, db / 40.0f), w = 6.2831853f * hz / fs, co = cosf(w), al = sinf(w) / (2.0f * q);
		const float s = 2.0f * sqrtf(A) * al, d = kind == LowShelf ? co : -co, p = A + 1.0f, m = A - 1.0f, t = kind == LowShelf ? 1.0f : -1.0f;
		float a0, i;
		if (kind == Peak)
		{
			a0 = 1.0f + al / A;
			c[0] = 1.0f + al * A; c[1] = c[3] = -2.0f * co; c[2] = 1.0f - al * A; c[4] = 1.0f - al / A;
		}
		else
		{
			a0 = p + m * d + s;
			c[0] = A * (p - m * d + s); c[1] = t * 2.0f * A * (m - p * d); c[2] = A * (p - m * d - s);
			c[3] = t * -2.0f * (m + p * d); c[4] = p + m * d - s;
		}
		i = 1.0f / a0;
		c[0] *= i; c[1] *= i; c[2] *= i; c[3] *= i; c[4] *= i;
	}
}

static void chain(epiano_chain_t *c, const epiano_rate_t *r, int type)
{
	static const float Load[EPIANO_TYPES][2] = { { 5000, 1.0f }, { 4500, 1.3f }, { 3200, 0.8f }, { 7000, 1.3f } };
	static const struct { int kind; float hz, q, db; } Body[EPIANO_TYPES][2] = {
		{ { Low, 0, 0, 0 } },
		{ { Peak, 250, 0.7f, 3.5f }, { HighShelf, 5500, 0.7f, -5.0f } },
		{ { Peak, 300, 0.8f, 1.5f } },
		{ { LowShelf, 150, 0.7f, -2.0f }, { HighShelf, 3500, 0.7f, 6.0f } } };
	int i;
	memset(c, 0, sizeof *c);
	design(c->c[0], r, Low, Load[type][0], Load[type][1], 0);
	c->count = 1;
	for (i = 0; i < 2 && Body[type][i].hz > 0; i++)
		design(c->c[c->count++], r, Body[type][i].kind, Body[type][i].hz, Body[type][i].q, Body[type][i].db);
}

static void filter(epiano_chain_t *c, float *p, unsigned frames)
{
	int i;
	for (i = 0; i < c->count; i++)
	{
		const float b0 = c->c[i][0], b1 = c->c[i][1], b2 = c->c[i][2], a1 = c->c[i][3], a2 = c->c[i][4];
		float s1 = c->s[i][0], s2 = c->s[i][1];
		unsigned j;
		for (j = 0; j < frames; j++)
		{
			const float in = p[j], o = b0 * in + s1;
			s1 = b1 * in - a1 * o + s2;
			s2 = b2 * in - a2 * o;
			p[j] = o;
		}
		c->s[i][0] = fabsf(s1) > 1e-15f ? s1 : 0; c->s[i][1] = fabsf(s2) > 1e-15f ? s2 : 0;
	}
}

static int a_type(int type) { return type < 0 ? 0 : type >= EPIANO_TYPES ? EPIANO_TYPES - 1 : type; }

void epiano_body_init(epiano_body_t *b, const epiano_rate_t *r, int type)
{
	b->type = a_type(type);
	b->mix = 0;
	b->mix_step = r->step * (1.0f / 1024.0f);	/* (23 ms) */
	chain(&b->now, r, b->type);
	chain(&b->next, r, b->type);
}

void epiano_body_render(epiano_body_t *b, const epiano_rate_t *r, int type, float *p, unsigned frames)
{
	type = a_type(type);
	if (b->mix <= 0 && type != b->type) { b->type = type; b->mix = b->mix_step; chain(&b->next, r, type); }
	while (frames && b->mix > 0)
	{
		float other[Sub];
		const unsigned n = frames < Sub ? frames : Sub;
		unsigned j;
		memcpy(other, p, n * sizeof *p);
		filter(&b->now, p, n);
		filter(&b->next, other, n);
		for (j = 0; j < n; j++) { p[j] += (other[j] - p[j]) * b->mix; b->mix = b->mix + b->mix_step < 1.0f ? b->mix + b->mix_step : 1.0f; }
		if (b->mix >= 1.0f) { b->now = b->next; b->mix = 0; }
		p += n; frames -= n;
	}
	filter(&b->now, p, frames);
}
