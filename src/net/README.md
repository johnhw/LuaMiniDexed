# The network

[`net.lua`](../lua/net.lua) decides when to start what, and with which settings. This does it, a step at a time. Builds for a Pi 1 or Zero have none of it.

| File | What |
|---|---|
| [`network`](network.h) | the steps: Wi-Fi or Ethernet up, the address, each service started |
| [`ftpdaemon`](ftpdaemon.h), [`ftpworker`](ftpworker.h) | the FTP server, a worker for each client |
| [`telnet`](telnet.h) | the Lua console over telnet; the commands are [`commands.lua`](../lua/commands.lua)'s |
| [`applemidi`](applemidi.h) | RTP-MIDI: sessions and packets |
| [`rtpjournal`](rtpjournal.h) | its recovery journal: the note offs that a lost packet had |
| [`udpmidi`](udpmidi.h) | MIDI in plain UDP packets |
| [`webmidi`](webmidi.h), [`websocket`](websocket.h) | MIDI for a page in a browser, and the protocol that it can open a connection by |
| [`openport.h`](openport.h) | a service's socket, opened before its task is made |
| [`netmidi.h`](netmidi.h) | who takes what these three receive |

The MIDI devices that the MIDI protocols feed are in [`midi/`](../midi/). mDNS and OSC are Lua ([`mdns.lua`](../lua/mdns.lua), [`osc.lua`](../lua/osc.lua)), over UDP natives. Syslog is
Circle's.

## Before a change

- **Each service is a Circle task on core 0,** in turn with the main loop. It yields while it waits: one that does not
  holds up the notes.
- **Anyone may be at the other end.** Lengths are checked before they are used, waits end, and a client that vanishes gives
  everything back. Scripts from network MIDI are refused unless a setting allows them.
- **The local network is trusted, the Internet is not reached.** With `network.local_only` (on) a packet to or from an
  address beyond our subnet is dropped in Circle's IP layer
  ([`circle-tcpip-subnet.diff`](../patches/circle-tcpip-subnet.diff)), so no service or script checks it again.
  What a service offers to the local network is its setting's to say, and FTP and telnet stay unencrypted.
- **Nothing here makes a connection** but FTP in active mode, and that one only back to its client.
  Scripts have UDP and no TCP. The Pi forwards nothing between hosts, and has no IPv6.
- An upload takes the old file's place only when it is whole.
- FTP and the MIDI protocols came from mt32-pi and keep its style.
- **QEMU carries little of it.** The host tests `tcpip`, `applemidi` and `rtpjournal` run this code against bad clients, and
  [`tests/hw/netstorm.py`](../../tests/hw/netstorm.py) does it on a Pi. Our changes to Circle's network: [`notes/upstream_patches.md`](../../notes/upstream_patches.md#circle).
