# The people it is for: the walks

> **Read it** to test the UI on people, by hand, on paper or in the simulator, and before you analyse it for them;
> [`personas.md`](personas.md) says who each is.
> **State:** a draft for the user to review: 65 walks for 25 personas, and how they are analysed. The first 62 were reviewed on 29 December 2026, most of them played once.
> **In short:** each walk has an id (P1.S1), a situation, steps with what the person must see or hear, what can go wrong, and
> "done", judged at the next start. Analysis asks five questions (ease, access and discovery, controls, dangers,
> interruptions) two ways apart: the source read as the persona, and a sock-puppet agent that knows only what the persona
> knows, never the source or notes, in the host simulator. A table says which walks it cannot yet run.

**Parts:** [How a walk is written](#how-a-walk-is-written) · P1 to P25, a heading each · [How the walks are analysed](#how-the-walks-are-analysed)
([the five questions](#the-five-questions), [the two methods](#method-a-reading-the-source-as-them), [a finding](#a-finding), [which walks the simulator can run](#which-walks-the-simulator-can-run)) · [What the walks found](#what-the-walks-found)

## How a walk is written

- **Situation:** where they are, what they have, what is already done.
- **Steps:** numbered. Each is what they try, then (after "→") what they must see or hear for the next step to follow.
- **Could go wrong:** the likely slips and faults, theirs and the box's. These are the cases to play with the simulator's
  mild, confused and chaotic users.
- **Done:** what is true when it worked, checked at the next start where it can be.

Ids are never reused. A walk that no longer fits is marked *retired*, and stays.

## P1 Andy

### P1.S1 The gig, as every night

- **Situation:** a bar, the box and keyboard set up as last week. No screen, no computer. Twenty minutes before the first set.
- **Steps:**
  1. Plugs in the keyboard, the pedal, the PA, then the power. → Within a few seconds, the LCD shows the performance's name.
  2. Plays a chord with the pedal. → The electric piano of last week, at last week's volume.
  3. Turns the volume up a little on the box. → The LCD shows the master volume as it changes.
  4. Plays the set. Hits a wrong key on the controller that sends a program change. → Either nothing changes, or he can get back
     with one action he knows.
- **Could go wrong:** a performance or setting changed since last week (an update, someone else); the volume knob is the
  menu knob by mistake; a program change he did not mean; a USB keyboard not found at power-on; a stuck note after the PA hums.
- **Done:** the same sound, the same volume, all night; the next week, the same again.

### P1.S2 Make the piano the one it starts with

- **Situation:** at home, after trying the performances, he likes one and wants it at every start.
- **Steps:**
  1. Finds the performance with the knob (Performance → Load). → Each loads as he turns to it; the name is readable.
  2. Wants it at power-on. Looks for a way in the menus. → Something says how to make this the start-up sound.
  3. Switches off and on. → The chosen performance plays.
- **Could go wrong:** "Save" overwrites another performance; the start-up performance is only set in a file; he cannot tell
  whether it was kept.
- **Done:** at the next start, and the one after, his piano plays.

### P1.S3 A stuck note at the gig

- **Situation:** mid-song, a note sustains forever (a cable knocked, the pedal unplugged).
- **Steps:**
  1. Presses the keyboard's panic button, if it has one, or the box's. → Silence within a moment, and the next note plays.
  2. If the keyboard has none: tries the box. → One obvious action on the box stops all sound.
- **Could go wrong:** no panic on his keyboard and none he can find on the box in the dark; panic also resets his volume or
  sound.
- **Done:** silence in under five seconds, the same sound after, no reboot.

## P2 Aliyah

### P2.S1 A or B

- **Situation:** the editor open, a bass voice she has edited; she wants to compare it with the version from an hour ago.
- **Steps:**
  1. Keeps the current version, then loads the old one beside it. → Both are kept, with names she chose.
  2. Switches between them while holding a note. → The switch is instant, and the screen says which one plays.
  3. Keeps the better, and goes on from it. → The other is still there if she changes her mind.
- **Could go wrong:** the old version was overwritten; switching resets the note; the editor and the Pi play different versions.
- **Done:** she can name which is better, and both are on disk.

### P2.S2 Shaping with knobs

- **Situation:** the Pi on HDMI, her eight-knob controller. She wants a knob each for the carriers' levels, the modulator's ratio,
  and the feedback.
- **Steps:**
  1. Turns on MIDI → Learn → Learn Mode, opens a value, moves a knob. → The display says what the knob now controls.
  2. Does this for eight values, then turns Learn Mode off. → MIDI → Learn → Learnt CCs lists them.
  3. Moves the knobs while playing. → Each change is heard at once, without zipper noise.
  4. Reboots. → The knobs still do the same.
- **Could go wrong:** a knob that jumps the value; an endless encoder read as an absolute knob; a learnt CC that clashes with
  one already used (volume, cutoff).
- **Done:** after a reboot, the eight knobs move the eight values.

### P2.S3 A bank for sale

- **Situation:** 32 finished voices; she wants a `.syx` bank that a real DX7 loads.
- **Steps:**
  1. Puts the voices in order in one bank in the editor. → Names, 10 characters as the DX7 has them, shown as they will be.
  2. Exports the bank. → A `.syx` file of 32 voices.
  3. Sends it to a DX7 (or checks it with another tool). → The voices sound as on the Pi, except what the DX7 lacks.
  4. Hears which voices use what a DX7 lacks. → The editor says which, before she exports.
- **Could go wrong:** a voice uses a TX81Z wave or a filter the DX7 does not have, and the export drops it with no word.
- **Done:** the bank loads on a DX7, and she knows which voices differ there.

## P3 Barold

### P3.S1 A macro knob

- **Situation:** studio, HDMI screen. He wants one fader to open the filter, raise the reverb and speed an LFO, together.
- **Steps:**
  1. Looks for a way to map one control to several values with ranges. → The menus or the docs show how (modulation, a script).
  2. Sets it up, moves the fader. → All three move, each within its range.
  3. Saves the performance. → The mapping is saved with it.
  4. Loads another performance, then this one again. → The fader does the same.
- **Could go wrong:** the macro is only possible by script and he cannot write one; it is saved in a global file, not the
  performance, and stays mapped in the next song.
- **Done:** at the next start, loading the performance brings the macro back.

### P3.S2 The stage, from the studio

- **Situation:** the night before a gig. He wants the box to boot to his set and refuse anything that could change it.
- **Steps:**
  1. Sets `boot.mode = "iron"` (or `lockdown`) in `minidexed.lua`, as the docs say. → The docs say what each mode leaves out.
  2. Tries it at home: boots, plays the set with his controllers. → All his mappings, scripts and clock work.
  3. Pulls the power mid-note, and starts again. → It starts as before, nothing lost.
  4. Wants to change something: → the docs say how to get back to normal.
- **Could go wrong:** a script his set needs is off in `lockdown`; the clock from the sequencer is not followed; he forgets
  how to get back.
- **Done:** a power cut at any moment and the set is back within seconds.

### P3.S3 Dark stage, the arpeggio in time

- **Situation:** on stage, the sequencer sends MIDI clock; an arpeggiator script on TG 2. No screen.
- **Steps:**
  1. Starts the sequencer. → The arpeggio starts in time.
  2. Changes tempo. → The arpeggio follows without a stumble.
  3. Stops the sequencer. → The arpeggio stops; no note hangs.
- **Could go wrong:** the arpeggio drifts or doubles; it goes on after stop; the only sign of what happens is the LCD he cannot read.
- **Done:** a set of tempo changes with no audible drift.

## P4 Margarita

### P4.S1 A new button, wired

- **Situation:** she has soldered a button and an LED to free pins on her box.
- **Steps:**
  1. Reads which pins are free (the README's pinout). Adds the button and LED in `minidexed.lua`. → No problem at the next start.
  2. Not sure of the wiring: adds `debug.walkthrough = true`. → The display asks her to press the button, and to say if the LED is lit.
  3. The LED is the wrong way round. → It says so, and adapts or says what to do.
  4. Gives the button a job (an action in the settings). → Pressing it does the job.
- **Could go wrong:** a typo in the setting's name; the pin used already by the display; the button bounces.
- **Done:** at the next start, the button and LED work, and the Problems menu is empty.

### P4.S2 Change an example script

- **Situation:** she found the arpeggiator in the examples and wants it to play in random order.
- **Steps:**
  1. Copies it to `lua/scripts/`, opens it in a text editor. → The script is short and has comments.
  2. Changes a line. Makes a mistake. → At the next start (or reload) the box plays; the Problems menu says which line, in words.
  3. Fixes it. → The arpeggio plays at random.
- **Could go wrong:** the error says only "nil value"; the old script is still loaded; she edits the copy in `lua/library/`, which an
  update overwrites.
- **Done:** her script runs at every start, and a mistake in it never stops the sound.

### P4.S3 A sensor that bends the pitch

- **Situation:** a light sensor on an I2C ADC; she wants it to bend the pitch.
- **Steps:**
  1. Finds in the docs how a script reads I2C. → An example to copy.
  2. Reads the value in a script, prints it to the console. → Numbers that change as she covers the sensor.
  3. Sends pitch bend from the value. → The pitch moves smoothly.
- **Could go wrong:** the address is wrong and nothing says so; reading too often slows the box.
- **Done:** the pitch follows the light, after a restart too.

## P5 David

### P5.S1 Out of the box

- **Situation:** Christmas morning. The box, its power supply, headphones. A small USB keyboard. Nothing else.
- **Steps:**
  1. Plugs in the headphones and the keyboard, then the power. → The display lights and shows a name within seconds.
  2. Plays. → Sound, quiet (a new card starts quiet).
  3. Wants it louder. → Something tells him how: the volume knob, or Master Volume in the menu.
  4. Turns the knob. → The display shows a menu; he finds Master Volume.
- **Could go wrong:** headphones in the Pi's own jack when the DAC is set (no sound, no word why); no keyboard (nothing to play);
  the knob opens a TG's menu and he is lost; he does not know "long press is back".
- **Done:** he plays, loud enough, within five minutes.

### P5.S2 More sounds

- **Situation:** he has played the first sound for a while and wants others.
- **Steps:**
  1. Looks for "sounds" in the menu. → The top menu has a way to other performances that a beginner would recognise.
  2. Opens Performance → Load and turns. → Each loads as he turns; the name says what kind of sound it is.
  3. Finds one he likes; switches off; on again. → It starts with the first sound again, and he can find his again.
- **Could go wrong:** "Tone", "TG1-8", "Performance" mean nothing to him; he changes a voice in TG 1 and thinks he has lost the sound.
- **Done:** he has heard ten sounds and can find his favourite again.

### P5.S3 Where to go next

- **Situation:** a week later. He wants to learn more.
- **Steps:**
  1. Looks for help: on the box, the card, the web. → A short way to the quick start, and the HDMI screen's F1 if he has a TV.
  2. Plugs into the TV. → The dashboard; a key says help.
- **Could go wrong:** the docs start with settings files; there is no sign on the box of where the docs are.
- **Done:** he knows where the quick start is and what to read next.

## P6 Floyd

### P6.S1 The first hour

- **Situation:** the box arrives for review. He has an afternoon and a camera.
- **Steps:**
  1. Reads the README's first screen. → What it is, and what makes it special, in a few lines.
  2. Plays the performances that come with it. → A list (the PDF on the card) and good sounds.
  3. Opens the HDMI dashboard. → Something good to film: activity, the TGs playing.
  4. Tries the effects and an arpeggio. → Each reached from the menus in a few steps.
- **Could go wrong:** the best features need files; the menus are slow to film; the dashboard's text is too small on camera.
- **Done:** he has found the five things to show, without reading a reference.

### P6.S2 The demo, recorded

- **Situation:** he wants a two-minute demo of the sound, recorded clean.
- **Steps:**
  1. Plays for ten minutes, the best parts somewhere in them. → The box has been recording.
  2. Opens Record → Save. → It says the sound mutes while it saves, and how long; then where the file went.
  3. Takes the card (or FTP) to his computer. → A WAV, its MIDI and the performance.
- **Could go wrong:** he did not know it records always; he saves mid-take and the mute is on camera; noise on the output he
  blames on the box.
- **Done:** a clean WAV on his computer, of what he played.

### P6.S3 The other synths

- **Situation:** he read that a TG can be a SID chip or a SoundFont player, and wants to show it.
- **Steps:**
  1. Looks for Synth in a TG's menu. → In the release, it is not there; something tells him why and how to get it.
- **Could go wrong:** he concludes the feature is missing, or that the box is broken.
- **Done:** he knows what the release has, and the review says so rightly.

## P7 Adrena

### P7.S1 Build and test

- **Situation:** a clone of the source on her Linux laptop.
- **Steps:**
  1. Reads the README's Building and testing, then [`build.md`](../build.md). → The steps, and what to install.
  2. Builds for QEMU and runs the light tests. → They pass, with a summary.
  3. Builds a kernel for her Pi and puts it on a card. → It boots; the console says which build it runs.
- **Could go wrong:** a tool missing with an unclear error; tests that need a Pi; a build that differs from the docs.
- **Done:** her own build runs on her Pi, and the light tests pass.

### P7.S2 Follow the audio

- **Situation:** she wants to know how a note becomes sound, and what may not happen in the audio thread.
- **Steps:**
  1. Reads [`design.md`](../design.md) and [`architecture.md`](../architecture.md). → A diagram from MIDI in to sound out.
  2. Follows it in the code. → Each part's file is named.
  3. Measures: how long a block takes. → A tool that says so ([`performance.md`](../performance.md)).
- **Could go wrong:** notes that assume Circle; a diagram older than the code.
- **Done:** she can explain the path and the rules, and find the code of each step.

## P8 Nigel

### P8.S1 Three parts from the DAW

- **Situation:** a beat in the DAW; three MIDI tracks to send to the box on channels 1, 2 and 10.
- **Steps:**
  1. Sets three TGs to channels 1, 2 and 10, each a sound (bass, pluck, a SoundFont kit if his kernel has it). → Each TG's channel
     shown in its menu.
  2. Plays the DAW. → Each part on its sound, tight.
  3. Saves the performance; reopens the project next day; the DAW sends a program change. → The same set-up loads.
- **Could go wrong:** the start-up performance answers on any channel, and all three parts play on every TG; latency he must
  measure; the program change loads the wrong one.
- **Done:** at the next start, the program change brings the set-up back and the parts play on their own sounds.

### P8.S2 The arpeggio on the grid

- **Situation:** the DAW sends MIDI clock; an arpeggiator on the pluck.
- **Steps:**
  1. Loads the arpeggiator script on TG 2 (from the menu or a performance). → It shows as running.
  2. Starts the DAW. → The arpeggio starts on the bar, locked.
  3. Records it to audio for ten minutes. → No drift from the grid.
- **Could go wrong:** it starts on the next beat, not the bar; it drifts with jitter on USB.
- **Done:** the recorded arpeggio lines up with the DAW's grid after ten minutes.

## P9 Amaranth

### P9.S1 First sound from code

- **Situation:** she knows Lua, not this box. The network is on.
- **Steps:**
  1. Reads [`live_coding.md`](../../docs/live_coding.md). → The set-up in a few lines; how to send a script.
  2. Writes a script that plays a note every second. Sends it. → Within a moment it plays; telnet says it loaded.
  3. Changes the interval, saves. → The change is heard at once, no gap.
- **Could go wrong:** the network not up and nothing says why; she guesses an API name; the reload tool needs a setting she
  missed.
- **Done:** her edit to sound in under two seconds.

### P9.S2 A mistake on stream

- **Situation:** streaming, a texture playing. She saves a script with a typo.
- **Steps:**
  1. Saves. → The old version keeps playing; the error, with its line, appears in her terminal and on the dashboard.
  2. Fixes and saves. → The new version plays, without a gap.
- **Could go wrong:** the mistake is at run time, not load time, and the script stops: its notes hang, or the sound stops.
- **Done:** no silence on the stream; the error shown where she looks.

### P9.S3 The whole stream, kept

- **Situation:** the stream ends after an hour.
- **Steps:**
  1. Wants the hour as audio. → The docs say how to record longer than the default, and where it goes.
  2. Saves. → A WAV of the hour, and the scripts as they were.
- **Could go wrong:** the memory holds only the last 15 minutes; the background save is a setting she had to set before.
- **Done:** the whole hour on the card.

## P10 Glarg

### P10.S1 A voltage moves an operator

- **Situation:** an I2C ADC wired; an LFO from his rack into it.
- **Steps:**
  1. Reads in the docs how a script reads an ADC and moves a parameter. → An example close to it.
  2. Maps channel 1 of the ADC to TG 1's operator 2 level. → The sound moves with the LFO, smoothly.
  3. Turns the rate up to audio rate. → It follows as far as it can, and the docs say how far.
- **Could go wrong:** steps in the sound; the script slows the menus; the parameter cannot be reached by name.
- **Done:** at every power-on, the voltage moves the level.

### P10.S2 Four set-ups on four buttons

- **Situation:** four front-panel buttons; each should load a performance with its own scripts.
- **Steps:**
  1. Saves four performances, each with the scripts it needs. → Each loads its scripts.
  2. Gives each button a "load performance" action in the settings. → Each press loads one, with its scripts, on the OLED.
  3. Presses them in turn while a sequence plays. → Each change is clean; no hanging notes.
- **Could go wrong:** a script of the last performance keeps running; a held note hangs over the change.
- **Done:** after power-on, the four buttons do the same.

## P11 Simone

### P11.S1 Sound with only a game pad

- **Situation:** a Pi on the TV by HDMI, a wired game pad. No keyboard.
- **Steps:**
  1. Powers on. → The TV shows the dashboard; the sound goes to the TV (a setting she may not know of).
  2. Presses buttons. → The menus move; but how to hear a note?
  3. Looks for a way to play from the pad. → Something plays (a demo, an arpeggio, notes from the pad), or the screen says
     how to play.
- **Could go wrong:** the sound goes to a DAC she does not have; the pad works the menus but cannot play; nothing on the screen
  says what the pad does.
- **Done:** she hears the box's sounds within five minutes, with the pad alone.

### P11.S2 Hear it before having one

- **Situation:** no Pi yet. A laptop.
- **Steps:**
  1. Opens the patch editor from the README's link. → It plays the box's own sound in the browser.
  2. Plays notes with the laptop's keys. → Sound; the keys are shown.
  3. Tries several performances. → Each sounds different; she can tell what she likes.
- **Could go wrong:** the browser needs a click to allow sound; the editor looks too technical to start.
- **Done:** she has heard enough to decide.

## P12 Drew

### P12.S1 Find every setting

- **Situation:** HDMI, PC keyboard, an evening to explore.
- **Steps:**
  1. Searches the menus (Ctrl+F) for "oversampl". → The item, with its values.
  2. Looks for one that is only in the file. → The docs ([`settings.md`](../../docs/settings.md)) list every setting, and say
     which are in the menus.
  3. Changes one that applies at once, and one that does not. → He is told which needs a restart.
- **Could go wrong:** a setting in the file with no word of it in the menus; a change that needs a restart, silently not applied.
- **Done:** every setting he tried was where the docs said.

### P12.S2 Thirty-two TGs

- **Situation:** a Pi 5. He wants 32 TGs layered, with oversampling.
- **Steps:**
  1. Raises the number of TGs. → It says what the Pi can play.
  2. Turns on oversampling too. → The box says if the load is too much, before the sound breaks.
- **Could go wrong:** crackles with no word why; a limit with no way past it.
- **Done:** he knows the limit and why, and the sound never breaks up without a word.

### P12.S3 Every synth core

- **Situation:** he wants the SID and the sampler on TGs of his own.
- **Steps:**
  1. Reads [Other synths](../../docs/configuring.md#other-synths). → A kernel of his own, built with them.
  2. Builds it (or uses Docker), puts it on the card. → A TG has Synth in its menu.
  3. Loads a SoundFont. → It plays; a damaged file is reported, not a crash.
- **Could go wrong:** the build is hard for a non-developer; the font is too big for memory with no clear word.
- **Done:** one performance with a DX7, a SID and a sampler, kept at the next start.

## P13 Idris

### P13.S1 On the train

- **Situation:** a small box on a power bank, a drum pad, headphones. Moving train.
- **Steps:**
  1. Powers on from the power bank. → It starts, or says the power is too weak.
  2. Plays the pad. → Drum and plucked sounds, the pad's velocity heard.
  3. Changes sound with the knob. → Large enough text to read on a moving train.
- **Could go wrong:** the power bank sags under load and the box resets; the pad's notes are not on the channel the sound is on.
- **Done:** an hour of play without a reset.

### P13.S2 Keep the idea

- **Situation:** something good happened ten minutes ago.
- **Steps:**
  1. Record → Save. → The sound mutes briefly; then it says the file is saved.
  2. The train arrives; he pulls the power. → The file is whole.
  3. At home, finds the WAV, the MIDI and the performance. → All three, with the same name.
- **Could go wrong:** he pulls the power during the save; the box was in `readonly` mode and could not save.
- **Done:** the idea opens at home.

### P13.S3 Edit from the phone

- **Situation:** the phone's hotspot; the box joins it.
- **Steps:**
  1. Opens the live page on the phone. → It finds the box, and shows the TGs.
  2. Changes a sound's cutoff with a finger. → Heard at once.
- **Could go wrong:** the box needs `wpa_supplicant.conf` for the hotspot, set at home; the page is too small for a phone.
- **Done:** he can tweak a sound from the phone without a laptop.

## P14 Keiko

### P14.S1 My banks

- **Situation:** her `.syx` banks on a USB stick; the box's card in her computer.
- **Steps:**
  1. Copies them into `sysex/voice/` (or `sysex/library/`) as the quick start says. → The names and numbers explained simply.
  2. Starts the box; chooses a voice from her bank on TG 1. → Its name as on her DX7; the sound exactly as hers.
- **Could go wrong:** the files named wrong and not seen; the sound subtly different (the output level, a curve).
- **Done:** her voices, by her names, sound as her DX7.

### P14.S2 Edit from the DX7's panel

- **Situation:** her DX7 on the box's MIDI IN, sending SysEx as she edits.
- **Steps:**
  1. Moves a DX7 slider for an operator's level. → The box's TG changes at once.
  2. Stores the voice. → She is told where it is kept.
- **Could go wrong:** the box's TG is on another channel than the DX7's SysEx; the LCD's words for the parameter are not the
  DX7's.
- **Done:** her edit is kept at the next start.

### P14.S3 A TX816 at home

- **Situation:** she wants eight TGs, each a voice, as in her TX816 set-ups.
- **Steps:**
  1. Sets up eight TGs with channels and detune. → The menus do it, TG by TG (turn while pressed to step TGs).
  2. Saves the performance. → Named as she types it.
- **Could go wrong:** naming with a knob is slow; the words are long English.
- **Done:** her TX816 set-up loads at the next start.

## P15 Tomasz

### P15.S1 Convert the card

- **Situation:** his old card; a new card with the release.
- **Steps:**
  1. Reads "Coming from MiniDexed" and runs `tools/ini2lua.py` on the old card. → It writes the Lua files, and says what it could not.
  2. Copies them to the new card. → At the start, Problems is empty, or says what to fix.
  3. Plays his favourite performance. → As before, but for what the README says differs (pan, effects' level).
- **Could go wrong:** he does not read about the pan and thinks it broken; a mapping not converted with no word.
- **Done:** every old performance plays, and he knows each difference.

### P15.S2 Where did it go?

- **Situation:** he looks for a menu item he used upstream.
- **Steps:**
  1. Looks where it was. → It is there, or near, or the menus' doc says where it moved.
- **Could go wrong:** a renamed item he does not recognise.
- **Done:** he finds every item he used.

## P16 Grace

### P16.S1 Twelve boxes, one state

- **Situation:** before the lesson; twelve boxes, a laptop.
- **Steps:**
  1. Makes one box as she wants it (a performance with one simple voice, the volume). → Saved.
  2. Copies its card's files to the other eleven. → The docs say which files make a box's state.
  3. Sets the boxes to come back to this state at every start, whatever pupils do. → A mode, or a setting, says how.
- **Could go wrong:** pupils save over the performance; a box has a different board; the copy misses a file.
- **Done:** after a lesson of pupils changing everything, twelve power cycles bring twelve identical boxes.

### P16.S2 FM from one operator

- **Situation:** the lesson. She shows on the projector, pupils follow on the LCD.
- **Steps:**
  1. Pupils open TG 1's voice, then an operator. → The LCD shows the operator and its level, in a few words.
  2. Turn the modulator's level up. → They hear brightness grow.
  3. One gets lost deep in a menu. → A double click goes to the top.
- **Could go wrong:** the words do not fit; pupils cannot tell which operator they are on; a slip to another TG.
- **Done:** every pair has heard what a modulator does.

### P16.S3 A pupil keeps their work

- **Situation:** end of the lesson; a pupil wants to keep their voice.
- **Steps:**
  1. Saves the voice or a new performance, named. → Where it went.
  2. Next week, finds it again on the same box. → It is there, even if the box returned to the known state.
- **Could go wrong:** the known state wipes their work; names collide.
- **Done:** the pupil's sound is there next week.

## P17 Ravi

### P17.S1 Choose a sound without the screen

- **Situation:** the box on the network; Ravi's laptop with a screen reader.
- **Steps:**
  1. Opens a telnet console. → The prompt, read aloud; `help` lists the commands.
  2. Asks what performance plays, and lists the others. → Plain text, one line each.
  3. Loads another. → A line confirms it; he hears it.
  4. Saves. → A line confirms the save and where.
- **Could go wrong:** commands answer with screen-drawing characters; a menu action has no console command; the box's name
  on the network is not found.
- **Done:** at the next start, his performance plays.

### P17.S2 Without a network

- **Situation:** at a gig, no network.
- **Steps:**
  1. Changes performance with program changes from his keyboard. → He hears it change.
  2. Wants to know which is loaded. → Something he can hear or feel (a pattern of notes, a click), or he relies on order.
- **Could go wrong:** no non-visual confirmation at all.
- **Done:** he is sure which sound is loaded before the song.

## P18 Helen

### P18.S1 My six sounds

- **Situation:** the box on her TV. She wants organ, piano, strings and three more, easy to reach.
- **Steps:**
  1. Finds each in the performances or the library. → On the TV, text she can read.
  2. Keeps them as favourites, or six performances in a row. → In a list of her own.
  3. Next day, picks the strings. → One or two steps, no press-and-turn, no long press.
- **Could go wrong:** the only way back is a long press she cannot time; the TV text is small; the favourites are deep in the menus.
- **Done:** her six sounds, a step or two away, after any restart.

### P18.S2 A slip

- **Situation:** she changes something by mistake and the organ sounds wrong.
- **Steps:**
  1. Looks for "undo". → On the HDMI screen, Ctrl+Z; on the small display, some way back.
  2. Or reloads the performance. → Her saved organ, as it was.
- **Could go wrong:** the change was saved over it.
- **Done:** her organ as she saved it.

## P19 Sam

### P19.S1 Ten boxes, checked

- **Situation:** ten new boxes on the bench, her board preset on each card.
- **Steps:**
  1. Writes ten cards from her image. → The same in each.
  2. Starts each with the walkthrough. → Each part tried; a report on the card.
  3. One box has a swapped encoder wire. → The walkthrough says which, and corrects it or says what to resolder.
  4. Clears the walkthrough. → The next start is a normal one, ready for the customer.
- **Could go wrong:** the report needs a person at every box for every step; the walkthrough's fix stays in a card she then copies
  to others.
- **Done:** ten boxes that start ready for a customer, and a report for each.

### P19.S2 A customer's problem

- **Situation:** a customer writes: "no sound since the update".
- **Steps:**
  1. Asks for `minidexed.log`. → It names the release, the board, the sound output, and the problems.
  2. Sees the sound output was changed. → Tells them the one line.
- **Could go wrong:** the log is not written after a good start; the customer cannot find it.
- **Done:** fixed in one reply.

## P20 Jun

### P20.S1 A core that plays

- **Situation:** his electric piano in C++; the source.
- **Steps:**
  1. Reads [`src/cores/README.md`](../../src/cores/README.md) and its quick start. → What a core must provide.
  2. Wraps his synth; builds for the host. → A test plays notes and checks the output.
  3. Builds a kernel with it. → A TG's Synth lists it; its settings are in the menus, from its description alone.
  4. Opens the patch editor. → It edits his core's settings too.
- **Could go wrong:** his core allocates in the audio thread; the description's form is unclear; a parameter's range is wrong in the UI.
- **Done:** the core passes the core tests, and plays in a performance kept at the next start.

### P20.S2 Is it fast enough?

- **Situation:** his core works; he wants to know how many voices fit on a Pi 4.
- **Steps:**
  1. Looks for a measurement tool. → [`performance.md`](../performance.md) names it.
  2. Runs it. → Time per block, per voice.
- **Could go wrong:** numbers from the host, not the Pi.
- **Done:** a number he can put in his README.

## P21 Lena

### P21.S1 A script with settings

- **Situation:** her Euclidean rhythm script; she wants "steps" and "hits" in the menus, learnable by MIDI, saved in the performance.
- **Steps:**
  1. Reads [`using_lua.md`](../../docs/using_lua.md)'s Extending the UI. → A script's settings become menu items and controls.
  2. Declares the two settings. → They appear in the menus, with their choices.
  3. Learns a CC to "hits". → The knob moves it.
  4. Saves the performance; reloads it. → The values are back.
- **Could go wrong:** a setting's name misspelt where a CC names it, with no word (the Problems menu should say); choices saved by place, not value.
- **Done:** at the next start, the settings and the CC are as saved.

### P21.S2 Someone else installs it

- **Situation:** a stranger on the forum downloads her script.
- **Steps:**
  1. Copies it to `lua/scripts/` by the one line in her post. → It loads at the next start.
  2. It fails on their release. → Problems says which script, which line, and why, in words they can paste to her.
- **Could go wrong:** the script uses an API that changed; the error is only in the log.
- **Done:** it runs, or the stranger can send her the exact error.

## P22 Bev

### P22.S1 Forty songs

- **Situation:** the gig. The set list script; her master keyboard sends program changes.
- **Steps:**
  1. Presses "next" for song one. → The performance loads; the LCD shows the song's name, readable on a bright stage.
  2. Holds a pad note while changing to the next song. → It ends cleanly, or carries over; no click.
  3. A song is skipped. → She jumps forward and the set list follows.
- **Could go wrong:** the change takes long enough to miss a beat; the set list loses its place after a reboot mid-gig.
- **Done:** forty changes, each right, each clean.

### P22.S2 A split and a layer

- **Situation:** at home: a song needs bass on the left, piano and strings on the right.
- **Steps:**
  1. Sets TG 1's note range low, TGs 2 and 3 high, the same channel. → The menus show each TG's range.
  2. Plays across the split. → The split where she set it.
  3. Saves as the song's performance; adds it to the set list. → Both kept.
- **Could go wrong:** setting a note range with a knob is slow (no "press the key"); she forgets to save.
- **Done:** the split loads with the song at the next gig.

## P23 Pat

### P23.S1 "It doesn't work"

- **Situation:** a new user posts that their box makes no sound. Pat cannot see it.
- **Steps:**
  1. Asks for one file. → The docs tell the user which, and where it is.
  2. Reads it. → The release, board, sound output, and each problem, in words.
  3. Replies with one line to add. → The user's box plays.
- **Could go wrong:** no log after a start that went well (no sound may not be a "problem" to the box); the user has no display
  to see that there were problems.
- **Done:** solved in one round trip.

### P23.S2 A wiring question

- **Situation:** a user built a box; the knob does nothing.
- **Steps:**
  1. Tells them to run the walkthrough (or `debug.pinsafe`). → `WIRING-REPORT.txt` on the card.
  2. Reads the pasted report. → It names the wire, the GPIO and the pin, and what to do.
- **Could go wrong:** the report assumes the board the user did not use.
- **Done:** the knob works after one change.

## P24 Harry

### P24.S1 A tuning for each part, and one that moves

- **Situation:** at home, the laptop on. Two Scala files of their own: a seven-limit scale of twelve notes, and nineteen equal steps to the octave.
- **Steps:**
  1. Copies the files to the card and looks for where a tuning is set. → One page says it, and what a key without a mapping plays.
  2. Holds a drone on TG 1 in the first scale, and plays TG 2 in the second. → Each TG has its own; something says which scale each plays.
  3. Changes the drone's scale, then its pitch by a few cents, as it sounds. → The drone moves, or the box says that a new note is needed.
  4. Saves the performance and loads another. → The other plays in its own tuning, not in this one.
- **Could go wrong:** the tuning is for every TG; it stays on for the next performance; a mistake in the file is silent, and they tune by ear against
  a wrong scale; a held note keeps the old pitch with no word; a visitor's System Reset takes the tuning away.
- **Done:** at the next start, loading that performance brings back both parts, each in its own scale.

### P24.S2 An hour's drone, kept

- **Situation:** at home, in the evening. Headphones, the small keyboard, a USB stick in the box.
- **Steps:**
  1. Finds a sound that does not die away, and holds a chord of it. → A way to let go of the keys and keep the notes.
  2. Gives it slow movement, a cycle of a minute or more. → A few menu steps, or an example to copy.
  3. Starts to record. → The display says that it records, and for how long it can.
  4. Leaves it for an hour; turns a fader now and then. → Nothing cuts a note: no limit, no full set of voices, no menu.
  5. Fades it out, stops the recording. → It says where the file went.
- **Could go wrong:** the voice's envelope ends by itself; the recorder keeps only the last fifteen minutes, and the save mutes the drone; a turn
  of the voice item swaps the sound under it; the pedal that holds it is unplugged; the power goes.
- **Done:** one file with the whole hour on the stick, and no gap in it.

### P24.S3 Three loops that drift

- **Situation:** at home; the looper from the examples. They want what two tape machines do.
- **Steps:**
  1. Loads the looper, records a phrase. → It plays round.
  2. Records a second, one beat longer, on another sound. → Both play, each at its own length.
  3. Adds a third, a little slower than the first. → It creeps ahead or behind over minutes, with no jump.
  4. Clears one, and goes on with the others. → The others are not touched.
- **Could go wrong:** one loop only; lengths of whole bars only; a second copy of the script takes the first's button or records it; the loops go at power off;
  they line up again at each start of the clock.
- **Done:** three loops of unequal length play by themselves, and play again at the next start.

### P24.S4 Chance, and the same again

- **Situation:** at home, no hands: the box plays by itself, with a script changed from an example.
- **Steps:**
  1. Finds what is random: the arpeggiator's mode, Randomize, the LFO's shapes. → The docs say which there are.
  2. Changes a script so that notes come by chance, some seldom. → It plays; a mistake is said in words.
  3. Switches off and on. → Another evening, another piece.
  4. Wants last night's back. → A number, shown and saved, brings it.
- **Could go wrong:** the same "random" piece at every power on, and nobody says so; another script or a menu draws from the same numbers, and the seed no longer
  brings the piece back; Randomize changes a voice they wanted to keep.
- **Done:** two starts, two pieces; and the first one's number brings the first one back, note for note.

### P24.S5 An evening that anyone may join

- **Situation:** a room, eight people, the box in the middle with only its small display. Harry's keyboard, a friend's pads, a visitor's sequencer on DIN with
  its own clock. All send on channel 1.
- **Steps:**
  1. Powers on before the guests; brings the volume up from nothing. → No sound until a hand is on a key; a level for the room.
  2. Gives each device a sound of its own. → A menu item that names the devices as people would.
  3. The visitor starts their sequencer. → Harry's loops take its tempo, or not, as Harry chose beforehand.
  4. A newcomer turns the knobs, presses a panic, pulls out a cable. → What was changed can be put back with one action; the others go on.
  5. Ends: all fades to silence. Saves, switches off. → It says when it is safe to pull the plug.
- **Could go wrong:** a new device takes another's name; a panic from one keyboard ends everyone's notes; a visitor's clock moves or stops the loops; a program change from the
  visitor swaps a sound; the save mutes the room; the tuning goes with a reset; a full set of voices drops the drone for the newcomer's notes.
- **Done:** everyone was heard, nobody could spoil it for long, and the next day the whole evening is on the stick.

## P25 Grey

### P25.S1 Bring up the custom TouchOSC layout

- **Situation:** at rehearsal with the tablet, synth and laptop on the stage network. Grey has a TouchOSC layout with
  their own addresses, a prepared phrase, and controls that send both button edges and two values from an XY pad.
- **Steps:**
  1. Connects the tablet and checks the OSC reply on it. → Grey can tell that messages reach the intended instrument
     and that replies reach the tablet.
  2. Maps a fader and the XY pad to the chosen sounds and effects. Moves them across their ranges. → Each control
     changes the intended parameter. The sound and the reported values follow the movements.
  3. Presses and releases a cue. → One phrase plays. The tablet shows the cue that actually started.
  4. Restarts the synth and opens the layout again. → The mappings load with the set and the tablet shows the current
     values before Grey touches anything.
- **Could go wrong:** the reply goes to the wrong port, the axes are swapped, the button release launches a second
  phrase, or the script was loaded for rehearsal and omitted from startup.
- **Done:** the layout still controls the correct parameters after a restart, and one tap plays one phrase and shows
  which cue is active.

### P25.S2 Launch a cue against the stage clock

- **Situation:** dress rehearsal. One hardware sequencer supplies MIDI clock and transport. It also sends prepared
  notes to the stage instruments. A bridge carries timing from that same source to the lighting controller, which
  runs its own DMX cues. Grey's tablet sends OSC to the synth.
- **Steps:**
  1. Starts the sequencer from the beginning. → The instruments follow the same beat and the lighting operator sees
     the expected starting cue.
  2. Taps a cue just before the next bar, then modulates the sound while it plays. → The phrase starts at the
     intended bar and the faders respond without shifting it.
  3. Stops, continues, then restarts the sequencer from the beginning. → Grey can tell which cues are pending, which
     are playing, and whether the restart cleared a cue from the previous run.
  4. Stops the clock feed during the rehearsal and restores it. → Grey can tell the beat has stopped advancing and
     bring the set back in together from a known point.
- **Could go wrong:** another MIDI device starts sending clock, the synth falls back to its internal tempo without
  Grey noticing, or an old cue fires when transport resumes.
- **Done:** the prepared phrase, the other instruments and the lighting cue line up at the intended bar, including
  after a deliberate restart. Grey knows which device supplies timing and how to recover it.

### P25.S3 Get the tablet back without stopping the set

- **Situation:** the wired sequencer and lights are running. Grey has just sent a cue and set a pair of faders.
  Another performer is playing a separate part on the synth over wired MIDI.
- **Steps:**
  1. Drops the tablet off Wi-Fi while the phrase and the other parts are playing. → The wired clock and parts carry
     on and the last received parameter values stay in effect.
  2. Reconnects the tablet without touching the controls. → The tablet shows the active cue and the current values
     and does not send stale values or repeat the last cue.
  3. Uses their recovery control to cancel their queued cue, then launches the next one. → The other performer's
     part keeps playing and the next cue starts once.
  4. After rehearsal, restarts the synth from the saved setup. → The same control and recovery routes are available.
- **Could go wrong:** a missing button release leaves a sound held, an old value is sent on reconnect, or a broad panic
  silences another performer's part.
- **Done:** the dropout and reconnect cause no extra cue, level jump or loss of the wired parts. Grey can continue
  from the next intended cue and recover the setup after restart.

## How the walks are analysed

A draft method, first used on P24: five questions, answered two ways that do not see each other's work.
[`tests/personas/run.py`](../../tests/personas/README.md) does it for all of them, or for those named (`tests/test.sh ui`), when asked for.

### The five questions

Asked of each persona, and of each step of their walks. A finding names its question by number.

1. **Ease.** Do the tasks this person wants come easily? How many steps, how much to remember, how long?
2. **Access and discovery.** Can this person reach it with their hands, eyes and ears (P17 blind, P18 with arthritis and poor sight,
   P3 colour blind, a dark stage)? Can they find it without being told: does the screen, the menu or the doc they would read lead there?
3. **Controls.** What controls does this person have or want (the ways in of [the table](personas.md#who-uses-which-way-in): a knob, a MIDI
   controller, a game pad, an ADC, a PC keyboard, a browser), and how will they set them up and use them? Is that set-up kept, and
   recalled with the performance where it should be?
4. **Dangers.** What could hurt this person: a lost sound or recording, a stage silence, a stuck note, a box left odd, a sound that
   changed by surprise, a card damaged by a power cut? How is each made less likely, or less harmful?
5. **Interruptions.** What gets in the way of their work: a mute while saving, a restart, a trip to the computer, a wait, a question
   at the wrong moment, a message they must clear?

### Method (a): reading the source as them

**Who:** a person or an agent with the source, the notes and the docs.

**How:** take one persona and one walk. For each step, find in the source what happens: which menu item, which text is shown (its exact
words), which setting and its default, what is saved and when, what a mistake does. Then answer the five questions *as the persona*,
with only their knowledge and ways in: "Andy has no screen at the gig: what tells him the panic worked?" Cite the file and line.

**It covers every walk,** those the simulator cannot run among them (below), and paths that no walk takes but a persona would.

**Its trap is the one [`simulated-users.md`](../simulated-users.md#traps) names: a reader who knows too much.** Whoever has read the code
knows what a word means, and a poor word passes. Quote the text the person would see, and judge that text alone.

### Method (b): the sock puppet

**Who:** an agent that plays the persona. It is given:

- **The persona:** its own entry in [`personas.md`](personas.md), nothing about the others.
- **The walk's situation and its goal** (the "Done" line), but not the steps: it finds its own way, and the steps above are what its
  way is compared with.
- **What the persona would read, at most:** nothing for P1; the README and [`quickstart.md`](../../docs/quickstart.md) for P5; the
  user's docs that the persona would open for the others (P9 [`live_coding.md`](../../docs/live_coding.md), P21
  [`using_lua.md`](../../docs/using_lua.md)). For the devtools walks, the guides written for that reader: [`build.md`](../build.md) for P7,
  [`src/cores/README.md`](../../src/cores/README.md) and its guides for P20 (the user's decision, 28 December 2026: they are
  what such a person reads first).
- **Never** the source, the notes (but for those guides), the tests, or this section.

**What it drives:** the host simulator, in accelerated time, by the ways in its persona has and no others. It sees only what a person
would see: the small display's lines, the HDMI screen's text, the console's answers, the files on the card that it opens as a person would.
It acts only as a person can: turn, press, type, play MIDI, copy a file, pull the power. Where a walk needs the patch editor, it uses the
editor's page as a person would, by its text and its controls. Where it needs the devtools, it runs the commands in a fresh clone, as the
persona would on their own computer.

**What it reports:** what it tried, in order, with the simulated time; what it saw and heard (sound as the simulator reports it: whether
there is any, on which TG, how loud; never how it sounds); where it stopped, hesitated or went wrong, and what it believed then; whether it
thinks it is done. The harness then checks the goal itself, **at the next start**: a puppet that says "done" is no proof.

**Played more than once:** each walk with several seeds and several kinds of hands (careful, mild, confused, chaotic, leaves, cut off;
[`simulated-users.md`](../simulated-users.md#the-people)). The persona says what they want and know; the kind, how steady their hands are.

**The simulator, as it is:** [`tests/simusers/`](../../tests/simusers/) plays made-up users at a made-up Pi: the real Lua, with only the
natives and the drawing replaced, a clock of its own, and a seed for each trial. Today it plays one thing, the walkthrough of new hardware.
The medium tranche also runs the host kernel as a simulated Pi on the network. The walks need more than the walkthrough: the menus, MIDI in,
the card's files, the console. That grows inside the test framework that is there, as more users and worlds of the same kind, not as a
separate tool.

### What each finds

| | (a) the source, read as them | (b) the sock puppet |
|---|---|---|
| finds | the cause, with its line; dangers on paths rarely walked (a save not whole after a power cut, a default that hurts); every walk, even those the simulator cannot run | what a person does with the words alone: the wrong turn, the item not found, the step not thought of, the time it takes; faults that only a sequence of acts shows |
| misses | discovery: the reader knows where things are; what people really do | the cause; what the simulator cannot show (the ear, real hardware, a screen reader); paths the puppet never tried |
| is fooled by | a word that is clear only to whoever knows the code | the simulator's own faults (half of the rig's first failures were); a puppet too good or too lucky |

### Comparing the two

1. **Run them apart.** Neither sees the other's report until both are written.
2. **Line them up** by walk, step and question.
3. **Found by both:** confirmed, at the higher of the two severities.
4. **Found by (a) only:** play that step again with a puppet aimed at it, or ask a person. If no one gets there, it stays as a danger,
   not as a fault seen.
5. **Found by (b) only:** first play the seed again with its log, to rule out the simulator's own fault. Then find the cause in the
   source. Most often it is discovery (question 2), which reading misses.
6. **They disagree on whether it worked:** the harness's check at the next start decides.

### A finding

| Field | What |
|---|---|
| persona, walk, step | P5, P5.S1, step 3 |
| question | 1 to 5, above |
| method | (a), (b) or both |
| evidence | (a): the file and line, and the text shown, quoted. (b): the seed and kind, what it tried and saw, the simulated time |
| severity | **1** the walk fails, or work, a sound or a stage is lost; **2** done only with help, a file or a workaround; **3** done, but slow, unclear or with a needless stop; **4** polish |
| mitigation | what would prevent it or lessen it, and which other personas it changes things for |

Findings that need work go to [`open.md`](../open.md), each naming its walk. A fix's commit names the walk, and what a run finds becomes a
plain test in the usual place.

### Which walks the simulator can run

**Uses:** I the instrument, E the patch editor, D the devtools. **Simulator:** *today*, the rig plays it now (the walkthrough);
*yes*, once the simulator drives the menus, MIDI in, the files and the console; *part*, some steps only; *no*, method (a) alone, or a
person with the real thing. The last column is why. A *part* walk is played as far as it goes, and its other steps are done by
method (a) and named in the report as not played. Whether a step sounds right, can be read or felt, or works on real hardware always
takes a person: the simulator finds where to ask one.

| Walk | Uses | Simulator | What it cannot do |
|---|---|---|---|
| P1.S1 | I | part | a USB keyboard found at power-on; "the same sound", by ear |
| P1.S2 | I | yes | |
| P1.S3 | I | yes | |
| P2.S1 | I E | part | the editor and the Pi heard to be the same (each says how loud it is, no more) |
| P2.S2 | I | part | zipper noise; a knob's feel |
| P2.S3 | E | part | a real DX7 loading the bank (the file can be looked at) |
| P3.S1 | I | yes | |
| P3.S2 | I | part | the boot modes: the host kernel leaves them out |
| P3.S3 | I | part | drift heard against the clock; a dark stage |
| P4.S1 | I | today | a bouncing button |
| P4.S2 | I | yes | |
| P4.S3 | I | part | a real sensor; smoothness, by ear |
| P5.S1 | I | part | how loud is loud enough |
| P5.S2 | I | yes | |
| P5.S3 | I | part | finding the docs on the web |
| P6.S1 | I E | part | what films well; what impresses |
| P6.S2 | I | part | noise on the output |
| P6.S3 | I D | yes | |
| P7.S1 | D | no | a real build in a clone; the Pi |
| P7.S2 | D | no | reading is the task; timing on a Pi |
| P8.S1 | I | part | a real DAW; latency (the set-up can be made in the editor and sent) |
| P8.S2 | I | part | drift on USB, heard over ten minutes |
| P9.S1 | I | yes | |
| P9.S2 | I | yes | |
| P9.S3 | I | yes | |
| P10.S1 | I | part | a real ADC; control at audio rate |
| P10.S2 | I | yes | |
| P11.S1 | I | part | the TV's picture and sound (the pad works the menus, which the LCD shows) |
| P11.S2 | E | part | whether she likes what she hears |
| P12.S1 | I | yes | |
| P12.S2 | I | part | the Pi's real load; crackles |
| P12.S3 | I D | part | the kernel's build; a font's memory on a Pi |
| P13.S1 | I | no | a power bank's sag; a moving train; a drum pad's velocity |
| P13.S2 | I | yes | |
| P13.S3 | E | part | a phone's hotspot and screen; its browser has a MIDI cable here, which he has not |
| P14.S1 | I | yes | |
| P14.S2 | I | part | a DX7's SysEx, as a person sends it |
| P14.S3 | I | yes | |
| P15.S1 | I D | yes | |
| P15.S2 | I | yes | (the puppet needs upstream's menus, as P15 knows them) |
| P16.S1 | I | part | the boot modes |
| P16.S2 | I | part | brightness heard as the level rises |
| P16.S3 | I | yes | |
| P17.S1 | I | part | a screen reader on the console's output |
| P17.S2 | I | no | a sign by ear or touch alone |
| P18.S1 | I | part | legibility; hands that cannot press and turn |
| P18.S2 | I | yes | |
| P19.S1 | I | today | a batch of real boxes |
| P19.S2 | I | yes | |
| P20.S1 | D E | part | a real build of a core; the editor made from its description |
| P20.S2 | D | no | time on a real Pi |
| P21.S1 | I | yes | |
| P21.S2 | I | yes | |
| P22.S1 | I | part | a click as the performance changes; a bright stage |
| P22.S2 | I | yes | |
| P23.S1 | I | yes | |
| P23.S2 | I | today | |
| P24.S1 | I | yes | (the pitches are read from the sound it writes) |
| P24.S2 | I | yes | (an hour in a minute and a half: the host kernel's own clock) |
| P24.S3 | I | yes | |
| P24.S4 | I | yes | |
| P24.S5 | I | part | plugs pulled and put back; a room's loudness; the visitor's real clock |
| P25.S1 | I | part | TouchOSC itself. The host can exchange OSC datagrams, though the puppet has no OSC command |
| P25.S2 | I | part | the sequencer, other instruments and DMX. The host takes MIDI clock bytes on its simulated DIN input, outside the puppet's controls |
| P25.S3 | I | part | a tablet losing and regaining Wi-Fi and what its layout sends on reconnect. The host can stop and resume one OSC sender while MIDI continues |

**The patch editor** (E) can be used since 29 December 2026: its own page in a headless Chromium, joined to the box by MIDI both ways
(`./box editor`: [`tests/personas/`](../../tests/personas/README.md)). A walk with D as well is not given to a puppet.

Of the 65: 3 *today*, 27 *yes*, 30 *part*, 5 *no*.

## What the walks found

### The first 24 personas, 29 December 2026

By [`tests/personas`](../../tests/personas/README.md): each walk read in the source, and played once where the simulator can. What came of it, joined, checked and ranked, is [`priorities.md`](priorities.md). The verdicts are of the two together, held
against the state after the last start; *read* is by the source alone.

| | Done | Partly | Not | What stood in the way ([`priorities.md`](priorities.md): 1 to 10 are what it has under Done, since) |
|---|---|---|---|---|
| P1 | S2 | S3 | S1 | the volume is back at 27; no panic (2); the first turn (3) |
| P2 | S2 | S1 | S3 (read) | the editor makes no bank of 32; "TG" without its number (5) |
| P3 | S1, by a file | S2 | S3 | the arpeggiator takes every channel; a dropped route is not said (4) |
| P4 | S2 | S1 | S3 | the sensor example (9); the first press (3) |
| P5 | S1, S2 | S3 | | no word for sounds; the quick start is not for one who was given a box (9) |
| P6 | S3, by the docs | S1, S2 | | a take of 2:37 thrown away unnoticed (1); a factory sound written over (7) |
| P7 | S2 (read) | S1 (read) | | not played. `debug.profile` repeats an old peak: [`open.md`](../open.md#known-problems) |
| P8 | | S1 | S2 | PC Channel forgotten (6); the arpeggiator |
| P9 | | S1, S2, S3 | | a late error silences; an hour needs two settings known beforehand (9) |
| P10 | S2 | S1 | | `perf_bank` before `perf` (8); the first press (3) |
| P11 | | S2 (read) | S1 | nothing played, and nothing said that a note is awaited (S1 is done since, on the simulated Pi: a press of X) |
| P12 | | S1, S2 | S3 | Ctrl+F searches one list; the way to a kernel of one's own |
| P13 | | S2 | S3 (read) | the Save line is empty (1); no live page over Wi-Fi. S1: a person on a train |
| P14 | | S1, S3 | S2 | Store keeps the voice, not the performance; the performances made for it are not named (9) |
| P15 | S2, mostly | | S1 | the converter was not run; [`ini2lua.py`](../../tools/ini2lua.py) does not say what it left out |
| P16 | S3, in `normal` | S1, S2 | | no state that comes back and lets work be kept |
| P17 | S1, by a menu path | | S2 (read) | the console does not say how a save or a load ended (10) |
| P18 | S2 | S1 | | names by the knob; the volume |
| P19 | | S1, S2 | | the walkthrough was not played here ([`tests/simusers`](../../tests/simusers/README.md) does); no log after a good start (4) |
| P20 | | S1, S2 (read) | | not played. `chunkbench.lua` measured the DX7 in a kernel of two synths; since then it is told which (`synth =`) |
| P21 | S1, by a workaround | S2 | | settings that cannot be learnt (8); `lua/scripts/` is not there (9) |
| P22 | | S2 | S1 | PC Channel (6); Split twice (8); the set list |
| P23 | S2, by a workaround | S1 | | an old log (4); silence on a Pi 5's `hdmi` (4) |
| P24 | S1, S2 (read) | S3, S4, S5 (read) | | better than below. The puppet was cut off here: [walked to the end on 30 December](#p24-harry-again-30-december-2026) |

### P25 Grey, 30 December 2026

**Method.** [The persona runner](../../tests/personas/README.md) reviewed P25 with careful hands. A separate
loopback run used the host kernel, a release-style card with a small cue script, OSC datagrams from a tablet
stand-in, and MIDI clock and notes on the simulated DIN port. UDP MIDI supplied a second clock. The card was
reused for the power cycle. The puppet used console commands for its OSC and sequencer stand-ins. Its cue and fader feedback was visible in
the console. The separate loopback run confirmed delivery to an OSC receiver and checked the synth's state and audio output.

| Walk | What worked on the host | What still needs the rig |
|---|---|---|
| P25.S1 | `/ping` replied. A fader reached both endpoints, and a two-value message set pan and cutoff. One press and release queued one phrase. After reboot the custom addresses worked again and readback showed the saved starting values. | TouchOSC's layout, its listening port and its visual feedback. |
| P25.S2 | At 120 BPM the phrase launched once at beat 4. Stop held the queued phrase and Continue let it play. In `midi` mode a missing clock held the beat. A fresh Start cleared an old cue through the script's transport hook. A second MIDI source was ignored while DIN was active and could take over after DIN went silent. After the synth restarted mid-set, clock pulses alone advanced a new local count. Song Position and Continue restored beat 32 in the test. | The hardware sequencer, the other MIDI instruments, the lighting bridge and the timing of the actual DMX cues. |
| P25.S3 | With the OSC client closed, the wired input kept clocking the set, and audio was present. A new client read the same cue and fader state. The script cancelled one queued cue and launched the next one once. The recovery control was available again after restarting from the same card. | A real Wi-Fi dropout, what TouchOSC sends on reconnect, and any missed releases from controls that can hold a note or pedal. |

**After the fixes, the same day.** Grey no longer writes the script: [`cues`](../../examples/scripts/cues.lua) has the queue, its feedback and the
recovery controls, and [a guide](../../docs/tablet_stage.md) has the layout, the rehearsal with the clock and what to do when something is lost.
It was tried again by its author, not by a persona's puppet: in the host kernel over real UDP, a program sending the guide's messages and
another the clock on the simulated DIN port. The answers, one phrase for a press and its release, the bar, a new client's state, *Cancel*, the clock
lost and back, "press Start" when the clock was there first, and the addresses gone with the script were all as the guide says. A second wired player's note
through *Stop* and Stop, Continue and Start with cues waiting are checked in the test `examples`.

The synth part of each walk is **done on the host**; the last column still needs the rig. What is left: [open.md](../open.md#from-greys-persona-review-30-december-2026).

### P24 Harry again, 30 December 2026

**How:** the puppet that was cut off on 29 December, played anew and to its diary at 1a45d308, with the prompt and permissions of [`run.py`](../../tests/personas/README.md), mild hands, each walk once; more time (it took 79 minutes, one of
them a real hour of S2), the examples to read, and scores, which the method does not ask for. The page for Harry had been written since their first walks. Its word was held against the log. *Tried*: by hand afterwards, on another simulated box.

| Walk | Result | Not played |
|---|---|---|
| P24.S1 | done: both scales back at the next start. Tried: the pitches measured are each scale's, and a held note moves with Scale | a `.kbm`; by ear |
| P24.S2 | not done: 6:29 and "no room", as the simulated card has 256 MB. Tried on a 4 GB card, the kernel's own clock: 3600 s in one file, the drone whole | a stick, a fade, a fader turned |
| P24.S3 | nearly: loops of 7, 8 and 9 beats are back at the next start, and play after one click on All | a third a little slower; clearing one |
| P24.S4 | done with the laptop: two starts, two pieces, and the first back (its first 12 notes compared). With the knobs alone: given up | the rest of the notes |
| P24.S5 | partly: three inputs heard, nothing that a guest did lasted, 1:41 recorded | two hours, people at once, a cable pulled; the visitor's clock only weakly |

| Scores, 1 to 5 (best) | S1 | S2 | S3 | S4 | S5 |
|---|---|---|---|---|---|
| ease | 4 | 2 | 4 | 3 | 3 |
| finding it | 3 | 4 | 4 | 4 | 4 |
| the controls | 3 | 3 | 3 | 1 | 2 |
| safety | 4 | 2 | 4 | 4 | 4 |
| left in peace | 5 | 4 | 5 | 5 | 4 |

**Mended the same day, with tests, and not walked again:** the scores above are of before. Saving and then Mode; Rec/Stop's end for want of room, and a word at the start; numbers that go on from session to session; "Saved" only once all of it is;
*Keep* in chance; loops for a TG with a Device; the inputs' names; a faulty scale said on the display; the page's drone, which sounds as it is turned On, with a voice that lasts (PIPES 1, held for an hour of the simulated Pi's clock: no tenth of a second silent); a new name for *New*; and in
[`playing_together.md`](../../docs/playing_together.md) the TGs to turn off first, where a scale starts, `perf_reload` on a button, whole beats, one channel one sound. The user's decisions are in [`priorities.md`](priorities.md#done). What is left is in
[`open.md`](../open.md#found-by-walking-as-p24-harry-28-and-30-december-2026). Nothing of 28 December's list was seen to come back; F10 could not be judged, as this
evening has pauses between its notes, but the hour has no gap.

### P24, 28 December 2026

**How:** (a) the source and docs read as Harry, with trials on the host kernel ([`sim.sh`](../../tests/hostkernel/sim.sh), its sound measured); (b) a sock puppet, another agent
that had Harry's entry, each walk's situation and goal, the users' docs and the examples, and the same simulated box by its knobs, MIDI, console and FTP. **Less than the method asks:** each walk was played once,
with one kind of hands, no seeds; the puppet was told to finish early; and the reader saw some lines of its diary (S1, S2) before the reading was written down, so for those two (a) and (b) are not wholly apart.
The puppet's scripts for S4 and S5 are, by its own word, at the edge of what Harry could write.

| Walk | (a) | (b) | Not tried |
|---|---|---|---|
| P24.S1 | partly: by a script only | partly: both scales back at the next start by a two-line script; the held note did not move | a `.kbm` |
| P24.S2 | done, with two lines in the file: an hour ran whole (3600 s in one WAV, no tenth of a second silent) | done, for 1 to 2 minutes | a fader turned, a stick, a real card, a fade at the end |
| P24.S3 | partly: three edited copies of the looper ran at 7, 8 and 8.05 beats | done with typed notes; loops played by hand are gone at power off | clearing one loop as the others play |
| P24.S4 | fails unaided: the same notes at every start | done, with a script that takes its number from the clock: two nights differed, the first came back (64 of 68 notes, the cut elsewhere) | a Pi with no network, and so perhaps no time of day |
| P24.S5 | partly | done with a script that locks the box, about a minute long; the recording has a hole (F10) | cables pulled; the visitor's clock (a: tried); a whole evening; a fade at the end; CC 120 |

**Where the two disagreed.** S3: the puppet went round the looper and typed its phrases, which the reader had not thought of: Harry's quickest way is [`live_coding.md`](../../docs/live_coding.md)'s pattern. S4: the puppet thought that the
simulator might be to blame for the same numbers; the source says that it is not (F1). S5: the puppet's evening passed because it had locked the box first; the reader's, unlocked, did not. Only the puppet met F9, F10 and F11; only the reader F6 and F7.

**What was done about them, the same day** ([`playing_together.md`](../../docs/playing_together.md) is the page that Harry lacked):

| | Now |
|---|---|
| F1, F7 | `math.random` is new at each start, and the log says from what number; `lua.random_seed` has it again. A script's own numbers: `rng.new`. The modulation's LFOs draw from theirs. The example `chance.lua` |
| F2, F13 | Scale in each TG's menu, `tuning` in the performance; a script's tuning goes with the script |
| F3 | mute and the volume say what they did; turned up, it is heard |
| F4 | `midi.notes_off_by_device`, off by default (a panic has to work, as [`using_lua.md`](../../docs/using_lua.md#two-keyboards) promises); the looper heeds the channel |
| F5, F6 | the looper has four tracks, a length in beats, Free (its places kept as a clock starts again), and is saved with the performance |
| F8 | the panel's lock: Lock, `lock`, `controls.locked`; two seconds' hold opens it |
| F9 | a start asked for before the recorder is ready begins as it is: the recorder is set up after the start-up performance has played, and said nothing |
| F10 | not seen again: the evening was played twice more (a minute, and 40 s with every message a pad may send); the only silence was All Sound Off's. The cause of the first is not known |
| F11 | the lines of Rec/Stop and the looper are drawn each second while open, and say what Select does |
| F12 | the notes that sound move with Scale and with MIDI's real-time tuning message; `tuning.retune` for a script |
| F14 | Record > Mode |
| F15, F17 | said in the page |
| F16 | the page; Performance > Scripts |

Findings, the worst first. *Run*: tried on the host kernel; *read*: from the source or docs. "Also" names the walks of others that it touches: none of those has been walked, so none had met it.

| | Walk, question | Severity, method | What, and the evidence | What would help; also |
|---|---|---|---|---|
| **F1** | P24.S4, 4 | 1, both, run | `math.random` gives the same numbers at every start: two starts of the arpeggiator at Random played the same 43 notes. Nothing seeds it, and LuaJIT's own seed is fixed (`lib_math.c`, `lj_prng_seed_fixed`). No page says so | a seed from the hardware's random numbers at the start, with its number shown and settable; also P4.S2, P9 |
| **F2** | P24.S1, 4 | 1, both, run | A performance does not keep its TGs' tunings (`perffile.lua` has no such field; a checkpoint does), the save says nothing, and a script's tuning stays for the next performance, even once the script is unloaded (`tuning.lua:346`) | a `tuning` for each TG in the performance; also P12 |
| **F3** | P24.S5, 4 | 1, (a), run | A click of the release's volume knob mutes all, and the display says nothing; turned, it says nothing either and does not bring the sound back (`actions.lua:230`, `:342`) | a message for both; a turn up unmutes; also P1.S1 step 3, P5.S1, P16, P18 |
| **F4** | P24.S5, 4 | 1, both, run | All Notes Off from one keyboard ends the notes of all on its channel, whatever each TG's Device (as [`using_lua.md`](../../docs/using_lua.md#two-keyboards) says), and stops `looper.lua` whatever the channel (`looper.lua:247`; the other examples look at it) | the looper to heed the channel; a panic to heed Device, or a switch for it. Today `midi.ignore_all_notes_off = true`; also P1.S3, P16 |
| **F5** | P24.S3, 3 | 1, both, run | One loop, of 1, 2, 4 or 8 bars, lost at power off. A second copy of the script takes the first's menu name and `loop` action | several loops, a length in beats, the loops saved with the performance; also P3, P8.S2 |
| **F6** | P24.S5, 5 | 2, (a), run | With `tempo.source = "auto"` a visitor's Start takes the tempo and puts the beat to 0: loops of unequal length lost their places to each other (two that were apart fell together). A Stop, its clocks going on, holds the beat still (`tempo.lua:463`) | MIDI → Clock internal, before the guests; a page for several players to say so; the looper to keep its places; also P3.S3 |
| **F7** | P24.S4, 4 | 2, (a), run | A seed set by hand does not bring a piece back if anything else draws: a `smooth` LFO beside it changed the order from the second note on (`modmatrix.lua:248`) | numbers of a script's own, as `morph.lua` has them (`rng`), for all scripts to use |
| **F8** | P24.S5, 4 | 2, both, read and run | No mode keeps strangers off the knobs and leaves scripts and recording on (`lockdown` has neither, and its knobs work). Turning Voice or Performance → Load ends the notes of what it changes, the drone too | a lock for the panel, undone by a long press; `performance.select_to_load`; also P16.S1, P22 |
| **F9** | P24.S5, 4 | 2, (b), run | `record.start()` as the performance is applied, in the start-up, stays idle and says nothing; five seconds later it works. Cause not found | an answer, or to wait; also P9.S3 |
| **F10** | P24.S5, 4 | 2?, (b), run | 0.17 s of silence, 26.8 s into the puppet's recording, while notes were held and the newcomer turned the knobs. Cause not known; the simulator is not ruled out | to be played again before it is believed |
| **F11** | P24.S2, 1 | 3, (b), run | Record → Rec/Stop shows "idle 0:00" at the first click, and the second starts it; the time then stands still, and "saving 1:16" stayed after the file was done. The looper's line has the same two faults (Empty, Armed) | the line made anew each second; also P6.S2, P13.S2 |
| **F12** | P24.S1, 2 | 2, both, run | A new scale or offset leaves a held note where it is, and says that it is applied; only the source says so (`tuning.lua:23`). Detune moves it at once. A note's own pitch can be moved by `expression.note_pitch` (read) | a sentence in Microtuning, and a way to retune what sounds |
| **F13** | P24.S1, 2 | 3, both, run | Microtuning has three lines, for every TG; that a TG can have its own is only in the API's table, with no example. `set tuning.scale SD:/x.scl` needs quotes, and the answer does not say so. A scale that is not there gives equal temperament, with nothing on the display while running | the two-line script as an example |
| **F14** | P24.S2, 2 | 2, both, run | As the card comes, a recording is the last 15 minutes at most and its save mutes the sound. An hour needs `record.mode = "once"` in the file (not in the menus) and Saving at Background; the README's part on recording does not name it | Mode in the Record menu; also P9.S3, which foresaw it |
| **F15** | P24.S2, 4 | 3, (a), run | On one TG a note past its polyphony takes the oldest: the drone. | a word in the docs: give a drone a TG of its own, its channel off |
| **F16** | P24.S2, P24.S5, 2 | 3, both, read | Nothing on the display loads a script or lists them; there is no page for a drone, for chance, or for several players | a page, "Playing together", with Device, Clock and the switches of F4 |
| **F17** | P24.S5, 4 | 4, (b), run | A recording that a power cut ended has no `.mid` or `.lua` beside it | a word in Recording |

Recommended first: F3 and F1 (small, and for many more than Harry), then F2 and the looper's part of F4.
