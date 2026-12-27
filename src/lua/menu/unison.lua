-- menu/unison.lua: the menus' unison (H.unison): a TG and the next ones
-- play its voice, detuned and spread.
--
--   unison.Voices       the most TGs one unison takes (8)
--   unison.Skip         the TG settings the other TGs do not copy of the
--                       first: [path] = true (the voice is copied whole;
--                       detune and pan are the unison's)
--   unison.install(H, E)   adds H.unison (E: the menu engine, menu.lua)

local hooks = require "hooks"
local perffile = require "perffile"
local cores = require "cores"
local S = require "synth"
local util = require "util"

local M = {}
M.Voices = 8
M.Skip = { synth = true, bank = true, voice = true, detune = true, pan = true }
for _, core in ipairs(cores.list) do for name in pairs(core.VoiceKeys) do M.Skip[name] = true end end

function M.install(H, E)
  local TGRows = perffile.by_path
  local s, flush = E.s, E.flush
  -- Unison: the TG and the next ones (voices in all) play its voice, each
  -- detuned and panned a step further apart. [param] = { min, max }: the
  -- detune and spread go to the TG settings' most (lua/perffile.lua)
  local UnisonItems = {
    voices = { 1 }, detune = { 0, TGRows.detune.max }, spread = { 0, TGRows.pan.max },
  }
  local Detune0, Centre = TGRows.detune[3], TGRows.pan[3]

  -- a performance loaded: its TGs are not a unison any more
  hooks.on("performance.applied", function() s.unison = {} end,
           { name = "menu.unison", owner = false })

  local function unison(tg)
    local u = s.unison[tg] or { voices = 1, detune = 0, spread = 0 }
    s.unison[tg] = u
    return u
  end

  -- TG t made as TG tg: its voice and settings (every one but M.Skip's). True, or nil and
  -- why (no memory for tg's synth there): it is as it was
  local function copy(tg, t)
    local ok, why = S.play_synth(t, S.synth(tg))
    if not ok then return nil, why end
    S.set(t, "bank", S.get(tg, "bank"))
    S.set(t, "voice", S.get(tg, "voice"))
    S.voice_paste(t, S.voice_copy(tg))
    local kept, of_voice = S.kept(tg)
    S.keep(t, util.copy(kept), of_voice)
    for _, row in ipairs(perffile.schemas[cores.of(tg)]) do
      if not M.Skip[row[1]] then S.set(t, row[1], S.get(tg, row[1])) end
    end
    return true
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
  -- silent, not detuned or panned. Returns how many there are
  local function set_voices(tg, was, n)
    for t = tg + was, tg + n - 1 do
      local ok, why = copy(tg, t)
      if not ok then
        E.refused(why)
        return t - tg
      end
    end
    for t = tg + n, tg + was - 1 do
      S.set(t, "channel", "off")
      S.set(t, "detune", Detune0)
      S.set(t, "pan", Centre)
    end
    return n
  end

  -- Undo (menu.lua's note_whole): what the items change of the TGs the
  -- unison can take: their detune and pan, and if Voices is stepped (whole)
  -- all that copy sets
  local function capture(tg, whole)
    local state = { tg = tg, unison = util.copy(unison(tg)) }
    for t = tg, math.min(tg + M.Voices - 1, s.tgs) do
      local copied = whole and t > tg
      local list = { voice = copied and E.voice_state(t) or nil }
      for _, row in ipairs(perffile.schemas[cores.of(t)]) do
        local path = row[1]
        if path == "detune" or path == "pan" or copied and not M.Skip[path] then
          list[#list + 1] = { path, S.get(t, path) }
        end
      end
      state[#state + 1] = list
    end
    return state
  end
  -- (Voices stepped: every TG that it could take, as those it passed over are copies too, and a load
  -- since has forgotten how many there were. One that is as it was is left alone: its notes play on)
  local function restore(state)
    local tg = state.tg
    local whole = state[2] and state[2].voice
    for i = 1, whole and #state or math.max(unison(tg).voices, state.unison.voices) do
      local voice = state[i].voice
      if voice and not util.same(voice, E.voice_state(tg + i - 1)) then E.set_voice_state(voice) end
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
        if key == "voices" then v = set_voices(tg, u.voices, v) end
        u[key] = v
        spread(tg)
        flush()                 -- one redraw, not one a parameter
      end
    end,
  }

  H.unison = E.value_handler(Unison)
end

return M
