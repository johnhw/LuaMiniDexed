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

#ifndef __FM_OP_KERNEL_H
#define __FM_OP_KERNEL_H

#include <stddef.h>  // MiniDexed: NULL, and the types below
#include <stdint.h>

// MiniDexed: the noise wave's state, each note's own (FmOpKernel::seed_noise):
// four PCG generators (32 bits each), and its two noises, each between its
// last two values, a and b (t: how far, 0..1; primed: drawn yet)
struct FmNoise {
  uint32_t rng[4];
  float t, a[2], b[2];
  bool primed;
};

// MiniDexed: an operator's tables, as Dexed::setOpTables has them: n of them
// (0: none), their slots (FmOpKernel::build_table's) in order
struct FmTableSeq {
  static const int Most = 8;
  int8_t slots[Most];
  int8_t n;
};

// MiniDexed: a note's operator's tables, for a table wave: a, its table
// (build_table's; NULL: none, the sine); b, a second table (NULL: none):
// with one, the wave morphs from a to b by the operator's amount (0: a, 99:
// b); mix, where the last block's mix ended (Q16 of 1; -1: none yet, this
// block's from its start). Each block moves the mix in a line to the
// amount's, so a changing amount does not step. seq: with 3 tables or more
// (NULL: not): the amount goes through them all, 0 the first, 99 the last, two
// neighbours mixed at a time; mix is then the place among them (Q16: 65536 a
// table).
struct FmOpTables {
  const int32_t *a;
  const int32_t *b;
  int32_t mix;
  int32_t runs;         // oversampled: the block's runs of _N_ left, this one too, that
                        // the line is over (0, 1: this one alone)
  const FmTableSeq *seq;
};

// MiniDexed: a feedback operator's last two samples, as its loop keeps them
// (sum: what it hears for sample i; next: sample i made; done: at the end).
// At 1x, two in registers: buf[0] and [1] between blocks. Oversampled (over,
// a power of 2 up to _N_ / 2), one and two samples of the 1x rate ago: over
// and 2 * over back, so that the feedback sounds as at 1x. buf then has the
// last 2 * over samples, a ring by the sample's number.
struct FmLast {
  int32_t y0, y, *const buf;
  FmLast(int32_t *b, int) : y0(b[0]), y(b[1]), buf(b) {}
  int32_t sum(int) const { return y0 + y; }
  void next(int, int32_t v) { y0 = y; y = v; }
  void done() { buf[0] = y0; buf[1] = y; }
};
struct FmLastOver {
  int32_t *const buf;
  const int over;
  FmLastOver(int32_t *b, int n) : buf(b), over(n) {}
  int32_t sum(int i) const { i &= over - 1; return buf[i] + buf[i + over]; }
  void next(int i, int32_t v) { i &= over - 1; buf[i] = buf[i + over]; buf[i + over] = v; }
  void done() {}
};

struct FmOpParams {
  int32_t level_in;      // value to be computed (from level to gain[0])
  int32_t gain_out;      // computed value (gain[1] to gain[0])
  int32_t freq;
  int32_t phase;
  // (MiniDexed: a table wave's tables this block, and the noise wave's
  // state, are the note's: FmCore::op_tables and op_noise, kept apart as
  // only those waves read them)
  // MiniDexed: the operator's wave (0: the sine) and, for a blend, its
  // amount this block (0..99: the note's, plus the TG's offset)
  uint8_t wave;
  uint8_t amount;
  // MiniDexed: the noise wave's width this block (0..99)
  uint8_t width;
};

class FmOpKernel {
  public:
    // gain1 and gain2 represent linear step: gain for sample i is
    // gain1 + (1 + i) / 64 * (gain2 - gain1)

    // This is the basic FM operator. No feedback.
    static void compute(int32_t *output, const int32_t *input,
                        int32_t phase0, int32_t freq,
                        int32_t gain1, int32_t gain2, bool add);

    // This is a sine generator, no feedback.
    static void compute_pure(int32_t *output, int32_t phase0, int32_t freq,
                             int32_t gain1, int32_t gain2, bool add);

    // One op with feedback, no add.
    // MiniDexed: over, here and below: how many times the audio rate the
    // block is at (FmLast; and a noise's highest rate)
    static void compute_fb(int32_t *output, int32_t phase0, int32_t freq,
                           int32_t gain1, int32_t gain2,
                           int32_t *fb_buf, int32_t fb_gain, bool add, int over = 1);

