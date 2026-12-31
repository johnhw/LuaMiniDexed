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
#include <arm_math.h>
#include <limits.h>
#include <string.h>
#include <cstdlib>
#include <stdint.h>
#include <unistd.h>
#include <new>
#include "dexed.h"
#include "synth.h"
#include "fm_core.h"
#include "exp2.h"
#include "sin.h"
#include "freqlut.h"
#include "controllers.h"
#include "tgfilter.h"
#include "porta.h"
#include "tgcompressor.h"


Dexed::Dexed(uint8_t maxnotes, uint32_t rate, int n_over)
 : voices{nullptr},
   samplerate{float32_t(rate)},
   max_notes{maxnotes},
   engineMsfa{nullptr}, engineMkI{nullptr}, engineOpl{nullptr}
#if !defined(TEENSYDUINO)
   , compressor{nullptr}
#endif // !defined(TEENSYDUINO)
   {
  Exp2::init();
  Tanh::init();
  Sin::init();

  Freqlut::init(samplerate);
  Lfo::init(samplerate);
  PitchEnv::init(samplerate);
  Env::init_sr(samplerate);
  Porta::init_sr(samplerate);
  for (over = 1, lg_over = 0; over < n_over && over < MaxOver; over *= 2)
    lg_over++;
  fx.init(samplerate * over);
  fx_nl.init(samplerate * over);
  fx_drive.init(samplerate * over);

  currentNote = 0;
  resetControllers();
  controllers.masterTune = 0;
  controllers.tuning = NULL;
  keyOrder = 0;
  phaseMode = PhaseRandom;
  phaseRand = 1;
  controllers.opSwitch = 0x3f; // enable all operators
  lastKeyDown = -1;
  memset(data, 0, sizeof data); // MiniDexed: (no voice yet: loadInitVoice)
  lfo.reset(data + 137);
  sustain = false;
  sostenuto = false;
  hold = false;
  voices = NULL;

  resetOpExt(); // MiniDexed: every operator as the DX7 has it

  max_notes=maxnotes;
  if (max_notes > 0)
  {
    voices = new ProcessorVoice[max_notes]; // sizeof(ProcessorVoice) = 20
    // MiniDexed: the notes together, each on whole cache lines (every
    // block reads each live note's state, from memory with many TGs)
    notes_mem = new uint8_t[NoteStride * max_notes + 63];
    if (over > 1)
    {
      fb_over = new int32_t[max_notes * Dx7Note::OverState(over)];
      memset(fb_over, 0, max_notes * Dx7Note::OverState(over) * sizeof(int32_t));
    }
    uint8_t *at = (uint8_t *) (((uintptr_t) notes_mem + 63) & ~(uintptr_t) 63);
    for (uint8_t i = 0; i < max_notes; i++)
    {
      voices[i].dx7_note = new (at + NoteStride * i) Dx7Note;
      voices[i].dx7_note->setOpExt(op_ext, op_amount_offset, op_table, &op_ext_serial);
      voices[i].dx7_note->setOpGain(op_gain);
      voices[i].dx7_note->setOpTables(op_seq);
      if (over > 1)
        voices[i].dx7_note->setOver(fb_over + i * Dx7Note::OverState(over), over);
      voices[i].midi_note = voices[i].key = voices[i].velocity = 0;
      voices[i].porta = -1;
      voices[i].keydown = false;
      voices[i].sustained = false;
      voices[i].sostenuted = false;
      voices[i].held = false;
      voices[i].live = false;
      voices[i].key_pressed_timer = 0;
      voices[i].key_gain = voices[i].gain = 1.0f;
      voices[i].gain_now = 1.0f;
    }
  }
  else
    voices = NULL;

  used_notes=max_notes;
  monoMode = false;  // MiniDexed: (setMonoMode read it unset: mono at random)
  setMonoMode(false);
  loadInitVoice();

  xrun = 0;
  render_time_max = 0;

  setVelocityScale(MIDI_VELOCITY_SCALING_OFF);
  setNoteRefreshMode(false);

  engineMsfa = new EngineMsfa;
  engineMkI = new EngineMkI;
  engineOpl = new EngineOpl;
  engineMsfa->over = engineMkI->over = engineOpl->over = over;
  setEngineType(MKI);
#ifndef TEENSYDUINO
  compressor = new Compressor(samplerate);
#endif
  use_compressor = false;
}

Dexed::~Dexed()
{
  currentNote = -1;

  for (uint8_t note = 0; note < max_notes; note++)
    voices[note].dx7_note->~Dx7Note();
  delete[] notes_mem;
  delete[] fb_over;
  delete[] voices;
  delete engineMsfa;
  delete engineMkI;
  delete engineOpl;
#if !defined(TEENSYDUINO)
  delete compressor;
#endif // !defined(TEENSYDUINO)
}

void Dexed::setEngineType(uint8_t engine)
{
  panic();
  // MiniDexed: every voice's gains cleared, the silent ones too (panic's
  // are the live ones): a gain_out in one engine's scale (the mki's, the
  // opl's, the extended path's negative level: FmCore::gain_scale) is not
  // another's
  for (uint8_t i = 0; i < max_notes; i++)
    if (voices[i].dx7_note != NULL)
      voices[i].dx7_note->oscSync();

  switch(engine)
  {
    case MSFA:
      controllers.core = (FmCore*)engineMsfa;
      engineType=MSFA;
      break;
    case MKI:
      controllers.core = (FmCore*)engineMkI;
      engineType=MKI;
      break;
    case OPL:
      controllers.core = (FmCore*)engineOpl;
      engineType=OPL;
      break;
    default:
      controllers.core = (FmCore*)engineMsfa;
      engineType=MSFA;
      break;
  }

  controllers.refresh();
}

uint8_t Dexed::getEngineType(void)
{
  return(engineType);
}

FmCore* Dexed::getEngineAddress(void)
{
  return(controllers.core);
}

void Dexed::setMaxNotes(uint8_t new_max_notes)
{
  panic();
  used_notes = constrain(new_max_notes, 0, max_notes);
}

void Dexed::activate(void)
{
  panic();
  controllers.refresh();
}

void Dexed::deactivate(void)
{
  panic();
}

// MiniDexed: the others four at a time: their parameters, then they are
// rendered together (FmCore::render), then each note's mix, as playQuick; summed: the
// blocks with any in sum. (Not in line: its buffers on getSamples' stack are in the quick path's way)
__attribute__ ((noinline))
void Dexed::playSlow(const uint8_t *notes, int count, BlockMod *mod, int nb, const bool *by_note,
                     int32_t *sum, bool *summed, float *out)
{
  for (int at = 0; at < count; )
  {
    static const int Group = FmCore::Together;
    const uint8_t *group = notes + at;
    const int n = count - at < Group ? count - at : Group;
    at += n;

    for (int b = 0; b < nb; b++)
    {
      float *to = out + b * _N_;
      int32_t *s = sum + b * _N_;
      AlignedBuf<int32_t, _N_ * Group> audiobuf;
      FmCore::Note play[Group];
      memset(audiobuf.get(), 0, n * _N_ * sizeof(int32_t));
      for (int k = 0; k < n; k++)
      {
        // the state of the note a group on, on its way to the L2 cache
        // while these play (one note's at a time: a group's at once
        // fills the queue of misses and some are dropped). Measured on
        // the Pi 4 at 64 TGs: into L1, or two groups on, is slower.
        if (b == 0 && at + k < count)
        {
          const char *q = (const char *) voices[notes[at + k]].dx7_note;
          for (size_t o = 0; o < Dx7Note::HotBytes; o += 64)
            __builtin_prefetch(q + o, 0, 2);
        }
        voices[group[k]].dx7_note->prepare(mod[b], &controllers);
        play[k] = voices[group[k]].dx7_note->toRender(audiobuf.get() + k * _N_);
      }
      controllers.core->render(play, n);

      for (int k = 0; k < n; k++)
      {
        uint8_t note = group[k];
        const int32_t *a = play[k].output;
        float g0 = voices[note].gain_now, g1 = voices[note].gain;
        if (g0 == 1.0f && g1 == 1.0f && by_note[b])
        {
          for (uint8_t j = 0; j < _N_; ++j)
            to[j] += signed_saturate_rshift(a[j] >> 4, 24, 9) / 32768.0;
        }
        else if (g0 == 1.0f && g1 == 1.0f)
        {
          // (>> 13: as signed_saturate_rshift(x >> 4, 24, 9), which has nothing to limit in 32 bits)
          for (uint8_t j = 0; j < _N_; ++j)
            s[j] += a[j] >> 13;
          summed[b] = true;
        }
        else
        {
          // MiniDexed: the note's gain, from where the last block ended
          float step = (g1 - g0) / _N_;
          for (uint8_t j = 0; j < _N_; ++j)
          {
            g0 += step;
            to[j] += signed_saturate_rshift(a[j] >> 4, 24, 9) / 32768.0 * g0;
          }
          voices[note].gain_now = g1;
        }
      }
    }
  }
}

#ifdef FM_FAST
// MiniDexed: count notes (in order) for nb blocks the quick way (FastUnit),
// four at a time, each four's blocks one after the other: added to sum (Q15
// and as many blocks), or with a note at a gain of its own (by_note), one
// by one to out. Each unit's feedback chains are done while the one before
// it plays its sines. Waves: some of the notes have waves
template <bool Waves>
void Dexed::playQuick(const uint8_t *notes, int count, BlockMod *mod, int nb, const bool *by_note,
                      int32_t *sum, float *out)
{
  AlignedBuf<int32_t, _N_ * 3> bus;
  typedef FastUnitFor<1, Waves> Unit;
  Unit units[2], *now = NULL, *next = &units[0];
  int now_b = 0;
  const uint8_t *now_notes = NULL;
  for (int at = 0, b = 0; ; )
  {
    const int n = count - at < FastUnit::Notes ? count - at : FastUnit::Notes;
    const bool more = n > 0;
    if (more)
    {
      next->clear();
      shapes.unit++;
      for (int k = 0; k < n; k++)
      {
        // the state of the note a group on, on its way to the L2 cache
        // while these play (one note's at a time: a group's at once
        // fills the queue of misses and some are dropped). Measured on
        // the Pi 4 at 64 TGs: into L1, or two groups on, is slower.
        if (b == 0 && at + FastUnit::Notes + k < count)
        {
          const char *q = (const char *) voices[notes[at + FastUnit::Notes + k]].dx7_note;
          for (size_t o = 0; o < Dx7Note::HotBytes; o += 64)
            __builtin_prefetch(q + o, 0, 2);
        }
        voices[notes[at + k]].dx7_note->plan<Waves>(mod[b], &controllers, *next, shapes, !by_note[b]);
      }
      next->start();
      if constexpr (Waves)
        next->playLoops();
    }
    if (now != NULL)
    {
      Unit *ahead = more ? next : NULL;
      if (!by_note[now_b])
      {
        if constexpr (Waves)
          for (int k = 0; k < now->notes; k++)
            now->playWaved(k, sum + now_b * _N_, ahead, bus.get());
        else
          now->play(0, now->notes, sum + now_b * _N_, ahead, bus.get());
      }
      else
        for (int k = 0; k < now->notes; k++)
        {
          if constexpr (Waves)
            now->playWaved(k, NULL, ahead, bus.get());
          else
            now->play(k, k + 1, NULL, ahead, bus.get());
          addNote(voices[now_notes[k]], now->heard(k, bus.get()), out + now_b * _N_);
        }
    }
    if (!more)
      return;
    next->finish();
    now = next;
    next = &units[now == &units[0]];
    now_b = b;
    now_notes = notes + at;
    if (++b == nb)
    {
      b = 0;
      at += n;
    }
  }
}

