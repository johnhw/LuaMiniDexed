/*
   Copyright 2012 Google Inc.

   Licensed under the Apache License, Version 2.0 (the "License");
   you may not use this file except in compliance with the License.
   You may obtain a copy of the License at

        http://www.apache.org/licenses/LICENSE-2.0

   Unless required by applicable law or agreed to in writing, software
   distributed under the License is distributed on an "AS IS" BASIS,
   WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
   See the License for the specific language governing permissions and
   limitations under the License.
*/

#ifndef __FREQLUT_H
#define __FREQLUT_H

#include "synth.h"

class Freqlut {
  public:
    static void init(FRAC_NUM sample_rate);
    static bool initDone;
    static int32_t lookup(int32_t logfreq);
};

// MiniDexed: the table and lookup here, inline (a call for each operator of
// each note, each block)
#define FREQLUT_LG_N_SAMPLES 10
#define FREQLUT_N_SAMPLES (1 << FREQLUT_LG_N_SAMPLES)
#define FREQLUT_SAMPLE_SHIFT (24 - FREQLUT_LG_N_SAMPLES)
#define FREQLUT_MAX_LOGFREQ_INT 20
extern int32_t freqlut_lut[FREQLUT_N_SAMPLES + 1];

// Note: if logfreq is more than 20.0, the results will be inaccurate. However,
// that will be many times the Nyquist rate.
inline int32_t Freqlut::lookup(int32_t logfreq) {
  int32_t ix = (logfreq & 0xffffff) >> FREQLUT_SAMPLE_SHIFT;

  int32_t y0 = freqlut_lut[ix];
  int32_t y1 = freqlut_lut[ix + 1];
  int32_t lowbits = logfreq & ((1 << FREQLUT_SAMPLE_SHIFT) - 1);
  int32_t y = y0 + ((((int64_t)(y1 - y0) * (int64_t)lowbits)) >> FREQLUT_SAMPLE_SHIFT);
  int32_t hibits = logfreq >> 24;
  // MiniDexed: a shift of 0..31 (any other is undefined: the Pi shifts by
  // the count mod 32, so an operator far above 1 MHz stopped dead, and
  // one below 1/2048 Hz would have been a loud alias)
  if (hibits > FREQLUT_MAX_LOGFREQ_INT)
    hibits = FREQLUT_MAX_LOGFREQ_INT;
  if (hibits < FREQLUT_MAX_LOGFREQ_INT - 31)
    return 0;
  return y >> (FREQLUT_MAX_LOGFREQ_INT - hibits);
}

#endif
