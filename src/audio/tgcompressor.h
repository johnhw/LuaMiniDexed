// A TG's compressor: the DX7's (Synth_Dexed's, in Dexed), and any other core's in stereo (tgtone.h):
// doCompressionTwo. The master's is effect_compressor.h, with settings that do the same.
//
/* From https://github.com/chipaudette/OpenAudio_ArduinoLibrary */

/*
   AudioEffectCompressor

   Created: Chip Audette, Dec 2016 - Jan 2017
   Purpose; Apply dynamic range compression to the audio stream.
            Assumes floating-point data.

   This processes a single stream fo audio data (ie, it is mono)

   MIT License.  use at your own risk.
*/

#ifndef _COMPRESSOR_H
#define _COMPRESSOR_H

#ifndef TEENSYDUINO

#include <algorithm>
#include <inttypes.h>
#include "dsp/compat/arm_math.h"	// (the loops of dsp/dsp.h, by CMSIS-DSP's names)
#include <string.h>
#include <initializer_list>
#include <math.h>
#if defined(__aarch64__)
#include <arm_neon.h>
#endif

// MiniDexed: newlib's frexpf and expf (each sample's), inline: the same
// operations as the library's, so the same results bit for bit (expf: its
// fast path, |x| < 88, as newlib builds it for AArch64, round to nearest
// with ties away (frinta, fcvtas) and no fused multiply-add; elsewhere, and
// off AArch64, the library's own)
static inline float md_frexpf(float x, int *e)
{
  uint32_t u;
  memcpy(&u, &x, 4);
  uint32_t ix = u & 0x7fffffffu;
  if (ix < 0x00800000u || ix >= 0x7f800000u)   // 0, subnormal, inf, nan
    return frexpf(x, e);
  *e = (int) (ix >> 23) - 126;
  u = (u & 0x807fffffu) | 0x3f000000u;
  memcpy(&x, &u, 4);
  return x;
}

#if defined(__aarch64__)
// (a product the compiler may not fuse with the sum it goes to: newlib is
// built without fused multiply-adds, this file with)
static inline double md_unfused(double x)
{
  __asm__ ("" : "+w" (x));
  return x;
}

static const uint64_t md_exp2f_tab[32] = {   // newlib's __exp2f_data.tab
    0x3ff0000000000000, 0x3fefd9b0d3158574, 0x3fefb5586cf9890f, 0x3fef9301d0125b51,
    0x3fef72b83c7d517b, 0x3fef54873168b9aa, 0x3fef387a6e756238, 0x3fef1e9df51fdee1,
    0x3fef06fe0a31b715, 0x3feef1a7373aa9cb, 0x3feedea64c123422, 0x3feece086061892d,
    0x3feebfdad5362a27, 0x3feeb42b569d4f82, 0x3feeab07dd485429, 0x3feea47eb03a5585,
    0x3feea09e667f3bcd, 0x3fee9f75e8ec5f74, 0x3feea11473eb0187, 0x3feea589994cce13,
    0x3feeace5422aa0db, 0x3feeb737b0cdc5e5, 0x3feec49182a3f090, 0x3feed503b23e255d,
    0x3feee89f995ad3ad, 0x3feeff76f2fb5e47, 0x3fef199bdd85529c, 0x3fef3720dcef9069,
    0x3fef5818dcfba487, 0x3fef7c97337b9b5f, 0x3fefa4afa2a490da, 0x3fefd0765b6e4540,
};
#define MD_EXPF_CONSTANTS \
  const double InvLn2N = 46.166241308446828; \
  const double C0 = 1.6938359250920212e-06; \
  const double C1 = 0.00023459809789509004; \
  const double C2 = 0.021660849396613134;

static inline float md_expf(float x)
{
  const uint64_t *tab = md_exp2f_tab;
  // (invln2_scaled and poly_scaled: 0x1.71547652b82fep+5,
  // 0x1.c6af84b912394p-20, 0x1.ebfce50fac4f3p-13, 0x1.62e42ff0c52d6p-6)
  MD_EXPF_CONSTANTS
  uint32_t u;
  memcpy(&u, &x, 4);
  if (((u >> 20) & 0x7ff) > 0x42a)    // |x| >= 88, or nan: the library
    return expf(x);
  double z = md_unfused(InvLn2N * (double) x);
  double kd = vget_lane_f64(vrnda_f64(vdup_n_f64(z)), 0);
  uint64_t ki = (uint64_t) vcvtad_s64_f64(z);
  double r = z - kd;
  uint64_t t = tab[ki % 32] + (ki << 47);
  double s;
  memcpy(&s, &t, 8);
  double zz = md_unfused(C0 * r) + C1;
  double r2 = r * r;
  double y = md_unfused(C2 * r) + 1;
  y = md_unfused(zz * r2) + y;
  y = y * s;
  return (float) y;
}

static inline float64x2_t md_unfused2(float64x2_t x)
{
  __asm__ ("" : "+w" (x));
  return x;
}

