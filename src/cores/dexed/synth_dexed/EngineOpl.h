/**
 *
 * Copyright (c) 2014 Pascal Gauthier.
 *
 * This program is free software; you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation; either version 3 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program; if not, write to the Free Software Foundation,
 * Inc., 51 Franklin Street, Fifth Floor, Boston, MA 02110-1301  USA
 *
 */

#ifndef ENGINEOPL_H_INCLUDED
#define ENGINEOPL_H_INCLUDED

#include "aligned_buf.h"
#include "fm_op_kernel.h"
#include "controllers.h"
#include "fm_core.h"

class EngineOpl : public FmCore {
public:
    EngineOpl() { gain_scale = 2; }     // MiniDexed: (FmCore::gain_scale)
    ~EngineOpl() {};
    void render_dx7(const Note *notes, int n, int algorithm) override {      // MiniDexed: (one by one)
      for (int k = 0; k < n; k++)
        render(notes[k].output, notes[k].params, algorithm, notes[k].fb_buf, notes[k].fb_shift);
    }
    using FmCore::render;
    void render(int32_t *output, FmOpParams *params, int32_t algorithm, int32_t *fb_buf, int32_t feedback_shift);
    void compute(int32_t *output, const int32_t *input, int32_t phase0, int32_t freq, int32_t gain1, int32_t gain2, bool add);
    void compute_pure(int32_t *output, int32_t phase0, int32_t freq, int32_t gain1, int32_t gain2, bool add);
    void compute_fb(int32_t *output, int32_t phase0, int32_t freq, int32_t gain1, int32_t gain2, int32_t *fb_buf, int32_t fb_gain, bool add);

    // MiniDexed: the TX81Z's waves W2..W8 (wave 1..FmOpKernel::MaxWave) in
    // the log domain (notes/waves.md §4.2); any other wave (the
    // blends, the tables) is the sine. wave: one sample at phase (1024 a
    // cycle) and attenuation env (0..511); compute_wave as compute (input
    // NULL: as compute_pure), compute_fb_wave as compute_fb.
    static int32_t wave(uint8_t w, uint16_t phase, uint16_t env);
    void compute_wave(uint8_t w, int32_t *output, const int32_t *input, int32_t phase0, int32_t freq, int32_t gain1, int32_t gain2, bool add);
    void compute_fb_wave(uint8_t w, int32_t *output, int32_t phase0, int32_t freq, int32_t gain1, int32_t gain2, int32_t *fb_buf, int32_t fb_shift, bool add);
};

#endif  // ENGINEOPL_H_INCLUDED
