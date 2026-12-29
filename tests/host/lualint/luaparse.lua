-- luaparse.lua: Lua 5.1 as LuaJIT takes it, as a tree, with each name's local found. For lualint.lua.
--
--   luaparse.tokens(text)   { kind =, text =, line = }...; kind: "name", "string" (text: what is in it, its
--                           escapes as written), "number", a keyword or the sign itself. No comments
--   luaparse.parse(text)    the chunk, a "function" node, and its globals, each use of one (name nodes).
--                           The text must be right: loadstring has the messages
--
-- A node is { tag, ..., line = }; tag of an expression:
--   "nil" "true" "false" "..."; "number", text; "string", text; "name", name (.var: its local; nil: a global; .set: it
--   is set here);
--   "function", { locals }, block (.vararg); "table", { { key or nil, value }... }; "index", object, key (.dot: as object.key);
--   "call", function, { arguments }; "method", object, name, { arguments }; "()", expression; "unary", sign, a;
--   "binary", sign, a, b
-- of a statement (a block is a list of them):
--   "local", { locals }, { values }; "set", { targets }, { values }; "do", call (a call by itself); "block", block;
--   "while", condition, block; "repeat", block, condition; "if", { { condition or nil, block }... };
--   "for", { locals }, { values }, block; "return", { values }; "break"; "goto"; "label"
-- A local: { name =, line =, reads = how often it is read, sets = { value or false... } (false: one of several, or a
-- parameter's), param =, loop =, alone = declared with no value: nil until set }

local M = {}

local Keywords = {}
for w in ([[and break do else elseif end false for function goto if in local nil not or repeat return then true until
  while]]):gmatch("%a+") do Keywords[w] = true end

function M.tokens(src)
  local list, i, line = {}, 1, 1
  local function add(kind, text) list[#list + 1] = { kind = kind, text = text, line = line } end
  local function lines(s) for _ in s:gmatch("\n") do line = line + 1 end end
  i = src:match("^#[^\n]*()") or 1
  while i <= #src do
    local c = src:sub(i, i)
    if c:find("%s") then
      local s = src:match("^%s+", i)
      lines(s)
      i = i + #s
    elseif c:find("[%a_]") then
      local s = src:match("^[%w_]+", i)
      add(Keywords[s] and s or "name", s)
      i = i + #s
    elseif src:find("^%-%-", i) or src:find("^%[=*%[", i) then
      local comment = c == "-"
      local from = comment and i + 2 or i
      local long = src:match("^%[(=*)%[", from)
      if long then
        from = from + #long + 2
        local at, to = src:find("]" .. long .. "]", from, true)
        local s = src:sub(from, at - 1)
        if not comment then add("string", s) end
        lines(s)
        i = to + 1
      else
        i = src:find("\n", i, true) or #src + 1
      end
    elseif c == '"' or c == "'" then
      local j = i + 1
      while src:sub(j, j) ~= c do j = j + (src:sub(j, j) == "\\" and 2 or 1) end
      add("string", src:sub(i + 1, j - 1))
      lines(src:sub(i, j))
      i = j + 1
    elseif c:find("%d") or src:find("^%.%d", i) then
      local s = src:match("^0[xX][%x%.]+[uUlL]*", i) or src:match("^[%d%.]+[eE][%+%-]?%d+", i) or src:match("^[%d%.]+[uUlLi]*", i)
      add("number", s)
      i = i + #s
    else
      local s = src:match("^%.%.%.?", i) or src:match("^[=~<>]=", i) or src:match("^::", i) or c
      add(s, s)
      i = i + #s
    end
  end
  add("end of file", "")
  return list
end

-- How strongly a sign binds, to its left and right
local Binds = { ["or"] = { 1, 1 }, ["and"] = { 2, 2 }, ["<"] = { 3, 3 }, [">"] = { 3, 3 }, ["<="] = { 3, 3 }, [">="] = { 3, 3 },
  ["~="] = { 3, 3 }, ["=="] = { 3, 3 }, [".."] = { 5, 4 }, ["+"] = { 6, 6 }, ["-"] = { 6, 6 }, ["*"] = { 7, 7 },
  ["/"] = { 7, 7 }, ["%"] = { 7, 7 }, ["^"] = { 10, 9 } }
local Unary = 8

function M.parse(src)
  local list, at = M.tokens(src), 1
  local globals = {}
  local scope = {}                      -- [name] = its local; .outer: the scope around it
  local expression, block, body

  local function line() return list[at].line end
  local function is(kind) return list[at].kind == kind end
  local function take(kind)
    local t = list[at]
    if kind and t.kind ~= kind then error(("%d: %s expected, not '%s'"):format(t.line, kind, t.text), 0) end
    at = at + 1
    return t.text
  end
  local function maybe(kind)
    if is(kind) then at = at + 1 return true end
  end

  local function declare(name, l, value)
    local var = { name = name, line = l, reads = 0, sets = { value or false } }
    scope[name] = var
    return var
  end
  local function inside(fn)
    scope = setmetatable({}, { __index = scope, outer = scope })
    local result = fn()
    scope = getmetatable(scope).outer
    return result
  end

  local function name_node()
    local l, name = line(), take("name")
    local node = { "name", name, line = l, var = scope[name] }
    if node.var then node.var.reads = node.var.reads + 1 else globals[#globals + 1] = node end
    return node
  end

  local function expressions()
    local es = { expression() }
    while maybe(",") do es[#es + 1] = expression() end
    return es
  end

  local function table_node()
    local node, items = { "table", {}, line = line() }, {}
    node[2] = items
    take("{")
    while not is("}") do
      local key
      if is("[") then
        take()
        key = expression()
        take("]")
        take("=")
      elseif is("name") and list[at + 1].kind == "=" then
        key = { "string", take(), line = line() }
        take("=")
      end
      items[#items + 1] = { key, expression() }
      if not maybe(",") and not maybe(";") then break end
    end
    take("}")
    return node
  end

  local function arguments()
    if is("string") then return { { "string", take(), line = list[at - 1].line } } end
    if is("{") then return { table_node() } end
    take("(")
    local es = is(")") and {} or expressions()
    take(")")
    return es
  end

  local function suffixed()
    local e
    if is("(") then
      e = { "()", nil, line = line() }
      take()
      e[2] = expression()
      take(")")
    else
      e = name_node()
    end
    while true do
      local l = line()
      if maybe(".") then e = { "index", e, { "string", take("name"), line = l }, line = l, dot = true }
      elseif maybe("[") then
        e = { "index", e, expression(), line = l }
        take("]")
      elseif maybe(":") then
        local name = take("name")
        e = { "method", e, name, arguments(), line = l }
      elseif is("(") or is("string") or is("{") then e = { "call", e, arguments(), line = l }
      else return e end
    end
  end

  local Simple = { ["nil"] = true, ["true"] = true, ["false"] = true, ["..."] = true }
  function expression(least)
    least = least or 0
    local l, e = line(), nil
    if is("not") or is("-") or is("#") then
      local sign = take()
      e = { "unary", sign, expression(Unary), line = l }
    elseif Simple[list[at].kind] then e = { take(), line = l }
    elseif is("number") or is("string") then
      local kind = list[at].kind
      e = { kind, take(), line = l }
    elseif is("{") then e = table_node()
    elseif maybe("function") then e = body(l)
    else e = suffixed() end
    while Binds[list[at].kind] and Binds[list[at].kind][1] > least do
      local at_line = line()
      local sign = take()
      e = { "binary", sign, e, expression(Binds[sign][2]), line = at_line }
    end
    return e
  end

  function body(l, method)
    local node = { "function", {}, line = l }
    inside(function()
      if method then node[2][1] = declare("self", l) end
      take("(")
      while not is(")") do
        if maybe("...") then node.vararg = true
        else node[2][#node[2] + 1] = declare(take("name"), line()) end
        if not maybe(",") then break end
      end
      take(")")
      for _, var in ipairs(node[2]) do var.param = true end
      node[3] = block()
    end)
    take("end")
    return node
  end

  local Ends = { ["end"] = true, ["else"] = true, ["elseif"] = true, ["until"] = true, ["end of file"] = true }

  local function statement()
    local l = line()
    if maybe("if") then
      local arms = {}
      repeat
        local condition = expression()
        take("then")
        arms[#arms + 1] = { condition, inside(block) }
      until not maybe("elseif")
      if maybe("else") then arms[#arms + 1] = { nil, inside(block) } end
      take("end")
      return { "if", arms, line = l }
    elseif maybe("while") then
      local condition = expression()
      take("do")
      local b = inside(block)
      take("end")
      return { "while", condition, b, line = l }
    elseif maybe("do") then
      local b = inside(block)
      take("end")
      return { "block", b, line = l }
    elseif maybe("repeat") then
      return inside(function()
        local b = block()
        take("until")
        return { "repeat", b, expression(), line = l }
      end)
    elseif maybe("for") then
      local names = {}
      repeat names[#names + 1] = { take("name"), list[at - 1].line } until not maybe(",")
      if not maybe("=") then take("in") end
      local values = expressions()
      take("do")
      return inside(function()
        local vars = {}
        for i, n in ipairs(names) do
          vars[i] = declare(n[1], n[2])
          vars[i].loop = true
        end
        local b = block()
        take("end")
        return { "for", vars, values, b, line = l }
      end)
    elseif maybe("function") then
      local target, method = name_node(), false
      if is("(") then                   -- (it is set, not read)
        target.set = true
        if target.var then target.var.reads = target.var.reads - 1 end
      end
      while is(".") or is(":") do
        method = is(":")
        local at_line = line()
        take()
        target = { "index", target, { "string", take("name"), line = at_line }, line = at_line, dot = true }
      end
      local fn = body(l, method)
      if target.set and target.var then target.var.sets[#target.var.sets + 1] = fn end
      return { "set", { target }, { fn }, line = l }
    elseif maybe("local") then
      if maybe("function") then
        local var = declare(take("name"), l)
        var.sets[1] = body(l)
        return { "local", { var }, { var.sets[1] }, line = l, fn = true }
      end
      local names = {}
      repeat names[#names + 1] = { take("name"), list[at - 1].line } until not maybe(",")
      local values = maybe("=") and expressions() or {}
      local vars = {}
      for i, n in ipairs(names) do
        vars[i] = declare(n[1], n[2], i <= #values and values[i] or nil)
        if #values == 0 then vars[i].sets, vars[i].alone = {}, true end
      end
      return { "local", vars, values, line = l }
    elseif maybe("return") then
      local values = (Ends[list[at].kind] or is(";")) and {} or expressions()
      maybe(";")
      return { "return", values, line = l }
    elseif maybe("break") then return { "break", line = l }
    elseif maybe("goto") then return { "goto", take("name"), line = l }
    elseif maybe("::") then
      local name = take("name")
      take("::")
      return { "label", name, line = l }
    end
    local e = suffixed()
    if e[1] == "call" or e[1] == "method" then return { "do", e, line = l } end
    local targets = { e }
    while maybe(",") do targets[#targets + 1] = suffixed() end
    take("=")
    local values = expressions()
    for i, t in ipairs(targets) do
      if t[1] == "name" then t.set = true end
      if t.var then                     -- (it was counted as read)
        t.var.reads = t.var.reads - 1
        t.var.sets[#t.var.sets + 1] = i <= #values and values[i] or false
      end
    end
    return { "set", targets, values, line = l }
  end

  function block()
    local b = {}
    while not Ends[list[at].kind] do
      if not maybe(";") then b[#b + 1] = statement() end
    end
    return b
  end

  local tree = { "function", {}, nil, line = 1, vararg = true }
  tree[3] = inside(block)
  take("end of file")
  return tree, globals
end

-- fn(node, parent) for each node of a tree, expressions and statements, the outer before the inner
function M.walk(tree, fn)
  local function go(node, parent)
    if type(node[1]) == "string" then
      fn(node, parent)
      for i = 2, #node do if type(node[i]) == "table" then go(node[i], node) end end
      -- (a function's locals, a "local"'s: no nodes, they have no [1])
    else
      for i = 1, table.maxn(node) do if type(node[i]) == "table" then go(node[i], parent) end end
    end
  end
  go(tree)
end

return M
