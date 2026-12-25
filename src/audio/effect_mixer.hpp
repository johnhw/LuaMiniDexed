// Taken from https://github.com/manicken/Audio/tree/templateMixer
// Adapted for MiniDexed by Holger Wirtz <dcoredump@googlemail.com>

#ifndef effect_mixer_h_
#define effect_mixer_h_

#include <cstdint>
#include <assert.h>
#include "arm_math.h"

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
		for (uint8_t i=0; i<NN; i++)
		{
			multiplier[i] = 1.0f;
			panorama[i][0] = 1.0f;
			panorama[i][1] = 1.0f;
			applied[i][0] = 1.0f;
			applied[i][1] = 1.0f;
		}

		sumbufL=new float32_t[buffer_length];
		sumbufR=new float32_t[buffer_length];
		tmp=new float32_t[buffer_length];
		zeroFill();
	}

	~AudioStereoMixer()
	{
		delete [] sumbufL;
		delete [] sumbufR;
		delete [] tmp;
	}

	// The input's gain, 0..1 (as given: a caller wanting a curve makes it)
	void gain(uint8_t channel, float32_t gain)
	{
		if (channel >= NN) return;

		multiplier[channel] = gain > 1.0f ? 1.0f : gain > 0.0f ? gain : 0.0f;	// (NaN: 0)
	}

        void pan(uint8_t channel, float32_t pan)
	{
		if (channel >= NN) return;

		if (pan > 1.0f)
			pan = 1.0f;
		else if (pan < 0.0f)
			pan = 0.0f;

		// Constant power: 0 is left, 1 right (from
		// https://stackoverflow.com/questions/67062207/how-to-pan-audio-sample-data-naturally;
		// it had the sides the other way round, so 0 sounded right)
		panorama[channel][0]=arm_cos_f32(pan * (float32_t) (M_PI/2.0));
		panorama[channel][1]=arm_sin_f32(pan * (float32_t) (M_PI/2.0));
	}

	void doAddMix(uint8_t channel, float32_t* in) { doAddMix(channel, in, in); }
	void doAddMix(uint8_t channel, float32_t* left, float32_t* right)
	{
		assert(left && right);

		// left, then right. A changed gain (pan or level) ramps over
		// the buffer from the one applied last, so that it does not click.
		float32_t *sum[2] = { sumbufL, sumbufR };
		for (unsigned side = 0; side < 2; side++)
		{
			float32_t* in = side == 0 ? left : right;
			float32_t target = panorama[channel][side] * multiplier[channel];
			float32_t from = applied[channel][side];
			if (target == from)
			{
				arm_scale_f32(in, target, tmp, buffer_length);
			}
			else
			{
				float32_t step = (target - from) / buffer_length;
				for (uint16_t i = 0; i < buffer_length; i++)
				{
					tmp[i] = in[i] * (from + step * (i + 1));
				}
				applied[channel][side] = target;
			}
			arm_add_f32(sum[side], tmp, sum[side], buffer_length);
		}
	}

	void getBuffers(float32_t (*buffers[2]))
	{
		buffers[0] = sumbufL;
		buffers[1] = sumbufR;
	}

	void zeroFill()
	{
		arm_fill_f32(0.0f, sumbufL, buffer_length);
		arm_fill_f32(0.0f, sumbufR, buffer_length);
	}

	float32_t getMultiplier(uint8_t channel) const { return multiplier[channel]; }	// tests
	float32_t getPanorama(uint8_t channel, unsigned side) const { return panorama[channel][side]; }	// tests

private:
	float32_t multiplier[NN];
	float32_t panorama[NN][2];
	float32_t applied[NN][2];	// the gains of the last buffer (ramps)
	float32_t* sumbufL;
	float32_t* sumbufR;
	float32_t* tmp;			// (doAddMix's: no array on the stack)
	uint16_t buffer_length;
};

#endif
