-- MiniDexed performance
--
-- Each TG's settings (one table per TG, in order; a setting or a TG left
-- out has its default):
--   bank                   default 0; voice bank, 0-127
--   voice                  default 1; 1-32
--   channel                default "off"; 1-16, "omni" or "off"
--   volume                 default 100; 0-127
--   pan                    default 64; 0-127
--   detune                 default 0; -99 to 99
--   cutoff                 default 99; 0-99
--   resonance              default 0; 0-99
--   note_low               default 0; 0-127 (C-2 to G8)
--   note_high              default 127; 0-127
--   note_shift             default 0; -24 to 24
--   reverb_send            default 50; 0-99
--   mono                   default false
--   pitch_bend.range       default 2; 0-12
--   pitch_bend.step        default 0; 0-12
--   portamento.mode        default 0; 0-1
--   portamento.glissando   default 0; 0-1
--   portamento.time        default 0; 0-99
--   mod_wheel.range        default 99; 0-99
--   mod_wheel.target       default 1; 0-7: bits for pitch, amplitude, EG bias
--   foot_control.range     default 99; 0-99
--   foot_control.target    default 0; 0-7
--   breath_control.range   default 99; 0-99
--   breath_control.target  default 0; 0-7
--   aftertouch.range       default 99; 0-99
--   aftertouch.target      default 0; 0-7
--   voice_data             default ""; 156 hex bytes ("5F 1D 14 ..."), or empty: the bank's voice
-- The effects:
--   compressor             default true
--   reverb.enabled         default true
--   reverb.size            default 70; 0-99
--   reverb.high_damp       default 50; 0-99
--   reverb.low_damp        default 50; 0-99
--   reverb.low_pass        default 30; 0-99
--   reverb.diffusion       default 65; 0-99
--   reverb.level           default 99; 0-99
-- tools/ini2lua.py converts the performance.ini files of older versions.
return {
	tg = {
		{	-- TG 1
			bank = 0,
			voice = 1,
			channel = "omni",
			volume = 100,
			pan = 0,
			detune = -11,
			cutoff = 99,
			resonance = 0,
			note_low = 0,
			note_high = 127,
			note_shift = 0,
			reverb_send = 99,
			mono = false,
			pitch_bend = { range = 2, step = 0 },
			portamento = { mode = 0, glissando = 0, time = 0 },
			mod_wheel = { range = 99, target = 1 },
			foot_control = { range = 99, target = 0 },
			breath_control = { range = 99, target = 0 },
			aftertouch = { range = 99, target = 0 },
			voice_data = "",
		},
		{	-- TG 2
			bank = 0,
			voice = 1,
			channel = "omni",
			volume = 100,
			pan = 127,
			detune = 11,
			cutoff = 99,
			resonance = 0,
			note_low = 0,
			note_high = 127,
			note_shift = 0,
			reverb_send = 70,
			mono = false,
			pitch_bend = { range = 2, step = 0 },
			portamento = { mode = 0, glissando = 0, time = 0 },
			mod_wheel = { range = 99, target = 1 },
			foot_control = { range = 99, target = 0 },
			breath_control = { range = 99, target = 0 },
			aftertouch = { range = 99, target = 0 },
			voice_data = "",
		},
		{	-- TG 3
			bank = 0,
			voice = 1,
			channel = "omni",
			volume = 100,
			pan = 48,
			detune = -7,
			cutoff = 99,
			resonance = 0,
			note_low = 0,
			note_high = 127,
			note_shift = 0,
			reverb_send = 0,
			mono = false,
			pitch_bend = { range = 2, step = 0 },
			portamento = { mode = 0, glissando = 0, time = 0 },
			mod_wheel = { range = 99, target = 1 },
			foot_control = { range = 99, target = 0 },
			breath_control = { range = 99, target = 0 },
			aftertouch = { range = 99, target = 0 },
			voice_data = "",
		},
		{	-- TG 4
			bank = 0,
			voice = 1,
			channel = "omni",
			volume = 100,
			pan = 80,
			detune = 7,
			cutoff = 99,
			resonance = 0,
			note_low = 0,
			note_high = 127,
			note_shift = 0,
			reverb_send = 0,
			mono = false,
			pitch_bend = { range = 2, step = 0 },
			portamento = { mode = 0, glissando = 0, time = 0 },
			mod_wheel = { range = 99, target = 1 },
			foot_control = { range = 99, target = 0 },
			breath_control = { range = 99, target = 0 },
			aftertouch = { range = 99, target = 0 },
			voice_data = "",
		},
		{	-- TG 5
			bank = 0,
			voice = 1,
			channel = "off",
			volume = 100,
			pan = 64,
			detune = 0,
			cutoff = 99,
			resonance = 0,
			note_low = 0,
			note_high = 127,
			note_shift = 0,
			reverb_send = 0,
			mono = false,
			pitch_bend = { range = 2, step = 0 },
			portamento = { mode = 0, glissando = 0, time = 0 },
			mod_wheel = { range = 99, target = 1 },
			foot_control = { range = 99, target = 0 },
			breath_control = { range = 99, target = 0 },
			aftertouch = { range = 99, target = 0 },
			voice_data = "",
		},
		{	-- TG 6
			bank = 0,
			voice = 1,
			channel = "off",
			volume = 100,
			pan = 64,
			detune = 0,
			cutoff = 99,
			resonance = 0,
			note_low = 0,
			note_high = 127,
			note_shift = 0,
			reverb_send = 0,
			mono = false,
			pitch_bend = { range = 2, step = 0 },
			portamento = { mode = 0, glissando = 0, time = 0 },
			mod_wheel = { range = 99, target = 1 },
			foot_control = { range = 99, target = 0 },
			breath_control = { range = 99, target = 0 },
			aftertouch = { range = 99, target = 0 },
			voice_data = "",
		},
		{	-- TG 7
			bank = 0,
			voice = 1,
			channel = "off",
			volume = 100,
			pan = 64,
			detune = 0,
			cutoff = 99,
			resonance = 0,
			note_low = 0,
			note_high = 127,
			note_shift = 0,
			reverb_send = 0,
			mono = false,
			pitch_bend = { range = 2, step = 0 },
			portamento = { mode = 0, glissando = 0, time = 0 },
			mod_wheel = { range = 99, target = 1 },
			foot_control = { range = 99, target = 0 },
			breath_control = { range = 99, target = 0 },
			aftertouch = { range = 99, target = 0 },
			voice_data = "",
		},
		{	-- TG 8
			bank = 0,
			voice = 1,
			channel = "off",
			volume = 100,
			pan = 64,
			detune = 0,
			cutoff = 99,
			resonance = 0,
			note_low = 0,
			note_high = 127,
			note_shift = 0,
			reverb_send = 0,
			mono = false,
			pitch_bend = { range = 2, step = 0 },
			portamento = { mode = 0, glissando = 0, time = 0 },
			mod_wheel = { range = 99, target = 1 },
			foot_control = { range = 99, target = 0 },
			breath_control = { range = 99, target = 0 },
			aftertouch = { range = 99, target = 0 },
			voice_data = "",
		},
	},
	compressor = true,
	reverb = { enabled = true, size = 70, high_damp = 50, low_damp = 50, low_pass = 30, diffusion = 65, level = 99 },
}
