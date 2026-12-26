-- complete.lua: what a line of Lua being typed may go on with (Tab in the
-- screen's Lua consoles, screenconsole.lua): the names of modules, their
-- functions and fields, as they are now; and in a string, the names the
-- function called takes: a TG's settings, every target, the settings, the
-- actions, the OSC addresses.
--
--   complete.at(text, env)   text: the line up to the cursor; env: the
--           globals it would run with. Returns { from, names, ending, hint }:
--           from   the characters before the word completed
--           names  what the word may be, sorted (a dotted name up to its
--                  next dot; none: {})
--           ending(name)   what comes after it once it is the only one: "("
--                  after a function, the quote after a string's
--           hint   the function called and its parameters
--                  ("synth.set(tg, path, v)"), or nil
--   complete.common(names)   what all of them begin with
--   complete.Strings[function's name] = kind   the strings a function takes,
--           by the name typed; a kind is one of complete.Lists' (default "target")
--   complete.Lists[kind](word)   -> the names (a list), what parts them
--   complete.Fields[function's name]()   -> the fields of the table it takes
--
-- Case is not looked at: "synth.VO" finds synth.voice_name.

local actions = require "actions"
local config = require "config"
local console = require "console"
local cores = require "cores"
local hooks = require "hooks"
local perffile = require "perffile"
local remote = require "remote"
local send = require "send"
local targets = require "targets"
local native = require "native"

local M = {}

---------------------------------------------------------------------------
-- The names strings may have

-- Every target but the settings: { path without its TG, per_tg, of, choices,
-- list (one that may grow, a script's waves: its name, and its core) }. From
-- the description programs ask for over MIDI (remote.lua): the voice's
-- parameters, the TG's settings, the effects'. Made at the first use
local rows
local function all_rows()
  if rows then return rows end
  rows = {}
  for _, g in ipairs(remote.groups()) do
    local core = g.synth and cores.by[g.synth] or cores.first
    local prefix, per_tg = g.prefix:gsub("^tg{tg}%.", "")
    for n = 1, prefix:find("{n}", 1, true) and g.count or 1 do
      for _, row in ipairs(g.rows) do
        rows[#rows + 1] = { (prefix:gsub("{n}", n)) .. row.path, per_tg = per_tg > 0, of = g.of,
                            choices = row.choices, list = row.list, core = core }
      end
    end
  end
  for name in pairs(targets.Controls) do rows[#rows + 1] = { name, per_tg = true, of = "control" } end
  return rows
end

-- The rows as names: per_tg's after tg ("tg1." or ""), the others too if all
local function target_names(tg, all)
  local out = {}
  for _, row in ipairs(all_rows()) do
    if row.of ~= "mod" or row[1]:find("^macro%d+$") then        -- (the matrix's own are no targets)
      if row.per_tg then out[#out + 1] = tg .. row[1]
      elseif all then out[#out + 1] = row[1] end
    end
  end
  return out
end

local function tg_names(form)
  local out = {}
  for tg = 1, native.md_tg_count() do out[tg] = form:format(tg) end
  return out
end
local function append(to, list)
  for _, v in ipairs(list) do to[#to + 1] = v end
  return to
end

M.Lists = {
  tg = function()
    local out = {}
    for path in pairs(perffile.by_path) do out[#out + 1] = path end
    return out, "."
  end,
  voice = function()
    local out = {}
    for _, row in ipairs(all_rows()) do
      if row.of == "voice" then out[#out + 1] = (row[1]:gsub("^voice%.", "")) end
    end
    return out, "."
  end,
  target = function(word)
    local tg = word:lower():match("^tg%d+%.") or word:lower():match("^all%.")
    if tg then return target_names(tg), "." end
    local out = target_names("", true)
    out[#out + 1] = "all."
    -- (64 of them only once asked for)
    if word:lower():find("^tg%d*$") then append(out, tg_names("tg%d.")) end
    return out, "."
  end,
  config = function()
    local out = {}
    for _, row in ipairs(config.schema) do out[#out + 1] = row[1] end
    return out, "."
  end,
  action = function() return actions.list(), nil end,
  hook = function()
    local out = {}
    for name in pairs(hooks.Points) do out[#out + 1] = name end
    return out, "."
  end,
  module = function()
    local out = {}
    for name in pairs(package.loaded) do out[#out + 1] = name end
    return out, "."
  end,
  osc = function(word)
    local tg = word:lower():match("^/tg/?%d+/") or word:lower():match("^/tg/all/")
    if tg then
      local out = target_names("")
      for i, name in ipairs(out) do out[i] = tg .. name:gsub("%.", "/") end
      return out, "/"
    end
    local out = tg_names("/tg%d/")
    append(out, { "/midi/note", "/midi/note_off", "/midi/cc", "/midi/program", "/midi/bend",
                  "/midi/aftertouch", "/midi/poly_aftertouch", "/midi/raw",
                  "/tempo/bpm", "/tempo/start", "/tempo/stop", "/tempo/continue" })
    for _, name in ipairs(target_names("", true)) do out[#out + 1] = "/param/" .. name:gsub("%.", "/") end
    for _, name in ipairs(actions.list()) do out[#out + 1] = "/action/" .. name end
    return out, "/"
  end,
}

M.Strings = {
  ["synth.set"] = "tg", ["synth.get"] = "tg",
  ["synth.voice_set"] = "voice", ["synth.voice_get"] = "voice",
  ["config.get"] = "config", ["config.set"] = "config", ["config.default"] = "config",
  ["config.on_change"] = "config",
  ["actions.run"] = "action", ["hooks.on"] = "hook", ["require"] = "module",
  ["send_osc"] = "osc", ["send.osc"] = "osc", ["osc.run"] = "osc",
}

M.Fields = {
  ["send_midi"] = function() return send.Fields end,
  ["send.midi"] = function() return send.Fields end,
}

-- The values of what a string before it named ("lowpass"), or nil
local function values_of(kind, path)
  if kind == "config" then
    for _, row in ipairs(config.schema) do
      if row[1] == path then return row.choices end
    end
    return nil
  end
  if kind == "osc" then
    path = path:gsub("^/tg/?%w+/", ""):gsub("^/param/", ""):gsub("/", ".")
  end
  path = path:gsub("^tg%d+%.", ""):gsub("^all%.", "")
  for _, row in ipairs(all_rows()) do
    if row[1] == path or kind == "voice" and row[1] == "voice." .. path then
      return row.choices or row.list and row.core.names(row.list)
    end
  end
end

---------------------------------------------------------------------------
-- The line

-- Where the text ends: the calls and tables still open, the innermost last
-- ({ name: what is called, open: "(", "{" or "[", at: the characters up to
-- it, strings: those in it so far }), and the string still open: its quote
-- and the characters up to it (nil: none); nil in a comment
local function scan(text)
  local stack = { { strings = {} } }
  local i, n = 1, #text
  while i <= n do
    local c = text:sub(i, i)
    if c == '"' or c == "'" then
      local from = i
      i = i + 1
      while i <= n and text:sub(i, i) ~= c do
        i = i + (text:sub(i, i) == "\\" and 2 or 1)
      end
      if i > n then return stack, c, from end
      local s = stack[#stack].strings
      s[#s + 1] = text:sub(from + 1, i - 1)
    elseif c == "(" or c == "{" or c == "[" then
      local before = text:sub(1, i - 1)
      local name = before:match("([%a_][%w_%.:]*)%s*$")
      if not name and c == "{" and before:find("%(%s*$") then name = stack[#stack].name end  -- f({
      stack[#stack + 1] = { name = name, open = c, at = i, strings = {} }
    elseif c == ")" or c == "}" or c == "]" then
      if #stack > 1 then stack[#stack] = nil end
    elseif c == "-" and text:sub(i, i + 1) == "--" then
      return nil
    end
    i = i + 1
  end
  return stack
end

local function index(t, k) return t[k] end

-- What a chain of names ("synth.set", "ed:key") is, or nil
local function value(chain, env)
  local v = env
  for name in chain:gmatch("[^%.:]+") do
    if type(v) == "string" then v = string end
    if type(v) ~= "table" then return nil end
    local ok, x = pcall(index, v, name)
    if not ok or x == nil then return nil end
    v = x
  end
  return v
end

-- The names in a table, and in those it looks further in
local function names_in(t, out)
  for _ = 1, 4 do
    if type(t) == "string" then t = string end
    if type(t) ~= "table" then break end
    for k in pairs(t) do
      if type(k) == "string" and k:find("^[%a_][%w_]*$") then out[k] = true end
    end
    local meta = debug.getmetatable(t)
    t = type(meta) == "table" and rawget(meta, "__index") or nil
  end
  return out
end

-- "synth.set(tg, path, v)": a function in Lua and its parameters
local function signature(name, env)
  local fn = name and value(name, env)
  if type(fn) ~= "function" then return nil end
  local info, params = debug.getinfo(fn, "Su"), {}
  if info.what == "C" then return nil end
  for i = 1, info.nparams or 0 do params[i] = debug.getlocal(fn, i) or "?" end
  if name:find(":", 1, true) then table.remove(params, 1) end   -- (self)
  if info.isvararg then params[#params + 1] = "..." end
  return ("%s(%s)"):format(name, table.concat(params, ", "))
end

-- Those of the list (or set) that go on from word, each up to the next sep
local function matching(list, word, sep)
  local found, out = {}, {}
  local lower, n = word:lower(), #word
  local function try(name)
    if name:sub(1, n):lower() ~= lower then return end
    local at = sep and name:find(sep, n + 1, true)
    if at then name = name:sub(1, at) end
    if not found[name] then
      found[name] = true
      out[#out + 1] = name
    end
  end
  if list[1] then for _, name in ipairs(list) do try(tostring(name)) end
  else for name in pairs(list) do try(name) end end
  table.sort(out)
  return out
end

local function nothing() return "" end

local function in_string(text, stack, quote, from, env)
  local call = stack[#stack]
  local word = text:sub(from + 1)
  local kind = M.Strings[call.name or ""] or "target"
  local list, sep
  if call.strings[1] and kind ~= "action" then list = values_of(kind, call.strings[1])
  else list, sep = M.Lists[kind](word) end
  return { from = from, names = list and matching(list, word, sep) or {},
           ending = function(name) return sep and name:sub(-1) == sep and "" or quote end,
           hint = signature(call.name, env) }
end

function M.at(text, env)
  if text:sub(1, 1) == ":" then         -- (a console command)
    local word = text:match("^:%s*(%S*)$")
    return { from = #text - #(word or ""), names = word and matching(console.names(), word) or {},
             ending = function() return " " end }
  end
  local stack, quote, from = scan(text)
  if not stack then return { from = #text, names = {}, ending = nothing } end
  if quote then return in_string(text, stack, quote, from, env) end
  local call = stack[#stack]
  local hint = signature(call.name, env)
  local chain = text:match("[%w_%.:]*$")
  local before = text:sub(1, #text - #chain)
  -- a field of the table a function takes
  local fields = call.open == "{" and M.Fields[call.name or ""]
  if fields and before:find("[{,]%s*$") and not chain:find("[%.:]") then
    return { from = #before, names = matching(fields(), chain), hint = hint,
             ending = function() return "=" end }
  end
  if chain == "" and call.open == "(" or chain:find("^[%d%.:]") then
    return { from = #text, names = {}, ending = nothing, hint = hint }
  end
  local head, sep, word = chain:match("^(.*)([%.:])([%w_]*)$")
  local holder = env
  if head then holder = value(head, env) else word = chain end
  local set = {}
  if head then
    names_in(holder, set)
  else
    names_in(env, set)
    names_in(_G, set)
    names_in(package.loaded, set)
  end
  local function kind(name)
    local ok, v = pcall(index, type(holder) == "string" and string or holder, name)
    return ok and type(v) or nil
  end
  if sep == ":" then
    for name in pairs(set) do if kind(name) ~= "function" then set[name] = nil end end
  end
  return { from = #text - #word, names = matching(set, word), hint = hint,
           ending = function(name) return kind(name) == "function" and "(" or "" end }
end

function M.common(names)
  local s = names[1] or ""
  for _, name in ipairs(names) do
    local n = 0
    while n < #s and s:byte(n + 1) == name:byte(n + 1) do n = n + 1 end
    s = s:sub(1, n)
  end
  return s
end

return M
