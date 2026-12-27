# Changes to upstream sources

MiniDexed builds five projects it does not own: Circle (bare-metal Raspberry Pi
support, through circle-stdlib), Synth_Dexed (the DX7 sound engine), LuaJIT, for the
synth core `sid` reSID (the C64's sound chip), and for `sampler` TinySoundFont. Their
code is never edited in place. Each change is a diff in [`src/patches/`](../src/patches/), or for a synth core's submodule
(`src/cores/NAME/upstream`) in that core's `patches/`, applied at build time to the submodule's checkout. The table below lists every diff
([`tests/host/doclists.sh`](../tests/host/doclists.sh) checks it), and the sections after it say more of the larger
ones: what each changes, why it was needed, and what it was checked with.

The submodules are pinned:

- circle-stdlib: v17.2, with Circle at b42d060 ([`tools/submod.sh`](../tools/submod.sh));
- Synth_Dexed: a02b5c0;
- LuaJIT: b82d612 (2.1);
- reSID: 03e31bc (0.16, of 2004), in its author's repository. Why not 1.0: [`engines.md`](engines.md);
- TinySoundFont: a3621a1 (16 November 2026).

A diff is written against that tree. Moving a pin means checking that every diff still
applies and still does what it says.

## Summary

| Diff | Project | What it gives | Why |
|---|---|---|---|
| [`luajit-baremetal.diff`](../src/patches/luajit-baremetal.diff) | LuaJIT | executable memory supplied by the kernel; a floor for the C stack; the watchdog can stop a pattern match; at most 4M entries in the table of texts | the JIT and FFI callbacks need memory they can run code from, and there is no OS to ask; recursion through C ran off the stack (no guard page), and a match that backtracks for ever runs in C, where the watchdog's hook never does |
| [`circle-emmc-highspeed.diff`](../src/patches/circle-emmc-highspeed.diff) | Circle | the SD card's high speed (50 MHz, Circle's `SD_HIGH_SPEED`) chosen at run time: `CEMMCDevice::SetHighSpeed` before `Initialize`, `IsHighSpeed` after | off by default, on with `sdfast=1` in `cmdline.txt` ([`core/circle_stdlib_app.h`](../src/core/circle_stdlib_app.h)); on .233's card writes about 20% faster and reads twice as fast, every byte read back as written ([`notes/recording.md`](recording.md), step 1) |
| [`circle-emmc-poll.diff`](../src/patches/circle-emmc-poll.diff) | Circle | the SD card polled every 1 ms while it starts, and no wait for a voltage switch there is not | boot time: Circle waited 500 ms a poll |
| [`circle-emmc-retry.diff`](../src/patches/circle-emmc-retry.diff) | Circle | between the tries of a card transfer the lines are reset and the card stopped; at most 2 s for the card to get ready; 50 MHz only if the card says it switched; a card reset that failed half way is made again at the next access | one CRC error of a transfer of several blocks failed all three tries; a card reset only in part was taken for ready, and took nothing until the Pi restarted; a card that died held the Pi for ever; one that refused high speed was clocked at 50 MHz |
| [`circle-tcp-ack.diff`](../src/patches/circle-tcp-ack.diff) | Circle | a 1-byte ACK counted as data | FTP downloads whose last segment was 1 byte never finished |
| [`circle-sound-underruns.diff`](../src/patches/circle-sound-underruns.diff) | Circle | a count of the chunks the sound device filled with silence | the screen's Stats shows missed buffers (`md_audio_underruns`); Circle padded them without a trace |
| [`circle-sound-unstuck.diff`](../src/patches/circle-sound-unstuck.diff) | Circle | silence from every sound device at once, on any core (`CSoundBaseDevice::SilenceAll`, `SilenceBuffers`); a hook a panic calls first (`g_pPanicHook`); the sound's DMA buffers back in step after a missed interrupt; HDMI at a rate with no code of its own | a halt played the last two chunks round and round, loud, for 2 s; interrupts off for over a chunk left a buzz until a reboot; `sound.sample_rate = 64000` halted at every boot |
| [`circle-log-lines.diff`](../src/patches/circle-log-lines.diff) | Circle | `CLogger::RegisterLineHandler`: each log line handed over with its severity and source | the HDMI console shows the log in panes, coloured by severity; Circle's logger offered only the text written to its device |
| [`circle-dma-source-stride.diff`](../src/patches/circle-dma-source-stride.diff) | Circle | `SetupMemCopy2D` with a source stride, and the source's cache clean made optional | the HDMI console scrolls a narrow pane by a DMA move inside its pixels; it cleans the rows it drew itself, not the whole screen each copy |
| [`circle-i2c-timeout.diff`](../src/patches/circle-i2c-timeout.diff) | Circle | a time limit on every I2C wait; after it, each transfer to that address on that bus fails at once for a second | a stuck bus hung the main loop until the hardware watchdog reset the Pi; one hold for all addresses failed the DAC's probe at boot after an LCD's |
| [`circle-spi-rp1.diff`](../src/patches/circle-spi-rp1.diff) | Circle | a Pi 5's SPI: never more bytes under way than its receive FIFO has room for; the clock and the mode set while the controller is off, else they do not change; an ST7789 that misses a write is no assert | a write of over 64 bytes failed when another task ran in between, and halted the Pi; a transfer's own clock did nothing. Tried on a made-up controller only ([`tests/host/spi5`](../tests/host/spi5/)) |
| [`synth-dexed-tuning.diff`](../src/cores/dexed/patches/synth-dexed-tuning.diff) | Synth_Dexed | a tuning table per instance | microtuning (Scala, MIDI Tuning Standard) |
| [`synth-dexed-voices.diff`](../src/cores/dexed/patches/synth-dexed-voices.diff) | Synth_Dexed | a better choice of voice for a new note; a fixed steal | a new note cut off a release still sounding while a silent voice was free; the steal's clock wrapped every 72 minutes |
| [`synth-dexed-notes.diff`](../src/cores/dexed/patches/synth-dexed-notes.diff) | Synth_Dexed | a gain and a pitch offset per note | per-note expression (MPE, poly aftertouch, drift) |
| [`synth-dexed-curves.diff`](../src/cores/dexed/patches/synth-dexed-curves.diff) | Synth_Dexed | a response table per controller | response curves for the mod wheel, foot, breath and aftertouch |
| [`synth-dexed-waves.diff`](../src/cores/dexed/patches/synth-dexed-waves.diff) | Synth_Dexed | an extension of each operator | operator waves and the TX81Z's operator features |
| [`synth-dexed-phase.diff`](../src/cores/dexed/patches/synth-dexed-phase.diff) | Synth_Dexed | the phase a note's oscillators start at: random, or zero | a unison's sound changed after its voices were first used, and all notes off changed it back |
| [`synth-dexed-compressor.diff`](../src/cores/dexed/patches/synth-dexed-compressor.diff) | Synth_Dexed | the compressor's DC blocker computed for any sample rate | its table had 96 kHz's a2 mistyped (a TG's compressor gave NaN) and nothing for rates it did not list |
| [`synth-dexed-controls.diff`](../src/cores/dexed/patches/synth-dexed-controls.diff) | Synth_Dexed | the pitch bend's steps up to its range; portamento's fingered and full-time modes, and its switch | with a step set, the bend ignored its range (always an octave, in 12 / step pieces, the top one only at the wheel's very end); "fingered" turned portamento off (upstream #916, #917) |
| [`synth-dexed-speed.diff`](../src/cores/dexed/patches/synth-dexed-speed.diff) | Synth_Dexed | the same output, bit for bit, about a third less time a note at 32 notes on a Pi 4 | the amplitude modulation's `expf` called for every operator of every note each block; the sine kernel waited on its own chains (notes/testing.md) |
| [`stdlib-newlib-O2.diff`](../src/patches/stdlib-newlib-O2.diff) | circle-stdlib | newlib built with `-O2 -ffp-contract=off` | circle-stdlib's `configure` gave newlib no `-O`, so libc and libm were built unoptimised (`expf` about 150 cycles); no fused multiply-adds, so libm's results are the same bit for bit |
| [`circle-clock-overflow.diff`](../src/patches/circle-clock-overflow.diff) | Circle | the microsecond clock from the counter without a 64-bit overflow | the clock jumped back to 0 after 95 hours at the Pi 4's 54 MHz |
| [`circle-panic-reboot.diff`](../src/patches/circle-panic-reboot.diff) | Circle | a halt hook (`g_pHaltHook`), the last panic's text (`g_LastPanic`) and `CScheduler::Freeze` (no more task switches) | a halt restarts the Pi (the watchdog), and the boot record and the panic screen say why; the card's driver yields as it waits, so the main loop went on while the halt wrote the record |
| [`circle-write-log.diff`](../src/patches/circle-write-log.diff) | Circle | a hook called with what the logger writes, under its lock (`g_pLogWriteHook`) | the black box ([`support/blackbox.h`](../src/support/blackbox.h)) keeps the end of the log where a reset leaves it. The line handler above has one user already, and does not see the text as written |
| [`circle-string-compare.diff`](../src/patches/circle-string-compare.diff) | Circle | `CString::Compare` of an empty string equal to "" only | it gave "equal" for every string: an FTP login of nothing matched any user |
| [`circle-fatfs-cache.diff`](../src/patches/circle-fatfs-cache.diff) | Circle | a cache of the single sectors FatFs reads one at a time | listing folders of banks and performances read the same sectors again and again |
| [`circle-fatfs-bulk.diff`](../src/patches/circle-fatfs-bulk.diff) | Circle | FatFs's fast seek (`FF_USE_FASTSEEK`), `f_expand` (`FF_USE_EXPAND`) and exFAT (`FF_FS_EXFAT`: USB drives of 64 GB and more) | recordings are written a run of clusters at a time straight to the card ([`support/bulkfile.cpp`](../src/support/bulkfile.cpp)): `f_write` stops each write at a cluster's end, 0.4 MB/s on a card with 512-byte clusters against 12-15 ([`notes/recording.md`](recording.md), step 1) |
| [`circle-fatfs-lock.diff`](../src/patches/circle-fatfs-lock.diff) | Circle | FatFs's file lock (`FF_FS_LOCK`) | FTP and Lua could remove, rename or write a file the other had open |
| [`circle-fatfs-safe.diff`](../src/patches/circle-fatfs-safe.diff) | Circle | `f_replace` (a file put in place of another, a power cut leaving one or the other); `f_unlink` and `f_replace` leave clusters that another name in the folder has; a card that refuses a write can still be read; a torn exFAT entry is passed over; a chain freed in pieces; `f_close` closes after an error too; `f_write_sectors`; a volume not unmounted while a task is in it; a transfer buffer a volume | a power cut inside `f_rename` left two names on one file's clusters, and the clean-up freed the live file's (below) |
| [`circle-tcp-fin.diff`](../src/patches/circle-tcp-fin.diff) | Circle | a connection the peer closed (FIN) told apart from one reset | a transfer the peer ended was taken as failed, and one reset as done |
| [`circle-tcp-window.diff`](../src/patches/circle-tcp-window.diff) | Circle | the receive window: 60000 bytes less what is queued, and a window update when it opens | the window was always full: a slow reader (an upload to the card) let the queue grow without limit (NET-3) |
| [`circle-tcpip-robust.diff`](../src/patches/circle-tcpip-robust.diff) | Circle | the TCP/IP stack's faults: what a packet, a peer or the link can do is refused, not asserted; connections that end; `CSocket::AcceptWithTimeout` (below) | a client that connected and went, or one odd packet, halted the Pi; five halts in a few minutes end in a safe boot without a network |
| [`circle-tcpip-subnet.diff`](../src/patches/circle-tcpip-subnet.diff) | Circle | `CNetConfig::SetLocalOnly`: packets to and from addresses beyond our subnet are dropped (below) | `network.local_only`: the Pi is kept off the Internet |
| [`circle-wlan-robust.diff`](../src/patches/circle-wlan-robust.diff) | Circle | the Wi-Fi driver: a limit on each wait for the chip, errors that no one caught, an error stack for each task (below) | a chip that did not answer held up the main loop, or halted the Pi while it played |
| [`circle-wlan-scan.diff`](../src/patches/circle-wlan-scan.diff) | Circle | `escan SECONDS all NAME...`: a scan of every channel the country allows, 5 GHz too, that asks for hidden networks by name | with [`hostap-wpa-scan.diff`](../src/patches/hostap-wpa-scan.diff) (below): the only scan was of 2.4 GHz, for any name |
| [`circle-wlan-default.diff`](../src/patches/circle-wlan-default.diff) | Circle | a network named "default" is joined | the driver took that name for none, and said that it had joined |
| [`circle-readonly.diff`](../src/patches/circle-readonly.diff) | Circle | `CEMMCDevice::SetReadOnly` (every write to the card fails; `GetWrites` counts the blocks written) and `disk_protect` (FatFs's `STA_PROTECT` for a volume) | `boot.mode` ([`support/bootmode.h`](../src/support/bootmode.h)): FatFs refuses before it changes anything, and the driver refuses whoever goes round it (the boot record's and a recording's own sector writes) |
| [`circle-system-card-swap.diff`](../src/patches/circle-system-card-swap.diff) | Circle | after an error, the SD card is compared with what is in the cache, and mounted again if it is not the same | the card taken out while MiniDexed runs, files copied onto it, and put back: the next save damaged them (below) |
| [`circle-system-card-wait.diff`](../src/patches/circle-system-card-wait.diff) | Circle | `CEMMCDevice::IsBusy`: a task is in a read or a write of the SD card | a card pauses for up to 2.5 s in a write: what the main loop does with it, a performance load's steps and the boot guard's writes, keeps off it then, or the notes would wait too |
| [`circle-sector-ahead.diff`](../src/patches/circle-sector-ahead.diff) | Circle | a card read in order (a folder, a file) reads eight sectors at once into the cache | boot time: eight take three times as long as one. It must sort after [`circle-readonly.diff`](../src/patches/circle-readonly.diff): before it, that patch's write check still applied, with its lines moved, but inside `disk_read`, and no card mounted |
| [`circle-usb-wanted.diff`](../src/patches/circle-usb-wanted.diff) | Circle | `CUSBDevice::SetWanted`: the application asked of each USB device found, by its vendor and product, before it is configured. `CUSBDeviceFactory::SetWanted`: asked of each device's and interface's name before a driver is made | `boot.mode` without `usb_new` (iron) ignores a device that is new since the boot (`CKernel::USBWanted`): its descriptors are not even read. Without `usb_other` (the lockdowns) only hubs and MIDI get a driver (`CKernel::USBOnlyMIDI`) |
| [`circle-usb-storage.diff`](../src/patches/circle-usb-storage.diff) | Circle | a USB drive's start-up: no medium (an empty card reader) gives up at once, else it waits at most 2 s for the unit to be ready (was 10 s) | it runs in the main loop: an empty card reader held it 10 s at each plug-in (two: a watchdog reset), why USB storage was left out until recording needed it (storage.lua) |
| [`circle-usb-robust.diff`](../src/patches/circle-usb-robust.diff) | Circle | USB descriptors checked before use (sizes, counts, strings) | a device with a bad descriptor halted the Pi or overran the stack |
| [`circle-usb-robust2.diff`](../src/patches/circle-usb-robust2.diff) | Circle | a HID device's and a hub's request made again after a transfer error; what the device held let go of meanwhile (a keyboard's keys, a pad's buttons: its sticks stay) | one error left a keyboard or a hub dead until replugged (DEV-D4, D5) |
| [`circle-usb-robust3.diff`](../src/patches/circle-usb-robust3.diff) | Circle | a USB MIDI IN endpoint that halts is reset and started again (on xHCI, [`circle-usb-xerrors.diff`](../src/patches/circle-usb-xerrors.diff) does it for every device) | one stall left a Pi 4's USB MIDI input dead (DEV-D6) |
| [`circle-usb-robust4.diff`](../src/patches/circle-usb-robust4.diff) | Circle | configuration descriptors up to 4096 bytes; HDMI sound refused, not asserted, at 4K60 (on a Pi 1 to 3 over 162 MHz) | a synth with USB audio and MIDI was refused (DEV-D8); a 4K60 display halted the boot with HDMI sound (DEV-D12) |
| [`circle-usb-xerrors.diff`](../src/patches/circle-usb-xerrors.diff) | Circle | what follows a USB error, a device that hangs or one pulled out. Both controllers: a transfer waits 3 s at most and is then taken back from the controller; a device that went out and in again is set up anew; a hub outlives one port's over-current, and a port the device refused on it; storage in pieces of 64 KB (32 on DWC), two tries, given up after 5 s of failures, and not deleted under a task in it (`SetGone`). xHCI: the errors named, a halted endpoint (EP0 at once, the others from `UpdatePlugAndPlay`) reset, a command that hangs aborted, pending requests freed. DWC: no more transactions than channels. The asserts hardware can reach are errors | the first STALL left a device dead on a Pi 4, a hung one stopped the main loop, a recording could not be saved to a drive, a keyboard whose plug was knocked was dead (the bug hunt of 24 December 2026, DEVICES-2 to 14, 17, 18) |
| [`circle-usb-xhalts.diff`](../src/patches/circle-usb-xhalts.diff) | Circle | what still halted. A key down as a PC keyboard goes; two tasks on one endpoint 0 (the second waits; `CXHCIEndpoint::Recover` gives way, else the wait looks like a device that does not answer); a third transfer on an endpoint that takes none (refused); endpoint 0 among a function's, a configuration of no length, a pad's fields over 32 bits or of none; the 17th request that waits, and intervals over 0.5 s, on a Pi 1 to 3; a request refused is freed; no retry timer for a device that is going; the event of a command ring that stopped is no command's | each was a halt, or memory lost to one, that a device can bring about ([`tests/host/xhci`](../tests/host/xhci/) `plug-test.cpp`) |
| [`circle-usb-xnet.diff`](../src/patches/circle-usb-xnet.diff) | Circle | a network device can go: `~CNetDevice` takes it off the list, the net layer looks for it each round and holds it only so long (`CNetDeviceUse`), and a USB adapter is not deleted under a task in it | an adapter pulled out while the network ran halted the Pi; now it may go in again. On a Pi 1 to 3 its own socket is on USB as well |
| [`circle-usb-xsetup.diff`](../src/patches/circle-usb-xsetup.diff) | Circle | a device's set-up. One that fails by a transfer is tried again, three times in all (not one that refuses, or takes 2 s); a device that does not give its name within a second is not asked for more; a hub plugged in later is waited for as long as it says; what a control request did not bring is 0; no buffer across 64 KB (xHCI); a pad's longer reports are no error | one bad transfer of some 20 left a device out until it was plugged in again; two devices that hang took the start of USB past the hardware watchdog, at every boot |
| [`circle-usb-xgadget.diff`](../src/patches/circle-usb-xgadget.diff) | Circle | the Pi as a USB MIDI device (`usb.gadget`): a bus reset, another configuration and a message before the main loop's next pass are taken; what the computer does not read in 0.2 s is dropped, with one line in the log | each of the first three halted the Pi; a program that opened the port later got 2049 old messages at once ([`tests/host/gadget`](../tests/host/gadget/)) |
| [`circle-display-failed.diff`](../src/patches/circle-display-failed.diff) | Circle | `CCharDevice::HasFailed`: a display on I2C did not take something it was sent | an OLED whose power went came back switched off, an HD44780 half a byte out, and neither was started again; Lua now does (`md_lcd_failed`, [`lua/display.lua`](../src/lua/display.lua)) |
| [`circle-i2c-timeout3.diff`](../src/patches/circle-i2c-timeout3.diff) | Circle | the same limits in the Pi 5's I2C driver (`i2cmaster-rp1.cpp`) | a stuck bus held the main loop half a second a transfer |
| [`circle-hd44780-fast.diff`](../src/patches/circle-hd44780-fast.diff) | Circle | an HD44780's characters about 4 times quicker: no address before a character the display's counter already points at; a byte over I2C as one 4-byte transfer and one 50 µs wait | about 0.8 ms a character on I2C, all of it a busy wait in the main loop (the MIDI waits) |
| [`circle-ssd1306-changes.diff`](../src/patches/circle-ssd1306-changes.diff) | Circle | an SSD1306 sent only what a write changed: each run of changed pages as one window of its changed columns, against a copy of what the display shows | every write sent the whole frame, changed or not: 512 or 1024 bytes, 12-23 ms of busy wait in the main loop; an SSD1305's 132x64 frame overran its buffer |
| [`circle-ssd1306-sh1106.diff`](../src/patches/circle-ssd1306-sh1106.diff) | Circle | the SSD1306 driver drives an SH1106 as well (after [`circle-ssd1306-changes.diff`](../src/patches/circle-ssd1306-changes.diff)) | many 1.3 inch displays have one; an SSD1306's windows mean nothing to it |
| [`circle-task-canary.diff`](../src/patches/circle-task-canary.diff) | Circle | a canary in the last bytes of each task's stack, checked at each task switch | a task that ran its stack out wrote over what is below it and failed somewhere else later; now a panic names it |
| [`hostap-wpa-ssid.diff`](../src/patches/hostap-wpa-ssid.diff) | hostap | the SSID of the network connected to | the status shows the Wi-Fi network |
| [`hostap-wpa-status.diff`](../src/patches/hostap-wpa-status.diff) | hostap | what the supplicant is doing, how often a network refused it, its country, and the networks heard (name, level, security) | pinsafe says why Wi-Fi does not come up; the supplicant's own messages are for someone who knows it |
| [`hostap-wpa-pmf.diff`](../src/patches/hostap-wpa-pmf.diff) | hostap | a key for protected management frames is refused, not asserted; `ieee80211w=1` is as off (below) | that line in `wpa_supplicant.conf`, and a router that has them, halted the Pi at each join |
| [`hostap-wpa-results.diff`](../src/patches/hostap-wpa-results.diff) | hostap | 512 networks a scan, each once (it was 128 results, and one network makes several) | with very many networks around, what came after the 128th was not seen, at any scan |
| [`hostap-wpa-scan.diff`](../src/patches/hostap-wpa-scan.diff) | hostap | every other scan is of every channel, with the names of the hidden networks (`scan_ssid=1`) (below) | networks on 5 GHz alone, and hidden ones, were never found, though our documents said so |
| [`hostap-wpa-tries.diff`](../src/patches/hostap-wpa-tries.diff) | hostap | the supplicant is started up to 5 times, a second apart | it sets the country as it starts: if the chip did not answer that one command, there was no Wi-Fi until a reboot |
| [`circle-tcpip-why.diff`](../src/patches/circle-tcpip-why.diff) | Circle | the DHCP client counts what it sent, the offers and the refusals, and gives the server's address | the same: a router that gives no address looked like one out of reach |
| [`circle-tcpip-withstand.diff`](../src/patches/circle-tcpip-withstand.diff) | Circle | a SYN that comes twice, a datagram no one listened for, a reader that stopped, and a move to another network while the lease is renewed (below) | a connection reset, a MIDI message not sent, 64 KB kept for good, no address for hours |
| [`synth-dexed-fixes.diff`](../src/cores/dexed/patches/synth-dexed-fixes.diff) | Synth_Dexed | small fixes: mono mode set at the start; mono with more keys down than voices; a key transposed below 0 silent; operator frequencies whose shift was out of range; the LFO's state set at the start | mono at random; a new key that took no voice; a thump or a high note where a low note was asked; a sound that differed from boot to boot |
| [`synth-dexed-keys.diff`](../src/cores/dexed/patches/synth-dexed-keys.diff) | Synth_Dexed | each note keeps the key it went down as | a transpose changed while a key was down left the note hanging |
| [`synth-dexed-perf.diff`](../src/cores/dexed/patches/synth-dexed-perf.diff) | Synth_Dexed | the feedback operator done ahead; the notes summed as integers | speed, with the output the same bit for bit |
| [`synth-dexed-dx7ii.diff`](../src/cores/dexed/patches/synth-dexed-dx7ii.diff) | Synth_Dexed | the DX7II's and TX802's voice features, in the operators' extension: key curves, the pitch EG's range and velocity, random pitch | features of the later DX7s, off (and costing nothing) in a DX7 voice ([`tests/host/dx7ii`](../tests/host/dx7ii/)) |
| [`synth-dexed-gain.diff`](../src/cores/dexed/patches/synth-dexed-gain.diff) | Synth_Dexed | a gain for each operator of a TG, added to every note's level at each block (`setOpGain`) | an operator's level as a modulation target (`op1.gain` to `op6.gain`) |
| [`synth-dexed-filters.diff`](../src/cores/dexed/patches/synth-dexed-filters.diff) | Synth_Dexed | the TG filter's nonlinear modes (`PluginFx::Mode`): an SVF and a single-saturator ladder, each in a loop of its own | more filter sounds; the classic filter as it was ([`tests/host/filters`](../tests/host/filters/)) |
| [`synth-dexed-morph.diff`](../src/cores/dexed/patches/synth-dexed-morph.diff) | Synth_Dexed | a second table for a table wave (`setOpTable2`), the two mixed by its amount, the mix moving in a line across each block | morph waves ([`notes/waves.md`](waves.md#26-morph-waves-p1-the-mix-p2-the-tables-parameter) §2.6) |
| [`synth-dexed-extalg.diff`](../src/cores/dexed/patches/synth-dexed-extalg.diff) | Synth_Dexed | extended algorithms (`FmCore::set_extended`): a program of steps with up to six sums, any order, and feedback loops through several operators | any shape of algorithm; a mark in the algorithm's flags picks it, so the others pay nothing ([`tests/host/extalg`](../tests/host/extalg/)) |
| [`synth-dexed-serial.diff`](../src/cores/dexed/patches/synth-dexed-serial.diff) | Synth_Dexed | the count of changes to the operators' extensions bumped after the change is written (release), and read with acquire | a note that saw the count before the change kept the old settings until the next one |
| [`synth-dexed-quick.diff`](../src/cores/dexed/patches/synth-dexed-quick.diff) | Synth_Dexed | the DX7's algorithms on the msfa engine handed to the quick path ([`fm_fast.h`](../src/cores/dexed/fm_fast.h)); a note's block and its start prepared with less work | the same output, bit for bit, in about a third less time a note, and half the time a key down, on a Pi 4 |
| [`synth-dexed-overdrive.diff`](../src/cores/dexed/patches/synth-dexed-overdrive.diff) | Synth_Dexed | the TG's overdrive (`PluginFxDrive`), on its notes' sum, before the volume and the filter | a warm saturation, 0-60 dB; at 0 one test a chunk, and the output as it was ([`tests/host/overdrive`](../tests/host/overdrive/), `test overdrive`) |
| [`synth-dexed-oversample.diff`](../src/cores/dexed/patches/synth-dexed-oversample.diff) | Synth_Dexed | the notes, the overdrive and the filter at 2 to 32 times the audio rate, and down to it again (`Dexed::getSamplesOver`, `PluginFxDown`); a feedback operator still hears itself a 1x sample late | less aliasing; at 1x one test a chunk, and the same samples: [`oversampling.md`](oversampling.md) |
| [`synth-dexed-guards.diff`](../src/cores/dexed/patches/synth-dexed-guards.diff) | Synth_Dexed | the classic filter's cutoff held below Nyquist; `Dexed::clearSound` (the filters, drive and compressor from silence); a voice's edit during a refresh not missed; a key curve above note 127; a voice byte's address held below 156 (it could be 156, one past the voice: found by [`tools/lint.sh`](../tools/lint.sh)); the compressor on a block over 2048 samples | below a 38 kHz sample rate the filter blew up, and its NaN silenced every TG for good. The same samples otherwise ([`tests/host/tgsafe`](../tests/host/tgsafe/)) |
| [`synth-dexed-pedals.diff`](../src/cores/dexed/patches/synth-dexed-pedals.diff) | Synth_Dexed | a panic and all notes off end every voice, also a key held under a mono note; a pedal let go leaves a note its key or another pedal holds; a voice load keeps the pedals | after a panic in mono the next note let go fell back to the old key and hung; sostenuto up cut notes under the fingers; a program change with the pedal down lost it ([`tests/host/tgqueue`](../tests/host/tgqueue/)) |
| [`synth-dexed-sequence.diff`](../src/cores/dexed/patches/synth-dexed-sequence.diff) | Synth_Dexed | an operator's tables as a list of up to 8 (`setOpTables`, in place of `setOpTable2`), a longer morph's loop, which goes from pair to pair; the sines `build_table` sums worked out once | long morphs ([`notes/waves.md`](waves.md#27-long-morphs-up-to-8-tables-p1-the-place-among-them-p2-the-tables-parameter) §2.7); a morph of two plays as before |
| [`synth-dexed-layers.diff`](../src/cores/dexed/patches/synth-dexed-layers.diff) | Synth_Dexed | a gain that a key goes down with (`keydown`'s third argument), which `setNoteGain` multiplies; in mono the gain goes from the key let go to the one that takes over in a line | soft layers ([`synth.md`](synth.md)); set after the key, the gain was heard to change, and mono jumped from one key's to the next |
| [`synth-dexed-held.diff`](../src/cores/dexed/patches/synth-dexed-held.diff) | Synth_Dexed | a held note goes through an edit of its voice, a glide through a change of key, what ends every note at once does it without a click; the volume is there in 5 ms, and a panic starts the compressor afresh | [below](#synth-dexed-helddiff-held-notes-edits-and-ends) ([`tests/host/voiceedit`](../tests/host/voiceedit/), [`controls`](../tests/host/controls/), [`tgqueue`](../tests/host/tgqueue/)) |
| [`resid-tables.diff`](../src/cores/sid/patches/resid-tables.diff) | reSID | the cutoff tables shared by all chips | 16 KB a chip, and the core `sid` has 512 |
| [`resid-render.diff`](../src/cores/sid/patches/resid-render.diff) | reSID | float output at any rate: each wave's mean over the cycles between samples, a filter with no limit on its cutoff, filters started at rest | `SAMPLE_FAST` aliased at -20 dB and held the cutoff at 4 kHz; clocking every cycle costs eight times as much |
| [`resid-notes.diff`](../src/cores/sid/patches/resid-notes.diff) | reSID | attacks that start at once, the envelopes read, notes above 4 kHz | the chip's attack may be 33 ms late |
| [`tsf-check.diff`](../src/cores/sampler/patches/tsf-check.diff) | TinySoundFont | **a fix:** a file's tables checked before they are used, regions held inside the samples, compressed samples refused where they cannot be decoded | with a few bytes changed a file made it read and write outside its memory |
| [`tsf-level.diff`](../src/cores/sampler/patches/tsf-level.diff) | TinySoundFont | **a fix:** the attenuation of a region in decibels, and 0.4 of it as FluidSynth has it | it was a tenth of what the format says: quiet layers were as loud as the rest |
| [`tsf-samples.diff`](../src/cores/sampler/patches/tsf-samples.diff) | TinySoundFont | the samples as they are, 16 bits (`TSF_SHORT_SAMPLES`), in memory that the caller gives and fills | half the memory; a file read in steps while the notes go on |
| [`tsf-voices.diff`](../src/cores/sampler/patches/tsf-voices.diff) | TinySoundFont | a voice started for one region (`tsf_voice_start`), and moved as it plays: pitch, cutoff, resonance, gain (`tsf_voice_move`) | the notes, pedals, tunings and curves are ours |
| [`tsf-render.diff`](../src/cores/sampler/patches/tsf-render.diff) | TinySoundFont | gains that go in a line over a block; a cubic through four samples, round the loop too, in place of a line through two | steps every 64 samples were heard in quick envelopes; what is not the sample's is 24 dB lower |
| [`tsf-filter.diff`](../src/cores/sampler/patches/tsf-filter.diff) | TinySoundFont | **a fix:** a voice's filter is a state variable filter, with the same answer | an LFO on the cutoff made the biquad louder than the note, by up to 600,000 times full scale |

## How they are applied

- **Circle:** every `src/patches/circle-*.diff` is applied to `circle-stdlib/libs/circle`,
  every `hostap-*.diff` to its hostap and every `stdlib-*.diff` to `circle-stdlib` itself
  (its `configure`), before circle-stdlib is built. One script ([`tools/circle-build.sh`](../tools/circle-build.sh))
  does it for [`tools/build.sh`](../tools/build.sh) and [`qemu/build.sh`](../qemu/build.sh) alike: a stamp records the set applied, and when a diff is added or
  changed, the tracked files are reset, all of them are applied again and Circle is
  rebuilt. **Local edits to Circle are lost then.**
- **Synth_Dexed:** [`src/cores/dexed/core.mk`](../src/cores/dexed/core.mk) runs [`src/cores/dexed/apply-patches.sh`](../src/cores/dexed/apply-patches.sh) when make
  starts, before anything that includes `dexed.h` is compiled. `SYNTH_DEXED_PATCHES`,
  there, is the list, in the order they are applied.
  - The diffs stack: each is against the tree with the ones before it applied, so they
    are applied as a set.
  - A stamp in the submodule's git directory records the set applied. When any diff
    changes, the submodule's tracked files are reset and all of them are applied again.
  - **Local edits to Synth_Dexed are lost then.** Make a change in the submodule, then
    regenerate the diff it belongs to (`git diff` in the submodule, less the diffs
    before it).
  - The patch editor's WebAssembly build ([`patch_editor/wasm/build.sh`](../patch_editor/wasm/build.sh)) applies the
    same diffs the same way, so the browser plays the same engine.
- **reSID:** [`src/cores/sid/core.mk`](../src/cores/sid/core.mk), in the same way ([`src/cores/apply-patches.sh`](../src/cores/apply-patches.sh), which
  Synth_Dexed's script uses too), only when the core `sid` is built. Its patches stack too.
- **TinySoundFont:** [`src/cores/sampler/core.mk`](../src/cores/sampler/core.mk), the same way, only for the core `sampler`. Its one
  file has CR LF line ends; the diffs have LF, as all our files, and are applied without regard to that (`-w`).
- **LuaJIT:** [`src/LuaJIT.mk`](../src/LuaJIT.mk) applies the diff before building the static library, and
  rebuilds when the diff changes.

## LuaJIT

### `luajit-baremetal.diff`: executable memory from the kernel, and two ways to stop

**What:** a new build option, `LUAJIT_MCODE_EXTERNAL`. With it, the JIT's machine code
and the FFI's callback trampolines come from `lj_mcode_ext_alloc` and
`lj_mcode_ext_free`, which the embedding program supplies. Memory protection is never
changed, which is why the option requires `LUAJIT_SECURITY_MCODE=0`.

**Why:** LuaJIT asks the OS for memory it can write code into and then run (`mmap` and
`mprotect`). Bare metal has no OS. Without this, there would be no JIT, and no FFI
callbacks, which Lua needs to receive calls from C. MiniDexed's [`execmem.cpp`](../src/lua_support/execmem.cpp) supplies a
2 MB pool, and clears the never-execute bit (PXN) on its pages in the AArch64 page
tables.

Two more changes, both set by the host ([`luaengine.cpp`](../src/lua_support/luaengine.cpp)) and off otherwise:

- `lj_cstack_floor`: a call from C into Lua (`string.gsub`'s function, `table.sort`'s
  comparator, `__tostring`) made below this address raises "stack overflow". Lua's own
  stack allows thousands of these nested; the C stack, with no guard page, tens. So does
  making a coroutine there: `coroutine.resume` and `wrap` go from the VM straight into the
  next one, each with a Lua stack of its own, and endless recursion through them makes a
  new one at each level (a few hundred bytes of C stack each). The VM's own resume is not
  checked: only thousands of coroutines made beforehand, each resuming the next, could
  still go too deep.
- `lj_stop_c`: the pattern matcher checks it at each step and raises the watchdog's
  error. A match that backtracks for ever runs in C, where the watchdog's hook never runs.

And `LJ_MAX_STRTAB` is 2^22, not 2^26: with two million texts held by scripts the table would have doubled to
32 MB, over the heap's largest block, and from then on no text could be made at all, by anyone.

**Limits:**

- 32-bit builds (Pi 1 and 2) run the interpreter only (`LUAJIT_DISABLE_JIT`).
  [`execmem.cpp`](../src/lua_support/execmem.cpp) handles AArch64 page tables only, and `__clear_cache()` does nothing on
  bare-metal `arm-none-eabi`.
- The pool is readable, writable and executable at once. There is no W^X protection.

[`src/LuaJIT.mk`](../src/LuaJIT.mk) lists the other bare-metal settings: `USE_SYSMALLOC`, `NO_UNWIND` and
`SECURITY_PRNG=0`. Those are build options, not changes to the code.

**Checked by:** the boot self test, which makes an FFI call and a callback and runs a JIT
trace; `test jit`; `test recursion` (the floor); [`tests/run-watchdog.sh`](../tests/run-watchdog.sh).

## Circle

Build options also change how Circle behaves, without a diff ([`tools/circle-build.sh`](../tools/circle-build.sh), for every
build):

- **`NO_CALIBRATE_DELAY`:** Circle's delay-loop calibration took 0.27 s at every boot. It
  only logs a "SpeedFactor", and its loop is used only by `nsDelay`, which nothing here
  calls.
- **`NO_BUSY_WAIT`:** the SD card and USB drivers yield while a transfer completes,
  instead of spinning. An FTP upload or a card save used to stall the main loop. During
  a 5 MB upload on a Pi 4, with notes playing:

  | Measure | Before | After |
  |---|---|---|
  | Longest gap in the main loop | 1.56 s | 286 µs |
  | Gaps over 5 ms | 162 | none |
  | Latest note | 6 ms late | 163 µs late |

  FatFs's lock becomes a scheduler mutex. All of MiniDexed's file and USB work runs in
  tasks on core 0 for this reason.
- **`EXCLUDE_USB_...`** (audio, touch screens, mice, printers, Bluetooth, serial adapters): nothing here
  uses them, and each driver's parser has asserts that a device's descriptors or reports reach (a
  monitor with a touch panel, its USB lead plugged in). Without a driver a device is passed over.
- **`NO_REPEAT_ENABLE`:** Circle's own repeat of a PC keyboard's keys, on a timer that outlived the
  keyboard. Lua repeats keys itself.

### `circle-emmc-poll.diff`: the SD card polled every 1 ms

**What:** while the card is still busy starting (ACMD41), Circle's SD driver waits
1 ms between polls instead of 500 ms. The 5 ms before the switch to 1.8 V are waited only if
there is one (never, as Circle is built).

**Why:** boot time. Together with `NO_CALIBRATE_DELAY`, the kernel's own start-up before
Lua went from 0.81 s to 0.05 s on a Pi 4. The start-up performance became ready at
1.23 s on the Pi's clock instead of 1.96 s (it starts seconds after the reset:
[`performance.md`](performance.md#the-boot), The boot).

**Checked by:** boot marks (`SD:/bootmarks.txt`) on the Pi 4.

### `circle-fatfs-safe.diff`: files over power cuts, errors and other tasks

**What**, in FatFs (`ff.c`) and its glue (`ffsystem.cpp`, `diskio.cpp`):

- **`f_replace (tmp, path)`:** `tmp`, written and closed, in place of `path` (or of none). The
  order of the writes is the point: `tmp`'s name goes first, then `path`'s entry gets
  its clusters and size (one sector), then the old file's clusters are freed. A power cut
  at any write leaves `path` the old file or the new, never two names on one chain; at worst
  some clusters that no name has. Every save (`datafile.replace`, `lfs.replace`) and FTP's
  uploads use it. On exFAT (USB drives) an entry crossing two sectors can still be cut in two.
- **`f_unlink`** looks for another name in the folder with the same first cluster, and then
  removes only the name: what a cut `f_rename` leaves (FTP's RNTO, a rename by a script, an
  older kernel). `f_replace` too, before it frees the old file's. Not `f_open`, which few use to
  write over a file, nor a name in another folder.
- **A write that fails** (`sync_window`): FatFs kept the sector to write it later, and could read
  no other until it had. So a card that takes no more writes, as worn-out ones do, could not be read
  either after the first save. The sector is forgotten now, and the volume mounted again at
  the next call; what was open then fails, as some of its clusters may have been in that sector.
- **An exFAT entry cut in two** (a power cut, a write error) ended the folder there: the files
  after it could not be read, nor a new one saved. It is passed over: only its own file is lost.
- **A removed file's chain is freed in pieces** of 4096 clusters, the volume's lock let go
  between: 200 MB of 512-byte clusters is about 10000 sectors, seconds, in which the main loop
  could open no file.
- **`f_close`** closes the file though its last write failed: it stayed locked (`FF_FS_LOCK`)
  until the reboot, and could not be saved again.
- **`f_write_sectors`:** a recording's writes straight to the device, under the volume's lock
  (FTP's transfers were in the driver at the same time), and refused once the volume is
  mounted anew.
- **`f_mount`** gives `FR_LOCKED` while a task is in the volume, or waits for it: it deleted the
  mutex that task held (a halt).
- One buffer for unaligned transfers for each volume, not one for all.

**Checked by:** [`tests/host/fatfs`](../tests/host/fatfs/) (a cut after every sector written, in 32 folder layouts, on
FAT16, FAT32 and exFAT; an error at each write, and at all of them; the locks), `test hunt5-files`.

### `circle-system-card-swap.diff`: the card taken out, written to on a PC, and put back

**What:** after an access to the SD card failed, `disk_status` compares the sectors in the cache with
the card, once (up to 1024, a quarter of a second). If one differs, FatFs mounts the volume again.

**Why:** MiniDexed runs from RAM, so pulling the card to copy files onto it seems to work. The card's
driver takes it back at the second access, and FatFs went on with the folders and the FAT as they were
before the PC: the next save wrote them over the new ones. Of 100 made-up swaps 93 lost files.
The first access after the card is back fails (a save says so: save again). An error that was no
swap changes nothing.

**Checked by:** [`tests/host/fatfs`](../tests/host/fatfs/) (`card-test.cpp`; the PC is another process). Not yet with a real card.

### `circle-tcp-ack.diff`: a 1-byte ACK counted

**What:** in the Established state, Circle took any ACK of exactly one byte to be the
ACK of its SYN, and did not count it as data. Now it does so only for an ACK that really
covers the SYN (`m_nSND_UNA == m_nISS`).

**Why:** a download whose last segment was 1 byte never finished: over FTP, files of 1
or 1461 bytes. This is a plain bug in Circle, and a candidate to report upstream.

**Checked by:** FTP round trips of 0 to 1,000,003 bytes on a Pi 4, including 1459–1462,
2920 and 2921, all identical.

### `circle-tcpip-robust.diff`: the TCP/IP stack against damaged packets and vanished peers

Bug hunt of 24 December 2026 (ME-1, ME-5, net, CONC, PATCHES, LONGRUN-6). Circle's stack
asserts on much that comes from outside, and an assert is a halt.

- **Packets:** an IP datagram with nothing in it (`nmap -sO`), a TCP option of length 0
  (an endless loop), a TCP header past the packet's end, a frame of an odd size from the
  Ethernet drivers: dropped. At most 200 frames a round, so a flood leaves the other
  tasks their turn.
- **A connection that is over** takes no more packets (one that only listened has no
  foreign address: comparing it asserted). It is deleted a round later, once the tasks
  that wait for it have run: they read freed memory.
- **Handles** hold a count besides the place in the list. One kept after its connection had
  gone was the next one's: FTP and telnet closed each other's connections and listeners.
- **`CSocket::Accept`** looks at its listeners every 2 ms and takes a connection once its
  handshake is done; `AcceptWithTimeout` gives up after a time. The SYN|ACK is sent again
  (3 times), then the connection is freed: a client that vanished there kept 67 KB for ever.
- **Sending:** a FIN sent again has its own number (the peer never saw the end); the count
  of retransmissions is of losses in a row; the time-out is no longer backed off once
  something got through; a shut window is asked again, so its owner's death or a lost
  update does not hold the connection for ever.
- **`CSocket::Connect`** gives up after 10 s. `TStatus::bPeerClosed`: the peer has gone.
- **ARP:** a time-out's handle is forgotten once it has run (a late answer cancelled
  whichever timer had its memory, such as the Lua watchdog's: CONC-1); a host's new MAC
  address is taken; more than 20 absent hosts do not assert.
- **DHCP:** asked again when the link comes back (it may be another network), the old
  address kept until there is an answer; a server that names no router or DNS server is
  taken. Listeners go on with the new address.
- **UDP:** 500 datagrams at most wait for a reader; an ICMP error costs a socket with many
  peers nothing.
- **Syslog** does not take the panic handler: ours halts the other cores and shows why.

**Checked by:** [`tests/host/tcpip`](../tests/host/tcpip/) (each of these fails without the patch).

### `circle-tcpip-subnet.diff`: only our own network

What `network.local_only` turns on (26 December 2026). `CNetConfig::IsReachable` decides, and `CNetworkLayer`
asks it in two places, which every packet of every service passes:

- **Sending:** to an address that is not on our subnet, a broadcast or a multicast group, `Send` fails, and
  nothing is asked of the router. It is silent: `SendFailed` logs each packet, and with a syslog
  server out there each line logged would be one more to send.
- **Receiving:** what came to our own address, or to the subnet's broadcast address, from beyond the
  subnet is dropped: no answer, no reset, no ping. What came to 255.255.255.255 or a multicast group is
  taken from anyone, since routers do not pass it on as they do the rest. DHCP needs that (a server
  behind a relay; another network's, when the cable has moved), and so do switches that ask for groups
  from 0.0.0.0. A lease from a server beyond the subnet is renewed by broadcast, at 7/8 of its time.

**Not done:** a ban on making connections. FTP's active mode is the only thing that makes one, to its own client,
and what is on the local network is trusted.

**Looked at for it:** nothing in MiniDexed uses the Internet. Circle's DNS, NTP, HTTP, MQTT and TFTP code
is never called (`network.dns_server` is read, and used by nothing), and Circle has no IPv6.

**Checked by:** [`tests/host/tcpip`](../tests/host/tcpip/) (`local-only`, `dhcp`, `dhcp-relay`).
On the Pi 4, over Wi-Fi: a datagram to 1.1.1.1 left before and fails now; FTP, telnet, OSC, RTP-MIDI, mDNS and
ping from the local network work, and `netstorm.py` ran for 40 s.

### `circle-tcpip-withstand.diff`: what the first round left

Bug hunt of 26 December 2026.

- **A packet goes to the connections first, then to those that listen.** A SYN repeated by the network went to a
  listener with a lower place in the list than the connection it had made; the listener then answered for the client,
  with a reset.
- **`CUDPConnection::Send` and `SendTo`** send, whatever became of the datagram before: "port unreachable" was given back
  by the next send, which then sent nothing (a note off, say). `Receive` still tells it.
- **A connection closed by its owner** does not wait without end for a shut window: a telnet client that was stopped (Ctrl-Z)
  kept one for good.
- **DHCP** sees the link come back also while it renews: it slept for half of the time left, hours, and a Pi taken to
  another network had no address there.

**Checked by:** [`tests/host/tcpip`](../tests/host/tcpip/) (`repeated-syn`, `unreachable`, `unreading`, `dhcp-moved`: each fails
without the patch), and 12 rounds of its random clients.

### `circle-wlan-robust.diff`: the Wi-Fi driver's waits and errors

- A command waits 2.5 s for the chip's answer (and 3 s and 1 s for the driver's locks), then
  fails; a join, 20 s. The main loop sends commands too (the mDNS group).
  The locks give way once before they are taken, as Circle's do: the net task then sends
  what waits. The last message of the WPA key handshake must go before the command that
  sets the keys, or Wi-Fi never connects (seen on the Pi 4, 24 December 2026).
- The reader task catches its errors (three SDIO errors in a row halted the Pi) and tries
  again, after 1 s, then less and less often; after 5 the link is said to be down. The
  packet lock is let go of on every path.
- Each task has its own error stack: the net task and the main loop shared one, and an
  error in one jumped into the other.
- A driver whose start failed (no firmware file) is shut down without a command, which
  nothing would answer. Command numbers past 32767 are compared as they are sent.
- 500 frames at most wait for a chip that takes none (the oldest go: the newest may be the
  key handshake's); scan results and frames bigger than
  a buffer are dropped.

**Checked by:** the Pi 4 connecting (WPA2); the errors by reading only: there is no Wi-Fi in
QEMU or on the host.

### `hostap-wpa-pmf.diff`: a router with protected management frames

The supplicant hands the driver the key for them (BIP) once a network asks for them, which `ieee80211w=1` in
`wpa_supplicant.conf` lets it do: a line that WPA3 guides give. The driver asserted, 0.2 s after each join. It has no use for such a
key, so it refuses it, and the network's own "optional" is taken as the supplicant takes the default `pmf=1` with such a driver: off.
With `ieee80211w=2` ("always") the network is not joined, and pinsafe says why.

**Checked by:** [`tests/host/wpa`](../tests/host/wpa/): the supplicant and the driver, as the kernel has them, against a made-up chip and access point.

### `circle-wlan-scan.diff` and `hostap-wpa-scan.diff`: 5 GHz and hidden networks

The driver had one scan: the 14 channels of 2.4 GHz, for any name. The supplicant joins only what a scan has, so a network on 5 GHz
alone, or one that hides its name, was never found.

- **Two kinds of scan take turns** until a network is joined. The first is the one there always was, byte for byte (3 s), so a
  network that was joined is joined as soon as before. The second (6 s) gives the chip an empty list of channels, which is every one
  that the country allows (as Linux's brcmfmac asks), and names the hidden networks beside "any name".
- **A chip that refuses the second, or finds nothing with it,** still has the first, every other time.
- After a loss of the connection, the kind that found the network goes first.
- The supplicant asks for one hidden name at a time, and "any" in between: the last two names are sent each time.

**Checked by:** [`tests/host/wpa`](../tests/host/wpa/) (`5ghz`, `hidden`, `hidden-fourth`, `no-scan-all`, `again`; `request`: the bytes for the chip).
What a real chip makes of them has not been seen yet. To take it out: both diffs, together.

### `circle-i2c-timeout.diff`: I2C waits with a limit

**What:** Circle's I2C master (Pi 1–4) waited for the controller's DONE flag with no
limit. Every wait now has one: 20 ms, plus 20 bit times a byte at the clock set. A
transfer that runs out of time is aborted and returns `I2C_MASTER_TIMEOUT`. For the next
second, every transfer fails at once, so a stuck bus costs about 20 ms a second. Reads
no longer write past the count asked for.

**Why:** a device holding SCL low, or a short, stopped the main loop (menus, MIDI and
Lua) until the hardware watchdog reset the Pi.

- The Lua watchdog cannot stop C code, so it could not help.
- A script that touched the bus at boot turned this into a reset loop.
- I2C displays had always been exposed to it; scripts with I2C access made it easy to
  reach.

The sound, on cores 1–3, never waited.

**Checked by:**

- On a Pi 4, with SCL held low from Lua: the first read timed out after 20 ms, and the
  next in 21 µs. A task reading the stuck bus every 5 ms left MIDI notes playing, with
  the longest audio chunk at 180 µs.
- QEMU has no I2C controller, so every transfer there times out, as on a stuck bus.
  `test uiapi` checks that a read and a scan end in time.

SPI needs no such limit, because its clock is the Pi's own: a device cannot stall it.
This is a candidate to report upstream, reworded.

### `circle-log-lines.diff`: each log line to a handler

**What:** `CLogger::RegisterLineHandler (pHandler, pParam)` registers one handler, which
`Write` and `WriteNoAlloc` call with each line written (at the log level or above): its
severity, source, message and time (empty from `WriteNoAlloc`), before the line goes to
the log's device. The handler runs in the writer's context: any core, a task or an IRQ.

**Why:** the HDMI console ([`core/screenconsole.cpp`](../src/core/screenconsole.cpp)) shows the log in panes, filtered
and coloured by severity and source ([`notes/hdmi.md`](hdmi.md)). Circle's logger gave only
the formatted text to its target device, which would have meant parsing it back.

**Checked by:** every boot with the screen on: the log in its panes, in QEMU
([`qemu/screenshot.sh`](../qemu/screenshot.sh)) and on a Pi 4. `test screen` checks the panes' filters by source
and severity and the log's colours, on lines given to the console directly
(`md_test_screen_line`), with the logger's held off.

### `circle-dma-source-stride.diff`: a 2D copy's source stride; the source's clean optional

**What:** `CDMAChannel::SetupMemCopy2D` (and DMA4's) gains two arguments, both with
defaults that keep the old behaviour:

- `nSourceStride`: bytes skipped after each block in the source, as `nBlockStride` is
  in the destination (default 0: a continuous source);
- `bCleanSource`: `FALSE` leaves the source's data cache alone, for a caller that has
  written it back itself (default `TRUE`: cleaned and invalidated, as before, now over
  the strided range).

**Why:** the HDMI console scrolls a narrow log pane by one DMA move of its columns
inside the off-screen pixels: both sides skip the rest of each row ([`notes/hdmi.md`](hdmi.md#the-renderer),
The renderer). And it cleans the rows the CPU drew itself (`CleanChanged`), once
before a frame's moves and its copy out: otherwise each copy cleaned the whole 4 MB
screen, and the moves chained from the DMA's IRQ would clean in the IRQ.

**Checked by:** `test screen` (two panes scrolling at once, every cell's pixels checked
off-screen and in the framebuffer after each step), in QEMU and on a Pi 4.

### `circle-sound-underruns.diff`: underruns counted

`CSoundBaseDevice::GetChunkInternal` fills the rest of a chunk with silence when the queue
holds less than a chunk: the audio was late, and the gap is heard. The diff counts those
chunks (`m_nUnderruns`, read with `GetUnderruns ()`). `CMiniDexed::GetUnderruns` counts
from its first chunk written, so the start-up gap before the cores run is left out. Lua
reads it as `md_audio_underruns`, which the layout's Stats panel shows (red above 0).
Devices that override `GetChunk` do not count. Checked in QEMU (the null device pulls its
chunks the same way).

### `circle-sound-unstuck.diff`: silent at a halt, and in step

The sound's DMA goes round two buffers by itself, and an interrupt on core 0 fills the one
that has just been played. Four faults of that:

- **A halt was loud.** The interrupts stop, the DMA does not: the last two chunks went round
  (a 187 Hz buzz at full level) until the restart. `CSoundBaseDevice` now keeps the buffers
  `GetChunk` is given, whatever the device (PWM, I2S, HDMI; both outputs; a Pi 5's too), and
  `SilenceAll ()` fills them with that device's silence (PWM's is half way: no thump; HDMI's
  keeps its status bits) and has every later chunk silent. It takes no lock and waits for
  nothing, so any core may call it in any state. `g_pPanicHook` (`startup.h`) is called first
  by a failed assertion, an exception and a panic's message, before the stack trace and the
  log go out (tens of ms); the halt hook (`CBootGuard`) calls it again for a halt with no panic.
- **So was a hang** of core 0 with its interrupts off, until the hardware watchdog (15 s).
  Core 1 sees the queue stay full and calls `SilenceBuffers ()` (`CMiniDexed::CheckDevice`):
  once, so the sound goes on if core 0 does.
- **Two chunk ends with the interrupts off make one interrupt.** The buffer to fill was found
  by counting, so from then on each fill went to the buffer that had just begun to play: a
  buzz at the chunk rate until a reboot. Now the DMA is asked (`CONBLK_AD`: the control block
  it is on): if it plays the buffer to be filled, the other one is filled instead, and an
  underrun counted. It is read again for 10 us before it is believed, as the DMA loads
  the next block a moment after the interrupt. In `CDMASoundBuffers` (PWM, I2S) and
  `CDMAChannel` (HDMI). A Pi 5's I2S and PWM need nothing: its DMA stops at the end of each
  buffer until the interrupt starts it again.
- **An assertion for a sample rate HDMI has no code for** (64000, say) is "not indicated"
  instead ([`config.lua`](../src/lua/config.lua) does not ask for one).

**Checked by** [`tests/host/dmasound`](../tests/host/dmasound/) (the patched code against a simulated DMA). QEMU has no
sound DMA: the rest is for a Pi ([`notes/open.md`](open.md)).

### `circle-hd44780-fast.diff`: an HD44780 written about 4 times quicker

Circle's driver sent every character as two bytes, its DDRAM address and then the
character, and each byte as two halves. Over I2C each half took two transfers (the enable
line up, then down) and waits of 5 and 100 µs. At 400 kHz that is about 0.8 ms a
character, a busy wait on core 0, where Lua's MIDI handling waits behind it.

- **The address only when needed.** The driver keeps the display's address counter
  (`m_nNextAddress`), moving it on after each character as the display does (one line:
  0x00-0x4F; two: 0x00-0x27 then 0x40-0x67, and back). A character where the counter already
  points goes without its address: a run of characters needs it once. A clear sets the counter
  to 0; a font definition (CGRAM) makes it unknown, as does `Initialize`, and an I2C transfer
  that fails (the rest of a run then keeps its places; a character whose address was lost is
  left out).
- **A byte in one I2C transfer.** The four expander bytes (high half with enable, without,
  low half with, without) go in one `Write`. The PCF8574 changes its pins at each byte, so
  each enable pulse lasts a byte's time (22.5 µs at 400 kHz; the HD44780 needs 0.45 µs).
  One 50 µs wait follows the byte (the HD44780 needs 37 µs for most commands, more on slow
  clones); the next transfer adds about 45 µs before its first enable pulse. A clear keeps
  its 2 ms. The parallel (GPIO) interface keeps its timing and gains from the first change.

Checked on the host (December 2026): Circle's `CCharDevice` and the driver, old and new,
compiled against stubs, with a simulated PCF8574 and HD44780 decoding the I2C bytes
([`tests/host/hd44780`](../tests/host/hd44780/)). 3000 random screen writes (runs, clears, line clears, newlines,
font definitions) at 8x2 to 40x2 and 20x4 leave the display showing the same as the old
driver after every step. A character in a run takes about 0.17 ms (five bytes at 400 kHz
and the wait); with the clears and moves, 0.33 ms a character against 1.3 ms; at least
167 µs between instructions. A copy that forgets to drop the counter after
a font definition fails it. **Not yet checked on a real HD44780.**

### `circle-ssd1306-changes.diff`: an SSD1306 sent only what changed

Circle's driver sent the whole frame at the end of every write, forced, even when nothing
had changed: 513 bytes at 128x32, 1025 at 128x64 (where the two text rows use only the top
four pages), 12 to 23 ms at 400 kHz, a busy wait on core 0. A clear sent it twice.

- The driver keeps a copy of what the display shows (`m_Shown`, valid once a whole frame
  has been sent). At the end of a write it compares the frame with it page by page; each
  run of pages that changed goes as one window (`SetColumnAddress`, `SetPageAddress`, in
  one transfer of commands) of the columns that changed in any of them, then their data.
  A text row is two pages, so a changed row is one window. A write that changes nothing
  sends nothing.
- A clear only clears the frame: the write's update sends it.
- A whole-frame write (the first, and the driver's own `Print`, `Clear` and `Flip` with
  their immediate flag) sets the window back to the whole display first.
- A transfer that fails (a loose lead) makes the copy invalid: the next write sends the
  whole frame.
- The frame buffer holds 132x64 (it held 128x64: an SSD1305's 132 columns at 64 rows ran
  32 bytes past it).

Checked on the host (December 2026): Circle's `CCharDevice` and the driver, old and new,
compiled against stubs, with a simulated SSD1306 decoding the commands, the window and
horizontal addressing from the I2C bytes ([`tests/host/ssd1306`](../tests/host/ssd1306/)). 3000 random writes at
128x32, 128x64 and 132x32 leave the display the same as the old driver after every step,
with about 125 bytes a write against 547 to 1089 (a one-character change: 22). A
copy that takes only the first page's columns for a window fails it. **Not yet checked on
a real SSD1306.**

### `circle-ssd1306-sh1106.diff`: an SH1106 as well

An SH1106 has 132 columns of memory, of which the display shows the middle 128, and no windows: each page is given its number and
first column, then its bytes. So what `WriteChanges` finds goes a page at a time, 2 columns on; its supply has a
command of its own. 128x64 only, as they are made. `ssd1306.controller = "sh1106"`.

Checked on the host ([`tests/host/ssd1306`](../tests/host/ssd1306/)): a simulated SH1106, which stops at a command that it does not have, shows the same as a
simulated SSD1306 after each of 3000 random writes, some lost on the way. **Not on a real one.**

## Synth_Dexed

Every Synth_Dexed change follows the same rule: **with the feature unused, the original
code runs, sample for sample.**

- A DX7 voice renders exactly as before.
- The cost of an unused feature is a pointer test or a branch per block, not per sample.
- Every addition is marked `// MiniDexed:` in the code.

### `synth-dexed-tuning.diff`: a tuning table per instance

**What:**

- `Controllers::tuning` points to 128 logfreqs, one per MIDI note, or is NULL for equal
  temperament (the original `midinote_to_logfreq`). `Dexed::setTuning` sets it, and new
  notes use it.
- Each note keeps its own logfreq (`note_logfreq_`).
- Glissando snaps to the table's notes, as the operator plays them, not to equal
  temperament's.

**Why:** Synth_Dexed computed pitch from a fixed equal temperament. Microtuning (Scala
`.scl` and `.kbm` files, MIDI Tuning Standard dumps and single-note changes, a tune
offset in cents) needs any pitch per key. The table belongs to the caller
(`CMiniDexed` keeps one per TG) and must stay valid while it is set.

**Checked by:** `test tuning` (33 checks), and `test hunt`'s tuning section for damaged
`.kbm` files.

### `synth-dexed-voices.diff`: which voice a new note takes

**What:** in polyphonic mode, a new note now takes, among the voices whose key is up
(and not held by sostenuto):

1. a voice that has never played;
2. otherwise, a released one (not sustained or held);
3. otherwise, any.

Within each group it takes the quietest, judged by the loudest of its carriers as last
computed (`Dx7Note`). The carriers are the operators that write to neither bus:
`get_carrier_operators` took a modulator that adds to a bus for one too, in 15 of the 32
algorithms, so a finished note with a modulator held up looked louder than one ringing
(and went on being counted as playing). Ties go round robin from `currentNote`. When
every key is down, the oldest note is stolen, as before.

The steal itself is fixed. It recorded the key-press time on the wrong voice, and its
clock was `millis()`, which wrapped every 72 minutes; it is now a key-press counter
(`keyOrder`).

**Why:** the original took the first voice from `currentNote` on whose key was up, even
one still sounding its release while a silent voice was free, and cut that release
short. When every voice was down, the steal judged age by `millis()`, so after 72
minutes the oldest note could look the newest.

**Checked by:** the QEMU suite's voice tests, and [`tests/host/extalg`](../tests/host/extalg/) (the carriers of
the 32, and the voice taken). The Pi 4 load test (32 TGs × 24 notes) was
unchanged: 1986 µs against 1962 µs.

### `synth-dexed-notes.diff`: a gain and a pitch offset per note

**What:** `setNoteGain` and `setNotePitch` give the voices playing a key their own gain
and pitch offset. The pitch offset is a logfreq; 1 << 24 is an octave. Both stay until
the voice takes a new note.

- The gain ramps over a 64-frame block, so a change does not click.
- At a gain of 1 the original mix loop runs.
- The pitch offset is added to the pitch modulation.

**Why:** per-note expression, which the DX7 model has no place for:

- MPE (each channel's bend and pressure on its own notes);
- poly aftertouch swelling its own note (`expression.poly_pressure`);
- scripted per-note bends and "analogue" drift.

Lua reaches these through `md_tg_note_gain` and `md_tg_note_pitch`, which honour the TG's note
limits and shift.

**Checked by:** `test expression`. On the Pi 4 the load changed by at most 1–2%, within
the noise.

### `synth-dexed-curves.diff`: a response table per controller

**What:** `setControllerCurve` gives the mod wheel, foot, breath or aftertouch a
128-entry table. The table is applied to the controller's value before its range and
mode, at controller refresh only, so it costs nothing per sample. NULL means the value
is used as it comes. The caller keeps the table.

**Why:** response curves per TG (soft, hard, S-curve, power, or the user's own points),
so a controller can be made to suit a player or a pedal. Velocity curves need no patch:
Lua applies them as each note starts.

**Checked by:** `test response`, and the menu walk, which covers the Response submenu.

### `synth-dexed-waves.diff`: the operator extension

**What:** the largest change. Each operator gains an extension beyond the DX7 voice
(`setOpExt`, `getOpExt`, `resetOpExt`; tables with `setOpTable`, modulation with
`setOpAmountOffset`). It covers:

- its **wave**: the TX81Z's W1–W8 in every engine (msfa, mki, opl). On msfa there are
  also the harmonic blends (even, odd, rich), harmonic tables (series, resonance, or a
  script's own) and band noise.
- the **TX81Z's frequency system**: its ratio table, FINE and the fixed-frequency
  ranges.
- **EG shift**: an operator's envelope kept within its top 48, 24 or 12 dB.

The render loop picks each operator's kernel once per block, so an operator on the
sine runs the original kernel.

**Why:** new timbres from the same FM engine, at little cost. [`notes/waves.md`](waves.md) is the
full design; the code cites its section numbers.

The extension is kept beside the voice, not in it. DX7 voices, banks and SysEx are
unchanged, and a voice using none of the extension renders exactly as the DX7 engine
does, sample for sample.

**History:** this was seven stacked diffs (ops, waves, tx81z, blends, tables, logwaves,
noise). A fix to an early one meant regenerating every later one. They were merged into
one diff made from the same trees, and the test hashes were unchanged by the merge.

**Checked by:**

- the in-kernel wave tests (`test waves`, `test wavetables`, `test opext`, `test
  opstore`);
- the host tests `waves`, `tx81z` and `logwaves` in [`tests/host/`](../tests/host/), which need the
  Synth_Dexed submodule.

### `synth-dexed-phase.diff`: where a note's oscillators start

**What:** `setPhaseMode` sets, per instance (a TG), the phase each new note's
oscillators start at:

- `PhaseRandom` (the default): a random phase, unless the voice has oscillator key
  sync on (then zero, as before). Only the operators already silent are moved; one
  still sounding (a voice stolen in its release) keeps its phase, since a jump would
  click. (Silent in the engine's own scale: `FmCore::op_silent`, since extalg; before,
  mki and opl clicked.) The generator is the instance's own (xorshift32, `seedPhase`): CSynthEngine
  and the render tool give each TG a different seed, so a render is repeatable.
- `PhaseSync`: zero, as with key sync, whatever the voice has.

`oscSync` (key sync, `PhaseSync`, and a panic) now also clears the feedback's last two
samples, which otherwise carried the voice's last note into the new one, so a note in
sync starts exactly the same each time.

**Why:** with key sync off, a voice that had never played started at phase zero, and a
reused one wherever its oscillators had stopped. A unison (several TGs, one voice,
detuned) started every TG at zero, all in phase, until each TG had used all its voices
once (20-30 notes); then its sound changed suddenly to a chorus, and all notes off (a
panic: every voice back to zero) changed it back. A real DX7's oscillators run freely,
so the random start is the faithful one; `PhaseSync` is for a unison meant to start in
phase. The TG setting is `phase` ("random" or "sync"). In sync, TGs playing one note
must also start it in the same chunk: `CSynthEngine::KeysTogether` (`md_tg_keys`) gives
a note's keys for all its TGs one start frame, under a lock that `BeginChunk` takes.

**Checked by:** the host test [`tests/host/phase/`](../tests/host/phase/) (two TGs with different histories:
alike in sync to 4e-9, the DC blocker's remainder; 0.3 apart at random; without the
feedback cleared, 3e-5 apart; on each engine, a voice restruck in its release with no
step at the join), and `test phase` in QEMU (the setting; four TGs take each
key at the same frame).

### `synth-dexed-compressor.diff`: the compressor's DC blocker at any rate

**What:** `Compressor::setHPFilterCoeff` computes its 20 Hz high pass (a second-order
Butterworth, as Matlab's `butter(2, 20/(fs/2), 'high')`, by the RBJ cookbook's formula)
for the rate it is given, in place of a table of rates.

**Why:** the table's 96000 entry had a2 written `9.981505111919150e-0` (9.98, for
0.998): the filter was unstable, and a TG with its compressor on (the default) gave
NaN at `sound.sample_rate = 96000`. A rate not in the table (32000, say) left the filter
out, with a message on the console. The master compressor
([`src/audio/effect_compressor.cpp`](../src/audio/effect_compressor.cpp)) has the same filter.

**Checked:** [`tests/host/compressor`](../tests/host/compressor/): a TG's compressor at 96000 and 32000 Hz blocks DC and
stays finite (without the diff: NaN, and DC through); and the master compressor compresses as
a TG's does with the same settings, within 0.01 dB. At 44100 and 48000 the formula gives the
table's coefficients to double precision (checked once, by hand), so the usual rates sound as
before.

### `synth-dexed-controls.diff`: the pitch bend's steps and portamento's modes

**What:** with a pitch bend step (1-12), `Dx7Note::compute` bends in steps of exactly
that many semitones, up to the bend range. The wheel's travel each way is cut into
equal parts, one per step and one for none, so a wheel that sends only 7 bits (8064 at
most) reaches the top step. Portamento has a mode, `portamento_full_time` (fingered:
in mono, a glide only from a key still held; full time: always; in poly, always), and
a switch, `portamento_switch` (`setPortamentoSwitch`: CC 65); it glides when its time
is above 0 and the switch is on. `setPortamentoMode` sets the mode only.

**Why:** upstream MiniDexed #917 and #916, reported against a TX816. The stepped bend
was `pb * (12 / step) / 8191` steps of `8191 / (12 / step)`: the range was ignored (an
octave whatever it said), steps that do not divide 12 came out wrong (step 7 gave 12
semitones), each step was 0.1% short of a semitone, and the top step came only at
16383 exactly, so a 7-bit wheel stopped at the 11th semitone. `setPortamentoMode`
turned portamento off for fingered (0) and on for full time, and setting the time
turned it on again: there was no fingered mode, and which won depended on the order.
CC 65, the portamento switch in MIDI, was mapped to the mode.

**Checked by:** the host test [`tests/host/controls/`](../tests/host/controls/) (the bend's pitch measured for
ranges and steps, a 7-bit wheel's ends, the dead zone; glides measured 10-30 ms into a
note for each mode, legato and not, mono and poly, time 0 and the switch off). Not
checked against a TX816: the zones a real one gives each step are not known here.

### `synth-dexed-speed.diff`: the same output, faster

**What:** nothing the sound shows; the output is the same bit for bit.

- The amplitude modulation's `expf` values are remembered, a slot each by a hash (a
  chunk's few all fit): every note of a block asks for the same ones.
- The sine kernel runs a block at a time in four chains, without the input or bus it does
  not have. The envelopes' and the frequency table's lookups are inline.
- A note's state that is read every block is kept together, on whole cache lines, its
  envelopes' rates, noise and wave tables apart; a note's two blocks of a chunk run one
  after the other, and the notes a group on are fetched ahead into the L2 cache. With many
  TGs the state comes from memory.
- The operators' waves and amounts are set again only after a change to them (a count of
  the changes: [`synth-dexed-serial.diff`](../src/cores/dexed/patches/synth-dexed-serial.diff) orders it).
- The compressor's `expf` and `frexpf` are inline, four at a time where they can be, with
  newlib's operations; its block arrays are out of each other's cache sets; and four TGs'
  compressors run at once (`Compressor::doCompression4`, left to it by `getSamples`), the
  `exp` that is 1 (below 2^-26) not computed.

### `synth-dexed-quick.diff`: the DX7's algorithms, the quick way

**What:** nothing the sound shows; the output is the same bit for bit.

- `Dexed::getSamples` sorts the live notes: those with every operator on the sine and one
  of the DX7's 32 algorithms go to the quick path (`Dexed::playQuick`), the others play as
  before. The quick path itself is not in the diff: it is [`fm_fast.h`](../src/cores/dexed/fm_fast.h),
  [`fm_fast.cpp`](../src/cores/dexed/fm_fast.cpp) and [`fm_fast_loops.py`](../src/cores/dexed/fm_fast_loops.py), which writes the assembly at build time.
  `fm_core.h` includes it where a build has it: the 64-bit kernels, not the 32-bit ones,
  the host tests or the patch editor, which play every note as before.
- What a block's modulation is for every note of a TG (the LFO's, the bend, the amplitude
  modulation's exponentials) is worked out once a block (`BlockMod`), and a note's
  frequencies only when its pitch changes.
- What a note reads every block is 348 bytes, not 508: six cache lines, not eight. An
  envelope's settings are passed to it, not pointed at.
- A key down works out the detune once a note, not once an operator, takes each fine
  tuning from a table, and seeds the noise only if a wave needs it.
- The TG's DC filter holds its state in registers through a chunk.

**Checked by:** `test quicknotes` (random voices, notes and changes, played the quick way
and the old way, sample for sample: in QEMU and on a Pi), [`tests/hw/synthbench.lua`](../tests/hw/synthbench.lua)'s
hashes, and 313 random cases against the engine before it (`~/build/opt/run.sh`).

### `synth-dexed-held.diff`: held notes, edits and ends

- **A voice edited under a note.** `Env::update` threw every held envelope to its sustain ("for now we simply reset
  ourselves at level 3"), at any byte written, a letter of the name too: attacks and decays were cut short, and notes
  whose level 3 is 0 died. One edit by hand is one glitch; a route of the matrix that moves a voice parameter writes one
  every 5 ms. Now an envelope goes on in its stage, towards that stage's new level, and a rest between two stages goes
  on from where it was. An edit that changes nothing for a note leaves its samples as they were, bit for bit.
- **An operator's output level acts at once** on a held note (the user's decision, 26 December 2026): the envelope's
  level moves by as much as the output level does, in whatever stage. It used to go there at rate 3, which may be
  seconds; without the move, a level edited in a decay was not heard at all, and a route on a level ended a rest. The
  gains go there in a line over a block. An operator at the envelope's floor in a stage before its sustain comes up at that
  stage's rate. A note already let go keeps its release.
- **Glides.** `ProcessorVoice::porta` was read by an edit and never written: whatever the heap held was the glide's rate.
  In mono the pitch reached was not handed on: a key let go jumped back to the one still held, and a key struck in a
  glide first jumped to the last key's own pitch. An operator's frequency edited moves the glide with it, so that the
  edit is heard at once with portamento on.
- **Ends.** A panic, all notes off, mono on or off and a voice load stopped the notes from one sample to the next, a click
  as loud as the sound was. Their sum now goes from where it was to 0 over a block (1.3 ms at 48 kHz; `smoothCut`): the last
  sample kept, as the voice may be another by then. A block with nothing cut is as it was.
- **The volume** went to a new one by a 254th at each zero crossing of the sound: a pedal or a fade lagged by up to 5 s on
  a bass (key 28), and while the TG was silent it stood still, so that the first notes of a performance had the one before's.
  It goes in a line now, 5 ms from nothing to full at any rate. Only the samples while a volume moves differ.
- **The compressor.** A panic (each performance load has one) resets it: the last performance's gain reduction held the next
  notes down, by 20 dB at the worst. It is done a chunk later, once the notes' end is through it, and not under a note struck
  since. And it starts from silence: `resetStates` took full scale for the level before, so a new TG's first 0.4 s was 6 dB down.
- **Hold (CC 69)** let its notes go at the next key though sustain or sostenuto held them too.

New state is at the end of `Dexed`. The quick path and the plain one still give the same samples: 200 random runs with edits
in them on a PC, with C++ in place of the NEON loops.

## reSID

For the synth core `sid` ([`src/cores/sid`](../src/cores/sid/)), from 0.16. All three leave what reSID had as it was:
its own clocking and output give the same as before.

### `resid-tables.diff`: the cutoff tables shared

**What:** the two tables from the cutoff register to a frequency (16 KB) are the class's, made
by the first filter, not each filter's own.

**Why:** the core has 512 chips. **Offer upstream:** as it is.

### `resid-render.diff`: float output without the aliasing

**What:** `SID::render (buffer, n, cycles, rate)`: a float sample for each few cycles. reSID's quick
way (`SAMPLE_FAST`) looks at the waves at one cycle in twenty, and holds the cutoff at 4 kHz.

- **The waves:** the mean of each over the cycles since the last sample, worked out from the
  oscillator's counter, not cycle by cycle (`WaveformGenerator::clock_mean`). Exact for the saw,
  the pulse, ring modulation's switching and the combined waves (their samples summed up once:
  131 KB); the triangle at its middle, noise as it is.
- **The filter:** the same circuit, its two integrators solved together (trapezoidal, prewarped):
  one step a sample, right at any cutoff. The filter after the chip (16 kHz, 16 Hz) too.
- **`settle ()`**: the filters at rest for the voltages there are, so that a chip that was not
  clocked starts with no thump.

**Measured** ([`tests/host/sid`](../tests/host/sid/)), at ten cycles a sample (96 kHz), against the chip clocked every
cycle: each harmonic within 1.8 dB, mostly 1, where `SAMPLE_FAST` is up to 20 dB off (the 4 kHz).
What is no harmonic, for a pulse at 2 kHz: -46 dB, against -21 at 48 kHz and -27 at 96.
It costs the same as `SAMPLE_FAST` at 48 kHz on a PC (2.55 us a block of 64 against 2.59).

**Not modelled, as in 0.16:** the 6581 filter's distortion.

**Offer upstream:** perhaps; its author has gone on to 1.0, clocked every cycle.

### `resid-notes.diff`: for a synth, not a C64

**What:** `restart ()`: the envelopes' rate counters at 0, so that the next attack starts at once
(on the chip it can be 33 ms late, the "ADSR delay bug"), and the oscillators' phases too if
asked; an envelope at its top goes one down, as an attack from there wraps round to 0, which is a click in a
note struck again; `envelope ()`, each voice's (the chip shows only the third's); `frequency ()`, past the
register's 16 bits (4 kHz).

**Why:** notes in time, and as high as the keyboard. **Ours:** no emulator would want it.

## TinySoundFont

For the synth core `sampler` ([`src/cores/sampler`](../src/cores/sampler/)). Checked by [`tests/host/sampler`](../tests/host/sampler/), which plays each preset of two fonts on
upstream's file too, with the address and undefined behaviour sanitisers.

### `tsf-check.diff`: a damaged file

**What:** before anything is found through a file's tables, `tsf_hydra_check` sees that each list of indexes rises and ends
inside its table, that each sample is inside the samples, and that making the regions takes no more than 4 million steps
(`TSF_MAX_LOAD_STEPS`). As they are made, each region is held inside the samples, and a preset has those that were made, not those that were counted. A chunk
of less than 4 bytes, a table there twice, and an instrument or a sample that is only the end of its list are refused.
So is a file whose samples are compressed (SF3), unless stb_vorbis is there: it played them as noise.

**Why:** it believed its file. 6,000 damaged ones with the sanitisers: 25 errors when it was stopped, and none since.
**Offer upstream:** yes, a fix for anyone.

### `tsf-level.diff`: a region's attenuation

**What:** a centibel is a tenth of a decibel. Upstream's 1cb012e (January 2025) took it for a hundredth, so a layer that is to be 20 dB down was
2 dB down. It is 0.04 now: the tenth, times the 0.4 of the sound cards that the format came from, which its files were made by ear on. FluidSynth has that too.

**Offer upstream:** yes; the 0.4 may be theirs to choose.

### `tsf-samples.diff`: 16-bit samples, in the caller's memory

**What:** with `TSF_SHORT_SAMPLES` the samples stay as the file has them. `tsf_stream` has one more function, optional, that says where they are to be: they
are skipped then, and the caller reads them.

**Why:** floats take twice the memory. And `tsf_load` reads all of a file at once: 5 s for 30 MB, in which no note would start.
**Offer upstream:** as it is; without the define nothing changes, but `tsf_stream` has to be set to zero.

### `tsf-voices.diff`: voices of the caller's

**What:** the second half of `tsf_note_on` is `tsf_voice_start`. A voice has a `tsf_voice_move`: cents added to its pitch and its cutoff, tenths of
a decibel to its resonance, and a gain, looked at once a block of 64 samples. **Offer upstream:** perhaps: its channels move only the pitch and the level of a voice, by other ways.

### `tsf-render.diff`: a cleaner voice

**What:** the gain goes in a straight line over a block, from where the last ended. The sample is read by a cubic (Catmull-Rom) through four points, of which
those past a loop's end are the loop's first. A loop that ends with the file's last sample goes round (its end is held inside the file, so the voice ended there). The three ways out (interleaved, one side after the other, mono) share all but their last lines.

**Measured:** a sine of 32 samples a cycle, played off its pitch: what is not the sine at -81 dB, against -57.
**Offer upstream:** yes, if it may cost a little more.

### `tsf-filter.diff`: a cutoff that moves

**What:** the biquad gave way to Andrew Simper's state variable filter, written so that a sample takes six multiplications (the biquad's five).

**Why:** a biquad's memory means something else once its coefficients change, and an envelope or an LFO changes them every 64 samples. A saw LFO on the cutoff
of a chord made it 36 times as loud, and a fast one at a high resonance went past what a float holds. The new filter's memory is of the signal's size, whatever the cutoff does.

**Measured:** held still, the two differ by no more than a float's rounding (host test `sampler`). 16 filtered notes take 1 to 3% more on a PC; not timed on a Pi.
**Offer upstream:** yes, a fix for any font whose modulation envelope or LFO moves the filter.

## Reporting upstream

None of these has been offered upstream. [`tsf-check.diff`](../src/cores/sampler/patches/tsf-check.diff) and [`tsf-level.diff`](../src/cores/sampler/patches/tsf-level.diff) are fixes for anyone who uses TinySoundFont. Two of Circle's are plain bug fixes that would apply to
anyone's:

- the TCP ACK;
- the I2C time limit. Its one-second hold-off may be a policy that suits MiniDexed only.

The SD poll interval may be taken as a fix too, since Linux polls at 10 ms.

The Synth_Dexed diffs are features built for this fork's design. The voice choice and
the steal fix would be useful to Synth_Dexed on their own.
