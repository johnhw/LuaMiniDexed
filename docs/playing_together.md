# Playing together, looping and tuning

Give players separate parts on one Pi, play a drone underneath them, or
record a long session. For one keyboard playing a split or a set of
presets, start with [Play and organise performances](performances.md).

[Separate tunings](#a-tuning-for-each-part) · [Hold a drone](#a-drone) · [Record a long take](#an-hour-recorded) · [Make loops](#loops-that-drift-apart) · [Repeat a chance piece](#chance-and-the-same-again) · [Set up several players](#several-people-at-one-box)

## A tuning for each part

Copy your Scala files (`.scl`) to `tuning/` on the card. On each TG,
choose **Scale** and select the file you want for that part. Choose
**As settings** to inherit the global `tuning.scale`, or **Equal** for
equal temperament. Save the performance to keep your choices. Here is the
equivalent in a performance file.

```lua
tg = {
  { voice = 11, channel = 1, tuning = "harry7.scl" },
  { voice = 21, channel = 2, tuning = "19edo.scl, middle_c.kbm" },     -- with a keyboard mapping (.kbm)
}
```

- **A note that sounds as you turn Scale moves to its new pitch at once.** Detune and the pitch bend move what sounds, too.
- **A script** can give a TG a tuning of its own making: `tuning.set(tg, hz)`. On the DX7 the notes that sound keep their pitch until
  `tuning.retune(tg)`. The tuning goes when the script does.

## A drone

Reserve a TG for the drone and set its channel to **Off**, so the
keyboard plays your other parts. A shared part can steal a held drone
note when it runs out of polyphony. To give the drone some movement,
try a slow `smooth` LFO, such as 0.05 Hz.
[Modulation](configuring.md#modulation)

```lua
-- lua/library/drone.lua: Performance > Scripts, On; then save the performance
local hooks = require "hooks"
local synth = require "synth"
hooks.on("performance.applied", function()
  for _, note in ipairs { 36, 43, 48 } do synth.note_on(8, note, 80) end      -- TG 8
end)
```

An All Notes Off ends it, until the performance is loaded again; with `midi.notes_off_by_device` ([below](#several-people-at-one-box)), and TG 8's channel off, a keyboard's does not.

## An hour, recorded

Use **Record → Mode → Start to stop** and **Record → Saving → Background**
before a long session on a supported Pi. Press **Rec/Stop** at the beginning
and end. To have those modes ready at boot, set these lines in `minidexed.lua`.

```lua
record.mode = "once"            -- from a start to a stop. In the menus: Record > Mode, Start to stop
record.save = "background"      -- written as you play, as long as there is room. Record > Saving, Background
```

Allow roughly 1.4 GB per hour for stereo at 48 kHz in the default float
format. After a power cut, LuaMiniDexed tries to repair the unfinished
WAV at the next boot or when you reconnect its drive. An interrupted file
may lose its last ten seconds and the MIDI and performance files, which
are written when recording ends. Let the recorder finish saving before
removing the card or drive. [Background recording](configuring.md#recording-in-the-background)

## Loops that drift apart

1. Enable [`looper.lua`](../examples/scripts/looper.lua) under
   **Performance → Scripts**. Open **Looper** from the top menu.
2. Pick **Track** 1 and set **Beats** to 7. Select **Loop** to arm it
   and start playing on the next bar. It begins repeating once it has
   recorded the chosen length.
3. Repeat with lengths of 8 and 9 on two other tracks. Each repeats on its
   own cycle. Use **All** to stop or start them together. Enable **Free**
   if the loops should keep their relative positions when external MIDI clock
   restarts.
4. Save the performance to keep the loops. When loaded, they are stopped
   until you start them. If a TG is assigned to a particular MIDI device and
   stays silent on loop playback, check its **Device** filter. The looper
   plays MIDI through the scripts and does not originate from that keyboard.

For loops typed instead of played, see [`live_coding.md`](live_coding.md).

## Chance, and the same again

- [`chance.lua`](../examples/scripts/chance.lua) plays notes of a range at random. **Piece** at *New* makes another each time and shows its number;
  that number in Piece plays the same notes again.
- **All that is random is new at each start** (the arpeggiator's Random, Randomize, `math.random` in a script). The log says the number that it began from;
  `lua.random_seed = 668` begins from that one at every start.
- **In a script of your own,** `rng.new(668)` gives numbers that nothing else draws from, so the piece comes back whatever else plays:

```lua
local rng = require "rng"
local r = rng.new(668)
print(r(1, 6), r(1, 6), r())    -- a die, twice; and a number from 0 to 1
```

## Several people at one box

1. **A TG for each player.** Every keyboard is often on channel 1: in each TG's menu, **Device** says which one it hears.
2. **What one player sends should stay theirs:**

```lua
midi.notes_off_by_device = true         -- a keyboard's All Notes Off ends only the notes of the TGs that hear it, and the loops it played in
midi.program_change = false             -- no keyboard changes a voice or the performance
tempo.source = "internal"               -- nobody's clock takes the tempo
```

   All Sound Off (CC 120) and System Reset still silence everyone: a panic has to work.
3. **Lock the panel:** the main menu's **Lock**, the action `lock`, or `controls.locked = true` to start so. The knobs, buttons and menus then only say
   *Locked*. **Hold any knob or button for two seconds** to open them. A panic works all the time: a button with that action, or a long press of the volume knob (so open the panel with the menu knob, if nothing is to stop).
4. **The volume knob** says what it does: its click mutes, and turned up it is heard again.
5. **Begin and end in silence:** load the performance before the guests come. At the end turn the volume down, then mute.

`tempo.source` is [explained here](configuring.md#midi), the rest under [MIDI](configuring.md#midi) and [Controls](configuring.md#controls).
