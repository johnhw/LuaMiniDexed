#!/usr/bin/env python3
#
# ini2lua.py: converts the ini files of older MiniDexed versions to the Lua
# files this version reads (Step 11, notes/devplan.md).
#
#   minidexed.ini               -> minidexed.lua         (settings)
#   performance.ini             -> performance.lua       (default performance)
#   performance/NNN_Bank/NNNNNN_Name.ini -> ...Name.lua  (performances)
#
# Usage:
#   ini2lua.py sd DIR [--force]
#       converts a whole SD card (or a copy of one) in place: the settings,
#       the default performance and every performance bank. The ini files
#       stay (this version ignores them); a Lua file that exists already is
#       kept unless --force.
#   ini2lua.py config [INI] [-o OUT] [--defaults] [--set KEY=VALUE]... [--set-file FILE]...
#       one settings file. Without INI and --defaults, from stdin.
#       --defaults: start from this version's defaults (what
#       src/config/minidexed.lua holds) rather than from the old ones; then INI,
#       the files and the --set values change only the settings they name.
#       (src/config/minidexed.lua is "ini2lua.py config --defaults".) A KEY may
#       be a setting's path in minidexed.lua, its VALUE then Lua: --set
#       'controls.encoders={}'.
#   ini2lua.py performance IN [-o OUT] [--doc]
#       one performance file, or (IN a directory) every *.ini under it,
#       each to a .lua file next to it. --doc: with comments on every
#       setting (as src/config/performance.lua has them).
#
# The values are read exactly as the old versions read them (Circle's
# property parser, strtoul numbers, the old defaults for what a file leaves
# out), so a converted file gives the same settings, except:
#   - an empty number ("SPIBus=") is not set, as the comments in the old
#     minidexed.ini meant (they read it as 0: an SPI bus was opened);
#   - the buttons, MIDI buttons and the rotary encoder (ButtonPin*,
#     ButtonAction*, MIDIButton*, Encoder*) are controls (controls.encoders,
#     .buttons, and the actions of midi.cc), their triggers bound to the
#     menu actions;
#   - the system CC maps (MIDISystemCC*) are midi.cc entries ("tg1.volume"),
#     and the expression channel (MIDIGlobalExpression) is CC 11 set to
#     "all.expression" (every TG's, from any channel a TG listens to);
#   - names the old version did not know are listed in comments at the end.
#
# The layout and the comments of the settings file come from this
# version's src/lua/config.lua (M.sections and M.schema); those of a
# performance from src/lua/perf.lua. A performance is written exactly as
# MiniDexed itself saves one.

import functools
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
# config.lua and perf.lua: in the repository, or next to this script (as
# the release's SD card has them: tools/lua/)
SRC_LUA = next((d for d in (os.path.join(HERE, "..", "src", "lua"), os.path.join(HERE, "lua"))
                if os.path.exists(os.path.join(d, "config.lua"))), os.path.join(HERE, "lua"))

ULONG_MAX = 0xFFFFFFFFFFFFFFFF		# a 64-bit long, as on the Pi 3 and up


# ---------------------------------------------------------------------------
# Circle's property file parser (addon/Properties), as src/lua/properties.lua
# had it: the first definition of a name wins, comments start a line, only
# the default section counts, and on a syntax error the names read so far
# are kept.

MAX_SECTION, MAX_NAME, MAX_VALUE = 98, 98, 498


def is_name_char(c):
    return c.isascii() and (c.isalnum() or c in "_-.")


def parse_properties(data):
    """Returns (dict of the default section, error line or None)."""
    if isinstance(data, str):
        data = data.encode("latin-1")
    text = data.decode("latin-1")
    sections = {}
    current = ""
    state, prev = "wait_section", None
    section, name, value = [], [], []
    line = 1

    def add(v):
        props = sections.setdefault(current, {})
        n = "".join(name)
        if n not in props:
            props[n] = v

    def feed(c):
        nonlocal state, prev, section, name, value, current, line
        o = ord(c)
        if c == "\r":
            return True
        if state == "wait_section":
            if c in " \t":
                pass
            elif c == "\n":
                line += 1
            elif c == "#":
                prev, state = state, "comment"
            elif c == "[":
                state, section = "copy_section", []
            else:
                state = "wait_name"
                return feed(c)
        elif state == "copy_section":
            if c in " \t":
                pass
            elif c in "\n#":
                return False
            elif c == "]":
                if not section:
                    return False
                current = "".join(section)
                state = "wait_name"
            elif is_name_char(c):
                if len(section) >= MAX_SECTION:
                    return False
                section.append(c)
            else:
                return False
        elif state == "wait_name":
            if c in " \t":
                pass
            elif c == "\n":
                line += 1
            elif c == "#":
                prev, state = state, "comment"
            elif is_name_char(c):
                name, state = [c], "copy_name"
            else:
                return False
        elif state == "copy_name":
            if is_name_char(c):
                if len(name) >= MAX_NAME:
                    return False
                name.append(c)
            elif c in "= \t":
                state = "wait_value"
            elif c == "\n":
                add("")
                state = "wait_section"
                line += 1
            else:
                return False
        elif state == "wait_value":
            if c in " \t=":
                pass
            elif c == "\n":
                add("")
                state = "wait_section"
                line += 1
            else:
                if not (32 < o <= 126):
                    return False
                value, state = [c], "copy_value"
        elif state == "copy_value":
            if c == "\n":
                n = len(value)
                while n > 1 and value[n - 1] in " \t":
                    value.pop()
                    n -= 1
                add("".join(value))
                state = "wait_section"
                line += 1
            elif not (32 <= o <= 126):
                return False
            else:
                if len(value) >= MAX_VALUE:
                    return False
                value.append(c)
        else:  # comment
            if c == "\n":
                state, prev = prev, None
                line += 1
        return True

    err = None
    for c in text:
        if not feed(c):
            err = line
            break
    if err is None and not feed("\n"):
        err = line
    selected = current if err is not None else ""
    return sections.get(selected, {}), err


def strtoul(s, i, base):
    """newlib's strtoul on s from index i: (value, index after it)."""
    start = i
    n = len(s)
    while i < n and (s[i] == " " or "\t" <= s[i] <= "\r"):
        i += 1
    neg = False
    if i < n and s[i] in "+-":
        neg = s[i] == "-"
        i += 1
    if (base in (0, 16)) and i + 1 < n and s[i] == "0" and s[i + 1] in "xX":
        i += 2
        base = 16
    if base == 0:
        base = 8 if i < n and s[i] == "0" else 10
    acc, any_, overflow = 0, False, False
    while i < n:
        c = s[i]
        if c.isdigit():
            d = ord(c) - 48
        elif "A" <= c <= "Z":
            d = ord(c) - 55
        elif "a" <= c <= "z":
            d = ord(c) - 87
        else:
            break
        if d >= base:
            break
        any_ = True
        acc = acc * base + d
        if acc > ULONG_MAX:
            overflow = True
        i += 1
    if overflow:
        acc = ULONG_MAX
    elif neg:
        acc = (-acc) % (ULONG_MAX + 1)
    return acc, (i if any_ else start)


