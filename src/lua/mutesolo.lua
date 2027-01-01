-- mutesolo.lua: a TG muted, or soloed, while playing: to hear one layer of four, or to drop a part out and bring it back.
--
--   mutesolo.mute(tg, on)        tg is silent, or not; mutesolo.solo(tg, on): only the soloed TGs are
--                                heard, or not. on nil: the other way round. Returns on. Of one TG the one ends the other
--   mutesolo.muted(tg), mutesolo.soloed(tg)
--   mutesolo.silent(tg)          is it not heard: muted, or others are soloed and it is not
--   mutesolo.clear()             every TG is heard (as a performance is loaded, and at a System Reset)
--   mutesolo.solo_off()          no TG is soloed; those muted stay so
--   mutesolo.mark(tg)            what line 1 says of it (display.lua), a word and a letter: "Muted", "M" (not heard),
--                                "Solo", "S"; tg nil, where no TG is named: "Solo" or "TG Mute" if any is; nil: none
--
-- It is no setting: never saved, and the volume stays as it is, so that a route or a curve that moves it goes on. The
-- engine takes it with the volume (CSynthEngine::TGGain): it fades over a block, and what the reverb and the delay hold rings
-- out. A TG that is silent takes as much of the processor as before: its notes go on, and are there when it is back.
--
-- The menus: Mute/Solo in a TG's, and in All TGs what ends them all. The actions: tg_mute:N, tg_solo:N, solo_off (actions.lua).

local native = require "native"
local display = require "display"
local hooks = require "hooks"

local M = {}

local ways = {}                 -- [tg] = "Muted" or "Solo": one or the other, so that a solo ends a TG's mute, and a mute its solo

local function any(way)
  for _, w in pairs(ways) do if w == way then return true end end
  return false
end
function M.muted(tg) return ways[tg] == "Muted" end
function M.soloed(tg) return ways[tg] == "Solo" end
function M.silent(tg) return ways[tg] == "Muted" or ways[tg] == nil and any("Solo") end

local function tell()
  for tg = 1, native.md_tg_count() do native.md_tg_silent(tg, M.silent(tg) and 1 or 0) end
  display.refresh()
  require("synth").display_changed()
end

local function set(way, tg, on)
  if type(tg) ~= "number" or tg % 1 ~= 0 or tg < 1 or tg > native.md_tg_count() then
    return nil, ("mutesolo: no TG %s"):format(tostring(tg))
  end
  if on == nil then on = ways[tg] ~= way end
  if on then ways[tg] = way elseif ways[tg] == way then ways[tg] = nil end
  tell()
  return on and true or false
end
function M.mute(tg, on) return set("Muted", tg, on) end
function M.solo(tg, on) return set("Solo", tg, on) end

function M.solo_off()
  for tg, way in pairs(ways) do if way == "Solo" then ways[tg] = nil end end
  tell()
end

function M.clear()
  if not next(ways) then return end
  ways = {}
  tell()
end

function M.mark(tg)
  if tg and M.silent(tg) then return "Muted", "M" end
  if tg and M.soloed(tg) or not tg and any("Solo") then return "Solo", "S" end
  if not tg and next(ways) then return "TG Mute", "M" end
end

-- The menus' item: a place in this list, Heard in the middle. text: what is heard of it ("Heard" is not so with another TG soloed)
M.Ways = { "Solo", "Heard", "Muted" }
function M.way(tg) return ways[tg] or "Heard" end
function M.text(tg, way) return way == "Heard" and M.silent(tg) and "Another is solo" or way end
function M.set_way(tg, way)
  ways[tg] = way ~= "Heard" and way or nil
  tell()
end

display.mark = M.mark
for tg = 1, native.md_tg_count() do native.md_tg_silent(tg, 0) end      -- (Lua started again: the engine still has the mutes of before)
hooks.on_release("mutesolo", nil, M.clear)      -- (a System Reset)

return M