// md_expf of two lanes, each as md_expf computes it (|x| < 88 in both)
static inline float32x2_t md_expf2(float32x2_t x)
{
  MD_EXPF_CONSTANTS
  float64x2_t z = md_unfused2(vmulq_n_f64(vcvt_f64_f32(x), InvLn2N));
  float64x2_t kd = vrndaq_f64(z);
  int64x2_t ki = vcvtaq_s64_f64(z);
  float64x2_t r = vsubq_f64(z, kd);
  uint64x2_t t = vcombine_u64(vcreate_u64(md_exp2f_tab[vgetq_lane_s64(ki, 0) & 31]),
                              vcreate_u64(md_exp2f_tab[vgetq_lane_s64(ki, 1) & 31]));
  t = vaddq_u64(t, vshlq_n_u64(vreinterpretq_u64_s64(ki), 47));
  float64x2_t sc = vreinterpretq_f64_u64(t);
  float64x2_t zz = vaddq_f64(md_unfused2(vmulq_n_f64(r, C0)), vdupq_n_f64(C1));
  float64x2_t r2 = vmulq_f64(r, r);
  float64x2_t y = vaddq_f64(md_unfused2(vmulq_n_f64(r, C2)), vdupq_n_f64(1.0));
  y = vaddq_f64(md_unfused2(vmulq_f64(zz, r2)), y);
  y = vmulq_f64(y, sc);
  return vcvt_f32_f64(y);
}

// out[0..3] = md_expf(x[0..3])
static inline void md_expf4(float32x4_t x, float *out)
{
  uint32_t ax = vmaxvq_u32(vandq_u32(vreinterpretq_u32_f32(x), vdupq_n_u32(0x7fffffffu)));
  if (ax < 0x32800000u) {   // each |x| < 2^-26: the library's expf is 1 (checked for each)
    vst1q_f32(out, vdupq_n_f32(1.0f));
  } else if ((ax >> 20) > 0x42a) {   // a lane the library's: each as md_expf
    float v[4];
    vst1q_f32(v, x);
    for (int j = 0; j < 4; j++)
      out[j] = md_expf(v[j]);
  } else {
    vst1q_f32(out, vcombine_f32(md_expf2(vget_low_f32(x)), md_expf2(vget_high_f32(x))));
  }
}

// out[i] = md_expf(k * in[i]) (k * in[i] a float product, as pow10f's)
static inline void md_expf_block(const float *in, float k, float *out, int len)
{
  int i = 0;
  // eight at a time: when all eight take the vector path, as two
  // independent fours (more for the core to overlap)
  for (; i + 8 <= len; i += 8) {
    float32x4_t x0 = vmulq_n_f32(vld1q_f32(in + i), k);
    float32x4_t x1 = vmulq_n_f32(vld1q_f32(in + i + 4), k);
    uint32x4_t a0 = vandq_u32(vreinterpretq_u32_f32(x0), vdupq_n_u32(0x7fffffffu));
    uint32x4_t a1 = vandq_u32(vreinterpretq_u32_f32(x1), vdupq_n_u32(0x7fffffffu));
    if (vminvq_u32(vminq_u32(a0, a1)) < 0x32800000u || (vmaxvq_u32(vmaxq_u32(a0, a1)) >> 20) > 0x42a) {
      md_expf4(x0, out + i);
      md_expf4(x1, out + i + 4);
      continue;
    }
    float32x2_t y0 = md_expf2(vget_low_f32(x0)), y1 = md_expf2(vget_high_f32(x0));
    float32x2_t y2 = md_expf2(vget_low_f32(x1)), y3 = md_expf2(vget_high_f32(x1));
    vst1q_f32(out + i, vcombine_f32(y0, y1));
    vst1q_f32(out + i + 4, vcombine_f32(y2, y3));
  }
  for (; i + 4 <= len; i += 4)
    md_expf4(vmulq_n_f32(vld1q_f32(in + i), k), out + i);
  for (; i < len; i++)
    out[i] = md_expf(k * in[i]);
}

// MiniDexed: x as it is, but not fused into an add (see md_unfused)
static inline float32x4_t md_unfused4(float32x4_t x)
{
  __asm__("" : "+w"(x));
  return x;
}

// MiniDexed: s[0..3] transposed (four rows of four)
static inline void md_tr4(float32x4_t s[4])
{
  float32x4_t t0 = vtrn1q_f32(s[0], s[1]), t1 = vtrn2q_f32(s[0], s[1]);
  float32x4_t t2 = vtrn1q_f32(s[2], s[3]), t3 = vtrn2q_f32(s[2], s[3]);
  s[0] = vreinterpretq_f32_f64(vtrn1q_f64(vreinterpretq_f64_f32(t0), vreinterpretq_f64_f32(t2)));
  s[1] = vreinterpretq_f32_f64(vtrn1q_f64(vreinterpretq_f64_f32(t1), vreinterpretq_f64_f32(t3)));
  s[2] = vreinterpretq_f32_f64(vtrn2q_f64(vreinterpretq_f64_f32(t0), vreinterpretq_f64_f32(t2)));
  s[3] = vreinterpretq_f32_f64(vtrn2q_f64(vreinterpretq_f64_f32(t1), vreinterpretq_f64_f32(t3)));
}
#else
static inline float md_expf(float x) { return expf(x); }
#endif

