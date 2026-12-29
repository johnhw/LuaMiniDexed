-- lualint.lua: see lualint-test.sh.
--
--   luajit lualint.lua FILE...         a line for each mistake; status 1 if there is one
--   luajit lualint.lua --self FILE     FILE's mistakes must be those its "--!" comments name, no more
--
-- A file that means a global says so in a comment: "lualint: globals NAME...".
--
-- Its checks of a file go by its tree (luaparse.lua), so scopes are right, and follow a local to the module, native or
-- function it holds, if it is set once. Each finds what no test does unless it runs that very line, and says only what is sure:
--
--   global    a name that no local, and no global of Lua's or ours, has: a misspelling, or a local function
--             used above its definition. And any global set
--   native    a name md_... that src/lua_support/luaapi.h, the cores and the optional parts (src/*/*api.h) do not have
--   member    MODULE.name where the module's own code never has that word
--   field     a field that a C type (ffi.new, or what a native returns) does not have
--   format    ("..."):format(...) and log(...), log.warn(...), log.error(...) with a string of its own: as many
--             values as it wants (a call or ... last may give any number)
--   arguments more than a function has, which are lost; or not as many as a native has
--   results   local a, b = x and f(): only one comes through; or f() never gives as many
--   always    x and false or y: always y. And a native's number or pointer as a condition: 0 and NULL are true in Lua
--   message   words that a display of 16 columns cuts: MENU and PARAM share its first line, VALUE has 15 (display.lua)
--   unused    a local never read (one that is only in the way of a later one: call it _NAME, or have a later one read)
--   unlooked  what may have failed (Unlooked), and nobody looks: a reason to say, or local _ = ... (not in the tests)
--
-- And one of the whole (reach): what all the rest stands on, the settings, the synth cores and the display, requires
-- nothing of the instrument itself, however indirectly (notes/architecture.md, How the Lua modules hang together)

local luaparse = require "luaparse"

-- Lua's, and those MiniDexed adds (luaengine.cpp, luaapi.cpp)
local Known = {}
for name in ([[_G _VERSION arg assert bit collectgarbage coroutine debug dofile error ffi getfenv getmetatable io
  ipairs jit load loadfile loadstring math module newproxy next os package pairs pcall print rawequal rawget rawlen rawset
  require select setfenv setmetatable string table tonumber tostring type unpack xpcall
  MINIDEXED_SAFE MINIDEXED_START SYNTH_CORE _NATIVE]]):gmatch("%S+") do Known[name] = true end

-- Each gives nil and why (a card that fails, a name that is no action's)
local Unlooked = { ["actions.run"] = true, ["datafile.write"] = true, ["lfs.each"] = true, ["lfs.replace"] = true }

local function read(path)
  local f = io.open(path, "rb")
  local text = f and f:read("*a")
  if f then f:close() end
  return text
end

---------------------------------------------------------------------------
-- What there is

local natives = {}                      -- [name] = true, or { result, how many arguments }: a row of luaapi.h
local types = {}                        -- [a C struct] = its fields
do
  local p = io.popen("ls src/lua_support/*.h src/*/*api.h src/cores/*/*.h src/core/screeninfo.h")
  for path in p:lines() do
    local text = read(path)
    for name in text:gmatch("%f[%w_]md_[%w_]+") do natives[name] = natives[name] or true end
    text = text:gsub("/%*.-%*/", ""):gsub("\\\r?\n", "\n")
    for result, name, list in text:gmatch("X%s*%(([%w_ %*]-),%s*(md_[%w_]+),%s*(%b())") do
      local _, commas = list:gsub(",", "")
      natives[name] = { result, list:find("^%(%s*void%s*%)$") and 0 or commas + 1 }
    end
    for name, body in text:gmatch("typedef%s+struct%s+(md_[%w_]+)%s*(%b{})") do
      types[name] = {}
      for field in body:gsub("%b[]", ""):gmatch("([%w_]+)%s*[;,]") do types[name][field] = true end
    end
  end
  p:close()
end

-- A file, parsed once: { path =, src =, tree =, globals =, own = its module's functions and values by name
-- (false: set more than once), if it is one }; or nil and why not
local files = {}
local function file(path)
  if files[path] then return files[path] end
  local src = read(path)
  if not src then return nil, "cannot be read" end
  local chunk, err = loadstring(src:gsub("^#[^\n]*", ""), "=" .. path)
  if not chunk then return nil, err end
  local f = { path = path, src = src, own = {} }
  f.tree, f.globals = luaparse.parse(src)
  files[path] = f
  local last = f.tree[3][#f.tree[3]]
  f.M = last and last[1] == "return" and last[2][1] and last[2][1].var       -- (return M)
  if f.M then
    f.M.own = f.own
    local function has(name, value) if f.own[name] == nil then f.own[name] = value else f.own[name] = false end end
    for _, set in ipairs(f.M.sets) do
      for _, item in ipairs(set and set[1] == "table" and set[2] or {}) do
        if item[1] and item[1][1] == "string" then has(item[1][2], item[2]) end
      end
    end
    luaparse.walk(f.tree, function(n)
      for i, target in ipairs(n[1] == "set" and n[2] or {}) do
        if target[1] == "index" and target[2].var == f.M and target[3][1] == "string" then has(target[3][2], n[3][i] or false) end
      end
    end)
  end
  return f
end

local paths = {}                        -- [module] = its file, or false: none of ours
local function path_of(module)
  if paths[module] == nil then
    local path = module:gsub("%.", "/") .. ".lua"
    local p = io.popen(("ls src/lua/%s src/*/lua/%s src/cores/*/lua/%s %s 2>/dev/null"):format(path, path, path,
      module:match("^tests%.") and "tests/lua/" .. path:sub(7) or ""))
    paths[module] = p:read("*l") or false
    p:close()
  end
  return paths[module]
end

-- [module] = the words of its code; false: none of ours
local words = { native = false }        -- (its members are the natives: looked at apart)
local function words_of(module)
  if words[module] == nil then
    local src = path_of(module) and read(path_of(module))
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
      for _, t in ipairs(luaparse.tokens(src)) do
        if t.kind == "name" then set[t.text] = true
        elseif t.kind == "string" then for w in t.text:gmatch("[%a_][%w_]*") do set[w] = true end end
      end
      words[module] = set
    end
  end
  return words[module]
end

---------------------------------------------------------------------------
-- What a node holds

-- A local that is set once is what it was set to; brackets are what is in them
local function value(n)
  while n do
    if n[1] == "()" then n = n[2]
    elseif n[1] == "name" and n.var and #n.var.sets == 1 and n.var.sets[1] and not n.var.param and not n.var.loop then
      n = n.var.sets[1]
    else return n end
  end
end

-- The module that a node is
local function module_of(n)
  n = value(n)
  local what = n and n[1] == "call" and n[2][1] == "name" and n[2][2] == "require" and n[3][1]
  return what and what[1] == "string" and what[2] or nil
end

-- What is called: "native" and its row; or a function's node, if there can be no other; and its name, MODULE.NAME
local function called(n)
  local f, name = value(n), nil
  for _ = 1, 5 do                       -- (a module's may be another's)
    if not f or f[1] ~= "index" or f[3][1] ~= "string" then break end
    local module, member = module_of(f[2]), f[3][2]
    if module == "native" then return "native", natives[member], member end
    local own = f[2].var and f[2].var.own
    if module then
      name = name or module .. "." .. member
      local m = path_of(module) and file(path_of(module))
      own = m and m.own
    end
    f = own and value(own[member]) or nil
  end
  -- (one that does nothing is there to be replaced: hooks.failed)
  if f and f[1] == "function" and #f[3] > 0 then return f, nil, name end
  return nil, nil, name
end

-- Whether it may give any number of values
local function open(n) return n and (n[1] == "call" or n[1] == "method" or n[1] == "...") end

-- The most values a function returns, or nil: not known
local function most_results(fn)
  if fn.most == nil then
    local most = 0
    local function look(n)
      if n[1] == "function" then return end
      if n[1] == "return" then most = open(n[2][#n[2]]) and math.huge or math.max(most, #n[2]) return end
      for i = 1, table.maxn(n) do if type(n[i]) == "table" and most < math.huge then look(n[i]) end end
    end
    look(fn[3])
    fn.most = most
  end
  return fn.most > 0 and fn.most < math.huge and fn.most or nil
end

-- A native that gives a number or a pointer: its name
local function gives_number(n)
  if n[1] == "name" and n.var and n.var.alone then return nil end
  n = value(n)
  if not n or n[1] ~= "call" then return nil end
  local f, row, name = called(n[2])
  return f == "native" and type(row) == "table" and row[1] ~= "bool" and row[1] ~= "void" and name or nil
end

-- The C struct that a node is, or points at
local function type_of(n)
  n = value(n)
  if n and n[1] == "index" and n[3][1] ~= "string" then n = value(n[2]) end      -- (an array's)
  if not n or n[1] ~= "call" then return nil end
  local f, row = called(n[2])
  local text = f == "native" and type(row) == "table" and row[1]
    or n[2][1] == "index" and n[2][3][2] == "new" and n[3][1] and n[3][1][1] == "string" and n[3][1][2]
  return text and types[text:match("md_[%w_]+")]
end

-- How many values a format wants
local function wanted(text)
  local n = 0
  for _ in text:gsub("%%%%", ""):gmatch("%%[%-%+ #0]*%d*%.?%d*(%a)") do n = n + 1 end
  return n
end

-- The text of a string, or of several joined; nil: not only strings
local function literal(n)
  if n[1] == "string" then return n[2] end
  if n[1] == "()" then return literal(n[2]) end
  if n[1] ~= "binary" or n[2] ~= ".." then return nil end
  local a, b = literal(n[3]), literal(n[4])
  return a and b and a .. b
end

---------------------------------------------------------------------------

local function lint(path, say)
  local f, err = file(path)
  if not f then return say(0, err) end

  local own, told = {}, {}              -- (told: once a name, and never those that are meant)
  for _, n in ipairs(f.globals) do if n.set then own[n[2]] = true end end
  for names in f.src:gmatch("lualint: globals ([%w_ ]*)") do
    for name in names:gmatch("[%w_]+") do told[name] = true end
  end
  for _, set in ipairs { true, false } do
    for _, n in ipairs(f.globals) do
      local name = n[2]
      if (n.set or false) == set and (set or not Known[name] and not own[name]) and not told[name] then
        told[name] = true
        say(n.line, (set and "global set: " or "global: ") .. name)
      end
    end
  end

  local function formatted(line, text, list, first)
    local want, given = wanted(text), #list - first + 1
    local any = given > 0 and open(list[#list])
    if any and given - 1 > want or not any and given ~= want then
      say(line, ("format: %d values wanted, %d given"):format(want, given))
    end
  end

  -- n: a condition, so 0 is taken for no
  local function condition(n)
    while n[1] == "()" do n = n[2] end
    if n[1] == "binary" and (n[2] == "and" or n[2] == "or") then return condition(n[4]) end     -- (n[3]: looked at as it comes)
    local name = gives_number(n)
    if name then say(n.line, ("always: %s gives a number or a pointer, and 0 and NULL are true"):format(name)) end
  end

  -- The most letters that a text of the program's own has here (what else it is made of: not counted)
  local function longest(n)
    if n[1] == "string" then return #n[2]
    elseif n[1] == "()" then return longest(n[2])
    elseif n[1] ~= "binary" then return 0
    elseif n[2] == ".." then return longest(n[3]) + longest(n[4])
    elseif n[2] == "and" then return longest(n[4])
    elseif n[2] == "or" then return math.max(longest(n[3]), longest(n[4])) end
    return 0
  end

  local Checks = {}

  function Checks.call(n)
    local fn, row, name = called(n[2])
    local args = n[3]
    local given, any = #args, open(args[#args])
    if fn == "native" and type(row) == "table" then
      if any and given - 1 > row[2] or not any and given ~= row[2] then
        say(n.line, ("arguments: %s has %d, %d given"):format(name, row[2], given))
      end
    elseif fn and fn ~= "native" and not fn.vararg and given > #fn[2] then
      say(n.line, ("arguments: the function has %d, %d given"):format(#fn[2], given))
    end
    -- A message on the display: a function's with these names
    if type(fn) == "table" and fn[2][1] and (fn[2][1].name == "menu" or fn[2][1].name == "param") then
      local has = { menu = 0, param = 0, value = 0 }
      for i, a in ipairs(args) do
        local var = fn[2][i]
        if var and has[var.name] then has[var.name] = longest(a) end
      end
      if has.menu + 1 + has.param > 16 or has.value > 15 then
        say(n.line, ("message: cut on 16 columns (%d and %d, %d)"):format(has.menu, has.param, has.value))
      end
    end
    -- log("..."), log.warn("..."), log being util.logger's or a test's
    local log = n[2][1] == "index" and (n[2][3][2] == "warn" or n[2][3][2] == "error") and n[2][2] or n[2]
    if log[1] == "name" and log[2] == "log" and args[1] and literal(args[1]) and f.src:find("local log = [^\n]*logger") then
      formatted(n.line, literal(args[1]), args, 2)
    end
  end

  function Checks.method(n)
    if n[3] == "format" and n[2][1] == "()" and literal(n[2]) then formatted(n[2].line, literal(n[2]), n[4], 1) end
  end

  Checks["do"] = function(n)
    if n[2][1] ~= "call" or path:find("^tests/") then return end
    local _, _, name = called(n[2][2])
    -- (an action named here is there, and says itself what it cannot do)
    if name and Unlooked[name] and not (name == "actions.run" and n[2][3][1][1] == "string") then
      say(n.line, "unlooked: " .. name .. "'s nil and why")
    end
  end

  function Checks.index(n, parent)
    if n[3][1] ~= "string" then return end
    local member, module = n[3][2], n[2].var and module_of(n[2])
    local set = module and words_of(module)
    local target = parent and parent[1] == "set" and parent[2]
    for _, t in ipairs(target or {}) do if t == n then set = nil end end
    if set and n.dot and not set[member] then say(n.line, ("member: %s.%s"):format(n[2][2], member)) end
    local fields = type_of(n[2])
    if fields and not fields[member] then say(n.line, "field: " .. member) end
  end

  local function named(n)
    if n[2]:find("^md_[%w_]+$") and not natives[n[2]] then say(n.line, "native: " .. n[2]) end
  end
  Checks.string, Checks.name = named, named

  function Checks.binary(n)
    if n[2] ~= "and" and n[2] ~= "or" then return end
    local a = n[3]
    while a[1] == "()" do a = a[2] end
    if n[2] == "and" or a[1] ~= "binary" then condition(a) end          -- (x and f() or 0: f's 0 is as good)
    if n[2] == "or" and a[1] == "binary" and a[2] == "and" and (a[4][1] == "false" or a[4][1] == "nil") then
      say(n.line, ("always: x and %s or y is y"):format(a[4][1]))
    end
  end
  function Checks.unary(n) if n[2] == "not" then condition(n[3]) end end
  Checks["if"] = function(n) for _, arm in ipairs(n[2]) do if arm[1] then condition(arm[1]) end end end
  Checks["while"] = function(n) condition(n[2]) end
  Checks["repeat"] = function(n) condition(n[3]) end

  function Checks.set(n)
    local last, wants = n[3][#n[3]], #n[2] - #n[3] + 1
    if not last or wants < 2 then return end
    if last[1] == "()" or last[1] == "binary" and (last[2] == "and" or last[2] == "or") then
      say(n.line, ("results: %d wanted, 1 comes through"):format(wants))
    elseif last[1] == "call" then
      local fn = called(last[2])
      local most = type(fn) == "table" and most_results(fn)
      if most and most < wants then say(n.line, ("results: %d wanted, the function gives %d"):format(wants, most)) end
    end
  end

  Checks["local"] = function(n)
    Checks.set(n)
    for i = #n[2], 1, -1 do
      local var = n[2][i]
      if var.reads > 0 then break end           -- (those before it hold its place)
      if var.name:sub(1, 1) ~= "_" then say(var.line, "unused: " .. var.name) end
    end
  end

  luaparse.walk(f.tree, function(n, parent) if Checks[n[1]] then Checks[n[1]](n, parent) end end)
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
  local list = luaparse.tokens(read("src/lua/" .. module:gsub("%.", "/") .. ".lua") or "")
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
