-- lcd.lua (pinsafe-test.lua runs it): the walkthrough for someone with a small display and
-- nothing else to read: every word it can say fits, stands in the guide to have beside it
-- (docs/lcd_guide.md), and says how to answer.
return function(check)
  local small = require "pinsafe.small"
  local steps = require "pinsafe.steps"
  local walk = require "pinsafe.walk"
  local header = require "pinsafe.header"
  local f = assert(io.open(arg[1] .. "/docs/lcd_guide.md", "rb"))
  local guide = f:read("*a")
  f:close()

  -- The words: they fit, and the guide has them
  local function each(t, fn)
    if type(t) == "string" then fn(t) elseif type(t) == "table" then for _, v in pairs(t) do each(v, fn) end end
  end
  local states = {}
  for state, says in pairs(walk.States) do states[state] = says.small end
  local all = { steps.Briefs, steps.Finished, steps.Changed, states, small.Words, small.Means, "Turns, no press", "No sound yet" }
  each(all, function(text)
    check(("%q fits"):format(text), #text <= small.Width, true)
    -- (the means and the two-line ends are said in the guide in either of their parts)
    local known = guide:find("`" .. text .. "`", 1, true) ~= nil
    if not known then
      for _, means in ipairs { small.Means, steps.Finished.kept, steps.Finished.again, steps.Finished.none, steps.Finished.failed } do
        for _, m in ipairs(means) do known = known or m == text end
      end
    end
    check(("%q is in the guide"):format(text), known, true)
  end)
  for _, e in ipairs { "kept", "again", "none", "failed" } do
    local two = steps.Finished[e]
    check("the guide has how it ended: " .. e, (guide:find("`" .. two[1] .. "`", 1, true) or guide:find("`" .. two[2] .. "`", 1, true)) ~= nil, true)
  end
  for gpio, pin in pairs(header.pin_of) do
    if gpio >= 2 then check(("the guide's GPIO %d"):format(gpio), guide:find(("| %d | %d |"):format(gpio, pin), 1, true) ~= nil, true) end
  end

  -- What is seen: each frame as the display has it, cut as display.lua cuts it
  local function seen(v, say, columns, rows)
    local out = {}
    for _, fr in ipairs(small.frames(v, say or {}, columns or 16, rows or 2)) do
      check("a frame's three texts", type(fr[1]) .. type(fr[2]) .. type(fr[3]), "stringstringstring")
      check(("%q fits below"):format(fr[3]), #fr[3] + 1 <= (columns or 16), true)
      check(("%q %q fits above"):format(fr[1], fr[2]), #fr[1] + #fr[2] + (#fr[1] > 0 and 1 or 0) <= (columns or 16) - 1, true)
      local line = (fr[2] .. " " .. fr[1]):match("^ ?(.-) ?$") .. "|" .. fr[3]
      for _, x in ipairs(fr.extra) do line = line .. "|" .. x end
      out[#out + 1] = line
    end
    return out
  end
  local knob = { n = 2, count = 9, title = "Volume knob", small = "Volume knob", brief = "Turn right >>" }
  check("a knob: one line, that stands still", table.concat(seen(knob), " / "), "2/9 Volume knob|Turn right >>")
  knob.hints = { "GPIO 12 16 26", "+ and GND are swapped" }
  check("nothing came: its pins, what was found, and the way past it", table.concat(seen(knob, { hold = "knob" }), " / "),
    "2/9 Volume knob|Turn right >> / 2/9 Volume knob|GPIO 12 16 26 / 2/9 Volume knob|+ and GND are / 2/9 Volume knob|swapped"
    .. " / 2/9 Volume knob|Skip: hold knob")
  check("four rows: at once", table.concat(seen(knob, {}, 20, 4), " / "),
    "2/9 Volume knob|Turn right >>| GPIO 12 16 26| + and GND are / 2/9 Volume knob|Turn right >>| swapped|")
  knob.n, knob.count = 12, 14
  check("the count goes before the name does", seen(knob)[1], "12 Volume knob|Turn right >>")

  local ask = { n = 3, count = 9, title = "Sound", small = "Sound", asks = true, brief = "Hear a scale?" }
  check("a question: the answers stand under it", table.concat(seen(ask, { knob = true, switch = true, at = 1 }), " / "),
    "Hear a scale?|>Yes  No  Skip / Turn, and press|>Yes  No  Skip")
  check("the knob is turned: what that does", seen(ask, { knob = true, switch = true, at = 2, moved = true })[1], "Try again| Yes >No  Skip")
  check("a button", table.concat(seen(ask, { button = true }), " / "), "Hear a scale?|1x Yes 2x No / Hear a scale?|Hold: Skip")
  check("a MIDI keyboard", table.concat(seen(ask, { midi = true }), " / "), "Hear a scale?|C, C, C: Yes / Hear a scale?|D: No E: Skip")
  check("nothing to answer with", seen(ask)[1], "Hear a scale?|Look, and wait")
  check("four rows: a question", seen(ask, { knob = true, switch = true, at = 1 }, 20, 4)[1], "Hear a scale?|>Yes  No  Skip| Turn, and press|")
  check("each way to answer is in the guide", guide:find("`1x Yes 2x No` `Hold: Skip`", 1, true) and guide:find("`C, C, C: Yes` `D: No E: Skip`", 1, true)
    and guide:find("`>Yes  No  Skip`", 1, true) and guide:find("`Look, and wait`", 1, true) and guide:find("`Y=Yes N=No` `D=Skip`", 1, true)
    and guide:find("`Turn, then wait`", 1, true) and guide:find("`Wait to take it`", 1, true) and guide:find("`None? Wait`", 1, true)
    and guide:find("`Skip: hold knob`", 1, true) and guide:find("`Skip: hold btn`", 1, true) and true, true)

  -- On every size, with every way to answer and every set of answers
  for _, size in ipairs { { 16, 2 }, { 20, 2 }, { 15, 2 }, { 20, 4 }, { 21, 1 }, { 40, 3 } } do
    for _, words in ipairs { steps.Finished.well, steps.Finished.rest, {} } do
      for _, how in ipairs { "knob", "button", "midi", "keyboard", "none" } do
        for at = 1, 3 do
          for _, moved in ipairs { false, true } do
            local v = { n = 14, count = 14, title = "x", small = "Finished", asks = true, words = words.words, means = words.means,
                        brief = { "Not working:", "MIDI IN socket", "Keep the rest?" } }
            local n = #seen(v, { [how] = true, at = at, moved = moved }, size[1], size[2])
            check("not many frames", n <= 6, true)
          end
        end
      end
    end
    each(steps.Briefs, function(text) seen({ n = 1, count = 9, small = "Volume knob", brief = text, optional = true }, {}, size[1], size[2]) end)
    for state in pairs(states) do seen({ note = { state = state }, small = "Volume knob" }, {}, size[1], size[2]) end
  end
end