// MiniDexed: the same oversampled, one block: each four notes planned once
// for it, then played in Runs runs
template <int Over, bool Waves>
void Dexed::playQuickOver(const uint8_t *notes, int count, BlockMod &mod, bool by_note,
                          int32_t *sum, float *out)
{
  typedef FastUnitFor<Over, Waves> Unit;
  AlignedBuf<int32_t, Unit::Run * 3> bus;
  Unit units[2], *now = NULL, *next = &units[0];
  FastRuns runs[FastUnit::Notes];
  const uint8_t *now_notes = NULL;
  int now_run = 0;
  for (int at = 0, run = 0; ; )
  {
    const int n = count - at < FastUnit::Notes ? count - at : FastUnit::Notes;
    const bool more = n > 0;
    if (more)
    {
      next->clear();
      if constexpr (Waves)
        next->run = run;
      shapes.unit++;
      for (int k = 0; k < n; k++)
      {
        if (run == 0)
        {
          if (at + FastUnit::Notes + k < count)  // (as playQuick)
          {
            const char *q = (const char *) voices[notes[at + FastUnit::Notes + k]].dx7_note;
            for (size_t o = 0; o < Dx7Note::HotBytes; o += 64)
              __builtin_prefetch(q + o, 0, 2);
          }
          voices[notes[at + k]].dx7_note->planRuns(mod, &controllers, runs[k], lg_over);
        }
        voices[notes[at + k]].dx7_note->planRun<Over, Waves>(*next, runs[k], shapes, !by_note, lg_over);
      }
      next->start();
      if constexpr (Waves)
        next->playLoops();
    }
    if (now != NULL)
    {
      Unit *ahead = more ? next : NULL;
      if (!by_note)
      {
        if constexpr (Waves)
          for (int k = 0; k < now->notes; k++)
            now->playWaved(k, sum + now_run * Unit::Run, ahead, bus.get());
        else
          now->play(0, now->notes, sum + now_run * Unit::Run, ahead, bus.get());
      }
      else
        for (int k = 0; k < now->notes; k++)
        {
          if constexpr (Waves)
            now->playWaved(k, NULL, ahead, bus.get());
          else
            now->play(k, k + 1, NULL, ahead, bus.get());
          ProcessorVoice &voice = voices[now_notes[k]];
          addRun(voice, now->heard(k, bus.get()), now_run * Unit::Run, Unit::Run, sum, out);
        }
    }
    if (!more)
      return;
    next->finish();
    now = next;
    next = &units[now == &units[0]];
    now_run = run;
    now_notes = notes + at;
    if (++run == Unit::Runs)
    {
      run = 0;
      at += n;
    }
  }
}

// MiniDexed: a note's block (NULL: silent) added to out at its gain, from
// where the last block ended (>> 13: as signed_saturate_rshift(x >> 4, 24,
// 9), which has nothing to limit in 32 bits)
void Dexed::addNote(ProcessorVoice &voice, const int32_t *in, float *out)
{
  float g0 = voice.gain_now, g1 = voice.gain;
  float step = (g1 - g0) / _N_;
  voice.gain_now = g1;
  if (in == NULL)
    return;
  if (g0 == 1.0f && g1 == 1.0f)
    for (int j = 0; j < _N_; ++j)
      out[j] += (in[j] >> 13) / 32768.0;
  else
    for (int j = 0; j < _N_; ++j)
    {
      g0 += step;
      out[j] += (in[j] >> 13) / 32768.0 * g0;
    }
}
#endif

// MiniDexed: after endCut, down to 0 from where the notes ended, over the
// first block of the buffer
inline void Dexed::smoothCut(float *buffer, int n_samples, int block)
{
  if (cut_from != 0)
  {
    for (int j = 0; j < block; j++)
      buffer[j] += cut_from * (block - 1 - j) / block;
    cut_from = 0;
  }
  last_out = buffer[n_samples - 1];
}

// MiniDexed: the compressor as after a silence, but not under a note struck
// since (its gain would jump: that one has the gain come back as it does)
void Dexed::startCompressor(void)
{
  if (!reset_compressor || cut_from != 0)
    return;
  reset_compressor = false;
  for (uint8_t i = 0; i < used_notes; i++)
    if (voices[i].live)
      return;
#if !defined(TEENSYDUINO)
  compressor->resetStates();
#endif
}

// MiniDexed: what a TG's notes go through, together: the overdrive, the
// volume and the filter
inline void Dexed::effects(float *buffer, uint16_t n_samples)
{
  if (fx_drive.active())        // MiniDexed: the overdrive
    fx_drive.process(buffer, n_samples);

  // MiniDexed: the filter mode set (setFilterMode, from another core), taken
  // once a block: the block plays one mode throughout. A new mode starts
  // from silence (PluginFxNL::start), and so does the classic, back to it
  uint8_t mode = __atomic_load_n(&fx_nl.Want, __ATOMIC_RELAXED);
  if (mode != fx.Mode)
  {
    if (mode == 0)
      fx.clearFilter();
    fx_nl.reset();
    fx.Mode = mode;
  }
  fx.process(buffer, n_samples); // Needed for fx.Gain()!!!
  if (fx.Mode != 0)     // MiniDexed: a nonlinear mode (PluginFxNL)
    fx_nl.process(fx, buffer, n_samples);
}

// MiniDexed: what a TG's notes go through (the compressor too), from
// silence: a sound that is no number would stay in it for good. For the
// core that renders, its chunk done
void Dexed::clearSound(void)
{
  last_out = cut_from = 0;
  fx_drive.stop();
  fx.clearAll();
  fx_nl.reset();
  fx_down.Clear();
#if !defined(TEENSYDUINO)
  compressor->resetStates();
#endif
}

// MiniDexed: a voice's edit (doRefreshVoice), taken by the notes playing.
// The flag first: an edit that comes meanwhile (another core's) sets it again
void Dexed::refreshNotes(void)
{
  __atomic_exchange_n(&refreshVoice, false, __ATOMIC_SEQ_CST);
  for (uint8_t i = 0; i < used_notes; i++)
  {
    if ( voices[i].live )
      voices[i].dx7_note->update(data, voices[i].midi_note, voices[i].velocity, voices[i].porta, &controllers);
  }
  lfo.reset(data + 137);
}

void Dexed::getSamples(float* buffer, uint16_t n_samples)
{
  if (refreshVoice)
    refreshNotes();
  if (over > 1)         // MiniDexed: (oversampled)
  {
    getSamplesOver(buffer, n_samples);
    return;
  }

  arm_fill_f32(0.0, buffer, n_samples);

  // MiniDexed: the blocks of a chunk two at a time, each note's two blocks
  // one after the other (its state then read from memory once, not once a
  // block: with many TGs it does not stay in the cache from one block to
  // the next). Every note's block is computed from that note's state, the
  // LFO's and the controllers' alone, and each block's sum is added up in
  // the same order as before: the same output, bit for bit.
  static const int MaxBlocks = 2;
  for (uint16_t i = 0; i < n_samples; i += MaxBlocks * _N_)
  {
    const int nb = (n_samples - i) >= MaxBlocks * _N_ ? MaxBlocks : 1;
    // MiniDexed: the notes at full gain summed as integers, each limited as
    // below, then scaled once: the same sum (every note's samples are whole
    // multiples of 1 / 32768, which a float adds exactly up to 512)
    AlignedBuf<int32_t, _N_ * MaxBlocks> sum;
    bool summed[MaxBlocks] = { false };

    for (int j = 0; j < _N_ * MaxBlocks; ++j)
      sum.get()[j] = 0;

    BlockMod mod[MaxBlocks];
    for (int b = 0; b < nb; b++)
    {
      int32_t value = lfo.getsample();
      mod[b] = BlockMod(value, lfo.getdelay(), &controllers);
    }

    // MiniDexed: with a note at a gain of its own, every note is added to
    // the buffer in turn, as before (the integer sum would round apart);
    // after a block, every note's gain_now is its gain
    bool by_note[MaxBlocks] = { false };
    // MiniDexed: the live notes, those the quick path plays (FastUnit)
    // first: all of them nearly always. With a note at a gain of its own
    // and one the quick path cannot play, none (they are added in order)
    int slow = 0;
    uint8_t slow_notes[256];
#ifdef FM_FAST
    int quick = 0;
    bool waves = false;         // (of these: some have waves)
    uint8_t quick_notes[256];
#endif
    for (uint8_t note = 0; note < used_notes; note++)
      if (voices[note].live)
      {
        voices[note].dx7_note->refreshExt();
#ifdef FM_FAST
        if (engineType == MSFA && use_quick && voices[note].dx7_note->quick())
        {
          quick_notes[quick++] = note;
          waves = waves || voices[note].dx7_note->hasWaves();
        }
        else
#endif
          slow_notes[slow++] = note;
        if (voices[note].gain_now != 1.0f || voices[note].gain != 1.0f)
          by_note[0] = true;
        if (voices[note].gain != 1.0f)
          by_note[1] = true;
      }

#ifdef FM_FAST
    if (quick > 0 && slow > 0 && (by_note[0] || by_note[1]))
    {
      quick = slow = 0;
      for (uint8_t note = 0; note < used_notes; note++)
        if (voices[note].live)
          slow_notes[slow++] = note;
    }
    if (quick > 0)
    {
      if (waves)
        playQuick<true>(quick_notes, quick, mod, nb, by_note, sum.get(), buffer + i);
      else
        playQuick<false>(quick_notes, quick, mod, nb, by_note, sum.get(), buffer + i);
      for (int b = 0; b < nb; b++)
        summed[b] = !by_note[b];
    }
#endif

    if (slow > 0)
      playSlow(slow_notes, slow, mod, nb, by_note, sum.get(), summed, buffer + i);
    for (int b = 0; b < nb; b++)
    {
      if (summed[b])
      {
        for (uint8_t j = 0; j < _N_; ++j)
          buffer[i + b * _N_ + j] += sum.get()[b * _N_ + j] * (1.0f / 32768.0f);
      }
    }
  }

  smoothCut(buffer, n_samples, _N_);
  effects(buffer, n_samples);

#ifndef TEENSYDUINO
  if (use_compressor == true && !defer_compressor)
    compressor->doCompression(buffer, n_samples);
#endif
}