#define MAX_LEN 2048
// MiniDexed: each block's arrays are MAX_LEN + 16 floats: at MAX_LEN (8 KB
// each) their first lines, all a block uses, fell in the same few sets of
// the L1 cache (two ways), and evicted each other every sample

class Compressor
{
  //GUI: inputs:1, outputs:1  //this line used for automatic generation of GUI node
  public:
    //constructor
    Compressor(const float sample_rate_Hz) {
	  //setDefaultValues(AUDIO_SAMPLE_RATE);   resetStates();
	  setDefaultValues(sample_rate_Hz);
          resetStates();
    };
	
    void setDefaultValues(const float sample_rate_Hz) {
      setThresh_dBFS(-20.0f);     //set the default value for the threshold for compression
      setCompressionRatio(5.0f);  //set the default copression ratio
      setAttack_sec(0.005f, sample_rate_Hz);  //default to this value
      setRelease_sec(0.200f, sample_rate_Hz); //default to this value
      setHPFilterCoeff(sample_rate_Hz); 
      enableHPFilter(true);  //enable the HP filter to remove any DC offset from the audio
    }


    //here's the method that does all the work
    void doCompression(float *audio_block, uint16_t len) {
      //Serial.println("AudioEffectGain_F32: updating.");  //for debugging.
      if (!audio_block)
        return;

      // MiniDexed: a longer block in parts (a single-core Pi's chunk may be
      // 4096; it was not compressed, and printed here)
      for (; len > MAX_LEN; audio_block += MAX_LEN, len -= MAX_LEN)
        doCompression(audio_block, MAX_LEN);

      //apply a high-pass filter to get rid of the DC offset
      if (use_HP_prefilter)
        arm_biquad_cascade_df1_f32(&hp_filt_struct, audio_block, audio_block, len);
      
      //apply the pre-gain...a negative or unity gain value will disable
      if (pre_gain > 0.0f && pre_gain != 1.0f)
        arm_scale_f32(audio_block, pre_gain, audio_block, len); //use ARM DSP for speed!

      //calculate the level of the audio (ie, calculate a smoothed version of the signal power)
      float audio_level_dB_block[MAX_LEN + 16];
      calcAudioLevel_dB(audio_block, audio_level_dB_block, len); //returns through audio_level_dB_block

      //compute the desired gain based on the observed audio level
      float gain_block[MAX_LEN + 16];
      calcGain(audio_level_dB_block, gain_block, len);  //returns through gain_block

      //apply the desired gain...store the processed audio back into audio_block
      arm_mult_f32(audio_block, gain_block, audio_block, len);
    }

    // MiniDexed: left and right, with one level, the mean of their powers, and one gain, so that the
    // picture stays where it is; two alike each get what doCompression gives. The settings and all
    // but the high pass are c's; other has only the right side's of that
    static void doCompressionTwo(Compressor &c, Compressor &other, float *left, float *right, uint16_t len) {
      for (; len > MAX_LEN; left += MAX_LEN, right += MAX_LEN, len -= MAX_LEN)
        doCompressionTwo(c, other, left, right, MAX_LEN);
      if (c.use_HP_prefilter) {
        arm_biquad_cascade_df1_f32(&c.hp_filt_struct, left, left, len);
        arm_biquad_cascade_df1_f32(&other.hp_filt_struct, right, right, len);
        for (float *z : { c.hp_state, other.hp_state })
          for (int i = 0; i < 4 * hp_nstages; i++)
            if (fabsf(z[i]) < 1e-15f) z[i] = 0;         // (a sound long gone)
      }
      if (c.pre_gain > 0.0f && c.pre_gain != 1.0f) {
        arm_scale_f32(left, c.pre_gain, left, len);
        arm_scale_f32(right, c.pre_gain, right, len);
      }
      float pow_block[MAX_LEN + 16], block[MAX_LEN + 16];
      for (uint16_t i = 0; i < len; i++)
        pow_block[i] = 0.5f * (left[i] * left[i] + right[i] * right[i]);
      c.calcLevel_dB(pow_block, block, len);
      c.calcGain(block, pow_block, len);
      if (c.prev_gain_dB > -1e-15f) c.prev_gain_dB = 0;
      arm_mult_f32(left, pow_block, left, len);
      arm_mult_f32(right, pow_block, right, len);
    }

    // Here's the method that estimates the level of the audio (in dB)
    // It squares the signal and low-pass filters to get a time-averaged
    // signal power.  It then 
    void calcAudioLevel_dB(float *wav_block, float *level_dB_block, uint16_t len) { 
    	
      // calculate the instantaneous signal power (square the signal)
      float wav_pow_block[MAX_LEN + 16];
      arm_mult_f32(wav_block, wav_block, wav_pow_block, len);
      calcLevel_dB(wav_pow_block, level_dB_block, len);
    }

