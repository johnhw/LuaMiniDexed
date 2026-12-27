-- stubs.lua: the functions and variables that the host kernel's objects ask for and nothing has: Circle's
-- drivers. Writes an assembler file in which each function returns 0 and, with STUBS=1 in the
-- environment, says its name the first time (HostStub, host.cpp).
--
-- usage: stubs.lua OUT.S LIBRARY OBJECT...
local out, library = arg[1], arg[2]

local function lines(command)
  local p = assert(io.popen(command))
  return function()
    local l = p:read "*l"
    if not l then p:close() end
    return l
  end
end

-- the last word, with no "@@GLIBC..."
local function symbol(line) return line:match "([^%s@]+)[^%s]*$" end

local wanted, there = {}, {}
for l in lines("nm " .. table.concat(arg, " ", 3)) do
  local kind, name = l:match "(%a) ([^%s]+)$"
  if kind == "U" then wanted[name] = true elseif kind then there[name] = true end
end
local libs = {}
for _, lib in ipairs { "libc.so.6", "libm.so.6", "libstdc++.so.6", "libgcc_s.so.1", "libasan.so", "libubsan.so" } do
  local path = lines("gcc -print-file-name=" .. lib)()
  if path:find "/" then libs[#libs + 1] = path end
end
for l in lines("nm -D " .. table.concat(libs, " ") .. " 2>/dev/null; nm " .. library .. " 2>/dev/null") do
  if not l:find " U " then
    local name = symbol(l)
    if name then there[name] = true end
  end
end

local missing = {}
for name in pairs(wanted) do
  if not there[name] and not name:find "^__real" and not name:find "^__wrap" and not name:find "^_GLOBAL" and not name:find "^__dso" then
    missing[#missing + 1] = name
  end
end
table.sort(missing)

-- A static member (s_..., within a class) or one of these is a variable; a class's table of functions is
-- one of functions that return 0
local Variables = { g_pPanicHook = true, g_pHaltHook = true }
local function is_variable(name) return Variables[name] or name:find "^_ZN.*%d+s_%w+E$" end

local f = assert(io.open(out, "w"))
f:write ".data\n.balign 64\nTable: .rept 64\n.quad Zero\n.endr\n.text\nZero: xor %eax, %eax\nret\n"
for i, name in ipairs(missing) do
  if name:find "^_ZT[VI]" then
    f:write((".globl %s\n.set %s, Table\n"):format(name, name))
  elseif is_variable(name) then
    f:write((".data\n.balign 16\n.globl %s\n%s: .zero 4096\n"):format(name, name))
  else
    f:write(([[
.data
N%d: .asciz "%s"
S%d: .byte 0
.text
.globl %s
%s: cmpb $0, S%d(%%rip)
jne 1f
movb $1, S%d(%%rip)
push %%rbp
mov %%rsp, %%rbp
and $-16, %%rsp
lea N%d(%%rip), %%rdi
call HostStub
leave
1: xor %%eax, %%eax
ret
]]):format(i, name, i, name, name, i, i, i))
  end
end
f:write '.section .note.GNU-stack,"",@progbits\n'
f:close()
print(("  STUBS %d of Circle's drivers"):format(#missing))
