-- mutesolo.lua: a TG muted, or soloed, while playing: to hear one layer of four, or to drop a part out and bring it back.
--
--   mutesolo.mute(tg, on)        tg is silent, or not; mutesolo.solo(tg, on): only the soloed TGs are
--                                heard, or not. on nil: the other way round. Returns on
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

local muted, soloed = {}, {}            -- [tg] = true

function M.muted(tg) return muted[tg] == true end
function M.soloed(tg) return soloed[tg] == true end
function M.silent(tg) return muted[tg] == true or next(soloed) ~= nil and not soloed[tg] end

local function tell()
  for tg = 1, native.md_tg_count() do native.md_tg_silent(tg, M.silent(tg) and 1 or 0) end
  display.refresh()
  require("synth").display_changed()
end

local function set(list, tg, on)
  if type(tg) ~= "number" or tg % 1 ~= 0 or tg < 1 or tg > native.md_tg_count() then
    return nil, ("mutesolo: no TG %s"):format(tostring(tg))
  end
  if on == nil then on = not list[tg] end
  list[tg] = on and true or nil
  tell()
  return on and true or false
end
function M.mute(tg, on) return set(muted, tg, on) end
function M.solo(tg, on)
  local is, why = set(soloed, tg, on)
  if is and muted[tg] then set(muted, tg, false) end    -- (it is to be heard: a mute of before would leave silence)
  return is, why
end

function M.solo_off()
  soloed = {}
  tell()
end

function M.clear()
  if not next(muted) and not next(soloed) then return end
  muted, soloed = {}, {}
  tell()
end

function M.mark(tg)
  if tg and M.silent(tg) then return "Muted", "M" end
  if tg and soloed[tg] or not tg and next(soloed) then return "Solo", "S" end
  if not tg and next(muted) then return "TG Mute", "M" end
end

-- The menus' item: a place in this list, Heard in the middle. text: what is heard of it ("Heard" is not so with another TG soloed)
M.Ways = { "Solo", "Heard", "Muted" }
function M.way(tg) return soloed[tg] and "Solo" or muted[tg] and "Muted" or "Heard" end
function M.text(tg, way) return way == "Heard" and M.silent(tg) and "Another is solo" or way end
function M.set_way(tg, way)
  muted[tg], soloed[tg] = way == "Muted" or nil, way == "Solo" or nil
  tell()
end

display.mark = M.mark
for tg = 1, native.md_tg_count() do native.md_tg_silent(tg, 0) end      -- (Lua started again: the engine still has the mutes of before)
hooks.on_release("mutesolo", nil, M.clear)      -- (a System Reset)

return M
