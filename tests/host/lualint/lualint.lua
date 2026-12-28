-- lualint.lua: see lualint-test.sh.
--
--   luajit lualint.lua FILE...         a line for each mistake; status 1 if there is one
--   luajit lualint.lua --self FILE     FILE's mistakes must be those its "--!" comments name, no more
--
-- A file that means a global says so in a comment: "lualint: globals NAME...".
--
-- Four checks of a file, each of a kind that no test finds unless it runs that very line, and none of which guesses:
--
--   global    a name that no local, and no global of Lua's or ours, has: a misspelling, or a local function
--             used above its definition. From the bytecode, so scopes are right. And any global set.
--   native    a name md_... that src/lua_support/luaapi.h and the cores do not have
--   member    MODULE.name, MODULE a local that holds require "MODULE", where the module's own code
--             never has that word
--   format    ("..."):format(...) and log(...), log.warn(...), log.error(...) with a string of its own: as many
--             values as it wants (a call or ... last may give any number)
--
-- And one of the whole (reach): what all the rest stands on, the settings, the synth cores and the display, requires
-- nothing of the instrument itself, however indirectly (notes/architecture.md, How the Lua modules hang together)

local bc = require "jit.bc"

-- Lua's, and those MiniDexed adds (luaengine.cpp, luaapi.cpp)
local Known = {}
for name in ([[_G _VERSION arg assert bit collectgarbage coroutine debug dofile error ffi getfenv getmetatable io
  ipairs jit load loadfile loadstring math module newproxy next os package pairs pcall print rawequal rawget rawlen rawset
  require select setfenv setmetatable string table tonumber tostring type unpack xpcall
  MINIDEXED_SAFE MINIDEXED_START SYNTH_CORE _NATIVE]]):gmatch("%S+") do Known[name] = true end

local function read(path)
  local f = io.open(path, "rb")
  local text = f and f:read("*a")
  if f then f:close() end
  return text
end

---------------------------------------------------------------------------
-- A file as tokens: { kind =, text =, line = }; kind: "name", "string" (text: what is in it), "number", or the
-- sign itself. Comments are left out