    // MiniDexed: the same, of the signal's power (which is used up)
    void calcLevel_dB(float *wav_pow_block, float *level_dB_block, uint16_t len) {
      // low-pass filter and convert to dB
      float c1 = level_lp_const, c2 = 1.0f - c1; //prepare constants
#if defined(__aarch64__)
      // MiniDexed: the filter first, then the logarithms four at a time
      // (each as log10f_approx, and the filter as it was compiled: c2 * x
      // rounded, then a fused multiply-add)
      float prev = prev_level_lp_pow;
      for (uint16_t i = 0; i < len; i++) {
        prev = __builtin_fmaf(c1, prev, c2 * wav_pow_block[i]);
        wav_pow_block[i] = prev;
      }
      prev_level_lp_pow = prev;
      log10f_approx_block(wav_pow_block, level_dB_block, len);
#else
      for (uint16_t i = 0; i < len; i++) {
        // first-order low-pass filter to get a running estimate of the average power
        wav_pow_block[i] = c1*prev_level_lp_pow + c2*wav_pow_block[i];
        
        // save the state of the first-order low-pass filter
        prev_level_lp_pow = wav_pow_block[i]; 

        //now convert the signal power to dB (but not yet multiplied by 10.0)
        level_dB_block[i] = log10f_approx(wav_pow_block[i]);
      }
#endif

      //limit the amount that the state of the smoothing filter can go toward negative infinity
      if (prev_level_lp_pow < (1.0E-13)) prev_level_lp_pow = 1.0E-13;  //never go less than -130 dBFS 

      //scale the wav_pow_block by 10.0 to complete the conversion to dB
      arm_scale_f32(level_dB_block, 10.0f, level_dB_block, len); //use ARM DSP for speed!

      return; //output is passed through level_dB_block
    }

    //This method computes the desired gain from the compressor, given an estimate
    //of the signal level (in dB)
    void calcGain(float *audio_level_dB_block, float *gain_block,uint16_t len) { 
    
      //first, calculate the instantaneous target gain based on the compression ratio
      float inst_targ_gain_dB_block[MAX_LEN + 16];
      calcInstantaneousTargetGain(audio_level_dB_block, inst_targ_gain_dB_block,len);
    
      //second, smooth in time (attack and release) by stepping through each sample
      float gain_dB_block[MAX_LEN + 16];
      calcSmoothedGain_dB(inst_targ_gain_dB_block,gain_dB_block, len);

      //finally, convert from dB to linear gain: gain = 10^(gain_dB/20);  (ie this takes care of the sqrt, too!)
      arm_scale_f32(gain_dB_block, 1.0f/20.0f, gain_dB_block, len);  //divide by 20 
#if defined(__aarch64__)
      md_expf_block(gain_dB_block, 2.302585092994f, gain_block, len);  // MiniDexed: pow10f's, four at a time
#else
      for (uint16_t i = 0; i < len; i++) gain_block[i] = pow10f(gain_dB_block[i]); //do the 10^(x)
#endif

      return;  //output is passed through gain_block
    }
      
    //Compute the instantaneous desired gain, including the compression ratio and
    //threshold for where the comrpession kicks in
    void calcInstantaneousTargetGain(float *audio_level_dB_block, float *inst_targ_gain_dB_block, uint16_t len) {
      
      // how much are we above the compression threshold?
      float above_thresh_dB_block[MAX_LEN + 16];

      arm_offset_f32(audio_level_dB_block,  //CMSIS DSP for "add a constant value to all elements"
        -thresh_dBFS,                         //this is the value to be added
        above_thresh_dB_block,          //this is the output
        len);  

      // scale by the compression ratio...this is what the output level should be (this is our target level)
      arm_scale_f32(above_thresh_dB_block,    //CMSIS DSP for "multiply all elements by a constant value"
           1.0f / comp_ratio,                       //this is the value to be multiplied 
           inst_targ_gain_dB_block,           //this is the output
           len); 

      // compute the instantaneous gain...which is the difference between the target level and the original level
      arm_sub_f32(inst_targ_gain_dB_block,  //CMSIS DSP for "subtract two vectors element-by-element"
           above_thresh_dB_block,           //this is the vector to be subtracted
           inst_targ_gain_dB_block,         //this is the output
           len);

      // limit the target gain to attenuation only (this part of the compressor should not make things louder!)
      for (uint16_t i=0; i < len; i++) {
        if (inst_targ_gain_dB_block[i] > 0.0f) inst_targ_gain_dB_block[i] = 0.0f;
      }

      return;  //output is passed through inst_targ_gain_dB_block
    }

    //this method applies the "attack" and "release" constants to smooth the
    //target gain level through time.
    void calcSmoothedGain_dB(float *inst_targ_gain_dB_block, float *gain_dB_block, uint16_t len) {
      float gain_dB;
      float one_minus_attack_const = 1.0f - attack_const;
      float one_minus_release_const = 1.0f - release_const;
      for (uint16_t i = 0; i < len; i++) {
        gain_dB = inst_targ_gain_dB_block[i];

        //smooth the gain using the attack or release constants
        if (gain_dB < prev_gain_dB) {  //are we in the attack phase?
          gain_dB_block[i] = attack_const*prev_gain_dB + one_minus_attack_const*gain_dB;
        } else {   //or, we're in the release phase
          gain_dB_block[i] = release_const*prev_gain_dB + one_minus_release_const*gain_dB;
        }

        //save value for the next time through this loop
        prev_gain_dB = gain_dB_block[i];
      }

      return;  //the output here is gain_block
    }


