-- Module to handle the mouse events of the canvas
-- The graphical backend (lua-gl.guifw) sends the mouse events here in canvas (screen) coordinates with the lua-gl mouse
-- button constants and a status table. This module converts the coordinates to database coordinates, runs the mouse
-- hooks and passes the event to the active handler.
-- An interactive operation (moving, dragging, drawing) pushes its handlers when it starts and pops them when it ends.
-- The handlers form a stack so the operations can nest and can end in any order.

local RENDER = require("lua-gl.render")
local LOG = require("lua-gl.logger")

local table = table
local type = type
local xpcall = xpcall
local pcall = pcall
local require = require
local utility	-- lua-gl.utility, loaded when needed (it is not needed to load this module)
local error = error
local tostring = tostring
local ipairs = ipairs
local traceback = debug.traceback

local M = {}
package.loaded[...] = M
if setfenv and type(setfenv) == "function" then
	setfenv(1,M)	-- Lua 5.1
else
	_ENV = M		-- Lua 5.2+
end

--[[ cnvobj.handlers is an array (stack) of handler structures. The last one is the active one.
{
	ids = <integer>,		-- Counter to generate the unique handler IDs
	[i] = {
		id = <integer>,		-- Unique ID of the handler, returned by pushHandlers
		name = <string>,	-- Name of the operation (for the log)
		button = <function>,	-- (OPTIONAL) function(button,pressed,x,y,status) called on mouse button press/release
		motion = <function>,	-- (OPTIONAL) function(x,y,status) called on mouse motion
		finish = <function>,	-- (OPTIONAL) function that ends the operation. Called if a handler raises an error
	},
	depth = <integer>,		-- Number of events being processed now (more than 1 means an event arrived while another was processed)
	aborted = <table>,		-- IDs of the handlers removed after an error (their operation may still pop them)
}
If a handler raises an error its operation is ended (see abortOperation) so that the following mouse events do not
repeat the error, then the error is raised.
x,y given to the handler functions are database coordinates.
button is one of the lua-gl constants BUTTON1 (left), BUTTON2 (middle), BUTTON3 (right).
pressed is 1 for a button press and 0 for a release.
status is a table with boolean keys shift, ctrl, alt, sys, double, button1, button2, button3 (see the status functions below)
]]

-- Function to initialize (or reset) the handler stack
function init(cnvobj)
	cnvobj.handlers = {ids = 0, depth = 0, aborted = {}}
end

-- Function to describe the handler stack for the log
local function stackNames(h)
	local t = {}
	for i = 1,#h do
		t[i] = (h[i].name or "?").."#"..h[i].id
	end
	return "["..table.concat(t,",").."]"
end

-- Function to process an event with f(...). Counts the events being processed and logs a warning for an event that
-- arrives while another one is processed. An error is logged with its traceback and raised again.
local function process(cnvobj,what,f,...)
	local h = cnvobj.handlers
	local log = LOG.get(cnvobj)
	h.depth = h.depth + 1
	if h.depth > 1 then
		log:warn("Re-entrant event: %s arrived while %d other event(s) are processed. Handlers %s",what,h.depth-1,stackNames(h))
	end
	local ok,err = xpcall(f,traceback,...)
	h.depth = h.depth - 1
	if not ok then
		log:error("Error processing %s: %s",what,tostring(err))
		error(err,0)
	end
end

-- Function to make the given handler functions the active handlers. Returns the ID to remove them with popHandlers
-- name is the name of the operation, for the log. finish is the function that ends the operation
function pushHandlers(cnvobj,button,motion,name,finish)
	local h = cnvobj.handlers
	h.ids = h.ids + 1
	h[#h + 1] = {
		id = h.ids,
		name = name,
		button = button,
		motion = motion,
		finish = finish,
	}
	LOG.get(cnvobj):info("Start %s#%d. Handlers %s",tostring(name),h.ids,stackNames(h))
	return h.ids
end

-- Function to remove the handlers with the given ID wherever they are in the stack
function popHandlers(cnvobj,id)
	local h = cnvobj.handlers
	for i = #h,1,-1 do
		if h[i].id == id then
			local name = h[i].name
			table.remove(h,i)
			LOG.get(cnvobj):info("End %s#%d. Handlers %s",tostring(name),id,stackNames(h))
			return true
		end
	end
	if h.aborted[id] then
		h.aborted[id] = nil	-- already removed after an error
		return true
	end
	LOG.get(cnvobj):warn("popHandlers: handlers #%s are not in the stack %s",tostring(id),stackNames(h))
end

-- Function to remove the operation with the finish function from cnvobj.op and stop its undo recording. Used when the
-- operation could not be ended by its finish function
local function dropOperation(cnvobj,finish)
	local op = cnvobj.op
	for i = #op,2,-1 do
		if op[i].finish == finish then
			table.remove(op,i)
		end
	end
	local h = cnvobj.handlers
	for i = #h,1,-1 do
		if h[i].finish == finish then
			table.remove(h,i)
		end
	end
	utility = utility or require("lua-gl.utility")
	utility.abortUndo(cnvobj)
