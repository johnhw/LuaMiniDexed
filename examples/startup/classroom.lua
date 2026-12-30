-- classroom.lua: a box that starts the same each time, for a class or a shared room. What would change
-- how it starts, or write over a sound that is there, is not in the menus: Performance > Save > Overwrite
-- and Use at start, and the SD Card item (which unlocks a card that is read-only). New stays, so
-- each pupil can keep their work: a file of its own, with a name.
--
-- To use it: copy it to the card as SD:/lua/startup.lua (add its lines, if you have one), and restart.
-- To undo it: take that file away, over FTP or on a computer.
--
-- It takes items out of the menus, and no more: the console, FTP and MIDI do as before. A box that
-- nobody is to write to at all has boot.mode = "readonly" (docs/configuring.md).
--
-- The volume and what the MIDI and Record menus set are kept as the box was left. For the same volume
-- at each start, in minidexed.lua: sound.start_limit = 0 (it is then sound.master_volume).

local layout = require "menu.layout"
local menus = layout.Menus

layout.remove(menus.save, "@save overwrite")
layout.remove(menus.save, "@save default")              -- Use at start
layout.remove(menus.main, "@card")                      -- SD Card
-- layout.remove(menus.performance, "@performance delete")      -- Delete, if pupils are not to
