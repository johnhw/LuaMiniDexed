-- walk.lua: the walkthrough's course: one step after another, each until it is seen to
-- work, is answered, or its time is up. It knows nothing of the hardware: the steps do
-- (steps.lua), and guide.lua shows it and hands on the answers. So the host test plays
-- a user with a clock of its own.
--
--   local w = walk.new(steps, { can_answer = fn })
--   w:tick(now)              ms: true while it goes on
--   w:answer(what, now)      "yes", "again" or "off": to the step shown
--   w:active(now)            someone is there (a knob moved): the step's time starts again
--   w:stop(why)
--   w:view(now)              what to show: { n, count, title, text, help, asks, labels, note };
--                            and for a small display small, brief, hints, words, means, optional
--   w.results                { { title, state, text }, ... }: state "works", "off", "unsure" (no one
--                            said) or "skipped"
--   walk.States[state]       how it is said: { log = in the log and the report, small = on a small
--                            display, note = on the screen as it ends, mark and colour = in its list }
--   w:rest()                 the titles of the steps not reached
--   w.ended                  why it is over: "done", "nobody", or what stop was given
--
-- A step is a table (each function gets the step, then now):
--   title                    "Menu knob"
--   text                     what to do now, or a function that says it
--   help                     the wiring, and what to try: a list of lines, or a function
--   asks                     true: only the user can tell (an LED, a sound)
--   labels                   { "Yes, it works", ... }: other words for the three answers
--   small                    the title for a small display, if it is long
--   brief, hints             the text and the help for one (small.lua): lines of small.Width letters, a
--                            string or a list, or a function; words, means: the three answers, and what
--                            each does, as short
--   early                    true: a question that is put off to the others if nothing can answer it yet
--   optional                 true (or a function): it may not be there: less time, and no one is missed
--   skip()                   a reason not to do it at all, or nil; and its state, if not "skipped"
--   start(), tick(), finish()   as it begins, at each pass, and as it ends, however it does
--   check()                  what was seen: "works", a text and a brief one; "active": something moves; or nil
--   yes(), again(), off()    the answers; each may give a text and a brief one (or two lines, a list).
--                            A function yes that gives false: not yet
--
-- Times: M.WaitMs a step (M.FirstMs the first: someone finds the guide, and the knob); M.OptionalMs one that may not be there; M.NoAnswerMs a question
-- when nothing that could answer it is known to work. After M.Quiet steps in a row with
-- no sign of anyone it ends: the Pi then plays as it is.

local M = {}
M.__index = M

M.WaitMs = 60000
M.FirstMs = 120000
M.OptionalMs = 25000
M.NoAnswerMs = 12000
M.NoteMs = 1500                 -- "it works" is shown so long before the next
M.GraceMs = 700                 -- an answer so soon after a step begins was meant for the last one
M.Quiet = 3

M.Labels = { yes = "Yes, it works", again = "No, try again", off = "No, switch it off for now" }

M.States = {
  works = { log = "works", small = "Works!", note = "it works", mark = "[x] ", colour = "bright_green" },
  off = { log = "SWITCHED OFF", small = "Off for now", note = "switched off for now", mark = "[-] ", colour = "bright_yellow" },
  unsure = { log = "not known", small = "Not tried", note = "not tried", mark = "[?] ", colour = "bright_yellow" },
  skipped = { log = "not tried", small = "Not there", note = "not tried", mark = "[ ] ", colour = "white" },
}

local function of(step, field, now)
  local v = step[field]
  if type(v) == "function" then return v(step, now) end
  return v
end

function M.new(steps, opts)
  return setmetatable({ steps = steps, at = 0, results = {}, silent = 0, opts = opts or {} }, M)
end

function M:step() return self.steps[self.at] end

function M:time(step, now)
  if of(step, "optional", now) then return M.OptionalMs end
  if step.asks and self.opts.can_answer and not self.opts.can_answer() then return M.NoAnswerMs end
  return M.WaitMs
end

