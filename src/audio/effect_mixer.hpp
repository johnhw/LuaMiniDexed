// Taken from https://github.com/manicken/Audio/tree/templateMixer
// Adapted for MiniDexed by Holger Wirtz <dcoredump@googlemail.com>

#ifndef effect_mixer_h_
#define effect_mixer_h_

#include <cstdint>
#include <assert.h>
#include <math.h>
#include "dsp/dsp.h"
#include "shared.h"

// A stereo mixer of NN inputs, mono or stereo: each with a gain and a pan (of a
// stereo one, the balance), summed into a left and a right buffer of the chunk's
// frames (the TGs' mix, and the effect sends). A changed gain or pan ramps over the
// next buffer.
template <int NN> class AudioStereoMixer
{
public:
	AudioStereoMixer(uint16_t len)
	{
		buffer_length=len;
		for (unsigned i=0; i<NN; i++)
		{
			multiplier[i] = 1.0f;
			panorama[i][0] = 1.0f;
			panorama[i][1] = 1.0f;
			applied[i][0] = 1.0f;
			applied[i][1] = 1.0f;
		}

		sumbufL=new float[buffer_length];
		sumbufR=new float[buffer_length];
		zeroFill();
	}

	~AudioStereoMixer()
	{
		delete [] sumbufL;
		delete [] sumbufR;
	}

	// The input's gain, 0..1 (as given: a caller wanting a curve makes it)
	void gain(uint8_t channel, float gain)
	{
		if (channel >= NN) return;

		multiplier[channel] = gain > 1.0f ? 1.0f : gain > 0.0f ? gain : 0.0f;	// (NaN: 0)
	}

        void pan(uint8_t channel, float pan)
	{
		if (channel >= NN) return;

		if (pan > 1.0f)
			pan = 1.0f;
		else if (pan < 0.0f)
			pan = 0.0f;

		// Constant power: 0 is left, 1 right (from
		// https://stackoverflow.com/questions/67062207/how-to-pan-audio-sample-data-naturally;
		// it had the sides the other way round, so 0 sounded right)
		// (left's cosine as a sine, so that hard right is 0, not nearly)
		const float quarter = 1.57079632679489661923f;
		panorama[channel][0]=sinf((1.0f - pan) * quarter);
		panorama[channel][1]=sinf(pan * quarter);
	}

	void doAddMix(uint8_t channel, float* in) { doAddMix(channel, in, in); }
	void doAddMix(uint8_t channel, float* left, float* right)
	{
		assert(left && right);

		// left, then right. A changed gain (pan or level) ramps over
		// the buffer from the one applied last, so that it does not click.
		float *sum[2] = { sumbufL, sumbufR };
		for (unsigned side = 0; side < 2; side++)
		{
			float* in = side == 0 ? left : right;
			float target = panorama[channel][side] * multiplier[channel];
			float from = applied[channel][side];
			if (target == from)
			{
				dsp::Mix(sum[side], in, target, buffer_length);
			}
			else
			{
				dsp::MixRamp(sum[side], in, from, target, buffer_length);
				applied[channel][side] = target;
			}
		}
	}

	void getBuffers(float (*buffers[2]))
	{
		buffers[0] = sumbufL;
		buffers[1] = sumbufR;
	}

	void zeroFill()
	{
		dsp::Fill(sumbufL, 0.0f, buffer_length);
		dsp::Fill(sumbufR, 0.0f, buffer_length);
	}

	float getMultiplier(uint8_t channel) const { return multiplier[channel]; }	// tests
	float getPanorama(uint8_t channel, unsigned side) const { return panorama[channel][side]; }	// tests

private:
	// SHARED: core 0 sets, and core 1 for a curve; core 1 mixes with them; guard: atomic
	CShared<float> multiplier[NN];
	CShared<float> panorama[NN][2];		// (left and right of a change may be a chunk apart)

	float applied[NN][2];	// the gains of the last buffer (ramps)
	float* sumbufL;
	float* sumbufR;
	uint16_t buffer_length;
};

#endif
