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
--   w:view(now)              what to show: { n, count, title, text, help, asks, labels, left (s), note }
--   w.results                { { title, state, text }, ... }: state "works", "off", "unsure" (no one
--                            said) or "skipped"
--   w:rest()                 the titles of the steps not reached
--   w.ended                  why it is over: "done", "nobody", or what stop was given
--
-- A step is a table (each function gets the step, then now):
--   title                    "Menu knob"
--   text                     what to do now, or a function that says it
--   help                     the wiring, and what to try: a list of lines, or a function
--   asks                     true: only the user can tell (an LED, a sound)
--   labels                   { "Yes, it works", ... }: other words for the three answers
--   optional                 true (or a function): it may not be there: less time, and no one is missed
--   skip()                   a reason not to do it at all, or nil
--   start(), tick(), finish()   as it begins, at each pass, and as it ends, however it does
--   check()                  what was seen: "works" and a text; "active": something moves; or nil
--   yes(), again(), off()    the answers; each may give a text. A function yes that gives false: not yet
--
-- Times: M.WaitMs a step; M.OptionalMs one that may not be there; M.NoAnswerMs a question
-- when nothing that could answer it is known to work. After M.Quiet steps in a row with
-- no sign of anyone it ends: the Pi then plays as it is.

local M = {}
M.__index = M

M.WaitMs = 60000
M.OptionalMs = 25000
M.NoAnswerMs = 12000
M.NoteMs = 1500                 -- "it works" is shown so long before the next
M.GraceMs = 700                 -- an answer so soon after a step begins was meant for the last one
M.Quiet = 3

M.Labels = { yes = "Yes, it works", again = "No, try again", off = "No, switch it off for now" }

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
  if not step then self.ended = "done" return end
  local why = step.skip and step:skip(now)
  if why then
    self.results[#self.results + 1] = { title = step.title, state = "skipped", text = why }
    return self:next(now)
  end
  self.seen = false
  if step.start then step:start(now) end
  self.from, self.till = now, now + self:time(step, now)
end

function M:finish(state, text, now)
  local step = self:step()
  if step.finish then step:finish(now) end
  if not step.quiet then self.results[#self.results + 1] = { title = step.title, state = state, text = text } end
  self.note = { title = step.title, state = state, text = text, till = now + M.NoteMs }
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
  local state, text = nil, nil
  if step.check then state, text = step:check(now) end
  if state == "active" then
    self:active(now)
  elseif state then
    self:active(now)
    self:finish(state, text, now)
  elseif now >= self.till then
    local optional = of(step, "optional", now)
    -- (no one is missed at a question that nothing here could answer)
    local able = not step.asks or not self.opts.can_answer or self.opts.can_answer()
    if not self.seen and not optional and able then self.silent = self.silent + 1 end
    self:finish(optional and "skipped" or "unsure", optional and "not there, or not tried" or step.silent
      and step:silent(now) or "no one said", now)
    if self.silent >= M.Quiet then self.ended = "nobody" end
  end
  return not self.ended
end

function M:answer(what, now)
  local step = self:step()
  if self.ended or self.note or not step or now < self.from + M.GraceMs then return end
  self:active(now)
  if what == "yes" then
    local text = step.yes and step:yes(now)
    if text == false then return end
    self:finish("works", text or not step.asks and "you say that it works" or nil, now)
  elseif what == "again" then
    self.tries = (self.tries or 0) + 1
    if step.again then step:again(now) elseif step.start then step:start(now) end
  elseif what == "off" and of(step, "optional", now) then
    self:finish("skipped", "not there", now)
  elseif what == "off" then
    self:finish("off", step.off and step:off(now) or "switched off until the next start", now)
  end
end

function M:stop(why)
  if self.ended then return end
  local step = self:step()
  if step and not self.note and step.finish then step:finish(0) end
  self.ended = why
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
              labels = step.labels or M.Labels }
  if not self.note then
    v.text, v.help = of(step, "text", now), of(step, "help", now)
    v.left = math.max(0, math.ceil((self.till - now) / 1000))
  end
  return v
end

return M
