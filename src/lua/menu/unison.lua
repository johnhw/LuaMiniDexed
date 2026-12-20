-- menu/unison.lua: the menus' unison (H.unison): a TG and the next ones
-- play its voice, detuned and spread.

local M = {}
M.Voices = 8            -- the most TGs one unison takes

-- Adds the handlers to H; E: the menu engine (menu.lua)
function M.install(H, E)
  local ffi = require "ffi"
  local N = require "native"
  local TGRows = require("perffile").by_path
  local s, S, flush = E.s, E.S, E.flush
  local display, item_name, this_tg, tg_shortcut = E.display, E.item_name, E.tg, E.tg_shortcut
  -- Unison: the TG and the next ones (voices in all) play its voice, each
  -- detuned and panned a step further apart. [param] = { key, min, max }:
  -- the detune and spread go to the TG settings' most (lua/perffile.lua)
  local UnisonItems = {
    voices = { "voices", 1 }, detune = { "detune", 0, TGRows.detune.max },
    spread = { "spread", 0, TGRows.pan.max },
  }
  local unison_voice = ffi.new("uint8_t[156]")
  local unison_ext = ffi.new("uint8_t[?]", 6 * require("voices").ExtSize)
  -- What the other TGs copy of the first
  local UnisonCopy = { "volume", "cutoff", "resonance", "channel", "reverb_send",
           "pitch_bend.range", "pitch_bend.step", "portamento.mode",
           "portamento.glissando", "portamento.time", "mono", "polyphony", "phase", "compressor.enabled",
           "compressor.pre_gain", "compressor.threshold", "compressor.ratio",
           "compressor.attack", "compressor.release" }

  local function apply_unison(tg)
    local u = s.unison[tg]
    local n = math.min(u.voices, s.tgs - tg + 1)
    -- the TGs fewer voices leave out: silent, not detuned or panned
    for t = tg + n, tg + (u.applied or n) - 1 do
      S.set(t, "channel", "off")
      S.set(t, "detune", 0)
      S.set(t, "pan", 64)
    end
    u.applied = n
    N.md_tg_voice_get(tg, unison_voice)
    S.voice_ext(tg, unison_ext)
    local st = S.tg_state(tg)
    for i = 0, n - 1 do
      local t = tg + i
      if i > 0 then
        S.set(t, "bank", st.bank)
        S.set(t, "voice", st.voice)
        S.voice_load(t, unison_voice, unison_ext)
        for _, param in ipairs(UnisonCopy) do
          S.set(t, param, S.get(tg, param))
        end
      end
      -- -1 .. 1 across the voices
      local x = n > 1 and 2 * i / (n - 1) - 1 or 0
      S.set(t, "detune", math.floor(u.detune * x + 0.5))
      local pan = 64 + math.floor(u.spread * x / 2 + 0.5)
      S.set(t, "pan", math.max(0, math.min(127, pan)))
    end
    flush()                     -- one redraw, not one a parameter
  end

  -- a performance loaded: its TGs are not a unison any more
  require("hooks").on("performance.applied", function() s.unison = {} end, "menu unison")

  local function unison(tg)
    local u = s.unison[tg] or { voices = 1, detune = 0, spread = 0 }
    s.unison[tg] = u
    return u
  end
  local Unison = {
    tg = true,
    get = function(r, it, _, tg)
      local n = UnisonItems[it.param]
      if not n then return nil end
      r.p = { min = n[2], max = n[3] or math.min(M.Voices, s.tgs - tg + 1), step = 1 }
      r.value = unison(tg)[n[1]]
      r.text = tostring(r.value)
      return r
    end,
    set = function(it, _, tg)
      local key = UnisonItems[it.param][1]
      return function(v)
        unison(tg)[key] = v
        apply_unison(tg)
      end
    end,
  }

  function H.unison(event)
    local value, p = E.edit_value(event, Unison, tg_shortcut)
    if not value then return end
    display("TG" .. this_tg(), item_name(), E.value_now(Unison).text, value > p.min, value < p.max)
  end
  E.Values[H.unison] = Unison
end

return M