    //methods to set parameters of this module
    void resetStates(void) {
      prev_level_lp_pow = 1.0E-13f;   // MiniDexed: silence (1, full scale, held the first 0.4 s down by 6 dB)
      prev_gain_dB = 0.0f;
      
      //initialize the HP filter.  (This also resets the filter states,)
      arm_biquad_cascade_df1_init_f32(&hp_filt_struct, hp_nstages, hp_coeff, hp_state);
    }
    void setPreGain(float g) {  pre_gain = g;  }
    void setPreGain_dB(float gain_dB) { setPreGain(pow(10.0, gain_dB / 20.0));  }
    void setCompressionRatio(float cr) {
      comp_ratio = std::max(0.001f, cr); //limit to positive values
      updateThresholdAndCompRatioConstants();
    }
    void setAttack_sec(float a, float fs_Hz) {
      attack_sec = a;
      attack_const = expf(-1.0f / (attack_sec * fs_Hz)); //expf() is much faster than exp()

      //also update the time constant for the envelope extraction
      setLevelTimeConst_sec(std::min(attack_sec,release_sec) / 5.0, fs_Hz);  //make the level time-constant one-fifth the gain time constants
    } 
    void setRelease_sec(float r, float fs_Hz) {
      release_sec = r;
      release_const = expf(-1.0f / (release_sec * fs_Hz)); //expf() is much faster than exp()

      //also update the time constant for the envelope extraction
      setLevelTimeConst_sec(std::min(attack_sec,release_sec) / 5.0, fs_Hz);  //make the level time-constant one-fifth the gain time constants
    }
    void setLevelTimeConst_sec(float t_sec, float fs_Hz) {
      const float min_t_sec = 0.002f;  //this is the minimum allowed value
      level_lp_sec = std::max(min_t_sec,t_sec);
      level_lp_const = expf(-1.0f / (level_lp_sec * fs_Hz)); //expf() is much faster than exp()
    }
    void setThresh_dBFS(float val) { 
      thresh_dBFS = val;
      setThreshPow(pow(10.0, thresh_dBFS / 10.0));
    }
    void enableHPFilter(bool flag) { use_HP_prefilter = flag; };

    //methods to return information about this module
    float getPreGain_dB(void) { return 20.0 * log10f_approx(pre_gain);  }
    float getAttack_sec(void) {  return attack_sec; }
    float getRelease_sec(void) {  return release_sec; }
    float getLevelTimeConst_sec(void) { return level_lp_sec; }
    float getThresh_dBFS(void) { return thresh_dBFS; }
    float getCompressionRatio(void) { return comp_ratio; }
    float getCurrentLevel_dBFS(void) { return 10.0* log10f_approx(prev_level_lp_pow); }
    float getCurrentGain_dB(void) { return prev_gain_dB; }

    void setHPFilterCoeff_N2IIR_Matlab(float b0, float b1, float b2, float a1, float a2){
      //https://www.keil.com/pack/doc/CMSIS/DSP/html/group__BiquadCascadeDF1.html#ga8e73b69a788e681a61bccc8959d823c5
      //Use matlab to compute the coeff for HP at 20Hz: [b,a]=butter(2,20/(44100/2),'high'); %assumes fs_Hz = 44100
      hp_coeff[0] = b0;   hp_coeff[1] = b1;  hp_coeff[2] = b2; //here are the matlab "b" coefficients
      hp_coeff[3] = -a1;  hp_coeff[4] = -a2;  //the DSP needs the "a" terms to have opposite sign vs Matlab    	
    }
    
  private:
    //state-related variables
    float *inputQueueArray_f32[1]; //memory pointer for the input to this module
    float prev_level_lp_pow = 1.0E-13f;
    float prev_gain_dB = 0.0; //last gain^2 used

    //HP filter state-related variables
    arm_biquad_casd_df1_inst_f32 hp_filt_struct;
    static const uint8_t hp_nstages = 1;
    float hp_coeff[5 * hp_nstages] = {1.0, 0.0, 0.0, 0.0, 0.0}; //no filtering. actual filter coeff set later
    float hp_state[4 * hp_nstages];
    void setHPFilterCoeff(uint32_t fs_Hz) {
      // The Butterworth high pass at 20 Hz, as Matlab's butter(2,20/(fs/2),'high')
      // (the RBJ cookbook's, Q 1/sqrt 2), for any rate: the table it replaces
      // had 96000's a2 mistyped (9.98, unstable) and none for other rates
      double w = 2.0 * 3.14159265358979323846 * 20.0 / fs_Hz;
      double alpha = sin(w) / (2.0 * sqrt(0.5));
      double a0 = 1.0 + alpha;
      setHPFilterCoeff_N2IIR_Matlab(
        (1.0 + cos(w)) / 2.0 / a0, -(1.0 + cos(w)) / a0, (1.0 + cos(w)) / 2.0 / a0,
        -2.0 * cos(w) / a0, (1.0 - alpha) / a0);
    }