def get_number(v):
    """CProperties::GetNumber: an unsigned number or None if invalid."""
    n, e = strtoul(v, 0, 0)
    if e < len(v) or n > 0xFFFFFFFF:
        return None
    return n


def get_signed(v):
    minus = v[:1] == "-"
    n, e = strtoul(v, 1 if minus else 0, 0)
    if e < len(v) or n >= 0x80000000:
        return None
    return -n if minus else n


def get_ip(v):
    parts, pos = [], 0
    for i in range(4):
        n, e = strtoul(v, pos, 10)
        if i < 3:
            if e >= len(v) or v[e] != ".":
                return None
        elif e < len(v):
            return None
        if n > 255:
            return None
        parts.append(n)
        pos = e + 1
    return parts


# ---------------------------------------------------------------------------
# Lua values

def lua_string(s):
    out = ['"']
    for c in s:
        if c in '"\\':
            out.append("\\" + c)
        elif 32 <= ord(c) <= 126:
            out.append(c)
        elif c == "\n":
            out.append("\\n")
        else:
            out.append("\\%d" % ord(c))
    out.append('"')
    return "".join(out)


def lua_value(v, hexadecimal=False, indent=None):
    """v as Lua. indent: a list's items on lines of their own, indented
    so (the closing brace one tab less)."""
    if v is None:
        return "nil"
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, int):
        return ("0x%02X" % v) if hexadecimal and v else str(v)
    if isinstance(v, float):
        return repr(v)
    if isinstance(v, dict):
        def key(k):
            return k if isinstance(k, str) else "[%s]" % lua_value(k)
        line = "{ " + ", ".join("%s = %s" % (key(k), lua_value(x)) for k, x in v.items()) + " }"
        if indent is None or len(line) <= 100:
            return line
        return "{\n" + "".join("%s%s = %s,\n" % (indent, key(k), lua_value(x)) for k, x in v.items()) + indent[:-1] + "}"
    if isinstance(v, list):
        if not v:
            return "{}"
        if indent is None:
            return "{ " + ", ".join(lua_value(x) for x in v) + " }"
        return "{\n" + "".join("%s%s,\n" % (indent, lua_value(x)) for x in v) + indent[:-1] + "}"
    return lua_string(v)


def parse_lua_table(text):
    """A Lua table constructor of strings, whole numbers, booleans and
    tables, as Python: a list, or a dict if it has named fields."""
    tokens = re.findall(r'"(?:[^"\\]|\\.)*"|-?0[xX][0-9a-fA-F]+|-?\d+\.\d+|-?\d+|[A-Za-z_]\w*|[{}=,;\[\]]|--[^\n]*|\S',
                        text)
    tokens = [t for t in tokens if not t.startswith("--")]
    pos = 0

    def value():
        nonlocal pos
        t = tokens[pos]
        pos += 1
        if t == "{":
            items, fields = [], {}
            while tokens[pos] != "}":
                if re.fullmatch(r"[A-Za-z_]\w*", tokens[pos]) and tokens[pos + 1] == "=":
                    key = tokens[pos]
                    pos += 2
                    fields[key] = value()
                elif tokens[pos] == "[":		# [key] = value
                    pos += 1
                    key = value()
                    pos += 2			# "]", "="
                    fields[key] = value()
                else:
                    items.append(value())
                if tokens[pos] in (",", ";"):
                    pos += 1
            pos += 1
            if fields and items:
                raise ValueError("a table with items and fields")
            return fields if fields else items
        if t in ("true", "false"):
            return t == "true"
        if t.startswith('"'):
            return t[1:-1].replace('\\"', '"')
        if t == "nil":
            return None
        if "." in t:
            return float(t)
        return int(t, 0) if not t.startswith("-") else -int(t[1:], 0)

    v = value()
    if pos != len(tokens):
        raise ValueError("more after the table")
    return v


def parse_lua_value(text):
    """A default in config.lua or perf.lua: a number, string, boolean or nil."""
    text = text.strip()
    if text == "nil":
        return None
    if text in ("true", "false"):
        return text == "true"
    if text.startswith('"'):
        return text[1:-1].replace('\\"', '"')
    if re.fullmatch(r"-?\d+", text):
        return int(text)
    if re.fullmatch(r"-?\d+\.\d+", text):
        return float(text)
    if re.fullmatch(r"0[xX][0-9a-fA-F]+", text):
        return int(text, 16)
    if text.startswith("{"):
        return parse_lua_table(text)
    return text		# a name (resolved by the caller)


def lua_source(name):
    with open(os.path.join(SRC_LUA, name), encoding="utf-8") as f:
        return f.read()


# ---------------------------------------------------------------------------
# Settings (minidexed.ini -> minidexed.lua)

