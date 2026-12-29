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

#ifndef __FM_CORE_H
#define __FM_CORE_H

#include <stdint.h>
#include "aligned_buf.h"
#include "fm_op_kernel.h"
#include "synth.h"
#include "controllers.h"
#include "exp2.h"

class FmOperatorInfo {
  public:
    int32_t in;
    int32_t out;
};

enum FmOperatorFlags {
  OUT_BUS_ONE = 1 << 0,
  OUT_BUS_TWO = 1 << 1,
  OUT_BUS_ADD = 1 << 2,
  IN_BUS_ONE = 1 << 4,
  IN_BUS_TWO = 1 << 5,
  FB_IN = 1 << 6,
  FB_OUT = 1 << 7
};

class FmAlgorithm {
  public:
    int32_t ops[6];
};

class FmCore {
  public:
    FmCore() {};
    virtual ~FmCore() {};
    static void dump();
    static uint8_t get_carrier_operators(uint8_t algorithm);
    enum { ClassicAlgorithms = 32, Algorithms = 128 };
    // MiniDexed: a script's algorithms, 33-128 (n 32..127: set_extended):
    // a program of steps run in order, with up to ExtSignals signals held
    // between them, an operator's output going to the output and any signals
    // at once, and feedback loops through 1-6 operators each (compute_loop).
    // A step: n operators (engine order: 0 is OP6), each modulated by its
    // signal in[k] (1..ExtSignals; 0: none); loop: a feedback loop, the
    // last operator's output back into the first's (then each modulates
    // the next; n > 1 only for a loop); out: where the last's output goes
    // (bit 0 the output, bit s signal s), each added to what it holds but
    // for the signals in fresh, which it starts. A loop's level: its
    // feedback 0-7, or 8: the voice's; trim: shifts it by that many more
    // (quieter: a longer loop feeds back harder). Each loop past the first
    // keeps its last two samples in the note's own (Dx7Note, fb_more:
    // read only by the extended path; the first's is fb_buf, as the
    // DX7's). Every engine plays them with the msfa's operators. NULL: none
    // (as algorithm 1, the engine's own; so are all until set). false if n or
    // the program is not valid (nothing changed then). The DX7's algorithms
    // pay nothing. A block playing while one changes plays the old or the
    // new, whole (a version count: ext_read), and a note keeps the one it
    // took for its block (ExtAhead).
    enum { ExtSignals = 6, ExtVoiceLevel = 8, ExtLoops = 6 };
    struct ExtStep {
      uint8_t n, loop, out, fresh;
      uint8_t level;
      int8_t trim;
      uint8_t ops[6], in[6];
    };
    struct ExtAlgorithm {
      uint8_t steps;
      ExtStep step[6];
    };
    static bool set_extended(int n, const ExtAlgorithm *a);
    // (false: none defined there, nothing played)
    bool render_ext(int32_t *output, FmOpParams *params, int32_t algorithm, int32_t *fb_buf, int32_t fb_shift);
    // MiniDexed: the words from a note's fb_buf to its other loops' state
    // (2 a loop, ExtLoops - 1 loops: Dx7Note sets it)
    static int fb_more_offset;
    // MiniDexed: an extended algorithm's loops done ahead (Dexed::getSamples,
    // FmOpKernel::compute_loop_many), as fb_job: loop_jobs gives a note's
    // jobs this block (operators on the sine, no inputs, sounding) into
    // jobs, their outputs from out on (_N_ each), and the step each is for
    // in *ahead; returns how many. render_ext
    // then takes ext_ahead's outputs for those steps. loop_ahead false:
    // none (the tests: the same samples either way).
    // loop_jobs also decides, for the block, which program the note plays, if
    // any (a copy, ext_read), so that render and fb_job agree with it even if
    // the algorithm changes in between.
    enum { MaxLoopJobs = 24 };
    struct ExtAhead {
      int8_t ext;                       // -1: not decided (render_ext reads the
                                        // program), 0: none defined, 1: prog
      ExtAlgorithm prog;
      const int32_t *out[6];
    };
    int loop_jobs(FmOpParams *params, int32_t algorithm, int32_t *fb_buf, int32_t fb_shift,
                  int32_t *out, FmOpKernel::LoopJob *jobs, ExtAhead *ahead);
    const ExtAhead *ext_ahead = NULL;
    static bool loop_ahead;
    // MiniDexed: slot idx's program (0..95), copied whole: false if it was
    // being written all the while (set_extended: a version count, odd while
    // it writes, so a copy is never half the old and half the new)
    static bool ext_read(int idx, ExtAlgorithm *out, uint32_t *version = NULL);
    // MiniDexed: slot idx's program into *out, from this engine's copy of
    // it (ext_read again only when its version has changed: a TG's engine
    // is rendered on one core at a time)
    void ext_program(int idx, ExtAlgorithm *out);
  private:
    ExtAlgorithm ext_cache_;
    int ext_cache_idx_ = -1;
    uint32_t ext_cache_ver_ = 0;
  public:
    virtual void render(int32_t *output, FmOpParams *params, int32_t algorithm, int32_t *fb_buf, int32_t feedback_gain) = 0;
    // MiniDexed: a note's feedback operator done ahead (Dexed::getSamples,
    // FmOpKernel::compute_fb_many): fb_job gives its job this block into
    // *job, out its output, and returns the operator (-1: none, or not one
    // compute_fb plays); render then takes fb_out for operator fb_op
    virtual int fb_job(FmOpParams *params, int32_t algorithm, int32_t *fb_buf,
                       int32_t feedback_shift, int32_t *out, FmOpKernel::FbJob *job) { return -1; }
    const int32_t *fb_out = NULL;
    int fb_op = -1;
    // MiniDexed: the note being rendered's table for each operator on a
    // table wave this block, and its noise states (Dx7Note::render, fbJob)
    FmOpTables *op_tables = NULL;
    FmNoise *op_noise = NULL;
    // MiniDexed: how many times the audio rate the blocks rendered are at
    // (1, 2, 4 ... 32: Dexed::over; FmLast). Then a block is played in runs
    // of LongestRun samples, each with one frequency and one line for a gain
    // (the quick path's loops are that long: 256 fell out of a Pi 4's
    // instruction cache), here _N_ at a time: run has the gains the
    // operators end these _N_ at, in the msfa's scale, and which of them
    // sound in the run (NoteRuns; NULL: as their levels are)
    enum { LongestRun = 2 * _N_ };
    struct Run { int32_t gain2[6]; uint8_t sounding; };
    int over = 1;
    const Run *run = NULL;
    int32_t gain2(const FmOpParams *params, int op) const {
      return run != NULL ? run->gain2[op] : Exp2::lookup(params[op].level_in - (14 * (1 << 24)));
    }
    // MiniDexed: an operator's gain now, in the msfa's scale; and in the
    // engine's own, the level it came from (as level_in; 0 for the msfa's)
    int32_t gain_now(const FmOpParams &p) const { return ext_gain1(p); }
    int32_t level_now(const FmOpParams &p) const;
    // MiniDexed: operator op's table this block (NULL: not a table wave;
    // the note's tables are read only for one)
    FmOpTables *op_table(int op, uint8_t wave) const {
      return wave >= FmOpKernel::FirstTableWave ? op_tables + op : NULL;
    }
    // MiniDexed: whether an operator is silent, in any engine (gain_out is
    // in the engine's own scale: gain_scale)
    bool op_silent(const FmOpParams &p) const { return ext_gain1(p) <= VOICE_SILENCE_LEVEL; }
    // MiniDexed: a DX7 algorithm (n 0..31)
    static const FmAlgorithm &classic(int n) { return algorithms[n]; }
  protected:
    AlignedBuf<int32_t, _N_>buf_[2];
    const static FmAlgorithm algorithms[32];
    // SHARED: core 0 writes, the rendering cores copy, again if the count (odd meanwhile) has moved; guard: flag ext_ver_
    static ExtAlgorithm ext_[Algorithms - ClassicAlgorithms];  // (set_extended)
    static uint32_t ext_ver_[Algorithms - ClassicAlgorithms];
    static uint8_t ext_heard_[Algorithms - ClassicAlgorithms];  // (the operators heard, a bit each)
    // MiniDexed: the scale the engine's own render keeps FmOpParams::gain_out
    // in: 0 the msfa's (as render_ext), 1 the mki's, 2 the opl's. With 1 or
    // 2, render_ext keeps its own gain there inverted (~gain: negative), and
    // takes the engine's into its scale; the engine's render, finding one of
    // render_ext's, starts the block at the operator's level now. So a voice
    // moving between the two paths does not jump in level
    uint8_t gain_scale = 0;
    friend class Dx7Note;       // (renderPart)
    int32_t ext_gain1(const FmOpParams &p) const;
};

// MiniDexed: the DX7's algorithms the quick way (FM_FAST: 64-bit NEON), in
// the builds that have it (src/cores/dexed/fm_fast.h)
#if defined(__ARM_NEON) && defined(__aarch64__) && defined(__has_include)
#if __has_include("fm_fast.h")
#include "fm_fast.h"
#endif
#endif

#endif