    //private parameters related to gain calculation
    float attack_const, release_const, level_lp_const; //used in calcGain().  set by setAttack_sec() and setRelease_sec();
    float comp_ratio_const, thresh_pow_FS_wCR;  //used in calcGain();  set in updateThresholdAndCompRatioConstants()
    void updateThresholdAndCompRatioConstants(void) {
      comp_ratio_const = 1.0f-(1.0f / comp_ratio);
      thresh_pow_FS_wCR = powf(thresh_pow_FS, comp_ratio_const);    
    }

    //settings
    float attack_sec = 0.005f, release_sec = 0.200f, level_lp_sec = 0.002f;  // MiniDexed: as setDefaultValues has them (setAttack_sec read release_sec before it was set)
    float thresh_dBFS = 0.0;  //threshold for compression, relative to digital full scale
    float thresh_pow_FS = 1.0f;  //same as above, but not in dB
    void setThreshPow(float t_pow) { 
      thresh_pow_FS = t_pow;
      updateThresholdAndCompRatioConstants();
    }
    float comp_ratio = 1.0;  //compression ratio
    float pre_gain = -1.0;  //gain to apply before the compression.  negative value disables
    bool use_HP_prefilter;
    
    
    // Accelerate the powf(10.0,x) function
    static float pow10f(float x) {
      //return powf(10.0f,x)   //standard, but slower
      return md_expf(2.302585092994f*x);  //faster:  exp(log(10.0f)*x)
    }

    // Accelerate the log10f(x)  function?
    static float log10f_approx(float x) {
      //return log10f(x);   //standard, but slower
      return log2f_approx(x)*0.3010299956639812f; //faster:  log2(x)/log2(10)
    }
    
    /* ----------------------------------------------------------------------
    ** Fast approximation to the log2() function.  It uses a two step
    ** process.  First, it decomposes the floating-point number into
    ** a fractional component F and an exponent E.  The fraction component
    ** is used in a polynomial approximation and then the exponent added
    ** to the result.  A 3rd order polynomial is used and the result
    ** when computing db20() is accurate to 7.984884e-003 dB.
    ** ------------------------------------------------------------------- */
    //https://community.arm.com/tools/f/discussions/4292/cmsis-dsp-new-functionality-proposal/22621#22621
    //float log2f_approx_coeff[4] = {1.23149591368684f, -4.11852516267426f, 6.02197014179219f, -3.13396450166353f};
    static float log2f_approx(float X) {
      //float *C = &log2f_approx_coeff[0];
      float Y;
      float F;
      int E;
    
      // This is the approximation to log2()
      F = md_frexpf(fabsf(X), &E);
      //  Y = C[0]*F*F*F + C[1]*F*F + C[2]*F + C[3] + E;
      //Y = *C++;
      Y = 1.23149591368684f;
      Y *= F;
      //Y += (*C++);
      Y += -4.11852516267426f;
      Y *= F;
      //Y += (*C++);
      Y += 6.02197014179219f;
      Y *= F;
      //Y += (*C++);
      Y += -3.13396450166353f;
      Y += E;
    
      return(Y);
    }

#if defined(__aarch64__)
    // MiniDexed: out[i] = log10f_approx(in[i]), four at a time: the same
    // operations (frexpf's mantissa and exponent, the fused multiply-adds
    // the compiler makes of the polynomial, then + E, * log10(2)); a lane
    // not normal (0, subnormal, inf, nan): each by log10f_approx
    static void log10f_approx_block(const float *in, float *out, int len) {
      int i = 0;
      // eight at a time: when all eight are normal, as two independent fours
      for (; i + 8 <= len; i += 8) {
        uint32x4_t i0 = vandq_u32(vreinterpretq_u32_f32(vld1q_f32(in + i)), vdupq_n_u32(0x7fffffffu));
        uint32x4_t i1 = vandq_u32(vreinterpretq_u32_f32(vld1q_f32(in + i + 4)), vdupq_n_u32(0x7fffffffu));
        uint32x4_t m = vmaxq_u32(vsubq_u32(i0, vdupq_n_u32(0x00800000u)), vsubq_u32(i1, vdupq_n_u32(0x00800000u)));
        if (vmaxvq_u32(m) > 0x7effffffu) {
          log10f_approx4(in + i, out + i);
          log10f_approx4(in + i + 4, out + i + 4);
          continue;
        }
        vst1q_f32(out + i, log10f_approx_normal(i0));
        vst1q_f32(out + i + 4, log10f_approx_normal(i1));
      }
      for (; i + 4 <= len; i += 4)
        log10f_approx4(in + i, out + i);
      for (; i < len; i++)
        out[i] = log10f_approx(in[i]);
    }

