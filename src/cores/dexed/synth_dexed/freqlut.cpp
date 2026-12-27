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

// Resolve frequency signal (1.0 in Q24 format = 1 octave) to phase delta.

// The LUT is just a global, and we'll need the init function to be called before
// use.

#include <stdint.h>
#include <math.h>

#include "freqlut.h"
#include "synth.h"


TABLE_MEM int32_t freqlut_lut[FREQLUT_N_SAMPLES + 1];

bool Freqlut::initDone = false;
void Freqlut::init(FRAC_NUM sample_rate) {
  if (initDone)
    return;

  initDone = true;
  
  FRAC_NUM y = (1LL << (24 + FREQLUT_MAX_LOGFREQ_INT)) / sample_rate;
  FRAC_NUM inc = pow(2, 1.0 / FREQLUT_N_SAMPLES);
  for (int i = 0; i < FREQLUT_N_SAMPLES + 1; i++) {
    freqlut_lut[i] = (int32_t)floor(y + 0.5);
    y *= inc;
  }
}

// (Freqlut::lookup: freqlut.h, inline: MiniDexed)