// MiniDexed: oversampled: each block of _N_ made at over times the rate, the
// overdrive and the filter too, then down to it
void Dexed::getSamplesOver(float *buffer, uint16_t n_samples)
{
  float __attribute__ ((aligned(16))) work[_N_ * MaxOver];
  for (uint16_t i = 0; i < n_samples; i += _N_)
  {
    notesOver(work);
    smoothCut(work, _N_ * over, _N_ * over);
    effects(work, _N_ * over);
    fx_down.Process(work, buffer + i, _N_, over);
  }
#ifndef TEENSYDUINO
  if (use_compressor == true && !defer_compressor)
    compressor->doCompression(buffer, n_samples);
#endif
}

// A note's run, n samples from at on (NULL: silent), into the block's: at full gain into sum, in
// 1 / 32768, else to out at its gain, which moves over all the block's runs
void Dexed::addRun(ProcessorVoice &voice, const int32_t *in, int at, int n, int32_t *sum, float *out)
{
  const float gain0 = voice.gain_now, gain1 = voice.gain;
  if (in == NULL)
    ;
  else if (gain0 == 1.0f && gain1 == 1.0f)
    for (int j = 0; j < n; j++)
      sum[at + j] += in[j] >> 13;
  else
  {
    const float step = (gain1 - gain0) / (_N_ * over);
    for (int j = 0; j < n; j++)
      out[at + j] += (in[j] >> 13) * (1.0f / 32768.0f) * (gain0 + step * (at + j + 1));
  }
  if (at + n == _N_ * over)
    voice.gain_now = gain1;
}

// A block's notes. What moves once a block at 1x (the pitch, the envelopes,
// the LFO) does here too; the gains are lines between, over all its runs.
void Dexed::notesOver(float *out)
{
  int32_t __attribute__ ((aligned(16))) sum[_N_ * MaxOver];     // (as getSamples': the
                                                // notes at full gain, in 1 / 32768)
  const int size = _N_ * over;
  memset(sum, 0, size * sizeof *sum);
  memset(out, 0, size * sizeof *out);
  const int32_t lfo_val = lfo.getsample();
  BlockMod mod(lfo_val, lfo.getdelay(), &controllers);

  // the live notes, those the quick path plays first (as getSamples; with a
  // note at a gain of its own and one the quick path cannot play, none)
  int slow = 0;
  uint8_t slow_notes[256];
  bool by_note = false;
#ifdef FM_FAST
  int quick = 0;
  bool waves = false;
  uint8_t quick_notes[256];
#endif
  for (uint8_t note = 0; note < used_notes; note++)
    if (voices[note].live)
    {
      voices[note].dx7_note->refreshExt();
#ifdef FM_FAST
      if (engineType == MSFA && use_quick && voices[note].dx7_note->quick())
      {
        quick_notes[quick++] = note;
        waves = waves || voices[note].dx7_note->hasWaves();
      }
      else
#endif
        slow_notes[slow++] = note;
      if (voices[note].gain_now != 1.0f || voices[note].gain != 1.0f)
        by_note = true;
    }
#ifdef FM_FAST
  if (quick > 0 && slow > 0 && by_note)
  {
    quick = slow = 0;
    for (uint8_t note = 0; note < used_notes; note++)
      if (voices[note].live)
        slow_notes[slow++] = note;
  }
  if (quick > 0)
    switch (over)
    {
#define RUNS(n) \
        if (waves) \
          playQuickOver<n, true>(quick_notes, quick, mod, by_note, sum, out); \
        else \
          playQuickOver<n, false>(quick_notes, quick, mod, by_note, sum, out); \
        break;
      case 2: RUNS(2)
      case 4: RUNS(4)
      case 8: RUNS(8)
      case 16: RUNS(16)
      default: RUNS(32)
#undef RUNS
    }
#endif

  for (int at = 0; at < slow; at += FmCore::Together)
  {
    const int n = slow - at < FmCore::Together ? slow - at : (int) FmCore::Together;
    NoteRuns runs[FmCore::Together];
    for (int k = 0; k < n; k++)
      voices[slow_notes[at + k]].dx7_note->prepareRuns(mod, &controllers, runs[k]);
    for (int part = 0; part < over; part++)
    {
      AlignedBuf<int32_t, _N_ * FmCore::Together> buf;
      FmCore::Note notes[FmCore::Together];
      FmCore::Run run[FmCore::Together];
      memset(buf.get(), 0, n * _N_ * sizeof(int32_t));
      for (int k = 0; k < n; k++)
        notes[k] = voices[slow_notes[at + k]].dx7_note->partToRender(buf.get() + k * _N_, &controllers, runs[k],
                                                                     part, lg_over, run[k]);
      controllers.core->render(notes, n);
      for (int k = 0; k < n; k++)
        addRun(voices[slow_notes[at + k]], notes[k].output, part * _N_, _N_, sum, out);
    }
    for (int k = 0; k < n; k++)
      voices[slow_notes[at + k]].dx7_note->endRuns(&controllers, runs[k]);
  }
  for (int j = 0; j < size; j++)
    out[j] += sum[j] * (1.0f / 32768.0f);
}

void Dexed::getSamples(int16_t* buffer, uint16_t n_samples)
{
  float tmp[n_samples];

  getSamples(tmp, n_samples);
  arm_float_to_q15(tmp, (q15_t*)buffer, n_samples);
}

// MiniDexed: a voice's own gain and pitch offset (setNoteGain, setNotePitch)
void Dexed::resetNoteControls(uint8_t v, float gain)
{
  voices[v].key_gain = voices[v].gain = voices[v].gain_now = gain;
  voices[v].dx7_note->setPitchOffset(0);
}

void Dexed::setControllerCurve(uint8_t source, const uint8_t *curve)
{
  switch (source)
  {
    case 0: controllers.wheel.curve = curve; break;
    case 1: controllers.foot.curve = curve; break;
    case 2: controllers.breath.curve = curve; break;
    case 3: controllers.at.curve = curve; break;
  }
}

uint8_t Dexed::getOpExtMax(uint8_t field)
{
  static const uint8_t Max[OP_EXT_SIZE] = { 127, 99, 99, 7, 2, 63, 15, 7, 3,
                                            DX7_KEY_CURVES, 7, 3, 1 };
  return field < OP_EXT_SIZE ? Max[field] : 0;
}

void Dexed::setOpExt(uint8_t op, const uint8_t *ext)
{
  if (op >= 6)
    return;
  for (uint8_t i = 0; i < OP_EXT_SIZE; i++)
  {
    uint8_t max = getOpExtMax(i);
    op_ext[op][i] = ext[i] < max ? ext[i] : max;
  }
  opExtChanged();
}

void Dexed::getOpExt(uint8_t op, uint8_t *ext)
{
  if (op < 6)
    memcpy(ext, op_ext[op], OP_EXT_SIZE);
}

void Dexed::resetOpExt(void)
{
  memset(op_ext, 0, sizeof(op_ext));
  memset(op_amount_offset, 0, sizeof(op_amount_offset));
  memset(op_gain, 0, sizeof(op_gain));
  memset(op_table, -1, sizeof(op_table));
  memset(op_seq, 0, sizeof(op_seq));
  opExtChanged();
}

void Dexed::setOpTable(uint8_t op, int slot)
{
  const int8_t one = slot >= 0 && slot < FmOpKernel::TableSlots ? slot : -1;
  setOpTables(op, &one, 1);
}

void Dexed::setOpTables(uint8_t op, const int8_t *slots, int n)
{
  if (op < 6) {
    FmTableSeq &seq = op_seq[op];
    seq.n = 0;
    while (seq.n < n && seq.n < FmTableSeq::Most && slots[seq.n] >= 0 && slots[seq.n] < FmOpKernel::TableSlots) {
      seq.slots[seq.n] = slots[seq.n];
      seq.n++;
    }
    op_table[op] = seq.n > 0 ? seq.slots[0] : -1;
  }
  opExtChanged();
}

bool Dexed::playsTable(int slot)
{
  for (int op = 0; op < 6; op++)
    for (int i = 0; i < op_seq[op].n; i++)
      if (op_seq[op].slots[i] == slot)
        return true;
  return false;
}

void Dexed::setOpGain(uint8_t op, int gain)
{
  if (op < 6)
    op_gain[op] = gain < -99 ? -99 : (gain > 99 ? 99 : gain);
}

void Dexed::setOpAmountOffset(uint8_t op, int offset)
{
  if (op < 6)
    op_amount_offset[op] = offset < -99 ? -99 : (offset > 99 ? 99 : offset);
  opExtChanged();
}

void Dexed::setNoteGain(uint8_t pitch, float gain)
{
  for (uint8_t i = 0; i < used_notes; i++)
    if (voices[i].live && voices[i].key == pitch)
      voices[i].gain = voices[i].key_gain * gain;
}

void Dexed::setNotePitch(uint8_t pitch, int32_t offset)
{
  for (uint8_t i = 0; i < used_notes; i++)
    if (voices[i].live && voices[i].key == pitch)
      voices[i].dx7_note->setPitchOffset(offset);
}

// MiniDexed: the voice a new note takes, in polyphonic mode. Of the voices
// whose key is up (and not held by sostenuto): one that has never played,
// then one released (not sustained or held), then any, and of those the
// quietest; in a tie, the first from currentNote on (round robin). When
// every key is down, currentNote, and keydown steals the oldest.
uint8_t Dexed::chooseVoice(void)
{
  uint8_t carriers = FmCore::get_carrier_operators(data[134]);
  uint8_t best = currentNote;
  int64_t bestScore = INT64_MAX;

  uint8_t next = used_notes ? currentNote % used_notes : 0;
  for (uint8_t k = 0; k < used_notes; k++)
  {
    const uint8_t n = next;
    next = n + 1 < used_notes ? n + 1 : 0;
    ProcessorVoice &v = voices[n];
    if (v.keydown || v.sostenuted)
      continue;
    int64_t score;
    if (!v.live)
      score = INT64_MIN;
    else
      score = int64_t(v.dx7_note->loudness(carriers))
              + ((v.sustained || v.held) ? (int64_t(1) << 40) : 0);
    if (score < bestScore)
    {
      bestScore = score;
      best = n;
      if (score == INT64_MIN)
        break;
    }
  }
  return best;
}