# The old version's settings and defaults (lua/config.lua before Step 11):
# kind, default. ToneGenerators, Polyphony and ChunkSize had defaults that
# depended on the Pi; left out, they stay so.
OLD_CONFIG = {
    "USBGadget": ("bool", 0), "USBGadgetPin": ("number", 0),
    "SoundDevice": ("string", "pwm"), "SampleRate": ("number", 48000),
    "QuadDAC8Chan": ("bool", 0), "DACI2CAddress": ("number", 0),
    "ChannelsSwapped": ("bool", 0), "MIDIBaudRate": ("number", 31250),
    "MIDIThruIgnoreClock": ("bool", 0), "MIDIThruIgnoreActiveSensing": ("bool", 0),
    "MIDIRXProgramChange": ("bool", 1), "IgnoreAllNotesOff": ("bool", 0),
    "MIDIAutoVoiceDumpOnPC": ("bool", 0), "HeaderlessSysExVoices": ("bool", 0),
    "ExpandPCAcrossBanks": ("bool", 1), "MIDISystemCCVol": ("number", 0),
    "MIDISystemCCPan": ("number", 0), "MIDISystemCCDetune": ("number", 0),
    "MIDIGlobalExpression": ("number", 0),
    "LCDEnabled": ("bool", 0), "LCDPinEnable": ("number", 4),
    "LCDPinRegisterSelect": ("number", 27), "LCDPinReadWrite": ("number", 0),
    "LCDPinData4": ("number", 22), "LCDPinData5": ("number", 23),
    "LCDPinData6": ("number", 24), "LCDPinData7": ("number", 25),
    "LCDI2CAddress": ("number", 0),
    "SSD1306LCDI2CAddress": ("number", 0), "SSD1306LCDWidth": ("number", 128),
    "SSD1306LCDHeight": ("number", 32), "SSD1306LCDRotate": ("bool", 0),
    "SSD1306LCDMirror": ("bool", 0),
    "SPIBus": ("number", 255), "SPIMode": ("number", 0), "SPIClockKHz": ("number", 15000),
    "ST7789Enabled": ("bool", 0), "ST7789Data": ("number", 0),
    "ST7789Select": ("number", 0), "ST7789Reset": ("number", 0),
    "ST7789Backlight": ("number", 0), "ST7789Width": ("number", 240),
    "ST7789Height": ("number", 240), "ST7789Rotation": ("number", 0),
    "ST7789SmallFont": ("bool", 0),
    "LCDColumns": ("number", 16), "LCDRows": ("number", 2),
    "ButtonPinPrev": ("number", 0), "ButtonPinNext": ("number", 0),
    "ButtonPinBack": ("number", 11), "ButtonPinSelect": ("number", 11),
    "ButtonPinHome": ("number", 11), "ButtonPinShortcut": ("number", 11),
    "ButtonActionPrev": ("string", ""), "ButtonActionNext": ("string", ""),
    "ButtonActionBack": ("string", "doubleclick"), "ButtonActionSelect": ("string", "click"),
    "ButtonActionHome": ("string", "longpress"),
    "DoubleClickTimeout": ("number", 400), "LongPressTimeout": ("number", 600),
    "ButtonPinPgmUp": ("number", 0), "ButtonPinPgmDown": ("number", 0),
    "ButtonPinBankUp": ("number", 0), "ButtonPinBankDown": ("number", 0),
    "ButtonPinTGUp": ("number", 0), "ButtonPinTGDown": ("number", 0),
    "ButtonActionPgmUp": ("string", ""), "ButtonActionPgmDown": ("string", ""),
    "ButtonActionBankUp": ("string", ""), "ButtonActionBankDown": ("string", ""),
    "ButtonActionTGUp": ("string", ""), "ButtonActionTGDown": ("string", ""),
    "MIDIButtonCh": ("number", 0), "MIDIButtonNotes": ("bool", 0),
    "MIDIButtonPrev": ("number", 0), "MIDIButtonNext": ("number", 0),
    "MIDIButtonBack": ("number", 0), "MIDIButtonSelect": ("number", 0),
    "MIDIButtonHome": ("number", 0), "MIDIButtonPgmUp": ("number", 0),
    "MIDIButtonPgmDown": ("number", 0), "MIDIButtonBankUp": ("number", 0),
    "MIDIButtonBankDown": ("number", 0), "MIDIButtonTGUp": ("number", 0),
    "MIDIButtonTGDown": ("number", 0),
    "EncoderEnabled": ("bool", 0), "EncoderPinClock": ("number", 10),
    "EncoderPinData": ("number", 9), "EncoderRebootHold": ("number", 120),
    "EncoderResolution": ("resolution", "full"),
    "MIDIDumpEnabled": ("bool", 0), "ProfileEnabled": ("bool", 0),
    "PerformanceSelectToLoad": ("bool", 0), "PerformanceSelectChannel": ("number", 0),
    "NetworkEnabled": ("bool", 0), "NetworkDHCP": ("bool", 0),
    "NetworkType": ("string", "wlan"), "NetworkHostname": ("string", "MiniDexed"),
    "NetworkIPAddress": ("ip", None), "NetworkSubnetMask": ("ip", None),
    "NetworkDefaultGateway": ("ip", None), "NetworkDNSServer": ("ip", None),
    "NetworkSyslogEnabled": ("bool", 0), "NetworkSyslogServerIPAddress": ("ip", None),
    "NetworkFTPEnabled": ("bool", 0), "UDPMIDIEnabled": ("bool", 0),
    "UDPMIDIIPAddress": ("ip", None),
    "MasterVolume": ("number", 64),
    "LuaScripts": ("bool", 1), "LuaScriptSysEx": ("bool", 1),
    "LuaWatchdogTakeover": ("number", 100), "LuaWatchdogStop": ("number", 1000),
    "LuaWatchdogReboot": ("number", 0), "ResetButtonPin": ("number", 0),
    "ResetButtonHold": ("number", 3000),
    "ToneGenerators": ("number", None), "Polyphony": ("number", None),
    "ChunkSize": ("number", None), "EngineType": ("engine", 1),
    "MIDIThru": ("thru", None), "MIDIThru2": ("thru", None),
}


def local_table(src, name):
    """The value of "local NAME = { ... }" in a Lua source (a default)."""
    m = (re.search(r"^local %s = (\{[^\n]*\})\s*$" % name, src, re.M)
         or re.search(r"^local %s = (\{\n.*?^\})" % name, src, re.M | re.S))
    return parse_lua_table(m.group(1))


@functools.lru_cache(maxsize=None)
def config_schema():
    """config.lua's sections and settings: ([(name, comment)], [entry]);
    an entry: {path, kind, default, comment, min, max, choices}."""
    src = lua_source("config.lua")
    body = src[src.index("M.sections = {"):]
    sections = re.findall(r'\{\s*"(\w+)",\s*"((?:[^"\\]|\\.)*)"\s*\},', body[:body.index("\n}\n")])
    sections = [(name, comment.replace('\\"', '"')) for name, comment in sections]
    entries = []
    schema = src[src.index("M.schema = {"):]
    schema = schema[:schema.index("\n}\n")]
    for m in re.finditer(r'^\s*\{\s*"([\w.]+)",\s*"(\w+)",\s*([^,}]+?)\s*'
                         r'(?:,\s*("(?:[^"\\]|\\.)*"|nil))?\s*(?:,\s*(.*?))?\s*\},\s*$', schema, re.M):
        path, kind, default, comment, rest = m.groups()
        default = parse_lua_value(default)
        if isinstance(default, str) and re.fullmatch(r"[A-Z_]+", default):
            default = local_table(src, default)
        e = {"path": path, "kind": kind, "default": default,
             "comment": (comment or '""')[1:-1].replace('\\"', '"') if comment != "nil" else ""}
        for field in ("min", "max"):
            f = re.search(r"\b%s = (-?[\d.]+)" % field, rest or "")
            if f:
                e[field] = parse_lua_value(f.group(1))
        for field in ("choices", "channels"):
            f = re.search(r"\b%s = (\{[^}]*\})" % field, rest or "")
            if f:
                e[field] = parse_lua_table(f.group(1))
        entries.append(e)
    return sections, entries


