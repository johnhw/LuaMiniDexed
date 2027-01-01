#ifndef _grain_coreapi_h
#define _grain_coreapi_h

#define GRAIN_FUNCTIONS(X)							\
	/* A sound to cut grains from, of a WAV file: where its samples are, how */ \
	/* many frames, their format (1-4 bytes, 5 a float), channels, rate and */ \
	/* key (lua/clips.lua). Its number (from 1); -1: it cannot be */	\
	/* (md_clip_error), -2: there is no memory, or too many */		\
	X (int, md_clip_open, (const char *pPath, unsigned nAt, unsigned nFrames, unsigned nFormat, unsigned nChannels, float fRate, unsigned nRoot)) \
	/* One that is computed: a choice of the voice's sound.shape */		\
	X (int, md_clip_shape, (unsigned nShape))				\
	/* One that a TG writes as it plays (the voice's sound.tg): of the last ten */ \
	/* seconds or so; for one TG alone */					\
	X (int, md_clip_ring, (float fSeconds))					\
	/* Steps on, about nBytes: how much is done, 0 to 1 (1: ready to play); */ \
	/* -1: it cannot be (md_clip_error) */					\
	X (float, md_clip_step, (int nClip, unsigned nBytes))			\
	/* Its memory given back: 1; 0: a TG has it, or a grain still sounds */	\
	X (int, md_clip_close, (int nClip))					\
	X (const char *, md_clip_error, (void))					\
	/* Every TG silent and with the kernel's own, and every other closed */	\
	X (void, md_clip_clear, (void))						\
	/* A grain by itself, of the sound that the TG has: ms from now, place */ \
	/* (0-1), ms long, semitones, level (1: as it is), pan (-1 to 1), shape */ \
	/* (-1 to 1), backwards (0, 1). 1; 0: as many sound as can, or the TG */ \
	/* plays another synth */						\
	X (int, md_grain_play, (unsigned nTG, const float *pGrain))

#define GRAIN_TEST_FUNCTIONS(X)							\
	/* For the tests: how many grains a TG has now */			\
	X (unsigned, md_test_grains, (unsigned nTG))

#endif
