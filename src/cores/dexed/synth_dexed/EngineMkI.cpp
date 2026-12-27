/*
 * Copyright (C) 2015-2017 Pascal Gauthier.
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
 * The code is based on ppplay https://github.com/stohrendorf/ppplay and opl3
 * math documentation :
 * https://github.com/gtaylormb/opl3_fpga/blob/master/docs/opl3math/opl3math.pdf
 *
 */

#include "EngineMkI.h"

#define _USE_MATH_DEFINES
#include <math.h>
#include <cstdlib>

#include "sin.h"
#include "exp2.h"

#ifdef DEBUG
    #include "time.h"
    //#define MKIDEBUG
#endif

const int32_t __attribute__ ((aligned(16))) zeros[_N_] = {0};

static const uint16_t NEGATIVE_BIT = 0x8000;
static const uint16_t ENV_BITDEPTH = 14;

static const uint16_t SINLOG_BITDEPTH = 10;
static const uint16_t SINLOG_TABLESIZE = 1<<SINLOG_BITDEPTH;
TABLE_MEM static uint16_t sinLogTable[SINLOG_TABLESIZE];

static const uint16_t SINEXP_BITDEPTH = 10;
static const uint16_t SINEXP_TABLESIZE = 1<<SINEXP_BITDEPTH;
TABLE_MEM static uint16_t sinExpTable[SINEXP_TABLESIZE];

const uint16_t ENV_MAX = 1<<ENV_BITDEPTH;
bool EngineMkI::initDone = false;

static inline uint16_t sinLog(uint16_t phi) {
    const uint16_t SINLOG_TABLEFILTER = SINLOG_TABLESIZE-1;
    const uint16_t index = (phi & SINLOG_TABLEFILTER);
    
    switch( ( phi & (SINLOG_TABLESIZE * 3) ) ) {
        case 0:
            return sinLogTable[index];
        case SINLOG_TABLESIZE:
            return sinLogTable[index ^ SINLOG_TABLEFILTER];
        case SINLOG_TABLESIZE * 2 :
            return sinLogTable[index] | NEGATIVE_BIT;
        default:
            return sinLogTable[index ^ SINLOG_TABLEFILTER] | NEGATIVE_BIT;
    }
}

EngineMkI::EngineMkI() {
    gain_scale = 1;     // MiniDexed: (FmCore::gain_scale)
    
    if (!initDone)
    {
        float bitReso = SINLOG_TABLESIZE;
        for(int32_t i=0;i<SINLOG_TABLESIZE;i++) {
            float x1 = sin(((0.5+i)/bitReso) * M_PI/2.0);
            sinLogTable[i] = round(-1024 * log2(x1));
        }
        
        bitReso = SINEXP_TABLESIZE;
        for(int32_t i=0;i<SINEXP_TABLESIZE;i++) {
            float x1 = (pow(2, float(i)/bitReso)-1) * 4096;
            sinExpTable[i] = round(x1);
        }

        initDone = true;
    }

#ifdef MKIDEBUG
    uint8_t buffer[4096];
    int32_t pos = 0;
    
    TRACE("****************************************");
    for(int32_t i=0;i<SINLOG_TABLESIZE;i++) {
        pos += sprintf(buffer+pos, "%d ", sinLogTable[i]);
        if ( pos > 90 ) {
            TRACE("SINLOGTABLE: %s" ,buffer);
            buffer[0] = 0;
            pos = 0;
        }
    }
    TRACE("SINLOGTABLE: %s", buffer);
    buffer[0] = 0;
    pos = 0;
    TRACE("----------------------------------------");    
    for(int32_t i=0;i<SINEXP_TABLESIZE;i++) {
        pos += sprintf(buffer+pos, "%d ", sinExpTable[i]);
        if ( pos > 90 ) {
            TRACE("SINEXTTABLE: %s" ,buffer);
            buffer[0] = 0;
            pos = 0;
        }
    }
    TRACE("SINEXTTABLE: %s", buffer);
    TRACE("****************************************");
#endif
}

