-- menu/unison.lua: the menus' unison (H.unison): a TG and the next ones
-- play its voice, detuned and spread.
--
--   unison.Voices       the most TGs one unison takes (8)
--   unison.Skip         the TG settings the other TGs do not copy of the
--                       first: [path] = true (the voice is copied whole;
--                       detune and pan are the unison's)
--   unison.install(H, E)   adds H.unison (E: the menu engine, menu.lua)

local ffi = require "ffi"
local hooks = require "hooks"
local perffile = require "perffile"
local voices = require "voices"
local S = require "synth"
local util = require "util"

local M = {}
M.Voices = 8
M.Skip = { bank = true, voice = true, detune = true, pan = true, voice_data = true, ops = true }

function M.install(H, E)
  local TGRows = perffile.by_path
  local s, flush = E.s, E.flush
  -- Unison: the TG and the next ones (voices in all) play its voice, each
  -- detuned and panned a step further apart. [param] = { key, min, max }:
  -- the detune and spread go to the TG settings' most (lua/perffile.lua)
  local UnisonItems = {
    voices = { "voices", 1 }, detune = { "detune", 0, TGRows.detune.max },
    spread = { "spread", 0, TGRows.pan.max },
  }
  local unison_voice = ffi.new("uint8_t[?]", voices.VoiceSize)
  local unison_ext = ffi.new("uint8_t[?]", 6 * voices.ExtSize)
  local Detune0, Centre = TGRows.detune[3], TGRows.pan[3]

  local function apply_unison(tg)
    local u = s.unison[tg]
    local n = math.min(u.voices, s.tgs - tg + 1)
    -- the TGs fewer voices leave out: silent, not detuned or panned
    for t = tg + n, tg + (u.applied or n) - 1 do
      S.set(t, "channel", "off")
      S.set(t, "detune", Detune0)
      S.set(t, "pan", Centre)
    end
    u.applied = n
    S.voice_bytes(tg, unison_voice)
    S.voice_ext(tg, unison_ext)
    local st = S.tg_state(tg)
    for i = 0, n - 1 do
      local t = tg + i
      if i > 0 then
        S.set(t, "bank", st.bank)
        S.set(t, "voice", st.voice)
        S.voice_load(t, unison_voice, unison_ext)
        for _, row in ipairs(perffile.tg_schema) do      -- (every setting but M.Skip's)
          if not M.Skip[row[1]] then S.set(t, row[1], S.get(tg, row[1])) end
        end
      end
      -- -1 .. 1 across the voices
      local x = n > 1 and 2 * i / (n - 1) - 1 or 0
      S.set(t, "detune", math.floor(u.detune * x + 0.5))
      S.set(t, "pan", util.clamp(Centre + math.floor(u.spread * x / 2 + 0.5),
                                 TGRows.pan.min, TGRows.pan.max))
    end
    flush()                     -- one redraw, not one a parameter
  end

  -- a performance loaded: its TGs are not a unison any more
  hooks.on("performance.applied", function() s.unison = {} end,
           { name = "menu.unison", owner = false })

  local function unison(tg)
    local u = s.unison[tg] or { voices = 1, detune = 0, spread = 0 }
    s.unison[tg] = u
    return u
  end
  local ps = setmetatable({}, { __mode = "k" })  -- [item] = its p (its range set at each read)
  local Unison = {
    tg = true,
    get = function(r, it, _, tg)
      local n = UnisonItems[it.param]
      if not n then return nil end
      local p = ps[it] or { step = 1 }
      ps[it] = p
      p.min, p.max = n[2], n[3] or math.min(M.Voices, s.tgs - tg + 1)
      r.p = p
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

  H.unison = E.value_handler(Unison)
end

return M