# The settings' names in the minidexed.ini of older versions (and in the
# resolved settings, before they took the paths): name -> path
INI_NAMES = {
    "SoundDevice": "sound.device", "SampleRate": "sound.sample_rate",
    "ChunkSize": "sound.chunk_size", "DACI2CAddress": "sound.dac_i2c_address",
    "ChannelsSwapped": "sound.channels_swapped", "QuadDAC8Chan": "sound.quad_dac_8chan",
    "MasterVolume": "sound.master_volume", "EngineType": "engine.type",
    "ToneGenerators": "engine.tone_generators", "Polyphony": "engine.polyphony",
    "MIDIBaudRate": "midi.baud_rate",
    "MIDIThruIgnoreClock": "midi.thru_ignore_clock",
    "MIDIThruIgnoreActiveSensing": "midi.thru_ignore_active_sensing",
    "MIDIRXProgramChange": "midi.program_change",
    "ExpandPCAcrossBanks": "midi.expand_pc_across_banks",
    "IgnoreAllNotesOff": "midi.ignore_all_notes_off",
    "MIDIAutoVoiceDumpOnPC": "midi.auto_voice_dump_on_pc",
    "HeaderlessSysExVoices": "midi.headerless_sysex_voices",
    "PerformanceSelectChannel": "performance.select_channel",
    "PerformanceSelectToLoad": "performance.select_to_load",
    "LCDColumns": "display.columns", "LCDRows": "display.rows",
    "LCDI2CAddress": "hd44780.i2c_address",
    "LCDPinEnable": "hd44780.pin_enable",
    "LCDPinRegisterSelect": "hd44780.pin_register_select",
    "LCDPinReadWrite": "hd44780.pin_read_write", "LCDPinData4": "hd44780.pin_data4",
    "LCDPinData5": "hd44780.pin_data5", "LCDPinData6": "hd44780.pin_data6",
    "LCDPinData7": "hd44780.pin_data7", "SSD1306LCDI2CAddress": "ssd1306.i2c_address",
    "SSD1306LCDWidth": "ssd1306.width", "SSD1306LCDHeight": "ssd1306.height",
    "SSD1306LCDRotate": "ssd1306.rotate", "SSD1306LCDMirror": "ssd1306.mirror",
    "SPIBus": "spi.bus", "SPIMode": "spi.mode", "SPIClockKHz": "spi.clock_khz",
    "ST7789Data": "st7789.data",
    "ST7789Select": "st7789.select", "ST7789Reset": "st7789.reset",
    "ST7789Backlight": "st7789.backlight", "ST7789Width": "st7789.width",
    "ST7789Height": "st7789.height", "ST7789Rotation": "st7789.rotation",
    "ST7789SmallFont": "st7789.small_font", "DoubleClickTimeout": "controls.double_click",
    "LongPressTimeout": "controls.long_press", "MIDIButtonCh": "controls.midi_channel",
    "MIDIButtonNotes": "controls.midi_notes", "ControlEncoders": "controls.encoders",
    "ControlButtons": "controls.buttons",
    "NetworkEnabled": "network.enabled", "NetworkType": "network.type",
    "NetworkHostname": "network.hostname", "NetworkDHCP": "network.dhcp",
    "NetworkIPAddress": "network.ip_address", "NetworkSubnetMask": "network.subnet_mask",
    "NetworkDefaultGateway": "network.default_gateway",
    "NetworkDNSServer": "network.dns_server", "NetworkFTPEnabled": "network.ftp",
    "NetworkSyslogEnabled": "network.syslog",
    "NetworkSyslogServerIPAddress": "network.syslog_server",
    "UDPMIDIEnabled": "network.udp_midi", "UDPMIDIIPAddress": "network.udp_midi_address",
    "USBGadget": "usb.gadget", "USBGadgetPin": "usb.gadget_pin",
    "LuaScripts": "lua.scripts", "LuaScriptSysEx": "lua.script_sysex",
    "LuaRestoreModules": "lua.restore_modules", "LuaLateNote": "lua.late_note",
    "LuaWatchdogStop": "lua.watchdog_stop", "LuaWatchdogReboot": "lua.watchdog_reboot",
    "ResetButtonPin": "reset_button.pin", "ResetButtonHold": "reset_button.hold",
    "MIDILEDPin": "midi_led.pin", "MIDILEDFlash": "midi_led.flash",
    "MIDILEDActiveLow": "midi_led.active_low", "FaultLEDPin": "fault_led.pin",
    "FaultLEDHold": "fault_led.hold", "FaultLEDActiveLow": "fault_led.active_low",
    "TuningScale": "tuning.scale", "TuningKeymap": "tuning.keymap",
    "TuningOffset": "tuning.offset", "MIDIDumpEnabled": "debug.midi_dump",
    "ProfileEnabled": "debug.profile", "LuaWatchdogTakeover": "lua.late_note"
}
OLD_NAME = {path: name for name, path in INI_NAMES.items() if name in OLD_CONFIG}

# Old settings that are parts of a new one: MIDI thru routes 1 and 2 (now
# the list midi.thru), and the system CC maps 1-7 (now the CC lists of
# midi.cc entries "tgN.volume", "tgN.pan", "tgN.detune")
THRU_NAMES = ["MIDIThru", "MIDIThru2"]
SYSTEM_CC_NAMES = {"MIDISystemCCVol": "volume", "MIDISystemCCPan": "pan",
                   "MIDISystemCCDetune": "detune"}
# The old display switches (now display.type: LCDEnabled turned any display
# on; an SSD1306 address, else ST7789Enabled, chose which)
DISPLAY_SWITCHES = ["LCDEnabled", "ST7789Enabled"]
SYSTEM_CC_MAPS = [
    [16, 17, 18, 19, 80, 81, 82, 83],	# 1: general purpose 1-8
    [20, 21, 22, 23, 24, 25, 26, 27],
    [52, 53, 54, 55, 56, 57, 58, 59],
    [102, 103, 104, 105, 106, 107, 108, 109],
    [110, 111, 112, 113, 114, 115, 116, 117],
    [3, 9, 14, 15, 28, 29, 30, 31],
    [35, 41, 46, 47, 60, 61, 62, 63],
]


