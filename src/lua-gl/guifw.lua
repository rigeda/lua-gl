-- Selects the graphical backend of lua-gl. The rest of lua-gl requires this module and uses only the backend interface
-- (documented at the top of each backend module). The backends are:
--	lua-gl.guifw_wx		wxLua
--	lua-gl.guifw_iup	IUP and CD
--	lua-gl.guifw_headless	no GUI library: for scripts, tests and making SVG files (only selected as in 1. below)
-- The backend is the first of:
--	1. the one the application set before loading lua-gl:  package.loaded["lua-gl.guifw"] = require("lua-gl.guifw_wx")
--	2. wx if wxLua is already loaded (global wx), IUP if iuplua is already loaded (global iup)
--	3. wx
local backend
if type(wx) == "table" then
	backend = "lua-gl.guifw_wx"
elseif type(iup) == "table" then
	backend = "lua-gl.guifw_iup"
else
	backend = "lua-gl.guifw_wx"
end

return require(backend)
