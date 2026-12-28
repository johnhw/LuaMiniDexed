#!/usr/bin/env python3
"""docker/test-mdns.py: mdx find and mdx's names (TARGET) against what a MiniDexed sends, by hand (docker/README.md).

The packets are lua/mdns.lua's own (its announcement of the telnet service, and its answer for its name), made by the
host LuaJIT with the natives stubbed; a responder here sends them on this computer's mDNS group as mdns.lua would:
the answer when its name is asked for, the announcement unasked. Needs a host LuaJIT (tests/host/luajit.sh) and a
network that loops multicast back (any Linux). Exit status 0 if mdx found it both ways.
"""
import importlib.util, os, socket, struct, subprocess, sys, threading, time

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(HERE)
GEN = r'''
local Repo = arg[1]
package.path = Repo .. "/src/lua/?.lua"
local native = { md_net_ip = function() return 0 end }
package.preload.native = function() return native end
package.preload.sched = function() return { own = { now = function() return 0 end, every = function() return {} end } } end
package.preload.fault = function() return { call = function(_, fn, ...) return true, fn(...) end } end
package.preload.trace = function() return { write = function() end } end
package.preload.hooks = function() return { owner_now = function() end, on_release = function() end } end
package.preload.util = function()
  local log = setmetatable({ warn = function() end }, { __call = function() end })
  return { logger = function() return log end }
end
local mdns = require "mdns"
local ip = 127 + 0 * 0x100 + 0 * 0x10000 + 1 * 0x1000000          -- (as the natives have it: 127.0.0.1)
local function hex(s) return (s:gsub(".", function(c) return ("%02x"):format(c:byte()) end)) end
print(hex(mdns.address("MiniDexed-test", ip)))
print(hex(mdns.announcement({ name = "MiniDexed-test", type = "_telnet._tcp", port = 23, text = "app=MiniDexed" },
  "MiniDexed-test", ip)))
'''


def main():
    luajit = subprocess.run(["bash", "-c", f". {REPO}/tests/host/luajit.sh && echo $LUAJIT"], capture_output=True,
                            text=True).stdout.strip()
    if not luajit:
        print("test-mdns: no host LuaJIT (tests/host/luajit.sh)")
        return 77
    import tempfile
    with tempfile.NamedTemporaryFile("w", suffix=".lua") as f:
        f.write(GEN)
        f.flush()
        gen = subprocess.run([luajit, f.name, REPO], capture_output=True, text=True)
    if gen.returncode:
        print("test-mdns: mdns.lua did not make its packets:\n" + gen.stderr)
        return 1
    lines = gen.stdout.split()
    address, announcement = bytes.fromhex(lines[0]), bytes.fromhex(lines[1])

    spec = importlib.util.spec_from_file_location("mdx", os.path.join(HERE, "mdx.py"))
    mdx = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mdx)

    stop = threading.Event()

    def responder():
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM, socket.IPPROTO_UDP)
        s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEPORT, 1)
        s.bind(("", 5353))
        s.setsockopt(socket.IPPROTO_IP, socket.IP_ADD_MEMBERSHIP, socket.inet_aton("224.0.0.251") + socket.inet_aton("0.0.0.0"))
        s.settimeout(0.2)
        next_announce = time.time() + 1
        while not stop.is_set():
            if time.time() >= next_announce:
                s.sendto(announcement, ("224.0.0.251", 5353))
                next_announce = time.time() + 2
            try:
                data, _ = s.recvfrom(9000)
            except socket.timeout:
                continue
            if not data[2] & 0x80 and b"\x0eminidexed-test\x05local" in data.lower():
                s.sendto(address, ("224.0.0.251", 5353))
    t = threading.Thread(target=responder, daemon=True)
    t.start()
    time.sleep(0.3)
    failed = 0
    found = mdx.find_pis(wait=3)
    ok = any(n.lower().startswith("minidexed-test") for n in found.values())
    print(("ok  " if ok else "FAIL"), "mdx find heard the announcement:", found)
    failed += not ok
    try:
        ip = mdx.resolve("MiniDexed-test")
    except SystemExit:
        ip = None
    print(("ok  " if ip else "FAIL"), "mdx resolved MiniDexed-test (asked by name):", ip)
    failed += not ip
    stop.set()
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
