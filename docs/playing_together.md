# Drones, tunings, loops and chance; and playing together

For slow, strange or shared music: a tuning for each part, a note that sounds for an hour, loops that drift apart, notes drawn by chance
that you can have again, and one box in the middle of a room that several people play. Everything here is explained in full elsewhere;
this page says what goes together. The settings below go in `minidexed.lua` on the card.

## A tuning for each part

Put your Scala files (`.scl`) in the folder `tuning` on the card. Then each TG's menu has **Scale**: *As settings* (the setting
`tuning.scale`, for every TG), *Equal*, or one of your files. Save the performance, and the tunings are in it. In the file it is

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

- **Give it a TG of its own, with the channel off,** and let a script hold its notes. On a TG that is also played, a new note past the
  polyphony takes the oldest one, which is the drone, and a key let go ends the drone's note of the same key.
- **Something slow in it:** a voice with a long release, and an LFO of [the modulation](configuring.md#modulation) at 0.05 Hz, shape `smooth`.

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

As the card comes, the recorder keeps the last 15 minutes, and the sound stops while it saves. For a long take:

```lua
record.mode = "once"            -- from a start to a stop. In the menus: Record > Mode, Start to stop
record.save = "background"      -- written as you play, as long as there is room. Record > Saving, Background
```

An hour of stereo is 1.4 GB. If the power goes, all but the last ten seconds are kept, but not the MIDI file and the patch, which are
written after the end. `record.start()` in a script records from the start-up performance's first note
([Recording](configuring.md#recording)).

## Loops that drift apart

The example script [`looper.lua`](../examples/scripts/looper.lua) has four tracks. Give each a length in **Beats** (7, 8 and 9, say) and record
into it: each goes round by itself. **All** stops them, and starts them together. They are saved with the performance.
Turn **Free** on if someone's clock may start again while they play: they then keep their places to each other.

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
