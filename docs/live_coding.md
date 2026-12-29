# Live coding

MiniDexed can be played by code that you change while it runs. Edit a Lua
script on your computer and save it: a moment later the Pi is running the
new version, without a reboot and without stopping the sound. If the new
version has a mistake, the old one keeps playing.

This page gets you started. [Using Lua](using_lua.md) covers what scripts
can do, and [Lua API](lua_api.md) lists the functions.

## Set up

The scripts go to the Pi over the network, so turn it on in `minidexed.lua`:

```lua
network.enabled = true
network.type = "wlan"        -- or "ethernet"
network.ftp = true           -- to send the scripts
network.telnet = true        -- to see how each reload went; --sync needs it
```

FTP and telnet are off as the card comes.

For Wi-Fi, the card also needs `wpa_supplicant.conf` with your network's
name and password (see [Network](configuring.md#network)). When the network
is up, the display shows the Pi's IP address for a moment. On most networks
the name `MiniDexed.local` works too.

FTP and telnet have no encryption, and telnet no password: use them on a
network you trust.

On the computer you need Python 3 and the [`tools/`](../tools/) folder from the
release's image or files zip, or the source.

**If you have given FTP a name and password of your own** (`network.ftp_user`,
`network.ftp_password`), [`live.py`](../tools/live.py) takes them from the environment. On a Mac or Linux:

```
export MINIDEXED_FTP_USER=admin MINIDEXED_FTP_PASSWORD=yours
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

It plays on MIDI channel 1. Now change something (the notes, `1/4` to
`1/8`, the velocity) and save: [`live.py`](../tools/live.py) sends it again, and the new
version takes over. Ctrl-C stops watching; the script goes on playing.
Without `--watch`, `live.py` sends the file once.

With telnet on, [`live.py`](../tools/live.py) shows how each reload went:

```
lua/scripts/pattern.lua (412 bytes)
00:41:07.12 lua: scripts: unloaded pattern
00:41:07.13 lua: scripts: loaded pattern from SD:/lua/scripts/pattern.lua
script pattern: loaded
```

Any FTP client works too: copy the file into `lua/scripts/` on the Pi.
(lua-1.5 and earlier reboot when the client disconnects
with `QUIT`, as most do.)
Deleting it there stops the script.

## On the beat

By default a new version starts as soon as it arrives. To have each one
start on the next bar line instead:

```
python3 tools/live.py --ip 192.168.1.50 --watch --sync 4 --bpm 110 pattern.lua
```

`--sync 4` waits for the next bar of 4 beats, and `--bpm` sets the tempo
and starts the beat from now. The script is still checked as soon as it
arrives, so a mistake shows at once. With MIDI clock coming in, the bar
follows it, and while that clock is stopped a new version starts at once.
`--sync 0` goes back to starting at once. (From a script or the console,
the same is `require("live").sync(4, 110)`; the setting is
`lua.live_sync`.)

## When it goes wrong

A mistake in what you just sent does not silence what was playing:

- **The new version doesn't compile:** it is refused, and the old one goes
  on.
- **It fails while loading,** or **a handler or task of it fails in its
  first 5 seconds:** the old version is loaded again, from its start.
- **It fails later than that:** the part that failed stops, and stays stopped; the rest goes on. Send the script again to have it back. So play each branch of new code
  once, soon after you send it.

The error appears in [`live.py`](../tools/live.py)'s output (with telnet on), in the log, and
on the display (`ERROR: kept`), and the fault LED lights. The last version
that worked is kept on the card as `NAME.lua.bak`, and is loaded at boot if
`NAME.lua` is broken.

If things get out of hand, All Notes Off silences the notes that are
sounding. MIDI System Reset goes further: it also stops the scripts' tasks and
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
  MiniDexed.local`): `lua require("synth").set(1, "cutoff", 40)`.
- **Several scripts at once** are fine: one for the drums, one for the
  bass. Each file is a script of its own, replaced on its own.
- **Turn knobs from code:** anything with a name moves, at audio rate,
  with `curves.play` or a modulation route (see [Using Lua](using_lua.md)).
- **Other live-coding systems** (SuperCollider, Sonic Pi, TidalCycles, a
  browser) can play MiniDexed and move its parameters over OSC, with
  `network.osc = true`: see [OSC](configuring.md#osc).
- **Without a network,** a script can be sent over MIDI:
  `tools/lua-sysex.py load pattern.lua --port "MiniDexed"`. It replaces the
  running version the same way, without the bar-line wait.
- **To stop reloading** files sent over FTP, set `lua.live_reload = false`.
