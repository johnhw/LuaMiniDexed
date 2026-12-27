// native.cpp: the browser's C API (wasm/engine.cpp) as this computer runs it, for native.sh: a voice of a synth core
// played by TG 1, its samples written out, to be compared with the wasm's (cores.test.mjs).
//
// Usage: native < CASES > SAMPLES     a case a line: how many parameters, their values. Of each: Chunks chunks, left
//        and right in turn, floats; the note goes up after half of them. Settle chunks before it are not written:
//        a TG that has just been given its synth plays it from the next chunk
#include <stdio.h>
#include <vector>

extern "C" {
int ed_init (unsigned nRate, unsigned nTGs, unsigned nPolyphony, unsigned nEngine);
unsigned ed_chunk_frames (void);
float *ed_render (void);
void ed_keydown (unsigned nTG, unsigned nNote, unsigned nVelocity);
void ed_keyup (unsigned nTG, unsigned nNote);
int ed_voice_params (unsigned nTG, const float *pValues, unsigned nCount);
}

static const unsigned Chunks = 200, Settle = 4, Note = 57;

int main (void)
{
	unsigned nCount;
	bool bFirst = true;
	while (scanf ("%u", &nCount) == 1)
	{
		std::vector<float> Values (nCount);
		for (float &f : Values) if (scanf ("%f", &f) != 1) return 1;
		if (bFirst && !ed_init (48000, 1, 16, 0)) return 1;
		bFirst = false;
		if (!ed_voice_params (0, Values.data (), nCount)) return 1;
		for (unsigned i = 0; i < Settle; i++) ed_render ();
		for (unsigned i = 0; i < Chunks; i++)
		{
			if (i == 0) ed_keydown (0, Note, 100);
			if (i == Chunks / 2) ed_keyup (0, Note);
			fwrite (ed_render (), sizeof (float), 2 * ed_chunk_frames (), stdout);
		}
	}
	return 0;
}
