-- genlib.lua: what the generators share (generate.lua). Plain Lua, run by the host LuaJIT.
local M = { check = false, stale = {} }

function M.read(path)
  local f = assert(io.open(M.repo .. "/" .. path, "rb"))
  local text = f:read("*a"):gsub("\r\n", "\n")
  f:close()
  return text
end

-- A made file: written if it is not so already; or (M.check) only said to be stale. binary: no text, whose line ends may vary
function M.write(path, text, binary)
  local f = io.open(M.repo .. "/" .. path, "rb")
  local old = f and f:read("*a")
  if f then f:close() end
  if old and not binary then old = old:gsub("\r\n", "\n") end
  if old == text then return end
  M.stale[#M.stale + 1] = path
  if M.check then return end
  f = assert(io.open(M.repo .. "/" .. path, "wb"))
  f:write(text)
  f:close()
end

-- What a program prints; an error if it fails
function M.output(command)
  local p = assert(io.popen(("cd '%s' && %s && echo ok:"):format(M.repo, command)))
  local text = p:read("*a")
  p:close()
  return (assert(text:match("^(.*)ok:\n$"), "failed: " .. command))
end

-- "a, \"b, c\", 0" as { "a", "\"b, c\"", "0" }
function M.fields(s)
  local out, at = {}, 1
  while at <= #s do
    local a, b = s:match('^%s*()""()', at)
    if not a then a, b = s:match('^%s*()".-[^\\]"()', at) end
    if not a then a, b = s:match("^%s*()[^,]*()", at) end
    out[#out + 1] = s:sub(a, b - 1):match("^(.-)%s*$")
    at = assert(s:match("^%s*,()", b) or s:match("^%s*$", b) and #s + 1, "not understood: " .. s)
  end
  return out
end

-- The rows of an X-macro in C++ text: #define NAME(X) X (a, b) X (c, d): their fields. xs: its letters
function M.rows(text, name, xs)
  local body = assert(text:match("#define " .. name .. "%([%w, ]+%)([^\n]*\n.-[^\\\n])\n"), "no " .. name)
  local out = {}
  for line in body:gsub("/%*.-%*/", ""):gmatch("[^\n]+") do
    local x, row = line:match("^%s*([" .. (xs or "X") .. "])%s*(%b())")
    if x then out[#out + 1] = M.fields(row:sub(2, -2)) out[#out].kind = x
    else assert(line:match("^[%s\\]*$"), name .. ": not understood: " .. line) end
  end
  return out
end

return M