end

-- Function to end the operation of the handler entry after one of its handlers raised an error: the handlers are
-- removed and the operation's finish function is called. If that fails too the operation is dropped.
function abortOperation(cnvobj,entry)
	local h = cnvobj.handlers
	local log = LOG.get(cnvobj)
	for i = #h,1,-1 do
		if h[i] == entry then
			table.remove(h,i)
			h.aborted[entry.id] = true
		end
	end
	log:warn("Ending the operation %s#%d after the error. Handlers %s",tostring(entry.name),entry.id,stackNames(h))
	if entry.finish then
		local ok,err = xpcall(entry.finish,traceback)
		if not ok then
			log:error("The operation %s#%d could not be ended, it is dropped: %s",tostring(entry.name),entry.id,tostring(err))
			dropOperation(cnvobj,entry.finish)
		end
	end
	pcall(cnvobj.refresh,cnvobj)
end

-- Function to end all the operations in progress (cnvobj.op) with their finish functions. An operation whose finish
-- fails or does not end it is dropped, so this always ends.
function finishOperations(cnvobj)
	local op = cnvobj.op
	local log = LOG.get(cnvobj)
	while #op > 1 do
		local n = #op
		local finish = op[n].finish
		if type(finish) == "function" then
			local ok,err = xpcall(finish,traceback)
			if not ok then
				log:error("Error ending the operation %s: %s",tostring(op[n] and op[n].mode),tostring(err))
			end
		end
		if #op >= n then
			log:warn("The operation %s did not end, it is dropped",tostring(op[n].mode))
			if type(finish) == "function" then
				dropOperation(cnvobj,finish)
			end
			if #op >= n then
				table.remove(op,n)
			end
		end
	end
end

-- Function to call a handler of an operation. If it raises an error the operation is ended and the error raised
local function callHandler(cnvobj,entry,f,...)
	local ok,err = xpcall(f,traceback,...)
	if not ok then
		LOG.get(cnvobj):error("Error in the handler of %s#%d: %s",tostring(entry.name),entry.id,tostring(err))
		abortOperation(cnvobj,entry)
		error(err,0)
	end
end

-- Function to describe the status table for the log
local function statusString(status)
	local s = ""
	for _,k in ipairs{"shift","ctrl","alt","sys","double","button1","button2","button3"} do
		if status and status[k] then
			s = s..k.." "
		end
	end
	return s
end

-- Called by the backend on a mouse button press or release. x,y are canvas coordinates
function buttonEvent(cnvobj,button,pressed,x,y,status)
	-- The handler active when the event arrived processes it even if a hook changes the handlers
	local h = cnvobj.handlers
	local active = h[#h]
	local sx,sy = x,y
	x,y = RENDER.sCoor2dCoor(cnvobj,x,y)	-- The coordinates passed to MOUSECLICKPRE and MOUSECLICKPOST are always the database coordinates
	local what = "button "..tostring(button).." "..(pressed == 1 and "press" or "release")
	LOG.get(cnvobj):debug("%s at canvas %s,%s database %s,%s status {%s} to %s",what,tostring(sx),tostring(sy),tostring(x),tostring(y),
		statusString(status),active and (tostring(active.name).."#"..active.id) or "none")
	process(cnvobj,what,function()
		cnvobj:processHooks("MOUSECLICKPRE",{button,pressed,x,y,status})
		if active and active.button then
			callHandler(cnvobj,active,active.button,button,pressed,x,y,status)
		end
		cnvobj:processHooks("MOUSECLICKPOST",{button,pressed,x,y,status})
	end)
end

-- Called by the backend on mouse motion. x,y are canvas coordinates
function motionEvent(cnvobj,x,y,status)
	local h = cnvobj.handlers
	local active = h[#h]
	local sx,sy = x,y
	x,y = RENDER.sCoor2dCoor(cnvobj,x,y)
	if active and active.motion then
		LOG.get(cnvobj):debug("motion at canvas %s,%s database %s,%s to %s#%d",tostring(sx),tostring(sy),tostring(x),tostring(y),tostring(active.name),active.id)
		process(cnvobj,"motion",callHandler,cnvobj,active,active.motion,x,y,status)
	end
	-- The MOUSEMOTION hooks get every motion, after the active handler (database coordinates)
	for i = 1,#cnvobj.hook do
		if cnvobj.hook[i].key == "MOUSEMOTION" then
			cnvobj:processHooks("MOUSEMOTION",{x,y,status})
			break
		end
	end
end

-- Functions to read the status table of a mouse event
-- true when Ctrl was down in the mouse event's status
function isctrl(status)
	return status.ctrl
end

-- true when Shift was down in the mouse event's status
function isshift(status)
	return status.shift
end

-- true when the mouse event's status is a double click
function isdouble(status)
	return status.double
end

-- true when Alt was down in the mouse event's status
function isalt(status)
	return status.alt
end

-- true when the system key (Windows / Command) was down in the mouse event's status
function issys(status)
	return status.sys
end
