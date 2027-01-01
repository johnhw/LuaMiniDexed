-- coreasked.lua: what the menus (menu/layout.lua) and the targets (targets.lua) ask of a synth core, for synthcore.lua.
--
--   coreasked.install(c)   c.M gets menus, voice_target, feel_target, setting_moves and engine_target (c: what
--                          synthcore.lua knows of the core)

local util = require "util"
local kinds = require "kinds"
local spec_of = require "corespec"
local tone = require "tone"
-- Fault and native are required where used: the host's tools load this module.

local Module = {}

local from_number = kinds.from_number

function Module.install(c)
  local M, name, spec, code, File, params = c.M, c.name, c.spec, c.code, c.File, c.params
  local by_path, own_rows, own_of, number, text_of, last_place = c.by_path, c.own_rows, c.own_of, c.number, c.text_of, c.last_place
  local group_label = c.group_label

  -- menu/layout.lua: the voice editor, a group's parameters in a menu of their own
  -- ("voice.osc", one menu for every osc); the TG's own settings; what a controller moves; and
  -- what else the core does there (code.menus)
  function M.menus(layout)
    tone.menus(layout, spec)
    local after = "@device"
    for _, row in ipairs(own_rows) do
      layout.insert(layout.Menus.tg, after, { row.label, row[1] })
      layout.insert(layout.Menus.all_tgs, nil, { row.label, row[1] })
      after = row[1]
      if row.min and (row.step or row.unit or row.scale or row.least or row.most) then
        layout.Looks[row[1]] = { step = row.step, format = function(v) return text_of(row, v) end }
      end
    end
    if spec.controllers then
      local moves = { prefix = layout.Menus.modulation_parameters.prefix, { "Range", "range" } }
      for _, what in ipairs(spec_of.Moved) do
        if spec.controllers[what] then moves[#moves + 1] = { spec.controllers[what], what } end
      end
      layout.Menus.modulation_parameters = moves
    end
    if code.library then layout.insert(layout.Menus.tg, "@voice_bank", { "Library", menu = "library" }) end
    layout.EmptyVoices[""] = true                -- (a bank's numbers with no voice)
    for path, look in pairs(code.looks or {}) do layout.Looks["voice." .. path] = look end
    for _, p in ipairs(params) do
      if p.row.log then
        -- (a hundredth or so a step, to three figures)
        local name, row = "voice." .. (p.group and p.group.group .. "." .. p.row[1] or p.path), p.row
        layout.Looks[name] = layout.Looks[name] or { next = function(v, up)
          local unit = 10 ^ (math.floor(math.log10(v) + 1e-9) - 2)
          local lead = v / unit
          local step = (lead < (up and 200 or 200.5) and 1 or lead < (up and 500 or 500.5) and 2 or 5) * unit
          local to = (math.floor(v / step + 0.5) + (up and 1 or -1)) * step
          return util.clamp(tonumber(("%.4g"):format(to)), spec_of.own(row, "min"), spec_of.own(row, "max"))
        end }
      end
      if p.row[2] == "string" then
        local name, row = "voice." .. p.path, p.row
        local look = layout.Looks[name] or {}
        layout.Looks[name] = look
        look.range = look.range or function(r) r.max = last_place(row) return r end
      end
    end
    -- (a route's depth is in its target's units, and goes as far as that does)
    if by_path["route1.target"] then
      layout.Looks["voice.route.depth"] = { range = function(p, _, _, get)
        local at = by_path[from_number(by_path["route1.target"].row, get and get("target") or 0)]
        local row = at and at.row or { min = -1, max = 1 }
        local span = row.max - row.min
        p.min, p.max, p.step = -span, span, span > 20 and 1 or span / 100
        if not at then p.step, p.format = 1, function() return "No target" end return p end
        p.format = function(v) return text_of({ nil, "real", unit = kinds.distance(row), signed = true }, v) end
        return p
      end }
    end
    local items = { prefix = "tg{tg}.voice." }
    local function add(list, rows)
      local pages = {}                          -- (a group's items on pages of their own, each a menu of the same part)
      local function page_of(row)
        if not row.page then return list end
        local page = pages[row.page]
        if not page then
          local name = ("voice.%s.%s"):format(rows.group, row.page)
          page = { prefix = list.prefix, part = list.part, short = list.short }
          pages[row.page], layout.Menus[name] = page, page
          list[#list + 1] = { row.page, menu = name, same = true, inside = true }
        end
        return page
      end
      for _, row in ipairs(rows) do
        if row.group then
          local name = row.menu or "voice." .. row.group
          local before = spec.bare and row.count and "tg{tg}." or items.prefix
          local group = { prefix = before .. row.group .. (row.count and "{" .. row.group .. "}." or ".") }
          if row.count then
            local label = group_label(row)
            group.part = label:find("%d", 1, true) and label or label:gsub("%%", "%%%%") .. " %d"
            group.short = row.short and row.short .. "%d"
          elseif row.titled then group.part, group.short = group_label(row):gsub("%%", "%%%%"), row.short
          end
          add(group, row)
          if #group > 0 then
            layout.Menus[name] = group
            local into = list
            if row.together then                -- (all of them behind one item)
              into = { prefix = items.prefix }
              layout.Menus[name .. "s"] = into
              list[#list + 1] = { row.together, menu = name .. "s", inside = true }
            end
            local lists = {}                    -- (so many to a list: those beside this one, for press and turn)
            for n = 1, row.count or 1 do
              if row.by and n % row.by == 1 then
                local last = n + row.by - 1
                into = { prefix = items.prefix, siblings = lists, fill = row.called and function(m, _, tg)
                  for _, it in ipairs(m) do
                    it.name = it.param .. " " .. spec_of.called(row, it.param, function(path)
                      return c.all.voice_number(tg, ("%s%d.%s"):format(row.group, it.param, path))
                    end)
                    it.was = group_label(row, it.param)
                  end
                end or nil }
                lists[#lists + 1] = ("%ss.%d"):format(name, n)
                layout.Menus[lists[#lists]] = into
                list[#list + 1] = { ("%ss %d-%d"):format(row.label or row.group, n, last), menu = lists[#lists], inside = true }
              end
              into[#into + 1] = { group_label(row, row.count and n), menu = name, param = n }
            end
          end
        elseif not spec_of.own(row, "hide") then
          local to = page_of(row)
          local when = row.when
          to[#to + 1] = (row.was or when) and { false, row[1], was = row.was, when = when and function(tg, n)
            local path = (rows.count and ("%s%d."):format(rows.group, n) or rows.group and rows.group .. "." or "") .. when[1]
            return c.all.voice_number(tg, path) == spec_of.to_engine(by_path[path].row, when[2], number)
          end } or row[1]
          if when then to.fill = "fx_fill" end
        end
      end
    end
    add(items, spec.voice)
    items[#items + 1] = { "Name", "@text", "voice_name" }
    if c.banks.store then items[#items + 1] = { "Store", "@store", writes = true } end
    if c.banks.keep then items[#items + 1] = { "Keep", "@keep", writes = true } end
    items[#items + 1] = { "Init Voice", "@randomize", "init" }
    items[#items + 1] = { "Randomize", "@randomize", "voice" }
    layout.Menus.edit_voice = items
    if code.menus then require("fault").call(File, code.menus, layout) end
  end

  -- targets.lua: "voice.PATH" (a bare core's "op3.level" too). One that moves at audio rate has
  -- a curve, in its own units: curve_of(the engine's number for it)
  function M.voice_target(name, curve_of)
    local p = by_path[name:match("^voice%.(.+)$")]
    if not p and spec.bare and by_path[name] and by_path[name].n then p = by_path[name] end
    if not p then return nil end
    local S, path, row = c.all, p.path, p.row
    local lo, hi = spec_of.own(row, "min") or 0, spec_of.own(row, "max") or (row.choices and #row.choices - 1 or 1)
    if row[2] == "string" then hi = last_place(row) end
    local group = p.group and p.group.group
    return { kind = "voice", per_tg = true, min = lo, max = hi, numbers = true,
       -- (its range as the user has it: synth.params)
       row = setmetatable({ min = row.min and lo, max = row.min and hi }, { __index = row }),
       key = p.n and ("%s%s.%s"):format(spec.bare and "" or "voice.", group, row[1]) or nil,
       part = group and { n = p.n, label = group_label(p.group, p.n), short = p.group.short and p.group.short .. (p.n or ""), prefix = group .. (p.n or "") .. "." } or nil,
       fixed = row.move == "no" or not row.min and row.move ~= "step",
       curve = (row.move == "audio" or row.move == "note") and curve_of(number[path]) or nil,
       get = function(tg) return S.voice_number(tg, path) end,
       set = function(tg, v) return S.voice_put(tg, path, v) end,
       move = function(tg, v) S.voice_move(tg, path, v) end,
       applied = function(tg) return S.voice_applied(tg, path) end }
  end

  -- targets.lua: "brighter" and "longer", 0 to 99: what every synth has under one name, whichever of its parameters
  -- it takes (the description's feel = { brighter = { ["filter.cutoff"] = 60 } }: how far each goes at 99; or
  -- code.feel(voice, name), such a table for that voice). Only moved, never saved: 0 is the voice as it is
  local feel = {}                       -- [name] = { [tg] = { v =, voice =, moves = } }
  function M.feel_target(name)
    if name ~= "brighter" and name ~= "longer" or not (code.feel or spec.feel and spec.feel[name]) then return nil end
    local S, now = c.all, feel[name] or {}
    -- (the DX7 has enough by its modulators, and sounds as it always did)
    local lifts = name == "brighter" and tone.has(spec) and not spec.bare
    feel[name] = now
    local function set(tg, v)
      local is, voice = now[tg], S.voice_now(tg)
      -- (another voice: the moves of the one before have gone with it)
      if is and is.voice == voice then
        for path in pairs(is.moves) do S.voice_move(tg, path, nil) end
        if lifts then S.voice_lift(tg, 0) end
      end
      now[tg] = nil
      if not voice or not v or v <= 0 then return end
      local moves = code.feel and code.feel(voice, name) or spec.feel[name]
      for path, by in pairs(moves) do
        local row = by_path[path].row
        local lo, hi, from = spec_of.own(row, "min"), spec_of.own(row, "max"), S.voice_number(tg, path)
        local stop, with
        if type(by) == "table" then by, stop, with = by[1], by[2], by.unless end
        for other, is in pairs(with or {}) do       -- (a bandpass or highpass moved up leaves the sound behind)
          local now = from_number(by_path[other].row, S.voice_number(tg, other))
          for _, one in ipairs(type(is) == "table" and is or { is }) do if now == one then by = 0 end end
        end
        local to = from + by * v / 99
        -- (no further than that: a pulse of 1% is hardly there. A voice that is past it stays where it is)
        if stop then to = by > 0 and math.max(from, math.min(to, stop)) or math.min(from, math.max(to, stop)) end
        S.voice_move(tg, path, util.clamp(row[2] == "number" and math.floor(to + 0.5) or to, lo, hi))
      end
      if lifts then S.voice_lift(tg, v) end
      now[tg] = { v = v, voice = voice, moves = moves }
    end
    return { kind = "engine", per_tg = true, row = { name, "number", 0, min = 0, max = 99 }, min = 0, max = 99, numbers = true,
       get = function() return 0 end,
       set = function(tg, v)
        if type(v) ~= "number" then return nil, name .. ": a number" end
        set(tg, util.clamp(v, 0, 99))
        return true
       end,
       move = set,
       applied = function(tg)
        local is = now[tg]
        return is and is.voice == S.voice_now(tg) and is.v or 0
       end }
  end

  -- targets.lua: how a core's own TG setting may be moved: its curve (nil: none, it is in steps), and true
  -- if it may not be. The engine has it beside the voice's parameters
  function M.setting_moves(name, curve_of)
    local row = own_of[name:match("^" .. M.Name .. "%.(.+)$")]
    if not row then return nil end
    return row.move == "audio" and curve_of(number[row.name]) or nil, row.move == "no"
  end

  -- targets.lua: what is only moved, never saved (live), the C++'s curve targets of these names;
  -- a value set goes through code.live
  M.Live = spec.live or {}                -- (its rows and groups, as the description has them)
  local live = select(2, spec_of.params(M.Live))
  function M.engine_target(name, host)
    local p = live[name]
    if not p then return nil end
    local row, c = p.row, host.curve_of(name, 1)
    local whole = row[2] == "number"
    return { kind = "engine", per_tg = true, row = row, min = row.min, max = row.max, numbers = true, curve = c,
       key = p.n and p.group.group .. "." .. row[1] or nil,
       get = function(tg) return host.curve_value(c, tg, true) end,
       set = function(tg, v)
        if type(v) ~= "number" then return nil, name .. ": a number" end
        v = util.clamp(whole and math.floor(v + 0.5) or v, row.min, row.max)
        if tg <= require("native").md_tg_count() then code.live(tg, name, v) end
        return true
       end }
  end
end

return Module
