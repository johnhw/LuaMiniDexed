# Playing together, looping and tuning

Give players separate parts on one Pi, play a drone underneath them, or
record a long session. For one keyboard playing a split or a set of
presets, start with [Play and organise performances](performances.md).

[Separate tunings](#a-tuning-for-each-part) · [Hold a drone](#a-drone) · [Record a long take](#an-hour-recorded) · [Make loops](#loops-that-drift-apart) · [Repeat a chance piece](#chance-and-the-same-again) · [Set up several players](#several-people-at-one-box)

## A tuning for each part

Copy your Scala files (`.scl`) to `tuning/` on the card. In the built-in first sound all
eight TGs play together (Channel is *Omni*): give each part's TG a channel of its own, and turn the
others' **Channel** to *Off*, or you hear the scales on top of each other. On each TG,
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

- **Where the scale starts:** with no mapping, its 1/1 is on middle C (key 60) and its steps go up key by key. The A above
  (key 69), the scale's ninth step from there, is 440 Hz, and the 1/1 is as far under it as the scale says: not 261.6 Hz, unless its ninth step is
  where equal temperament has it. For another key or pitch, use a `.kbm`.
- **A file with a mistake in it** does not play: the display says *Bad scale*, **Problems** says what is wrong, and the TG plays the settings' scale.
- **A note that sounds as you turn Scale moves to its new pitch at once.** Detune and the pitch bend move what sounds, too.
- **A script** can give a TG a tuning of its own making: `tuning.set(tg, hz)`. On the DX7 the notes that sound keep their pitch until
  `tuning.retune(tg)`. The tuning goes when the script does.

## A drone

There are two ways: a switch in the menus, for a drone that you play, and a script, for one that begins by itself.

**In the menus:** TG menu → **Drone**, On. Each key you play then goes on when you let it go, until you play it again. Turning Drone Off ends them all. In mono there is one note at a time. Pedals work as always. A performance keeps the switch, not the notes: once loaded, it waits for a key. It needs a voice that holds as long as a key does, such as **PIPES 1**: a bell or a piano dies away all the same.

A panic (All Sound Off, CC 120) ends such a drone. An All Notes Off does not, so a visitor's keyboard cannot stop it. The [granular synth](../src/cores/grain/README.md#what-another-tg-plays) can make a cloud of what you play over it.

**By itself, as the performance is loaded:** a script. It plays notes like any others, so an All Notes Off ends these.

Reserve a TG for the drone and set its channel to **Off**, so the
keyboard plays your other parts. Give it a voice that holds as long as its key does, such as
**PIPES 1** or **E.ORGAN 1** (18 and 17 of the built-in bank): most pianos and plucked voices die away in seconds. A shared part can steal a held drone
note when it runs out of polyphony. To give the drone some movement,
try a slow `smooth` LFO, such as 0.05 Hz.
[Modulation](configuring.md#modulation)

```lua
-- lua/library/drone.lua: Performance > Scripts, On; then save the performance
local hooks = require "hooks"
local performance = require "performance"
local synth = require "synth"
local TG, Notes = 8, { 36, 43, 48 }

local function stop() for _, note in ipairs(Notes) do synth.note_off(TG, note) end end
local function start()
  stop()
  for _, note in ipairs(Notes) do synth.note_on(TG, note, 80) end
end

hooks.on("performance.applied", start)          -- each time the performance is loaded
if not performance.loading() then start() end   -- and as you turn it On
return { unload = stop }                        -- Off, or another performance: silent
```

**If a guest's keyboard ends it:** an All Notes Off and an All Sound Off (CC 120) both do, whoever sends them.

- To have it back, turn the script Off and On, or give a button the action `perf_reload`, which loads the performance again:
  `controls.buttons = { { pin = 16, click = "perf_reload" } }`. What you changed and did not save goes, but undo brings it back. (A press on the performance in Load does not help: if
  nothing was changed, it says only that it plays.)
- To keep a keyboard's All Notes Off from ending it, set `midi.notes_off_by_device` ([below](#several-people-at-one-box)) and leave TG 8's channel off. An All Sound Off still ends it.
- A System Reset also empties loops that were not saved, so save the performance first.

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
   recorded the chosen length. Beats are whole numbers.
3. Repeat with lengths of 8 and 9 on two other tracks. Each repeats on its
   own cycle. Use **All** to stop or start them together. Enable **Free**
   if the loops should keep their relative positions when external MIDI clock
   restarts.
4. Save the performance to keep the loops: another performance stops them as it loads, and those that were not saved are gone (undo
   the load to have them again). When loaded, they are stopped
   until you start them.

A loop holds what you played, not its sound: it plays on the TGs that hear your keyboard's channel. Two loops played on one
channel therefore have one sound. For another, change the keyboard's channel before you record the next.

With a keyboard for each player, a loop plays on the TGs whose **Device** heard it as it was
played, and not on the others'. A loop saved by an older release does not know its keyboard: only TGs with
**Device** at *Any* play it, so record it again.

For loops typed instead of played, see [`live_coding.md`](live_coding.md).

## Chance, and the same again

- [`chance.lua`](../examples/scripts/chance.lua) plays notes of a range at random. **Piece** at *New* makes another each time and shows its number;
  **Keep** puts the number that plays into Piece, so the same notes come again, and saving the performance keeps it.
- **All that is random is new at each start** (the arpeggiator's Random, Randomize, `math.random` in a script). The log says the number that it began from;
  `lua.random_seed = 668` begins from that one at every start.
- **In a script of your own,** `rng.new(668)` gives numbers that nothing else draws from, so the piece comes back whatever else plays:

```lua
local rng = require "rng"
local r = rng.new(668)
print(r(1, 6), r(1, 6), r())    -- a die, twice; and a number from 0 to 1
```

## Several people at one box

1. **A TG for each player.** Every keyboard is often on channel 1: in each TG's menu, **Device** says which one it hears. A USB keyboard shows by its own name, the DIN input as *MIDI DIN*.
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

More on [the tempo's source](configuring.md#tempo-and-midi-clock), [the MIDI settings](settings.md#midi) and [the panel's actions](configuring.md#controls).
