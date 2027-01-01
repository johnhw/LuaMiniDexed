-- prepare.lua: what a synth core's voices only name, and that takes long to have ready (a
-- soundfont). It is got ready in steps, one a pass of the main loop, while the TG plays on
-- with the sound it had; TGs that name the same share it (synthcore.lua; why it is so:
-- notes/core-design.md, "What takes long is prepared first").
--
--   local p = prepare.new(what, kind, ready, say, failed)
--     what     a name for messages ("Soundfont")
--     kind     the core's functions (its module code, lists.NAME):
--                open(name)  -> n, a number for it (from 1); or nil, why, and true if it is
--                               memory that is missing
--                step(n)     -> how much is done, 0 to 1 (1: ready); or nil, why, and the same
--                close(n)    -> true: it is gone; false: a note still sounds with it
--                keep        ms one that nobody wants is kept, if not M.Keep
--     ready    fn(tg): what that TG wants is ready, or there is no getting it
--     say      fn(line 1, 2, 3, ms): how far a load is, for the display: "Wave", "Strings", "45%"
--     failed   fn(title), if given: one could not be had
--   p.want(key, tg, name)  -> n if it is ready, 0 if it cannot be had; nil: ready(tg) comes
--                     later. key: who wants it, one name at a time. "" is no name: 0
--   p.tick()          one step
--   prepare.result(n, why)   what a native gave, as open or step returns it: n; or, if it is below
--                     0, nil, the text of the native why, and true for -2 (memory)
--   p.state(name)     "waiting", "loading", "ready" or "failed", how much is done, and why not
--
-- A name may have more after a line's end, which is not shown (what is made of a file, and how).
-- A file that fails is said once, in Problems, and tried again when it is next asked for.

local fault = require "fault"

local M = {}
local drops = {}                -- each synth's way to give up a sound that nobody wants

M.Settle = 250          -- ms a name stays wanted before it is opened: a knob goes past many
M.Keep = 60000          -- ms one that nobody wants is kept, for who comes back to it; less if
                        -- another needs the memory
M.ShowAfter = 400       -- ms after which a load shows how far it is, and how often

local function shown_name(it) return it.name:match("^[^\n]*") end
-- ... and as the display has it: a computed one ("/strings"), a folder ("samples/808/"), a file without its folder
local function title_of(it)
  local name = shown_name(it)
  if name:sub(1, 1) == "/" then return (name:sub(2):gsub("_", " "):gsub("^%l", string.upper)) end
  return (name:match("([^/]+)/?$") or name):gsub("%.%w+$", ""):gsub("_", " ")
end
local function now() return fault.clock() / 1000 end

function M.result(n, why)
  if n >= 0 then return n end
  return nil, require("ffi").string(why()), n == -2
end

function M.new(what, kind, ready, say, failed)
  local P = {}
  local items, wanted = {}, {}          -- [name] = { name, state, n, since, done, why }; [key] = { tg, name }
  local loading

  -- fn(...), an error of its being a failure like any other
  local function ask(fn, ...)
    local ok, a, b, c = fault.call(what, fn, ...)
    if not ok then return nil, "an error (see the log)" end
    return a, b, c
  end
  local function wants(name)
    for _, w in pairs(wanted) do if w.name == name then return true end end
    return false
  end
  local function tell(name)
    local tgs = {}
    for _, w in pairs(wanted) do if w.name == name then tgs[w.tg] = true end end
    for tg in pairs(tgs) do ready(tg) end
  end
  local function ended(it, state, why)
    it.state, it.since, it.why = state, now(), why
    if loading == it then loading = nil end
    if why then
      fault.warn(what, ("%s: %s"):format(shown_name(it), why))
      if failed then failed(title_of(it)) end
    end
    tell(it.name)
  end
  -- One that nobody wants given up: true if there was one that could be
  local function drop(older_than)
    for name, it in pairs(items) do
      if it.state == "ready" and not wants(name) and now() - it.since >= older_than and ask(kind.close, it.n) then
        items[name] = nil
        return true
      end
    end
    return false
  end
  drops[#drops + 1] = drop
  local function drop_any()             -- (another synth's too: they share the memory)
    if drop(0) then return true end
    for _, other in ipairs(drops) do if other(0) then return true end end
    return false
  end

  function P.want(key, tg, name)
    local before = wanted[key]
    if before and before.name ~= name then
      local it = items[before.name]
      if it then it.since = now() end   -- (from now nobody may want it)
    end
    if name == "" then
      wanted[key] = nil
      return 0
    end
    wanted[key] = { tg = tg, name = name }
    local it = items[name]
    if it and it.state == "failed" and not (before and before.name == name) then it = nil end
    if not it then
      it = { name = name, state = "waiting", since = now(), done = 0 }
      items[name] = it
    end
    return it.state == "ready" and it.n or it.state == "failed" and 0 or nil
  end

  function P.state(name)
    local it = items[name]
    if it then return it.state, it.done, it.why end
  end

  local function show(it)
    if now() - it.shown < M.ShowAfter then return end
    it.shown = now()
    say(what, title_of(it), ("%d%%"):format(it.done * 100), 2 * M.ShowAfter)
  end

  function P.tick()
    local it = loading
    if it and not wants(it.name) then           -- (passed over: another is wanted by now)
      if ask(kind.close, it.n) then items[it.name], loading = nil, nil end
      return
    end
    if it then
      local done, why, memory = ask(kind.step, it.n)
      if not done then
        ask(kind.close, it.n)
        if memory and drop_any() then           -- (again, with what that gave back)
          it.state, loading = "waiting", nil
          return
        end
        return ended(it, "failed", why)
      end
      it.done = done
      if done >= 1 then return ended(it, "ready") end
      return show(it)
    end
    for name, x in pairs(items) do              -- (the one asked for first)
      if x.state == "waiting" then
        if not wants(name) then items[name] = nil
        elseif now() - x.since >= M.Settle and (not it or x.since < it.since) then it = x end
      end
    end
    if not it then
      drop(kind.keep or M.Keep)
      return
    end
    local n, why, memory = ask(kind.open, it.name)
    if not n then
      if memory and drop_any() then return end
      return ended(it, "failed", why)
    end
    it.n, it.state, it.shown, loading = n, "loading", now(), it
  end

  return P
end

return M
