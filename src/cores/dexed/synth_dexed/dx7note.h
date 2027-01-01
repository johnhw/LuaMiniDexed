/*
   Copyright 2016-2017 Pascal Gauthier.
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

#ifndef SYNTH_DX7NOTE_H_
#define SYNTH_DX7NOTE_H_

// This is the logic to put together a note from the MIDI description
// and run the low-level modules.

// It will continue to evolve a bit, as note-stealing logic, scaling,
// and real-time control of parameters live here.

#include <stdint.h>
#include "env.h"
#include "pitchenv.h"
#include "fm_core.h"

struct VoiceStatus {
  uint32_t amp[6];
  char ampStep[6];
  char pitchStep;
};

// MiniDexed: an operator's extension of the DX7 voice (the bytes below; see
// notes/waves.md). Dexed keeps one per operator, OP1 first.
enum {
  OP_EXT_WAVE,          // 0..127, 0: the sine
  OP_EXT_P1,            // 0..99: a blend's amount, a series' slope, res's centre
  OP_EXT_P2,            // 0..99: a series' count, res's width
  OP_EXT_AMOUNT_VEL,    // 0..7: the amount's velocity sensitivity
  OP_EXT_FREQ_SYSTEM,   // 0: the DX7's bytes, 1: TX81Z ratio, 2: TX81Z fixed
  OP_EXT_TX_COARSE,     // 0..63
  OP_EXT_TX_FINE,       // 0..15
  OP_EXT_TX_RANGE,      // 0..7
  OP_EXT_EG_SHIFT,      // 0..3: off, 48, 24, 12 dB
  // (version 2)
  OP_EXT_KEY_CURVE,     // 0..16: 0 the DX7's level scaling, N key curve N (dx7_key_curve)
  // the voice's own, in OP1's block (OP2-OP6's: 0, unused)
  OP_EXT_RANDOM_PITCH,  // 0..7: a random detune at each note on (TX802)
  OP_EXT_PEG_RANGE,     // 0..3: the pitch EG's span: the DX7's 8 octaves, 2, 1, 1/2
  OP_EXT_PEG_VELOCITY,  // 0..1: the pitch EG's depth by velocity (DX7II)
  OP_EXT_SIZE
};
// MiniDexed: the key curves (fractional level scaling, DX7II): for each,
// an output level offset (-127..127, as ScaleLevel's) for each MIDI note
enum { DX7_KEY_CURVES = 16 };
void dx7_key_curve_set(int n, const int8_t curve[128]);  // n 1..16
typedef uint8_t OpExt[OP_EXT_SIZE];

// MiniDexed: the TX81Z's frequency for an operator extension (its frequency
// system 1, ratio, or 2, fixed), as logfreq, with the DX7's detune (0..14);
// *mode 1 if fixed
int32_t tx81z_freq(int midinote, const uint8_t *ext, int detune, const Controllers *ctrls, int *mode);

// MiniDexed: the frequency an extension's TX81Z system gives (no note, no
// detune): the ratio for system 1, the Hz for 2; 0 for the DX7's own (0)
double tx81z_freq_value(const uint8_t *ext);

// MiniDexed: an envelope level (Env::getsample) with EG shift (1..3: the
// top 48, 24, 12 dB), below the envelope's peak top
static inline int32_t eg_shift_level(int32_t level, int32_t top, int shift) {
  int32_t drop = top - level;
  return drop > 0 ? top - (drop >> shift) : level;
}

// MiniDexed: a block's modulation, the same for every note of a TG
struct BlockMod {
  int32_t lfo_val, lfo_delay;
  int32_t pitch_base;           // the bend and the master tune
  uint32_t amp;                 // the controllers' amplitude modulation
  // (the last note's depths, and what they came to: the same for them all,
  // nearly always)
  int pitch_depth, pitch_sens, amp_depth;
  int32_t pitch_mod;
  uint32_t amp_part[4];
  BlockMod() {}
  BlockMod(int32_t lfo, int32_t delay, const Controllers *ctrls);
};

// MiniDexed: a note's block oversampled (Dexed::over): what prepare set for
// it, as at 1x, for its runs (FmCore::LongestRun) to share out. Each run's
// phase is worked out from the 1x frequency (its own is rounded), and its
// gains are on the line from the last block's to this one's
struct NoteRuns {
  int32_t phase[6], freq[6];            // at the block's start; a 1x sample's
  int32_t gain1[6], gain2[6];           // the msfa's scale
  int32_t level1[6], level2[6];         // (the mki's and opl's: their gains are logs)
  static int32_t phaseAt(int32_t phase, int32_t freq, int sample, int lg_over) {
    return (int32_t) ((uint32_t) phase + (uint32_t) (((int64_t) freq * sample) >> lg_over));
  }
  static int32_t freqAt(int32_t freq, int lg_over) { return (freq + (1 << lg_over >> 1)) >> lg_over; }
  static int32_t between(int32_t a, int32_t b, int run, int lg_runs) {
    return a + (int32_t) (((int64_t) (b - a) * run) >> lg_runs);
  }
};

#ifdef FM_FAST
// MiniDexed: NoteRuns for the quick path: each operator's place in the block
// at the next run, times over
struct FastRuns {
  struct Op {
    int32_t phase, gain, dgain;         // at the block's start; the gain's change over it
    int32_t freq;                       // an oversampled sample's (freqAt)
    int64_t phase_on, phase_step;       // (so far, and a run's: << lg_over)
    int64_t gain_on;
    int32_t gain_now;
  } op[6];
};
#endif

struct NoteFreq;

class Dx7Note {
  public:
    Dx7Note();
    void init(const uint8_t patch[156], int midinote, int velocity, int srcnote, int porta, const Controllers *ctrls);

    // The noise wave's seed (the tests: two notes with the same noise)
    void seedNoise(uint64_t seed) { noise_seed_ = seed; }
    // A block of this note alone (the tests), added to buf
    void compute(int32_t *buf, int32_t lfo_val, int32_t lfo_delay, const Controllers *ctrls);
    // MiniDexed: the operators' parameters this block, for the engine's render of several
    // notes at once (FmCore::render)
    // (refreshExt first, once for a block or two)
    void refreshExt();
    void prepare(BlockMod &mod, const Controllers *ctrls);
    // MiniDexed: the note as the engine renders it (FmCore::render), added to buf
    FmCore::Note toRender(int32_t *buf) {
      return { buf, params_, algorithm_, fb_buf_, fb_shift_, tables_, noise_, NULL };
    }
    // MiniDexed: the same oversampled, 1 << lg_over times: prepareRuns, then
    // for each _N_ samples of the block, in order, partToRender (what the engine
    // renders; run: kept until it has)
    void prepareRuns(BlockMod &mod, const Controllers *ctrls, NoteRuns &runs);
    FmCore::Note partToRender(int32_t *buf, const Controllers *ctrls, const NoteRuns &runs, int part, int lg_over,
                              FmCore::Run &run);
    void endRuns(const Controllers *ctrls, const NoteRuns &runs);       // (and after the last)
    // the feedback's last samples then (FmLastOver): OverState(over) of them
    static int OverState(int over) { return 2 * over * FmCore::ExtLoops; }
    void setOver(int32_t *fb_over, int over) { fb_over_ = fb_over; over_ = over; }
#ifdef FM_FAST
    // MiniDexed: whether the quick path can play it (FastUnit; the msfa
    // engine only: the caller's to know), as refreshExt left it, and its
    // steps this block (a unit's: FastUnit)
    bool quick() const { return algorithm_ < FmCore::ClassicAlgorithms; }
    // Waves: for notes of which some have waves (hasWaves)
    bool hasWaves() const { return waves_ != 0; }
    template <bool Waves>
    void plan(BlockMod &mod, const Controllers *ctrls, FastUnitFor<1, Waves> &unit, FastShapes &shapes, bool mix);
    // the same oversampled: planRuns, then planRun for each run of the
    // block, in order (as prepareRuns and renderPart)
    void planRuns(BlockMod &mod, const Controllers *ctrls, FastRuns &runs, int lg_over);
    template <int Over, bool Waves>
    void planRun(FastUnitFor<Over, Waves> &unit, FastRuns &runs, FastShapes &shapes, bool mix, int lg_over);
#endif
    void keyup();

    // TODO: some way of indicating end-of-note. Maybe should be a return
    // value from the compute method? (Having a count return from keyup
    // is also tempting, but if there's a dynamic parameter change after
    // keyup, that won't work.

    // PG:add the update
    void update(const uint8_t patch[156], int midinote, int velocity, int porta, const Controllers *ctrls);
    void peekVoiceStatus(VoiceStatus &status);
    // MiniDexed: the loudest of the operators in mask (carriers), as each
    // was last computed (Q24 log level): for choosing a voice to reuse
    int32_t loudness(uint8_t mask) const;
    // MiniDexed: added to the pitch modulation (logfreq), 0: none
    void setPitchOffset(int32_t offset) {
      pitch_offset_ = offset;
      pitch_sum_ = offset + random_offset_;  // MiniDexed: and the random pitch
    }
    // MiniDexed: the TG's operator extensions (6, OP1 first) and amount
    // offsets (-99..99, OP1 first), and table slots (FmOpKernel::table;
    // -1: none; OP1 first), kept by Dexed; NULL: none
    void setOpExt(const OpExt *ext, const int8_t *amount_offset, const int8_t *table,
                  const uint32_t *serial = NULL) {
      op_ext_ = ext;
      amount_offset_ = amount_offset;
      op_table_ = table;
      ext_serial_ = serial;
      ext_seen_ = 0;
    }
    // MiniDexed: the TG's operator gains (Dexed::setOpGain: 8 bytes,
    // 8-aligned, 6 used, OP1 first, 0.75 dB steps), read at each block as
    // one word; NULL: none
    void setOpGain(const int8_t *gain) { op_gain_ = gain != NULL ? gain : no_gain_; }
    // MiniDexed: the TG's operator pitches (Dexed::setOpPitch: octaves << 24, op 0 is OP6); NULL: none
    void setOpPitch(const int32_t *pitch) { op_pitch_ = pitch != NULL ? pitch : no_pitch_; }
    // MiniDexed: the TG's operators' tables (Dexed::setOpTables; OP1
    // first): an operator on a table wave with 2 or more morphs
    void setOpTables(const FmTableSeq *seq) { op_seq_ = seq; }
    int32_t getPitchOffset(void) const { return pitch_offset_; }
    void transferState(Dx7Note& src);
    void transferSignal(Dx7Note &src);
    void transferPortamento(Dx7Note &src, int porta);
    void oscSync();
    // MiniDexed: the operators that are silent (as a note's first, or
    // after its release) start at a random phase, the others go on from
    // theirs (a jump in a sounding one would click); rand: the TG's
    // generator (xorshift32, not 0), moved on six steps
    void randomPhase(uint32_t &rand, const Controllers *ctrls);
    // MiniDexed: how much of a note every block reads (from its start)
    static const size_t HotBytes;

  private:
    static const int8_t no_gain_[8];
    static const int32_t no_pitch_[6];
    void applyOpGains(const Controllers *ctrls);
    void preparePitch(BlockMod &mod, const Controllers *ctrls);
    void prepareLevels(BlockMod &mod, const Controllers *ctrls);
    void preparePorta();
    const uint32_t *ampMod(BlockMod &mod, const Controllers *ctrls) const;
#ifdef FM_FAST
    enum { LevelsSet, LevelsEnv, LevelsAmp };   // (planOps: the levels as they are, or set here)
    template <int Levels>
    unsigned planOps(BlockMod &mod, const Controllers *ctrls, FastUnit::Op *ops);
    template <bool Waves, class Unit>
    void planShape(Unit &unit, FastUnitBase::Note &note, unsigned sounding, FastShapes &shapes, bool mix, int32_t *fb_buf);
    unsigned planLevels(BlockMod &mod, const Controllers *ctrls, FastUnit::Op *ops);
#endif
    // (Moved: an operator's pitch is, setOpPitch)
    template <bool Moved> void setFreqs(int32_t pitch_mod, int32_t pitch_base, const Controllers *ctrls);
    Env env_[6];
    FmOpParams params_[6];
    PitchEnv pitchenv_;
    int32_t fb_buf_[2]={0 ,0};
    int32_t fb_shift_;
    uint8_t amp_sens_[6];       // MiniDexed: 0..3 (ampmodsenstab)

    int ampmoddepth_;
    int algorithm_;
    int pitchmoddepth_;
    int pitchmodsens_;

    int porta_rateindex_;
    // MiniDexed: setPitchOffset's and the random pitch's sum (one add a
    // block), and the pitch EG's scale (Q12; 0: as the DX7, not scaled)
    int32_t pitch_sum_;
    int32_t peg_mul_;
    const OpExt *op_ext_;       // MiniDexed: setOpExt's
    const int8_t *op_gain_;
    // MiniDexed: the count of the TG's changes to those (Dexed::setOpExt,
    // never 0), and the one this note's operators' waves and amounts were
    // last set at (0: to set): prepare sets them again only on a change
    const uint32_t *ext_serial_;  // SHARED: the Dexed's count, read before what it guards; guard: flag op_ext_serial
    uint32_t ext_seen_;
    void initAmounts(int velocity);
    int outLevel(const uint8_t patch[156], int op, int midinote, int velocity) const;
    // MiniDexed: operator op's frequency (logfreq) for midinote, and its
    // mode (1: fixed): from the DX7's bytes, or the TX81Z's (the operator
    // extension's frequency system)
    int32_t opFreq(const uint8_t patch[156], int op, const NoteFreq &note, int *mode) const;
    // MiniDexed: EG shift (the operator extension's): the envelope's level
    // kept within the top 96 >> shift dB below its peak (eg_top_), until
    // the key is released (then on to silence from the level it was at)
    void initEgShift(int op, int outlevel);
    uint8_t waves_;     // MiniDexed: the operators not on the sine, a bit each
    bool eg_shift_any_; // MiniDexed: an operator with EG shift
    bool amp_any_;      // MiniDexed: an operator the amplitude modulation moves
    // MiniDexed: what the frequencies were last set for (setFreqs)
    uint16_t freq_switch_;
    int32_t freq_mod_, freq_base_;
    // MiniDexed: the rest is read only now and then (a new pitch, a new
    // stage, EG shift, portamento, a noise wave): kept after what every
    // block reads
    int32_t basepitch_[6];
    uint8_t opMode[6];
    uint8_t eg_shift_[6];
    bool released_;
    int porta_gliss_;
    // MiniDexed: setOpExt's, and each operator's amount (0..99) as the
    // note's velocity sets it (op 0 is OP6, as params_)
    const int8_t *amount_offset_;
    const int32_t *op_pitch_;  // (setOpPitch)
    const int8_t *op_table_;
    uint8_t note_amount_[6];
    // MiniDexed: the next operator's noise seed (FmOpKernel::seed_noise):
    // each note of this voice, and each of its operators, a new one
    uint64_t noise_seed_;      // (seedNoise)
    uint64_t noise_from_;       // (this note's first, and whether noise_ is set from it)
    bool noise_seeded_;
    int32_t eg_top_[6];
    int32_t eg_level_[6];
    EnvCold env_cold_[6];
    PitchEnvCold pitchenv_cold_;
    FmNoise noise_[6];
    int32_t porta_curpitch_[6];
    int32_t note_logfreq_;  // MiniDexed: the note's, in the tuning
    int32_t pitch_offset_;  // MiniDexed: setPitchOffset
    int32_t random_offset_;  // MiniDexed: this note's random pitch (OP_EXT_RANDOM_PITCH)
    // MiniDexed: each operator's tables (FmOpTables), for a table wave, and
    // setOpTables'
    const FmTableSeq *op_seq_;
    FmOpTables tables_[6];
    // MiniDexed: an extended algorithm's loops past the first, their last
    // two samples each (FmCore::fb_more_offset; the first's is fb_buf_):
    // read only by the extended path
    int32_t fb_more_[2 * (FmCore::ExtLoops - 1)] = { 0 };
    int32_t *fb_over_ = NULL;   // MiniDexed: oversampled, those and fb_buf_ (setOver)
    int over_ = 1;
  public:
    static const int FbMoreOffset;
};

#endif
