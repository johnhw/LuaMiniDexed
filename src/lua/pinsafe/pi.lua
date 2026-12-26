-- pi.lua: which Pi this is, its power, and the monitor on its HDMI socket, for
-- pinsafe. Only data in and out; the findings are as advice.lua's.
--
--   pi.board(revision)       from the board's revision code: { name = "Pi 4B",
--                            memory (MB), wifi, fast_wifi (5 GHz too), ethernet,
--                            headphones (each true or false) }; nil if not known
--   pi.edid(blocks)          a monitor's own description (its EDID: the 128-byte
--                            blocks, joined): { name, maker, width, height, audio };
--                            nil if it is not one
--   pi.power(low)            the finding on the supply: low = true if its voltage was
--                            too low since the start (md_power_low)
--   pi.display(facts)        the findings on the HDMI screen. facts: cfg; screen =
--                            true if there is a framebuffer; monitor = pi.edid's
--                            (nil: none answered); asked = false if it could not
--                            be asked; socket = 0 or 1 (which HDMI socket, if
--                            known); two = the Pi has two of them
--   pi.sound(cfg, board, failed)   the findings on sound.device and this Pi

local bit = require "bit"

local M = {}

-- By the type in a new-style revision code: { name, Wi-Fi, 5 GHz, Ethernet, headphones }
local Boards = {
  [0x00] = { "Pi A", false, false, false, true }, [0x01] = { "Pi B", false, false, true, true },
  [0x02] = { "Pi A+", false, false, false, true }, [0x03] = { "Pi B+", false, false, true, true },
  [0x04] = { "Pi 2B", false, false, true, true }, [0x08] = { "Pi 3B", true, false, true, true },
  [0x09] = { "Pi Zero", false, false, false, false }, [0x0C] = { "Pi Zero W", true, false, false, false },
  [0x0D] = { "Pi 3B+", true, true, true, true }, [0x0E] = { "Pi 3A+", true, true, false, true },
  [0x11] = { "Pi 4B", true, true, true, true }, [0x12] = { "Pi Zero 2 W", true, false, false, false },
  [0x13] = { "Pi 400", true, true, true, false }, [0x17] = { "Pi 5", true, true, true, false },
  [0x19] = { "Pi 500", true, true, true, false },
}

function M.board(revision)
  if not revision or bit.band(revision, 0x800000) == 0 then return nil end      -- (old-style codes: the first Pis)
  local b = Boards[bit.band(bit.rshift(revision, 4), 0xFF)]
  if not b then return nil end
  return { name = b[1], wifi = b[2], fast_wifi = b[3], ethernet = b[4], headphones = b[5],
           memory = 256 * 2 ^ bit.band(bit.rshift(revision, 20), 7) }
end

function M.edid(data)
  if type(data) ~= "string" or #data < 128 or data:sub(1, 8) ~= "\0\255\255\255\255\255\255\0" then return nil end
  local function at(i) return data:byte(i + 1) or 0 end
  local id = at(8) * 256 + at(9)
  local function letter(shift) return string.char(64 + bit.band(bit.rshift(id, shift), 31)) end
  local m = { maker = letter(10) .. letter(5) .. letter(0), audio = false }
  if at(54) + at(55) > 0 then           -- (its own size: the first timing)
    m.width = at(56) + bit.band(at(58), 0xF0) * 16
    m.height = at(59) + bit.band(at(61), 0xF0) * 16
  end
  for block = 54, 108, 18 do
    if at(block) == 0 and at(block + 1) == 0 and at(block + 3) == 0xFC then
      m.name = data:sub(block + 6, block + 18):match("^[^\n%z]*"):match("^%s*(.-)%s*$")
    end
  end
  -- (the extension for TVs says whether it takes sound)
  if #data >= 256 and at(128) == 2 then m.audio = bit.band(at(131), 0x40) ~= 0
  elseif at(126) > 0 and #data < 256 then m.audio = nil end
  return m
end