// MiniDexed: gain: the note's, which setNoteGain's multiplies (a soft layer's)
void Dexed::keydown(uint8_t pitch, uint8_t velo, float gain) {
  if ( velo == 0 ) {
    keyup(pitch);
    return;
  }

  velo=uint8_t((float(velo)/127.0)*velocity_diff+0.5)+velocity_offset;

  // MiniDexed: a key the voice's transpose takes below note 0 plays
  // nothing (the note wrapped round to 232..255: a thump, or a tuning's
  // high note)
  if (pitch + data[144] < TRANSPOSE_FIX)
    return;

  // MiniDexed: the key, as keyup, setNoteGain and setNotePitch find the
  // note by (the transpose may change while it is down)
  uint8_t key = pitch;
  pitch += data[144] - TRANSPOSE_FIX;

  int32_t previousKeyDown = lastKeyDown;
  lastKeyDown = pitch;

  // MiniDexed: fingered (in mono): a glide only from a key still held
  int32_t porta = -1;
  if ( controllers.portamento_enable_cc && previousKeyDown >= 0 )
  {
    bool legato = false;
    for (uint8_t i = 0; i < used_notes; i++)
      if (voices[i].keydown) { legato = true; break; }
    if (!monoMode || controllers.portamento_full_time || legato)
      porta = controllers.portamento_cc;
  }

  uint8_t note = currentNote;
  uint8_t keydown_counter = 0;

  if (!monoMode && noteRefreshMode)
  {
    for (uint8_t i = 0; i < used_notes; i++)
    {
      if (voices[i].midi_note == pitch && voices[i].keydown == false && voices[i].live &&
         (voices[i].sustained == true || voices[i].held == true))
      {
        // retrigger or refresh note?
        voices[i].dx7_note->keyup();
        voices[i].midi_note = pitch;
        voices[i].key = key;
        voices[i].velocity = velo;
        voices[i].porta = porta;
        voices[i].keydown = true;
        voices[i].sustained = sustain;
        voices[i].held = hold;
        voices[i].live = true;
        voices[i].dx7_note->init(data, pitch, velo, pitch, porta, &controllers);
        voices[i].key_pressed_timer = ++keyOrder;
        resetNoteControls(i, gain);
        return;
      }
    }
  }

  if (!monoMode)
    note = chooseVoice();

  for (uint8_t i = 0; i <= used_notes; i++)
  {
    if (i == used_notes)
    {
      uint32_t min_timer = 0xffffffff;

      if (monoMode)
      {
        // MiniDexed: more keys down than voices. The oldest key held
        // under the note sounding gives its voice up (it will not sound
        // again when the keys above it go up); with none (one voice),
        // the note sounding does, played again. Never a voice held by
        // sostenuto that is not sounding (one SetVoices fades out may
        // never have played); with only those, no note.
        int steal = -1;
        for (uint8_t n = 0; n < used_notes; n++)
        {
          if (voices[n].sostenuted && !voices[n].live)
            continue;
          if (   steal < 0 || voices[n].live < voices[steal].live
              || (   voices[n].live == voices[steal].live
                  && voices[n].key_pressed_timer < voices[steal].key_pressed_timer))
            steal = n;
        }
        if (steal < 0)
          return;
        note = steal;
      }
      else
      {
        // no free sound slot found, so use the oldest note slot
        for (uint8_t n = 0; n < used_notes; n++)
        {
          if (voices[n].key_pressed_timer < min_timer)
          {
            min_timer = voices[n].key_pressed_timer;
            note = n;
          }
        }
      }
      voices[note].keydown = false;
      voices[note].sustained = false;
      voices[note].sostenuted = false;
      voices[note].held = false;
      voices[note].live = false;
      voices[note].key_pressed_timer = 0;
      keydown_counter--;
    }

    if (!voices[note].keydown && !voices[note].sostenuted)
    {
      if ( hold )
      {
        bool held_key_down = false;
        for (uint8_t i = 0; i < getMaxNotes(); i++)
        {
          if ( voices[i].keydown && voices[i].held )
          {
            held_key_down = true;
            break;
          }
        }
        if ( !held_key_down )
        {
          for (uint8_t i = 0; i < getMaxNotes(); i++)
          {
            if (voices[i].held)
            {
              voices[i].held = false;
              // MiniDexed: (unless another pedal has it: pedalUp)
              if (!voices[i].sustained && !voices[i].sostenuted)
                voices[i].dx7_note->keyup();
            }
          }
        }
      }
      currentNote = (note + 1) % used_notes;
      //if (keydown_counter == 0) // Original comment: TODO: should only do this if # keys down was 0
        lfo.keydown();
      voices[note].midi_note = pitch;
      voices[note].key = key;
      voices[note].velocity = velo;
      voices[note].porta = porta;
      voices[note].sustained = sustain;
      voices[note].sostenuted = false;
      voices[note].held = hold;
      voices[note].keydown = true;
      int32_t srcnote = (previousKeyDown >= 0) ? previousKeyDown : pitch;
      // MiniDexed: the oscillators' phase (setPhaseMode); the random one
      // is drawn before init, while the operators' levels are the last note's
      bool sync = data[136] || phaseMode == PhaseSync;
      if (!sync)
        voices[note].dx7_note->randomPhase(phaseRand, &controllers);
      voices[note].dx7_note->init(data, pitch, velo, srcnote, porta, &controllers);
      if (sync)
        voices[note].dx7_note->oscSync();
      voices[note].key_pressed_timer = ++keyOrder;
      resetNoteControls(note, gain);
      keydown_counter++;
      break;
    }
    else
    {
      keydown_counter++;
    }
    note = note + 1 < used_notes ? note + 1 : 0;
  }

  if ( monoMode ) {
    for (uint8_t i = 0; i < used_notes; i++) {
      if ( voices[i].live ) {
        // MiniDexed: a glide starts from the pitch heard, not from the last
        // key's (a glide it cuts short, or a key that did not sound)
        if (porta >= 0 && (!voices[i].keydown || voices[i].midi_note < pitch))
          voices[note].dx7_note->transferPortamento(*voices[i].dx7_note, porta);
        // all keys are up, only transfer signal
        if ( ! voices[i].keydown ) {
          voices[i].live = false;
          voices[note].dx7_note->transferSignal(*voices[i].dx7_note);
          voices[note].gain_now = voices[i].gain_now;
          break;
        }
        if ( voices[i].midi_note < pitch ) {
          voices[i].live = false;
          voices[note].dx7_note->transferState(*voices[i].dx7_note);
          voices[note].gain_now = voices[i].gain_now;   // (MiniDexed: no click)
          break;
        }
        return;
      }
    }
  }

  voices[note].live = true;
}

void Dexed::keyup(uint8_t pitch) {
  uint8_t note;

  pitch = constrain(pitch, 0, 127);

  for (note = 0; note < used_notes; note++) {
    if ( voices[note].key == pitch && voices[note].keydown ) {
      voices[note].keydown = false;
      voices[note].key_pressed_timer = 0;

      break;
    }
  }

  // note not found ?
  if ( note >= used_notes ) {
    return;
  }

  if ( monoMode ) {
    int highNote = -1;  // MiniDexed: not int8_t (a note over 127 was below 0)
    uint8_t target = 0;
    for (int8_t i = 0; i < used_notes; i++) {
      if ( voices[i].keydown && voices[i].midi_note > highNote ) {
        target = i;
        highNote = voices[i].midi_note;
      }
    }

    if ( highNote != -1 && voices[note].live ) {
      voices[note].live = false;
      voices[note].key_pressed_timer = 0;
      voices[target].live = true;
      voices[target].dx7_note->transferState(*voices[note].dx7_note);
      // MiniDexed: and glides back
      voices[target].porta = controllers.portamento_enable_cc ? controllers.portamento_cc : -1;
      voices[target].dx7_note->transferPortamento(*voices[note].dx7_note, voices[target].porta);
      voices[target].gain_now = voices[note].gain_now;
    }
  }

  if ( voices[note].sostenuted )
    return;

  if ( sustain ) {
    voices[note].sustained = true;
  } else if ( hold ) {
    voices[note].held = true;
  } else {
    voices[note].dx7_note->keyup();
  }
}

void Dexed::doRefreshVoice(void)
{
  __atomic_store_n(&refreshVoice, true, __ATOMIC_RELEASE);  // MiniDexed: (after the voice's bytes)
}

void Dexed::setOPAll(uint8_t ops)
{
  controllers.opSwitch = ops;
}

bool Dexed::getMonoMode(void) {
  return monoMode;
}

void Dexed::setMonoMode(bool mode) {
  if (monoMode == mode)
    return;

  notesOff();
  monoMode = mode;
}

void Dexed::setNoteRefreshMode(bool mode) {
  noteRefreshMode = mode;
}

// MiniDexed: a pedal that held this note is up: the note is let go, unless
// its key is still down or another pedal holds it
void Dexed::pedalUp(ProcessorVoice &v)
{
  if (v.keydown || v.sostenuted)
    return;
  // MiniDexed: a voice not sounding has nothing to let go. One that SetVoices
  // fades out is held as by sostenuto, and may never have played: its note
  // was never set up (the sanitizers saw keyup read it: host fuzz, notes)
  if (!v.live)
    return;
  if (sustain)
    v.sustained = true;
  else if (hold)
    v.held = true;
  else
    v.dx7_note->keyup();
}

void Dexed::setSustain(bool s)
{
  if (sustain == s)
    return;

  sustain = s;

  if (!getSustain())
  {
    for (uint8_t note = 0; note < getMaxNotes(); note++)
    {
      if (voices[note].sustained)
      {
        voices[note].sustained = false;
        pedalUp(voices[note]);
      }
    }
  }
}

bool Dexed::getSustain(void)
{
  return sustain;
}

void Dexed::setSostenuto(bool s)
{
  if (sostenuto == s)
    return;

  sostenuto = s;

  if (sostenuto)
  {
    for (uint8_t note = 0; note < getMaxNotes(); note++)
    {
      if (voices[note].keydown)
      {
        voices[note].sostenuted = true;
      }
    }
  }
  else
  {
    for (uint8_t note = 0; note < getMaxNotes(); note++)
    {
      if (voices[note].sostenuted)
      {
        voices[note].sostenuted = false;
        pedalUp(voices[note]);
      }
    }
  }
}

bool Dexed::getSostenuto(void)
{
  return sostenuto;
}

void Dexed::setHold(bool h)
{
  if (hold == h)
    return;

  hold = h;

  if (!getHold())
  {
    for (uint8_t note = 0; note < getMaxNotes(); note++)
    {
      if (voices[note].held)
      {
        voices[note].held = false;
        pedalUp(voices[note]);
      }
    }
  }
}

bool Dexed::getHold(void)
{
  return hold;
}

// MiniDexed: every note ended: also a key held under a mono note (not live,
// but down: the next note let go fell back to it, and it hung)
void Dexed::endNote(ProcessorVoice &v)
{
  v.keydown = false;
  v.live = false;
  v.sustained = false;
  v.sostenuted = false;
  v.held = false;
}

// MiniDexed: the pedals stay as they are (a voice loaded with one down must
// not lose it; a MIDI panic puts them up: CToneGenerator)
void Dexed::panic(void)
{
  endCut();
  for (uint8_t i = 0; i < max_notes; i++)
  {
    const bool live = voices[i].live;
    endNote(voices[i]);
    if (live) {
      voices[i].key_pressed_timer = 0;
      if ( voices[i].dx7_note != NULL ) {
        voices[i].dx7_note->oscSync();
      }
    }
  }
}

void Dexed::resetControllers(void)
{
  controllers.values_[kControllerPitch] = 0x2000;
  controllers.values_[kControllerPitchRange] = 0;
  controllers.values_[kControllerPitchStep] = 0;
  controllers.values_[kControllerPortamentoGlissando] = 0;

  controllers.modwheel_cc = 0;
  controllers.foot_cc = 0;
  controllers.breath_cc = 0;
  controllers.aftertouch_cc = 0;
  controllers.portamento_enable_cc = false;
  controllers.portamento_cc = 0;
  controllers.portamento_full_time = false;
  controllers.portamento_switch = true;
  controllers.refresh();
}