def new_form(e, v):
    """An old value (a number for a pin, a channel...) in the new form:
    0 (and SPIBus 255) is none, channels are 1-16, "omni" or "off", and a
    number is kept to the new range. A value the new version would not
    take (a pin 300, a sound device "") is the default."""
    kind = e["kind"]
    if kind == "choice":
        c = v.lower() if isinstance(v, str) else v
        return c if c in e["choices"] else e["default"]
    if not isinstance(v, int) or isinstance(v, bool):
        return v
    if kind == "pin":
        return None if v == 0 else (v if 1 <= v <= 53 else e["default"])
    if kind == "i2c":
        return None if v == 0 else (v if 0x03 <= v <= 0x77 else e["default"])
    if kind == "channel":
        if v == 0 or (v > 16 and "omni" not in e.get("channels", ["omni", "off"])):
            return "off"
        return v if v <= 16 else "omni"
    if e["path"] == "spi.bus" and v == 255:
        return None
    if kind in ("number", "real") and "min" in e:
        v = max(e["min"], v)
    if kind in ("number", "real") and "max" in e:
        v = min(e["max"], v)
    return v
    kind = e["kind"]
    if kind in ("pin", "i2c"):
        return v or None
    if kind == "channel":
        if v == 0 or (v > 16 and "omni" not in e.get("channels", ["omni", "off"])):
            return "off"
        return v if v <= 16 else "omni"
    if e["path"] == "spi.bus" and v == 255:
        return None
    if kind in ("number", "real") and "min" in e:
        return max(e["min"], min(e["max"], v))
    return v


def old_config_value(name, raw, kind=None):
    """The value an old version gave a setting from its ini text, in the
    new form; None if not set (or not valid, so the default). kind: for a
    setting the old versions did not have (config.lua's type)."""
    if kind is None:
        kind, _ = OLD_CONFIG[name]
    if raw is None:
        return None
    if kind == "string":
        return raw
    if kind == "resolution":
        return raw.lower() if raw.lower() in ("full", "half", "quarter") else "full"
    if kind == "thru":
        if "," in raw:
            a, b = raw.split(",", 1)
            if a and b:
                return {"from": a, "to": b}
        return None
    if raw == "":
        return None			# an empty number is not set
    if kind == "ip":
        ip = get_ip(raw)
        return ".".join(map(str, ip)) if ip else None
    n = get_number(raw)
    if n is None:
        return None
    if kind == "bool":
        return n != 0
    if kind == "engine":
        return {2: "mki", 3: "opl"}.get(n, "msfa")
    return n


def old_config_default(name, new_default):
    """The default of the old loader for its setting name; for a setting
    it did not have (name None), the new default"""
    old = OLD_CONFIG.get(name)
    if old is None:
        return new_default
    kind, default = old
    if default is None:
        return None
    if kind == "bool":
        return default != 0
    if kind == "engine":
        return "msfa"
    return default


# The old versions' buttons, MIDI buttons and rotary encoder: this version
# has them as controls (controls.encoders, .buttons, .midi_buttons), each
# trigger bound to an action. The button names and their actions:
LEGACY_BUTTONS = [("Prev", "down"), ("Next", "up"), ("Back", "back"), ("Select", "select"),
                  ("Home", "home"), ("PgmUp", "program_up"), ("PgmDown", "program_down"),
                  ("BankUp", "bank_up"), ("BankDown", "bank_down"), ("TGUp", "tg_up"),
                  ("TGDown", "tg_down")]
LEGACY_TRIGGERS = {"click": "click", "doubleclick": "double_click", "longpress": "long_press"}
LEGACY_CONTROLS = (["ButtonPin" + b for b, _ in LEGACY_BUTTONS] + ["ButtonPinShortcut"]
                   + ["ButtonAction" + b for b, _ in LEGACY_BUTTONS]
                   + ["MIDIButton" + b for b, _ in LEGACY_BUTTONS]
                   + ["EncoderEnabled", "EncoderPinClock", "EncoderPinData",
                      "EncoderRebootHold", "EncoderResolution"])
# This version's default controls, in the old settings (for --defaults)
LEGACY_NEW_DEFAULTS = {k: 0 if k.startswith("ButtonPin") else "" for k in LEGACY_CONTROLS
                       if k.startswith("Button")}
LEGACY_NEW_DEFAULTS.update({"MIDIButton" + b: 46 + i for i, (b, _) in enumerate(LEGACY_BUTTONS)})
LEGACY_NEW_DEFAULTS.update(
    ButtonPinBack=11, ButtonActionBack="longpress", ButtonPinSelect=11,
    ButtonActionSelect="click", ButtonPinHome=11, ButtonActionHome="doubleclick",
    ButtonPinShortcut=11, EncoderEnabled=True, EncoderPinClock=10, EncoderPinData=9,
    EncoderRebootHold=120, EncoderResolution="full")


def legacy_controls(v):
    """The controls of the old settings v (name: value): (encoders, buttons,
    midi_buttons). A pin or CC that cannot be one (it never worked) is
    left out."""
    def pin_ok(p):
        return 1 <= p <= 53

    pins = {}				# pin: button
    for name, action in LEGACY_BUTTONS:
        pin, trigger = v["ButtonPin" + name], LEGACY_TRIGGERS.get(v["ButtonAction" + name])
        if pin_ok(pin) and trigger:
            pins.setdefault(pin, {})[trigger] = action
    triggers = ["click", "double_click", "long_press"]

    def ordered(b):
        return {t: b[t] for t in triggers if t in b}

    encoders = []
    clock, data, switch = v["EncoderPinClock"], v["EncoderPinData"], v["ButtonPinShortcut"]
    if v["EncoderEnabled"] and pin_ok(clock) and pin_ok(data) and clock != data:
        e = {"clock": clock, "data": data, "turn": "menu"}
        if pin_ok(switch) and switch not in (clock, data):
            e.update(switch=switch, press_turn="menu_press")
            e.update(ordered(pins.pop(switch, {})))
            if v["EncoderRebootHold"]:
                e.update(hold="reboot", hold_time=v["EncoderRebootHold"] * 1000)
        if v["EncoderResolution"] != "full":
            e["resolution"] = v["EncoderResolution"]
        encoders.append(e)
    buttons = [dict(pin=pin, **ordered(b)) for pin, b in sorted(pins.items())]
    midi = [{"cc": v["MIDIButton" + name], "click": action}
            for name, action in LEGACY_BUTTONS if 1 <= v["MIDIButton" + name] <= 127]
    return encoders, buttons, midi


