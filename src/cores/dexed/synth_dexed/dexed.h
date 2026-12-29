/*
   MicroDexed

   MicroDexed is a port of the Dexed sound engine
   (https://github.com/asb2m10/dexed) for the Teensy-3.5/3.6/4.x with audio shield.
   Dexed ist heavily based on https://github.com/google/music-synthesizer-for-android

   (c)2018-2021 H. Wirtz <wirtz@parasitstudio.de>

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

//#define DISABLE_DEXED_COMPRESSOR 1

#ifndef DEXED_H_INCLUDED
#define DEXED_H_INCLUDED

#include <stdint.h>
#include <cstdlib>
#include <arm_math.h>
#if defined(TEENSYDUINO)
#include <Audio.h>
#endif
#include "fm_op_kernel.h"
#include "synth.h"
#include "env.h"
#include "aligned_buf.h"
#include "pitchenv.h"
#include "controllers.h"
#include "dx7note.h"
#include "lfo.h"
#include "tgfilter.h"
#include "overdrive.h"		// MiniDexed: (src/audio/) the TG's overdrive, as the drive on the mix
#include "halfband.h"		// MiniDexed: (there too) the way down from over times the rate, every synth core's
#include "tgcompressor.h"
#include "EngineMsfa.h"
#include "EngineMkI.h"
#include "EngineOpl.h"

#define NUM_VOICE_PARAMETERS 156

struct ProcessorVoice {
  uint8_t midi_note;
  uint8_t key;       // MiniDexed: the key it went down as (before the transpose)
  uint8_t velocity;
  int16_t porta;     // (the glide it went down with: Dx7Note::init's; -1: none)
  bool keydown;
  bool sustained;
  bool sostenuted;
  bool held;
  bool live;
  uint32_t key_pressed_timer;
  Dx7Note *dx7_note;
  float key_gain;  // MiniDexed: the gain its key went down with (keydown), 1: none
  float gain;      // that times the note's own gain (setNoteGain)
  float gain_now;  // the gain the last block ended at (it ramps over a block)
};

enum DexedVoiceOPParameters {
  DEXED_OP_EG_R1,           // 0
  DEXED_OP_EG_R2,           // 1
  DEXED_OP_EG_R3,           // 2
  DEXED_OP_EG_R4,           // 3
  DEXED_OP_EG_L1,           // 4
  DEXED_OP_EG_L2,           // 5
  DEXED_OP_EG_L3,           // 6
  DEXED_OP_EG_L4,           // 7
  DEXED_OP_LEV_SCL_BRK_PT,  // 8
  DEXED_OP_SCL_LEFT_DEPTH,  // 9
  DEXED_OP_SCL_RGHT_DEPTH,  // 10
  DEXED_OP_SCL_LEFT_CURVE,  // 11
  DEXED_OP_SCL_RGHT_CURVE,  // 12
  DEXED_OP_OSC_RATE_SCALE,  // 13
  DEXED_OP_AMP_MOD_SENS,    // 14
  DEXED_OP_KEY_VEL_SENS,    // 15
  DEXED_OP_OUTPUT_LEV,      // 16
  DEXED_OP_OSC_MODE,        // 17
  DEXED_OP_FREQ_COARSE,     // 18
  DEXED_OP_FREQ_FINE,       // 19
  DEXED_OP_OSC_DETUNE       // 20
};

#define DEXED_VOICE_OFFSET 126
enum DexedVoiceParameters {
  DEXED_PITCH_EG_R1,        // 0
  DEXED_PITCH_EG_R2,        // 1
  DEXED_PITCH_EG_R3,        // 2
  DEXED_PITCH_EG_R4,        // 3
  DEXED_PITCH_EG_L1,        // 4
  DEXED_PITCH_EG_L2,        // 5
  DEXED_PITCH_EG_L3,        // 6
  DEXED_PITCH_EG_L4,        // 7
  DEXED_ALGORITHM,          // 8
  DEXED_FEEDBACK,           // 9
  DEXED_OSC_KEY_SYNC,       // 10
  DEXED_LFO_SPEED,          // 11
  DEXED_LFO_DELAY,          // 12
  DEXED_LFO_PITCH_MOD_DEP,  // 13
  DEXED_LFO_AMP_MOD_DEP,    // 14
  DEXED_LFO_SYNC,           // 15
  DEXED_LFO_WAVE,           // 16
  DEXED_LFO_PITCH_MOD_SENS, // 17
  DEXED_TRANSPOSE,          // 18
  DEXED_NAME                // 19
};

enum ADSR {
  ATTACK,
  DECAY,
  SUSTAIN,
  RELEASE
};

enum OPERATORS {
  OP1,
  OP2,
  OP3,
  OP4,
  OP5,
  OP6
};

enum CONTROLLER_ASSIGN {
  NONE,
  PITCH,
  AMP,
  PITCH_AMP,
  EG,
  PITCH_EG,
  AMP_EG,
  PITCH_AMP_EG
};

enum PORTAMENTO_MODE {
  RETAIN,
  FOLLOW
};

enum ON_OFF {
  OFF,
  ON
};

enum VELOCITY_SCALES {
  MIDI_VELOCITY_SCALING_OFF,
  MIDI_VELOCITY_SCALING_DX7,
  MIDI_VELOCITY_SCALING_DX7II
};

enum ENGINES {
  MSFA,
  MKI,
  OPL
};

// GLOBALS

//==============================================================================

class Dexed
{
  public:
    // MiniDexed: over: the notes, the overdrive and the filter at that many
    // times rate (1, 2, 4 ... MaxOver), and down to it again (getSamplesOver)
    enum { MaxOver = 32 };
    Dexed(uint8_t maxnotes, uint32_t rate, int over = 1);
    int getOver(void) const { return over; }
    ~Dexed();

    // Global methods
    void activate(void);
    void deactivate(void);
    bool getMonoMode(void);
    void setMonoMode(bool mode);
    // MiniDexed: the phase each note's oscillators start at. PhaseRandom
    // (the default): random (Dx7Note::randomPhase), unless the voice's
    // oscillator key sync is on (zero). PhaseSync: zero, as with key sync,
    // whatever the voice has: TGs that play a note together stay in phase.
    // seedPhase: the generator's seed (TGs given different ones differ)
    enum { PhaseRandom, PhaseSync };
    void setPhaseMode(uint8_t mode) { phaseMode = mode; }
    uint8_t getPhaseMode(void) { return phaseMode; }
    void seedPhase(uint32_t seed) { phaseRand = seed ? seed : 1; }
    void setNoteRefreshMode(bool mode);
    uint8_t getMaxNotes(void);
    void doRefreshVoice(void);
    void clearSound(void);      // MiniDexed: the filters, drive and compressor from silence
    void setOPAll(uint8_t ops);
    bool decodeVoice(uint8_t* data, uint8_t* encoded_data);
    bool encodeVoice(uint8_t* encoded_data);
    bool getVoiceData(uint8_t* data_copy);
    void setVoiceDataElement(uint8_t address, uint8_t value);
    uint8_t getVoiceDataElement(uint8_t address);
    void loadInitVoice(void);
    void loadVoiceParameters(uint8_t* data);
    uint8_t getNumNotesPlaying(void);
    uint32_t getXRun(void);
    uint16_t getRenderTimeMax(void);
    void resetRenderTimeMax(void);
    void ControllersRefresh(void);
    void setVelocityScale(uint8_t offset, uint8_t max);
    void getVelocityScale(uint8_t* offset, uint8_t* max);
    void setVelocityScale(uint8_t setup);
    void setMaxNotes(uint8_t n);
    void setEngineType(uint8_t engine);
    uint8_t getEngineType(void);
    FmCore* getEngineAddress(void);
#ifndef TEENSYDUINO
    void setCompressor(bool comp);
    bool getCompressor(void);
    void setCompressorPreGain_dB(float pre_gain);
    void setCompressorAttack_sec(float attack_sec);
    void setCompressorRelease_sec(float release_sec);
    void setCompressorThresh_dBFS(float thresh_dBFS);
    void setCompressionRatio(float comp_ratio);
    float getCompressorPreGain_dB(void);
    float getCompressorAttack_sec(void);
    float getCompressorRelease_sec(void);
    float getCompressorThresh_dBFS(void);
    float getCompressionRatio(void);
#endif
    int16_t checkSystemExclusive(const uint8_t* sysex, const uint16_t len);

    // Sound methods
    void keyup(uint8_t pitch);
    void keydown(uint8_t pitch, uint8_t velo, float gain = 1.0f);
    // MiniDexed: the voices playing a key (its key down, or still sounding)
    // get their own gain (1: as played) or pitch offset (logfreq: 1 << 24
    // an octave; 0: none), until they take a new note
    void setNoteGain(uint8_t pitch, float gain);
    void setNotePitch(uint8_t pitch, int32_t offset);
    // MiniDexed: a response table for a controller (0 wheel, 1 foot, 2
    // breath, 3 aftertouch): 128 entries, kept by the caller; NULL: none.
    // Takes effect at the next ControllersRefresh.
    void setControllerCurve(uint8_t source, const uint8_t *curve);
    // MiniDexed: an operator's extension of the voice (op 0..5 is OP1..OP6;
    // OP_EXT_SIZE bytes, dx7note.h), each byte held to its largest value
    // (getOpExtMax). Notes playing take it at their next block, but for
    // the amount velocity sets (at a note-on or a voice edit).
    void setOpExt(uint8_t op, const uint8_t *ext);
    void getOpExt(uint8_t op, uint8_t *ext);
    static uint8_t getOpExtMax(uint8_t field);
    // every operator's extension and amount offset to 0, and its table to
    // none (a DX7 voice)
    void resetOpExt(void);
    // MiniDexed: the table (FmOpKernel::build_table's slot; -1: none) an
    // operator plays, if its wave is a table wave (op 0..5 is OP1..OP6)
    void setOpTable(uint8_t op, int slot);
    int8_t getOpTable(uint8_t op) { return op < 6 ? op_table[op] : -1; }
    // MiniDexed: an operator's tables, n of them (at most FmTableSeq::Most;
    // up to the first slot there is not): with 2 or more, a table wave
    // morphs from the first through them to the last by its amount
    // (FmOpTables). setOpTable: one alone
    void setOpTables(uint8_t op, const int8_t *slots, int n);
    const FmTableSeq *getOpTables(uint8_t op) { return op < 6 ? &op_seq[op] : NULL; }
    // whether an operator has this slot among its tables
    bool playsTable(int slot);
    // MiniDexed: added to every note's amount of an operator (op 0..5 is
    // OP1..OP6; -99..99), at each block
    void setOpAmountOffset(uint8_t op, int offset);
    int8_t getOpAmountOffset(uint8_t op) { return op < 6 ? op_amount_offset[op] : 0; }
    // MiniDexed: added to every note's level of an operator (op 0..5 is
    // OP1..OP6; -99..99, steps of 0.75 dB), at each block
    void setOpGain(uint8_t op, int gain);
    int8_t getOpGain(uint8_t op) { return op < 6 ? op_gain[op] : 0; }
    void setSustain(bool sustain);
    bool getSustain(void);
    void setSostenuto(bool sostenuto);
    bool getSostenuto(void);
    void setHold(bool hold);
    bool getHold(void);
    void panic(void);
    void notesOff(void);
    void resetControllers(void);
    void setMasterTune(int8_t mastertune);
    int8_t getMasterTune(void);
    // MiniDexed: a tuning (see Controllers::tuning); the table must stay
    // valid while it is set. New notes use it.
    void setTuning(const int32_t *pLogFreq) { controllers.tuning = pLogFreq; }
    void setPortamento(uint8_t portamento_mode, uint8_t portamento_glissando, uint8_t portamento_time);
    void setPortamentoMode(uint8_t portamento_mode);
    uint8_t getPortamentoMode(void);
    void setPortamentoSwitch(bool on);
    bool getPortamentoSwitch(void);
    void setPortamentoGlissando(uint8_t portamento_glissando);
    uint8_t getPortamentoGlissando(void);
    void setPortamentoTime(uint8_t portamento_time);
    uint8_t getPortamentoTime(void);
    void setPBController(uint8_t pb_range, uint8_t pb_step);
    void setMWController(uint8_t mw_range, uint8_t mw_assign, uint8_t mw_mode);
    void setFCController(uint8_t fc_range, uint8_t fc_assign, uint8_t fc_mode);
    void setBCController(uint8_t bc_range, uint8_t bc_assign, uint8_t bc_mode);
    void setATController(uint8_t at_range, uint8_t at_assign, uint8_t at_mode);
    void setModWheel(uint8_t value);
    uint8_t getModWheel(void);
    void setBreathController(uint8_t value);
    uint8_t getBreathController(void);
    void setFootController(uint8_t value);
    uint8_t getFootController(void);
    void setAftertouch(uint8_t value);
    uint8_t getAftertouch(void);
    void setPitchbend(uint8_t value1, uint8_t value2);
    void setPitchbend(int16_t value);
    void setPitchbend(uint16_t value);
    int16_t getPitchbend(void);
    void setPitchbendRange(uint8_t range);
    uint8_t getPitchbendRange(void);
    void setPitchbendStep(uint8_t step);
    uint8_t getPitchbendStep(void);
    void setModWheelRange(uint8_t range);
    uint8_t getModWheelRange(void);
    void setModWheelTarget(uint8_t target);
    uint8_t getModWheelTarget(void);
    void setFootControllerRange(uint8_t range);
    uint8_t getFootControllerRange(void);
    void setFootControllerTarget(uint8_t target);
    uint8_t getFootControllerTarget(void);
    void setBreathControllerRange(uint8_t range);
    uint8_t getBreathControllerRange(void);
    void setBreathControllerTarget(uint8_t target);
    uint8_t getBreathControllerTarget(void);
    void setAftertouchRange(uint8_t range);
    uint8_t getAftertouchRange(void);
    void setAftertouchTarget(uint8_t target);
    uint8_t getAftertouchTarget(void);
    void setFilterCutoff(float cutoff);
    float getFilterCutoff(void);
    void setFilterResonance(float resonance);
    float getFilterResonance(void);
    // MiniDexed: the filter's mode (PluginFx::Mode), drive (0-1), the
    // SVF's output and the ladder's poles (PluginFxNL)
    void setFilterMode(uint8_t mode) {
      __atomic_store_n(&fx_nl.Want, mode > 2 ? 0 : mode, __ATOMIC_RELAXED);
    }
    void setFilterDrive(float drive) { fx_nl.Drive = drive; }
    void setFilterOutput(uint8_t output) { fx_nl.Output = output > 3 ? 0 : output; }
    void setFilterPoles(uint8_t poles) { fx_nl.Poles = poles < 1 ? 1 : poles > 4 ? 4 : poles; }
    // MiniDexed: the overdrive before the volume and the filter, 0-60 dB (0:
    // off, the sound untouched); taken at the start of a chunk
    void setOverdrive(float dB) { fx_drive.Want = dB; }
    void setGain(float gain);
    float getGain(void);

    // Voice configuration methods
    void setOPRateAll(uint8_t rate);
    void setOPLevelAll(uint8_t level);
    void setOPRateAllCarrier(uint8_t step, uint8_t rate);
    void setOPLevelAllCarrier(uint8_t step, uint8_t level);
    void setOPRateAllModulator(uint8_t step, uint8_t rate);
    void setOPLevelAllModulator(uint8_t step, uint8_t level);
    void setOPRate(uint8_t op, uint8_t step, uint8_t rate);
    uint8_t getOPRate(uint8_t op, uint8_t step);
    void setOPLevel(uint8_t op, uint8_t step, uint8_t level);
    uint8_t getOPLevel(uint8_t op, uint8_t step);
    void setOPKeyboardLevelScalingBreakPoint(uint8_t op, uint8_t level);
    uint8_t getOPKeyboardLevelScalingBreakPoint(uint8_t op);
    void setOPKeyboardLevelScalingDepthLeft(uint8_t op, uint8_t depth);
    uint8_t getOPKeyboardLevelScalingDepthLeft(uint8_t op);
    void setOPKeyboardLevelScalingDepthRight(uint8_t op, uint8_t depth);
    uint8_t getOPKeyboardLevelScalingDepthRight(uint8_t op);
    void setOPKeyboardLevelScalingCurveLeft(uint8_t op, uint8_t curve);
    uint8_t getOPKeyboardLevelScalingCurveLeft(uint8_t op);
    void setOPKeyboardLevelScalingCurveRight(uint8_t op, uint8_t curve);
    uint8_t getOPKeyboardLevelScalingCurveRight(uint8_t op);
    void setOPKeyboardRateScale(uint8_t op, uint8_t scale);
    uint8_t getOPKeyboardRateScale(uint8_t op);
    void setOPAmpModulationSensity(uint8_t op, uint8_t sensitivity);
    uint8_t getOPAmpModulationSensity(uint8_t op);
    void setOPKeyboardVelocitySensity(uint8_t op, uint8_t sensitivity);
    uint8_t getOPKeyboardVelocitySensity(uint8_t op);
    void setOPOutputLevel(uint8_t op, uint8_t level);
    uint8_t getOPOutputLevel(uint8_t op);
    void setOPMode(uint8_t op, uint8_t mode);
    uint8_t getOPMode(uint8_t op);
    void setOPFrequencyCoarse(uint8_t op, uint8_t frq_coarse);
    uint8_t getOPFrequencyCoarse(uint8_t op);
    void setOPFrequencyFine(uint8_t op, uint8_t frq_fine);
    uint8_t getOPFrequencyFine(uint8_t op);
    void setOPDetune(uint8_t op, uint8_t detune);
    uint8_t getOPDetune(uint8_t op);
    void setPitchRate(uint8_t step, uint8_t rate);
    uint8_t getPitchRate(uint8_t step);
    void setPitchLevel(uint8_t step, uint8_t level);
    uint8_t getPitchLevel(uint8_t step);
    void setAlgorithm(uint8_t algorithm);
    uint8_t getAlgorithm(void);
    void setFeedback(uint8_t feedback);
    uint8_t getFeedback(void);
    void setOscillatorSync(bool sync);
    bool getOscillatorSync(void);
    void setLFOSpeed(uint8_t speed);
    uint8_t getLFOSpeed(void);
    void setLFODelay(uint8_t delay);
    uint8_t getLFODelay(void);
    void setLFOPitchModulationDepth(uint8_t depth);
    uint8_t getLFOPitchModulationDepth(void);
    void setLFOAmpModulationDepth(uint8_t delay);
    uint8_t getLFOAmpModulationDepth(void);
    void setLFOSync(bool sync);
    bool getLFOSync(void);
    void setLFOWaveform(uint8_t waveform);
    uint8_t getLFOWaveform(void);
    void setLFOPitchModulationSensitivity(uint8_t sensitivity);
    uint8_t getLFOPitchModulationSensitivity(void);
    void setTranspose(uint8_t transpose);
    uint8_t getTranspose(void);
    void setName(char name[11]);
    void getName(char buffer[11]);

    ProcessorVoice* voices;
    // MiniDexed: where the notes are (Dexed::Dexed), and each one's size
    uint8_t *notes_mem = NULL;
    static const size_t NoteStride = (sizeof(Dx7Note) + 63) & ~(size_t) 63;
    // MiniDexed: a group's extended loops done ahead (getSamples,
    // FmCore::loop_jobs), apart: the DX7's notes never touch it
    struct LoopWork {
      AlignedBuf<int32_t, _N_ * FmCore::MaxLoopJobs> out;
      FmOpKernel::LoopJob jobs[FmCore::MaxLoopJobs];
      FmCore::ExtAhead ahead[4];
    };
    LoopWork *loop_work = NULL;

  protected:
    uint8_t init_voice[NUM_VOICE_PARAMETERS] = {
      99, 99, 99, 99, 99, 99, 99, 00, 33, 00, 00, 00, 00, 00, 00, 00, 00, 00, 01, 00, 00, // OP6 eg_rate_1-4, level_1-4, kbd_lev_scl_brk_pt, kbd_lev_scl_lft_depth, kbd_lev_scl_rht_depth, kbd_lev_scl_lft_curve, kbd_lev_scl_rht_curve, kbd_rate_scaling, amp_mod_sensitivity, key_vel_sensitivity, operator_output_level, osc_mode, osc_freq_coarse, osc_freq_fine, osc_detune
      99, 99, 99, 99, 99, 99, 99, 00, 33, 00, 00, 00, 00, 00, 00, 00, 00, 00, 01, 00, 00, // OP5
      99, 99, 99, 99, 99, 99, 99, 00, 33, 00, 00, 00, 00, 00, 00, 00, 00, 00, 01, 00, 00, // OP4
      99, 99, 99, 99, 99, 99, 99, 00, 33, 00, 00, 00, 00, 00, 00, 00, 00, 00, 01, 00, 00, // OP4
      99, 99, 99, 99, 99, 99, 99, 00, 33, 00, 00, 00, 00, 00, 00, 00, 00, 00, 01, 00, 00, // OP4
      99, 99, 99, 99, 99, 99, 99, 00, 33, 00, 00, 00, 00, 00, 00, 00, 99, 00, 01, 00, 00, // OP4
      99, 99, 99, 99, 50, 50, 50, 50,                                                     // 4 * pitch EG rates, 4 * pitch EG level
      01, 00, 01,                                                                         // algorithm, feedback, osc sync
      35, 00, 00, 00, 01, 00,                                                             // lfo speed, lfo delay, lfo pitch_mod_depth, lfo_amp_mod_depth, lfo_sync, lfo_waveform
      03, 48,                                                                             // pitch_mod_sensitivity, transpose
      73, 78, 73, 84, 32, 86, 79, 73, 67, 69                                              // 10 * char for name ("INIT VOICE")
    };
    FRAC_NUM samplerate;
    // SHARED: core 0 writes the voice, a curve (core 1) an amount or gain, the rendering core plays it; guard: lock m_SpinLock + flag op_ext_serial; the lock is CToneGenerator's
    uint8_t data[NUM_VOICE_PARAMETERS];
    OpExt op_ext[6];                // MiniDexed: setOpExt, OP1 first
    int8_t op_amount_offset[6];     // MiniDexed: setOpAmountOffset
    int8_t op_gain[8] __attribute__((aligned(8)));  // MiniDexed: setOpGain (6; 2 kept 0: one word)
    int8_t op_table[6];             // MiniDexed: setOpTable
    // MiniDexed: counts the changes to the three above (never 0: the notes
    // set their operators' waves and amounts again on a change)
    uint32_t op_ext_serial = 1;
    // MiniDexed: after the change is written (another core's notes read the
    // count first, acquire, then what it guards: a note that sees the new
    // count sees the change, and it is set once for it: Dx7Note::refreshExt)
    void opExtChanged(void) {
      uint32_t s = op_ext_serial + 1;
      __atomic_store_n(&op_ext_serial, s == 0 ? 1 : s, __ATOMIC_RELEASE);
    }
    // MiniDexed: whether notes play the quick way where they can (FastUnit);
    // false: as every other note (the tests: the same samples either way)
    bool use_quick = true;
#ifdef FM_FAST
    void playQuick(const uint8_t *notes, int count, BlockMod *mod, int nb, const bool *by_note,
                   int32_t *sum, float *out);
    FastShapes shapes;
    static void addNote(ProcessorVoice &voice, const int32_t *in, float *out);
    template <int Over>
    void playQuickOver(const uint8_t *notes, int count, BlockMod &mod, bool by_note, int32_t *sum, float *out);
#endif
    uint8_t max_notes;
    uint8_t used_notes;
    PluginFx fx;
    Controllers controllers;
    int32_t lastKeyDown;
    uint32_t xrun;
    uint16_t render_time_max;
    int16_t currentNote;
    uint32_t keyOrder;  // MiniDexed: counts key presses, for key_pressed_timer
    uint8_t chooseVoice(void);
    void pedalUp(ProcessorVoice &v);   // MiniDexed: these two
    void endNote(ProcessorVoice &v);
    void resetNoteControls(uint8_t v, float gain);
    bool sustain;
    bool sostenuto;
    bool hold;
    bool monoMode;
    uint8_t phaseMode;  // MiniDexed: setPhaseMode
    uint32_t phaseRand; // MiniDexed: seedPhase
    bool noteRefreshMode;
    // SHARED: core 0 sets it after the voice's bytes, the rendering core clears it before it reads them; guard: flag refreshVoice
    bool refreshVoice;

    uint8_t engineType;
    VoiceStatus voiceStatus;
    Lfo lfo;
    EngineMsfa* engineMsfa;
    EngineMkI* engineMkI;
    EngineOpl* engineOpl;
    void getSamples(float* buffer, uint16_t n_samples);
    void getSamples(int16_t* buffer, uint16_t n_samples);
    void compress(float* wav_in, float* wav_out, uint16_t n, float threshold, float slope, uint16_t sr,  float tla, float twnd, float tatt, float trel);
    bool use_compressor;
    bool defer_compressor = false;   // MiniDexed: getSamples leaves the compressor to its caller
    uint8_t velocity_offset;
    uint8_t velocity_max;
    float velocity_diff;
#ifndef TEENSYDUINO
    Compressor* compressor;
#endif
    PluginFxNL fx_nl;   // MiniDexed: last, so that nothing above moves
    FmTableSeq op_seq[6];  // MiniDexed: setOpTables (after the rest, likewise)
    COverdrive fx_drive;        // MiniDexed: the overdrive (likewise), on the notes' sum, before fx
    // MiniDexed: oversampled (over > 1): a block's notes are prepared as at
    // 1x and played in over runs of _N_ samples
    void refreshNotes(void);
    void effects(float *buffer, uint16_t n_samples);
    void getSamplesOver(float *buffer, uint16_t n_samples);
    void notesOver(float *out);
    void addRun(ProcessorVoice &voice, const int32_t *in, int at, int n, int32_t *sum, float *out);
    int over, lg_over;
    int32_t *fb_over = NULL;    // (the notes' feedback: Dx7Note::setOver)
    CDownsample fx_down;
    // MiniDexed: notes ended all at once (panic, notesOff) without a click:
    // from where their sum was (last_out) to 0 over a block
    void endCut(void) { cut_from += last_out; last_out = 0; }
    void smoothCut(float *buffer, int n_samples, int block);
    // (the compressor's gain goes with the notes, once that is through it:
    // startCompressor, before a chunk, after resetCompressor)
    void resetCompressor(void) { reset_compressor = true; }
    void startCompressor(void);
    float last_out = 0, cut_from = 0;
    bool reset_compressor = false;
};

#endif