void Dexed::notesOff(void) {
  endCut();
  for (uint8_t i = 0; i < max_notes; i++)
    endNote(voices[i]);
}

uint8_t Dexed::getMaxNotes(void)
{
  return used_notes;
}

uint8_t Dexed::getNumNotesPlaying(void)
{
  uint8_t op_carrier = controllers.core->get_carrier_operators(data[134]); // look for carriers
  uint8_t i;
  uint8_t count_playing_voices = 0;

  for (i = 0; i < used_notes; i++)
  {
    if (voices[i].live == true)
    {
      uint8_t op_amp = 0;
      uint8_t op_carrier_num = 0;

      memset(&voiceStatus, 0, sizeof(VoiceStatus));
      voices[i].dx7_note->peekVoiceStatus(voiceStatus);

      for (uint8_t op = 0; op < 6; op++)
      {
        if ((op_carrier & (1 << op)))
        {
          // this voice is a carrier!
          op_carrier_num++;
          if (voiceStatus.amp[op] <= VOICE_SILENCE_LEVEL && voiceStatus.ampStep[op] == 4)
          {
            // this voice produces no audio output
            op_amp++;
          }
        }
      }

      if (op_amp == op_carrier_num)
      {
        // all carrier-operators are silent -> disable the voice
        voices[i].live = false;
        voices[i].sustained = false;
        voices[i].sostenuted = false;
        voices[i].held = false;
        voices[i].keydown = false;
#if defined(MICRODEXED_VERSION) && defined(DEBUG)
        Serial.print(F("Shutdown voice: "));
        Serial.println(i, DEC);
#endif
      }
      else
        count_playing_voices++;
    }
  }
  return (count_playing_voices);
}

bool Dexed::decodeVoice(uint8_t* new_data, uint8_t* encoded_data)
{
  uint8_t* p_data = new_data;
  uint8_t op;
  uint8_t tmp;
  char dexed_voice_name[11];

  panic();

  for (op = 0; op < 6; op++)
  {
    //  DEXED_OP_EG_R1,           // 0
    //  DEXED_OP_EG_R2,           // 1
    //  DEXED_OP_EG_R3,           // 2
    //  DEXED_OP_EG_R4,           // 3
    //  DEXED_OP_EG_L1,           // 4
    //  DEXED_OP_EG_L2,           // 5
    //  DEXED_OP_EG_L3,           // 6
    //  DEXED_OP_EG_L4,           // 7
    //  DEXED_OP_LEV_SCL_BRK_PT,  // 8
    //  DEXED_OP_SCL_LEFT_DEPTH,  // 9
    //  DEXED_OP_SCL_RGHT_DEPTH,  // 10
    memcpy(&new_data[op * 21], &encoded_data[op * 17], 11);
    tmp = encoded_data[(op * 17) + 11];
    *(p_data + DEXED_OP_SCL_LEFT_CURVE + (op * 21)) = (tmp & 0x03);
    *(p_data + DEXED_OP_SCL_RGHT_CURVE + (op * 21)) = (tmp & 0x0c) >> 2;
    tmp = encoded_data[(op * 17) + 12];
    *(p_data + DEXED_OP_OSC_DETUNE + (op * 21)) = (tmp & 0x78) >> 3;
    *(p_data + DEXED_OP_OSC_RATE_SCALE + (op * 21)) = (tmp & 0x07);
    tmp = encoded_data[(op * 17) + 13];
    *(p_data + DEXED_OP_KEY_VEL_SENS + (op * 21)) = (tmp & 0x1c) >> 2;
    *(p_data + DEXED_OP_AMP_MOD_SENS + (op * 21)) = (tmp & 0x03);
    *(p_data + DEXED_OP_OUTPUT_LEV + (op * 21)) = encoded_data[(op * 17) + 14];
    tmp = encoded_data[(op * 17) + 15];
    *(p_data + DEXED_OP_FREQ_COARSE + (op * 21)) = (tmp & 0x3e) >> 1;
    *(p_data + DEXED_OP_OSC_MODE + (op * 21)) = (tmp & 0x01);
    *(p_data + DEXED_OP_FREQ_FINE + (op * 21)) = encoded_data[(op * 17) + 16];
  }
  //  DEXED_PITCH_EG_R1,        // 0
  //  DEXED_PITCH_EG_R2,        // 1
  //  DEXED_PITCH_EG_R3,        // 2
  //  DEXED_PITCH_EG_R4,        // 3
  //  DEXED_PITCH_EG_L1,        // 4
  //  DEXED_PITCH_EG_L2,        // 5
  //  DEXED_PITCH_EG_L3,        // 6
  //  DEXED_PITCH_EG_L4,        // 7
  memcpy(&new_data[DEXED_VOICE_OFFSET], &encoded_data[102], 8);
  tmp = encoded_data[110];
  *(p_data + DEXED_VOICE_OFFSET + DEXED_ALGORITHM) = (tmp & 0x1f);
  tmp = encoded_data[111];
  *(p_data + DEXED_VOICE_OFFSET + DEXED_OSC_KEY_SYNC) = (tmp & 0x08) >> 3;
  *(p_data + DEXED_VOICE_OFFSET + DEXED_FEEDBACK) = (tmp & 0x07);
  //  DEXED_LFO_SPEED,          // 11
  //  DEXED_LFO_DELAY,          // 12
  //  DEXED_LFO_PITCH_MOD_DEP,  // 13
  //  DEXED_LFO_AMP_MOD_DEP,    // 14
  memcpy(&new_data[DEXED_VOICE_OFFSET + DEXED_LFO_SPEED], &encoded_data[112], 4);
  tmp = encoded_data[116];
  *(p_data + DEXED_VOICE_OFFSET + DEXED_LFO_PITCH_MOD_SENS) = (tmp & 0x30) >> 4;
  *(p_data + DEXED_VOICE_OFFSET + DEXED_LFO_WAVE) = (tmp & 0x0e) >> 1;
  *(p_data + DEXED_VOICE_OFFSET + DEXED_LFO_SYNC) = (tmp & 0x01);
  *(p_data + DEXED_VOICE_OFFSET + DEXED_TRANSPOSE) = encoded_data[117];
  memcpy(&new_data[DEXED_VOICE_OFFSET + DEXED_NAME], &encoded_data[118], 10);
  panic();
  doRefreshVoice();

  strncpy(dexed_voice_name, (char *)&encoded_data[118], sizeof(dexed_voice_name) - 1);
#if defined(MICRODEXED_VERSION) && defined(DEBUG)
  Serial.print(F("Voice ["));
  Serial.print(dexed_voice_name);
  Serial.println(F("] decoded."));
#endif

  return (true);
}

bool Dexed::encodeVoice(uint8_t* encoded_data)
{
  uint8_t* p_data = data;
  uint8_t op;

  for (op = 0; op < 6; op++)
  {
    //  DEXED_OP_EG_R1,           // 0
    //  DEXED_OP_EG_R2,           // 1
    //  DEXED_OP_EG_R3,           // 2
    //  DEXED_OP_EG_R4,           // 3
    //  DEXED_OP_EG_L1,           // 4
    //  DEXED_OP_EG_L2,           // 5
    //  DEXED_OP_EG_L3,           // 6
    //  DEXED_OP_EG_L4,           // 7
    //  DEXED_OP_LEV_SCL_BRK_PT,  // 8
    //  DEXED_OP_SCL_LEFT_DEPTH,  // 9
    //  DEXED_OP_SCL_RGHT_DEPTH,  // 10
    memcpy(&encoded_data[op * 17], &data[op * 21], 11);
    encoded_data[(op * 17) + 11] = ((*(p_data + DEXED_OP_SCL_RGHT_CURVE + (op * 21)) & 0x0c) << 2) | (*(p_data + DEXED_OP_SCL_LEFT_CURVE + (op * 21)) & 0x03);
    encoded_data[(op * 17) + 12] = ((*(p_data + DEXED_OP_OSC_DETUNE + (op * 21)) & 0x0f) << 3) | (*(p_data + DEXED_OP_OSC_RATE_SCALE + (op * 21)) & 0x07);
    encoded_data[(op * 17) + 13] = ((*(p_data + DEXED_OP_KEY_VEL_SENS + (op * 21)) & 0x07) << 2) | (*(p_data + DEXED_OP_AMP_MOD_SENS + (op * 21)) & 0x03);
    encoded_data[(op * 17) + 14] = *(p_data + DEXED_OP_OUTPUT_LEV + (op * 21));
    encoded_data[(op * 17) + 15] = ((*(p_data + DEXED_OP_FREQ_COARSE + (op * 21)) & 0x1f) << 1) | (*(p_data + DEXED_OP_OSC_MODE + (op * 21)) & 0x01);
    encoded_data[(op * 17) + 16] = *(p_data + DEXED_OP_FREQ_FINE + (op * 21));
  }
  //  DEXED_PITCH_EG_R1,        // 0
  //  DEXED_PITCH_EG_R2,        // 1
  //  DEXED_PITCH_EG_R3,        // 2
  //  DEXED_PITCH_EG_R4,        // 3
  //  DEXED_PITCH_EG_L1,        // 4
  //  DEXED_PITCH_EG_L2,        // 5
  //  DEXED_PITCH_EG_L3,        // 6
  //  DEXED_PITCH_EG_L4,        // 7
  memcpy(&encoded_data[102], &data[DEXED_VOICE_OFFSET], 8);
  encoded_data[110] = (*(p_data + DEXED_VOICE_OFFSET + DEXED_ALGORITHM) & 0x1f);
  encoded_data[111] = (((*(p_data + DEXED_VOICE_OFFSET + DEXED_OSC_KEY_SYNC) & 0x01) << 3) | ((*(p_data + DEXED_VOICE_OFFSET + DEXED_FEEDBACK)) & 0x07));
  //  DEXED_LFO_SPEED,          // 11
  //  DEXED_LFO_DELAY,          // 12
  //  DEXED_LFO_PITCH_MOD_DEP,  // 13
  //  DEXED_LFO_AMP_MOD_DEP,    // 14
  memcpy(&encoded_data[112], &data[DEXED_VOICE_OFFSET + DEXED_LFO_SPEED], 4);
  encoded_data[116] = (((*(p_data + DEXED_VOICE_OFFSET + DEXED_LFO_PITCH_MOD_SENS) & 0x07) << 4) | (((*(p_data + DEXED_VOICE_OFFSET + DEXED_LFO_WAVE)) & 0x07) << 1) | ((*(p_data + DEXED_VOICE_OFFSET + DEXED_LFO_SYNC)) & 0x01));
  encoded_data[117] = *(p_data + DEXED_VOICE_OFFSET + DEXED_TRANSPOSE);
  memset(&encoded_data[118], 0, 10);
  memcpy(&encoded_data[118], &data[DEXED_VOICE_OFFSET + DEXED_NAME], 10);

  return (true);
}

bool Dexed::getVoiceData(uint8_t* data_copy)
{
  memcpy(data_copy, data, sizeof(data));
  return (true);
}

void Dexed::setVoiceDataElement(uint8_t address, uint8_t value)
{
  address = constrain(address, 0, NUM_VOICE_PARAMETERS - 1);
  data[address] = value;
  doRefreshVoice();
}

