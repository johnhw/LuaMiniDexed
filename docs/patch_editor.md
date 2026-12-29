# The patch editor

The patch editor edits a whole MiniDexed performance in a web browser: every
TG's voice and settings, and the effects. It runs the Pi's own sound engine
(compiled to WebAssembly), so what you hear while you edit is what the Pi
plays. When you are done, you send the performance to the Pi over MIDI, or
export it as a file and copy it there.

The editor does not follow the Pi as you edit: a performance goes across
when you send it (**Pi over MIDI…**), or as a file on the SD card or over FTP.
To change the Pi's sound itself as it plays, open the [live page](#the-live-page).

## Starting

The editor is one file, **`minidexed-editor.html`**, a download of its own in each
release (from lua-1.7 on). Open it in Chrome or Edge, from the disk: a double click will do. It
needs no installation, no server and no network. Its Live page is
`minidexed-live.html`: put it in the same folder, as each links to the other. Both are also in the
release's `MiniDexed-VERSION-editor.zip` and in the files zip, in the folder `patch_editor`.

**As a site,** for a web server of your own or to change the editor: the folder
`site` in those zips, [`patch_editor/site`](../patch_editor/site/) in MiniDexed's source, is the same
editor in its separate files. A browser can't open those straight from the disk, so
they come with a small launcher, for Python 3 (Ctrl-C stops it):

```
python3 patch_editor/serve.py
```

The first time, it opens a demo performance: E.PIANO 1 on all eight TGs,
in unison (detuned between -6 and +6 cents), with no effects. After
that it opens where you left off: the browser keeps your edit, the undo
history aside, between visits.

**Sound:** a browser only starts sound after a click or a key, so the editor
opens with **Sound off**. The first click or key anywhere in the page starts it
(the button then reads **Sound on**); from then on only the button turns it off
and on again: a note played, from the keyboard or MIDI, does not.

At rest the sound sleeps, so an open editor costs next to nothing: after a
second of silence the engine stops running, and five seconds later the
browser's audio is paused too. The next note, edit, key or click wakes it in
a few milliseconds, and the button still reads **Sound on**. A MIDI file
playing keeps it awake.

## The page

