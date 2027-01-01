# Play and organise performances

A **voice** is one sound, such as an electric piano. A **tone generator** (TG)
is a part that plays a voice, with its own volume and MIDI input.
A **performance** is the whole setup, including the parts and effects.
You can play it from one keyboard, or give each part its own MIDI track.

[Keep a favourite](#keep-a-favourite-or-an-edit) · [Show what it can do](#show-what-it-can-do) · [Layer or split](#layer-or-split-one-keyboard) · [DAW setup](#set-up-parts-for-a-daw) · [MIDI recall](#recall-with-midi) · [Prepare for the stage or classroom](#prepare-for-the-stage-or-classroom) · [Packs and USB drives](#share-sounds-packs-and-usb-drives) · [Use the text console](#use-the-console-without-a-display)

## Keep a favourite or an edit

Open **Performance → Load** and play a few notes as you browse. By
default, highlighting a name loads that performance. If you have set
`performance.select_to_load`, press the knob or **Enter** first. Find the original release sound, **First Light**, in
bank 127 if you want it again.

| What you want | Which option to use |
|---|---|
| Make this the power-on sound | **Performance → Save → Use at start**, then confirm **Yes**. It writes the current setup to the startup slot on the card. |
| Keep a separate version in the bank | **Performance → Save → New**. Give it a name you can find again. If the bank is full, **New** finds a bank with space. Look up the result under **Performance → Load** or with `perf` on the console. |
| Update the saved version you loaded | **Performance → Save → Overwrite**, then confirm **Yes**. |
| Keep one FM voice for another setup | **Tone → TG … → Edit Voice → Keep** puts it in the Favourites bank. For the whole setup, use one of the performance options above. |

For a first check, load another performance and return to the one you
saved. If you chose **Use at start**, check it after a power cycle when
you have finished saving.

To build a new performance from parts of others, use **Performance → Take TGs**. [How it works](configuring.md#where-they-live)

## Show what it can do

Bank 126, **Showcase**, has performances that each show one thing: a split, macros, an arpeggio, a band of several synths. Each plays by itself until you
strike a key, and the display says what to try. [What each shows](../examples/performances/README.md)

**Macros** change any performance as you play. **Performance → Macros** has five in every one that has none of its own: Brighter, Longer, Reverb, Echo and Darker. At 0 the sound is as it was.
[What they move, and how to put them on knobs](configuring.md#macros)

## Layer or split one keyboard

1. Give two TGs the same **Channel** and choose a **Voice** for each. Try
   piano on TG 1 and a pad on TG 2. Play a chord and lower one part's
   **Volume** until the balance is right.
2. For a split, choose the part for the upper range. Open its
   **Note Limits → Split**, press **Select**, and play the first key that
   should belong to the upper part. Any other TG on that channel whose range crosses the split then ends
   just below it. Use **Low** and **High** per TG if you want different ranges
   for individual parts.
3. Play both sides of the split and check the two keys next to the boundary.
   Use **Fade** in **Note Limits** if you want the parts to blend.
4. Save as **New**, then load it again to check the result.

Use each TG's **Volume** control to balance the parts, then save the
performance. Use **Master Volume** to adjust the room level afterward. [Note limits and soft layers](configuring.md#soft-layers)

## Set up parts for a DAW

1. Connect the DAW's MIDI output through a MIDI interface, over the network,
   or directly by USB with a [supported USB gadget setup](settings.md#usb).
   Route the Pi's audio output back to your audio interface if you want to
   record it into the DAW.
2. Give each MIDI track a channel. For example, send bass on 1, keys on 2
   and percussion on 10. In the corresponding TG menus, set **Channel** to
   match, choose the **Voice**, and use **Device** if you want the TG to
   listen to one input only. Turn unused TGs' channels **Off** if they
   should stay silent. For drums, set **Synth** to *Drums*, or to the sampler with a
   SoundFont kit. [Other synths](configuring.md#other-synths)
3. Solo each track in the DAW and check that only its intended part follows.
   If every part plays, check for channels set to **Omni**. If you need
   separate audio tracks, record one part at a time from the stereo mix,
   or set up a supported [multichannel output](configuring.md#sound).
4. If you use a tempo-synced effect or script, send MIDI clock from the
   DAW and check **MIDI → Clock**. **Auto** follows incoming clock when
   present. Use **Internal** when the Pi should keep its own tempo.
   If you use the example arpeggiator, enable the script in
   **Performance → Scripts**, set its **Mode** and check which parts it
   affects before you record: as it comes it takes the keys of every channel, so set its **Channel** to the part's.
   [MIDI clock](configuring.md#tempo-and-midi-clock) · [Arpeggiator example](../examples/scripts/README.md)
5. Save the performance and write down its bank and program. Test recall
   before using the DAW project for a session.

## Recall with MIDI

Set **Performance → PC Channel** to a channel reserved for selecting performances.
Set the controller or DAW to send the bank and program on that channel.
A program change on a playing TG's channel normally selects a **voice**.
That can replace the sound of every TG listening on that channel. The display
says so (`2 TGs`, `Program`, the voice), and undo brings the sounds back, edits
and all: press and turn the menu knob left in a list, **Undo** in the main menu, or Ctrl+Z.

MIDI numbers on the wire start at 0. For example, to recall performance 1
from bank 2, send Bank Select MSB 0 and LSB 1, then Program Change 0.
Check whether your controller or DAW labels the first program **0** or **1**.
After sending the messages, verify the performance name on the box or
with `perf` on the console. A program change recalls a numbered slot from
1 to 128 in the selected bank.

- **The performance that already plays** is loaded again, but not over changes
  that you have not saved: then the display says `Edits kept`. (Many DAWs send
  the program again at each Play.) To have it as it was saved, press it in **Performance → Load**: that asks `Reload it?`.
- **Undo takes back a load,** and brings back the changes that it took, whether it came from a program change, a button, a pedal or the menus.
- **A bank or a number that is not on the card** loads nothing, and the display says so (`No bank 78`). If your keyboard always
  sends a bank number, choose one that is there, or give a bank's folder that number.
- **To let the echoes and the reverb ring on** into the next performance, turn on **Performance → Echoes Go On**. [What rings on](configuring.md#when-a-performance-loads)

To prevent incoming program changes from changing sounds, set
`midi.program_change = false` in `minidexed.lua`. Leave it enabled if you need
recall from a sequencer or foot controller. [Bank and program settings](configuring.md#programs-and-banks)

## Prepare for the stage or classroom

- **Set up before the session.** Save the starting performance and try a
  power cycle with the equipment you will use. Set the volume, and check how
  the [startup volume limit](configuring.md#the-volume) behaves.
- **Make changes deliberate.** Set `performance.select_to_load = true`
  to browse by turning and load with a press. Use **Lock** to prevent
  panel changes while playing. Hold the menu knob for two seconds to unlock
  without triggering panic on the volume knob.
- **Put sounds in order with a set list.**
  1. Set **Performance → Scripts → setlist** to *Always*. (With *On* it goes with
     the next performance.)
  2. Load each song's performance in playing order, and press
     **Performance → Add to Setlist** for each. It says which place it gets: `12: Ballad`. A performance that
     was never saved must be saved first.
  3. Step through the songs with the **Set List** menu, or assign `song_next` and `song_prev` to a pedal.

  The place in the list is kept: after a restart the first step loads the song that was on, and
  a program change to a song in the list moves the place to it. (Not in the boot mode `iron`, which
  writes nothing to the card: there it starts from the first.)

  To take a song out, or move one, edit the list: `setlist.lua` at the
  root of the card, for example `return { { bank = 127, perf = 1, name = "Opener" } }`.
  What you wrote there stays, comments too; `setlist.lua.bak` is the list before the last
  song was added.
  [Set-list example and actions](../examples/scripts/setlist.lua) · [Wire or assign a pedal](wiring.md#knobs-buttons-and-pedals)
- **Start the same each time.** Copy [`classroom.lua`](../examples/startup/classroom.lua) to the card as
  `lua/startup.lua`: it takes Overwrite, Use at start and SD Card out of the menus, and leaves New, so pupils
  can keep their work and the box starts with the sound you set. Venue EQ, learnt CCs, PC Channel, Clock and [some others](configuring.md#what-is-kept) stay as a pupil leaves them, in `venue-eq.lua`, `midi-learn.lua` and `as-left.lua`. Delete
  those files to have them as they were.
- **Decide where work should be saved.** For a shared classroom, keep a backup
  of the common card. In normal mode pupils can save their work with **New**
  or export it. If you run in a read-only mode, test the save or export route
  you want pupils to use before the lesson.
  [Boot modes and unlocking](configuring.md#read-only-iron-and-lockdown)
- **Practise stopping a stuck note.** On the standard panel a long press of
  the volume knob is panic; **Panic** in the main menu is on every box. [Other ways to stop the sound](troubleshooting.md#stop-the-sound-quickly)

## Share sounds: packs and USB drives

A **pack** is an ordinary folder, or a zip of one, that has the card's own
folders in it and a README that says what it is and who made it:

| Folder in the pack | What it holds |
|---|---|
| `performance/001_Name/` | a bank of performances: `000001_Name.lua` and so on, or `.json` |
| `sysex/` | DX7 voice banks, `.syx` or `.zip`, by any name and in any folders |
| `controllers/` | [controller files](configuring.md#controller-files): what is on a keyboard |
| `lua/library/` | scripts that its performances need |
| `soundfonts/` | SoundFonts (`.sf2`) for the sampler, and [SFZ files](../src/cores/sampler/README.md#sfz-files) with their WAV files |
| `tuning/` | Scala scales (`.scl`) and keyboard mappings (`.kbm`) |
| `samples/` | WAV files for the sampler, the pad and the granular synth; a folder in it is a drum kit or an instrument ([how](../src/cores/sampler/README.md#wav-files)) |

Leave out what you do not need. Pass it on however you like.

**To play one from a USB drive,** unzip it to the top of the drive, so that
`performance` and the others are there, and plug the drive in. Nothing is copied:

- Its performance banks come after the card's own, from bank 129 on. Your
  program changes still reach the banks that they did.
- Its voices are in the [Library](configuring.md#the-library), in a folder with the drive's name.
- Its controller files are used, unless the card has one for the same keyboard.
- The WAV files and soundfonts that its performances name are played from the
  drive (`samples`, `soundfonts`); the card's are used for what is not there.
- Its scripts do **not** run until you say so: Performance → USB Drive →
  Scripts, each time it is plugged in. A script can do anything on the box,
  so say yes only to those you trust. A performance that needs one plays
  without it, and Problems says so.

Take the drive out and they are gone again. What plays, plays on.

**To keep it,** choose Performance → USB Drive → Install, and leave the drive in until
it says *Installed*, and how many files are new. Large files take their time.

- Nothing on the card is written over: a file that is there
  already is *kept* as it is.
- Files of no kind that is used here are *left out*, and named in the log.
- Its voice banks go to the Library, in a folder with the drive's name.
- Its WAV files, soundfonts and scales are in the
  menus' lists after the next start.
- Scripts are copied only if you have allowed them.

To install a pack without a USB drive, copy its folders to the card on a
computer, or [over the network](configuring.md#network).

## Use the console without a display

You can choose and verify sounds from a text terminal, including with a
screen reader. Connect to the [serial or telnet console](using_lua.md#the-serial-console)
first. Telnet has no password and is intended for a trusted local network.

| What you want | What to type |
|---|---|
| Check the name of the performance now playing | `perf` prints its name, number and bank, and which one the Pi starts with. |
| Start with this sound from now on | `perf start` |
| See what the menus show, and use them | `menu` says what a display would show. `menu up` and the like move, and `menu goto /TG1/Voice` goes to an item. |
| Pick a bank and list its sounds | `perf bank 127` selects bank 127 for browsing, if present. Then type `perf list`. |
| Load a sound from that bank | `perf load 1` loads number 1. Wait for the result before playing. |
| Set the master volume | `set sound.master_volume 40` sets the level on a scale of 0–127. Start low. |
| Save edits to the current performance | If the current performance has a file, `perf save` overwrites it without asking. Wait for the result and file path. Use export for a separate copy. |
| Export a separate copy | `perf export SD:/my-performance.json` writes a JSON copy to the card on a writable setup. |

[Performance file locations and format](configuring.md#performances)
