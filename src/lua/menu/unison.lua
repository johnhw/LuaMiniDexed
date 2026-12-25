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
  -- detuned and panned a step further apart. [param] = { min, max }: the
  -- detune and spread go to the TG settings' most (lua/perffile.lua)
  local UnisonItems = {
    voices = { 1 }, detune = { 0, TGRows.detune.max }, spread = { 0, TGRows.pan.max },
  }
  local unison_voice = ffi.new("uint8_t[?]", voices.VoiceSize)
  local unison_ext = ffi.new("uint8_t[?]", 6 * voices.ExtSize)
  local Detune0, Centre = TGRows.detune[3], TGRows.pan[3]

  -- a performance loaded: its TGs are not a unison any more
  hooks.on("performance.applied", function() s.unison = {} end,
           { name = "menu.unison", owner = false })

  local function unison(tg)
    local u = s.unison[tg] or { voices = 1, detune = 0, spread = 0 }
    s.unison[tg] = u
    return u
  end

  -- TG t made as TG tg: its voice and settings (every one but M.Skip's)
  local function copy(tg, t)
    S.set(t, "bank", S.get(tg, "bank"))
    S.set(t, "voice", S.get(tg, "voice"))
    S.voice_bytes(tg, unison_voice)
    S.voice_ext(tg, unison_ext)
    S.voice_load(t, unison_voice, unison_ext)
    S.keep(t, S.kept(tg))
    for _, row in ipairs(perffile.tg_schema) do
      if not M.Skip[row[1]] then S.set(t, row[1], S.get(tg, row[1])) end
    end
  end

  -- Detunes and pans tg's voices (no more than that: they play on)
  local function spread(tg)
    local u = unison(tg)
    for i = 0, u.voices - 1 do
      -- -1 .. 1 across the voices
      local x = u.voices > 1 and 2 * i / (u.voices - 1) - 1 or 0
      S.set(tg + i, "detune", math.floor(u.detune * x + 0.5))
      S.set(tg + i, "pan", util.clamp(Centre + math.floor(u.spread * x / 2 + 0.5),
                                      TGRows.pan.min, TGRows.pan.max))
    end
  end

  -- voices TGs, was before: those that join copy tg; those left out go
  -- silent, not detuned or panned
  local function set_voices(tg, was, n)
    for t = tg + was, tg + n - 1 do copy(tg, t) end
    for t = tg + n, tg + was - 1 do
      S.set(t, "channel", "off")
      S.set(t, "detune", Detune0)
      S.set(t, "pan", Centre)
    end
  end

  -- Undo (menu.lua's note_whole): what the items change of the TGs the
  -- unison can take: their detune and pan, and if Voices is stepped (whole)
  -- all that copy sets
  local function capture(tg, whole)
    local state = { tg = tg, unison = util.copy(unison(tg)) }
    for t = tg, math.min(tg + M.Voices - 1, s.tgs) do
      local copied = whole and t > tg
      local list = { voice = copied and E.voice_state(t) or nil }
      for _, row in ipairs(perffile.tg_schema) do
        local path = row[1]
        if path == "detune" or path == "pan" or copied and not M.Skip[path] then
          list[#list + 1] = { path, S.get(t, path) }
        end
      end
      state[#state + 1] = list
    end
    return state
  end
  local function restore(state)
    local tg = state.tg
    for i = 1, math.max(unison(tg).voices, state.unison.voices) do
      if state[i].voice then E.set_voice_state(state[i].voice) end
      for _, x in ipairs(state[i]) do S.set(tg + i - 1, x[1], x[2]) end
    end
    s.unison[tg] = util.copy(state.unison)
    flush()
  end

  local ps = setmetatable({}, { __mode = "k" })  -- [item] = its p (its range set at each read)
  local Unison = {
    tg = true,
    get = function(r, it, _, tg)
      local n = UnisonItems[it.param]
      if not n then return nil end
      local p = ps[it]
      if not p then
        p = { step = 1, undo = function()
          local first, whole = E.tg(), it.param == "voices"
          return "unison", function() return capture(first, whole) end, restore
        end }
        ps[it] = p
      end
      p.min, p.max = n[1], n[2] or math.min(M.Voices, s.tgs - tg + 1)
      r.p = p
      r.value = unison(tg)[it.param]
      r.text = tostring(r.value)
      return r
    end,
    set = function(it, _, tg)
      local key = it.param
      return function(v)
        local u = unison(tg)
        if key == "voices" then set_voices(tg, u.voices, v) end
        u[key] = v
        spread(tg)
        flush()                 -- one redraw, not one a parameter
      end
    end,
  }

  H.unison = E.value_handler(Unison)
end

return M
