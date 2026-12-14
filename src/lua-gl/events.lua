-- Module to handle the mouse events of the canvas
-- The graphical backend (lua-gl.guifw) sends the mouse events here in canvas (screen) coordinates with the lua-gl mouse
-- button constants and a status table. This module converts the coordinates to database coordinates, runs the mouse
-- hooks and passes the event to the active handler.
-- An interactive operation (moving, dragging, drawing) pushes its handlers when it starts and pops them when it ends.
-- The handlers form a stack so the operations can nest and can end in any order.

local RENDER = require("lua-gl.render")

local table = table
local type = type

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
		button = <function>,	-- (OPTIONAL) function(button,pressed,x,y,status) called on mouse button press/release
		motion = <function>,	-- (OPTIONAL) function(x,y,status) called on mouse motion
	}
}
x,y given to the handler functions are database coordinates.
button is one of the lua-gl constants BUTTON1 (left), BUTTON2 (middle), BUTTON3 (right).
pressed is 1 for a button press and 0 for a release.
status is a table with boolean keys shift, ctrl, alt, sys, double, button1, button2, button3 (see the status functions below)
]]

-- Function to initialize (or reset) the handler stack
function init(cnvobj)
	cnvobj.handlers = {ids = 0}
end

-- Function to make the given handler functions the active handlers. Returns the ID to remove them with popHandlers
function pushHandlers(cnvobj,button,motion)
	local h = cnvobj.handlers
	h.ids = h.ids + 1
	h[#h + 1] = {
		id = h.ids,
		button = button,
		motion = motion
	}
	return h.ids
end

-- Function to remove the handlers with the given ID wherever they are in the stack
function popHandlers(cnvobj,id)
	local h = cnvobj.handlers
	for i = #h,1,-1 do
		if h[i].id == id then
			table.remove(h,i)
			return true
		end
	end
end

-- Called by the backend on a mouse button press or release. x,y are canvas coordinates
function buttonEvent(cnvobj,button,pressed,x,y,status)
	-- The handler active when the event arrived processes it even if a hook changes the handlers
	local h = cnvobj.handlers
	local active = h[#h]
	x,y = RENDER.sCoor2dCoor(cnvobj,x,y)	-- The coordinates passed to MOUSECLICKPRE and MOUSECLICKPOST are always the database coordinates
	cnvobj:processHooks("MOUSECLICKPRE",{button,pressed,x,y,status})
	if active and active.button then
		active.button(button,pressed,x,y,status)
	end
	cnvobj:processHooks("MOUSECLICKPOST",{button,pressed,x,y,status})
end

-- Called by the backend on mouse motion. x,y are canvas coordinates
function motionEvent(cnvobj,x,y,status)
	local h = cnvobj.handlers
	local active = h[#h]
	if active and active.motion then
		x,y = RENDER.sCoor2dCoor(cnvobj,x,y)
		active.motion(x,y,status)
	end
end

-- Functions to read the status table of a mouse event
function isctrl(status)
	return status.ctrl
end

function isshift(status)
	return status.shift
end

function isdouble(status)
	return status.double
end

function isalt(status)
	return status.alt
end

function issys(status)
	return status.sys
end