    // log10f_approx of four normal floats' bits (sign cleared)
    static inline float32x4_t log10f_approx_normal(uint32x4_t ix) {
      const float32x4_t c0 = vdupq_n_f32(1.23149591368684f);
      const float32x4_t c1 = vdupq_n_f32(-4.11852516267426f);
      const float32x4_t c2 = vdupq_n_f32(6.02197014179219f);
      const float32x4_t c3 = vdupq_n_f32(-3.13396450166353f);
      float32x4_t f = vreinterpretq_f32_u32(vorrq_u32(vandq_u32(ix, vdupq_n_u32(0x007fffffu)), vdupq_n_u32(0x3f000000u)));
      float32x4_t e = vcvtq_f32_s32(vsubq_s32(vreinterpretq_s32_u32(vshrq_n_u32(ix, 23)), vdupq_n_s32(126)));
      float32x4_t y = vfmaq_f32(c1, f, c0);
      y = vfmaq_f32(c2, y, f);
      y = vfmaq_f32(c3, y, f);
      y = vaddq_f32(e, y);
      return vmulq_n_f32(y, 0.3010299956639812f);
    }

    // out[0..3] = log10f_approx(in[0..3])
    static inline void log10f_approx4(const float *in, float *out) {
      uint32x4_t ix = vandq_u32(vreinterpretq_u32_f32(vld1q_f32(in)), vdupq_n_u32(0x7fffffffu));
      if (vmaxvq_u32(vsubq_u32(ix, vdupq_n_u32(0x00800000u))) > 0x7effffffu) {
        for (int j = 0; j < 4; j++)
          out[j] = log10f_approx(in[j]);
      } else {
        vst1q_f32(out, log10f_approx_normal(ix));
      }
    }
#endif



  public:
#if defined(__aarch64__)
    // MiniDexed: four compressors at once (four tone generators' chunks),
    // each sample the same as doCompression gives: the three filters that
    // go sample by sample (the high pass, the level, the smoothing) wait on
    // the last sample's result, so four of them, a lane each, take about
    // the time of one; the rest goes chunk by chunk, as doCompression's
    // (the level's * 10 and the target gain in one pass)
    static const uint16_t BATCH_LEN = 256;

    // Whether doCompression4 can take these: lengths a multiple of 4, up
    // to BATCH_LEN, each with the high pass
    static bool canBatch(Compressor *const c[4], uint16_t len) {
      if (len == 0 || len > BATCH_LEN || (len & 3))
        return false;
      for (int k = 0; k < 4; k++)
        if (!c[k]->use_HP_prefilter || c[k]->hp_filt_struct.numStages != 1)
          return false;
      return true;
    }

    // The level's dB (from log10f_approx's) * 10, then
    // calcInstantaneousTargetGain: the same operations, in one pass (len a
    // multiple of 4)
    void calcTargetGain4(const float *log10_block, float *inst_targ_gain_dB_block, uint16_t len) {
      const float32x4_t ten = vdupq_n_f32(10.0f), off = vdupq_n_f32(-thresh_dBFS);
      const float32x4_t sc = vdupq_n_f32(1.0f / comp_ratio), z = vdupq_n_f32(0.0f);
      for (uint16_t i = 0; i < len; i += 4) {
        float32x4_t above = vaddq_f32(md_unfused4(vmulq_f32(vld1q_f32(log10_block + i), ten)), off);
        float32x4_t t = vsubq_f32(md_unfused4(vmulq_f32(above, sc)), above);
        vst1q_f32(inst_targ_gain_dB_block + i, vbslq_f32(vcgtq_f32(t, z), z, t));
      }
    }