inline int32_t mkiSin(int32_t phase, uint16_t env) {
    uint16_t expVal = sinLog(phase >> (22 - SINLOG_BITDEPTH)) + (env);
    //int16_t expValShow = expVal;
    
    const bool isSigned = expVal & NEGATIVE_BIT;
    expVal &= ~NEGATIVE_BIT;
    
    const uint16_t SINEXP_FILTER = 0x3FF;
    uint16_t result = 4096 + sinExpTable[( expVal & SINEXP_FILTER ) ^ SINEXP_FILTER];
    
    //uint16_t resultB4 = result;
    result >>= ( expVal >> 10 ); // exp
    
#ifdef MKIDEBUG
    if ( ( time(NULL) % 5 ) == 0 ) {
        if ( expValShow < 0 ) {
            expValShow = (expValShow + 0x7FFF) * -1;
        }
        //TRACE(",%d,%d,%d,%d,%d,%d", phase >> (22 - SINLOG_BITDEPTH), env, expValShow, ( expVal & SINEXP_FILTER ) ^ SINEXP_FILTER, resultB4, result);
    }
#endif
    
    if( isSigned )
        return (-result - 1) << 13;
    else
        return result << 13;
}

// MiniDexed: the TX81Z's waves, W2..W8 (W: 1..7), as the chip made them
// (ymfm's construction; notes/waves.md §4.2), from the same log
// sine: the second half of the cycle silent (W3..W8), the phase at twice
// the rate (W5..W8), the absolute value (W7, W8: the sign dropped), and
// squared with the sign kept (W2, W4, W6, W8: the log doubled). W 0 is
// mkiSin.
template <int W> static inline int32_t mkiWave(int32_t phase, uint16_t env) {
    if (W == 0)
        return mkiSin(phase, env);
    const bool Half = W >= 2, Double = W >= 4, Abs = W >= 6, Square = (W & 1) != 0;
    if (Half && (phase & (1 << 23)))
        return 0;
    if (Double)
        phase = (int32_t) ((uint32_t) phase << 1);
    const uint16_t lg = sinLog(phase >> (22 - SINLOG_BITDEPTH));
    const bool isSigned = !Abs && (lg & NEGATIVE_BIT);
    uint32_t expVal = lg & ~NEGATIVE_BIT;
    if (Square)
        expVal <<= 1;
    expVal += env;
    if (expVal > 0x7FFF)        // (silent from 13 octaves down)
        expVal = 0x7FFF;
    const uint32_t SINEXP_FILTER = 0x3FF;
    uint32_t result = 4096 + sinExpTable[( expVal & SINEXP_FILTER ) ^ SINEXP_FILTER];
    result >>= ( expVal >> 10 );
    if( isSigned )
        return (-(int32_t) result - 1) * 8192;
    else
        return (int32_t) result << 13;
}

typedef int32_t (*MkiWaveFn)(int32_t phase, uint16_t env);
static const MkiWaveFn mkiWaves[FmOpKernel::MaxWave + 1] = {
    mkiWave<0>, mkiWave<1>, mkiWave<2>, mkiWave<3>, mkiWave<4>, mkiWave<5>, mkiWave<6>, mkiWave<7>
};

// The wave of id w that this engine plays: 0 (the sine) for any it has not
static inline uint8_t mkiWaveOf(uint8_t w) {
    return w <= FmOpKernel::MaxWave ? w : 0;
}

int32_t EngineMkI::wave(uint8_t w, int32_t phase, uint16_t env) {
    return mkiWaves[mkiWaveOf(w)](phase, env);
}

// As compute (input zeros: compute_pure) and compute_fb, with wave W
// (1..MaxWave: the sine, 0, is compute's own)
template <int W>
static void mki_wave_kernel(int32_t *output, const int32_t *input, int32_t phase0, int32_t freq,
                            int32_t gain1, int32_t gain2, const int32_t *adder) {
    int32_t dgain = (gain2 - gain1 + (_N_ >> 1)) >> LG_N;
    int32_t gain = gain1;
    int32_t phase = phase0;
    for (uint8_t i = 0; i < _N_; i++) {
        gain += dgain;
        output[i] = mkiWave<W>(phase + input[i], gain) + adder[i];
        phase += freq;
    }
}

