# The network

[`net.lua`](../lua/net.lua) decides when to start what, and with which settings. This does it, a step at a time. Builds for a Pi 1 or Zero have none of it.

| File | What |
|---|---|
| [`network`](network.h) | the steps: Wi-Fi or Ethernet up, the address, each service started |
| [`ftpdaemon`](ftpdaemon.h), [`ftpworker`](ftpworker.h) | the FTP server, a worker for each client |
| [`telnet`](telnet.h) | the Lua console over telnet; the commands are [`console.lua`](../lua/console.lua)'s |
| [`applemidi`](applemidi.h) | RTP-MIDI: sessions and packets |
| [`rtpjournal`](rtpjournal.h) | its recovery journal: the note offs that a lost packet had |
| [`udpmidi`](udpmidi.h) | MIDI in plain UDP packets |

The MIDI devices that the two MIDI protocols feed are in [`midi/`](../midi/). mDNS and OSC are Lua ([`mdns.lua`](../lua/mdns.lua), [`osc.lua`](../lua/osc.lua)), over UDP natives. Syslog is
Circle's.

## Before a change

- **Each service is a Circle task on core 0,** in turn with the main loop. It yields while it waits: one that does not
  holds up the notes.
- **Anyone may be at the other end.** Lengths are checked before they are used, waits end, and a client that vanishes gives
  everything back. Scripts from network MIDI are refused unless a setting allows them.
- An upload takes the old file's place only when it is whole.
- FTP and the MIDI protocols came from mt32-pi and keep its style.
- **QEMU carries little of it.** The host tests `tcpip`, `applemidi` and `rtpjournal` run this code against bad clients, and
  [`tests/hw/netstorm.py`](../../tests/hw/netstorm.py) does it on a Pi. Our changes to Circle's network: [`notes/upstream_patches.md`](../../notes/upstream_patches.md#circle).
