-- Test of the network's faults the fifth bug hunt found (24 December 2026)
-- that a unit without a network can show: run with the console command
-- "test hunt5-net". (The rest: tests/host/tcpip, tests/host/net.sh, mdns.sh.)
--
--   natives        a UDP socket asked for before the network has started is
--                  refused (it halted the Pi)
--   publish        a service published then waits for the network (a script's
--                  top level runs before it), and is taken back by unpublish

local N = require "native"
local mdns = require "mdns"
local hash = require "tests.hash"

local M = {}

function M.run(log)
  local h = hash.new()
  local failed, count = 0, 0
  local function check(cond, what)
    count = count + 1
    h:add(what .. (cond and " ok" or " FAILED"))
    if not cond then
      failed = failed + 1
      log("FAILED " .. what)
    end
  end

  check(N.md_net_state() == 0, "no network")
  local handle = N.md_udp_open(5353)
  check(handle == -1, "md_udp_open: refused")
  check(N.md_udp_join(handle, 224 + 251 * 0x1000000) == 0, "md_udp_join: refused")
  check(N.md_udp_join(0, 224 + 251 * 0x1000000) == 0, "md_udp_join: no such socket")

  check(mdns.publish("hunt5", "_http._tcp", 80, "path=/") == true, "publish: waits")
  local ok, why = mdns.probe("hunt5")
  check(ok == nil and type(why) == "string", "probe: refused, and why")
  check(pcall(mdns.poll) and pcall(mdns.unpublish, "hunt5") and pcall(mdns.goodbye), "poll, unpublish, goodbye: nothing to send")

  log(("%d checks, %d failed"):format(count, failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
