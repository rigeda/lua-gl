-- Logging of lua-gl
-- lua-gl does not create a logger. The application can give one to lua-gl.new as the logger option, or set it later
-- in cnvobj.logger. Any object with the LuaLogging logger methods works:
--	logger:debug(fmt,...), logger:info(fmt,...), logger:warn(fmt,...), logger:error(fmt,...), logger:fatal(fmt,...)
-- fmt and the following arguments are formatted with string.format. fmt can also be a function that returns the message;
-- it is called only if the level is enabled, so it is used for messages that are expensive to make.
-- Example with LuaLogging:
--	local logger = require("logging.file"){filename = "luagl.log", logPattern = "%date %level %message\n"}
--	logger:setLevel(logger.DEBUG)
--	cnvobj = LGL.new{logger = logger, ...}
-- What lua-gl logs:
--	DEBUG	mouse events, the handler receiving them, hooks run, undo recording
--	INFO	interactive operations starting and ending (handlers pushed and popped)
--	WARN	an event that arrives while another event is being processed (re-entrant event)
--	ERROR	errors in event handlers and hooks with their traceback, and inconsistent drawing data

local type = type

local M = {}
package.loaded[...] = M
if setfenv and type(setfenv) == "function" then
	setfenv(1,M)	-- Lua 5.1
else
	_ENV = M		-- Lua 5.2+
end

local function nop() end
local nolog = {debug = nop, info = nop, warn = nop, error = nop, fatal = nop}

-- Function to return the logger of the canvas object (a logger that does nothing if the application did not give one)
function get(cnvobj)
	return cnvobj.logger or nolog
end