uint8_t Dexed::getVoiceDataElement(uint8_t address)
{
  address = constrain(address, 0, NUM_VOICE_PARAMETERS - 1);
  return (data[address]);
}

void Dexed::loadVoiceParameters(uint8_t* new_data)
{
#if defined(MICRODEXED_VERSION) && defined(DEBUG)
  char dexed_voice_name[11];
#endif

  panic();
  memcpy(&data, new_data, 155);
  doRefreshVoice();
#if defined(MICRODEXED_VERSION) && defined(DEBUG)
  strncpy(dexed_voice_name, (char *)&new_data[145], sizeof(dexed_voice_name) - 1);

  Serial.print(F("Voice ["));
  Serial.print(dexed_voice_name);
  Serial.println(F("] loaded."));
#endif
}

void Dexed::loadInitVoice(void)
{
  loadVoiceParameters(init_voice);
}

void Dexed::setPBController(uint8_t pb_range, uint8_t pb_step)
{
#if defined(MICRODEXED_VERSION) && defined(DEBUG)
  Serial.println(F("Dexed::setPBController"));
#endif

  pb_range = constrain(pb_range, 0, 12);
  pb_step = constrain(pb_step, 0, 12);

  controllers.values_[kControllerPitchRange] = pb_range;
  controllers.values_[kControllerPitchStep] = pb_step;

  controllers.refresh();
}

void Dexed::setMWController(uint8_t mw_range, uint8_t mw_assign, uint8_t mw_mode)
{
#if defined(MICRODEXED_VERSION) && defined(DEBUG)
  Serial.println(F("Dexed::setMWController"));
#endif

  mw_range = constrain(mw_range, 0, 99);
  mw_assign = constrain(mw_assign, 0, 7);
  mw_mode = constrain(mw_mode, 0, MIDI_CONTROLLER_MODE_MAX);

  controllers.wheel.setRange(mw_range);
  controllers.wheel.setTarget(mw_assign);
  controllers.wheel.setMode(mw_mode);

  controllers.refresh();
}

void Dexed::setFCController(uint8_t fc_range, uint8_t fc_assign, uint8_t fc_mode)
{
#if defined(MICRODEXED_VERSION) && defined(DEBUG)
  Serial.println(F("Dexed::setFCController"));
#endif

  fc_range = constrain(fc_range, 0, 99);
  fc_assign = constrain(fc_assign, 0, 7);
  fc_mode = constrain(fc_mode, 0, MIDI_CONTROLLER_MODE_MAX);

  controllers.foot.setRange(fc_range);
  controllers.foot.setTarget(fc_assign);
  controllers.foot.setMode(fc_mode);

  controllers.refresh();
}

void Dexed::setBCController(uint8_t bc_range, uint8_t bc_assign, uint8_t bc_mode)
{
#if defined(MICRODEXED_VERSION) && defined(DEBUG)
  Serial.println(F("Dexed::setBCController"));
#endif

  bc_range = constrain(bc_range, 0, 99);
  bc_assign = constrain(bc_assign, 0, 7);
  bc_mode = constrain(bc_mode, 0, MIDI_CONTROLLER_MODE_MAX);

  controllers.breath.setRange(bc_range);
  controllers.breath.setTarget(bc_assign);
  controllers.breath.setMode(bc_mode);

  controllers.refresh();
}

void Dexed::setATController(uint8_t at_range, uint8_t at_assign, uint8_t at_mode)
{
#if defined(MICRODEXED_VERSION) && defined(DEBUG)
  Serial.println(F("Dexed::setATController"));
#endif

  at_range = constrain(at_range, 0, 99);
  at_assign = constrain(at_assign, 0, 7);
  at_mode = constrain(at_mode, 0, MIDI_CONTROLLER_MODE_MAX);

  controllers.at.setRange(at_range);
  controllers.at.setTarget(at_assign);
  controllers.at.setMode(at_mode);

  controllers.refresh();
}

void Dexed::setPortamento(uint8_t portamento_mode, uint8_t portamento_glissando, uint8_t portamento_time)
{
  portamento_mode = constrain(portamento_mode, 0, 1);
  portamento_glissando = constrain(portamento_glissando, 0, 1);
  portamento_time = constrain(portamento_time, 0, 99);

  controllers.portamento_cc = portamento_time;
  controllers.portamento_full_time = portamento_mode > 0;
  controllers.portamento_enable_cc = portamento_time > 0 && controllers.portamento_switch;

  controllers.values_[kControllerPortamentoGlissando] = portamento_glissando;

  controllers.refresh();
}

void Dexed::setPortamentoMode(uint8_t portamento_mode)
{
  // MiniDexed: 0 fingered, 1 full time (it turned portamento off and on)
  portamento_mode = constrain(portamento_mode, 0, 1);
  controllers.portamento_full_time = portamento_mode > 0;

  controllers.refresh();
}

uint8_t Dexed::getPortamentoMode(void)
{
  return(controllers.portamento_full_time);
}

// MiniDexed: the portamento switch (CC 65): off, no glide whatever the time
void Dexed::setPortamentoSwitch(bool on)
{
  controllers.portamento_switch = on;
  controllers.portamento_enable_cc = controllers.portamento_cc > 0 && on;
}

bool Dexed::getPortamentoSwitch(void)
{
  return(controllers.portamento_switch);
}

void Dexed::setPortamentoGlissando(uint8_t portamento_glissando)
{
  portamento_glissando = constrain(portamento_glissando, 0, 1);
  controllers.values_[kControllerPortamentoGlissando] = portamento_glissando;

  controllers.refresh();
}

uint8_t Dexed::getPortamentoGlissando(void)
{
  return(controllers.values_[kControllerPortamentoGlissando]);
}

void Dexed::setPortamentoTime(uint8_t portamento_time)
{
  portamento_time = constrain(portamento_time, 0, 99);
  controllers.portamento_cc = portamento_time;
  controllers.portamento_enable_cc = portamento_time > 0 && controllers.portamento_switch;

  controllers.refresh();
}

uint8_t Dexed::getPortamentoTime(void)
{
  return(controllers.portamento_cc);
}

int16_t Dexed::checkSystemExclusive(const uint8_t* sysex, const uint16_t len)
/*
        -1:     SysEx end status byte not detected.
        -2:     SysEx vendor not Yamaha.
        -3:     Unknown SysEx parameter change.
        -4:     Unknown SysEx voice or function.
        -5:     Not a SysEx voice bulk upload.
        -6:     Wrong length for SysEx voice bulk upload (not 155).
        -7:     Checksum error for one voice.
        -8:     Not a SysEx bank bulk upload.
        -9:     Wrong length for SysEx bank bulk upload (not 4096).
        -10:    Checksum error for bank.
        -11:    Unknown SysEx message.
	64-77:	Function parameter changed.
	100:	Voice loaded.
	200:	Bank loaded.
	300-455:	Voice parameter changed.
*/
{
  int32_t bulk_checksum_calc = 0;
  const int8_t bulk_checksum = sysex[161];

  // Check for SYSEX end byte
  if (sysex[len - 1] != 0xf7)
    return(-1);

  // check for Yamaha sysex
  if (sysex[1] != 0x43)
    return(-2);

  // Decode SYSEX by means of length
  switch (len)
  {
    case 7: // parse parameter change
      if (((sysex[3] & 0x7c) >> 2) != 0 && ((sysex[3] & 0x7c) >> 2) != 2)
        return(-3);

      if ((sysex[3] & 0x7c) >> 2 == 0) // Voice parameter
      {
        setVoiceDataElement((sysex[4] & 0x7f) + ((sysex[3] & 0x03) * 128), sysex[5]);
	doRefreshVoice();
	return((sysex[4] & 0x7f) + ((sysex[3] & 0x03) * 128)+300);
      }
      else if ((sysex[3] & 0x7c) >> 2 == 2) // Function parameter
        return(sysex[4]);
      else
	return(-4);
      break;
    case 163: // 1 Voice bulk upload
      if ((sysex[3] & 0x7f) != 0)
        return(-5);

      if (((sysex[4] << 7) | sysex[5]) != 0x9b)
        return(-6);

      // checksum calculation
      for (uint8_t i = 0; i < 155 ; i++)
        bulk_checksum_calc -= sysex[i + 6];
      bulk_checksum_calc &= 0x7f;

      if (bulk_checksum_calc != bulk_checksum)
        return(-7);

      return(100);
      break;
    case 4104: // 1 Bank bulk upload
      if ((sysex[3] & 0x7f) != 9)
        return(-8);

      if (((sysex[4] << 7) | sysex[5]) != 0x1000)
        return(-9);

      // checksum calculation
      for (uint16_t i = 0; i < 4096 ; i++)
        bulk_checksum_calc -= sysex[i + 6];
      bulk_checksum_calc &= 0x7f;

      if (bulk_checksum_calc != bulk_checksum)
        return(-10);

      return(200);
      break;
    default:
      return(-11);
  }
}

uint32_t Dexed::getXRun(void)
{
  return (xrun);
}

uint16_t Dexed::getRenderTimeMax(void)
{
  return (render_time_max);
}

void Dexed::resetRenderTimeMax(void)
{
  render_time_max = 0;
}

void Dexed::ControllersRefresh(void)
{
  controllers.refresh();
}

void Dexed::setMasterTune(int8_t mastertune)
{
  mastertune = constrain(mastertune, -99, 99);

  controllers.masterTune = (int(mastertune / 100.0 * 0x4000) << 11) * (1.0 / 12.0);
}

int8_t Dexed::getMasterTune(void)
{
  return (controllers.masterTune);
}

void Dexed::setModWheel(uint8_t value)
{
  value = constrain(value, 0, 127);

  controllers.modwheel_cc = value;
}

uint8_t Dexed::getModWheel(void)
{
  return (controllers.modwheel_cc);
}

void Dexed::setBreathController(uint8_t value)
{
  value = constrain(value, 0, 127);

  controllers.breath_cc = value;
}

uint8_t Dexed::getBreathController(void)
{
  return (controllers.breath_cc);
}

void Dexed::setFootController(uint8_t value)
{
  value = constrain(value, 0, 127);

  controllers.foot_cc = value;
}

uint8_t Dexed::getFootController(void)
{
  return (controllers.foot_cc);
}

void Dexed::setAftertouch(uint8_t value)
{
  value = constrain(value, 0, 127);

  controllers.aftertouch_cc = value;
}

uint8_t Dexed::getAftertouch(void)
{
  return (controllers.aftertouch_cc);
}

void Dexed::setPitchbend(uint8_t value1, uint8_t value2)
{
  setPitchbend(uint16_t(((value2 & 0x7f) << 7) | (value1 & 0x7f)));
}

void Dexed::setPitchbend(int16_t value)
{
  value = constrain(value, -8192, 8191);

  controllers.values_[kControllerPitch] = value + 0x2000; // -8192 to +8191 --> 0 to 16383
  setPitchbend(uint16_t(value + 0x2000)); // -8192 to +8191 --> 0 to 16383
}