def convert_config(inputs, defaults, warn):
    """inputs: [(label, text)] of ini text, applied in order. Returns the
    Lua text."""
    sections, entries = config_schema()
    paths = {e["path"] for e in entries}
    missing = {INI_NAMES.get(k, k) for k in OLD_CONFIG if k not in LEGACY_CONTROLS
               and k not in THRU_NAMES and k not in SYSTEM_CC_NAMES and k != "MIDIGlobalExpression"
               and k not in DISPLAY_SWITCHES} - paths
    assert not missing, "config.lua lacks %s" % sorted(missing)
    if defaults:
        legacy = dict(LEGACY_NEW_DEFAULTS)
    else:
        legacy = {k: old_config_default(k, None) for k in LEGACY_CONTROLS}
    legacy_set = False
    new_default = {e["path"]: e["default"] for e in entries}
    kinds = {e["path"]: e["kind"] for e in entries}

    def default(path):
        if defaults:
            return new_default[path]
        return old_config_default(OLD_NAME.get(path), new_default[path])

    values = {path: default(path) for path in paths}
    notes = []
    parts = {}				# THRU_NAMES, SYSTEM_CC_NAMES, DISPLAY_SWITCHES: value
    raw_keys = set()
    for label, text in inputs:
        props, err = parse_properties(text)
        raw_keys.update(props)
        if err is not None:
            warn("%s: syntax error in line %d: what follows it is lost (as before)" % (label, err))
            notes.append("%s: syntax error in line %d; the settings after it were not read" % (label, err))
        for key, raw in props.items():
            if key in paths:		# this version's name: a Lua value
                try:
                    values[key] = parse_lua_value(raw)
                except (ValueError, IndexError):
                    warn("%s: %s: not a Lua value: %s" % (label, key, raw))
                continue
            if key in LEGACY_CONTROLS:
                v = old_config_value(key, raw)
                if v is not None:
                    legacy[key] = v
                legacy_set = True
                continue
            if key in THRU_NAMES or key in SYSTEM_CC_NAMES or key in DISPLAY_SWITCHES \
               or key == "MIDIGlobalExpression":
                parts[key] = old_config_value(key, raw)
                continue
            path = INI_NAMES.get(key)
            if key in OLD_CONFIG:
                v = old_config_value(key, raw)
            elif path and kinds[path] in ("bool", "number", "string", "ip", "pin", "i2c"):
                v = old_config_value(key, raw, {"pin": "number", "i2c": "number"}.get(kinds[path], kinds[path]))	# a newer setting
            else:
                notes.append("%s=%s" % (key, raw))
                continue
            values[path] = default(path) if v is None else v	# not valid, or empty: the default
    if any(k in parts for k in THRU_NAMES):
        values["midi.thru"] = [parts[k] for k in THRU_NAMES if parts.get(k)]
    # The CC map: the TGs' (the old versions' fixed map, as the default
    # has it), then the system CCs where a CC is free, TG by TG; the MIDI
    # buttons' actions are added below
    cc_map = {cc: t for cc, t in values["midi.cc"].items()
              if not (isinstance(t, str) and t.startswith("action:"))}
    lists = [(name, SYSTEM_CC_MAPS[parts[k] - 1]) for k, name in SYSTEM_CC_NAMES.items()
             if parts.get(k) and 1 <= parts[k] <= len(SYSTEM_CC_MAPS)]
    for tg in range(len(SYSTEM_CC_MAPS[0])):
        for name, ccs in lists:
            cc_map.setdefault(ccs[tg], "tg%d.%s" % (tg + 1, name))
    if parts.get("MIDIGlobalExpression") and 1 <= parts["MIDIGlobalExpression"] <= 16:
        cc_map[11] = "all.expression"
    ssd1306_set = raw_keys & {"SSD1306LCDI2CAddress", "ssd1306.i2c_address"}
    display_set = any(k in parts for k in DISPLAY_SWITCHES) or ssd1306_set
    if (display_set or not defaults) and "display.type" not in raw_keys:
        # (the old default: off; the shipped ini, which --defaults stands
        # for, had it on)
        on = parts.get("LCDEnabled")
        if on is None:
            on = defaults
        if not on:
            values["display.type"] = "none"
        elif values["ssd1306.i2c_address"] and (ssd1306_set or not defaults):
            values["display.type"] = "ssd1306"
        elif parts.get("ST7789Enabled"):
            values["display.type"] = "st7789"
        else:
            values["display.type"] = "hd44780"
    for e in entries:
        values[e["path"]] = new_form(e, values[e["path"]])
    if legacy_set or not defaults:
        values["controls.encoders"], values["controls.buttons"], midi = legacy_controls(legacy)
    else:
        midi = [{"cc": cc, "click": t[7:]} for cc, t in values["midi.cc"].items()
                if isinstance(t, str) and t.startswith("action:")]
    for b in midi:
        if b["cc"] <= 119:		# (120-127: the channel mode messages)
            cc_map[b["cc"]] = "action:" + b["click"]
    values["midi.cc"] = dict(sorted(cc_map.items()))
    return write_config(sections, entries, values, notes)


def write_config(sections, entries, values, notes):
    out = [
        "-- minidexed.lua: MiniDexed's settings",
        "--",
        "-- Lua: each section below is a table, and a setting left out has its",
        "-- default (see src/lua/config.lua). A file may set only what it changes:",
        "--   sound = { device = \"i2s\" }",
        "--   display.type = \"hd44780\"",
        "-- and may use platform (MultiCore, AllToneGenerators, ...):",
        "--   if platform.MultiCore then engine.tone_generators = 16 end",
        "-- tools/ini2lua.py converts the minidexed.ini of older versions.",
    ]
    by_section = {}
    for e in entries:
        by_section.setdefault(e["path"].split(".")[0], []).append(e)
    def describe(e):
        """The comment: the range, then what the setting is."""
        text = e["comment"]
        if "min" in e and "max" in e:
            text = "%s to %s%s" % (lua_value(e["min"]), lua_value(e["max"]), "; " + text if text else "")
        return text

    for section, comment in sections:
        items = by_section.get(section, [])
        out.append("")
        out.append("-- " + comment)
        if len(items) == 1 and items[0]["path"] == section:	# one setting
            out.append("-- " + describe(items[0]))
            out.append("%s = %s" % (section, lua_value(values[section], False, "\t")))
            continue
        out.append("%s = {" % section)
        lines = []			# (indent, code, comment)
        group = None			# a.group.name: a table of its own
        for e in items:
            parts = e["path"].split(".")
            if group is not None and (len(parts) < 3 or parts[1] != group):
                lines.append(("\t", "},", ""))
                group = None
            if len(parts) == 3 and group is None:
                group = parts[1]
                lines.append(("\t", "%s = {" % group, ""))
            indent = "\t\t" if group is not None else "\t"
            v = values[e["path"]]
            hexadecimal = e["path"].endswith("i2c_address")
            lines.append((indent, "%s = %s," % (parts[-1], lua_value(v, hexadecimal, indent + "\t")),
                          describe(e)))
        if group is not None:
            lines.append(("\t", "},", ""))
        width = max(len(code) for _, code, _ in lines if "\n" not in code)
        for indent, code, comment in lines:
            if "\n" in code:		# a list: the comment above it
                if comment:
                    out.append(indent + "-- " + comment)
                out.append(indent + code)
            elif comment:
                out.append("%s%s%s-- %s" % (indent, code, " " * (width - len(code) + 2), comment))
            else:
                out.append(indent + code)
        out.append("}")
    if notes:
        out.append("")
        out.append("-- Not converted (not settings of this version):")
        for n in notes:
            out.append("--   " + n)
    return "\n".join(out) + "\n"