template <class Last, int W>
static void mki_fb_block(int32_t *output, int32_t phase0, int32_t freq, int32_t gain1, int32_t gain2,
                         int32_t *fb_buf, int32_t fb_shift, const int32_t *adder, int over) {
    int32_t dgain = (gain2 - gain1 + (_N_ >> 1)) >> LG_N;
    int32_t gain = gain1;
    int32_t phase = phase0;
    Last last(fb_buf, over);
    for (uint8_t i = 0; i < _N_; i++) {
        gain += dgain;
        int32_t scaled_fb = last.sum(i) >> (fb_shift + 1);
        int32_t y = mkiWave<W>(phase + scaled_fb, gain);
        last.next(i, y);
        output[i] = y + adder[i];
        phase += freq;
    }
    last.done();
}

// (over: FmLast)
template <int W>
static void mki_wave_kernel_fb(int32_t *output, int32_t phase0, int32_t freq, int32_t gain1, int32_t gain2,
                               int32_t *fb_buf, int32_t fb_shift, const int32_t *adder, int over) {
    if (over == 1)
        mki_fb_block<FmLast, W>(output, phase0, freq, gain1, gain2, fb_buf, fb_shift, adder, over);
    else
        mki_fb_block<FmLastOver, W>(output, phase0, freq, gain1, gain2, fb_buf, fb_shift, adder, over);
}

typedef void (*MkiKernel)(int32_t *, const int32_t *, int32_t, int32_t, int32_t, int32_t, const int32_t *);
typedef void (*MkiKernelFb)(int32_t *, int32_t, int32_t, int32_t, int32_t, int32_t *, int32_t, const int32_t *, int);
static const MkiKernel mkiKernels[FmOpKernel::MaxWave + 1] = {
    0, mki_wave_kernel<1>, mki_wave_kernel<2>, mki_wave_kernel<3>,
    mki_wave_kernel<4>, mki_wave_kernel<5>, mki_wave_kernel<6>, mki_wave_kernel<7>
};
static const MkiKernelFb mkiKernelsFb[FmOpKernel::MaxWave + 1] = {
    mki_wave_kernel_fb<0>, mki_wave_kernel_fb<1>, mki_wave_kernel_fb<2>, mki_wave_kernel_fb<3>,
    mki_wave_kernel_fb<4>, mki_wave_kernel_fb<5>, mki_wave_kernel_fb<6>, mki_wave_kernel_fb<7>
};

void EngineMkI::compute_wave(uint8_t w, int32_t *output, const int32_t *input, int32_t phase0, int32_t freq,
                             int32_t gain1, int32_t gain2, bool add) {
    w = mkiWaveOf(w);
    if (w == 0) {
        if (input)
            compute(output, input, phase0, freq, gain1, gain2, add);
        else
            compute_pure(output, phase0, freq, gain1, gain2, add);
        return;
    }
    mkiKernels[w](output, input ? input : zeros, phase0, freq, gain1, gain2, add ? output : zeros);
}

void EngineMkI::compute_fb_wave(uint8_t w, int32_t *output, int32_t phase0, int32_t freq, int32_t gain1, int32_t gain2,
                                int32_t *fb_buf, int32_t fb_shift, bool add) {
    mkiKernelsFb[mkiWaveOf(w)](output, phase0, freq, gain1, gain2, fb_buf, fb_shift, add ? output : zeros, over);
}

void EngineMkI::compute(int32_t *output, const int32_t *input,
                        int32_t phase0, int32_t freq,
                        int32_t gain1, int32_t gain2, bool add) {
    int32_t dgain = (gain2 - gain1 + (_N_ >> 1)) >> LG_N;
    int32_t gain = gain1;
    int32_t phase = phase0;
    const int32_t *adder = add ? output : zeros;

    for (uint8_t i = 0; i < _N_; i++) {
        gain += dgain;
        int32_t y = mkiSin((phase+input[i]), gain);
        output[i] = y + adder[i];
        phase += freq;
    }
}

