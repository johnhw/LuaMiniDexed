# A set from a tablet

Launch phrases, move faders and see what is playing from a tablet with TouchOSC (or another OSC
surface), while a hardware sequencer supplies the MIDI clock and its own notes. This guide uses the example script
[`cues.lua`](../examples/scripts/cues.lua). Each cue starts on the next bar of the sequencer's clock, and the tablet can go and
come back without disturbing the set.

[Set up](#set-up) · [The layout](#the-layout) · [The script](#the-script) · [Rehearse the clock](#rehearse-the-clock) · [When something goes wrong](#when-something-goes-wrong)

You need the Pi and the tablet on one network ([Network](configuring.md#network)), the sequencer on a MIDI input, and a
way to put files on the card. Anyone on that network can send OSC, so use one of your own on stage.

## Set up

1. Copy `lua/library/cues.lua` on the card to `lua/scripts/cues.lua`. Scripts in `lua/scripts/` load at every start.
2. Add these lines to `minidexed.lua`, and restart.

   ```lua
   network.osc = true              -- on UDP port 8000
   network.osc_reply_port = 9000   -- where the tablet listens; 0: the port it sends from
   tempo.source = "midi"           -- the beat waits if the clock is lost
   ```

   With `tempo.source = "auto"` the internal tempo goes on by itself when the clock is lost: choose it if the phrases must
   go on, though no longer in time with the others.
3. In TouchOSC's connections, make an OSC one: the Pi's address (the display shows it at the start) or name, send port 8000,
   receive port 9000.
4. Try it with one button that sends `/ping`. The answer is `/pong`. No answer: check the address, both ports, and that the tablet
   and the Pi are on the same network.

## The layout

| Control | Sends | Is told |
|---|---|---|
| A button for each cue, momentary | `/cue/go/bass` with 1 when pressed, 0 when let go | |
| Button *Cancel* | `/cue/cancel` with 1 | |
| Button *Stop* | `/cue/stop` with 1 | |
| Button *Refresh* | `/cue/state` with 1 | *Playing*, *Waiting*, *Clock* and the XY pad; a fader has an address of its own (below) |
| Button *Let go* | `/midi/release` with 1 | |
| Label *Playing* | | `/cue/playing` with the cue's name, as it starts; `-`: none |
| Label *Waiting* | | `/cue/waiting` with the cue that waits for its bar |
| Label *Clock* | | `/cue/clock`: `ttyS1 120`, `LOST: ttyS1`, `ttyS1: press Start` |
| XY pad | `/cue/xy` with x and y, 0 to 1 each | `/cue/xy`, after *Refresh* |
| A fader | `/tg/1/reverb_send/norm` with 0 to 1 | the same address, after `/get/tg/1/reverb_send/norm` |

- **A press is one cue.** The 0 of the button's release does nothing. Pressing twice before the bar is still one cue, and
  another cue's button takes the place of the one that waits.
- **A fader needs no script.** Its address names the setting ([OSC](configuring.md#osc)); `/norm` makes it 0 to 1. A second
  button that sends `/get/tg/1/reverb_send/norm` brings it up to date.
- **Nothing old when the tablet comes back.** The Pi tells the tablet nothing that moves a control unless it is asked: press
  *Refresh* after a reconnect, before you touch a fader. In the layout, let no control send a value because it has *received*
  one, nor as the layout opens.
- **If the pad's axes are swapped,** swap the two names of `XY` in the script.

The messages were tried with a computer in the tablet's place. What TouchOSC sends by itself as it reconnects depends on your layout: try
it at the rehearsal, with the tablet's Wi-Fi off and on again.

## The script

Edit your copy of `cues.lua`. Two tables near its top are yours to change: `XY`, the pad's two settings, and `Cues`.

```lua
local Cues = {
  bass = { channel = 1, notes = {
    { 0, 36, 0.5 }, { 0.75, 36, 0.25 }, { 2, 34, 1.5, 110 },    -- beat, note, length in beats, velocity
  } },
}
```

A cue can be a MIDI file too, and go round until the next one:

```lua
local Cues = {
  drop = { file = "SD:/songs/drop.mid" },
  groove = { file = "SD:/songs/groove.mid", loop = true },
}
```

A file plays at the sequencer's tempo, whatever tempo was saved in it, on the channels it has. A loop is as long as the
file, in whole bars. **MIDI → Time Sig** says how long a bar is (4/4 as it comes). A cue whose file is missing has no address, and the log says why. The notes are on the beat to
about 3 ms, whatever else the scripts do.

A new cue here has the address `/cue/go/` and its name. Give the cues a channel that no other player uses. Load it again
with `script load cues` on the console, or [as you edit](live_coding.md); its old addresses go with the old version.

## Rehearse the clock

1. Press Start on the sequencer. *Clock* shows its input and tempo.
2. Tap a cue just before a bar. *Waiting* shows it, then *Playing* on the bar.
3. Press Stop, then Continue. The phrase falls silent, and goes on from where it was. What waits still waits.
4. Press Start. Both are forgotten: the beat is 0 again, and a cue from the last run would come round again at its old bar.
5. Pull the sequencer's MIDI cable. *Clock* shows `LOST`, and the beat waits. Plug it in and press Start, on everything that
   follows the clock, the lights too: the clocks that were missed are not made up.
6. Restart the Pi while the sequencer runs. The clock gives it the tempo and not the place in the song, so *Clock* shows
   `press Start` and no cue is taken. Press Start on the sequencer, or Stop and Continue if it sends its Song Position.

The console's `tempo` says the same at length: which device is followed, and whether its clocks still arrive. If two devices send a clock,
the first is followed until it has been silent for half a second; then another may take over, and *Clock* and the log
name it. Turn the clock off in the device that should not lead.

## When something goes wrong

| What happened | What to do |
|---|---|
| The tablet dropped off the Wi-Fi | Nothing stops: the clock, the wired parts and the phrase go on, and the faders' last values stay. When it is back, *Refresh* |
| The wrong cue waits | *Cancel*. What plays goes on |
| The phrase must end now | *Stop*. Only the script's own notes end |
| A note from the tablet hangs (a layout with keys, whose release was lost) | *Let go*: `/midi/release` ends what came by OSC, and nothing else |
| All else | A panic (`/action/panic`) ends every note of everybody |

A script of your own can do the same. The phrases are [`sequence`](using_lua.md#phrases-and-midi-files-on-the-beat)'s, which can also mute and
transpose their parts, and change what is still to come. In [Using Lua](using_lua.md#in-time-with-the-music), see `tempo.at`, `tempo.follows` and the hooks
`tempo.start` and `tempo.clock`. `osc.map`, `osc.reply` and `osc.send` are in the [OSC](configuring.md#osc) part of the settings guide.
