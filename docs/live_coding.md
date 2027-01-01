# Live coding

Edit a Lua script on your computer and send each saved version to the
instrument while it is playing. You can hear a pattern change as you
work, or time a reload to a bar line.

This guide uses the release's `tools/live.py` script and Python 3. To
write your first Lua script or look up a function, see [Using Lua](using_lua.md)
and [Lua API](lua_api.md).

## Set up

Put your computer and the Pi on the same trusted network. In
`minidexed.lua`, enable FTP to send files and telnet to see each reload's
result or schedule it on a bar line.

```lua
network.enabled = true
network.type = "wlan"        -- or "ethernet"
network.ftp = true           -- to send the scripts
network.telnet = true        -- to see how each reload went; --sync needs it
```

FTP and telnet start off on a new card. Both send traffic without
encryption. Telnet has no password. Use these services on a trusted
network.

For Wi-Fi, fill in your network's details in `wpa_supplicant.conf`,
then restart. Watch for the IP address on the display or read it in the
dashboard's Network panel. You can also try `MiniDexed.local`.
[Wi-Fi setup](quickstart.md#wi-fi)

On the computer, open a terminal in the extracted release folder that
contains `tools/`, or in the source checkout. Run the commands below from
that folder. Replace the sample IP address with your Pi's address.

FTP's name and password are both `admin` as the card comes. **If you have given it others** (`network.ftp_user`,
`network.ftp_password`), [`live.py`](../tools/live.py) takes them from the environment. On a Mac or Linux:

```
export MINIDEXED_FTP_USER=yours MINIDEXED_FTP_PASSWORD=yours
```

In a Windows command prompt it is `set MINIDEXED_FTP_PASSWORD=yours`. `MINIDEXED_IP` is there too, in
place of `--ip`.

## Send a script

Save this as `pattern.lua`:

```lua
local tempo = require "tempo"
local midi = require "midi"
local sched = require "sched"

tempo.set_bpm(110)
local notes = { 48, 55, 60, 63, 67, 63, 60, 55 }

-- a note every sixteenth, round and round the list
tempo.every(1/4, function(beat)
  local note = notes[math.floor(beat * 4) % #notes + 1]
  midi.note_on(1, note, 90)
  sched.after(tempo.ms(1/8), midi.note_off, 1, note)
end)
```

Then:

```
python3 tools/live.py --ip 192.168.1.50 --watch pattern.lua
```

You should hear the pattern now. If not, set a TG to MIDI channel 1 (its menu's **Channel**).
Change a note or the velocity and save in your editor. You should hear the new pattern
and see a reload message if telnet is available. Press Ctrl-C to stop
watching. The last script you sent stays on the Pi and keeps playing.
Run without `--watch` to send the file once.

With telnet on, [`live.py`](../tools/live.py) shows how each reload went:

```
lua/scripts/pattern.lua (412 bytes)
00:41:07.12 lua: scripts: unloaded pattern
00:41:07.13 lua: scripts: loaded pattern from SD:/lua/scripts/pattern.lua
script pattern: loaded
```

You can also upload to `lua/scripts/` with an FTP client. Stop the
watcher before deleting the file or it can send another copy on your
next edit. Use `script unload pattern` at the console to stop it for this
session. Delete `pattern.lua` from the Pi's `lua/scripts/` to stop it
and keep it from loading at the next boot.

## On the beat

Use sync when a change should land on the beat instead of partway through
a phrase. With telnet enabled, start watching with a four-beat bar.

```
python3 tools/live.py --ip 192.168.1.50 --watch --sync 4 --bpm 110 pattern.lua
```

`--sync 4` waits for the next bar of 4 beats (3 in 3/4), and `--bpm` sets the tempo
and starts the beat from now. The script is still checked as soon as it
arrives, so a mistake shows at once. With MIDI clock coming in, the bar
follows it, and while that clock is stopped a new version starts at once.
`--sync 0` goes back to starting at once. (From a script or the console,
the same is `require("live").sync(4, 110)`, and with no beats given a bar of the time signature; the setting is
`lua.live_sync`.)

## When it goes wrong

Watch the reload message while trying a new version. What happens
depends on when the script fails.

- **The new version doesn't compile:** it is refused, and the old one goes
  on.
- **It fails while loading, or in the first five seconds:** the prior
  version, if available, is loaded again and starts from the beginning.
- **It fails later than that:** nothing is replaced. The part that failed stops, and stays stopped; the rest goes on.
  The display says `Failed:` and why. Send the script again to have that part back. So play each branch of new code
  once, soon after you send it.

A drone, or whatever must not stop, is safest in a script of its own: a mistake in another then leaves it alone.

The error appears in [`live.py`](../tools/live.py)'s output (with telnet on) and in the log, and the fault LED
lights. The display says `ERROR: kept` when the old version goes on. The last version
that worked is kept on the card as `NAME.lua.bak`, and is loaded at boot if
`NAME.lua` is broken. (It is kept once it has run for five seconds with no error.)

Use panic or **All Sound Off** (CC 120) if notes stick. To recover from
a script problem, check `script status NAME` or the log before reloading.
[Troubleshooting](troubleshooting.md) has more on stopping the sound and collecting logs.

MIDI System Reset goes further: it also stops the scripts' tasks and
loads the scripts on the card (and the performance's) again from their start. A script sent with
[`live.py`](../tools/live.py) is on the card, so it starts again too. To stop one, delete it
from `lua/scripts/` over FTP, or type `script unload pattern` on the
console.

## Tips

- **A reload starts the script again,** so its `local` variables start
  again too. A global keeps its value across reloads:
  `step = step or 0`. Globals are the script's own: another script or the
  console sees them as `require("scripts").globals.pattern.step`.
- **Everything a script starts belongs to it:** its hooks, tasks, curves
  and modulation routes go when the next version replaces it, and the notes
  it has on are let go: a long note or a drone ends at each save, unless the new version starts it again. You don't need to clean up.
- **To keep the whole session,** set the recorder first: as the card comes it holds the last 15 minutes only, and mutes the sound while it saves. In the
  menus, Record → Mode, *Start to stop*, and Saving, *Background*; then Rec/Stop as you begin and as you end
  ([An hour, recorded](playing_together.md#an-hour-recorded)).
- **Try one line first** on the console, over telnet (`telnet
  MiniDexed.local`): `lua require("synth").set(1, "cutoff", 40)`. The telnet console takes one
  client at a time, so stop `live.py --watch` first, or use the serial console or the HDMI screen's (F12).
- **Several scripts at once** are fine: one for the drums, one for the
  bass. Each file is a script of its own, replaced on its own.
- **Turn knobs from code:** anything with a name moves, at audio rate,
  with `curves.play` ([Curves](using_lua.md#curves)) or a modulation route ([Modulation](using_lua.md#modulation)).
- **Other live-coding systems** (SuperCollider, Sonic Pi, TidalCycles, a
  browser) can play MiniDexed and move its parameters over OSC, with
  `network.osc = true`: see [OSC](configuring.md#osc).
- **Without a network,** a script can be sent over MIDI:
  `tools/lua-sysex.py load pattern.lua --port "MiniDexed"`. It replaces the
  running version the same way, without the bar-line wait.
- **To stop reloading** files sent over FTP, set `lua.live_reload = false`.
