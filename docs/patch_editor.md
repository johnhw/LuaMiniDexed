# The patch editor

Use the patch editor to audition and design voices in a browser, compare
edits, and build a performance. You can start with the browser's own sound
engine and transfer your work to a Pi when you are ready. A **TG** is a
part of the performance, with its own voice and MIDI channel.

[Hear the demo](#starting) · [Edit a part](#a-tgs-tab) · [Compare edits](#levels-and-comparing) · [Choose a file format](#files) · [Connect to the Pi](#to-and-from-the-pi)

## Starting

1. [Open the editor online](https://johnhw.github.io/patch_editor/index.html)
   or download `minidexed-editor.html` from [Releases](https://github.com/johnhw/LuaMiniDexed/releases)
   and open it in Chrome or Edge. The standalone download works offline.
2. Click or tap in the page to start audio. Check that **Sound on**
   shows in the header. In the phone layout, open **Menu** to see the
   audio and MIDI controls.
3. Play the supplied electric piano sound with **Z** on a computer
   keyboard. With a MIDI keyboard connected, choose **MIDI in** and
   allow access. On a touch-only device, open **MIDI file…** in **Menu**,
   choose a `.mid` file you have, then tap **Play**.
   [More ways to play](#playing)
4. Open **TG 1** and choose a different **Voice**. Use **S** to hear
   just that part, or clear it to hear the whole layer. If you imported
   voices into **Library…**, tap a result with **Hear each** on to audition it.
5. Use **Export…** in the header when you want a file you can keep.
   The browser remembers your edits between visits, subject to its storage
   limits. [What the browser keeps](#undo)

For the downloaded Live page, put `minidexed-live.html` beside
`minidexed-editor.html`. They are both in the release's editor ZIP.
If you have the separate site files, use a web server or run
`python3 patch_editor/serve.py` from beside the extracted `patch_editor`
folder to open them locally.

If the editor is silent, check **Sound on**, the browser tab and system
volume, and the TG's **M** and **S** buttons. Solo on a different TG can
silence the part you are editing. Click out of a text field
before playing from the computer keyboard. For silence on the Pi itself,
start with [Troubleshooting](troubleshooting.md#the-pi-starts-but-i-hear-no-sound).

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
- **Library…** finds a voice among your DX7 files. **Mark** keeps the
  current voice as a reference and **Compare** switches which version
  you hear. [Library](#the-library) · [Compare by ear](#levels-and-comparing)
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

**Synth**, at the top of a TG's tab, chooses what the TG plays. Each TG has its own, so one performance can have several:

| Synth | What it is |
|---|---|
| **DX7** | six operators, as the rest of this page has them |
| [**Analogue**](../src/cores/analog/README.md) | two oscillators and a filter for each note, as old analogue synths have them |
| [**Drums**](../src/cores/drums/README.md) | a drum kit on one TG |
| [**Electric Piano**](../src/cores/epiano/README.md) | a model of tines, hammers and pickups |
| [**Granular**](../src/cores/grain/README.md) | clouds of grains: short pieces of a sound |
| [**Pad**](../src/cores/pad/README.md) | long soft waves made of a sound's harmonics |
| [**Retro**](../src/cores/retro/README.md) | the sounds of old home computers and consoles |
| [**Sampler**](../src/cores/sampler/README.md) | soundfonts, SFZ and WAV files |
| [**SID**](../src/cores/sid/README.md) | the C64's sound chip, a whole one for each note |

- The voice you leave stays with the TG: choose the DX7 again, and it is back with its edits. Undo takes the choice back too.
- The panel is the synth's own: its voice, with its factory voices to pick from, and the TG's settings, without those
  that it does nothing by. In an **envelope**, drag A, D and R along for how long the attack, decay and release take, and S, or D, up and down for the
  sustain. The drawing shows no times: a longer stage is a higher value.
- **The envelopes of the Pad, Analogue and Granular** are the DX7's, drawn and dragged as an operator's are: a point sideways for its rate, up and down for its level. **Level by key** shows how loud each key is, by the output level, the break point, and each side's curve and depth.
- **All but the Drums** have two envelopes, **EG 1** and **EG 2**, and two **LFOs**, for each note by itself. They do nothing until a **route** takes one to what it is to move:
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
- Compare, Mark, Copy, Paste, Unison and Match levels are the same for all. The library, **Export voice…** and **DX7 bank…** are for DX7 voices.
- **On a Pi it needs a kernel that has the synth,** as the release's card has ([Other synths](configuring.md#other-synths)). The editor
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

Enter a plain number, a value with units such as `375 ms`, or an
expression such as `(1+2)*3`. Use `+5` to add five, `*2` to double or
`/2` to halve the current value. A value shown in ms or Hz is
typed in them: `200`, `1.5 s`, `2 kHz`; and one shown as a note by its name, `C4`. A negative number such as `-5` sets that
number. An empty field resets the default. Press **Enter** to apply or
**Esc** to cancel.

On a touch screen, drag along a value to change it or tap to type. Swipe
vertically to scroll.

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

### A DX7 bank

**DX7 bank…** in the header puts a bank of 32 voices together, for a DX7 or for the Pi's card.

1. On the left, choose a place.
2. On the right, choose where the voices come from: the TGs, the kept voices, a bank of the voice picker's, or the library.
   Type part of a name to narrow the list.
3. **Put in place 5** (or a double click, or Enter) puts the voice there, and goes on to the next voice and place. **All of
   them** puts the whole list in, from that place on.
4. **Export…** saves the 32 as one `.syx` file. A place with no voice is INIT VOICE. What the file leaves out of a voice
   is listed first, by its place ([Files](#files)).

- **Up** and **Down** move a voice: it changes places with its neighbour. With a mouse, drag a place onto any other to
  swap the two, or a voice from the right onto a place. **Clear** (Delete) empties a place, and **Empty all** every one.
- The box under the places has the name of the voice in the place chosen, 10 characters at most. A new name is the bank's alone.
- **Open…** puts a bank from a file in place of the 32. **Undo** takes back each change of the bank, that one too.
- The voices are copies: if you edit a TG later, put its voice in again.
- The browser keeps the bank with your edit, until **Reset**.

For the Pi, put the file in `sysex/voice` on the card, with the bank's number first in its name: `000005_My bank.syx`.

## Levels and comparing

If you want to compare an edit by ear, use this sequence:

1. On the TG's tab choose **Mark** to set your reference sound. If you
   skip this, **Compare** uses the voice as it was last picked, imported
   or pasted into that TG.
2. Make an edit and play a short phrase. Press **Compare**, then play the
   same phrase to hear the reference at a matched loudness.
3. Press **Compare** again to return to the edited version. Continue
   editing or export the version you want to keep: an export has what
   you hear, so the reference while **Compare** is lit, and says so.

Use **Match levels** on the Performance tab to balance the active TGs in a
layer. The editor measures each with a few notes from its range and
adjusts its volume using perceived loudness (LUFS). Lower any part you
intend to sit behind the rest. Undo treats the whole level match as one edit.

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
history, the kept voices and performances, and the DX7 bank you were making, so
export anything you want first.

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
| **DX7 bank…** | Header | Puts a bank of 32 voices together, from the TGs' and others, and saves it (`.syx`), or opens one ([above](#a-dx7-bank)) |
| **Pi over MIDI…** | Header | Sends the performance to the Pi over MIDI, gets the Pi's, or sends it a script ([below](#to-and-from-the-pi)) |
| **Import…** | A TG's tab | Opens a TG file (`.json`: the TG's settings and voice), a DX7 voice (`.syx`, into this TG), or a DX7 bank (`.syx`, into the bank list) |
| **Export TG…** | A TG's tab | Saves this TG as a TG file (`.json`) |
| **Export voice…** | A TG's tab | Saves this TG's voice as a DX7 single voice (`.syx`) |

Or **drop files anywhere on the page**: each is taken as its Import takes it. What belongs to a TG goes into the TG shown,
or the one whose tab you drop it on. Several DX7 files at once, or a zip, go into [the library](#the-library). A sound (`.wav`,
`.sf2`, `.sfz`) goes to a TG that plays the Sampler, and a `.wav` to the Pad or Granular too: the voice then names the
file, and the page says where on the Pi's card to copy it. It is heard there, not here.

**To hear more before you have any files**, pick one of the performances under *On the release's card*, in the header's list:
the showcase, and what the Pi starts with.

Choose **JSON** to keep the whole performance or TG, including its
filter, mixer and extended voice settings. Choose **DX7 SysEx** for a
voice or bank you want to use on a DX7 or in another DX7 tool. That format
holds what a DX7 has and no more. Before it saves one, the editor lists what
the file leaves out of your sound, and asks:

- the voice's own additions: other operator waves, TX81Z frequencies, EG shift,
  key curves, random pitch, extended pitch EG options and script algorithms;
- the TG's filter, overdrive, detune (so [Unison](#unison) too), note shift and
  scale, and what the performance's modulation moves.

The compressor, and the TG's mix and playing settings (volume, pan, sends, keys,
controllers), are not in the file either, and are not listed. A DX7 has no switch for an operator: one that you turned
off has level 0 in the file, with no key depths or velocity, so that it stays silent there. Your
edit keeps its values. Audition the `.syx` on its destination before you rely on it.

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

| What you want | Which tool to use |
|---|---|
| Design on the computer, then send the whole setup | **Pi over MIDI… → Send this one** |
| Edit the sound now playing on the Pi | [Live](#the-live-page) |
| Transfer a performance without a MIDI connection | Export a JSON file and [copy it to the Pi's card](#as-a-file) |

For **Pi over MIDI…**, connect to the Pi in both directions. Use a USB
connection with the Pi in [gadget mode](settings.md#usb) on a supported Pi,
or a MIDI interface wired for input and output. Choose the port that sends
to the Pi. The browser must allow MIDI with SysEx, which carries the
performance data. Check both cable directions if the editor gets no reply.

- **Send this one** sends the performance, and it plays there at once. Tick
  **When sent, also save it on the Pi's card** to keep a new copy in the
  bank selected on the Pi. The editor then says which bank and number it has,
  as a program change needs them (a kernel older than 1.7 does not tell: look
  under **Performance → Load**). A transfer can take several seconds over DIN MIDI.
- Before a performance with [another synth](#other-synths) goes, the editor asks the Pi which synths it has. If one is
  missing it says which TGs play it, and sends only if you say so: the Pi plays a DX7 voice there in its place, and keeps the sound in the performance.
- **Get the Pi's** brings the performance playing on the Pi here, as a new
  performance in the list, with every voice in it, including changes made on
  the Pi (its knobs, menus or MIDI learn) that it has not saved. One that you sent
  comes back by the name you gave it.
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

**Scripts** (on the Performance tab) names the scripts the performance needs,
separated by spaces: `arpeggio autochord`. The Pi loads them with the performance
and unloads them when the next performance doesn't name them, so a sound
that is "this voice with this arpeggio" is one performance. A release's card
has the example scripts in `lua/library`. The editor itself doesn't run
scripts: here the field is only kept with the performance.

### The live page

Open **Live** in the editor's header to control the sound already
playing on the Pi. Choose [how the Pi is connected](#the-ways-to-connect) and press **Connect**.
Turn a control in the browser to hear it on the Pi. Turn the Pi's own
control and you will see the value update in the browser. To keep these
edits, save the performance on the Pi.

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
- Over a MIDI cable or a USB serial cable, the first Connect takes the better part of a minute, as the Pi tells all that its synths have.
  The page counts it, and the browser keeps it for the next time. A TG's tab takes about 7 s to fill: what is still pale has not come yet, and cannot be changed until then.

#### The ways to connect

| Connected by | What it needs | Browsers |
|---|---|---|
| **MIDI port** | a MIDI cable both ways, or USB: whatever MIDI port of this computer reaches the Pi | Chrome, Edge, Firefox |
| **Network** | `network.web_midi = true` in the Pi's `minidexed.lua`, and its name or address, typed: `minidexed.local`, or `192.168.1.50`. The ones that worked are offered again | all, for the page as a file on the computer |
| **Bluetooth** | a kernel built with [Bluetooth](configuring.md#midi-over-bluetooth), which no release has. The browser lists what is near | Chrome, Edge |
| **USB serial** | a USB serial cable to the Pi's [MIDI pins](wiring.md), at `midi.baud_rate = 31250`, as it comes | Chrome, Edge, on a computer |

- **The page cannot search the network:** no browser lets a page do that. The Pi shows its address on its display as it starts, and in the HDMI dashboard's Network panel.
- **Network is off until you turn it on,** as it has no password: whoever is on your network can play, and set every parameter. So could a web site that you visit
  there, if it tried (Chrome asks you first). Scripts and performances are refused all the same, unless `lua.script_sysex_network` allows them.
- A page from the web instead of a file must be named in `network.web_midi_origins`. The [patch editor's own](https://johnhw.github.io/patch_editor/index.html) is there already. A browser may refuse such a page all the same: then use the file.
- One page at a time by the network: a new one takes the connection.
- The network and USB serial were tried with a real browser and a Pi 4. Bluetooth has been tried with a stand-in only.

### As a file

**To the Pi:** export the performance, and copy the `.json` file into a
performance bank on the card, for example
`performance/001_Bank/000010_My Pad.json` (the number sets its place in the
bank). It is listed and loads like any other performance. You can copy it
with the card in a computer, or over FTP while the Pi runs (with
`network.ftp = true`).

**From the Pi:** there, **Performance → Save → Export JSON** writes the
current performance to `export/BANK_NUMBER_NAME.json` on the card. Import that file
here. A Pi performance that names its voices by bank and number, rather
than holding them, has nothing for the editor to play: export it from the
Pi this way, which writes each voice into the file.

The console (serial or telnet) can do the same: `perf export PATH` and
`perf import PATH`, and with a TG number after the path, one TG.

The file format is described in [`docs/editor_format.md`](editor_format.md).
