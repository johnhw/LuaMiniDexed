-- MiniDexed performance
--
-- Each TG's settings (one table per TG, in order; a setting or a TG left
-- out has its default):
--   bank                       default 1; 1 to 16384; voice bank (the number its file name starts with)
--   voice                      default 1; 1 to 32
--   channel                    default "off"; 1-16, "omni" or "off"
--   device                     default ""; the MIDI inputs the TG plays from, e.g. "umidi1" or "umidi1,ttyS1"; empty: any
--   volume                     default 100; 0 to 127
--   pan                        default 64; 0 to 127; 0 left, 64 centre, 127 right
--   detune                     default 0; -99 to 99; cents
--   cutoff                     default 99; 0 to 99
--   resonance                  default 0; 0 to 99
--   note_low                   default 0; 0 to 127; the lowest note played (0: C-2)
--   note_high                  default 127; 0 to 127; the highest (127: G8)
--   note_shift                 default 0; -24 to 24; semitones
--   note_filter.every          default 1; 1 to 12; the TG plays every Nth note number (1: all)
--   note_filter.offset         default 0; 0 to 11; those whose number mod every is this
--   velocity_low               default 1; 1 to 127; the softest note played (its velocity as played): a TG per layer, soft and hard
--   velocity_high              default 127; 1 to 127; the hardest
--   reverb_send                default 50; 0 to 99
--   delay_send                 default 50; 0 to 99; the TG's level into the delay
--   delay_ms                   default 0; 0 to 200; the TG sounds this many ms late (to layer it behind another, or as a slapback)
--   compressor                 default true
--   mono                       default false
--   pitch_bend.range           default 2; 0 to 12; semitones
--   pitch_bend.step            default 0; 0 to 12; 0: smooth
--   portamento.mode            default "fingered"; fingered or full_time
--   portamento.glissando       default false
--   portamento.time            default 0; 0 to 99
--   mod_wheel.range            default 99; 0 to 99
--   mod_wheel.pitch            default true
--   mod_wheel.amplitude        default false
--   mod_wheel.eg_bias          default false
--   foot_control.range         default 99; 0 to 99
--   foot_control.pitch         default false
--   foot_control.amplitude     default false
--   foot_control.eg_bias       default false
--   breath_control.range       default 99; 0 to 99
--   breath_control.pitch       default false
--   breath_control.amplitude   default false
--   breath_control.eg_bias     default false
--   aftertouch.range           default 99; 0 to 99
--   aftertouch.pitch           default false
--   aftertouch.amplitude       default false
--   aftertouch.eg_bias         default false
--   response.velocity          default "linear"; linear, soft, hard, s-curve, a name a script defined, or a table (docs/configuring.md, Response curves)
--   response.mod_wheel         default "linear"
--   response.foot_control      default "linear"
--   response.breath_control    default "linear"
--   response.aftertouch        default "linear"
--   voice_data                 default ""; the voice itself: a voice table (docs/configuring.md; a save writes one) or 156 hex bytes ("5F 1D 14 ..."); empty: the bank's voice
--   ops_on                     default 63; 0 to 63; the operators that play, a bit each as the DX7 has them: 32 OP1, 16 OP2, 8 OP3, 4 OP4, 2 OP5, 1 OP6 (63: all); a voice table's on fields set it (a save writes them there)
-- effects = { reverb = { size = 0.8, ... }, delay = { ... }, ... }: what
-- differs from the settings (their reverb, delay, chorus and eq sections).
-- tempo = 96: this performance's tempo (beats a minute); left out: the settings'.
-- mod = { lfos = { ... }, routes = { ... } }: its modulation (docs/configuring.md, Modulation).
-- tools/ini2lua.py converts the performance.ini files of older versions.
return {
  tg = {
    {   -- TG 1
      channel = "omni",
      pan = 0,
      detune = -11,
      reverb_send = 99,
    },
    {   -- TG 2
      channel = "omni",
      pan = 127,
      detune = 11,
      reverb_send = 70,
    },
    {   -- TG 3
      channel = "omni",
      pan = 48,
      detune = -7,
      reverb_send = 0,
    },
    {   -- TG 4
      channel = "omni",
      pan = 80,
      detune = 7,
      reverb_send = 0,
    },
    {   -- TG 5
      reverb_send = 0,
    },
    {   -- TG 6
      reverb_send = 0,
    },
    {   -- TG 7
      reverb_send = 0,
    },
    {   -- TG 8
      reverb_send = 0,
    },
  },
}
