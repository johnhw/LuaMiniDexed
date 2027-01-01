# The in-kernel tests

Lua modules that run inside MiniDexed, in QEMU or on a Pi, and test it from there: `test NAME` on the console. Each has a function
`run (log)` that logs what is wrong and returns whether all was right. A test begins with
[`tests.check`](check.lua), which counts and says; one that has data to freeze logs it (lines `= ...`, or a [`hash`](hash.lua)), and
[`tests/expected/`](../expected/README.md) has what it should be. How to run and add one is in [`tests/README.md`](../README.md#adding-a-test).

| About | Tests |
|---|---|
| settings and the card | [`config`](config.lua), [`configlua`](configlua.lua), [`settings`](settings.lua), [`kept`](kept.lua), [`hardware`](hardware.lua), [`pinguard`](pinguard.lua), [`fscache`](fscache.lua), [`logread`](logread.lua), [`blackbox`](blackbox.lua), [`sdram`](sdram.lua) |
| performances | [`perffile`](perffile.lua), [`perflua`](perflua.lua), [`perfreq`](perfreq.lua), [`perfjson`](perfjson.lua), [`perfsysex`](perfsysex.lua), [`checkpoint`](checkpoint.lua), [`taketgs`](taketgs.lua), [`programs`](programs.lua), [`stick`](stick.lua) (a USB drive with sounds on it), [`nouse`](nouse.lua) (what can do nothing now is not in the menus; what a restart would lose) |
| MIDI, OSC, the synth asked | [`routing`](routing.lua), [`nrpn`](nrpn.lua), [`learn`](learn.lua), [`controllers`](controllers.lua), [`learnhand`](learnhand.lua) (what hands and devices send, in time), [`smfplay`](smfplay.lua), [`osc`](osc.lua), [`pimidi`](pimidi.lua), [`remote`](remote.lua), [`inslist`](inslist.lua) |
| scripts and the Lua runtime | [`hooks`](hooks.lua), [`live`](live.lua), [`sched`](sched.lua), [`tempo`](tempo.lua), [`sequence`](sequence.lua) (notes at beats, and when the engine begins them), [`targets`](targets.lua), [`macros`](macros.lua) (those that every performance has), [`scriptapi`](scriptapi.lua), [`actions`](actions.lua), [`uiapi`](uiapi.lua), [`examples`](examples.lua), [`jit`](jit.lua), [`recursion`](recursion.lua), [`collector`](collector.lua) |
| the TGs and their notes, any core | [`core`](core.lua), [`synths`](synths.lua) (several cores: [`run-core.sh`](../run-core.sh)), [`events`](events.lua), [`synthset`](synthset.lua), [`expression`](expression.lua), [`layers`](layers.lua), [`tuning`](tuning.lua), [`players`](players.lua) (several players at one box), [`response`](response.lua), [`curves`](curves.lua), [`modmatrix`](modmatrix.lua), [`cpuguard`](cpuguard.lua), [`voiceguard`](voiceguard.lua) |
| the DX7's voices and engine | [`patch`](patch.lua), [`voices`](voices.lua), [`dx7swap`](dx7swap.lua) (voices to a real DX7 and from one), [`dx7store`](dx7store.lua), [`voicerange`](voicerange.lua), [`voiceload`](voiceload.lua), [`voicestate`](voicestate.lua), [`library`](library.lua), [`sidecar`](sidecar.lua), [`opext`](opext.lua), [`opstore`](opstore.lua), [`extsysex`](extsysex.lua), [`waves`](waves.lua), [`wavetables`](wavetables.lua), [`algorithms`](algorithms.lua), [`phase`](phase.lua), [`quicknotes`](quicknotes.lua), [`filters`](filters.lua), [`overdrive`](overdrive.lua) |
| effects, the output, recording | [`fx`](fx.lua), [`reverb`](reverb.lua), [`delay`](delay.lua), [`chorus`](chorus.lua), [`eq`](eq.lua), [`venue`](venue.lua), [`asleft`](asleft.lua), [`dsp`](dsp.lua), [`meters`](meters.lua), [`tails`](tails.lua), [`record`](record.lua), [`rectake`](rectake.lua), [`usbsound`](usbsound.lua) |
| controls and menus | [`buttons`](buttons.lua), [`gamepad`](gamepad.lua), [`menuwalk`](menuwalk.lua), [`menukeys`](menukeys.lua), [`consolesays`](consolesays.lua) (what the console answers to those with no display), [`menupick`](menupick.lua), [`menuundo`](menuundo.lua), [`menuvalue`](menuvalue.lua), [`menuview`](menuview.lua), [`shortly`](shortly.lua) (a reason in the words that a display has room for), [`mutesolo`](mutesolo.lua) (a TG muted and soloed: heard at the output), [`drone`](drone.lua) |
| displays and the HDMI screen | [`display`](display.lua), [`displays`](displays.lua), [`welcome`](welcome.lua), [`screen`](screen.lua), [`screenlua`](screenlua.lua), [`screenblank`](screenblank.lua), [`screenmenu`](screenmenu.lua), [`screencon`](screencon.lua), [`consoleview`](consoleview.lua), [`screenrobust`](screenrobust.lua), [`splash`](splash.lua), [`panels`](panels.lua), [`panelsoff`](panelsoff.lua), [`keys`](keys.lua), [`dashboard`](dashboard.lua), [`themes`](themes.lua), [`layouts`](layouts.lua) |
| faults found once, each as it showed | [`hunt`](hunt.lua), [`hunt2`](hunt2.lua), [`hunt3`](hunt3.lua), [`hunt4`](hunt4.lua), [`hunt5-boot`](hunt5-boot.lua), [`hunt5-files`](hunt5-files.lua), [`hunt5-midi`](hunt5-midi.lua), [`hunt5-net`](hunt5-net.lua), [`hunt5-runtime`](hunt5-runtime.lua), [`hunt5-screenui`](hunt5-screenui.lua), [`hunt5-synthlua`](hunt5-synthlua.lua), [`hunt6`](hunt6.lua), [`mends18`](mends18.lua) (the correctness review's), [`fuzzfinds`](fuzzfinds.lua) (what the long host fuzz found) |
| what somebody relies on who has only the card and the menus; what the original project's users asked for | [`robust`](robust.lua); [`issues`](issues.lua) |
| Test of what a modulation route can move beside the sound's own parameters | [`modtargets`](modtargets.lua) |

**Not tests, but shared by them:** [`check`](check.lua), [`left`](left.lua) (what a test left changed: a failure), [`pump`](pump.lua) (waits, a PC keyboard's keys, garbage measured), [`hash`](hash.lua), [`written`](written.lua) (what waits for the card is written now), [`screentest`](screentest.lua) (a guard for no screen, and the screen put back), [`smf`](smf.lua) (reads a MIDI file),
[`dx7algs`](dx7algs.lua) (the DX7's 32 algorithms as definitions). [`tests/lib.sh`](../lib.sh) knows them by name.

## Writing one

- **Hash only what is the same every time,** in QEMU and on a Pi: no times, addresses, random names or counts from the audio core.
- **Put everything back.** In the medium tranche a Pi runs them all in one boot, with Lua alone started again between; and the card and the settings there are somebody's.
  Settings, macros and routes, scripts or curves that a test leaves changed fail it ([`left`](left.lua)). One that is to leave them says why: `M.leaves = "why"`.
- **No check inside an `if` that may not come true.** It is skipped, and nobody is told. What the checks need is asked for by `check.must(value, "what")`, which fails.
- **A new one is put in the list above** by [`tools/listnew.py`](../../tools/listnew.py), as is a new module in its README.
- **Wait for a state, with a limit,** not for a number of milliseconds ([`pump.settle`](pump.lua) for a performance): voices and effects are taken at the next chunk.
- They are on the card, not in the kernel: `qemu/make-sd.sh` alone brings a change to one.
