/* SPDX-License-Identifier: GPL-3.0-only */
/* Copyright (C) 2026 Leonardo Mirabal (Frodhes)
 * Changed for LuaMiniDexed, January 2027: PROVENANCE.md says what and why.
 *
 * epiano.h: an electric piano's note, by a physical model. A hammer's push sets up to four modes of a tine ringing, and the tine
 * moves before a magnetic pickup. What a strike does is worked out in the original's integers; what sounds, in floats, at any rate.
 *
 * No state but what it is given, no memory taken, nothing but the C library's arithmetic. Any two voices may be rendered at once. */
#ifndef _epiano_h
#define _epiano_h

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

enum { EPIANO_MODES = 4, EPIANO_PULSE = 64, EPIANO_TYPES = 4 };

/* For a sample rate: one for all that play at it */
typedef struct
{
	float step;			/* the original's samples in one of ours: 44100 / the rate */
	float noise;			/* a noise's level, for it to be as loud at any rate */
	float noise_pole;
} epiano_rate_t;

/* The instrument, as its knobs have it. All but the type are 0 as the instrument is, -1 to 1, the noise 0 to 1. A strike reads
 * them, and a release its noise: a note goes on as it was struck */
typedef struct
{
	int type;			/* 0 stage, 1 suitcase, 2 early felt, 3 bell */
	float tone;			/* where the tine rests before the pickup: round .. bright */
	float bark;			/* how near the pickup is */
	float bell;			/* the tine's overtones */
	float hammer;			/* soft .. hard */
	float decay, release;		/* how long it rings; and with the felt on it */
	float noise;			/* of the hammer, and of the felt as it lands */
	int light;			/* 1: a light touch, a soft note is less soft */
} epiano_params_t;

/* The same in the units of the strike (epiano_knobs) */
typedef struct
{
	int32_t type, tone_off, bark_s, bark_g, bell, ham, touch_mode;
	float k_decay, k_rel;
	int32_t thump, felt, knock;
} epiano_knobs_t;

typedef struct
{
	/* each mode: where its tip is and how fast it goes, in gaps; its force; its frequency (half a turn's part, radians a 44.1 kHz
	 * sample), and its decay a sample, free and with the felt on it */
	float x[EPIANO_MODES], y[EPIANO_MODES], b[EPIANO_MODES], w[EPIANO_MODES], d0[EPIANO_MODES], d1[EPIANO_MODES];
	float e[EPIANO_MODES], eps[EPIANO_MODES];	/* now, at our rate */
	float kap;			/* V1's pitch by how far it swings */
	float ratio, damp, damp_step;	/* the pitch, times the key's; the felt, 0 to 1 */
	float fade, lift;		/* 1, and to 0 once given up; the strike's lift, falling */
	float pos, rate, force, knock;	/* the hammer's pulse: where, how fast, and its push; its sound */
	float felt, felt_left, felt_low;
	float level, most, struck;	/* the modes' swing; its most since the strike; that one's force */
	float made;			/* the gain as last rendered; below 0, there was none */
	float kill, sleep;		/* below it the note, or an overtone, is over */
	float off, gain, glide_off0, glide_gain0, glide_to, glide_1, glide_2, glide_a1, glide_a2, glide_wait, glide_left;
	float radius, scale;		/* the pickup's, for the key */
	uint32_t noise;			/* the felt's */
	int32_t i_gain, i_gain0, i_off, i_kl, i_okl, i_pamp, i_pphys;	/* the strike's numbers */
	uint32_t i_prate, i_mk;
	uint16_t i_gq;
	uint8_t key, vel, light, alive, pulsing;
	float pulse[EPIANO_PULSE + 2];
} epiano_voice_t;

/* After the sum of the notes: the pickups' electrical load, and the cabinet's filters */
typedef struct
{
	double c[3][5], s[3][2];	/* (floats are too near 1 at the rates of a high oversampling) */
	int count;
} epiano_chain_t;
typedef struct
{
	epiano_chain_t now, next;	/* (another type's comes in over some blocks) */
	int type;
	float mix, mix_step;
} epiano_body_t;

void epiano_rate (epiano_rate_t *r, float sample_rate);			/* 8000 to 6200000 */
void epiano_knobs (epiano_knobs_t *k, const epiano_params_t *p);

/* A key, 0 to 127 (those outside 21 to 108 are the nearest's, tuned), at a velocity of 1 to 127. If the voice is alive and this
 * same key's, the blow comes upon what still swings, as it does on a tine: a voice of another key is to be copied away, or ended */
void epiano_strike (epiano_voice_t *v, const epiano_knobs_t *k, int key, int velocity, uint32_t seed);
void epiano_release (epiano_voice_t *v, const epiano_knobs_t *k);	/* the felt comes down */
void epiano_give_up (epiano_voice_t *v);				/* gone within some 2 ms */

/* Adds so many frames to out, at a gain that goes from one value to another; ratio: the pitch, times key's own. 0: it is over */
int epiano_render (epiano_voice_t *v, const epiano_rate_t *r, float ratio, float *out, unsigned frames, float gain, float gain_to);
float epiano_level (const epiano_voice_t *v);				/* about 1 the most */

void epiano_body_init (epiano_body_t *b, const epiano_rate_t *r, int type);
void epiano_body_render (epiano_body_t *b, const epiano_rate_t *r, int type, float *samples, unsigned frames);

#ifdef __cplusplus
}
#endif
#endif
