# The architecture, drawn

> **Read it** to see the whole at once, before [`design.md`](design.md), which has the reasons. What each file is: the folders' READMEs, from [`src/README.md`](../src/README.md) on.
> **State:** as built; a change that moves a part named here changes the diagram in the same commit.
> **In short:** Lua decides, on core 0, C++ sounds, on cores 1 to 3, and between them there are only the natives. A note waits in two places: the event queue, until the main loop's next pass, and the TG, until the next chunk.

**How it is kept:** the diagrams are text ([Mermaid](https://mermaid.js.org/), which GitHub draws). Each box names its folder or files, as a path from the top of
the repository, and the host test `doclinks` checks that they are there. So a `/` is in a box only as part of a path.

## The whole

```mermaid
flowchart TB
    subgraph CORE0["Core 0: the main loop, interrupts and tasks"]
        subgraph LUA["Lua: what is decided"]
            main["The main loop's parts<br/>src/lua/main.lua"]
            dispatch["MIDI and other input, handed on<br/>src/lua/events.lua<br/>src/lua/midi.lua"]
            scripts["Hooks, and the user's scripts<br/>src/lua/hooks.lua<br/>src/lua/scripts.lua"]
            synth["The state of the TGs<br/>src/lua/synth.lua"]
            performances["Performances<br/>src/lua/performance.lua<br/>src/lua/perffile.lua"]
            matrix["Modulation<br/>src/lua/modmatrix.lua<br/>src/lua/curves.lua"]
            menus["Menus and controls<br/>src/lua/menu.lua<br/>src/lua/ui.lua"]
            screens["Displays and dashboards<br/>src/lua/display.lua<br/>src/lua/screen.lua<br/>src/lua/panels.lua"]
            synthcore["The synth cores, and which a TG plays<br/>src/lua/cores.lua<br/>src/lua/synthcore.lua"]
            description["What each core is: its description<br/>src/cores"]
        end
        natives["The natives, the Lua engine and the event queue<br/>src/lua_support"]
        subgraph DEVICES["C++: start-up and devices"]
            kernel["The boot, and the main loop itself<br/>src/core/kernel.cpp"]
            midi["MIDI devices and parser, thru, panics<br/>src/midi"]
            network["RTP-MIDI, UDP MIDI, FTP, telnet<br/>src/net"]
            controls["Encoders, and the text display<br/>src/core/encoder.cpp<br/>src/core/userinterface.cpp"]
            console["The HDMI text screen<br/>src/core/screenconsole.cpp"]
        end
    end
    subgraph AUDIO["Cores 1 to 3, C++: the sound"]
        engine["The engine: shares out the TGs, runs the curves<br/>src/core/synthengine.cpp"]
        tgs["The TGs, each a synth of one of the cores built in<br/>src/audio/tg.h<br/>src/cores"]
        effects["The mixer and the effects, on core 1<br/>src/audio/effect_mixer.hpp<br/>src/core/effects.cpp"]
        output["The output and the recorder, on core 1<br/>src/core/minidexed.cpp<br/>src/audio/recorder.cpp"]
    end
    circle["Drivers: USB, network, SD card, GPIO, sound<br/>circle-stdlib"]

    circle --> midi
    circle --> network
    circle --> controls
    network --> midi
    midi -->|"messages"| natives
    controls -->|"turns"| natives
    kernel -->|"each pass"| main
    main --> dispatch
    natives -->|"events"| dispatch
    dispatch <--> scripts
    dispatch --> synth
    dispatch --> menus
    menus --> synth
    menus --> screens
    performances --> synth
    performances --> matrix
    synth --> synthcore
    synthcore --> description
    synth -->|"notes, parameters"| natives
    matrix -->|"curves"| natives
    screens -->|"text"| natives
    natives --> console
    natives --> controls
    natives -->|"notes, parameters, curves"| engine
    midi -->|"panics"| engine
    engine --> tgs
    tgs --> effects
    effects --> output
    output --> circle
```

What to read in it:

- **Lua decides, C++ sounds.** Between them there are only the natives, one list of functions in
  [`luaapi.h`](../src/lua_support/luaapi.h). Lua calls down; what comes in waits in the event queue until Lua's next pass.
  C++ calls Lua to start it, once a pass, and at a few moments such as a reset ([`design.md`](design.md#the-split), The split).
- **Two worlds that run at once.** All of Lua, the devices and the network's tasks are on core 0. The audio is on cores 1 to 3 and
  waits for nobody. They meet in the engine, at short locks.
- **A TG plays any synth core.** A kernel has one or several, each one's C++ and its description together, and each TG says which it
  plays. Both sides reach them only at the seam ([`src/cores/README.md`](../src/cores/README.md)).
- **What a Pi 1 or Zero has not:** cores 1 to 3 and the network. Its one TG is rendered in the main loop.
- **Left out:** the arrows are the main ways, not all. The boot guard and the memory are in
  [`src/support/`](../src/support/), the other Lua modules in [`src/lua/README.md`](../src/lua/README.md), and what the SD card holds in
  [`docs/configuring.md`](../docs/configuring.md). The patch editor runs the engine and the DX7's core in a browser ([`patch_editor.md`](patch_editor.md)).

Most changes are in one Lua box. A new setting of a TG is a row in [`perffile.lua`](../src/lua/perffile.lua) and, if the engine has it, one in
[`tgparam.h`](../src/core/tgparam.h). A new sound is a synth core. A new kind of device is a class in [`src/midi/`](../src/midi/) or a few natives.
What each needs read and run is in the table of [`README.md`](README.md#by-what-you-are-changing).

## The way of a note

```mermaid
flowchart TB
    subgraph IN["Core 0, as it arrives"]
        arrive["From USB in an interrupt, from the serial port<br/>in the main loop, from the network in a task"]
        device["The device: whole messages, thru, panics<br/>src/midi/mididevice.cpp"]
        queue["The event queue: 512 messages<br/>src/lua_support/luaapi.cpp"]
    end
    subgraph PASS["Core 0, the next pass of the main loop, Lua"]
        drain["Takes each message<br/>src/lua/events.lua"]
        play["The hooks, the TGs that take it by channel<br/>and velocity, then their keys in one call<br/>src/lua/midi.lua"]
    end
    subgraph GIVEN["Core 0, C++"]
        keys["The key range and shift, and<br/>the frame that the TGs start at together<br/>src/core/synthengine.cpp"]
        lock["Each TG: a note for it alone at once, under its lock,<br/>one for several TGs, or delayed, in its queue<br/>src/audio/tgevents.h"]
    end
    subgraph CHUNK["Cores 1 to 3, each chunk"]
        render["Each core takes the next TG not yet taken:<br/>under its lock, what is due, then the sound<br/>src/core/synthengine.cpp"]
        mix["Core 1: the mix, the sends, the effects<br/>src/core/effects.cpp"]
        out["Core 1: the recorder, the venue EQ, the output<br/>src/core/minidexed.cpp"]
    end
    dma["The sound device takes the chunk by DMA<br/>circle-stdlib"]

    arrive --> device
    device --> queue
    queue --> drain
    drain --> play
    play --> keys
    keys --> lock
    device -.->|"a panic, at once"| lock
    lock --> render
    render --> mix
    mix --> out
    out --> dma
```

What to read in it:

- **The wait is in two places:** the event queue, until the main loop's next pass, and the TG, until the next chunk. So
  whatever holds up the main loop holds up notes: slow work is done in steps ([`design.md`](design.md#the-main-loop-and-latency), The main loop and
  latency; measured in [`performance.md`](performance.md#latency-boot-and-memory)).
- **No lock is held for long.** The event queue is filled with interrupts off. A TG has a spin lock, held by the core
  that renders it and for the moment of a note on core 0. A small one in the engine keeps the keys of one note in one chunk.
- **What ends a sound has room kept for it** in both queues, so that a burst of notes cannot leave one hanging.
- **The panics do not wait for Lua.** They go straight to the TGs, and to Lua as well for its own state.

A change to what a note does is most often in [`midi.lua`](../src/lua/midi.lua) or a script's hook. One in [`tgevents.h`](../src/audio/tgevents.h) or in
the sharing out of the TGs concerns every synth core, and needs the Pi: QEMU does not show its timing.

## How the Lua modules hang together

Below, each module needs only what is under it: [`util.lua`](../src/lua/util.lua), [`fault.lua`](../src/lua/fault.lua), [`hooks.lua`](../src/lua/hooks.lua),
[`sched.lua`](../src/lua/sched.lua) and [`kinds.lua`](../src/lua/kinds.lua); the synth cores ([`cores.lua`](../src/lua/cores.lua)); the settings
([`config.lua`](../src/lua/config.lua)), whose schema asks the cores; the display ([`display.lua`](../src/lua/display.lua)). The host test `lualint` says if one
of these comes to need the synth, however indirectly. (Two small rings are in it: the settings and what looks at the pins at power on, which runs between two readings of
them; a performance's file as Lua and as JSON. And what a core adds to the synth, as the DX7's `dx7voice.lua` does, runs when the synth asks for it, and may use what is above.) On top are the screen's panels, the consoles and [`main.lua`](../src/lua/main.lua), which nothing below asks for but `pinsafe.lua`: whether the start is over.

**Between them is a knot** of 27 modules that need each other in a ring: the TGs, MIDI, the targets and the modulation, performances and scripts, the menus,
the controls and the recorder. It was 44, with a second of 10 (the consoles and the panels), until 28 December 2026. What went was functions in the wrong
module: a message is the display's and not the menus', the beat is told to the engine by `tempo.lua`, and a core is given what it used to fetch from above. That made the code
no shorter (31,480 lines without comments, before and after). What is left is one program in 27 files, and each knows of the others for a reason:

- A target is a TG's setting, a macro or a curve, and each of these is asked for by a target's name.
- A CC moves a TG, and a TG that changes its channel lets go of MIDI's pedals.
- A performance loads its scripts, and a script that is loaded gets what the performance has for it.
- A button runs an action, and an action opens a menu, turns the volume or starts the recorder; the Record menu is the recorder's own.

To cut these would take a layer of names or events between them, which hides a need and does not end it. So a module there may require another. Where that goes round,
the one that is asked later requires it inside the function, and says so ([`coding.md`](coding.md#layout), Layout). A module below the knot may not.
