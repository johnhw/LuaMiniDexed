# The plan: what is to be built, in order

Agreed on 25 December 2026, from two outside reviews (what this synth might add; what upstream has that
this has not). A stage goes from here to its subject's note, `docs/` and `changes.md` when it is done, and this note
is deleted with the last. Each stage is usable by itself, with its own tests, docs and commits.

## In order

1. **The bank list.** Listing the voice banks (the menus' list to choose from, the live page) must not read
   every bank's file: with 1,304 banks it held up the main loop, and the notes, 1.7 s on a Pi 4.
2. **The SysEx library.** `SD:/sysex/library/` takes `.syx` files of any name, folders and zips, apart from
   the numbered banks. Browsed by folder, searched by name, heard on a TG as one goes, from the menus and the
   HDMI screen. **Keep** copies a voice into a numbered favourites bank, which program changes reach.
   To test with: the collection of upstream's discussion 456 (1,304 banks, 41,664 voices, 35,634 sounds).
3. **Soft layers.** The edges of a TG's key range and velocity range may fade: a width and a curve for each, in the
   menus, the performance files and the patch editor. Width 0 is as before, to the sample. The gain
   goes with the note to the engine; poly aftertouch multiplies it; a note faded to nothing takes no voice.
   Every core. The same functions for scripts.
4. **Modulation.** A route's depth moved by a second source; eight named macros; a TG's level as a
   source; and a matrix editor on the live page, as only Lua files and the console have one.
5. **The delay in time with the tempo.** Straight, dotted and triplet, left and right apart. A MIDI clock's
   jitter must not move the time (a move bends the pitch of the echoes).
6. **TGs from another performance,** chosen ones, into chosen TGs.
7. **RPN and NRPN.** The standard ones (pitch bend range, tuning), and a map of one's own.
8. **The patch editor:** levels matched (loudness measured, volumes suggested), a voice compared with
   what it was at the same level, the library's search, and zips.
9. **The synth core chosen from a menu:** a restart into it, tried once before it is made the
   default. On the real Pi.

## Small, in between

- **The venue EQ:** an EQ of its own after everything else, for the room: a setting of the unit, not of a performance
  (none changes or saves it), and not in the patch editor. Out of the path when flat.
- **Controller feedback,** an example script: values sent back to a controller's LED rings and faders. No such controller here
  to try it on.
- **An instrument list for DAWs** (`.ins`: Cakewalk, REAPER) of the numbered banks and the performances.
- **SH1106 displays.** None here to try: a simulated one, then a line in `open.md`.

## Decided

- The library is apart from the numbered banks: numbers given by the synth would move as files come and go, and a
  program change would then play another sound.
- No more effects for now (a phaser, a flanger).
- Not now: a controller's own integration (Arturia), more than eight TGs in the patch editor, patches grouped by sound.
- Later (`open.md`): USB sound cards, a performance changed with the old one's notes still sounding.
