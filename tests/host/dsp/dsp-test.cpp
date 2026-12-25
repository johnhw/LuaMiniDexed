// The loops over samples (src/audio/dsp): dsp-test.sh says what of
#include <stdio.h>
#include "dsp/selftest.h"
#include "effect_mixer.hpp"

int main ()
{
	char Why[200];
	if (!dsp::SelfTest (Why, sizeof Why))
	{
		printf ("FAILED: %s\n", Why);
		return 1;
	}

	// The mixer's pan: a constant power, one side silent at each end, the same either way round
	AudioStereoMixer<1> Mixer (16);
	for (int i = 0; i <= 127; i++)
	{
		Mixer.pan (0, i / 127.0f);
		const float l = Mixer.getPanorama (0, 0), r = Mixer.getPanorama (0, 1);
		Mixer.pan (0, 1.0f - i / 127.0f);
		if (fabsf (l * l + r * r - 1.0f) > 1e-6f || fabsf (Mixer.getPanorama (0, 0) - r) > 1e-6f
		    || (i == 0 && (l != 1.0f || r != 0.0f)) || (i == 127 && (l != 0.0f || r != 1.0f)))
		{
			printf ("FAILED: pan %d: %g, %g\n", i, l, r);
			return 1;
		}
	}
	printf ("the loops give what they should\n");
	return 0;
}
