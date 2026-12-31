/**

   Copyright (c) 2013 Pascal Gauthier.

   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 3 of the License, or
   (at your option) any later version.

   This program is distributed in the hope that it will be useful,
   but WITHOUT ANY WARRANTY; without even the implied warranty of
   MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
   GNU General Public License for more details.

   You should have received a copy of the GNU General Public License
   along with this program; if not, write to the Free Software Foundation,
   Inc., 51 Franklin Street, Fifth Floor, Boston, MA 02110-1301  USA

*/

#pragma once

#include <stdint.h>

// The TG's filter, on all of its notes together: the classic one (upstream's, the OB-Xd's) and two that
// saturate. The DX7's, whose engine it came from, and any other core's, in mono or stereo (tgtone.h):
// processTwo has the two sides as two objects with the same settings, done side by side, and gives
// each what process gives (the classic to the bit, the others but for rounding). **The members stay where they are:** they are in Dexed, and moving them
// made its notes slower (notes/synth.md).

class PluginFx {
    float s1, s2, s3, s4;
    float sampleRate;
    float sampleRateInv;
    float d, c;
    float R24;
    float rcor24, rcor24Inv;
    float bright;

    // 24 db multimode
    float mm;
    float mmt;
    int32_t mmch;

    // preprocess values taken the UI
    float rCutoff;
    float rReso;
    float rGain;

    // thread values; if these are different from the UI,
    // it needs to be recalculated.
    float pReso;
    float pCutoff;
    float pGain;

    // I am still keeping the 2pole w/multimode filter
    inline float NR(float sample, float g);
    bool bandPassSw;
  public:
    // MiniDexed: the filter's mode: 0 the classic (the OB-Xd's 4-pole,
    // below), else PluginFxNL's (Dexed's fx_nl), which runs after this one.
    // (In bandPassSw's padding: the class's layout, and Dexed's, as it was)
    uint8_t Mode;
  private:
    float rcor, rcorInv;
    int32_t R;

    float dc_id;
    float dc_od;
    float dc_r;

    inline bool before(float *work, uint16_t sampleSize);
    struct Classic {
      float g, one_g, lpc, ml, R24, one_G, low, one_low, bright, one_bright, damp, damp_inv;
      double level;
    };
    inline Classic coefficients(void) const;
    template <class V, class Get, class Put>
    static inline void classic(const Classic &p, V (&s)[6], uint16_t sampleSize, const Get &get, const Put &put);

  public:
    PluginFx();

    // this is set directly by the ui / parameter
    float Cutoff;
    float Reso;
    float Gain;

    float aGain;

    // MiniDexed: the classic filter's state cleared (at a change back to
    // it: its state from before the other mode would play a click)
    void clearFilter(void) { s1 = s2 = s3 = s4 = c = d = 0; }
    // MiniDexed: and the DC filter's
    void clearAll(void) { clearFilter(); dc_id = dc_od = 0; }

    void init(float sampleRate);
    void process(float *work, uint16_t sampleSize);
    static void processTwo(PluginFx &l, PluginFx &r, float *left, float *right, uint16_t sampleSize);
    float getGain(void);
};

// MiniDexed: the filter's nonlinear modes (PluginFx::Mode 1, an SVF, and 2,
// a single-saturator ladder), after PluginFx::process (its DC filter and
// gain), at its Cutoff and Reso. A class of its own, at the end of Dexed, so
// that nothing of Dexed's moves for it.
class PluginFxNL {
    float sampleRate;
    float sampleRateInv;
    float ns[4];                // the state (SVF: ns[0], ns[1])
    float nG, nK, nD;           // the coefficients at the last block's end
    float tG, tK, tD;           // and those wanted (smoothed over a block)
    float nCutoff, nReso, nDrive;
    uint8_t nMode;              // the mode the state is for
    void targets(const PluginFx &fx);
    void start(const PluginFx &fx);
    template <bool Linear, class V, class Get, class Put>
    inline void block(bool isSVF, V (&s)[4], uint16_t sampleSize, const Get &get, const Put &put) const;

  public:
    PluginFxNL();
    // Drive 0-1 (0: linear), Output the SVF's (0 lowpass, 1 bandpass,
    // 2 highpass, 3 notch), Poles the ladder's tap (1-4: -6 to -24 dB an
    // octave)
    float Drive;
    uint8_t Output;
    uint8_t Poles;
    // the mode set (setFilterMode, from another core): getSamples
    // takes it into PluginFx::Mode at a block's start, so that a block
    // plays one mode throughout
    uint8_t Want;
    void init(float sampleRate);
    void reset(void) { nMode = 0xff; }  // at a change of mode: the state cleared
    void process(const PluginFx &fx, float *work, uint16_t sampleSize);
    static void processTwo(PluginFxNL &l, PluginFxNL &r, const PluginFx &fx, float *left, float *right,
                           uint16_t sampleSize);
};