    // MiniDexed: the operators' waves (notes/waves.md): the
    // TX81Z's W2..W8 (wave 1..7), and the blends even, odd and rich (8..10)
    // at amount 1..99 (0: the sine), and from FirstTableWave on, the
    // harmonic tables (tables: FmOpTables; NULL, or its a NULL: the sine),
    // morphing to its b if it has one, or through its seq; any other a sine. As compute (input NULL: as compute_pure) and compute_fb.
    // WaveNoise: a band of noise around the operator's frequency, mixed
    // with the sine by the amount (0: the sine, 99: the band alone), as
    // wide as width (0..99) says, from noise (NULL: the sine).
    static const uint8_t MaxWave = 7;
    static const uint8_t WaveEven = 8, WaveOdd = 9, WaveRich = 10, WaveNoise = 11;
    static const uint8_t FirstTableWave = 16;
    static void compute_wave(uint8_t wave, uint8_t amount, FmOpTables *tables,
                             int32_t *output, const int32_t *input,
                             int32_t phase0, int32_t freq,
                             int32_t gain1, int32_t gain2, bool add,
                             FmNoise *noise = NULL, uint8_t width = 0, int over = 1);
    static void compute_fb_wave(uint8_t wave, uint8_t amount, FmOpTables *tables,
                                int32_t *output, int32_t phase0,
                                int32_t freq, int32_t gain1, int32_t gain2,
                                int32_t *fb_buf, int32_t fb_shift, bool add,
                                FmNoise *noise = NULL, uint8_t width = 0, int over = 1);
    // MiniDexed: whether compute_fb_wave takes compute_fb (the sine) for
    // these, and compute_fb (not adding) for n notes' operators at once,
    // their samples interleaved: each note's feedback is a chain of
    // dependent steps, so one at a time keeps the core waiting. The same
    // results as compute_fb, one by one. Job k's output must be job 0's
    // plus k * _N_.
    static bool is_sine_fb(uint8_t wave, uint8_t amount, const FmOpTables *tables, const FmNoise *noise);
    struct FbJob {
      int32_t *output;
      int32_t phase, freq, gain1, gain2;
      int32_t *fb_buf;
      int32_t fb_shift;
    };
    static void compute_fb_many(const FbJob *jobs, int n);
    // MiniDexed: a feedback loop through n operators (1..6), a sample at a
    // time (FmCore's extended algorithms): ops[0]'s phase takes the last
    // operator's output as compute_fb takes its own (the average of its
    // last two samples, >> fb_shift + 1; none if fb_shift >= 16) and its
    // input; each next operator the one before's output and its input. Each
    // operator with its own wave, as compute_wave plays it. The last's
    // output goes to output (added to it if add); fb_buf as compute_fb's.
    struct LoopOp {
      uint8_t wave, amount, width;
      FmOpTables *tables;
      FmNoise *noise;
      const int32_t *input;               // NULL: none
      int32_t phase, freq, gain1, gain2;
    };
    static void compute_loop(int n, const LoopOp *ops, int32_t *output, bool add,
                             int32_t *fb_buf, int32_t fb_shift, int over = 1);
    // MiniDexed: compute_loop (not adding) of operators on the sine with no
    // inputs, for several loops at once (FmCore::loop_jobs: the notes of a
    // group, and each note's loops), their samples interleaved four loops
    // at a time, as compute_fb_many: each loop is a chain of dependent
    // steps a sample long. The same results as compute_loop, one by one.
    struct LoopJob {
      int32_t *output;
      int32_t *fb_buf;
      int32_t fb_shift;
      uint8_t n;
      int32_t phase[6], freq[6], gain1[6], gain2[6];
    };
    static void compute_loop_many(const LoopJob *jobs, int count);
    // A note's noise state from seed (any value: a different one for each
    // note and operator gives a different noise)
    static void seed_noise(FmNoise *noise, uint64_t seed);

    // MiniDexed: the harmonic tables, TableSlots of them, each one cycle
    // of TableSize points in the sine table's form (a delta, then the
    // value; Q24). build_table makes slot's from n harmonics (amps[k] and
    // phases[k], in radians, of harmonic k + 1; phases NULL: all 0),
    // scaled to a peak of 1. It is for one core (the main one), and only
    // for a slot no operator uses: an operator takes a table at its next
    // block. false: no such slot, n not 1..MaxHarmonics, or all silent.
    static const int TableSlots = 64, TableSize = 1024, MaxHarmonics = 64;
    static bool build_table(int slot, const float *amps, const float *phases, int n);
    static const int32_t *table(int slot);   // NULL: no such slot
};

#endif
