# The people it is for: personas

> **Read it** before you design a menu, a setting, a panel, a message or a default, and before you test the UI on people
> (real or [simulated](../simulated-users.md)). The walks through, step by step, are in [`scenarios.md`](scenarios.md).
> **State:** a draft for the user to review. It grew from the user's first pass: its 13 people, ten more, then Harry (P24) and Grey (P25).
> **In short:** many people want only to plug in and play, the same way every time; a few want to change everything.
> Both must be served, and the first must never pay for the second. What a first-day user needs is in the menus, never only
> in a file. A saved sound, and a stage set-up, never change by surprise. Refer to people and walks by their ids (P1, P1.S1).

**Parts:** [How to use them](#how-to-use-them) · [The personas](#the-personas) · [Who uses which way in](#who-uses-which-way-in) ·
[What the set means for the design](#what-the-set-means-for-the-design)

## How to use them

- **Each persona has an id, P1 to P25, and each walk one of its own, P1.S1 and on.** Tests, notes and commits name them by it.
  The ids never change and are never used again: a persona or walk that goes is marked *retired*, and stays.
- **The walks are in [`scenarios.md`](scenarios.md),** each with its situation, its steps, what the person must see or hear,
  where it can go wrong, and what "done" is. "Done" is judged at the next start, as [`simulated-users.md`](../simulated-users.md)
  says: not by what the screen said.
- **How they are analysed:** five questions, by reading the source as the persona and by a sock-puppet agent in the simulator,
  in [How the walks are analysed](scenarios.md#how-the-walks-are-analysed).
- **A walk can be run three ways:** by a person with the real box; on paper, a step at a time, asking "what does the screen say
  now, and would this person understand it?"; or played by the simulator in [`tests/simusers/`](../../tests/simusers/), with
  one of its kinds of user (careful, mild, confused, chaotic...) as the persona's hands. The persona says *what* they try;
  the kind says *how well*.
- **Words.** A *way in* is a way to drive the synth: the small display (an LCD or OLED) with a knob and buttons; the HDMI
  screen with a PC keyboard; a game pad; the patch editor in a browser (and its live page); a MIDI controller (with MIDI
  learn); the console (serial, telnet, or the HDMI screen's Lua console); the files on the SD card; the network (FTP, OSC,
  network MIDI). The features are named as [`docs/`](../../docs/) names them.

## The personas

Each has: who they are; their set-up and ways in; what they want; what they know and do not; what frustrates them; what
success is. The user supplied the first thirteen, in this order, and added P24 and P25.

### P1 Andy, a jazz pianist

- **Who:** in his fifties, plays three or four gigs a week in bars and at weddings. Plays a weighted 88-key MIDI keyboard.
- **Set-up:** a ready-made box with a small LCD, a USB MIDI keyboard, a sustain pedal, the box's output into a small PA. No
  screen, no computer at the gig. **Ways in:** the MIDI keyboard; the knob, rarely.
- **Wants:** to plug in and play. An electric piano, a DX piano, a pad under them. Volume, and perhaps reverb, from the box.
- **Knows:** music and the keyboard, deeply. Not synthesis, not files, not Lua; would not open `minidexed.lua`.
- **Frustrated by:** anything that is not as it was last night; a menu he did not mean to enter; a stuck note; a boot that asks
  a question; a sound that changed after an update.
- **Success:** he switches it on at every gig for a year and it is the same instrument, ready before he has his coat off.

### P2 Aliyah, a patch designer

- **Who:** in her thirties, makes and sells sound banks. Thinks in operators, ratios and envelopes. Plays little.
- **Set-up:** a Pi 4 on her desk, HDMI monitor, a MIDI controller with eight knobs and pads, a laptop with the patch editor.
  **Ways in:** the patch editor (main), MIDI learn on the controller, the HDMI menus; the files now and then.
- **Wants:** to edit fast, to hear each change at once, to compare two versions of a sound (A against B), to keep many
  versions, to export banks as `.syx` that a real DX7 and other tools read.
- **Knows:** FM well, DX7 SysEx, a little of the settings file. No Lua.
- **Frustrated by:** a change she cannot take back; not knowing which version she is hearing; a difference between the
  editor's sound and the Pi's; losing work to a crash or a power cut.
- **Success:** a bank of 32 voices made in an afternoon, every one compared, saved, and the same on the Pi, in the editor and on a DX7.

### P3 Barold, an electronic dance musician

- **Who:** a professional, plays clubs and festivals, records in his studio. Builds evolving sounds and "macro" instruments
  where one knob moves many things.
- **Set-up:** a rack box with an HDMI monitor in the studio and none on stage; two MIDI control surfaces (faders, knobs, pads),
  a sequencer sending MIDI clock. Red-green colour blind. **Ways in:** MIDI controllers and MIDI learn (main); the HDMI screen and
  files in the studio; on stage, only the controllers and perhaps the LCD.
- **Wants:** many controls mapped once, recalled with each performance; modulation; scripts (arpeggiator, looper) in time with
  the clock; set-ups that do the same on stage as in the studio; the stage boot modes.
- **Knows:** synths, MIDI, controller mapping, a little scripting by copying examples.
- **Frustrated by:** a mapping that is lost or differs after a reboot; a dark stage where he cannot read a small screen; a
  recording that mutes the sound to save; anything that needs a screen on stage; colours alone that carry meaning.
- **Success:** a two-hour set with no glance at the box, and the studio's set-up on the stage by loading one performance.

### P4 Margarita, a tinkerer

- **Who:** in her twenties, circuit-bends toys and old keyboards, solders, builds odd instruments. Not a software developer;
  has never used a C++ compiler.
- **Set-up:** a Pi she wired herself, with an OLED, encoders, extra buttons, LEDs, sensors; a laptop to edit files on the card.
  **Ways in:** files on the card, the example scripts (which she changes), the small display, the walkthrough of new hardware,
  the console now and then.
- **Wants:** to try new ideas quickly: a sensor that bends the pitch, a button that does something odd. To change a script she
  found and see what happens.
- **Knows:** electronics, wiring, pins. Can edit a text file and follow an example. Lua only by copying.
- **Frustrated by:** an error she cannot read; having to build a kernel; a wrong wire that is silent; losing an afternoon to
  a typo.
- **Success:** a new control wired and doing something musical in an evening, with no compiler, and the box still starts if she
  gets it wrong.

### P5 David, who was given one

- **Who:** received a ready-made LuaMiniDexed box for Christmas. Has played a home keyboard; likes synths from videos; has
  just opened the box.
- **Set-up:** the box (with a small LCD and a knob), its power supply, perhaps a cheap USB MIDI keyboard or none; headphones; a
  TV. **Ways in:** the knob and the LCD; perhaps a PC keyboard; the docs on his phone.
- **Wants:** to hear something good today, then to learn what it can do.
- **Knows:** what a keyboard is. Not MIDI channels, not TGs, not FM, not SD cards.
- **Frustrated by:** silence with no reason given; words he does not know (TG, operator, performance); a manual that starts with
  settings files.
- **Success:** a sound within five minutes of opening the box, a few more within the hour, and knowing where to go next.

### P6 Floyd, a YouTuber

- **Who:** makes videos about instruments. Reviews many; has a day or two for each.
- **Set-up:** the box, a good keyboard, an audio interface, cameras; an HDMI monitor to film; the patch editor on a laptop.
  **Ways in:** the menus (on the LCD and on HDMI), MIDI keyboard, the patch editor, recording.
- **Wants:** to find the real capabilities fast, judge the sound quality, show the controls on camera, and make a short demo
  that sells it: the best performances, layers, effects, an arpeggio, a script, the dashboard.
- **Knows:** synths broadly, many products. Not this one. Will read a quick start but not a reference.
- **Frustrated by:** features hidden behind files or a custom kernel (the other synths are not in the release yet); a screen
  that films badly; no clear "what makes it special" path; noise on the output.
- **Success:** a fair, impressed review, with a demo of the high points recorded in an afternoon.

### P7 Adrena, a software engineer learning bare metal

- **Who:** a professional software engineer (web and back end), new to real-time audio and to bare metal.
- **Set-up:** a Pi 4 with a DAC, a serial adapter, a Linux laptop with the source. **Ways in:** the source and the notes, the build,
  the console, QEMU and the tests.
- **Wants:** to learn how a reliable real-time system is built: the audio thread, the main loop, the C++/Lua split, the
  watchdogs, the tests. Perhaps to contribute.
- **Knows:** programming, git, testing. Not DSP, not Circle, not the Pi's hardware.
- **Frustrated by:** a build that fails on her machine; notes that assume what she does not know; no way to see timing.
- **Success:** she builds it, runs the tests, follows a note from the design to the code, and makes a small change that passes
  them.

### P8 Nigel, a hip-hop producer

- **Who:** makes beats in a DAW. Never plays live. Likes rhythmic sounds, plucks, basses, stabs, more than pads.
- **Set-up:** the box on USB MIDI from his computer, the DAW sending notes and MIDI clock; the box's audio into his interface.
  **Ways in:** MIDI from the DAW (main), the patch editor, the menus now and then.
- **Wants:** parts played by the DAW, in time; several TGs on several channels, each recorded on its own track; arpeggios and
  loops locked to the DAW's clock; tight timing.
- **Knows:** DAWs, MIDI routing, sampling. Not FM in depth.
- **Frustrated by:** latency and jitter; an arpeggio that drifts from the clock; not knowing which channel a TG listens on; a
  sound that changes on reload of the project.
- **Success:** a beat with three FM parts and a SoundFont drum kit from the box, all tight to the grid, recalled when the
  project opens.

### P9 Amaranth, an ambient live coder

- **Who:** an experienced Lua programmer; makes ambient music by changing code as it plays; streams it. Never uses a MIDI
  instrument. Knows little of LuaMiniDexed.
- **Set-up:** the box on Wi-Fi, a laptop with her editor, the HDMI screen captured for the stream. **Ways in:** live coding
  (scripts sent over the network), the console, the HDMI screen, recording.
- **Wants:** to send a changed script and hear it at once; long, slow, evolving textures; to record always; to show the code and
  the dashboard on the stream.
- **Knows:** Lua, deeply; live coding (other tools). Not this API, not FM.
- **Frustrated by:** a mistake that stops the sound on stream; an API she must guess; a reload that takes long; output that is
  not in her editor.
- **Success:** a one-hour stream with no silence, the recording of all of it on the card.

### P10 Glarg, a modular synth fan

- **Who:** has a wall of Eurorack. Is building a MiniDexed into it, with external ADCs that turn control voltages into
  numbers for the Pi.
- **Set-up:** a Pi in a panel, an ADC on I2C, knobs and buttons on the front panel, an OLED; MIDI from his sequencer. **Ways in:**
  his own panel's controls; files and scripts on the card; the console while building.
- **Wants:** voltages to modulate anything; scripts recalled by a button; many sounds a button apiece; everything playable
  without a screen.
- **Knows:** modular synthesis, voltages, wiring; scripting enough to adapt an example.
- **Frustrated by:** control that steps or lags; a script that cannot reach a parameter; a panel he must reprogram after an
  update.
- **Success:** a voltage from a sequencer moving an operator's level, and a front-panel button switching between four
  script-and-sound set-ups, every time it powers on.

### P11 Simone, with a game pad and a TV

- **Who:** a home user, no musical instrument, no experience. Has a game pad and a TV; wants to try before she buys a keyboard.
- **Set-up:** a Pi (borrowed, or bought cheaply), the TV on HDMI for picture and sound, a wired game pad; perhaps a PC keyboard.
  **Ways in:** the game pad, the HDMI screen, a PC keyboard; perhaps the patch editor in her browser before anything else.
- **Wants:** to hear sounds, to play something, to find out if she likes it.
- **Knows:** game pads, TVs. Nothing of music or synths.
- **Frustrated by:** needing to make an SD card; needing a keyboard to hear anything; jargon; silence.
- **Success:** in half an hour she has heard many sounds and played some notes, and knows whether to buy a keyboard.

### P12 Drew, who wants everything

- **Who:** wants the most powerful and configurable synth there is. Spends hours exploring settings. Never plays live: it is
  a fascinating toy.
- **Set-up:** a Pi 5 with an HDMI monitor and PC keyboard, a MIDI keyboard, the network on; kernels he builds with every synth
  core. **Ways in:** all of them: HDMI menus, files, the console, scripts, the patch editor, OSC.
- **Wants:** to reach every parameter, to know every option, to try the other synths, microtuning, oversampling, 32 TGs.
- **Knows:** a lot, and reads the reference.
- **Frustrated by:** a setting that exists but is not in the menus; limits he cannot change; settings documented in one place
  and not another.
- **Success:** he finds no setting he cannot reach, and every one is explained.

### P13 Idris, a musician on trains

- **Who:** a professional musician who spends hours on trains. Sketches ideas on the move.
- **Set-up:** a small box (a Pi Zero 2 or Pi 4 in a small case, small display), a USB drum pad, headphones, a power bank, his phone
  (which can make a Wi-Fi hotspot). **Ways in:** the drum pad, the small display and knob, the phone's browser (the patch editor,
  its live page), OSC from the phone.
- **Wants:** to start quickly, play with sounds and rhythms, record ideas and take them home; little cabling.
- **Knows:** music deeply; synths well; not the internals.
- **Frustrated by:** a box that needs a mains plug, a monitor or a laptop; a power bank that browns it out; small text on a moving
  train; losing a recorded idea when the power goes.
- **Success:** an idea recorded on the train, with its MIDI and performance, opened at home the same evening.

### P14 Keiko, a DX7 veteran

- **Who:** in her sixties, played a DX7 and a TX816 in sessions in the 1980s. Still owns a DX7. English is her second language.
- **Set-up:** her DX7 as a MIDI keyboard into the box's DIN socket; a small LCD; her own `.syx` banks. **Ways in:** the DX7's front
  panel (over SysEx), the small display, the files on the card for her banks.
- **Wants:** her sounds exactly as the DX7 played them, eight voices at once as on a TX816, to edit from her DX7's panel.
- **Knows:** the DX7 inside out, in its own words (operator, algorithm, EG rate and level, "voice", "function"). Not Lua, not files.
- **Frustrated by:** a sound that is nearly right; words that differ from the DX7's; long English sentences on a screen.
- **Success:** her banks load and sound right; she edits a voice from the DX7's panel and hears it on the box.

### P15 Tomasz, coming from the original MiniDexed

- **Who:** has used upstream MiniDexed for years; a box he built, `.ini` performances, MIDI mappings, a habit of menus.
- **Set-up:** his own box (an LCD, two encoders, a DAC), a computer to convert the card. **Ways in:** the small display and
  knobs, the files, the converter `tools/ini2lua.py`.
- **Wants:** his performances and banks moved over, nothing lost, the menus where he expects them; then the new features.
- **Knows:** MiniDexed's menus and `.ini` files; Python enough to run a script.
- **Frustrated by:** a performance that sounds different (pan, effects' level); a menu item that moved; a step he did not know
  he needed.
- **Success:** his card converted in ten minutes, each performance as it was, and he knows what differs and why.

### P16 Grace, a music technology teacher

- **Who:** teaches 14 to 16 year olds in a school. Has twelve boxes for a class of twenty-four, in pairs, a lesson of fifty minutes.
- **Set-up:** each box with a small LCD and a cheap MIDI keyboard; headphones; one with an HDMI projector for her.
  **Ways in:** the small display and keyboard (pupils); HDMI and files (Grace, before the lesson).
- **Wants:** every box in the same, known state at the start of a lesson; pupils able to explore but not to break it; a lesson on
  FM that builds from one operator; work pupils can keep (a saved voice, a recording).
- **Knows:** music technology and DAWs; is not an engineer; has no time.
- **Frustrated by:** a box a pupil left odd; a lost lesson to set-up; a box that will not start; settings that differ from box to box.
- **Success:** twelve boxes the same in ten minutes, a lesson that works, and at its end the boxes go back to the known state.

### P17 Ravi, a blind keyboard player

- **Who:** a skilled keyboard player who is blind. Uses a screen reader on his laptop and phone.
- **Set-up:** the box with no display he can read; a MIDI keyboard; a laptop on the network. **Ways in:** the MIDI keyboard; the
  console over telnet with his screen reader; the files on the card with his laptop; the patch editor if its pages read well.
- **Wants:** to choose sounds, set the volume and save a performance without sighted help; to know what the box says.
- **Knows:** keyboards, MIDI, his screen reader, a terminal.
- **Frustrated by:** anything shown only on a screen; menus that change under him; tones and colours as the only signal;
  web pages whose controls have no names.
- **Success:** he sets up a performance for a gig on his own, and can tell from sound or text alone that it is saved.

### P18 Helen, an older hobbyist

- **Who:** in her seventies, retired, played organ in her church for decades. Has arthritis in her hands and needs reading glasses.
- **Set-up:** a ready-made box, her home keyboard by USB, a TV she could use on HDMI. **Ways in:** the knob and small display
  (hard for her), the HDMI screen with large text, the keyboard.
- **Wants:** organ, piano and string sounds; to find her favourites again; to keep the volume where she likes it.
- **Knows:** music and organ registrations. Not computers beyond email.
- **Frustrated by:** a small knob that must be pressed and turned at once; a long press she cannot time; tiny text; a step she
  cannot undo.
- **Success:** her six favourite sounds a turn or a button away, in text she can read, and nothing she does loses them.

### P19 Sam, who builds and sells boxes

- **Who:** runs a small business making ready-made boxes (cases, displays, a DAC) and kits. Sells to people like P5, P16 and P18.
- **Set-up:** a bench, many Pis, cards written in batches. **Ways in:** the files (a board preset, `minidexed.lua`), the walkthrough
  of new hardware, the boot modes, the console.
- **Wants:** a board preset for her hardware; every box tested before it ships; a card image she can make again; customers who
  rarely need her help; to update customers' boxes safely.
- **Knows:** the hardware well, the settings well, the project's releases.
- **Frustrated by:** a release that changes a pin or a default; a customer's problem she cannot see; a test that needs a person
  at every step.
- **Success:** a batch of ten boxes built, checked by the walkthrough and shipped in a morning; a customer's report she can read.

### P20 Jun, a synth core developer

- **Who:** a DSP engineer; has written synths in C++ for plugins. Wants to bring a synth (say, an electric piano) to the box.
- **Set-up:** the source, the build, QEMU, a Pi with a serial console. **Ways in:** the source, the core guide, the tests, the
  console, the patch editor (which shows a core from its description).
- **Wants:** a clear seam: what a core must do, what the host does; to test on the host before the Pi; to know the cost in time.
- **Knows:** DSP, C++, plugins. Not Circle, not Lua, not this project's rules.
- **Frustrated by:** a seam that is not written down; a core that must know of menus or files; a build he cannot run.
- **Success:** a core that plays in a TG, appears in the menus and the patch editor with no UI code of his, and passes the tests.

### P21 Lena, a script author who shares

- **Who:** writes scripts (a chord memory, a Euclidean rhythm, a step sequencer) and shares them on a forum. Others use them.
- **Set-up:** a box on the network, the HDMI screen, a laptop. **Ways in:** scripts (live coding), the console, the files; MIDI
  SysEx to send a script to another person's box.
- **Wants:** an API that stays; her script's settings in the menus, MIDI-learnable and saved in the performance with no menu
  code; to tell users in one line how to install it.
- **Knows:** Lua well, this API fairly.
- **Frustrated by:** a release that breaks her script; users who cannot install it; errors that her users cannot report to her.
- **Success:** a script dropped in `lua/scripts/` that works for strangers, on releases she did not test.

### P22 Bev, a keyboardist in a covers band

- **Who:** plays forty songs a night with a band, each song with its own sounds, often a split or a layer.
- **Set-up:** a master keyboard sending program changes; the box (small LCD) on stage; a set list. **Ways in:** program changes
  and the keyboard; the set list script; the patch editor at home.
- **Wants:** one press for the next song, the right split and layer; no gap or glitch when she changes; the set list in order.
- **Knows:** keyboards, splits, layers, program changes. Little of synthesis or files.
- **Frustrated by:** a change of performance that cuts a held note or clicks; losing her place in the set list; a dim LCD on a
  bright stage.
- **Success:** a whole night with no wrong sound, and the set list edited for the next gig in ten minutes.

### P23 Pat, who helps others on the forum

- **Who:** an experienced user who answers questions from new users, by text, never with the box in front of them.
- **Set-up:** their own box; others' logs and reports pasted to them. **Ways in:** the files others send (`minidexed.log`,
  `WIRING-REPORT.txt`, `minidexed.lua`), the docs, their own console to try.
- **Wants:** to know quickly what a stranger's box is, what release, what went wrong; to send back one line that fixes it.
- **Knows:** the project well; not the other person's hardware.
- **Frustrated by:** "it doesn't work" with no log; a report that lacks the release or the board; fixes that need many round trips.
- **Success:** most problems solved in one reply.

### P24 Harry, who makes experimental music

- **Who:** in their forties, works in a library, makes music at night: retuned drones, loops that drift apart, pieces made by chance.
  Puts out long recordings, and hosts an evening once a month where anyone may play.
- **Set-up:** at home, a Pi 4 box as the release's card has it (a two-line LCD, two knobs, a DAC), a 25-key USB keyboard, a small USB
  box of eight faders, a laptop, a USB stick. At a gathering the same box and a pair of speakers in a room of six to ten people, with
  what they bring: a pad controller, a hardware sequencer with its own clock. No screen, no laptop. **Ways in:** MIDI controllers, and
  files and scripts on the card (main); the small display and knobs; at home the console and FTP.
- **Wants:** a tuning of their own for each part, and to change it under a held note; a drone that goes on for an hour with no hand on it,
  always moving a little; loops of unequal length side by side; chance that is new each night, and a number that brings back a night they
  liked; the whole hour recorded; an instrument that several people can play at once, and nobody can spoil.
- **Knows:** tuning, deeply (ratios, cents, Scala files); tape loops; what an envelope and a filter do. Has changed other people's scripts,
  and never written one from nothing. Not FM, not MIDI SysEx.
- **Frustrated by:** a tuning that is for everything or nothing; a drone cut by a menu, a save or a full set of voices; loops held to the bar; a "random"
  that is the same each night; a take that ends at fifteen minutes; explaining a box to a stranger while it hums.
- **Success:** an evening of two hours that nobody led, with the box in the middle, that begins from nothing and ends in silence, and all of it on the stick.

### P25 Grey, who performs with TouchOSC

- **Who:** performs electronic music from a tablet. Grey launches prepared sequences and shapes their sound live.
  The sequences supply the notes.
- **Set-up:** a tablet running a custom TouchOSC layout over a dedicated stage network, LuaMiniDexed as one sound source,
  and a hardware sequencer and other MIDI instruments. A lighting controller drives the DMX rig and takes its timing
  from the stage clock through an existing bridge. Grey builds the layout and prepares the set on a laptop. **Ways in:**
  OSC is the main control surface. MIDI brings in notes and clock from the sequencer. Grey edits files and scripts on
  the card and uses the console at rehearsal.
- **Wants:** named cue buttons, banks of faders and XY pads that can change several parameters together, and feedback on
  the tablet about the cue that is playing. Sequences, the other MIDI instruments and lighting cues should stay in
  step. If the tablet drops off the network, the wired instruments should carry on and the tablet should show the
  current state when it returns.
- **Knows:** OSC addresses and message types, TouchOSC layouts, MIDI routing and clock, and enough Lua to adapt a
  script. The lighting operator looks after DMX fixtures and addresses.
- **Frustrated by:** a cue that fires on both press and release, a tablet showing yesterday's settings, a second
  device taking over the clock, or a reconnect that launches a cue or jumps a level.
- **Success:** after power-up the custom layout controls the right sounds, each cue starts on its intended beat, and
  Grey can recover the tablet during a rehearsal without breaking the set or losing their place.

## Who uses which way in

● the main way, ○ now and then. *Network* is FTP, OSC, network MIDI and live coding's reload; *console* is serial, telnet
or the HDMI screen's Lua console.

| | Small display and knob | HDMI and PC keys | Game pad | Patch editor | MIDI controller, learn | Console | Files on the card | Network |
|---|---|---|---|---|---|---|---|---|
| P1 Andy | ○ | | | | ● | | | |
| P2 Aliyah | | ● | | ● | ● | | ○ | ○ |
| P3 Barold | ○ | ○ | | ○ | ● | | ○ | ○ |
| P4 Margarita | ● | | | | ○ | ○ | ● | |
| P5 David | ● | ○ | ○ | | ● | | | |
| P6 Floyd | ● | ● | | ● | ● | | ○ | |
| P7 Adrena | | ○ | | | | ● | ● | ○ |
| P8 Nigel | ○ | | | ● | ● | | | |
| P9 Amaranth | | ● | | | | ● | ● | ● |
| P10 Glarg | ● | | | | ● | ○ | ● | |
| P11 Simone | | ● | ● | ● | | | | |
| P12 Drew | ○ | ● | | ● | ● | ● | ● | ● |
| P13 Idris | ● | | | ○ | ● | | | ● |
| P14 Keiko | ● | | | | ● | | ○ | |
| P15 Tomasz | ● | | | | ● | | ● | |
| P16 Grace | ● | ○ | | ○ | ● | | ● | |
| P17 Ravi | | | | ○ | ● | ● | ● | ● |
| P18 Helen | ○ | ● | | | ● | | | |
| P19 Sam | ● | ○ | | | ○ | ● | ● | ○ |
| P20 Jun | | | | ● | | ● | ● | |
| P21 Lena | | ● | | | ○ | ● | ● | ● |
| P22 Bev | ● | | | ○ | ● | | | |
| P23 Pat | ○ | | | | | ● | ● | |
| P24 Harry | ○ | | | | ● | ○ | ● | ○ |
| P25 Grey | | | | | ● | ○ | ● | ● |

Read down a column to see who a way in must serve. The small display serves the most people, and the least able
(P5, P16's pupils, P18, P22 on a bright stage); the MIDI controller is the one way nearly everyone uses.

## What the set means for the design

**The order of what matters, when two needs pull apart:**

1. **Sound first, the same every time.** P1, P3, P13, P22 play; a saved sound, a learnt control and a stage set-up never
   change by surprise, across reboots and releases. (The project's rule already: a sound people have saved does not change.)
2. **A first sound in five minutes with no file and no word of jargon** (P5, P11, P18, P16's pupils). Everything a first-day user
   needs is in the menus.
3. **Never lose work** (P2, P9, P13, P16): saves are whole after a power cut, a mistake can be undone, a recording is kept.
4. **Then depth:** everything reachable (P12), changeable (P4, P10, P21), and readable from the inside (P7, P20).

**The tensions:**

- **Stable against changeable.** P1 and P22 want an instrument that never changes; P12, P4 and P9 want to change everything.
  The defaults serve P1; depth is one deliberate step away (a menu further down, a file, a script), and the stage modes
  (`readonly`, `iron`, `lockdown`) shut that step for a gig. A script's mistake stops the script, not the sound.
- **A 16x2 display against 32 TGs.** The small display is the way in for the least expert, and it has two lines. Its menus
  must be shallow where beginners go (sounds, volume, save) and deep only behind them. The HDMI screen can show everything;
  the small display cannot, and must not be the only way to anything a beginner needs either.
- **Plain words against DX7 words.** P5 and P11 do not know "operator" or "TG"; P14 knows only the DX7's words. Keep the DX7's
  words for the DX7's things (operator, algorithm, EG), and plain words for the rest; say "TG" only where it cannot be avoided,
  and explain it once where it first appears. Short sentences help P14 and every reader in a second language.
- **Files against menus.** P4, P10, P15, P19 and P21 are happy in files; P1, P5, P11, P18 and P22 never open one. A file may
  be the only way to something rare, but never to a first-day need (the volume, the sound output, the Wi-Fi are the hard cases:
  today some need the card in a computer).
- **Feedback without sight.** P17 cannot see the display, P3 cannot read it on a dark stage, P18 can hardly read it, P10 and P1
  have none to look at. What the box says must also reach the console as text, and what matters on stage (saved, loaded,
  panic) should be audible or on an LED too. Colour is never the only signal (P3).
- **Hands.** P18 cannot press and turn at once or time a long press. Every such gesture has another way (a button, a menu
  item, the HDMI keys, a game pad).
- **Always recording against never interrupting.** P9 and P13 want everything recorded; P3 and P22 cannot have the sound mute
  while a recording is saved. A save on stage needs to be a choice made beforehand.
- **Open against controlled.** P16 and P19 need boxes that return to a known state and cannot be left odd by a pupil or customer;
  P4 and P12 want nothing locked. A known state to return to, chosen by the owner, serves both.
- **A stable API against progress.** P21's scripts and P20's core run on releases they did not test. What scripts and cores use
  is a contract, as files are ([`compatibility.md`](../compatibility.md)).
- **Control and timing can travel separately.** P25 launches cues over OSC while the wired sequencer supplies notes
  and clock. The tablet must be able to recover its view of the set while the music carries on.
- **Diagnosis at a distance.** P23 and P19 help people they cannot see. Every report and log names the release and the board,
  and says what was wrong in words the helper can repeat.

**Where the walks are likely to find gaps** (to check, not yet known): playing notes from a game pad alone (P11.S1); the volume
and sound output without a file (P5.S1, P11.S2); a known state for a class (P16.S1); a screen reader through the console (P17);
large text and no press-and-turn on the HDMI screen and small display (P18); the other synths, which need a kernel of one's own
(P6.S3, P12.S3).