function M.power(low)
  if low then
    return { id = "power", level = "bad", area = "Power", told = true,
      text = "the supply's voltage was too low since the start: the Pi slows down, and USB and the SD card may fail",
      short = "the supply is too weak",
      fix = { "Use the Pi's own supply (a Pi 4: 5.1 V, 3 A; a Pi 5: 5 A), not a phone's charger or a computer's socket.",
              "A long or thin USB lead does it too.",
              "Take the displays' and lights' power from a supply of their own, if there are many." } }
  end
  return { id = "power", level = "ok", area = "Power", text = "the supply's voltage is good" }
end

function M.display(facts)
  local list = {}
  local function add(level, text, short, fix, id)
    list[#list + 1] = { id = id or "hdmi", level = level, area = "HDMI", text = text, short = short, fix = fix }
  end
  local cfg, m = facts.cfg, facts.monitor
  if not cfg.screen.enabled then
    add("info", "the screen is off (screen.enabled = false in minidexed.lua)")
  elseif not facts.screen then
    add("info", "no monitor was found at power on", nil, {
      "To use one: plug it in and turn it on first, then the Pi." ..
      (facts.two and " Use the socket next to the USB-C power (HDMI 0)." or ""),
      "It is plugged in, and stays black: add hdmi_force_hotplug=1 to config.txt on the SD card." })
  elseif m then
    add("ok", ("%s%s"):format(m.name and m.name ~= "" and m.name or "a monitor (" .. m.maker .. ")",
      m.width and (", %d x %d"):format(m.width, m.height) or ""))
  elseif facts.asked ~= false then
    add("check", "a picture is made, but no monitor says that it is there", "no monitor answers", {
      "With hdmi_force_hotplug=1 in config.txt that is as it should be while none is plugged in.",
      "Else: another lead, or the monitor's other input." })
  end
  if facts.screen and facts.socket == 1 then
    add("check", "the monitor is in the second socket (HDMI 1), and the sound goes only to the first", "use the other socket",
      { "Use the socket next to the USB-C power (HDMI 0)." }, "hdmi socket")
  end
  if m and m.audio == false and (cfg.sound.device == "hdmi" or cfg.sound.also_hdmi) then
    add(cfg.sound.device == "hdmi" and "bad" or "info", "this monitor takes no sound (it has no speakers, or it is on a DVI "
      .. "adapter)", "it takes no sound", cfg.sound.device == "hdmi" and { "Another output: sound.device = \"i2s\" (a DAC), or "
      .. "\"pwm\" (the Pi's headphone socket), in minidexed.lua." } or nil, "hdmi sound")
  end
  return list
end

function M.sound(cfg, board, failed)
  if failed then
    return { id = "sound", level = "bad", area = "Sound", told = true, text = ("the sound device (sound.device = \"%s\") did not start: no "
      .. "sound"):format(cfg.sound.device), short = "it did not start",
      fix = { cfg.sound.device == "i2s" and "A DAC with an address of its own on I2C (sound.dac_i2c_address) did not answer: "
        .. "its wires to GPIO 2 (pin 3) and GPIO 3 (pin 5); or take that setting out."
        or cfg.sound.device == "hdmi" and "The monitor must be on, and plugged in, before the Pi." or "Try another sound.device." } }
  elseif cfg.sound.device == "pwm" and board and not board.headphones then
    return { id = "sound", level = "bad", area = "Sound", text = ("a %s has no headphone socket, and the settings use it")
      :format(board.name), short = "no headphone socket",
      fix = { "sound.device = \"i2s\" (a DAC) or \"hdmi\" (a monitor's speakers) in minidexed.lua." } }
  elseif cfg.sound.device == "null" then
    return { id = "sound", level = "bad", area = "Sound", text = "sound.device is \"null\": no sound", short = "it is off",
      fix = { "sound.device = \"i2s\", \"pwm\" or \"hdmi\" in minidexed.lua." } }
  end
end

return M
