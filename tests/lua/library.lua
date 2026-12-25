-- Test of the library of voices (lua/library.lua, menu/library.lua) on the card, in the menus and on
-- the screen; what it finds in which files, the host test library says. Run with the console
-- command "test library".
--
--   1. The menus: Reading, then the folders and files; a file opened changes nothing; a step
--      plays, and is undone; Select keeps the voice; the next TG's own.
--   2. Find: text typed with the encoder, then the voices found.
--   3. The screen: Ctrl+F in the library searches all of it; an arrow plays what it is on;
--      with no text, the list's own items; Esc.
--   4. Kept: by the menus, the action and the console, each once, in the favourites.
--   5. A change on the card: read again. A folder that is not there.
-- The hash covers each check's name and result.

local N = require "native"
local menu = require "menu"
local view = require "menuview"
local keys = require "menukeys"
local actions = require "actions"
local hooks = require "hooks"
local lfs = require "lfs"
local sched = require "sched"
local screen = require "screen"
local panels = require "panels"
local performance = require "performance"
local voices = require "voices"
local S = require "synth"
local K = require "keycodes"
local hash = require "tests.hash"
local screentest = require "tests.screentest"

local M = {}

M.Dir = "SD:/test/library"

function M.run(log)
  local h = hash.new()
  local count, failed = 0, 0
  local function check(name, got, want)
    count = count + 1
    if got ~= want then
      failed = failed + 1
      log(("FAILED %s: got %s, want %s"):format(name, tostring(got), tostring(want)))
    end
    h:add(name):add(tostring(got))
  end
  local source = require "dx7library"
  local real, real_dir = source.dir, voices.Dir
  source.dir = M.Dir
  local L = S.library()
  hooks.run("file.changed", M.Dir .. "/x", "write")     -- (whatever was read before: not this)
  local before = S.voice_copy(1)
  local bank, voice = S.get(1, "bank"), S.get(1, "voice")

  local function read()
    local limit = N.md_clock_us() + 30e6
    while not L.ready() and N.md_clock_us() < limit do
      N.md_watchdog_kick()
      sched.run()
    end
    local stop = N.md_clock_us() + 400e3        -- (the menu's own look at how far it is)
    while N.md_clock_us() < stop do N.md_watchdog_kick() sched.run() end
    return L.ready()
  end
  local function items()
    local t = {}
    for _, it in ipairs(menu.list().items) do t[#t + 1] = it.name end
    return table.concat(t, ",")
  end
  local function lines()
    local a, b, c = menu.shown_text()
    return ("%s|%s|%s"):format(a, b, c)
  end
  local function name(tg) return (S.voice_name(tg):gsub("%s+$", "")) end
  local function at(want)               -- the highlight to an item of that name
    menu.dismiss()
    for _ = 1, 100 do
      if menu.current().name == want then return true end
      menu.event("up")
    end
    return false
  end

  -- 1. the menus
  menu.go("/TG1/Library")
  check("opened: being read", items():match("^Reading: %d+%%$") ~= nil, true)
  menu.event("select")
  check("nothing in that", menu.path(), "/TG1/Library")
  check("read", read(), true)
  check("its items", items(), "Find,Keep,Brass,Damaged,Pack,Stored,Bank 2,Bank 10,odd,short,singles,two")
  check("the voices", L.count(), 450)
  local was = name(1)
  check("to a zip's folder", at "Pack", true)
  menu.event("select")
  check("in it", items(), "A,B")
  menu.event("select")
  check("in that", items(), "one,three")
  menu.event("select")
  check("a file", lines(), "TG1|one|32 voices")
  check("its path", menu.path(), "/TG1/Library/Pack/A/one")
  check("nothing played yet", name(1), was)
  menu.undo_clear()
  menu.event("up")
  check("a step", name(1), "SOUND 2000")
  check("on the display", lines(), "TG1|1/32|SOUND 2000")
  menu.event("up")
  check("another", name(1), "SOUND 2001")
  menu.event("down") menu.event("down")
  check("held at the first", name(1), "SOUND 2000")
  check("undone", menu.undo() and name(1), was)
  check("done again", menu.redo() and name(1), "SOUND 2000")
  menu.event("press_up")
  check("the next TG's", lines(), "TG2|one|32 voices")
  menu.event("press_down")
  check("and back", lines(), "TG1|1/32|SOUND 2000")
  menu.event("back") menu.event("back") menu.event("back")
  check("back to it", menu.path(), "/TG1/Library")
  at "odd"
  menu.event("select")
  check("blank places passed over", lines(), "TG1|odd|30 voices")
  menu.event("down")
  check("the last", name(1), "ODD 31")
  menu.event("back")

  -- 2. find
  menu.go("/TG1/Library/Find")
  check("find", items(), "Text,Found")
  menu.event("select")
  local t = menu.text()
  check("a text", t and t.size, 16)
  menu.event("up")
  check("steps to a name's characters", menu.text().text:sub(1, 1), "-")
  menu.set_text("sound 70", 0)
  menu.event("select")
  check("looked for", lines(), "Library|sound 70|12 voices")
  menu.dismiss()
  check("and the voices next", menu.current().name, "Found")
  menu.event("select")
  check("found", lines(), "TG1|sound 70|12 voices")
  menu.event("up")
  check("heard", name(1), "SOUND 2070")
  menu.event("home")

  -- 4. kept (before the screen: there may be none)
  menu.go("/TG1/Library/Bank 10")
  menu.event("up") menu.event("up")
  local favourites = 0
  local function kept(what, tg)
    local a, b, c = menu.message_text()
    menu.dismiss()
    check(what .. ": said", ("%s|%s|%s"):format(a, b, (tostring(c):gsub("^%d+", "BANK"))),
          ("TG%d|%s|BANK:%s"):format(tg, "Kept", tostring(c):match(":(.*)$")))
    favourites = S.get(tg, "bank")
    check(what .. ": the TG has it from there", S.bank_voice_name(S.get(tg, "bank"), S.get(tg, "voice")), S.voice_name(tg))
  end
  menu.event("select")
  kept("select", 1)
  check("in the favourites", S.bank_name(favourites), "Favourites")
  local first = favourites
  menu.event("select")
  check("only once", (select(2, menu.message_text())), "Kept already")
  menu.dismiss()
  L.play(2, L.find("single b")[1])
  actions.run "voice_keep:2"
  kept("the action", 2)
  check("the next place", S.get(2, "voice"), S.get(1, "voice") + 1)
  check("the same bank", favourites, first)
  menu.go("/TG2/Edit Voice/Keep")
  check("its own item", lines(), "TG2|Select: keep|SINGLE B  ")
  menu.event("select")
  check("kept already", (select(2, menu.message_text())), "Kept already")
  menu.dismiss()
  S.set_wave(1, 1, "W5")
  local _, place = S.keep_voice(1)
  S.load_bank_voice(3, first, place)
  check("with its waves", S.wave(3, 1), "W5")
  check("a list to choose from has it", (function()
    for _, b in ipairs(S.bank_numbers()) do if b == first then return true end end
  end)(), true)

  -- 3. the screen
  if screen.stats().available ~= 0 then
    local slow_ms = panels.SlowMs
    panels.SlowMs = 1000
    screentest.held(function()
      local function key(code, mods) return keys.key(code, mods or 0) end
      panels.show { cols = { { size = 60, name = "menu", widgets = { panels.menu() } }, { name = "rest" } } }
      menu.go("/TG1/Library/Brass")
      key(K.letter "F", K.Ctrl)
      local pk = view.picker
      check("ctrl+f: the list's own", pk and table.concat(pk.names, ","), "deep,loud")
      screentest.typed(key, "loud 1")
      check("typed: all of the library's", pk and #pk.names, 13)
      check("how many", pk.title, "Library: 13")
      check("where from", pk.names[1], "LOUD 1      loud, Brass")
      local now = name(1)
      check("not heard yet", now ~= "LOUD 1", true)
      key(K.Down)
      check("an arrow: heard", name(1), "LOUD 1")
      key(K.Down)
      check("the next", name(1), "LOUD 10")
      for _ = 1, 6 do key(K.Backspace) end
      check("no text: the list's own again", table.concat(pk.names, ","), "deep,loud")
      screentest.typed(key, "zzz")
      check("none", #pk.matches, 0)
      key(K.Down)
      check("nothing played", name(1), "LOUD 10")
      key(K.Escape)
      check("closed", view.picker, nil)
      menu.go("/TG1/Library/Brass/loud")
      panels.update(1)
      key(K.letter "F", K.Ctrl)
      pk = view.picker
      check("a file's voices", pk and #pk.names, 32)
      check("the one now", pk and pk.names[pk.current], "LOUD 10")
      key(K.Down)
      check("down: the next", name(1), "LOUD 11")
      key(K.Enter)
      check("chosen", view.picker == nil and name(1), "LOUD 11")
    end)
    panels.SlowMs = slow_ms
  end

  -- 5. changes
  menu.event("home")
  hooks.run("file.changed", "SD:/sysex/voice/000001_x.syx", "write")
  check("another folder's change", L.ready(), true)
  hooks.run("file.changed", M.Dir .. "/Bank 2.syx", "write")
  check("one of its own: seen when it is next opened", L.ready(), true)
  menu.go("/TG1/Library")
  check("read again as it is opened", items():match("^Reading") ~= nil and not L.ready(), true)
  hooks.run("file.changed", M.Dir .. "/Bank 2.syx", "write")
  check("another change as it is read: it is there all the same", read() and items():match("^Find,Keep,Brass") ~= nil, true)
  menu.event("home")
  source.dir = "SD:/nowhere"
  hooks.run("file.changed", "SD:/nowhere/x.syx", "write")
  menu.go("/TG1/Library")
  read()
  check("none there", items(), "Find,Keep,No voices in it")
  menu.event("home")

  -- as it was: the favourites gone
  source.dir = real
  hooks.run("file.changed", real .. "/x", "write")
  local files = voices.numbers and require("dx7").banks().numbers()
  check("the banks listed", type(files), "table")
  for file in lfs.dir(real_dir) do
    if file:find("_Favourites", 1, true) then os.remove(real_dir .. "/" .. file) end
  end
  S.set(1, "bank", bank)
  S.set(1, "voice", voice)
  S.voice_paste(1, before)
  performance.reload()
  log(("%d checks, %d failed"):format(count, failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