void EngineMkI::compute_pure(int32_t *output, int32_t phase0, int32_t freq, int32_t gain1, int32_t gain2, bool add) {
    int32_t dgain = (gain2 - gain1 + (_N_ >> 1)) >> LG_N;
    int32_t gain = gain1;
    int32_t phase = phase0;
    const int32_t *adder = add ? output : zeros;
    
    for (uint8_t i = 0; i < _N_; i++) {
        gain += dgain;
        int32_t y = mkiSin(phase , gain);
        output[i] = y + adder[i];
        phase += freq;
    }
}

void EngineMkI::compute_fb(int32_t *output, int32_t phase0, int32_t freq, int32_t gain1, int32_t gain2, int32_t *fb_buf, int32_t fb_shift, bool add) {
    mkiKernelsFb[0](output, phase0, freq, gain1, gain2, fb_buf, fb_shift, add ? output : zeros, over);
}

// exclusively used for ALGO 6 with feedback
template <class Last>
static void fb2_block(int32_t *output, FmOpParams *parms, int32_t gain01, int32_t gain02, int32_t *fb_buf, int32_t fb_shift, int over) {
    int32_t dgain[2];
    int32_t gain[2];
    int32_t phase[2];
    Last last(fb_buf, over);
    
    phase[0] = parms[0].phase;
    phase[1] = parms[1].phase;

    parms[1].gain_out = (ENV_MAX-(parms[1].level_in >> (28-ENV_BITDEPTH)));

    gain[0] = gain01;
    gain[1] = parms[1].gain_out == 0 ? (ENV_MAX-1) : parms[1].gain_out;

    dgain[0] = (gain02 - gain01 + (_N_ >> 1)) >> LG_N;
    dgain[1] = (parms[1].gain_out - (parms[1].gain_out == 0 ? (ENV_MAX-1) : parms[1].gain_out));
    
    for (uint8_t i = 0; i < _N_; i++) {
        int32_t scaled_fb = last.sum(i) >> (fb_shift + 1);
        
        // op 0
        gain[0] += dgain[0];
        int32_t y = mkiSin(phase[0]+scaled_fb, gain[0]);
        phase[0] += parms[0].freq;
        
        // op 1
        gain[1] += dgain[1];
        y = mkiSin(phase[1]+y, gain[1]);
        phase[1] += parms[1].freq;
        
        last.next(i, y);
        output[i] = y;
    }
    last.done();
}

void EngineMkI::compute_fb2(int32_t *output, FmOpParams *parms, int32_t gain01, int32_t gain02, int32_t *fb_buf, int32_t fb_shift) {
    if (over == 1)
        fb2_block<FmLast>(output, parms, gain01, gain02, fb_buf, fb_shift, over);
    else
        fb2_block<FmLastOver>(output, parms, gain01, gain02, fb_buf, fb_shift, over);
}

// exclusively used for ALGO 4 with feedback
template <class Last>
static void fb3_block(int32_t *output, FmOpParams *parms, int32_t gain01, int32_t gain02, int32_t *fb_buf, int32_t fb_shift, int over) {
    int32_t dgain[3];
    int32_t gain[3];
    int32_t phase[3];
    Last last(fb_buf, over);
    
    phase[0] = parms[0].phase;
    phase[1] = parms[1].phase;
    phase[2] = parms[2].phase;
    
    parms[1].gain_out = (ENV_MAX-(parms[1].level_in >> (28-ENV_BITDEPTH)));
    parms[2].gain_out = (ENV_MAX-(parms[2].level_in >> (28-ENV_BITDEPTH)));
    
    gain[0] = gain01;
    gain[1] = parms[1].gain_out == 0 ? (ENV_MAX-1) : parms[1].gain_out;
    gain[2] = parms[2].gain_out == 0 ? (ENV_MAX-1) : parms[2].gain_out;

    dgain[0] = (gain02 - gain01 + (_N_ >> 1)) >> LG_N;
    dgain[1] = (parms[1].gain_out - (parms[1].gain_out == 0 ? (ENV_MAX-1) : parms[1].gain_out));
    dgain[2] = (parms[2].gain_out - (parms[2].gain_out == 0 ? (ENV_MAX-1) : parms[2].gain_out));
    
    
    for (uint8_t i = 0; i < _N_; i++) {
        int32_t scaled_fb = last.sum(i) >> (fb_shift + 1);
        
        // op 0
        gain[0] += dgain[0];
        int32_t y = mkiSin(phase[0]+scaled_fb, gain[0]);
        phase[0] += parms[0].freq;
        
        // op 1
        gain[1] += dgain[1];
        y = mkiSin(phase[1]+y, gain[1]);
        phase[1] += parms[1].freq;
        
        // op 2
        gain[2] += dgain[2];
        y = mkiSin(phase[2]+y, gain[2]);
        phase[2] += parms[2].freq;
        
        last.next(i, y);
        output[i] = y;
    }
    last.done();
}