local function tokens(src)
  local list, i, line = {}, 1, 1
  local function add(kind, text) list[#list + 1] = { kind = kind, text = text, line = line } end
  local function lines(s) for _ in s:gmatch("\n") do line = line + 1 end end
  while i <= #src do
    local c = src:sub(i, i)
    local long = src:match("^%-?%-?%[(=*)%[", i)
    local comment = src:sub(i, i + 1) == "--"
    if c:find("%s") then
      local s = src:match("^%s+", i)
      lines(s)
      i = i + #s
    elseif long and (c == "[" or comment and src:find("^%-%-%[=*%[", i)) then
      local from = src:find("[", i, true) + #long + 2
      local at, to = src:find("]" .. long .. "]", from, true)
      at, to = at or #src + 1, to or #src
      local s = src:sub(from, at - 1)
      if not comment then add("string", s) end
      lines(s)
      i = to + 1
    elseif comment then
      i = src:find("\n", i, true) or #src + 1
    elseif c == '"' or c == "'" then
      local j = i + 1
      while j <= #src and src:sub(j, j) ~= c do j = j + (src:sub(j, j) == "\\" and 2 or 1) end
      add("string", src:sub(i + 1, j - 1))
      lines(src:sub(i, j))
      i = j + 1
    elseif c:find("[%a_]") then
      local s = src:match("^[%w_]+", i)
      add("name", s)
      i = i + #s
    elseif c:find("%d") or c == "." and src:find("^%.%d", i) then
      local s = src:match("^0[xX][%x%.]+[uUlL]*", i) or src:match("^[%d%.]+[eE][%+%-]?%d+", i) or src:match("^[%d%.]+[uUlLi]*", i)
      add("number", s)
      i = i + #s
    else
      local s = src:match("^%.%.%.", i) or src:match("^%.%.", i) or src:match("^[=~<>]=", i) or c
      add(s, s)
      i = i + #s
    end
  end
  return list
end

---------------------------------------------------------------------------
-- What there is

local natives = {}
do
  local p = io.popen("ls src/lua_support/*.h src/cores/*/*.h")
  for path in p:lines() do
    for name in read(path):gmatch("%f[%w_]md_[%w_]+") do natives[name] = true end
  end
  p:close()
end

-- [module] = the words of its code; false: none of ours
local words = { native = false }        -- (its members are the natives: looked at apart)
local function words_of(module)
  if words[module] == nil then
    local path = module:gsub("%.", "/") .. ".lua"
    local src = read("src/lua/" .. path) or module:match("^tests%.") and read("tests/lua/" .. path:sub(7))
    -- (what a module takes over from another, or makes its members of, is not in its own words)
    -- (menu/text.lua adds to menu's)
    local more = src and io.popen(("cat src/lua/%s/*.lua 2>/dev/null"):format((module:gsub("%.", "/"))))
    if more then
      src = src .. "\n" .. more:read("*a")
      more:close()
    end
    if not src or src:find("setmetatable%(M,") or src:find("return require") or src:find("^return ") then
      words[module] = false
    else
      local set = {}
      for _, t in ipairs(tokens(src)) do
        if t.kind == "name" then set[t.text] = true
        elseif t.kind == "string" then for w in t.text:gmatch("[%a_][%w_]*") do set[w] = true end end
      end
      words[module] = set
    end
  end
  return words[module]
end

-- How many values a format wants
local function wanted(text)
  local n = 0
  for spec in text:gsub("%%%%", ""):gmatch("%%[%-%+ #0]*%d*%.?%d*(%a)") do
    if spec then n = n + 1 end
  end
  return n
end

---------------------------------------------------------------------------

local function lint(path, say)
  local src = read(path)
  if not src then return say(0, "cannot be read") end
  src = src:gsub("^#[^\n]*", "")
  local chunk, err = loadstring(src, "=" .. path)
  if not chunk then return say(0, err) end

  -- Globals, by the bytecode: "0003 ... GGET 0 0 ; "name"", under "-- BYTECODE -- file:first-last"
  local lines, uses, own = nil, {}, {}
  bc.dump(chunk, { write = function(_, s) lines = (lines or "") .. s end, flush = function() end, close = function() end }, true)
  for line, op, name in (lines or ""):gmatch("[^\n]*%[?(%d*)%]? *(G[SG]ET)[^\n]-; \"([%w_]+)\"") do
    uses[#uses + 1] = { op = op, name = name, line = tonumber(line) or 0 }
  end

  local list = tokens(src)
  -- (the bytecode's lines are the functions': the token has the line)
  local at = {}
  for i, t in ipairs(list) do
    local before = list[i - 1] and list[i - 1].kind
    local after = list[i + 1] and list[i + 1].kind
    if t.kind == "name" and before ~= "." and before ~= ":" and not (after == "=" and (before == "{" or before == ",")) then
      at[t.text] = at[t.text] or {}
      at[t.text][#at[t.text] + 1] = i
    end
  end
  for _, u in ipairs(uses) do if u.op == "GSET" then own[u.name] = true end end
  local told = {}               -- (once a name; and never those that are meant)
  for names in src:gmatch("lualint: globals ([%w_ ]*)") do
    for name in names:gmatch("[%w_]+") do told[name] = true end
  end
  for _, u in ipairs(uses) do
    local set = u.op == "GSET"
    if (set or not Known[u.name] and not own[u.name]) and not told[u.name] then
      told[u.name] = true
      local line
      for _, at_i in ipairs(at[u.name] or {}) do
        local sign = list[at_i + 1] and list[at_i + 1].kind
        line = line or list[at_i].line
        if set and (sign == "=" or sign == ",") then line = list[at_i].line break end
      end
      say(line or 0, (set and "global set: " or "global: ") .. u.name)
    end
  end

  -- Modules' members, natives, formats
  local modules = {}            -- [local name] = module, or false: declared otherwise as well
  for i, t in ipairs(list) do
    if t.text == "local" and t.kind == "name" then
      local name, eq, req, what = list[i + 1], list[i + 2], list[i + 3], list[i + 4]
      if name and name.kind == "name" and name.text ~= "function" then
        local module
        if eq and eq.kind == "=" and req and req.text == "require" then
          if what.kind == "(" then what = list[i + 5] end
          local after = list[i + (list[i + 4].kind == "(" and 7 or 5)]
          if what.kind == "string" and not (after and (after.kind == "." or after.kind == "(" or after.kind == "[")) then
            module = what.text
          end
        end
        if modules[name.text] == nil and module then modules[name.text] = module
        elseif modules[name.text] ~= module or not module then modules[name.text] = false end
      end
    end
  end
  -- (a parameter or a loop's variable of the same name: not told apart, so not looked at)
  for i, t in ipairs(list) do
    if t.kind == "name" and (t.text == "function" or t.text == "for") then
      local j = i + 1
      while list[j] and list[j].kind ~= (t.text == "for" and "=" or ")") and list[j].text ~= "in" do
        if list[j].kind == "name" and list[j - 1].kind ~= "." and list[j + 1].kind ~= "." and list[j + 1].kind ~= "("
           and list[j + 1].kind ~= ":" and modules[list[j].text] then
          modules[list[j].text] = false
        end
        j = j + 1
      end
    end
  end

  -- The values from token i (after the "(") to its ")": how many, and whether the last may be any number
  local function values(i)
    local depth, n, last = 0, 0, i
    if list[i].kind == ")" then return 0, false end
    n = 1
    while list[i] do
      local k, w = list[i].kind, list[i].text
      if k == "(" or k == "{" or k == "[" or k == "name" and (w == "function" or w == "do" or w == "if") then depth = depth + 1
      elseif (k == ")" or k == "}" or k == "]" or k == "name" and w == "end") then
        if depth == 0 then break end
        depth = depth - 1
      elseif k == "," and depth == 0 then n, last = n + 1, i + 1 end
      i = i + 1
    end
    local final = list[i - 1]
    local open = final.kind == "..." or final.kind == ")" or final.kind == "string" and list[i - 2].kind == "name"
      or final.kind == "}" and list[last].kind ~= "{"
    if final.kind == ")" and list[last].kind == "(" then
      -- (in brackets, whole: one value)
      local d, j = 0, last
      repeat
        d = d + (list[j].kind == "(" and 1 or list[j].kind == ")" and -1 or 0)
        j = j + 1
      until d == 0
      if j == i then open = false end
    end
    return n, open
  end
  -- The string that begins at token i, with those joined to it: its text (nil: not only strings), and where it ends
  local function literal(i)
    local text = ""
    while list[i] and list[i].kind == "string" do
      text = text .. list[i].text
      if not (list[i + 1] and list[i + 1].kind == "..") then return text, i + 1 end
      i = i + 2
    end
  end
  local function formatted(line, text, i, given_too)
    local want = wanted(text)
    local given, open = 0, false
    if i then given, open = values(i) end
    if open and given - 1 > want or not open and given ~= want then
      say(line, ("format: %d values wanted, %d given"):format(want, given))
    end
  end

  for i, t in ipairs(list) do
    local dot, name = list[i + 1], list[i + 2]
    if (t.kind == "name" or t.kind == "string") and t.text:find("^md_[%w_]+$") and not natives[t.text] then
      say(t.line, "native: " .. t.text)
    end
    if t.kind == "name" and modules[t.text] and dot and dot.kind == "." and name.kind == "name"
       and not (list[i - 1] and (list[i - 1].kind == "." or list[i - 1].kind == ":"))
       and list[i + 3] and list[i + 3].kind ~= "=" then
      local set = words_of(modules[t.text])
      if set and not set[name.text] then say(t.line, ("member: %s.%s"):format(t.text, name.text)) end
    end
    if t.kind == "string" then
      local before = list[i - 1] and list[i - 1].kind
      local text, to = literal(i)
      if text and before == "(" and list[to].kind == ")" and list[to + 1] and list[to + 1].kind == ":"
         and list[to + 2].text == "format" and list[to + 3].kind == "(" then
        formatted(t.line, text, to + 4)
      elseif text and before == "(" and (list[to].kind == ")" or list[to].kind == ",") then
        -- log("..."), log.warn("..."), log being util.logger's or a test's
        local f = list[i - 2]
        local logs = f and f.text == "log" and not (list[i - 3] and (list[i - 3].kind == "." or list[i - 3].text == "function"))
          or f and list[i - 3] and list[i - 3].kind == "." and list[i - 4].text == "log" and (f.text == "warn" or f.text == "error")
        if logs and src:find("local log = [^\n]*logger") then formatted(t.line, text, list[to].kind == "," and to + 1 or nil) end
      end
    end
  end
end

---------------------------------------------------------------------------

if arg[1] == "--self" then
  local want, got = {}, {}
  local n = 0
  for line in (read(arg[2]) .. "\n"):gmatch("([^\n]*)\n") do
    n = n + 1
    local what = line:match("%-%-! (.*)")
    if what then want[n .. ": " .. what] = true end
  end
  lint(arg[2], function(line, what) got[line .. ": " .. what] = true end)
  local bad = 0
  for w in pairs(want) do if not got[w] then print("not found: " .. w) bad = bad + 1 end end
  for g in pairs(got) do if not want[g] then print("no mistake: " .. g) bad = bad + 1 end end
  os.exit(bad == 0 and 0 or 1)
end

local bad = 0
for _, path in ipairs(arg) do
  lint(path, function(line, what)
    print(("%s:%d: %s"):format(path, line, what))
    bad = bad + 1
  end)
end
local from, queue = { display = "display" }, { "display" }     -- (display requires config, and that cores)
while queue[1] do
  local module = table.remove(queue)
  local list = tokens(read("src/lua/" .. module:gsub("%.", "/") .. ".lua") or "")
  for i, t in ipairs(list) do
    local what = t.text == "require" and (list[i + 1].kind == "(" and list[i + 2] or list[i + 1])
    if what and what.kind == "string" and not from[what.text] then
      from[what.text] = from[module] .. " > " .. what.text
      queue[#queue + 1] = what.text
    end
  end
end
if from.synth then
  print("reach: " .. from.synth .. ": a lower module needs one above it")
  bad = bad + 1
end
print(("lualint: %d files, %d mistakes"):format(#arg, bad))
os.exit(bad == 0 and 0 or 1)