void Dexed::setPitchbend(uint16_t value)
{
  controllers.values_[kControllerPitch] = (value & 0x3fff);
}

int16_t Dexed::getPitchbend(void)
{
  return (controllers.values_[kControllerPitch] - 0x2000);
}

void Dexed::setPitchbendRange(uint8_t range)
{
  range = constrain(range, 0, 12);

  controllers.values_[kControllerPitchRange] = range;
}

uint8_t Dexed::getPitchbendRange(void)
{
  return (controllers.values_[kControllerPitchRange]);
}

void Dexed::setPitchbendStep(uint8_t step)
{
  step = constrain(step, 0, 12);

  controllers.values_[kControllerPitchStep] = step;
}

uint8_t Dexed::getPitchbendStep(void)
{
  return (controllers.values_[kControllerPitchStep]);
}

void Dexed::setModWheelRange(uint8_t range)
{
  range = constrain(range, 0, 12);

  controllers.wheel.setRange(range);
}

uint8_t Dexed::getModWheelRange(void)
{
  return (controllers.wheel.getRange());
}

void Dexed::setModWheelTarget(uint8_t target)
{
  target = constrain(target, 0, 7);

  controllers.wheel.setTarget(target);
}

uint8_t Dexed::getModWheelTarget(void)
{
  return (controllers.wheel.getTarget());
}

void Dexed::setFootControllerRange(uint8_t range)
{
  range = constrain(range, 0, 12);

  controllers.foot.setRange(range);
}

uint8_t Dexed::getFootControllerRange(void)
{
  return (controllers.foot.getRange());
}

void Dexed::setFootControllerTarget(uint8_t target)
{
  target = constrain(target, 0, 7);

  controllers.foot.setTarget(target);
}

uint8_t Dexed::getFootControllerTarget(void)
{
  return (controllers.foot.getTarget());
}

void Dexed::setBreathControllerRange(uint8_t range)
{
  range = constrain(range, 0, 12);

  controllers.breath.setRange(range);
}

uint8_t Dexed::getBreathControllerRange(void)
{
  return (controllers.breath.getRange());
}

void Dexed::setBreathControllerTarget(uint8_t target)
{
  target = constrain(target, 0, 7);

  controllers.breath.setTarget(target);
}

uint8_t Dexed::getBreathControllerTarget(void)
{
  return (controllers.breath.getTarget());
}

void Dexed::setAftertouchRange(uint8_t range)
{
  range = constrain(range, 0, 12);

  controllers.at.setRange(range);
}

uint8_t Dexed::getAftertouchRange(void)
{
  return (controllers.at.getRange());
}

void Dexed::setAftertouchTarget(uint8_t target)
{
  target = constrain(target, 0, 7);

  controllers.at.setTarget(target);
}

uint8_t Dexed::getAftertouchTarget(void)
{
  return (controllers.at.getTarget());
}

void Dexed::setFilterCutoff(float cutoff)
{
  fx.Cutoff = cutoff;
}

float Dexed::getFilterCutoff(void)
{
  return (fx.Cutoff);
}

void Dexed::setFilterResonance(float resonance)
{
  fx.Reso = resonance;
}

float Dexed::getFilterResonance(void)
{
  return (fx.Reso);
}

void Dexed::setGain(float gain)
{
  fx.Gain = gain;
}

float Dexed::getGain(void)
{
  return (fx.Gain);
}

void Dexed::setOPRateAll(uint8_t rate)
{
  rate = constrain(rate, 0, 99);

  for (uint8_t op = 0; op < 6; op++)
  {
    for (uint8_t step = 0; step < 4; step++)
    {
      data[(op * 21) + DEXED_OP_EG_R1 + step] = rate;
    }
  }
  doRefreshVoice();
}

void Dexed::setOPLevelAll(uint8_t level)
{
  level = constrain(level, 0, 99);

  for (uint8_t op = 0; op < 6; op++)
  {
    for (uint8_t step = 0; step < 4; step++)
    {
      data[(op * 21) + DEXED_OP_EG_L1 + step] = level;
    }
  }
  doRefreshVoice();
}

void Dexed::setOPRateAllModulator(uint8_t step, uint8_t rate)
{
  uint8_t op_carrier = controllers.core->get_carrier_operators(data[134]); // look for carriers

  rate = constrain(rate, 0, 99);
  step = constrain(step, 0, 3);

  for (uint8_t op = 0; op < 6; op++)
  {
    if ((op_carrier & (1 << op)) == 0)
      data[(op * 21) + DEXED_OP_EG_R1 + step] = rate;
  }
  doRefreshVoice();
}

void Dexed::setOPLevelAllModulator(uint8_t step, uint8_t level)
{
  uint8_t op_carrier = controllers.core->get_carrier_operators(data[134]); // look for carriers

  step = constrain(step, 0, 3);
  level = constrain(level, 0, 99);

  for (uint8_t op = 0; op < 6; op++)
  {
    if ((op_carrier & (1 << op)) == 0)
      data[(op * 21) + DEXED_OP_EG_L1 + step] = level;
  }
  doRefreshVoice();
}

void Dexed::setOPRateAllCarrier(uint8_t step, uint8_t rate)
{
  uint8_t op_carrier = controllers.core->get_carrier_operators(data[134]); // look for carriers

  rate = constrain(rate, 0, 99);
  step = constrain(step, 0, 3);

  for (uint8_t op = 0; op < 6; op++)
  {
    if ((op_carrier & (1 << op)) == 1)
      data[(op * 21) + DEXED_OP_EG_R1 + step] = rate;
  }
  doRefreshVoice();
}

void Dexed::setOPLevelAllCarrier(uint8_t step, uint8_t level)
{
  uint8_t op_carrier = controllers.core->get_carrier_operators(data[134]); // look for carriers

  level = constrain(level, 0, 99);
  step = constrain(step, 0, 3);

  for (uint8_t op = 0; op < 6; op++)
  {
    if ((op_carrier & (1 << op)) == 1)
      data[(op * 21) + DEXED_OP_EG_L1 + step] = level;
  }
  doRefreshVoice();
}

void Dexed::setOPRate(uint8_t op, uint8_t step, uint8_t rate)
{
  op = constrain(op, 0, 5);
  step = constrain(step, 0, 3);
  rate = constrain(rate, 0, 99);

  data[(op * 21) + DEXED_OP_EG_R1 + step] = rate;
  doRefreshVoice();
}

uint8_t Dexed::getOPRate(uint8_t op, uint8_t step)
{
  op = constrain(op, 0, 5);
  step = constrain(step, 0, 3);

  return (data[(op * 21) + DEXED_OP_EG_R1 + step]);
}

void Dexed::setOPLevel(uint8_t op, uint8_t step, uint8_t level)
{
  op = constrain(op, 0, 5);
  step = constrain(step, 0, 3);
  level = constrain(level, 0, 99);

  data[(op * 21) + DEXED_OP_EG_L1 + step] = level;
  doRefreshVoice();
}

uint8_t Dexed::getOPLevel(uint8_t op, uint8_t step)
{
  op = constrain(op, 0, 5);
  step = constrain(step, 0, 3);

  return (data[(op * 21) + DEXED_OP_EG_L1 + step]);
}

void Dexed::setOPKeyboardLevelScalingBreakPoint(uint8_t op, uint8_t level)
{
  op = constrain(op, 0, 5);
  level = constrain(level, 0, 99);

  data[(op * 21) + DEXED_OP_LEV_SCL_BRK_PT] = level;
  doRefreshVoice();
}

uint8_t Dexed::getOPKeyboardLevelScalingBreakPoint(uint8_t op)
{
  op = constrain(op, 0, 5);

  return (data[(op * 21) + DEXED_OP_LEV_SCL_BRK_PT]);
}

void Dexed::setOPKeyboardLevelScalingDepthLeft(uint8_t op, uint8_t depth)
{
  op = constrain(op, 0, 5);
  depth = constrain(depth, 0, 99);

  data[(op * 21) + DEXED_OP_SCL_LEFT_DEPTH] = depth;
  doRefreshVoice();
}

uint8_t Dexed::getOPKeyboardLevelScalingDepthLeft(uint8_t op)
{
  op = constrain(op, 0, 5);

  return (data[(op * 21) + DEXED_OP_SCL_LEFT_DEPTH]);
}

void Dexed::setOPKeyboardLevelScalingDepthRight(uint8_t op, uint8_t depth)
{
  op = constrain(op, 0, 5);
  depth = constrain(depth, 0, 99);

  data[(op * 21) + DEXED_OP_SCL_RGHT_DEPTH] = depth;
  doRefreshVoice();
}

uint8_t Dexed::getOPKeyboardLevelScalingDepthRight(uint8_t op)
{
  op = constrain(op, 0, 5);

  return (data[(op * 21) + DEXED_OP_SCL_RGHT_DEPTH]);
}

void Dexed::setOPKeyboardLevelScalingCurveLeft(uint8_t op, uint8_t curve)
{
  op = constrain(op, 0, 5);
  curve = constrain(curve, 0, 3);

  data[(op * 21) + DEXED_OP_SCL_LEFT_CURVE] = curve;
  doRefreshVoice();
}

uint8_t Dexed::getOPKeyboardLevelScalingCurveLeft(uint8_t op)
{
  op = constrain(op, 0, 5);

  return (data[(op * 21) + DEXED_OP_SCL_LEFT_CURVE]);
}

void Dexed::setOPKeyboardLevelScalingCurveRight(uint8_t op, uint8_t curve)
{
  op = constrain(op, 0, 5);
  curve = constrain(curve, 0, 3);

  data[(op * 21) + DEXED_OP_SCL_RGHT_CURVE] = curve;
  doRefreshVoice();
}

uint8_t Dexed::getOPKeyboardLevelScalingCurveRight(uint8_t op)
{
  op = constrain(op, 0, 5);

  return (data[(op * 21) + DEXED_OP_SCL_RGHT_CURVE]);
}

void Dexed::setOPKeyboardRateScale(uint8_t op, uint8_t scale)
{
  op = constrain(op, 0, 5);
  scale = constrain(scale, 0, 7);

  data[(op * 21) + DEXED_OP_OSC_RATE_SCALE] = scale;
  doRefreshVoice();
}

uint8_t Dexed::getOPKeyboardRateScale(uint8_t op)
{
  op = constrain(op, 0, 5);

  return (data[(op * 21) + DEXED_OP_OSC_RATE_SCALE]);
}

void Dexed::setOPAmpModulationSensity(uint8_t op, uint8_t sensitivity)
{
  op = constrain(op, 0, 5);
  sensitivity = constrain(sensitivity, 0, 3);

  data[(op * 21) + DEXED_OP_AMP_MOD_SENS] = sensitivity;
  doRefreshVoice();
}

uint8_t Dexed::getOPAmpModulationSensity(uint8_t op)
{
  op = constrain(op, 0, 5);

  return (data[(op * 21) + DEXED_OP_AMP_MOD_SENS]);
}

void Dexed::setOPKeyboardVelocitySensity(uint8_t op, uint8_t sensitivity)
{
  op = constrain(op, 0, 5);
  sensitivity = constrain(sensitivity, 0, 7);

  data[(op * 21) + DEXED_OP_KEY_VEL_SENS] = sensitivity;
  doRefreshVoice();
}