void EngineMkI::compute_fb3(int32_t *output, FmOpParams *parms, int32_t gain01, int32_t gain02, int32_t *fb_buf, int32_t fb_shift) {
    if (over == 1)
        fb3_block<FmLast>(output, parms, gain01, gain02, fb_buf, fb_shift, over);
    else
        fb3_block<FmLastOver>(output, parms, gain01, gain02, fb_buf, fb_shift, over);
}

// As compute_fb2 (nOps 2) and compute_fb3 (3), with each operator's wave
template <class Last>
static void fbn_block(int nOps, int32_t *output, FmOpParams *parms, int32_t gain01, int32_t gain02, int32_t *fb_buf, int32_t fb_shift, int over) {
    int32_t dgain[3];
    int32_t gain[3];
    int32_t phase[3];
    MkiWaveFn fn[3];
    Last last(fb_buf, over);

    for (int k = 0; k < nOps; k++) {
        phase[k] = parms[k].phase;
        fn[k] = mkiWaves[mkiWaveOf(parms[k].wave)];
    }
    gain[0] = gain01;
    dgain[0] = (gain02 - gain01 + (_N_ >> 1)) >> LG_N;
    for (int k = 1; k < nOps; k++) {
        parms[k].gain_out = (ENV_MAX-(parms[k].level_in >> (28-ENV_BITDEPTH)));
        gain[k] = parms[k].gain_out == 0 ? (ENV_MAX-1) : parms[k].gain_out;
        dgain[k] = (parms[k].gain_out - (parms[k].gain_out == 0 ? (ENV_MAX-1) : parms[k].gain_out));
    }

    for (uint8_t i = 0; i < _N_; i++) {
        int32_t scaled_fb = last.sum(i) >> (fb_shift + 1);

        gain[0] += dgain[0];
        int32_t y = fn[0](phase[0]+scaled_fb, gain[0]);
        phase[0] += parms[0].freq;

        for (int k = 1; k < nOps; k++) {
            gain[k] += dgain[k];
            y = fn[k](phase[k]+y, gain[k]);
            phase[k] += parms[k].freq;
        }

        last.next(i, y);
        output[i] = y;
    }
    last.done();
}

void EngineMkI::compute_fbn_wave(int nOps, int32_t *output, FmOpParams *parms, int32_t gain01, int32_t gain02, int32_t *fb_buf, int32_t fb_shift) {
    if (over == 1)
        fbn_block<FmLast>(nOps, output, parms, gain01, gain02, fb_buf, fb_shift, over);
    else
        fbn_block<FmLastOver>(nOps, output, parms, gain01, gain02, fb_buf, fb_shift, over);
}