# ---------------------------------------------------------------------------
# Performances (performance.ini -> performance.lua): see perf.lua

MAX_TGS = 16


@functools.lru_cache(maxsize=None)
def perf_schema():
    """perf.lua's TG settings, in its order: [{path, kind, default, min,
    max, choices, doc}]."""
    src = lua_source("perf.lua")
    body = src[src.index("M.tg_schema = {"):]
    body = body[:body.index("\n}\n")]
    out = []
    for line in body.split("\n"):
        m = re.match(r'^\s*\{\s*"([\w.]+)",\s*"(\w+)",\s*(true|false|-?[\d.]+|"(?:[^"\\]|\\.)*")(.*)\},\s*$', line)
        if not m:
            continue
        path, kind, default, rest = m.groups()
        e = {"path": path, "kind": kind, "default": parse_lua_value(default), "doc": ""}
        r = re.search(r"\bmin = (-?[\d.]+), max = (-?[\d.]+)", rest)
        if r:
            e["min"], e["max"] = parse_lua_value(r.group(1)), parse_lua_value(r.group(2))
        c = re.search(r"\bchoices = \{([^}]*)\}", rest)
        if c:
            e["choices"] = re.findall(r'"(\w+)"', c.group(1))
        d = re.search(r'\bdoc = "((?:[^"\\]|\\.)*)"', rest)
        if d:
            e["doc"] = d.group(1).replace('\\"', '"')
        out.append(e)
    return out


# The old performances' TG settings: ini name -> (kind, paths). Each value
# is read as the old versions read it (strtoul, or strtol for the signed
# ones); a target (0-7: bits for pitch, amplitude, EG bias) becomes its
# controller's three switches.
OLD_PERF_TG = [
    ("BankNumber", "number", "bank"), ("VoiceNumber", "voice", "voice"),
    ("MIDIChannel", "channel", "channel"), ("Volume", "number", "volume"),
    ("Pan", "number", "pan"), ("Detune", "signed", "detune"),
    ("Cutoff", "number", "cutoff"), ("Resonance", "number", "resonance"),
    ("NoteLimitLow", "number", "note_low"), ("NoteLimitHigh", "number", "note_high"),
    ("NoteShift", "signed", "note_shift"), ("ReverbSend", "number", "reverb_send"),
    ("MonoMode", "bool", "mono"),
    ("PitchBendRange", "number", "pitch_bend.range"), ("PitchBendStep", "number", "pitch_bend.step"),
    ("PortamentoMode", "choice", "portamento.mode"),
    ("PortamentoGlissando", "bool", "portamento.glissando"),
    ("PortamentoTime", "number", "portamento.time"),
    ("ModulationWheelRange", "number", "mod_wheel.range"),
    ("ModulationWheelTarget", "target", "mod_wheel"),
    ("FootControlRange", "number", "foot_control.range"),
    ("FootControlTarget", "target", "foot_control"),
    ("BreathControlRange", "number", "breath_control.range"),
    ("BreathControlTarget", "target", "breath_control"),
    ("AftertouchRange", "number", "aftertouch.range"),
    ("AftertouchTarget", "target", "aftertouch"),
    ("VoiceData", "string", "voice_data"),
]
OLD_NAMES = {name for name, _, _ in OLD_PERF_TG}

# The old performance's global settings: (ini name, path, default). The
# compressor is each TG's now, and the reverb's are 0..1 in effects.reverb:
# a value at its old default is left to the settings.
LEGACY_GLOBALS = [
    ("CompressorEnable", "compressor", 1),
    ("ReverbEnable", "enabled", 1),
    ("ReverbSize", "size", 70), ("ReverbHighDamp", "high_damp", 50),
    ("ReverbLowDamp", "low_damp", 50), ("ReverbLowPass", "low_pass", 30),
    ("ReverbDiffusion", "diffusion", 65), ("ReverbLevel", "level", 99),
]


def old_perf_values(kind, path, raw, schema):
    """[(path, value)] of one old ini value in the new form; nothing (the
    defaults) if not set or not valid. Numbers are kept to the new range."""
    if raw is None:
        return []
    if kind == "string":
        return [(path, raw)]
    if raw == "":
        return []			# an empty number is not set
    n = get_signed(raw) if kind == "signed" else get_number(raw)
    if n is None:
        return []
    if kind == "target":
        return [(path + ".pitch", n & 1 != 0), (path + ".amplitude", n & 2 != 0),
                (path + ".eg_bias", n & 4 != 0)]
    if kind == "bool":
        return [(path, n != 0)]
    if kind == "choice":
        choices = schema[path]["choices"]
        return [(path, choices[min(n, len(choices) - 1)])]
    if kind == "channel":		# file: 0 off, 1-16, above omni
        return [(path, "off" if n == 0 else (n if n <= 16 else "omni"))]
    e = schema[path]
    return [(path, max(e["min"], min(e["max"], n)))]	# voice: 0 was 1 too


def convert_performance(text, label, warn, doc=False):
    schema = {e["path"]: e for e in perf_schema()}
    props, err = parse_properties(text)
    notes = []
    if err is not None:
        warn("%s: syntax error in line %d: not converted (MiniDexed did not load it)" % (label, err))
        return None
    known = set()
    count = 0
    for key in props:			# the TGs: up to the last one set
        m = re.fullmatch(r"([A-Za-z]+)([1-9]\d?)", key)
        if m and m.group(1) in OLD_NAMES and int(m.group(2)) <= MAX_TGS:
            count = max(count, int(m.group(2)))
    tgs = []
    for t in range(1, max(count, 1) + 1):
        tg = {}
        for name, kind, path in OLD_PERF_TG:
            key = "%s%d" % (name, t)
            known.add(key)
            for p, v in old_perf_values(kind, path, props.get(key), schema):
                tg[p] = v
        tgs.append(tg)
    compressor, reverb = True, {}
    for name, key, default in LEGACY_GLOBALS:
        known.add(name)
        raw = props.get(name)
        v = get_number(raw) if raw not in (None, "") else None
        v = default if v is None else v
        if key == "compressor":
            compressor = v != 0
        elif key == "enabled":
            if v == 0:
                reverb["enabled"] = False
        elif v != default and v <= 99:
            x = round(v / 99, 4)
            reverb[key] = int(x) if x == int(x) else x	# 1, as Lua writes it
    for key, raw in props.items():
        if key not in known:
            notes.append("%s=%s" % (key, raw))
    if not compressor:
        for tg in tgs:
            tg["compressor"] = False
    return write_performance(perf_schema(), tgs, reverb, notes, doc)


