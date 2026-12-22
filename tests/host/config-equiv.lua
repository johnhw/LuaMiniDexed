-- See config-equiv.sh. Arguments: the repository, the work directory
local repo, work = arg[1], arg[2]

-- The old loader and its parser
package.path = work .. "/old/?.lua"
local old = require "config"
local properties = require "properties"
local old_settings = {}
for _, s in ipairs(old.settings) do old_settings[s[1]] = s end
package.loaded.config, package.loaded.properties = nil, nil

-- The new one
package.path = repo .. "/src/lua/?.lua"
local new = require "config"
new.BoardDir = repo .. "/hwconfig/"
local new_print = print
print = function() end          -- the loaders' log lines

local platforms = {
  { Model = 4, MinToneGenerators = 8, AllToneGenerators = 16, DefToneGenerators = 16,
    MaxNotes = 32, DefaultNotes = 32, MultiCore = true },
  { Model = 3, MinToneGenerators = 8, AllToneGenerators = 8, DefToneGenerators = 8,
    MaxNotes = 16, DefaultNotes = 16, MultiCore = false },
}

local function text(v)
  if type(v) == "table" then return table.concat(v, ".") end
  return tostring(v)
end

local files = {}
for name in io.popen("cd " .. work .. "/ini && ls *.ini hw/*.ini"):lines() do
  files[#files + 1] = name:match("^(.*)%.ini$")
end

-- Settings a hardware override sets that the old customize.sh dropped
local dropped = {}
for line in io.popen("cd " .. work .. "/hwold/hwconfig && grep -H -o '^[A-Za-z0-9]*=' *.override"):lines() do
  local file, key = line:match("^(.-)%.override:(%w+)=$")
  local name = "hw/minidexed_" .. file
  local f = io.open(work .. "/ini/" .. name .. ".ini", "rb")
  local text = f:read("*a")
  f:close()
  if not text:find("\n" .. key .. "=") then
    dropped[name] = dropped[name] or {}
    dropped[name][key] = true
    dropped[name][key .. "In"], dropped[name][key .. "Out"] = true, true
  end
end
local fixed = 0
-- The settings' old names (tools/ini2lua.py INI_NAMES): name -> path, and
-- the new settings as a flat table of those names, as the old loader gave
-- them (the controls are compared below)
local ini_names = dofile(work .. "/names.lua")
local name_of = {}
for name, path in pairs(ini_names) do
  if name ~= "LuaWatchdogTakeover" then name_of[path] = name end
end
local Engines = { msfa = 0, mki = 1, opl = 2 }  -- as the old loader numbered them
-- The old system CC maps (the new settings list their CCs)
local SystemCCMaps = {
  { 16, 17, 18, 19, 80, 81, 82, 83 }, { 20, 21, 22, 23, 24, 25, 26, 27 },
  { 52, 53, 54, 55, 56, 57, 58, 59 }, { 102, 103, 104, 105, 106, 107, 108, 109 },
  { 110, 111, 112, 113, 114, 115, 116, 117 }, { 3, 9, 14, 15, 28, 29, 30, 31 },
  { 35, 41, 46, 47, 60, 61, 62, 63 },
}
-- The system CC map whose CCs the CC map (midi.cc) gives this setting of
-- TG by TG (where another entry has a CC, it took it before, too), or 0
local function map_number(cc, name)
  for i, m in ipairs(SystemCCMaps) do
    local any, all = false, true
    for tg, n in ipairs(m) do
      local mine = cc[n] == ("tg%d.%s"):format(tg, name)
      any = any or mine
      all = all and (mine or (cc[n] ~= nil and not tostring(cc[n]):match("^tg%d+%.")))
    end
    if any and all then return i end
  end
  return 0
end
local Buttons = { { "Prev", "down" }, { "Next", "up" }, { "Back", "back" },
  { "Select", "select" }, { "Home", "home" }, { "PgmUp", "program_up" },
  { "PgmDown", "program_down" }, { "BankUp", "bank_up" }, { "BankDown", "bank_down" },
  { "TGUp", "tg_up" }, { "TGDown", "tg_down" } }
local row_of = {}
for _, e in ipairs(new.schema) do row_of[name_of[e[1]] or e[1]] = e end
-- An old value in the new form: 0 (SPIBus 255) is none, channels are
-- 1-16, "omni" or "off", numbers are kept to the new ranges
local function to_new(name, v)
  local e = row_of[name]
  if name:match("^MIDISystemCC") then   -- a map that is not one: none
    return type(v) == "number" and v >= 1 and v <= #SystemCCMaps and v or 0
  end
  if name == "MIDIGlobalExpression" then        -- CC 11 is every TG's (any channel)
    return type(v) == "number" and v >= 1 and v <= 16
  end
  if e and e[2] == "choice" and name ~= "EngineType" then       -- not one: the default
    -- (the engine is compared as the old loader numbered it)
    local c = type(v) == "string" and v:lower() or v
    for _, x in ipairs(e.choices) do if x == c then return c end end
    return e[3]
  end
  if type(v) ~= "number" or not e then return v end
  if e[2] == "pin" then return v ~= 0 and (v <= 53 and v or e[3]) or nil end
  if e[2] == "i2c" then return v ~= 0 and v >= 3 and v <= 0x77 and v or e[3] end
  if e[2] == "channel" then
    local omni = not e.channels
    if v == 0 or (v > 16 and not omni) then return "off" end
    return v <= 16 and v or "omni"
  end
  if e[1] == "spi.bus" and v == 255 then return nil end
  if e.min then v = math.max(e.min, v) end
  if e.max then v = math.min(e.max, v) end
  return v
end
local function flat(c)
  local t = {}
  for _, e in ipairs(new.schema) do
    local v = c
    for part in e[1]:gmatch("[%w_]+") do v = v[part] end
    t[name_of[e[1]] or e[1]] = v
  end
  t.EngineType = Engines[t.EngineType]
  local thru = t["midi.thru"]
  t.MIDIThruIn, t.MIDIThruOut = thru[1] and thru[1].from or "", thru[1] and thru[1].to or ""
  t.MIDIThru2In, t.MIDIThru2Out = thru[2] and thru[2].from or "", thru[2] and thru[2].to or ""
  local cc = t["midi.cc"]
  t.MIDISystemCCVol, t.MIDISystemCCPan = map_number(cc, "volume"), map_number(cc, "pan")
  t.MIDISystemCCDetune = map_number(cc, "detune")
  t.MIDIGlobalExpression = cc[11] == "all.expression"
  -- the MIDI buttons: the actions, in the old buttons' order
  t.MIDIButtons = {}
  for _, b in ipairs(Buttons) do
    for n = 0, 119 do
      if cc[n] == "action:" .. b[2] then t.MIDIButtons[#t.MIDIButtons + 1] = { cc = n, click = b[2] } end
    end
  end
  t["midi.thru"], t["midi.cc"], t.modules, t.board = nil, nil, nil, nil -- (board: what it gives is compared)
  t.USBGadgetMode = t.USBGadget
  return t
end
-- Settings added after the old loader (the new schema's that it lacks):
-- the new loader must give the file's value, or the default
local added = {}
local renamed_to = { LuaLateNote = true }
for _, e in ipairs(new.schema) do
  local name = name_of[e[1]] or e[1]
  if not old_settings[name] and not renamed_to[name] then added[name] = e[3] end
end
local new_count = 0

-- The old buttons, MIDI buttons and encoder are controls now: what the old
-- settings o give (as tools/ini2lua.py converts them, written again here)
local Triggers = { click = "click", doubleclick = "double_click", longpress = "long_press" }
local Resolutions = { [4] = "full", [2] = "half", [1] = "quarter" }
local legacy = { EncoderEnabled = true, EncoderPinClock = true, EncoderPinData = true,
  EncoderRebootHold = true, EncoderResolution = true, EncoderDetents = true,
  ButtonPinShortcut = true, ControlEncoders = true, ControlButtons = true, MIDIButtons = true }
for _, b in ipairs(Buttons) do
  legacy["ButtonPin" .. b[1]], legacy["ButtonAction" .. b[1]] = true, true
  legacy["MIDIButton" .. b[1]] = true
end
-- (pins and CCs that cannot be one never worked: none)
local function pin_ok(p) return p >= 1 and p <= 53 end
local function controls(o)
  local pins, order = {}, {}
  for _, b in ipairs(Buttons) do
    local pin, t = o["ButtonPin" .. b[1]] or 0, Triggers[o["ButtonAction" .. b[1]] or ""]
    if pin_ok(pin) and t then
      if not pins[pin] then pins[pin] = {}; order[#order + 1] = pin end
      pins[pin][t] = b[2]
    end
  end
  local encoders = {}
  local clock, data = o.EncoderPinClock, o.EncoderPinData
  if (o.EncoderEnabled == true or o.EncoderEnabled == 1) and pin_ok(clock) and pin_ok(data)
     and clock ~= data then
    local e = { clock = clock, data = data, turn = "menu" }
    local sw = o.ButtonPinShortcut or 0
    if pin_ok(sw) and sw ~= clock and sw ~= data then
      e.switch, e.press_turn = sw, "menu_press"
      for t, a in pairs(pins[sw] or {}) do e[t] = a end
      pins[sw] = nil
      if (o.EncoderRebootHold or 0) ~= 0 then
        e.hold, e.hold_time = "reboot", o.EncoderRebootHold * 1000
      end
    end
    local r = o.EncoderResolution or Resolutions[o.EncoderDetents]
    if r ~= "full" then e.resolution = r end
    encoders[1] = e
  end
  local buttons = {}
  table.sort(order)
  for _, pin in ipairs(order) do
    if pins[pin] then
      local b = { pin = pin }
      for t, a in pairs(pins[pin]) do b[t] = a end
      buttons[#buttons + 1] = b
    end
  end
  local midi = {}
  for _, b in ipairs(Buttons) do
    local cc = o["MIDIButton" .. b[1]] or 0
    if cc >= 1 and cc <= 119 then midi[#midi + 1] = { cc = cc, click = b[2] } end       -- (120-127: channel mode)
  end
  return { ControlEncoders = encoders, ControlButtons = buttons, MIDIButtons = midi }
end
local function serial(v)
  if type(v) ~= "table" then return tostring(v) end
  local keys = {}
  for k in pairs(v) do keys[#keys + 1] = k end
  table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
  local parts = {}
  for _, k in ipairs(keys) do parts[#parts + 1] = tostring(k) .. "=" .. serial(v[k]) end
  return "{" .. table.concat(parts, ",") .. "}"
end

local failed, same, allowed = 0, 0, 0
-- defaults changed since on purpose (5839a15: tuned by ear on the Pi):
-- the files made from the new defaults (zz-defaults, hw/) have the new value
-- and no display (display.type) unless the settings name one
local retuned = { MasterVolume = 27, ["display.type"] = "none" }
-- settings since renamed (tools/ini2lua.py RENAMED): old name, new name
local renamed = { LuaWatchdogTakeover = "LuaLateNote" }
local new_name = {}
for old_name, nn in pairs(renamed) do new_name[nn] = old_name end
for _, pf in ipairs(platforms) do
  for _, f in ipairs(files) do
    local ini = work .. "/ini/" .. f .. ".ini"
    local o = old.load(ini, pf)
    -- The old display switches are display.type: LCDEnabled turned
    -- any display on, an SSD1306 address (else ST7789Enabled) chose it
    local function on(v) return v == true or (type(v) == "number" and v ~= 0) end
    o["display.type"] = not on(o.LCDEnabled) and "none"
      or (o.SSD1306LCDI2CAddress or 0) ~= 0 and "ssd1306"
      or on(o.ST7789Enabled) and "st7789" or "hd44780"
    o.LCDEnabled, o.ST7789Enabled = nil, nil
    local n = flat(new.load(work .. "/lua/" .. f .. ".lua", pf))
    -- (ToneGenerators and Polyphony are checked against the Pi, which
    -- the porting script cannot know: the default, as before)
    local warnings = {}
    for _, w in ipairs(new.warnings) do
      -- (a chunk size not of whole blocks is rounded, with a warning:
      -- intended, counted below)
      -- (and quad_dac_8chan is only a Pi 5's: dropped with a warning, below;
      -- a hostname over DHCP's 30 characters is cut, with a warning, and
      -- one with characters a DNS label has not is mended, with a warning)
      if not w:match("^engine%.") and not w:match("^sound%.chunk_size: %d+ is not a multiple")
         and not (pf.Model ~= 5 and w:match("^sound%.quad_dac_8chan: only a Pi 5 has it"))
         and not w:match("^network%.hostname: .* is not a string of 30 characters at most")
         and not w:match("^network%.hostname: .* has characters a name on the network cannot") then
        warnings[#warnings + 1] = w
      end
    end
    if new.error or #warnings > 0 then
      new_print(("%s: the conversion gives %s"):format(f,
        new.error or table.concat(warnings, "; ")))
      failed = failed + 1
    end
    local raw = properties.load(ini).props
    local keys = {}
    for k in pairs(o) do keys[k] = true end
    for k in pairs(n) do keys[new_name[k] or k] = true end
    -- (an empty number is not set: its default, as below)
    local o2, empty = {}, false
    for k, v in pairs(o) do o2[k] = v end
    for k in pairs(legacy) do
      local s = old_settings[k]
      if raw[k] == "" and s and (s[2] == "number" or s[2] == "bool") then
        o2[k], empty = s[3], true
        if s[2] == "bool" then o2[k] = s[3] ~= 0 end
      end
    end
    local want_controls, as_before = controls(o2), controls(o)
    for k, want in pairs(want_controls) do
      if serial(want) == serial(n[k]) then
        if empty and serial(as_before[k]) ~= serial(n[k]) then
          allowed = allowed + 1
        else
          same = same + 1
        end
      else
        failed = failed + 1
        new_print(("%s: %s: old settings give %s, new %s"):format(f, k, serial(want), serial(n[k])))
      end
    end
    for k in pairs(keys) do if legacy[k] then keys[k] = nil end end
    for k in pairs(keys) do
      local want, got = to_new(k, o[k]), n[renamed[k] or k]
      local why = nil
      local s = old_settings[k]
      if raw[k] == "" and (k == "Polyphony" or k == "ChunkSize"
         or (s and (s[2] == "number" or s[2] == "bool"))) then
        why = "empty: not set"
        if s then want = to_new(k, s[3]); if s[2] == "bool" then want = want ~= 0 end end
      end
      if k == "MIDIButtonNotes" then want = want ~= 0 end
      local added_want = added[k]
      local r = tonumber(raw[k])
      if r and type(added_want) == "boolean" then added_want = r ~= 0
      elseif r and type(added_want) == "number" then added_want = r end -- else: the default
      -- (sound.also_hdmi unset: on with the screen, beside a stereo pwm or
      -- i2s device, on a Pi with more than one core that is not a Pi 5)
      if k == "sound.also_hdmi" and r == nil then
        local device = n.SoundDevice
        added_want = n["screen.enabled"] == true and device ~= "hdmi" and device ~= "null"
          and not n.QuadDAC8Chan and pf.MultiCore == true and pf.Model ~= 5
      end
      if o[k] == nil and added_want ~= nil and text(got) == text(added_want) then
        new_count = new_count + 1
      elseif text(want) ~= text(got) and dropped[f] and dropped[f][k] then
        fixed = fixed + 1
        new_print(("%s: %s: old %s, now %s (the override's value)"):format(f, k, text(want), text(got)))
      elseif text(want) ~= text(got) then
        if why and (k == "Polyphony" or k == "ChunkSize") then
          allowed = allowed + 1
        elseif pf.Model ~= 5 and o.QuadDAC8Chan == true and n.QuadDAC8Chan == false
               and (k == "QuadDAC8Chan" or k == "ChunkSize") then
          allowed = allowed + 1         -- only a Pi 5 has the 8 channels (config.lua)
        elseif k == "NetworkHostname" and type(want) == "string"
               and (got == want:gsub("%.local$", ""):gsub("[^%w%-]", "-")
                    or (want == "" and got == "MiniDexed")) then
          allowed = allowed + 1         -- a DNS label (config.lua, D-O11)
        elseif k == "ToneGenerators" and f:match("QuadDAC") and got == 8 then
          allowed = allowed + 1         -- the board's 8 TGs, one a channel (DOC-D4)
        elseif k == "SSD1306LCDWidth" and (got == 128 or got == 132) then
          allowed = allowed + 1         -- the widths the driver has (configschema, D11)
        elseif k == "NetworkHostname" and #want > 30 and got == want:sub(1, 30) then
          allowed = allowed + 1         -- cut to DHCP's 30 characters (config.lua)
        elseif k == "ChunkSize" and tonumber(want) and tonumber(got) and got % 64 == 0
               and math.abs(got - want) <= 384 then
          allowed = allowed + 1         -- rounded to whole blocks (config.lua)
        elseif retuned[k] ~= nil and (f == "zz-defaults" or f:match("^hw/"))
               and text(got) == text(retuned[k]) then
          allowed = allowed + 1
        else
          failed = failed + 1
          new_print(("%s: %s: old %s, new %s"):format(f, k, text(o[k]), text(got)))
        end
      elseif why and text(o[k]) ~= text(got) then
        allowed = allowed + 1
      else
        same = same + 1
      end
    end
  end
end
new_print(("%d files x %d platforms: %d settings the same, %d changed as intended (empty numbers, retuned defaults, chunk sizes rounded), %d override values applied, %d new settings as expected, %d different")
  :format(#files, #platforms, same, allowed, fixed, new_count, failed))
os.exit(failed == 0 and 0 or 1)