void EngineMkI::render(int32_t *output, FmOpParams *params, int32_t algorithm, int32_t *fb_buf, int32_t feedback_shift) {
    const int32_t kLevelThresh = ENV_MAX-100;
    if (algorithm >= ClassicAlgorithms) {   // MiniDexed: a script's (FmCore::set_extended)
      if (render_ext(output, params, algorithm, fb_buf, feedback_shift))
        return;
      algorithm = 0;        // (none defined there)
    }
    FmAlgorithm alg = algorithms[algorithm];
    // MiniDexed: an operator the extended path played last (its gain kept
    // inverted: FmCore::gain_scale) starts the block at its level now, in
    // this engine's scale (one test for the six, the usual case none)
    if ((params[0].gain_out | params[1].gain_out | params[2].gain_out
         | params[3].gain_out | params[4].gain_out | params[5].gain_out) < 0)
      for (int op = 0; op < 6; op++)
        if (params[op].gain_out < 0)
          params[op].gain_out = ENV_MAX - (params[op].level_in >> (28 - ENV_BITDEPTH));
    bool has_contents[3] = { true, false, false };
    bool fb_on = feedback_shift < 16;

    switch(algorithm) {
        case 3 : case 5 :
            if ( fb_on )
                alg.ops[0] = 0xc4;
    }
    
    for (int32_t op = 0; op < 6; op++) {
        int32_t flags = alg.ops[op];
        bool add = (flags & OUT_BUS_ADD) != 0;
        FmOpParams &param = params[op];
        int32_t inbus = (flags >> 4) & 3;
        int32_t outbus = flags & 3;
        int32_t *outptr = (outbus == 0) ? output : buf_[outbus - 1].get();
        int32_t gain1 = param.gain_out == 0 ? (ENV_MAX-1) : param.gain_out;
        int32_t gain2 = ENV_MAX-(param.level_in >> (28-ENV_BITDEPTH));
        param.gain_out = gain2;
        
        if (gain1 <= kLevelThresh || gain2 <= kLevelThresh) {
            
            if (!has_contents[outbus]) {
                add = false;
            }
            
            if (inbus == 0 || !has_contents[inbus]) {
                // PG: this is my 'dirty' implementation of FB for 2 and 3 operators...
                if ((flags & 0xc0) == 0xc0 && fb_on) {
                    switch ( algorithm ) {
                        // three operator feedback, process exception for ALGO 4
                        case 3 :
                            if (mkiWaveOf(params[0].wave) || mkiWaveOf(params[1].wave) || mkiWaveOf(params[2].wave))
                                compute_fbn_wave(3, outptr, params, gain1, gain2, fb_buf, std::min((feedback_shift+2), (int32_t)16));
                            else
                                compute_fb3(outptr, params, gain1, gain2, fb_buf, std::min((feedback_shift+2), (int32_t)16));
                            params[1].phase += params[1].freq << LG_N; // hack, we already processed op-5 - op-4
                            params[2].phase += params[2].freq << LG_N; // yuk yuk
                            op += 2; // ignore the 2 other operators
                            break;
                        // two operator feedback, process exception for ALGO 6
                        case 5 :
                            if (mkiWaveOf(params[0].wave) || mkiWaveOf(params[1].wave))
                                compute_fbn_wave(2, outptr, params, gain1, gain2, fb_buf, std::min((feedback_shift+2), (int32_t)16));
                            else
                                compute_fb2(outptr, params, gain1, gain2, fb_buf, std::min((feedback_shift+2), (int32_t)16));
                            params[1].phase += params[1].freq << LG_N;  // yuk, hack, we already processed op-5
                            op++; // ignore next operator;
                            break;
                        case 31 :
                            // one operator feedback, process exception for ALGO 32
                            compute_fb_wave(param.wave, outptr, param.phase, param.freq, gain1, gain2, fb_buf, std::min((feedback_shift+2), (int32_t)16), add);
                            break;
                        default:
                            // one operator feedback, normal process
                            compute_fb_wave(param.wave, outptr, param.phase, param.freq, gain1, gain2, fb_buf, feedback_shift, add);
                            break;
                    }
                } else {
                    compute_wave(param.wave, outptr, NULL, param.phase, param.freq, gain1, gain2, add);
                }
            } else {
                compute_wave(param.wave, outptr, buf_[inbus - 1].get(), param.phase, param.freq, gain1, gain2, add);
            }
            
            has_contents[outbus] = true;
        } else if (!add) {
            has_contents[outbus] = false;
        }
        param.phase += param.freq << LG_N;
    }
}

