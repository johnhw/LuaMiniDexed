/* What is compared with the original: reference.c renders these by it, epiano-test.cpp by src/cores/epiano/engine/ */
#include <stdint.h>

enum { Chunk = 128, Window = 1024, Windows = 3, LetGo = 22016, Again = 9984, Cases = 14 };
static const int At[Windows] = { 0, 10240, 22016 };	/* the strike; later, and after a second one if there is; the felt */

/* type, tone, bark, bell, hammer, decay, release: -1 to 1; key, velocity, a second blow's or 0 */
static const float Case[Cases][10] = {
	{ 0, 0, 0, 0, 0, 0, 0, 28, 100, 0 }, { 0, 0, 0, 0, 0, 0, 0, 45, 40, 0 }, { 0, 0, 0, 0, 0, 0, 0, 60, 127, 0 }, { 0, 0, 0, 0, 0, 0, 0, 84, 80, 0 },
	{ 1, 0, 0, 0, 0, 0, 0, 40, 110, 0 }, { 1, 0, 0, 0, 0, 0, 0, 64, 70, 0 }, { 2, 0, 0, 0, 0, 0, 0, 52, 90, 0 }, { 3, 0, 0, 0, 0, 0, 0, 72, 100, 0 },
	{ 0, 0.8f, 0.5f, 0, 0, 0, 0, 48, 100, 0 }, { 1, -0.7f, 0, 0.8f, 0.5f, 0, 0, 55, 100, 0 }, { 3, 0, -0.8f, -0.9f, -0.8f, 0.5f, -0.5f, 66, 64, 0 },
	{ 0, 0, 0, 0, 0, 0, 0, 48, 60, 120 }, { 0, 0, 0, 0, 0, 0, 0, 60, 120, 60 }, { 2, 0, 0, 0, 0, -0.6f, 0.6f, 36, 100, 100 },
};

/* The numbers that a strike gives, of many: one sum of all */
static uint32_t Sum(uint32_t h, int32_t n) { return (h ^ (uint32_t)n) * 0x01000193u; }
#define FOR_STRIKES for (int k = 0; k < Cases; k++) for (int type = 0; type < 4; type++) for (int key = 21; key <= 108; key++) for (int vel = 1 + key % 5; vel < 128; vel += 9)