- **The header,** in two rows:
  - **Editing:** the performance (pick, name, import, export), **Undo**,
    **Redo** and **Reset**; at the right, the layout (see
    [A TG's tab](#a-tgs-tab)), the theme (the editor's look, DOS until you
    pick another, which the browser keeps) and **All notes off**, which silences everything (also Esc).
  - **Playing:** **Sound**, **MIDI in** and where MIDI goes, the MIDI file
    player (see [MIDI in and MIDI files](#midi-in-and-midi-files)); at the
    right, the PC keyboard's range, the master volume, the mod wheel and
    the pitch bend.
- **The tabs:** one for each TG (TG 1 to TG 8), then **Performance**, then
  **Help** (this page). A TG's tab shows the name of its voice. Alt+1 to
  Alt+8 open a TG's tab, Alt+0 the Performance tab.
- **M** and **S** on a TG's tab mute it, or solo it (several can be
  soloed). They only affect what you hear here: they are not saved and not
  undone.

### A TG's tab

- **Synth**, first: which synth the TG plays, the DX7 unless you choose another ([Other synths](#other-synths)). What follows is the DX7's tab.
- **Library…** finds a voice among your DX7 files ([The library](#the-library)); **Compare** and
  **Mark** play the voice as it was ([Levels](#levels-and-comparing)).
- **Import…**, **Export TG…**, **Export voice…**, **Unison**, **Copy**
  and **Paste** (see [Files](#files), [Unison](#unison) and
  [Copy and paste](#copy-and-paste)).
- **Voice:** the bank and voice picker, the name, the algorithm (with its
  diagram), feedback, transpose, oscillator sync and pitch modulation
  sensitivity. Algorithms 33-128 are the Pi's scripts' own: the editor
  keeps the number, but plays and draws them as algorithm 1.
- **LFO** and **Pitch EG** (with the DX7II's range and velocity switch;
  **Random pitch**, the TX802's, is with the voice).
- **OP1 to OP6:** each operator's level, frequency, detune, keyboard
  scaling, rate scaling, sensitivities and envelope. **Extension** holds
  what a DX7 doesn't have: the operator's wave (and its parameters: a
  morph wave's Mix moves it from the sine to its shape, a `pd` or `ws` wave's in
  eight steps), the
  TX81Z's frequencies, EG shift, and the key curve (the editor plays every
  curve flat: the Pi's scripts define them). The **On** switch in an operator's
  title turns it off and on.
- **Output:** volume, pan (0 is left, 127 right), detune, the TG's overdrive
  (0 to 60 dB, before the volume and the filter; 0 is off), the reverb and
  delay sends, and a delay of the whole TG.
- **Filter:** the TG's filter: its mode (classic, svf or ladder;
  classic at cutoff 99 is no filter at all),
  cutoff and resonance, and what the mode has: the drive (svf and ladder), the
  output (svf: lowpass, bandpass, highpass or notch) and the poles
  (ladder).
- **Compressor:** the TG's compressor: its threshold, ratio, attack,
  release and pre-gain, with an **On** switch in its title.
- **Keys:** the MIDI channel and input, the key range, note shift, every
  Nth note, the velocity range (for velocity layers), and how far the edges
  of both fade, and on what curve
  ([soft layers](configuring.md#soft-layers)).
- **Playing:** mono or poly, the polyphony, the oscillators' phase
  (random, or in sync: see [Unison](#unison)), the pitch bend range, and
  portamento.
- **Controllers:** what the mod wheel, foot, breath and aftertouch move.
- **Responses:** the velocity and controller curves.

**Layout** in the header picks how a TG's tab is laid out. **Standard**
puts the voice's groups over the operators (three by two), with the TG's
groups (also three by two) beside them, or under them in a narrow window.
**Wide**, for a wide screen, has two rows: the voice's groups with the
TG's six beside them, all as tall as each other, then the six operators
in one row. **Phone**, for a small touch screen, has one column and larger
controls, and shows a TG a part at a time: the bar at the foot picks its
voice, an operator (OP1 to OP6) or the TG's own settings. The tabs are 1 to
8, FX (the Performance tab) and ? (this help). **Menu**, at the top, has the
rest: the sound and MIDI, the performance, the layout and theme, mute and
solo, and the TG's Import, Export, Unison, Copy and Paste.

Until you pick one, the editor picks it from the window each time it opens:
Phone for a phone or a window as narrow, Wide where all of it fits (about
2400 pixels across), otherwise Standard. The browser keeps one you pick.

### Other synths

**Synth**, at the top of a TG's tab, chooses what the TG plays: the DX7, **Pulse wave (square)**, a plain pulse wave with one
envelope, **Pad**, long soft waves made of a sound's harmonics, **SID**, the C64's sound chip, a whole one for each note, **Retro**, the sounds of old home computers and consoles, or **Sampler**, a player of SoundFonts. Each TG has its own, so one performance can have several.

- The voice you leave stays with the TG: choose the DX7 again, and it is back with its edits. Undo takes the choice back too.
- The panel is the synth's own: its voice, with its factory voices to pick from, and the TG's settings, without those
  that it does nothing by. In an **envelope**, drag A, D and R along for how long the attack, decay and release take, and S, or D, up and down for the
  sustain. The drawing shows no times: a longer stage is a higher value.
- **The Pad's envelopes** are the DX7's, drawn and dragged as an operator's are: a point sideways for its rate, up and down for its level. **Level by key** shows how loud each key is, by the output level, the break point, and each side's curve and depth.
- **The Pad, the SID, Retro and the Sampler** have two envelopes, **EG 1** and **EG 2**, and two **LFOs**, for each note by itself. They do nothing until a **route** takes one to what it is to move:
  **Add a route**, then choose the source, what it moves (→) and how far, in that thing's own units. A second source (×) scales it: vibrato as far as the mod wheel is up,
  say. Each envelope and LFO says in its title what it moves. × at the right takes a route out ([What moves each note](configuring.md#what-moves-each-note)).
- **A change in the Pad's Wave** makes the wave anew, which is heard about half a second after the slider rests; until then the old one plays. If it takes longer the title says how far it is.
- **A pad made from a WAV file on the Pi's card** keeps the file's name, and says that it is not here: a plain wave plays in its place, and all else is as on the Pi.
- **The SID's waves** are buttons: triangle, saw and pulse, any of them together as the chip has them, or noise alone; none is silent, but still
  synchronizes and rings the next oscillator. **Width** is the pulse's. **Chip**, over the filter, is the TG's own, not the voice's: it stays as you pick others.
  The curve is the filter as it is set, on that chip; what a route moves is not in it.
- **Retro** has two oscillators, each a pulse, a triangle, a saw or one of three noises: **noise** without a pitch, **metal** and **buzz** in tune. **Width** is the pulse's, and
  leans a triangle or thickens a saw. **Osc 1 to 2** is what the first does to the second: sync, ring or gate. **Bits** is how coarse the steps are (4, as most chips had; 0 is smooth),
  **Frames** how many times a second the envelopes and LFOs move it (50 or 60, as a game did; 0 is smooth).
- **The Sampler** plays the soundfont that is in the Pi's kernel, half a megabyte, fetched when a TG first plays it: until it is here the TG is silent, and **Soundfont** says how far it is. **Preset** is counted from 1, as program changes are; one
  that the font has not plays the nearest below it. The filter and **The font's envelope** add to what the font has: 0 is as it was made, and 10 steps of a time are twice as long.
- **A soundfont on the Pi's card** keeps its name, bank and preset, and the page says that it is not here: the built-in font plays in its place. A file that names a bank of the card's plays a built-in voice, and has its bank still
  when you export it, unless you change the voice.
- Eight Pads or SIDs with many notes each are hard work for a computer. If it is too much for the browser, a line at the foot of the page says so: play fewer notes, or fewer TGs.
- Compare, Mark, Copy, Paste, Unison and Match levels are the same for all. The library, **Export voice…** and **Export bank…** are for DX7 voices.
- **On a Pi it needs a kernel that has the synth,** and the releases have the DX7 alone ([Other synths](configuring.md#other-synths)). The editor
  plays it whatever your Pi has.

### The Performance tab

**Match levels** sets the TGs' volumes so that they are as loud as each other ([Levels](#levels-and-comparing)).

The performance's tempo, and the effects: **Drive** (the whole mix
overdriven), **Phaser** (or flanger: the settings of the type chosen
appear), **Reverb** (plate or
Dattorro; Dattorro's own settings appear when it is chosen), **Delay**,
**Chorus**, **EQ**, **Stereo** (the whole mix's width and position) and
**Compressor** (on the whole mix, last; off until switched on; the same
settings as each TG's), each with an **On** switch in its title.

Each value means exactly what it means in a performance file on the Pi:
the names, ranges and units are the same. Hover over a control to see what
it does and its range. In bold at the top is its name on the Pi: the
name a script, a CC, MIDI learn or a curve moves it by (`tg1.op3.level`,
`reverb.size`; see [Using Lua](using_lua.md)); at the foot, its OSC
address (`/tg/1/op3/level`, `/param/reverb/size`). A few have none, such
as a voice's name and the performance's own settings.

## Changing values

Every value is a slider:

| Do | To |
|---|---|
| Drag | Change it. Shift: finer. Ctrl: in coarse steps. |
| Click | Type a value. A choice: picks that one, or opens a menu. |
| Double-click, or Backspace | Back to the default |
| Arrow keys | A step (Ctrl: 10). Home and End: the ends. |
| Ctrl + mouse wheel | A step (Ctrl+Shift: 10) |
| A digit | Starts typing. Tab goes on to the next value. |

When typing you can write sums: `64-12`, `(1+2)*3`. Starting with `+`, `*` or
`/` changes the current value: `+5`, `*2`, `/2` (`-5` is just -5). `k` means
thousands (`2.5k`), and the unit may follow (`375 ms`). Nothing typed is the
default. Enter sets it, Escape cancels.

On a touch screen, slide a finger along a value to change it, or up and down to
scroll the page. A tap types a value.

### Envelopes

Each operator's envelope and the pitch envelope are drawn as the engine
plays them, with a handle at the end of each of the four segments:

- **Drag a handle** up or down to change its level, or sideways to change
  its rate (right is slower). The first few pixels of the drag decide
  which. Shift: finer.
- **Double-click a handle:** its rate and level back to the defaults.
- **Arrow keys,** with a handle selected: up and down its level, left and
  right its rate. Shift: steps of 10.

Time runs left to right on a log scale: a 1 ms attack is a sliver and a
20 s decay a long slope. Hover over a handle to see a ruler of times. The
gap after segment 3 is the key held; segment 4 is the release.

## Playing

The PC keyboard plays two octaves, by the keys' places (whatever your
keyboard's layout):

```
 2 3   5 6 7   9 0   =         the upper octave's black keys
Q W E R T Y U I O P [ ]        its white keys, from C
 S D   G H J   L ;             the lower octave's black keys
Z X C V B N M , . /            its white keys, from C
```

| Key | Does |
|---|---|
| Left, Right, or the keypad's / and * | An octave down or up |
| Down, Up | Velocity down or up |
| Space (held) | The sustain pedal |
| Shift+Left, Shift+Right (held) | Pitch bend down or up |
| Shift+Down, Shift+Up | Mod wheel down or up |
| Esc | Every note off, and the wheels at rest (as **All notes off**) |

The header shows the range and the velocity. Notes are named as the Pi's
menus name them, middle C (MIDI note 60) being C3: at first the Z key
plays C2. The notes play on the MIDI
channel of the TG whose tab is open, so every TG on that channel plays, as
on the Pi. A TG whose channel is off plays alone.

The header's **Volume** is the master volume (as the Pi's, 64 is -12 dB);
**Mod** is the mod wheel, and **Bend** the pitch bend, which springs back
when you let go.

## MIDI in and MIDI files

**MIDI in** plays the editor from a MIDI keyboard or controller connected
to the computer. Click it; the browser asks whether the page may use MIDI
devices. It then listens to every MIDI input, including ones plugged in
later, and shows how many there are; unplugging one lets go of the notes
held. Click it again to stop. Chrome, Edge
and Firefox have MIDI; Safari doesn't. The editor remembers whether it was
on.

**MIDI file…** opens a MIDI file (`.mid`, type 0 or 1). **Play** plays it
from the start and **Stop** stops it, letting go of its notes and pedals.
**Loop** plays it round and round. The time played shows beside it.
**All notes off** (Esc) stops it too.

Both play as the Pi does:

- **By channel** (the default): each message goes to the TGs on its MIDI
  channel, and to those set to omni. A file with several channels plays
  several TGs, each its own part.
- **To the TG shown:** every channel goes where the PC keyboard plays: the
  channel of the TG whose tab is open. Use it to hear a file's tune, or a
  keyboard set to another channel, on the TG you are editing.

What plays:

| Message | Does |
|---|---|
| Note on and off | The notes |
| Mod wheel (CC 1), breath (2), foot (4) | What the TG's Controllers settings say |
| Aftertouch (channel pressure) | The same |
| Expression (CC 11) | The TG's level |
| Sustain (64), sostenuto (66), hold (69) | The pedals |
| Pitch bend | By the TG's bend range |
| All Sound Off (120), Reset All Controllers (121), All Notes Off (123), System Reset | As on the Pi |

Left out: program changes, bank select, and the CCs that on the Pi change a
TG's settings (volume, pan, cutoff, ...): here they would change your edit.
Also SysEx, and poly aftertouch (which on the Pi is for scripts, and for the synths that are no DX7).

A MIDI file's tempo changes are followed. It plays as it is timed, to within
3 ms, even when the page is briefly busy.

## Voices

The picker at the top of a TG's Voice group chooses a bank, then a voice
in it. The banks are the DX7's ROM and any you load (import a bank `.syx`
on a TG's tab: it joins the list).

Nothing is lost when you pick over it. The voice you replace is kept,
listed after the bank's voices with the other kept voices, so you can pick
it back. A kept voice that has the name of another shows as
`NAME (edited)`. **×** next to the picker forgets the kept voice shown. A
loaded bank has **Remove** at the end of the bank list.

Performances work the same way. Picking another performance in the header,
or importing one, keeps the one you had in the list. **×** forgets the one
shown.

### The library

**Library…** on a TG's tab looks through any number of DX7 voices by name.

- **Add files…** takes `.syx` files of any name (banks, single voices) and `.zip` files of them, folders and
  all. You can also drop them on the window. This browser keeps them for the next time; **Remove** takes one out.
  Another file of the same name is added beside the first, as `bank (2).syx`.
- Type part of a voice's name, or of its file's or folder's, in any order: `yamaha brass`. A
  sound that is there many times is listed once.
- The up and down arrows, or a click, put each voice in the TG as you come to it, and play a note of it (**Hear
  each** off: only what you play yourself).
- **Use it** (Enter) keeps the voice, and what it replaced is kept as above. **Back** (Esc) puts the TG's own voice back.

## Levels and comparing

**Match levels** on the Performance tab makes the TGs that play as loud as each other. Each is measured by itself,
playing a few notes in its range, by the standard that broadcasters use (LUFS), which weighs how the ear hears highs and lows
and takes a slow pad and a pluck as they seem. Then their volumes are set, as one step to undo. They come out
as loud as they were on average, or as loud as the softest can go. A layer meant to be quieter needs its volume turned down again.

**Compare** on a TG's tab plays the voice as it was when it came to the TG (picked, imported or pasted), at a volume that makes it
as loud as it is now, as the louder of two always seems the better. Press it again to go back, or just go on editing. **Mark**
makes the voice as it is now the one to compare with.

## Unison

**Unison** on a TG's tab makes every TG a copy of that one, detuned evenly
between -7 and +7 cents in a random order: a thick, chorused layer from
one voice. Undo puts the other TGs back, and the performance as it was is
kept in the list.

Each note's oscillators start at a random phase (the TG setting Phase,
Random), so the copies chorus from the first note on. With Phase set to
Sync on every TG, they start each note together, in phase: a harder
attack, then the beating of the detune.

## Copy and paste

**Copy** on a TG's tab (or Ctrl+C) copies the TG, its settings and voice.
**Paste** on another TG's tab (or Ctrl+V) puts the copy in place of that
TG's settings and voice, as one change that Undo puts back. The TG pasted
into keeps its own MIDI channel, so it doesn't start sounding with the one
copied. The voice it had is kept in the voice list, as an import's is.

The copy also goes on the clipboard as a TG file, so it can be pasted into
the editor in another browser tab, or into a text file (it is a TG file's
text). Paste and Ctrl+V both paste the TG file on the clipboard, wherever
it was copied; only when the clipboard holds none (or the browser won't let
the page read it) do they paste the last TG copied in this tab. What in the
clipboard's file isn't valid here is said in the status line, and its
default used. Ctrl+C and Ctrl+V are the text's own when text is selected or
a text box has the focus.

## Undo

**Undo** (Ctrl+Z) and **Redo** (Ctrl+Shift+Z or Ctrl+Y) cover every change
on every tab. Each goes to the tab of the change, and the values it changed
flash. A drag counts as one change.

**Reset** goes back to the demo performance. It clears the edit, the undo
history and the kept voices and performances, so export anything you want
first.

If the browser's storage fills up (with many loaded banks), the header
shows **Not saved**: a reload would lose the changes since. Remove a
loaded bank or forget kept things, or export the performance.

One page at a time keeps the edit. With the editor open in two, the one that you change something in
keeps it, and the other then shows **Not saved**: reload it to take up the edit there is now. You can still copy
a TG from it, or export its performance.

## Files

| Button | Where | Does |
|---|---|---|
| **Import…** | Header | Opens a performance file (`.json`) |
| **Export…** | Header | Saves the performance as a performance file (`.json`) |
| **Export bank…** | Header | Saves the eight TGs' voices (TG 1 to TG 8) as a DX7 bank (`.syx`) |
| **Pi over MIDI…** | Header | Sends the performance to the Pi over MIDI, gets the Pi's, or sends it a script ([below](#to-and-from-the-pi)) |
| **Import…** | A TG's tab | Opens a TG file (`.json`: the TG's settings and voice), a DX7 voice (`.syx`, into this TG), or a DX7 bank (`.syx`, into the bank list) |
| **Export TG…** | A TG's tab | Saves this TG as a TG file (`.json`) |
| **Export voice…** | A TG's tab | Saves this TG's voice as a DX7 single voice (`.syx`) |

A DX7 file can't hold the extension (the operators' waves, the TX81Z
frequencies, EG shift, the key curves, random pitch, the pitch EG's range and
velocity), nor a script's algorithm (33-128: a bank has algorithm 1 in its
place). An export that would leave any out says what and
asks first. A performance or TG file keeps everything.

A file is read as the Pi reads it: a value that isn't valid is reported and
replaced by its default, and a number out of range is kept to its range. What the file had goes
back into it when you export, unless you have changed that value: a newer version's settings and a
script's waves pass through the editor unharmed.

A TG that plays a synth which the editor does not have (a newer version's) has the synth's name on its tab. Only the Pi plays it:
its volume, channel, sends and other settings can be changed here, and its voice stays as it is. The
[live page](#the-live-page) has its voice's parameters. No DX7 voice can be put in it, and Match levels leaves it out.

The editor has eight TGs. A performance with more opens with its first
eight; if any of the others plays, the editor says which. It doesn't show or
play them, but keeps them, and exports and sends them back unchanged. So it
does the other parts of a performance it doesn't edit (the modulation
matrix, what scripts saved). On the Pi, TGs that a file leaves out are off.

## To and from the Pi

**Over MIDI:** **Pi over MIDI…** talks to a Pi connected to this computer.
Pick the Pi's MIDI output. The Pi must be connected both ways (USB, or a
MIDI interface with both cables), since it answers each message; the
browser asks first for MIDI with SysEx (Chrome, Edge and Firefox have it).

- **Send this one** sends the performance, and it plays there at once. Tick
  **When sent, also save it on the Pi's card** to keep it too, as a new
  performance in the bank the Pi shows, with the performance's name. A
  demo-sized performance is about 140 messages: a moment over USB, about
  10 s over a MIDI cable.
- Before a performance with [another synth](#other-synths) goes, the editor asks the Pi which synths it has. If one is
  missing it says which TGs play it, and sends only if you say so: the Pi plays a DX7 voice there in its place, and keeps the sound in the performance.
- **Get the Pi's** brings the performance playing on the Pi here, as a new
  performance in the list, with every voice in it, including changes made on
  the Pi (its knobs, menus or MIDI learn) that it has not saved.
- **Send a script…** sends a Lua script (`.lua`), and it loads at once. **Keep
  it** says where it stays on the card: nowhere (it lasts until the Pi
  restarts), in `lua/scripts` (loaded at every start), or in `lua/library`
  (loaded only by the performances that name it in **Scripts**, below). The
  file's name is the script's: letters, digits, `_` and `-`.

The Pi takes all of this as it takes scripts over SysEx: `lua.script_sysex =
false` refuses it, and from network MIDI only `lua.script_sysex_network =
true` accepts it. From a command line, [`tools/lua-sysex.py`](../tools/lua-sysex.py) does the same:
`perf FILE.json --port NAME [--store]`, `get --port NAME [-o FILE.json]` and
`load FILE.lua --port NAME [--store | --library]`.

**Scripts** (the Performance tab) names the scripts the performance needs,
apart by spaces: `arpeggio autochord`. The Pi loads them with the performance
and unloads them when the next performance doesn't name them, so a sound
that is "this voice with this arpeggio" is one performance. A release's card
has the example scripts in `lua/library`. The editor itself doesn't run
scripts: here the field is only kept with the performance.

### The live page

**Live** (the header, or [`live.html`](../patch_editor/site/live.html)) shows the synth on the Pi as it is at this moment, and changes it: what you
move is heard on the Pi at once, and what changes there (its knobs and menus, a CC,
a script) moves here. Pick the Pi's MIDI output and press **Connect**; as above, it must be
connected both ways.

- The page asks the Pi what it has, so it shows the parameters of whatever synth is in its
  kernel, not only the DX7's, with your own labels and ranges (`synth.params` in
  `minidexed.lua`). It needs a LuaMiniDexed newer than 1.6.
- Where the kernel has [several synths](configuring.md#other-synths), a TG's tab is made for the one it plays, which you can change there.
- There is a tab for each TG, with its voice, picked by bank and name, and its settings; one for the
  effects, and one for the modulation. The controls work as the editor's do. Each value reads as on the Pi's menus.
- **Matrix** has the performance's [modulation](configuring.md#modulation): its macros, with their names, its routes, LFOs
  and envelopes. For a route, type a source and a target, or pick them from the list; the depth shows the
  target's range. A new route has a depth of 0, so nothing moves until you turn it up. Routes that scripts made
  are not shown.
- **Undo** takes back what was changed here, until another voice is loaded. The Pi's own undo takes
  it back too.
- It plays nothing in the browser, and keeps nothing: save the performance on the Pi, or get it
  with **Get the Pi's** in the editor.
- Over a MIDI cable (not USB), the first Connect takes about 10 s (the browser keeps what the Pi has),
  and a TG's tab about 7 s to fill: what is still pale has not come yet, and cannot be changed until then.

**To the Pi, as a file:** export the performance, and copy the `.json` file into a
performance bank on the card, for example
`performance/001_Bank/000010_My Pad.json` (the number sets its place in the
bank). It is listed and loads like any other performance. You can copy it
with the card in a computer, or over FTP while the Pi runs (with
`network.ftp = true`).

**From the Pi:** on the Pi, Performance → Save → Export JSON writes the
current performance to `export/BANK_NUMBER_NAME.json` on the card. Import that file
here. A Pi performance that names its voices by bank and number, rather
than holding them, has nothing for the editor to play: export it from the
Pi this way, which writes each voice into the file.

The console (serial or telnet) can do the same: `perf export PATH` and
`perf import PATH`, and with a TG number after the path, one TG.

The file format is described in [`docs/editor_format.md`](editor_format.md).