uint8_t Dexed::getOPKeyboardVelocitySensity(uint8_t op)
{
  op = constrain(op, 0, 5);

  return (data[(op * 21) + DEXED_OP_KEY_VEL_SENS]);
}

void Dexed::setOPOutputLevel(uint8_t op, uint8_t level)
{
  op = constrain(op, 0, 5);
  level = constrain(level, 0, 99);

  data[(op * 21) + DEXED_OP_OUTPUT_LEV] = level;
  doRefreshVoice();
}

uint8_t Dexed::getOPOutputLevel(uint8_t op)
{
  op = constrain(op, 0, 5);

  return (data[(op * 21) + DEXED_OP_OUTPUT_LEV]);
}

void Dexed::setOPMode(uint8_t op, uint8_t mode)
{
  op = constrain(op, 0, 5);
  mode = constrain(mode, 0, 1);

  data[(op * 21) + DEXED_OP_OSC_MODE] = mode;
  doRefreshVoice();
}

uint8_t Dexed::getOPMode(uint8_t op)
{
  op = constrain(op, 0, 5);

  return (data[(op * 21) + DEXED_OP_OSC_MODE]);
}

void Dexed::setOPFrequencyCoarse(uint8_t op, uint8_t frq_coarse)
{
  op = constrain(op, 0, 5);
  frq_coarse = constrain(frq_coarse, 0, 31);

  data[(op * 21) + DEXED_OP_FREQ_COARSE] = frq_coarse;
  doRefreshVoice();
}

uint8_t Dexed::getOPFrequencyCoarse(uint8_t op)
{
  op = constrain(op, 0, 5);

  return (data[(op * 21) + DEXED_OP_FREQ_COARSE ]);
}

void Dexed::setOPFrequencyFine(uint8_t op, uint8_t frq_fine)
{
  op = constrain(op, 0, 5);
  frq_fine = constrain(frq_fine, 0, 99);

  data[(op * 21) + DEXED_OP_FREQ_FINE] = frq_fine;
  doRefreshVoice();
}

uint8_t Dexed::getOPFrequencyFine(uint8_t op)
{
  op = constrain(op, 0, 5);

  return (data[(op * 21) + DEXED_OP_FREQ_FINE]);
}

void Dexed::setOPDetune(uint8_t op, uint8_t detune)
{
  op = constrain(op, 0, 5);
  detune = constrain(detune, 0, 14);

  data[(op * 21) + DEXED_OP_OSC_DETUNE] = detune;
  doRefreshVoice();
}

uint8_t Dexed::getOPDetune(uint8_t op)
{
  op = constrain(op, 0, 5);

  return (data[(op * 21) + DEXED_OP_OSC_DETUNE]);
}

void Dexed::setPitchRate(uint8_t step, uint8_t rate)
{
  step = constrain(step, 0, 3);
  rate = constrain(rate, 0, 99);

  data[DEXED_VOICE_OFFSET + DEXED_PITCH_EG_R1 + step] = rate;
  doRefreshVoice();
}

uint8_t Dexed::getPitchRate(uint8_t step)
{
  step = constrain(step, 0, 3);

  return (data[DEXED_VOICE_OFFSET + DEXED_PITCH_EG_R1 + step]);
}

void Dexed::setPitchLevel(uint8_t step, uint8_t level)
{
  step = constrain(step, 0, 3);
  level = constrain(level, 0, 99);

  data[DEXED_VOICE_OFFSET + DEXED_PITCH_EG_L1 + step] = level;
  doRefreshVoice();
}

uint8_t Dexed::getPitchLevel(uint8_t step)
{
  step = constrain(step, 0, 3);

  return (data[DEXED_VOICE_OFFSET + DEXED_PITCH_EG_L1 + step]);
}

void Dexed::setAlgorithm(uint8_t algorithm)
{
  algorithm  = constrain(algorithm, 0, FmCore::Algorithms - 1);  // MiniDexed: and a script's

  data[DEXED_VOICE_OFFSET + DEXED_ALGORITHM] = algorithm;
  doRefreshVoice();
}

uint8_t Dexed::getAlgorithm(void)
{
  return (data[DEXED_VOICE_OFFSET + DEXED_ALGORITHM]);
}

void Dexed::setFeedback(uint8_t feedback)
{
  feedback  = constrain(feedback, 0, 31);

  data[DEXED_VOICE_OFFSET + DEXED_FEEDBACK] = feedback;
  doRefreshVoice();
}

uint8_t Dexed::getFeedback(void)
{
  return (data[DEXED_VOICE_OFFSET + DEXED_FEEDBACK]);
}

void Dexed::setOscillatorSync(bool sync)
{
  data[DEXED_VOICE_OFFSET + DEXED_OSC_KEY_SYNC] = sync;
  doRefreshVoice();
}

bool Dexed::getOscillatorSync(void)
{
  return (data[DEXED_VOICE_OFFSET + DEXED_OSC_KEY_SYNC]);
}

void Dexed::setLFOSpeed(uint8_t speed)
{
  speed  = constrain(speed, 0, 99);

  data[DEXED_VOICE_OFFSET + DEXED_LFO_SPEED] = speed;
  lfo.reset(data + 137);
}

uint8_t Dexed::getLFOSpeed(void)
{
  return (data[DEXED_VOICE_OFFSET + DEXED_LFO_SPEED]);
}

void Dexed::setLFODelay(uint8_t delay)
{
  delay  = constrain(delay, 0, 99);

  data[DEXED_VOICE_OFFSET + DEXED_LFO_DELAY] = delay;
  lfo.reset(data + 137);
}

uint8_t Dexed::getLFODelay(void)
{
  return (data[DEXED_VOICE_OFFSET + DEXED_LFO_DELAY]);
}

void Dexed::setLFOPitchModulationDepth(uint8_t depth)
{
  depth = constrain(depth, 0, 99);

  data[DEXED_VOICE_OFFSET + DEXED_LFO_PITCH_MOD_DEP] = depth;
  lfo.reset(data + 137);
}

uint8_t Dexed::getLFOPitchModulationDepth(void)
{
  return (data[DEXED_VOICE_OFFSET + DEXED_LFO_PITCH_MOD_DEP]);
}

void Dexed::setLFOAmpModulationDepth(uint8_t depth)
{
  depth = constrain(depth, 0, 99);

  data[DEXED_VOICE_OFFSET + DEXED_LFO_AMP_MOD_DEP] = depth;
  lfo.reset(data + 137);
}

uint8_t Dexed::getLFOAmpModulationDepth(void)
{
  return (data[DEXED_VOICE_OFFSET + DEXED_LFO_AMP_MOD_DEP]);
}

void Dexed::setLFOSync(bool sync)
{
  data[DEXED_VOICE_OFFSET + DEXED_LFO_SYNC] = sync;
}

bool Dexed::getLFOSync(void)
{
  return (data[DEXED_VOICE_OFFSET + DEXED_LFO_SYNC]);
  lfo.reset(data + 137);
}

void Dexed::setLFOWaveform(uint8_t waveform)
{
  waveform = constrain(waveform, 0, 5);

  data[DEXED_VOICE_OFFSET + DEXED_LFO_WAVE] = waveform;
  lfo.reset(data + 137);
}

uint8_t Dexed::getLFOWaveform(void)
{
  return (data[DEXED_VOICE_OFFSET + DEXED_LFO_WAVE]);
}

void Dexed::setLFOPitchModulationSensitivity(uint8_t sensitivity)
{
  sensitivity  = constrain(sensitivity, 0, 5);

  data[DEXED_VOICE_OFFSET + DEXED_LFO_PITCH_MOD_SENS] = sensitivity;
  lfo.reset(data + 137);
}

uint8_t Dexed::getLFOPitchModulationSensitivity(void)
{
  return (data[DEXED_VOICE_OFFSET + DEXED_LFO_PITCH_MOD_SENS]);
}

void Dexed::setTranspose(uint8_t transpose)
{
  transpose = constrain(transpose, 0, 48);

  data[DEXED_VOICE_OFFSET + DEXED_TRANSPOSE] = transpose;
}

uint8_t Dexed::getTranspose(void)
{
  return (data[DEXED_VOICE_OFFSET + DEXED_TRANSPOSE]);
}

void Dexed::setName(char name[11])
{
  strncpy((char*)&data[DEXED_VOICE_OFFSET + DEXED_NAME], name, 10);
}

void Dexed::getName(char buffer[11])
{
  strncpy(buffer, (char*)&data[DEXED_VOICE_OFFSET + DEXED_NAME], 10);
  buffer[10] = 0;
}

void Dexed::setVelocityScale(uint8_t offset, uint8_t max)
{
  velocity_offset = offset & 0x7f;
  velocity_max = max & 0x7f;
  velocity_diff = velocity_max - velocity_offset;
}

void Dexed::getVelocityScale(uint8_t* offset, uint8_t* max)
{
  *offset = velocity_offset;
  *max = velocity_max;
}

void Dexed::setVelocityScale(uint8_t setup = MIDI_VELOCITY_SCALING_OFF)
{
  switch(setup)
  {
    case MIDI_VELOCITY_SCALING_OFF:
      velocity_offset=0;
      velocity_max=127;
      break;
    case MIDI_VELOCITY_SCALING_DX7:
      velocity_offset=16;
      velocity_max=109;
      break;
    case MIDI_VELOCITY_SCALING_DX7II:
      velocity_offset=6;
      velocity_max=119;
      break;
    default:
      velocity_offset=0;
      velocity_max=127;
      break;
  }
  setVelocityScale(velocity_offset, velocity_max);
}

#ifndef TEENSYDUINO
void Dexed::setCompressor(bool enable_compressor)
{
  use_compressor = enable_compressor;
}

bool Dexed::getCompressor(void)
{
  return (use_compressor);
}

void Dexed::setCompressorPreGain_dB(float pre_gain)
{
  compressor->setPreGain_dB(pre_gain);
}

void Dexed::setCompressorAttack_sec(float attack_sec)
{
  compressor->setAttack_sec(attack_sec, samplerate);
}

void Dexed::setCompressorRelease_sec(float release_sec)
{
  compressor->setRelease_sec(release_sec, samplerate);
}

void Dexed::setCompressorThresh_dBFS(float thresh_dBFS)
{
  compressor->setThresh_dBFS(thresh_dBFS);
}

void Dexed::setCompressionRatio(float comp_ratio)
{
  compressor->setCompressionRatio(comp_ratio);
}

float Dexed::getCompressorPreGain_dB(void)
{
  return (compressor->getPreGain_dB());
}

float Dexed::getCompressorAttack_sec(void)
{
  return (compressor->getAttack_sec());
}

float Dexed::getCompressorRelease_sec(void)
{
  return (compressor->getRelease_sec());
}

float Dexed::getCompressorThresh_dBFS(void)
{
  return (compressor->getThresh_dBFS());
}

float Dexed::getCompressionRatio(void)
{
  return (compressor->getCompressionRatio());
}
#endif