    // c[k]->doCompression(block[k], len), for k = 0..3 (canBatch is true)
    static void doCompression4(Compressor *const c[4], float *const block[4], uint16_t len) {
      float a[4][BATCH_LEN + 16], b[4][BATCH_LEN + 16];

      // the high pass, as arm_biquad_cascade_df1_f32's NEON code: each
      // product rounded, y = ((b1 x1 + 0 x3) + a2 y2) + ((b0 x + b2 x2) + a1 y1),
      // where x3 is 0 for the chunk's first sample (that code's state
      // starts as 0, x2, x1)
      {
        float v[9][4];   // b0 b1 b2 a1 a2, then the state: x2 x1 y2 y1
        for (int k = 0; k < 4; k++) {
          for (int j = 0; j < 5; j++)
            v[j][k] = c[k]->hp_filt_struct.pCoeffs[j];
          for (int j = 0; j < 4; j++)
            v[5 + j][k] = c[k]->hp_filt_struct.pState[j];
        }
        const float32x4_t B0 = vld1q_f32(v[0]), B1 = vld1q_f32(v[1]), B2 = vld1q_f32(v[2]);
        const float32x4_t A1 = vld1q_f32(v[3]), A2 = vld1q_f32(v[4]);
        float32x4_t X2 = vld1q_f32(v[5]), X1 = vld1q_f32(v[6]);
        float32x4_t Y2 = vld1q_f32(v[7]), Y1 = vld1q_f32(v[8]);
        const float32x4_t Z = vdupq_n_f32(0.0f);
        float32x4_t X3 = Z;
        for (uint16_t i = 0; i < len; i += 4) {
          float32x4_t s[4];
          for (int k = 0; k < 4; k++)
            s[k] = vld1q_f32(block[k] + i);
          md_tr4(s);
          for (int j = 0; j < 4; j++) {
            float32x4_t t0 = vaddq_f32(md_unfused4(vmulq_f32(B1, X1)), md_unfused4(vmulq_f32(Z, X3)));
            t0 = vaddq_f32(t0, md_unfused4(vmulq_f32(A2, Y2)));
            float32x4_t t1 = vaddq_f32(md_unfused4(vmulq_f32(B0, s[j])), md_unfused4(vmulq_f32(B2, X2)));
            t1 = vaddq_f32(t1, md_unfused4(vmulq_f32(A1, Y1)));
            X3 = X2; X2 = X1; X1 = s[j];
            Y2 = Y1; Y1 = vaddq_f32(t0, t1);
            s[j] = Y1;
          }
          md_tr4(s);
          for (int k = 0; k < 4; k++)
            vst1q_f32(block[k] + i, s[k]);
        }
        float32x4_t st[4] = {X2, X1, Y2, Y1};
        md_tr4(st);
        for (int k = 0; k < 4; k++)
          vst1q_f32(c[k]->hp_filt_struct.pState, st[k]);
      }

      // the pre-gain, the power
      for (int k = 0; k < 4; k++) {
        if (c[k]->pre_gain > 0.0f && c[k]->pre_gain != 1.0f)
          arm_scale_f32(block[k], c[k]->pre_gain, block[k], len);
        arm_mult_f32(block[k], block[k], a[k], len);
      }

      // the level's low pass (as calcAudioLevel_dB), then its dB
      {
        float v[3][4];
        for (int k = 0; k < 4; k++) {
          float c1 = c[k]->level_lp_const, c2 = 1.0f - c1;
          v[0][k] = c1;
          v[1][k] = c2;
          v[2][k] = c[k]->prev_level_lp_pow;
        }
        const float32x4_t C1 = vld1q_f32(v[0]), C2 = vld1q_f32(v[1]);
        float32x4_t P = vld1q_f32(v[2]);
        for (uint16_t i = 0; i < len; i += 4) {
          float32x4_t s[4];
          for (int k = 0; k < 4; k++)
            s[k] = vld1q_f32(a[k] + i);
          md_tr4(s);
          for (int j = 0; j < 4; j++) {
            P = vfmaq_f32(vmulq_f32(C2, s[j]), C1, P);
            s[j] = P;
          }
          md_tr4(s);
          for (int k = 0; k < 4; k++)
            vst1q_f32(a[k] + i, s[k]);
        }
        float p[4];
        vst1q_f32(p, P);
        for (int k = 0; k < 4; k++) {
          c[k]->prev_level_lp_pow = p[k];
          log10f_approx_block(a[k], b[k], len);
          if (c[k]->prev_level_lp_pow < (1.0E-13)) c[k]->prev_level_lp_pow = 1.0E-13;
          c[k]->calcTargetGain4(b[k], a[k], len);
        }
      }

      // the gain's attack and release (as calcSmoothedGain_dB)
      {
        float v[5][4];
        for (int k = 0; k < 4; k++) {
          v[0][k] = c[k]->attack_const;
          v[1][k] = c[k]->release_const;
          v[2][k] = 1.0f - c[k]->attack_const;
          v[3][k] = 1.0f - c[k]->release_const;
          v[4][k] = c[k]->prev_gain_dB;
        }
        const float32x4_t KA = vld1q_f32(v[0]), KR = vld1q_f32(v[1]);
        const float32x4_t MA = vld1q_f32(v[2]), MR = vld1q_f32(v[3]);
        float32x4_t G = vld1q_f32(v[4]);
        for (uint16_t i = 0; i < len; i += 4) {
          float32x4_t s[4];
          for (int k = 0; k < 4; k++)
            s[k] = vld1q_f32(a[k] + i);
          md_tr4(s);
          for (int j = 0; j < 4; j++) {
            uint32x4_t att = vcltq_f32(s[j], G);
            G = vfmaq_f32(vmulq_f32(vbslq_f32(att, MA, MR), s[j]), vbslq_f32(att, KA, KR), G);
            s[j] = G;
          }
          md_tr4(s);
          for (int k = 0; k < 4; k++)
            vst1q_f32(b[k] + i, s[k]);
        }
        float g[4];
        vst1q_f32(g, G);
        for (int k = 0; k < 4; k++)
          c[k]->prev_gain_dB = g[k];
      }

      // the gain, applied
      for (int k = 0; k < 4; k++) {
        arm_scale_f32(b[k], 1.0f/20.0f, b[k], len);
        md_expf_block(b[k], 2.302585092994f, a[k], len);
        arm_mult_f32(block[k], a[k], block[k], len);
      }
    }
#endif
    
    
};

#else
#warning USING TEENSYDUINO SO INTERNAL COMPRESSOR IS DISABLED!
#endif // TEENSYDUINO
#endif