def nested(entries, values):
    """[(key, value or [(key, value)])] in schema order, groups joined;
    those at their default left out."""
    out, groups = [], {}
    for e in entries:
        parts = e["path"].split(".")
        v = values.get(e["path"], e["default"])
        if v == e["default"] and type(v) == type(e["default"]):
            continue
        if len(parts) == 1:
            out.append((parts[0], v))
        else:
            if parts[0] not in groups:
                groups[parts[0]] = []
                out.append((parts[0], groups[parts[0]]))
            groups[parts[0]].append((parts[1], v))
    return out


def lua_item(key, v):
    if isinstance(v, list):
        return "%s = { %s }," % (key, ", ".join("%s = %s" % (k, lua_value(x)) for k, x in v))
    return "%s = %s," % (key, lua_value(v))


def performance_doc(tg_schema):
    """Comment lines on every setting (for src/config/performance.lua)."""
    out = ["--", "-- Each TG's settings (one table per TG, in order; a setting or a TG left",
           "-- out has its default):"]
    for e in tg_schema:
        text = "--   %-26s default %s" % (e["path"], lua_value(e["default"]))
        if "min" in e:
            text += "; %s to %s" % (lua_value(e["min"]), lua_value(e["max"]))
        if "choices" in e:
            text += "; " + " or ".join(e["choices"])
        if e["doc"]:
            text += ("; " if "min" in e or "choices" in e else "; ") + e["doc"]
        out.append(text.rstrip())
    return out + ["-- effects = { reverb = { size = 0.8, ... }, delay = { ... }, ... }: what",
                  "-- differs from the settings (their reverb, delay, chorus and eq sections).",
                  "-- tools/ini2lua.py converts the performance.ini files of older versions."]


def write_performance(tg_schema, tgs, reverb, notes, doc=False):
    # As perf.serialize writes it
    out = ["-- MiniDexed performance"]
    if doc:
        out += performance_doc(tg_schema)
    out += ["return {", "\ttg = {"]
    for t, tg in enumerate(tgs):
        items = nested(tg_schema, tg)
        if not items:
            out.append("\t\t{},\t-- TG %d" % (t + 1))
            continue
        out.append("\t\t{\t-- TG %d" % (t + 1))
        for key, v in items:
            out.append("\t\t\t" + lua_item(key, v))
        out.append("\t\t},")
    out.append("\t},")
    if reverb:				# as datafile.serialize: keys sorted
        out += ["\teffects = {", "\t\treverb = {"]
        out += ["\t\t\t%s = %s," % (k, lua_value(reverb[k])) for k in sorted(reverb)]
        out += ["\t\t},", "\t},"]
    out.append("}")
    if notes:
        out.append("-- Not converted (not settings of this version):")
        for n in notes:
            out.append("--   " + n)
    return "\n".join(out) + "\n"


# ---------------------------------------------------------------------------

def read_bytes(path):
    with open(path, "rb") as f:
        return f.read()


def write_text(path, text):
    with open(path, "w", encoding="latin-1", newline="\n") as f:
        f.write(text)


def warn(msg):
    sys.stderr.write("ini2lua: %s\n" % msg)


def lua_name(path):
    return re.sub(r"\.[iI][nN][iI]$", ".lua", path)


def is_ini(name):
    return name.lower().endswith(".ini")


def convert_perf_file(src, dst, force=False, quiet=False):
    """True if converted, False if not (logged), None if dst was kept."""
    if os.path.exists(dst) and not force:
        if not quiet:
            warn("%s exists: kept (--force to overwrite)" % dst)
        return None
    text = convert_performance(read_bytes(src), src, warn)
    if text is None:
        return False
    write_text(dst, text)
    return True


def convert_tree(top, force=False):
    n = kept = 0
    for root, dirs, files in os.walk(top):
        dirs.sort()
        for name in sorted(files):
            if is_ini(name):
                src = os.path.join(root, name)
                done = convert_perf_file(src, lua_name(src), force, quiet=True)
                if done is None:
                    kept += 1
                elif done:
                    n += 1
    if kept:
        warn("%d performances had a .lua file already: kept (--force to overwrite)" % kept)
    return n


def main(argv):
    if len(argv) < 2 or argv[1] in ("-h", "--help"):
        sys.stdout.write(__doc__ if __doc__ else open(__file__).read().split("\n\n")[0])
        return 0 if len(argv) >= 2 else 2
    mode, args = argv[1], argv[2:]
    force = "--force" in args
    args = [a for a in args if a != "--force"]

    out = None
    if "-o" in args:
        i = args.index("-o")
        out = args[i + 1]
        del args[i:i + 2]

    if mode == "config":
        defaults = "--defaults" in args
        args = [a for a in args if a != "--defaults"]
        inputs, files = [], []
        i = 0
        while i < len(args):
            if args[i] == "--set":
                inputs.append(("--set", args[i + 1] + "\n"))
                i += 2
            elif args[i] == "--set-file":
                inputs.append((args[i + 1], read_bytes(args[i + 1])))
                i += 2
            else:
                files.append(args[i])
                i += 1
        if files:
            inputs = [(files[0], read_bytes(files[0]))] + inputs
        elif not defaults:
            inputs = [("stdin", sys.stdin.buffer.read())] + inputs
        text = convert_config(inputs, defaults, warn)
    elif mode == "performance":
        if not args:
            warn("performance: no input")
            return 2
        if os.path.isdir(args[0]):
            n = convert_tree(args[0], force)
            print("%d performances converted" % n)
            return 0
        text = convert_performance(read_bytes(args[0]), args[0], warn, "--doc" in sys.argv)
        if text is None:
            return 1
    elif mode == "sd":
        if not args:
            warn("sd: no directory")
            return 2
        top = args[0]
        ini = os.path.join(top, "minidexed.ini")
        lua = os.path.join(top, "minidexed.lua")
        if os.path.exists(ini):
            if os.path.exists(lua) and not force:
                warn("%s exists: kept (--force to overwrite)" % lua)
            else:
                write_text(lua, convert_config([(ini, read_bytes(ini))], False, warn))
                print("settings: %s" % lua)
        perf = os.path.join(top, "performance.ini")
        if os.path.exists(perf) and convert_perf_file(perf, lua_name(perf), force) is True:
            print("default performance: %s" % lua_name(perf))
        bank_dir = os.path.join(top, "performance")
        if os.path.isdir(bank_dir):
            print("%d performances converted" % convert_tree(bank_dir, force))
        return 0
    else:
        warn("unknown mode %s" % mode)
        return 2

    if out:
        write_text(out, text)
    else:
        sys.stdout.write(text)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
