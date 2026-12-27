-- Test of the HDMI screen blanked and its system log paged (screen.blank,
-- screenui.lua, CScreenConsole::Blank). Run with the console command
-- "test screenblank".
--
--   1. screen.blank: the framebuffer black once the frames have sent it
--      (the off-screen pixels black too), then nothing drawn or sent while
--      text and log lines change behind it; shown again, all of it back
--      (the pixels match the cells, the text and the log's lines written
--      while blank there). A panels widget is not updated while blank.
--   2. screen.blank_after_ms: blank after that long with no input; a PC
--      key shows it again and still does its action (keypad + : volume up);
--      MIDI from a device shows it again; a menu event does; 0: never.
--   3. The actions: screen_off (MIDI within screenui.GraceMs does not
--      show it again: a MIDI button's release; MIDI after does); screen
--      shows a blank screen and blanks a shown one; screen_on.
--   4. Paging the plain screen's log (pane "log") with Shift+Page Up,
--      Shift+Page Down and Shift+End through a PC keyboard: a page is the
--      pane's rows less one; the mark above it says how far back, and what
--      it covered comes back; the newest lines again after
--      screenui.HoldMs. Page Up alone is still program up.
--   5. A panels log named "log" (as hdmilayout.lua's): its pane "log.log"
--      paged, the mark on its frame's top line; a background redrawn keeps
--      the mark; a relayout of the same place keeps it (SC4), and so does
--      another layout over it, gone again (the help page's), which starts
--      HoldMs again.
--   6. The keys' overlaps: with no log shown, Shift+Page Up and Down
--      change the program (as without Shift), and with no table shown
--      Ctrl+Page Up and Down do nothing; in the
--      menus' list to choose from, Shift+Page Down and Shift+End move it,
--      and in a name typed Shift+End moves the cursor (the log not paged).
-- The hash covers each check's name and result.

local ffi = require "ffi"
local N = require "native"
local T = N.test
local screen = require "screen"
local screenui = require "screenui"
local panels = require "panels"
local sched = require "sched"
local config = require "config"
local actions = require "actions"
local events = require "events"
local hooks = require "hooks"
local midi = require "midi"
local pckeyboard = require "pckeyboard"
local keycodes = require "keycodes"
local synth = require "synth"
local menu = require "menu"
local view = require "menuview"
local hash = require "tests.hash"
local screentest = require "tests.screentest"

local M = {}

local K = keycodes

function M.run(log)
  if not screentest.available(log) then return false end
  local h = hash.new()
  local failed = 0
  local function check(what, got, want)
    local ok = got == want
    h:add(what .. (ok and " ok" or " FAILED"))
    if not ok then
      failed = failed + 1
      log(("FAILED: %s: %s (want %s)"):format(what, tostring(got), tostring(want)))
    end
  end
  local function ok_(what, ok) check(what, ok and true or false, true) end

  local function settled(what)
    screentest.settled(function(ok, text) ok_(text, ok) end, what)
  end
  local function frames(ms) T.md_test_screen_run(ms or 200, 0) end
  -- the tasks due, until fn() or ms pass
  local function waits(fn, ms)
    return screentest.until_(function() sched.run() return fn() end, ms)
  end
  local function line(text) T.md_test_screen_line(3, "", "", text) end   -- (no prefix)
  -- lines fmt:format(i) for i 1 to n, a frame after every 32 (a frame takes
  -- 64 at most)
  local function lines(fmt, n)
    for i = 1, n do
      line(fmt:format(i))
      if i % 32 == 0 then T.md_test_screen_run(50, 0) end
    end
  end

  -- a PC keyboard's key pressed and released, as from a device (midi.keys:
  -- the hook ui.input, then pckeyboard)
  local report = ffi.new("uint8_t[8]")
  local function key(code, mods, release)
    report[0], report[1] = mods or 0, code
    midi.keys(report, 8, "ukbd-test")
    if release == false then return end
    report[0], report[1] = 0, 0
    midi.keys(report, 8, "ukbd-test")
  end

  -- a MIDI button's input (CC 3, an undefined one), from a device
  local cc_msg = ffi.new("uint8_t[3]", 0xB0, 3, 0)
  local function cc(value)
    cc_msg[2] = value
    N.md_midi_inject("umidi1", cc_msg, 3, 0)
    events.drain()
  end
  -- the menu events the keys send, used up (no program changes)
  local event
  local function record(name) event = name return true end
  local function sent(code, mods)
    event = nil
    key(code, mods)
    return event
  end

  local saved = { grace = screenui.GraceMs, hold = screenui.HoldMs,
                  volume = synth.master_volume() }
  local function body()
    -- 1. blank
    local log_pane = screen.pane("log")
    ok_("the plain screen's log pane", log_pane ~= nil)
    screen.text(log_pane.x, log_pane.y - 1, "above the log")
    for i = 1, 5 do line("line " .. i) end
    settled("shown")
    screen.blank(true)
    check("blanked", screen.blanked(), true)
    frames(1000)
    check("the framebuffer black", T.md_test_screen_verify(1), 0)
    ok_("the off-screen pixels black too", T.md_test_screen_verify(0) > 0)
    screen.stats(true)
    screen.text(log_pane.x, log_pane.y - 1, "changed behind")
    for i = 6, 8 do line("line " .. i) end
    frames(500)
    local s = screen.stats()
    ok_("frames go on", s.frames > 0)
    check("no cells drawn while blank", s.cells, 0)
    check("nothing sent out while blank", s.copies, 0)
    check("no scrolls while blank", s.scrolls, 0)
    check("still black", T.md_test_screen_verify(1), 0)
    screen.blank(false)
    check("shown", screen.blanked(), false)
    settled("shown again")
    check("the text written while blank", (screen.background:read(log_pane.x, log_pane.y - 1, 14)),
          "changed behind")
    check("the log's lines while blank", (log_pane:read(0, log_pane.h - 1, 6)), "line 8")
    screen.stats(true)
    screen.blank(true)
    screen.blank(true)
    screen.blank(false)
    screen.blank(false)
    settled("blanked and shown at once")

    local calls = 0
    local shown = panels.show { cols = { { name = "p", widgets = {
      panels.value("n", function() calls = calls + 1 return calls end, { every = 0 }) } } } }
    check("a panel shown", shown, true)
    waits(function() return calls > 2 end, 2000)
    screen.blank(true)
    local before = calls
    waits(function() return false end, 300)
    check("its widget not updated while blank", calls, before)
    screen.blank(false)
    ok_("updated again when shown", waits(function() return calls > before end, 2000))
    panels.stop()
    screen.layout()

    -- 2. after a time with no input
    config.set("screen.blank_after_ms", 300)
    check("the setting applied", screenui.blank_after_ms, 300)
    screenui.input()
    ok_("not at once", not screen.blanked())
    ok_("blank after 300 ms", waits(screen.blanked, 3000))
    local volume = synth.master_volume()
    key(K.KeypadPlus)
    check("a PC key: still blank in its own pass", screen.blanked(), true)
    sched.run()
    check("then shown", screen.blanked(), false)
    ok_("and the key did its action (volume up)", synth.master_volume() > volume)
    ok_("blank again", waits(screen.blanked, 3000))
    local buf = ffi.new("uint8_t[3]", 0x90, 60, 1)
    N.md_midi_inject("umidi1", buf, 3, 0)
    buf[0], buf[2] = 0x80, 0
    N.md_midi_inject("umidi1", buf, 3, 0)
    events.drain()
    ok_("MIDI shows it", waits(function() return not screen.blanked() end, 1000))
    ok_("blank again", waits(screen.blanked, 3000))
    hooks.run("ui.event", "home")
    ok_("a menu event shows it", waits(function() return not screen.blanked() end, 1000))
    config.set("screen.blank_after_ms", 0)
    check("0: never", waits(screen.blanked, 600), false)

    -- 3. the actions
    screenui.GraceMs = 300
    actions.run("screen_off")
    check("screen_off", screen.blanked(), true)
    cc(0)                               -- (a MIDI button's release)
    waits(function() return false end, 150)
    check("MIDI within the grace does not show it", screen.blanked(), true)
    waits(function() return false end, 300)
    cc(0)
    ok_("MIDI after the grace does", waits(function() return not screen.blanked() end, 1000))
    actions.run("screen")
    check("screen: blanks a shown screen", screen.blanked(), true)
    waits(function() return false end, 350)
    hooks.run("ui.input", "control")    -- (a button's input, then its action)
    actions.run("screen")
    check("screen: shows a blank one", screen.blanked(), false)
    sched.run()
    check("and its input leaves it shown", screen.blanked(), false)
    actions.run("screen_off")
    actions.run("screen_on")
    check("screen_on", screen.blanked(), false)

    -- 4. paging the plain screen's log
    T.md_test_screen_clear()
    screen.layout()
    log_pane = screen.pane("log")
    local rows = log_pane.h
    lines("paged %d", 3 * rows)
    frames(400)
    local function last() return ((log_pane:read(0, rows - 1, 12)):gsub("%s+$", "")) end
    local newest = ("paged %d"):format(3 * rows)
    check("following: the newest line", last(), newest)
    local mx = log_pane.x + log_pane.w - #screenui.PagedText:format(rows - 1)
    local function mark() return ((screen.background:read(mx, log_pane.y - 1, 30)):gsub("%s+$", "")) end
    check("no mark", mark(), "")
    key(K.PageUp, K.Shift)
    frames(400)
    check("Shift+Page Up: a page back", last(), ("paged %d"):format(3 * rows - (rows - 1)))
    check("the mark", mark(), screenui.PagedText:format(rows - 1):gsub("%s+$", ""))
    key(K.PageUp, K.Shift)
    frames(400)
    check("again: two pages", last(), ("paged %d"):format(3 * rows - 2 * (rows - 1)))
    key(K.PageDown, K.Shift)
    frames(400)
    check("Shift+Page Down: a page forward", last(), ("paged %d"):format(3 * rows - (rows - 1)))
    key(K.End, K.Shift)
    frames(400)
    check("Shift+End: the newest", last(), newest)
    check("the mark gone", mark(), "")
    line("after")
    frames(400)
    check("following again", last(), "after")
    screenui.HoldMs = 300
    key(K.PageUp, K.Shift)
    ok_("paged", mark() ~= "")
    ok_("following after HoldMs", waits(function() return mark() == "" end, 2000))
    frames(400)
    check("the newest again", last(), "after")
    check("Page Up alone: program up", sent(K.PageUp), "program_up")
    check("and the log not paged", mark(), "")
    key(K.PageUp, K.Shift + K.Ctrl)
    check("Ctrl+Shift+Page Up: not the log's", mark(), "")

    -- 5. a panels log named "log"
    screenui.HoldMs = saved.hold
    T.md_test_screen_clear()
    shown = panels.show { cols = {
      { name = "other", widgets = { panels.log {} } },
      { name = "log", title = "System log", align = "left",
        widgets = { panels.log { level = "notice" } } } } }
    check("panels shown", shown, true)
    local lp = screen.pane("log.log")
    ok_("its pane log.log", lp ~= nil)
    lines("p%d", 2 * lp.h)
    frames(400)
    local top = lp.y - 1
    local frame_before = screen.background:read(lp.x, top, lp.w)
    actions.run("log_page_up")
    local text = screenui.PagedText:format(lp.h - 1)
    check("the mark on its frame", (screen.background:read(lp.x + lp.w - #text, top, #text)), text)
    screen.redraw()
    check("kept when the background is drawn again",
          (screen.background:read(lp.x + lp.w - #text, top, #text)), text)
    actions.run("log_follow")
    check("following: the frame as it was", screen.background:read(lp.x, top, lp.w), frame_before)
    actions.run("log_page_up")
    panels.set_theme("neon")
    lp = screen.pane("log.log")
    check("a relayout, the same place: still paged", lp:back(), lp.h - 1)
    check("and its mark", (screen.background:read(lp.x + lp.w - #text, lp.y - 1, #text)), text)
    actions.run("log_follow")
    check("then following", lp:back(), 0)
    check("the frame without the mark", screen.background:read(lp.x, top, lp.w):find("paged", 1, true),
          nil)
    actions.run("log_page_up")
    local page = panels.overlay()
    check("covered by panels with no log", page:open { name = "cover", title = "Cover" }, true)
    check("no mark on them", screen.background:read(lp.x, top, lp.w):find("paged", 1, true), nil)
    screenui.HoldMs = 300
    check("uncovered", page:close(), true)
    lp = screen.pane("log.log")
    check("still paged", lp:back(), lp.h - 1)
    check("and its mark again", (screen.background:read(lp.x + lp.w - #text, lp.y - 1, #text)), text)
    ok_("following after HoldMs", waits(function() return lp:back() == 0 end, 2000))
    check("the frame without the mark again",
          screen.background:read(lp.x, top, lp.w):find("paged", 1, true), nil)
    screenui.HoldMs = saved.hold
    panels.set_theme(nil)
    screen.layout({})
    local back, why = screenui.page_log(1)
    check("no system log: nil and why", back == nil and why ~= nil, true)

    -- 6. the keys' overlaps
    check("no log: Shift+Page Up is program up", sent(K.PageUp, K.Shift), "program_up")
    check("Shift+Page Down: program down", sent(K.PageDown, K.Shift), "program_down")
    check("no table: Ctrl+Page Up does nothing", sent(K.PageUp, K.Ctrl), nil)
    check("Ctrl+Page Down: nothing", sent(K.PageDown, K.Ctrl), nil)
    shown = panels.show { cols = {
      { size = 40, name = "menu", widgets = { panels.menu() } },
      { name = "log", widgets = { panels.log { level = "notice" } } } } }
    check("the menus and a log shown", shown, true)
    lp = screen.pane("log.log")
    lines("m%d", 2 * lp.h)
    frames(400)
    menu.go("/TG1/Voice")
    key(K.letter "F", K.Ctrl)
    local pk = view.picker
    local at = pk and pk.at
    ok_("a list to choose from", pk ~= nil)
    key(K.PageDown, K.Shift)
    check("Shift+Page Down: the list's", pk and pk.at, at and math.min(at + 10, #pk.matches))
    key(K.End, K.Shift)
    check("Shift+End: the list's end", pk and pk.at, pk and #pk.matches)
    check("the log not paged", lp:back(), 0)
    key(K.Escape)
    check("closed", view.picker, nil)
    local name = synth.voice_name(1)
    synth.set_voice_name(1, "ABCDEFGHIJ")
    menu.go("/TG1/Edit Voice/Name")
    key(K.End, K.Shift)
    local t = menu.text()
    check("a name: Shift+End moves the cursor", t and t.position, 9)
    key(K.Escape)
    synth.set_voice_name(1, name)
    menu.event("home")
    panels.stop()
    screen.layout()
  end

  hooks.on("ui.event", record, { name = "t_screenblank", order = 1000 })
  local ok, err = pcall(screentest.held, body)
  hooks.off("ui.event", record)
  screenui.GraceMs, screenui.HoldMs = saved.grace, saved.hold
  config.set("screen.blank_after_ms", nil)
  screen.blank(false)
  synth.set_master_volume(saved.volume)
  if not ok then
    failed = failed + 1
    log("FAILED: " .. tostring(err))
    h:add("error")
  end
  log(("%d checks failed"):format(failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
