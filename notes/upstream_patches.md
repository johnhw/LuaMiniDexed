# Changes to upstream sources

> **Read it** before you change anything of Circle, circle-stdlib, hostap, LuaJIT, reSID or TinySoundFont, move a pin, or report something upstream. Long: [the table](#summary) finds the diff, and the diff itself begins with its reason.
> **State:** every diff there is; the host test `doclists` checks it.
> **In short:** never edit a submodule in place, as the next build throws that away. For Circle's, `tools/patches.sh out`, commit in the submodule, `in`; for a synth core's and LuaJIT's, make the diff again. Each gets a row here and, if it can run on a computer, a host test.
> Synth_Dexed is our own code now. Nothing is sent upstream from here: the user does that.

**Parts:** [Summary](#summary), [How they are applied](#how-they-are-applied), [The move to Circle 51](#the-move-to-circle-51), [LuaJIT](#luajit), [Circle](#circle),
[reSID](#resid), [TinySoundFont](#tinysoundfont), [Reporting upstream](#reporting-upstream).

MiniDexed builds four projects it does not own: Circle (bare-metal Raspberry Pi
support, through circle-stdlib), LuaJIT, for the
synth core `sid` reSID (the C64's sound chip), and for `sampler` TinySoundFont. Their
code is never edited in place. Each change is a diff in [`src/patches/`](../src/patches/), or for a synth core's submodule
(`src/cores/NAME/upstream`) in that core's `patches/`, applied at build time to the submodule's checkout. The table below lists every diff
([`tests/host/doclists.sh`](../tests/host/doclists.sh) checks it). **A diff to Circle, hostap or circle-stdlib begins with its reason:** what it changes,
why it was needed, and what it was checked with. For the others, the sections after the table say it.

The submodules are pinned:

- circle-stdlib: v21 (4fbab62), with Circle at its Step 51.1.1 (7a81e1b) and the hostap that this names, 966cab4 ([`tools/submod.sh`](../tools/submod.sh)). Moved on 27 December 2026
  from v17.2 and a Circle of 10 January: [below](#the-move-to-circle-51);
- LuaJIT: b82d612 (2.1);
- reSID: 03e31bc (0.16, of 2004), in its author's repository. Why not 1.0: [`engines.md`](engines.md);
- TinySoundFont: a3621a1 (16 November 2026);
- NimBLE: aadc1b1 (1.11.0, 17 December 2026), for MIDI over Bluetooth ([`ble.md`](ble.md)), and fetched only with `BLE=1`.

(Synth_Dexed, the DX7's engine, was a fifth until 27 December 2026. It is ours now, in [`src/cores/dexed/synth_dexed`](../src/cores/dexed/synth_dexed/README.md), which says what differs from upstream's.)

A diff is written against that tree. Moving a pin means checking that every diff still
applies and still does what it says.

## Summary

| Diff | Project | What it gives | Why |
|---|---|---|---|
| [`luajit-baremetal.diff`](../src/patches/luajit-baremetal.diff) | LuaJIT | executable memory supplied by the kernel; a floor for the C stack; the watchdog can stop a pattern match; at most 4M entries in the table of texts | the JIT and FFI callbacks need memory they can run code from, and there is no OS to ask; recursion through C ran off the stack (no guard page), and a match that backtracks for ever runs in C, where the watchdog's hook never does |
| [`circle-emmc-highspeed.diff`](../src/patches/circle-emmc-highspeed.diff) | Circle | the SD card's high speed (50 MHz, Circle's `SD_HIGH_SPEED`) chosen at run time: `CEMMCDevice::SetHighSpeed` before `Initialize`, `IsHighSpeed` after | off by default, on with `sdfast=1` in `cmdline.txt` ([`core/circle_stdlib_app.h`](../src/core/circle_stdlib_app.h)); on .233's card writes about 20% faster and reads twice as fast, every byte read back as written ([`notes/recording.md`](recording.md), step 1) |
| [`circle-emmc-poll.diff`](../src/patches/circle-emmc-poll.diff) | Circle | the SD card polled every 1 ms while it starts, and no wait for a voltage switch there is not | boot time: Circle waited 500 ms a poll |
| [`circle-emmc-retry.diff`](../src/patches/circle-emmc-retry.diff) | Circle | between the tries of a card transfer the lines are reset and the card stopped; at most 2 s for the card to get ready; 50 MHz only if the card says it switched; a card reset that failed half way is made again at the next access | one CRC error of a transfer of several blocks failed all three tries; a card reset only in part was taken for ready, and took nothing until the Pi restarted; a card that died held the Pi for ever; one that refused high speed was clocked at 50 MHz |
| [`circle-sdhost-yield.diff`](../src/patches/circle-sdhost-yield.diff) | Circle | the other card driver, a Pi 3's and Zero 2's, gives way to the other tasks while it waits (`NO_BUSY_WAIT` left it out) | an FTP upload or a recording held the main loop, and the notes, for as long as the card took. **No Pi 3 has run it** |
| [`circle-sound-underruns.diff`](../src/patches/circle-sound-underruns.diff) | Circle | a count of the chunks the sound device filled with silence | the screen's Stats shows missed buffers (`md_audio_underruns`); Circle padded them without a trace |
| [`circle-sound-unstuck.diff`](../src/patches/circle-sound-unstuck.diff) | Circle | silence from every sound device at once, on any core (`CSoundBaseDevice::SilenceAll`, `SilenceBuffers`); a hook a panic calls first (`g_pPanicHook`); the sound's DMA buffers back in step after a missed interrupt; HDMI at a rate with no code of its own | a halt played the last two chunks round and round, loud, for 2 s; interrupts off for over a chunk left a buzz until a reboot; `sound.sample_rate = 64000` halted at every boot |
| [`circle-log-hooks.diff`](../src/patches/circle-log-hooks.diff) | Circle | `CLogger::RegisterLineHandler`: each log line handed over with its severity and source; a hook called with what the logger writes, under its lock (`g_pLogWriteHook`) | the HDMI console shows the log in panes, coloured by severity; Circle's logger offered only the text written to its device; the black box ([`support/blackbox.h`](../src/support/blackbox.h)) keeps the end of the log where a reset leaves it: the line handler has one user already, and does not see the text as written |
| [`circle-dma-source-stride.diff`](../src/patches/circle-dma-source-stride.diff) | Circle | `SetupMemCopy2D` with a source stride, and the source's cache clean made optional | the HDMI console scrolls a narrow pane by a DMA move inside its pixels; it cleans the rows it drew itself, not the whole screen each copy |
| [`circle-i2c-timeout.diff`](../src/patches/circle-i2c-timeout.diff) | Circle | a time limit on every I2C wait; after it, each transfer to that address on that bus fails at once for a second; the same in the Pi 5's driver (`i2cmaster-rp1.cpp`) | a stuck bus hung the main loop until the hardware watchdog reset the Pi; one hold for all addresses failed the DAC's probe at boot after an LCD's; on a Pi 5 it held the main loop half a second a transfer |
| [`circle-spi-rp1.diff`](../src/patches/circle-spi-rp1.diff) | Circle | a Pi 5's SPI: never more bytes under way than its receive FIFO has room for; the clock and the mode set while the controller is off, else they do not change; an ST7789 that misses a write is no assert | a write of over 64 bytes failed when another task ran in between, and halted the Pi; a transfer's own clock did nothing. Tried on a made-up controller only ([`tests/host/spi5`](../tests/host/spi5/)) |
| [`stdlib-newlib-O2.diff`](../src/patches/stdlib-newlib-O2.diff) | circle-stdlib | newlib built with `-O2 -ffp-contract=off` | circle-stdlib's `configure` gave newlib no `-O`, so libc and libm were built unoptimised (`expf` about 150 cycles); no fused multiply-adds, so libm's results are the same bit for bit |
| [`circle-clock-overflow.diff`](../src/patches/circle-clock-overflow.diff) | Circle | the microsecond clock from the counter without a 64-bit overflow | the clock jumped back to 0 after 95 hours at the Pi 4's 54 MHz |
| [`circle-panic-reboot.diff`](../src/patches/circle-panic-reboot.diff) | Circle | a halt hook (`g_pHaltHook`), the last panic's text (`g_LastPanic`) and `CScheduler::Freeze` (no more task switches) | a halt restarts the Pi (the watchdog), and the boot record and the panic screen say why; the card's driver yields as it waits, so the main loop went on while the halt wrote the record |
| [`circle-string-compare.diff`](../src/patches/circle-string-compare.diff) | Circle | `CString::Compare` of an empty string equal to "" only | it gave "equal" for every string: an FTP login of nothing matched any user |
| [`circle-fatfs-bulk.diff`](../src/patches/circle-fatfs-bulk.diff) | Circle | FatFs's fast seek (`FF_USE_FASTSEEK`), `f_expand` (`FF_USE_EXPAND`) and exFAT (`FF_FS_EXFAT`: USB drives of 64 GB and more) | recordings are written a run of clusters at a time straight to the card ([`support/bulkfile.cpp`](../src/support/bulkfile.cpp)): `f_write` stops each write at a cluster's end, 0.4 MB/s on a card with 512-byte clusters against 12-15 ([`notes/recording.md`](recording.md), step 1) |
| [`circle-fatfs-lock.diff`](../src/patches/circle-fatfs-lock.diff) | Circle | FatFs's file lock (`FF_FS_LOCK`) | FTP and Lua could remove, rename or write a file the other had open |
| [`circle-fatfs-safe.diff`](../src/patches/circle-fatfs-safe.diff) | Circle | `f_replace` (a file put in place of another, a power cut leaving one or the other); `f_unlink` and `f_replace` leave clusters that another name in the folder has; a card that refuses a write can still be read; a torn exFAT entry is passed over; a chain freed in pieces; `f_close` closes after an error too; `f_write_sectors`; a volume not unmounted while a task is in it | a power cut inside `f_rename` left two names on one file's clusters, and the clean-up freed the live file's |
| [`circle-fatfs-trim.diff`](../src/patches/circle-fatfs-trim.diff) | Circle | `disk_ioctl` is told (`CTRL_TRIM`) of the clusters that a file gives up (`FF_USE_TRIM`, and in the chain freed in pieces) | the card in RAM lets their memory go ([`support/ramcard.cpp`](../src/support/ramcard.cpp)); nothing is sent to a card |
| [`circle-fatfs-grow.diff`](../src/patches/circle-fatfs-grow.diff) | Circle | `f_grow`: a file gets more clusters, and is told which; `f_shorten`: it ends, and the folder says so before the rest is freed | a recording written while it is played does not know its end ([`recording.md`](recording.md)) |
| [`circle-fatfs-lost.diff`](../src/patches/circle-fatfs-lost.diff) | Circle | `f_sync` and `f_close` of a file that was written say `FR_DISK_ERR` if FatFs could not write a sector of the FAT or of a folder since the file was opened | that write is done as another file or another task is served, and only that caller was told of the error: the file was "saved", and not whole |
| [`circle-fatfs-label.diff`](../src/patches/circle-fatfs-label.diff) | Circle | `f_getlabel` is compiled in (`FF_USE_LABEL`) | a recording goes to the USB drive of a name (`record.target`), whichever port it is in |
| [`circle-tcp-fin.diff`](../src/patches/circle-tcp-fin.diff) | Circle | a connection the peer closed (FIN) told apart from one reset | a transfer the peer ended was taken as failed, and one reset as done |
| [`circle-tcp-window.diff`](../src/patches/circle-tcp-window.diff) | Circle | the receive window: 60000 bytes less what is queued, and a window update when it opens | the window was always full: a slow reader (an upload to the card) let the queue grow without limit (NET-3) |
| [`circle-tcpip-robust.diff`](../src/patches/circle-tcpip-robust.diff) | Circle | the TCP/IP stack's faults: what a packet, a peer or the link can do is refused, not asserted; connections that end; what several losses, a small window or a late SYN did to a transfer; who deletes a buffer; `CSocket::AcceptWithTimeout` | a client that connected and went, or one odd packet, halted the Pi; five halts in a few minutes end in a safe boot without a network |
| [`circle-tcpip-subnet.diff`](../src/patches/circle-tcpip-subnet.diff) | Circle | `CNetConfig::SetLocalOnly`: packets to and from addresses beyond our subnet are dropped | `network.local_only`: the Pi is kept off the Internet |
| [`circle-wlan-robust.diff`](../src/patches/circle-wlan-robust.diff) | Circle | the Wi-Fi driver: a limit on each wait for the chip, errors that no one caught, an error stack for each task | a chip that did not answer held up the main loop, or halted the Pi while it played |
| [`circle-wlan-scan.diff`](../src/patches/circle-wlan-scan.diff) | Circle | `escan SECONDS all NAME...`: a scan of every channel the country allows, 5 GHz too, that asks for hidden networks by name | with [`hostap-wpa-scan.diff`](../src/patches/hostap-wpa-scan.diff): the only scan was of 2.4 GHz, for any name |
| [`circle-wlan-default.diff`](../src/patches/circle-wlan-default.diff) | Circle | a network named "default" is joined | the driver took that name for none, and said that it had joined |
| [`circle-readonly.diff`](../src/patches/circle-readonly.diff) | Circle | `CEMMCDevice::SetReadOnly` (every write to the card fails; `GetWrites` counts the blocks written) | `boot.mode` ([`support/bootmode.h`](../src/support/bootmode.h)): FatFs refuses before it changes anything, and the driver refuses whoever goes round it (the boot record's and a recording's own sector writes) |
| [`circle-usb-wanted.diff`](../src/patches/circle-usb-wanted.diff) | Circle | `CUSBDevice::SetWanted`: the application asked of each USB device found, by its vendor and product, before it is configured. `CUSBDeviceFactory::SetWanted`: asked of each device's and interface's name before a driver is made | `boot.mode` without `usb_new` (iron) ignores a device that is new since the boot (`CKernel::USBWanted`): its descriptors are not even read. Without `usb_other` (the lockdowns) only hubs and MIDI get a driver (`CKernel::USBOnlyMIDI`) |
| [`circle-usb-storage.diff`](../src/patches/circle-usb-storage.diff) | Circle | a USB drive's start-up: no medium (an empty card reader) gives up at once, else it waits at most 2 s for the unit to be ready (was 10 s) | it runs in the main loop: an empty card reader held it 10 s at each plug-in (two: a watchdog reset), why USB storage was left out until recording needed it (storage.lua) |
| [`circle-usb-robust.diff`](../src/patches/circle-usb-robust.diff) | Circle | USB descriptors checked before use (sizes, counts, strings) | a device with a bad descriptor halted the Pi or overran the stack |
| [`circle-usb-retry.diff`](../src/patches/circle-usb-retry.diff) | Circle | a hub's request made again after a transfer error, and a HID device's when Circle's own 50 tries are over; what the device held let go of at the first error (a keyboard's keys, a pad's buttons: its sticks stay) | one error left a keyboard or a hub dead until replugged (DEV-D4, D5) |
| [`circle-usb-config.diff`](../src/patches/circle-usb-config.diff) | Circle | configuration descriptors up to 4096 bytes, and endpoint descriptors of 9 bytes in a maker's own interface; HDMI sound refused, not asserted, at 4K60 (on a Pi 1 to 3 over 162 MHz) | a synth with USB audio and MIDI was refused (DEV-D8), and by its published descriptors a Xone:23C; a 4K60 display halted the boot with HDMI sound (DEV-D12) |
| [`circle-usb-errors.diff`](../src/patches/circle-usb-errors.diff) | Circle | what follows a USB error, a device that hangs or one pulled out. Both controllers: a transfer waits 3 s at most and is then taken back from the controller; a device that went out and in again is set up anew; a hub outlives one port's over-current, and a port the device refused on it; storage in pieces of 64 KB (32 on DWC), two tries, given up after 5 s of failures, and not deleted under a task in it (`SetGone`). xHCI: the errors named, a halted endpoint (EP0 at once, the others from `UpdatePlugAndPlay`) reset, a command that hangs aborted, pending requests freed. DWC: no more transactions than channels. The asserts hardware can reach are errors; a USB MIDI IN endpoint that halts, on a Pi 1 to 3, reset and started again | the first STALL left a device dead on a Pi 4, a hung one stopped the main loop, a recording could not be saved to a drive, a keyboard whose plug was knocked was dead (the bug hunt of 24 December 2026, DEVICES-2 to 14, 17, 18); one stall left that input dead (DEV-D6) |
| [`circle-usb-halts.diff`](../src/patches/circle-usb-halts.diff) | Circle | what still halted. A key down as a PC keyboard goes; two tasks on one endpoint 0 (the second waits; `CXHCIEndpoint::Recover` gives way, else the wait looks like a device that does not answer); a third transfer on an endpoint that takes none (refused); endpoint 0 among a function's, a configuration of no length, a pad's fields over 32 bits or of none; the 17th request that waits, and intervals over 0.5 s, on a Pi 1 to 3; a request refused is freed; no retry timer for a device that is going; the event of a command ring that stopped is no command's | each was a halt, or memory lost to one, that a device can bring about ([`tests/host/xhci`](../tests/host/xhci/) `plug-test.cpp`) |
| [`circle-usb-net.diff`](../src/patches/circle-usb-net.diff) | Circle | a network device can go: `~CNetDevice` takes it off the list, the net layer looks for it each round and holds it only so long (`CNetDeviceUse`), and a USB adapter is not deleted under a task in it | an adapter pulled out while the network ran halted the Pi; now it may go in again. On a Pi 1 to 3 its own socket is on USB as well |
| [`circle-usb-nak.diff`](../src/patches/circle-usb-nak.diff) | Circle | a read that ends at the device's first NAK keeps what came just after it (Pi 1 to 3, Zero 2: `dwhcixferstagedata.cpp`) | a USB MIDI message, a serial byte or a network frame was thrown away if the interrupt was served late; in QEMU nearly every short frame, so that no TCP connection came about |
| [`circle-usb-setup.diff`](../src/patches/circle-usb-setup.diff) | Circle | a device's set-up. One that fails by a transfer is tried again, three times in all (not one that refuses, or takes 2 s); a device that does not give its name within a second is not asked for more; a hub plugged in later is waited for as long as it says; what a control request did not bring is 0; no driver's buffer across 64 KB (xHCI: `CUSBRequest::GetBufferWithin64K`); a pad's longer reports are no error, and a wired Xbox 360 pad's (20 bytes, of which the driver knows 14) are read | one bad transfer of some 20 left a device out until it was plugged in again; two devices that hang took the start of USB past the hardware watchdog, at every boot |
| [`circle-usb-pads.diff`](../src/patches/circle-usb-pads.diff) | Circle | game pads. Xbox One: the Xbox button told, every length of report, what other makers' wait for. Switch Pro: Plus and Minus the right way round, a start that bears other reports, a stick's full travel. The 360's wireless receiver: buttons let go as the pad goes; commands of 12 bytes, not 64. Any maker's Xbox pads by their interface. A D-pad (hat) from 0, whatever it counts from | each was a pad, or a button of it, that did nothing. From Linux's and SDL's drivers and published descriptions, **with no real pad** ([`pad-test.cpp`](../tests/host/xhci/pad-test.cpp)). What was left as it was: [`open.md`](open.md#game-pads-to-try-on-a-pi) |
| [`circle-usb-factory.diff`](../src/patches/circle-usb-factory.diff) | Circle | `CUSBDeviceFactory::SetUserFactory`: the application may make a USB function's driver itself. As Circle's `develop` has it (774ef775): it goes with the next Circle | sound to a USB audio interface has a driver of ours ([`usb-audio.md`](usb-audio.md#why-not-circles-own-driver)) |
| [`circle-usb-isochronous.diff`](../src/patches/circle-usb-isochronous.diff) | Circle | xHCI: a request of several isochronous packets ends when its last one is over, by the event's place in the ring; `CXHCIEndpoint::CancelAll`; TD size and error count as the specification has them | a packet that failed in the middle ended the request, and its buffer was filled while the controller read it. Checked by the host tests `xhci` and `usbaudio`; on no hardware yet |
| [`circle-usb-gadget.diff`](../src/patches/circle-usb-gadget.diff) | Circle | the Pi as a USB MIDI device (`usb.gadget`): a bus reset, another configuration and a message before the main loop's next pass are taken; the device is removed when the computer sleeps or goes; what the computer does not read in 0.2 s is dropped, with one line in the log | each of the first three halted the Pi; a program that opened the port later got 2049 old messages at once ([`tests/host/gadget`](../tests/host/gadget/)) |
| [`circle-display-failed.diff`](../src/patches/circle-display-failed.diff) | Circle | `CCharDevice::HasFailed`: a display on I2C did not take something it was sent | an OLED whose power went came back switched off, an HD44780 half a byte out, and neither was started again; Lua now does (`md_lcd_failed`, [`lua/display.lua`](../src/lua/display.lua)) |
| [`circle-hd44780-fast.diff`](../src/patches/circle-hd44780-fast.diff) | Circle | an HD44780's characters about 4 times quicker: no address before a character the display's counter already points at; a byte over I2C as one 4-byte transfer and one 50 µs wait | about 0.8 ms a character on I2C, all of it a busy wait in the main loop (the MIDI waits) |
| [`circle-ssd1306-changes.diff`](../src/patches/circle-ssd1306-changes.diff) | Circle | an SSD1306 sent only what a write changed: each run of changed pages as one window of its changed columns, against a copy of what the display shows; an SH1106 driven as well | every write sent the whole frame, changed or not: 512 or 1024 bytes, 12-23 ms of busy wait in the main loop; an SSD1305's 132x64 frame overran its buffer; many 1.3 inch displays have one, and an SSD1306's windows mean nothing to it |
| [`circle-task-canary.diff`](../src/patches/circle-task-canary.diff) | Circle | a canary in the last bytes of each task's stack, checked at each task switch | a task that ran its stack out wrote over what is below it and failed somewhere else later; now a panic names it |
| [`hostap-wpa-status.diff`](../src/patches/hostap-wpa-status.diff) | hostap | what the supplicant is doing, how often a network refused it, its country, and the networks heard (name, level, security); the SSID of the network connected to | pinsafe says why Wi-Fi does not come up; the supplicant's own messages are for someone who knows it; the status shows the Wi-Fi network |
| [`hostap-wpa-pmf.diff`](../src/patches/hostap-wpa-pmf.diff) | hostap | a key for protected management frames is refused, not asserted; `ieee80211w=1` is as off | that line in `wpa_supplicant.conf`, and a router that has them, halted the Pi at each join |
| [`hostap-wpa-results.diff`](../src/patches/hostap-wpa-results.diff) | hostap | 512 networks a scan, each once (it was 128 results, and one network makes several) | with very many networks around, what came after the 128th was not seen, at any scan |
| [`hostap-wpa-scan.diff`](../src/patches/hostap-wpa-scan.diff) | hostap | every other scan is of every channel, with the names of the hidden networks (`scan_ssid=1`) | networks on 5 GHz alone, and hidden ones, were never found, though our documents said so |
| [`hostap-wpa-tries.diff`](../src/patches/hostap-wpa-tries.diff) | hostap | the supplicant is started up to 5 times, a second apart | it sets the country as it starts: if the chip did not answer that one command, there was no Wi-Fi until a reboot |
| [`circle-tcpip-why.diff`](../src/patches/circle-tcpip-why.diff) | Circle | the DHCP client counts what it sent, the offers and the refusals, and gives the server's address | the same: a router that gives no address looked like one out of reach |
| [`circle-tcpip-withstand.diff`](../src/patches/circle-tcpip-withstand.diff) | Circle | a SYN that comes twice, a datagram no one listened for, a reader that stopped, and a move to another network while the lease is renewed | a connection reset, a MIDI message not sent, 64 KB kept for good, no address for hours |
| [`resid-tables.diff`](../src/cores/sid/patches/resid-tables.diff) | reSID | the cutoff tables shared by all chips | 16 KB a chip, and the core `sid` has 512 |
| [`resid-render.diff`](../src/cores/sid/patches/resid-render.diff) | reSID | float output at any rate: each wave's mean over the cycles between samples, a filter with no limit on its cutoff, filters started at rest | `SAMPLE_FAST` aliased at -20 dB and held the cutoff at 4 kHz; clocking every cycle costs eight times as much |
| [`resid-notes.diff`](../src/cores/sid/patches/resid-notes.diff) | reSID | attacks that start at once, the envelopes read, notes above 4 kHz | the chip's attack may be 33 ms late |
| [`resid-quick.diff`](../src/cores/sid/patches/resid-quick.diff) | reSID | `render ()` in less time, the same samples: the waves and envelopes by runs, four chips' filters side by side | a whole chip a note cost 6 times a DX7 note |
| [`nimble-stale-answer.diff`](../src/ble/patches/nimble-stale-answer.diff) | NimBLE | **a fix:** an answer to an HCI command that nobody waited for is let go | noise on the serial line left one behind: the next command failed, or the host read through a null pointer (host test `ble`) |
| [`tsf-check.diff`](../src/cores/sampler/patches/tsf-check.diff) | TinySoundFont | **a fix:** a file's tables checked before they are used, regions held inside the samples, compressed samples refused where they cannot be decoded | with a few bytes changed a file made it read and write outside its memory |
| [`tsf-level.diff`](../src/cores/sampler/patches/tsf-level.diff) | TinySoundFont | **a fix:** the attenuation of a region in decibels, and 0.4 of it as FluidSynth has it | it was a tenth of what the format says: quiet layers were as loud as the rest |
| [`tsf-samples.diff`](../src/cores/sampler/patches/tsf-samples.diff) | TinySoundFont | the samples as they are, 16 bits (`TSF_SHORT_SAMPLES`), in memory that the caller gives and fills | half the memory; a file read in steps while the notes go on |
| [`tsf-voices.diff`](../src/cores/sampler/patches/tsf-voices.diff) | TinySoundFont | a voice started for one region (`tsf_voice_start`), and moved as it plays: pitch, cutoff, resonance, gain (`tsf_voice_move`) | the notes, pedals, tunings and curves are ours |
| [`tsf-render.diff`](../src/cores/sampler/patches/tsf-render.diff) | TinySoundFont | gains that go in a line over a block; a cubic through four samples, round the loop too, in place of a line through two | steps every 64 samples were heard in quick envelopes; what is not the sample's is 24 dB lower |
| [`tsf-filter.diff`](../src/cores/sampler/patches/tsf-filter.diff) | TinySoundFont | **a fix:** a voice's filter is a state variable filter, with the same answer | an LFO on the cutoff made the biquad louder than the note, by up to 600,000 times full scale |
| [`tsf-quick.diff`](../src/cores/sampler/patches/tsf-quick.diff) | TinySoundFont | a voice in less time, the same samples: read four and sixteen samples at a time, four voices' filters side by side, powers kept | a voice cost 2 us a block, twice a DX7 note |
| [`tsf-sfz.diff`](../src/cores/sampler/patches/tsf-sfz.diff) | TinySoundFont | what an SFZ region has and a soundfont's has not: its turn, its chance, the group that ends it, a gain up or down, less of the velocity. As generators 200 to 204, which [`sfz.lua`](../src/cores/sampler/lua/sfz.lua) writes | an SFZ file is played as a soundfont made in memory |

## How they are applied

- **Circle, its hostap and circle-stdlib:** [`tools/patches.sh`](../tools/patches.sh) is the one place that puts the diffs on a tree: for the builds
  ([`tools/circle-build.sh`](../tools/circle-build.sh)), the host tests and the host kernel. [`src/patches/series`](../src/patches/series) has their order: they stack, each against the tree with those before it.
  - **To change one:** `tools/patches.sh out` makes a branch `minidexed` in each of the three submodules, with a commit for each diff. Edit, commit (with `--fixup`, then
    `git rebase -i --autosquash minidexed-base`), or add a commit named `circle-NAME: what is so now`. The builds and the tests take the branch, as it is committed, while it is out. `tools/patches.sh in`
    writes the diffs and the series back.
  - **To move to a newer Circle:** `out`, then `git rebase --onto NEW minidexed-base` in it, `git branch -f minidexed-base NEW`, `in`, and the pin in [`tools/submod.sh`](../tools/submod.sh).
  - `circle-build.sh` keeps a stamp of the set applied. When a diff changed, the submodules are reset, all are put on again, and Circle is rebuilt. **Edits there that are in no diff, and not on the branch, are lost then.**
  - **FatFs's `diskio.cpp` is our own,** [`support/diskio.cpp`](../src/support/diskio.cpp): FatFs leaves that file to the application, and Circle's is not linked. A change of theirs to it is taken over by hand.
  - What upstream may take stays a diff of its own, so that it can go by itself.
- **The synth cores** (reSID, TinySoundFont), all in one way: a core's `core.mk` says `$(call upstream,NAME)`, and [`src/cores/apply-patches.sh`](../src/cores/apply-patches.sh)
  puts the diffs of `src/cores/NAME/patches/` on `src/cores/NAME/upstream/` as make starts, before anything is compiled, if that core is built. The host tests (`need_upstream NAME`), the render tool and the
  patch editor's build use the same script, so all play the same engine.
  - **`patches/series` is the one list,** a diff's name in each line, in the order they go on. They stack: each is against the tree with the ones before it.
  - A stamp in the submodule's git directory records the set applied. When a diff changes, or a checkout has taken them off, the submodule is put back as upstream has it, new files too, and all are applied again.
  - **Edits in the submodule are lost then.** Make a change there, then regenerate the diff it belongs to (`git diff` in the submodule, less the diffs before it).
  - TinySoundFont's file has CR LF line ends; the diffs have LF, as all our files, and are applied without regard to that.
- **LuaJIT:** [`src/LuaJIT.mk`](../src/LuaJIT.mk) applies the diff before building the static library, and
  rebuilds when the diff changes.

## The move to Circle 51

On 27 December 2026, over 201 commits of Circle and its new network stack. Where Circle had mended a fault of ours by then, its mending stands and ours went, if our host
test passes with it. **Every guard is still there, in one form or the other.**

| Of ours | Now |
|---|---|
| a 1-byte ACK (`circle-tcp-ack.diff`) | gone: Circle's 0ca09f83 is the same |
| the network: the number of a FIN sent again; the count of losses in a row; the queues' own counts | gone: Circle's |
| the network: the rest of [`circle-tcpip-robust.diff`](../src/patches/circle-tcpip-robust.diff) | made again, fault by fault, by the cases of [`tests/host/tcpip`](../tests/host/tcpip/). The new stack has faults of its own (the diff says which), with cases for three (`small-window`, `late-syn`, `memory`) |
| a HID device asked again after an error | Circle's, up to 50 errors in a row; ours after them, and for the keys held |
| a Pi 1 to 3's first USB device tried again | Circle's, with our limit (not one that refuses, or hangs for 2 s) |
| the Wi-Fi's scan for hidden networks | ours: Circle's has 2.4 GHz and one name |
| an endpoint that halted (xHCI), too few channels (DWC) | ours: Circle's is for transfers that wait, and its channels still end in an assert |
| a computer that sleeps (`usb.gadget`) | Circle does not start its core anew any more; ours removes the MIDI device, or the notes it held would sound on |
| a buffer across 64 KB (xHCI) | in one place, for every driver, where three drivers saw to it and one was missed |
| FatFs's `diskio.cpp` | our own: [`support/diskio.cpp`](../src/support/diskio.cpp). Circle's volumes have an "SD2:" since, which is not used |

**Come with it:** a wake-up that could be lost (`CSynchronizationEvent::Wait`), and a list read after its owner was deleted (`BlockTask`); a router with more than one element in its WPA field,
which was never joined; a hang of a Pi 1 to 3 at a cold start; 8BitDo's and Xbox's wireless pads; FatFs R0.16 patch 2; TCP that keeps what comes out of order and mends losses without waiting.

**Not in it yet** (Circle's `develop`): its own way to know which DMA buffer plays (582eb5f9, 5b605c81), for which a part of [`circle-sound-unstuck.diff`](../src/patches/circle-sound-unstuck.diff) can go;
`SetUserFactory` (774ef775), which is [`circle-usb-factory.diff`](../src/patches/circle-usb-factory.diff); a hub told to the xHCI controller by the command that Linux uses (67264811);
one line for a MIDI port that nobody reads (e2cdb0c6, ca8b8821), for [`circle-usb-gadget.diff`](../src/patches/circle-usb-gadget.diff).

**To look at after a move:** the host tests that compile Circle (`tcpip`, `wpa`, `xhci`, `gadget`, `dmasound`, `fatfs`, `ssd1306`, `hd44780`, `spi5`), QEMU's suites, then the Pi. A merge without a conflict was wrong four times here:
a `continue` that no longer deleted its buffer, and handles that two new functions did not know.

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
- `lj_dispatch_ext_lock` and `_unlock`, which the kernel gives too ([`execmem.cpp`](../src/lua_support/execmem.cpp)), keep interrupts off while LuaJIT changes its dispatch
  table (`lj_dispatch_update`: a trace begins or ends). The watchdog's interrupt sets its hook there: one that came in the middle was lost until the next trace.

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

### `resid-quick.diff`: the same samples in less time

**What:** only how `render ()` works its samples out; each is the same to the bit.

- **The waves by runs** (`clock_mean`, `above`): between two edges a pulse stays, and a saw goes straight on. How many
  samples that is takes one division; only the sample with the edge in it is worked out as before.
- **The envelopes by runs** (`EnvelopeGenerator::clock (out, n, cycles)`): a level stays between two steps of the rate counter,
  and at the sustain level altogether. An oscillator whose envelope is at 0 throughout is only moved on (a noise is still stepped: its register goes on).
- **Synchronized**, all the samples before the next step of an oscillator that synchronizes another go at once.
- **Four chips side by side** (a `render ()` for up to four, with their gains): in a filter each sample waits for the last
  one, about 28 cycles on a Pi 4, whether the processor does that for one chip or for four.

**Tested** ([`tests/host/sid`](../tests/host/sid/)): the runs against a sample at a time, and four chips against each alone, by chance, to the bit. **Offer upstream:** with `resid-render.diff`.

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

### `tsf-quick.diff`: the same samples in less time

**What:** only how a voice is worked out; each sample is the same to the bit.

- **Sixteen samples at a time, or four** (`tsf_cubic_some`), wherever the samples they need lie one after another. What the cubic adds up of
  those is whole numbers and halves, which a float holds without rounding: so it is added up as whole numbers.
  Which products are rounded by themselves is said (`tsf_cubic`), not left to the compiler, as both ways have to agree.
- **Powers are kept** (`tsf_known`): the pitch's, the gain's and an envelope's slope over a block, for as long as they are asked of the same number.

- **Up to four voices at once** (`tsf_voices_render`): in a filter each sample waits for the last one, and the processor for all four.
  They are mixed one after another, as before. The plain way stays for the output modes that this core does not use, and is what the test compares with.

**Tested** ([`tests/host/sampler`](../tests/host/sampler/)): against one sample at a time and one voice at a time, by chance, with loops and ends of every kind.
**Offer upstream:** its README takes no pull requests made with an AI.

## Reporting upstream

None of these has been offered upstream. The user does that: **nothing is sent from here.** Circle's CONTRIBUTING.md takes one pull request at a time that was made with an AI, tried on a real Pi, with a line
`AI-Assisted:`. So it is a queue. All that is listed is still wrong in Circle 51.1.1, and in its `develop` of 8 December 2026 where that is said.

**Circle, in this order:**

1. [`circle-clock-overflow.diff`](../src/patches/circle-clock-overflow.diff): the clock jumps after 95 hours (develop too).
2. [`circle-string-compare.diff`](../src/patches/circle-string-compare.diff): an empty string is equal to any (develop too).
3. [`circle-wlan-default.diff`](../src/patches/circle-wlan-default.diff): a network named "default" (develop too).
4. [`circle-i2c-timeout.diff`](../src/patches/circle-i2c-timeout.diff): the limit on each wait (develop too). Its hold-off of a second may be a policy that suits MiniDexed only.
5. [`circle-emmc-poll.diff`](../src/patches/circle-emmc-poll.diff) (develop too; Linux polls at 10 ms), then [`circle-emmc-retry.diff`](../src/patches/circle-emmc-retry.diff), which has to be made again for develop.
6. The new network stack, one at a time out of [`circle-tcpip-robust.diff`](../src/patches/circle-tcpip-robust.diff): the UDP buffer deleted twice, an acknowledgment of part of a segment, a late SYN's segment size, `Bind`'s lock,
   the memory of a listener that is reset, a segment sent again taken as a measure; then its other asserts that a packet reaches.
   (The six are in develop too.)
7. xHCI's 64 KB boundary, out of [`circle-usb-setup.diff`](../src/patches/circle-usb-setup.diff).
8. [`circle-usb-nak.diff`](../src/patches/circle-usb-nak.diff): data that comes just after a NAK is lost on a Pi 1 to 3 (seen in QEMU, where it is easy to show).

**TinySoundFont:** [`tsf-check.diff`](../src/cores/sampler/patches/tsf-check.diff) and [`tsf-level.diff`](../src/cores/sampler/patches/tsf-level.diff) are fixes for anyone who uses it. Its README takes no pull requests made with an AI.
