/*
 * Copyright 2014 Pascal Gauthier.
 * Copyright 2012 Google Inc.
 *
 * Licensed under the Apache License, Version 2.0 (the "License");
 * you may not use this file except in compliance with the License.
 * You may obtain a copy of the License at
 *
 *      http://www.apache.org/licenses/LICENSE-2.0
 *
 * Unless required by applicable law or agreed to in writing, software
 * distributed under the License is distributed on an "AS IS" BASIS,
 * WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 * See the License for the specific language governing permissions and
 * limitations under the License.
 */

#ifndef ENGINEMKI_H_INCLUDED
#define ENGINEMKI_H_INCLUDED

#include "aligned_buf.h"
#include "fm_op_kernel.h"
#include "controllers.h"
#include "fm_core.h"

class EngineMkI : public FmCore {
public:
    EngineMkI();
    ~EngineMkI() {};
    static bool initDone;
    
    void render_dx7(const Note *notes, int n, int algorithm) override {      // MiniDexed: (one by one)
      for (int k = 0; k < n; k++)
        render(notes[k].output, notes[k].params, algorithm, notes[k].fb_buf, notes[k].fb_shift);
    }
    using FmCore::render;
    void render(int32_t *output, FmOpParams *params, int32_t algorithm, int32_t *fb_buf, int32_t feedback_shift);
    
    void compute(int32_t *output, const int32_t *input, int32_t phase0, int32_t freq, int32_t gain1, int32_t gain2, bool add);
    
    void compute_pure(int32_t *output, int32_t phase0, int32_t freq, int32_t gain1, int32_t gain2, bool add);
    
    void compute_fb(int32_t *output, int32_t phase0, int32_t freq, int32_t gain1, int32_t gain2, int32_t *fb_buf, int32_t fb_gain, bool add);
    
    void compute_fb2(int32_t *output, FmOpParams *params, int32_t gain01, int32_t gain02, int32_t *fb_buf, int32_t fb_shift);
    
    void compute_fb3(int32_t *output, FmOpParams *params, int32_t gain01, int32_t gain02, int32_t *fb_buf, int32_t fb_shift);

    // MiniDexed: the TX81Z's waves W2..W8 (wave 1..FmOpKernel::MaxWave) in
    // the log domain (notes/waves.md §4.2); any other wave (the
    // blends, the tables) is the sine. wave: one sample at phase (1 << 24
    // a cycle) and attenuation env; compute_wave as compute (input NULL:
    // as compute_pure), compute_fb_wave as compute_fb.
    static int32_t wave(uint8_t w, int32_t phase, uint16_t env);
    void compute_wave(uint8_t w, int32_t *output, const int32_t *input, int32_t phase0, int32_t freq, int32_t gain1, int32_t gain2, bool add);
    void compute_fb_wave(uint8_t w, int32_t *output, int32_t phase0, int32_t freq, int32_t gain1, int32_t gain2, int32_t *fb_buf, int32_t fb_shift, bool add);
    // compute_fb2 and compute_fb3 with each operator's wave
    void compute_fbn_wave(int nOps, int32_t *output, FmOpParams *params, int32_t gain01, int32_t gain02, int32_t *fb_buf, int32_t fb_shift);
};


#endif  // ENGINEMKI_H_INCLUDED
