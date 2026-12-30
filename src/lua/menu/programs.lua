-- menu/programs.lua: the program changes that come in over MIDI for the TGs, as the menus have them: a step
-- to undo, those less than menu.UndoRun after one another as one (a layer's TGs, a DAW's sixteen
-- channels), and said on the display.
--
--   programs.install(M, steps, say)   takes midi.program (midi.lua), and adds to the menus M.programs(),
--                            which M.tick runs. steps (menu.lua's undo): .top() the last step, .busy() whether a
--                            performance is loading, .joined() what could be redone is gone, .keep(kind, n) the
--                            last n - 1 of a kind stay, .changed(before, kind, capture, apply, path), .sounds(list) puts sounds back;
--                            say(menu, param, value): a message that waits for whoever is at the keys
--
-- As one comes, only the sound before it is kept (some 20 us on a Pi 4); the rest is done in the tick. Of these steps
-- the last M.ProgramSteps are kept: a song may send them all night.

local S = require "synth"
local midi = require "midi"
local sched = require "sched"
local util = require "util"

local P = {}

local function sounds_of(list)
  return function()
    local now = {}
    for i, x in ipairs(list) do now[i] = { x[1], S.sound(x[1]) } end
    return now
  end
end

function P.install(M, steps, say)
  M.ProgramSteps = 20
  local came = {}                       -- { tg, synth.sound(tg) } each, a TG's first

  function midi.program(tg, program)
    local seen = steps.busy()           -- (a performance is loading: not the menus' to put back)
    for _, x in ipairs(came) do seen = seen or x[1] == tg end
    if not seen and S.is_tg(tg) then came[#came + 1] = { tg, S.sound(tg) } end
    S.program_change(tg, program)
  end

  function M.programs()
    if not came[1] then return end
    local list = {}
    for _, x in ipairs(came) do
      if not util.same(x[2], S.sound(x[1])) then list[#list + 1] = x end
    end
    came = {}
    local first, names = list[1], {}
    if not first then return end
    local now, top = sched.now(), steps.top()
    if top and top.kind == "programs" and (now - top.t) / 1000 < M.UndoRun then
      local has = {}
      for _, x in ipairs(top.before) do has[x[1]] = true end
      for _, x in ipairs(list) do
        if not has[x[1]] then top.before[#top.before + 1] = x end
      end
      top.t = now
      steps.joined()
    else
      steps.keep("programs", M.ProgramSteps)
      steps.changed(list, "programs", sounds_of(list), steps.sounds, ("tg%d.voice"):format(first[1]))
    end
    for _, x in ipairs(list) do
      local name = S.voice_name(x[1])
      if name ~= names[#names] then names[#names + 1] = name end
    end
    say(#list == 1 and "TG" .. first[1] or #list .. " TGs", "Program", names[2] and #names .. " voices" or names[1])
  end
end

return P