function M:next(now)
  self.at = self.at + 1
  local step = self:step()
  if step and step.early and self.opts.can_answer and not self.opts.can_answer() then
    -- (a MIDI keyboard may be able to later: before the next question, once)
    step.early = nil
    local to = self.at
    while self.steps[to + 1] and not self.steps[to + 1].asks do to = to + 1 end
    table.insert(self.steps, to, table.remove(self.steps, self.at))
    step = self:step()
  end
  if not step then self.ended = "done" return end
  local why, state
  if step.skip then why, state = step:skip(now) end
  if why then
    self.results[#self.results + 1] = { title = step.title, state = state or "skipped", text = why }
    return self:next(now)
  end
  self.seen = false
  if step.start then step:start(now) end
  local ms = self:time(step, now)
  if not self.begun and ms == M.WaitMs then ms = M.FirstMs end
  self.begun = true
  self.from, self.till = now, now + ms
end

function M:finish(state, text, now, brief)
  local step = self:step()
  if step.finish then step:finish(now) end
  if not step.quiet then self.results[#self.results + 1] = { title = step.title, state = state, text = text } end
  self.note = { title = step.title, state = state, text = text, brief = brief, quiet = step.quiet, till = now + M.NoteMs }
end

function M:active(now)
  self.seen, self.silent = true, 0
  if self:step() then self.till = now + self:time(self:step(), now) end
end

function M:tick(now)
  if self.ended then return false end
  if self.note then
    if now < self.note.till then return true end
    self.note = nil
    self:next(now)
    return not self.ended
  end
  local step = self:step()
  if not step then self:next(now) return not self.ended end
  if step.tick then step:tick(now) end
  local state, text, brief = nil, nil, nil
  if step.check then state, text, brief = step:check(now) end
  if state == "active" then
    self:active(now)
  elseif state then
    self:active(now)
    self:finish(state, text, now, brief)
  elseif now >= self.till then
    local optional = of(step, "optional", now)
    -- (no one is missed at a question that nothing here could answer)
    local able = not step.asks or not self.opts.can_answer or self.opts.can_answer()
    if not self.seen and not optional and able then self.silent = self.silent + 1 end
    local text, brief = "no one said", nil
    if optional then text = "not there, or not tried"
    elseif step.silent then
      local said, short = step:silent(now)
      text, brief = said or text, short
    end
    self:finish(optional and "skipped" or "unsure", text, now, brief)
    if self.silent >= M.Quiet then self.ended = "nobody" end
  end
  return not self.ended
end

function M:answer(what, now)
  local step = self:step()
  if self.ended or self.note or not step or now < self.from + M.GraceMs then return end
  self:active(now)
  if what == "yes" then
    local text, brief
    if step.yes then text, brief = step:yes(now) end
    if text == false then return end
    self:finish("works", text or not step.asks and "you say that it works" or nil, now, brief)
  elseif what == "again" then
    self.tries = (self.tries or 0) + 1
    if step.again then step:again(now) elseif step.start then step:start(now) end
  elseif what == "off" and of(step, "optional", now) then
    self:finish("skipped", "not there", now)
  elseif what == "off" then
    local text, brief
    if step.off then text, brief = step:off(now) end
    self:finish("off", text or "switched off until the next start", now, brief)
  end
end

function M:stop(why)
  if self.ended then return end
  self.ended = why
  local step = self:step()
  if step and not self.note and step.finish then step:finish(0) end
end

function M:rest()
  local out = {}
  for i = math.max(self.at + (self.note and 1 or 0), 1), #self.steps do
    if not self.steps[i].quiet then out[#out + 1] = self.steps[i].title end
  end
  return out
end

function M:view(now)
  local step = self:step()
  if not step then return nil end
  local v = { n = self.at, count = #self.steps, title = step.title, asks = step.asks, note = self.note,
              labels = step.labels or M.Labels, small = step.small or step.title }
  if not self.note then
    v.text, v.help = of(step, "text", now), of(step, "help", now)
    v.brief, v.hints, v.words, v.means = of(step, "brief", now), of(step, "hints", now), step.words, step.means
    v.optional = of(step, "optional", now) and true or false
  end
  return v
end

return M
