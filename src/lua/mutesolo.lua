-- mutesolo.lua: a TG muted, or soloed, while playing: to hear one layer of four, or to drop a part out and bring it back.
--
--   mutesolo.mute(tg, on)        tg is silent, or not; mutesolo.solo(tg, on): only the soloed TGs are
--                                heard, or not. on nil: the other way round. Returns on
--   mutesolo.muted(tg), mutesolo.soloed(tg)
--   mutesolo.silent(tg)          is it not heard: muted, or others are soloed and it is not
--   mutesolo.clear()             every TG is heard (as a performance is loaded, and at a System Reset)
--   mutesolo.solo_off()          no TG is soloed; those muted stay so
--   mutesolo.mark(menu)          the display's title with the mark of it (display.lua): "M:TG2" (not heard),
--                                "S:TG2" (soloed), where no TG is named "Solo" or "TG Mute"; nil: none
--
-- It is no setting: never saved, and the volume stays as it is, so that a route or a curve that moves it goes on. The
-- engine takes it with the volume (CSynthEngine::TGGain): it fades over a block, and what the reverb and the delay hold rings
-- out. A TG that is silent takes as much of the processor as before: its notes go on, and are there when it is back.
--
-- The menus: Mute/Solo in a TG's. The actions: tg_mute:N, tg_solo:N, solo_off (actions.lua).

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
function M.solo(tg, on) return set(soloed, tg, on) end

function M.solo_off()
  soloed = {}
  tell()
end

function M.clear()
  if not next(muted) and not next(soloed) then return end
  muted, soloed = {}, {}
  tell()
end

function M.mark(menu)
  local any = next(soloed) and "Solo" or next(muted) and "TG Mute"
  if not any then return nil end
  local tg = tonumber(display.is_part(menu) and menu:match("TG(%d+)"))
  if not tg then return not display.is_part(menu) and any or nil end
  if M.silent(tg) then return display.marked("Muted", menu) end
  return soloed[tg] and display.marked("Solo", menu) or nil
end

-- The menus' item: On, Muted or Solo, a place in this list
M.Ways = { "On", "Muted", "Solo" }
function M.way(tg) return soloed[tg] and "Solo" or muted[tg] and "Muted" or "On" end
function M.set_way(tg, way)
  muted[tg], soloed[tg] = way == "Muted" or nil, way == "Solo" or nil
  tell()
end

display.mark_title = M.mark
hooks.on_release("mutesolo", nil, M.clear)      -- (a System Reset)

return M
