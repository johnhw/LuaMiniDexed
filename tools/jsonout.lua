-- jsonout.lua: a Lua value as JSON on one line, for the tools that export
-- the Pi's tables (export-schema.lua, export-editor-schema.lua): the Pi's
-- own writer (src/lua/json.lua; package.path must find it).
--
--   local json = require "jsonout"
--   json(value)          the JSON text, on one line

return require("json").encode
