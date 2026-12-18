-- Graphical backend of lua-gl for the IUP and CD libraries (selected by lua-gl.guifw).
-- Only the backend modules use a GUI library. The functions every backend provides are listed below (the backend interface).
--[[ BACKEND INTERFACE
Canvas and events
	newCanvas(cnvobj,width,height,callbacks)	Create the canvas element in cnvobj.cnv and send its events to the callbacks
	getCanvasSize(cnvobj) -> width,height		Canvas size in pixels
	redraw(cnvobj)								Draw the canvas now (calls the paint callback with the screen drawing context)
	getMouseOnCanvas(cnvobj) -> x,y				Mouse position in canvas coordinates
	setMouseOnCanvas(cnvobj,x,y)				Put the mouse pointer at the canvas coordinates
	Canvas coordinates are pixels with the origin at the top left and y increasing downwards.

Drawing context (ctx)
	A table created by the backend that represents a surface to draw on (the canvas or a printer page). The engine stores its
	view parameters in ctx.xm, ctx.ym and ctx.zoom; the backend's own fields must not use those names.
	All drawing functions take view coordinates: pixels with the origin at the bottom left and y increasing upwards.
	beginDraw(ctx,bgColor)						Start drawing: clear to the {R,G,B} background color
	endDraw(ctx)								Finish drawing (show the result)
	getContextSize(ctx) -> w,h,wmm,hmm			Size in pixels and in millimeters
	line(ctx,x1,y1,x2,y2)
	rect(ctx,x1,y1,x2,y2)						Rectangle outline, opposite corners
	box(ctx,x1,y1,x2,y2)						Filled rectangle, opposite corners
	arc(ctx,xc,yc,w,h,a1,a2)					Elliptic arc, center, width, height, angles in degrees counter clockwise from the x axis
	sector(ctx,xc,yc,w,h,a1,a2)					Filled elliptic sector
	text(ctx,x,y,str)
	image(ctx,x1,y1,x2,y2,img) -> boolean		The picture of an IMAGE object filling the rectangle (opposite corners);
												img = {obj = <the object>, cnvobj = <the canvas>}. The picture is
												cnvobj.options.imageSource(cnvobj,obj,w,h) if that gives one, else obj.image
												(base64 data). false when nothing was drawn (the rectangle is drawn instead)
												(wx also offers cnvobj.options.imageDraw: the application draws it)
	printDrawing(cnvobj,name,drawFunc) -> boolean	Get a printer page context from the user and call drawFunc(ctx) to draw on it

Visual attributes (see the functions for the attribute tables, all values are lua-gl.constants)
	getNonFilledObjAttrFunc(attr) -> function(ctx,zoom)	Sets the line attributes
	getFilledObjAttrFunc(attr) -> function(ctx,zoom)	Sets the fill attributes
	getTextAttrFunc(attr) -> function(ctx,zoom)			Sets the text attributes
	textBounds(cnvobj,attrFunc,x,y,str) -> {x1,y1,...,x4,y4}	Corners of the text box at zoom 1 with the text attributes set by attrFunc
	fontPt2Pixel(cnvobj,points) -> pixels				Font size conversion for the screen
]]

require("iuplua")
require("cdlua")
require("iupluacd")

local C = require("lua-gl.constants")
local band = require("bit").band

local iup = iup
local cd = cd

local type = type
local floor = math.floor
local tostring = tostring
local tonumber = tonumber

local M = {}
package.loaded[...] = M
if setfenv and type(setfenv) == "function" then
	setfenv(1,M)	-- Lua 5.1
else
	_ENV = M		-- Lua 5.2+
end

-- Mapping of the backend independent constants (lua-gl.constants) to the CD library values
local cdmap = {
	-- Line styles
	[C.CONTINUOUS] = cd.CONTINUOUS,
	[C.DASHED] = cd.DASHED,
	[C.DOTTED] = cd.DOTTED,
	[C.DASH_DOT] = cd.DASH_DOT,
	[C.DASH_DOT_DOT] = cd.DASH_DOT_DOT,
	-- Line join
	[C.MITER] = cd.MITER,
	[C.BEVEL] = cd.BEVEL,
	[C.ROUND] = cd.ROUND,
	-- Line cap
	[C.CAPFLAT] = cd.CAPFLAT,
	[C.CAPSQUARE] = cd.CAPSQUARE,
	[C.CAPROUND] = cd.CAPROUND,
	-- Back opacity
	[C.OPAQUE] = cd.OPAQUE,
	[C.TRANSPARENT] = cd.TRANSPARENT,
	-- Fill style
	[C.SOLID] = cd.SOLID,
	[C.HOLLOW] = cd.HOLLOW,
	[C.STIPPLE] = cd.STIPPLE,
	[C.HATCH] = cd.HATCH,
	[C.PATTERN] = cd.PATTERN,
	-- Hatch style
	[C.HORIZONTAL] = cd.HORIZONTAL,
	[C.VERTICAL] = cd.VERTICAL,
	[C.FDIAGONAL] = cd.FDIAGONAL,
	[C.BDIAGONAL] = cd.BDIAGONAL,
	[C.CROSS] = cd.CROSS,
	[C.DIAGCROSS] = cd.DIAGCROSS,
	-- Text alignment
	[C.NORTH] = cd.NORTH,
	[C.SOUTH] = cd.SOUTH,
	[C.EAST] = cd.EAST,
	[C.WEST] = cd.WEST,
	[C.NORTH_EAST] = cd.NORTH_EAST,
	[C.NORTH_WEST] = cd.NORTH_WEST,
	[C.SOUTH_EAST] = cd.SOUTH_EAST,
	[C.SOUTH_WEST] = cd.SOUTH_WEST,
	[C.CENTER] = cd.CENTER,
	[C.BASE_LEFT] = cd.BASE_LEFT,
	[C.BASE_CENTER] = cd.BASE_CENTER,
	[C.BASE_RIGHT] = cd.BASE_RIGHT,
}

-- Function to convert the lua-gl font style bit flags to the CD font style
local function cdFontStyle(style)
	local s = cd.PLAIN
	if band(style,C.BOLD) ~= 0 then s = s + cd.BOLD end
	if band(style,C.ITALIC) ~= 0 then s = s + cd.ITALIC end
	if band(style,C.UNDERLINE) ~= 0 then s = s + cd.UNDERLINE end
	if band(style,C.STRIKEOUT) ~= 0 then s = s + cd.STRIKEOUT end
	return s
end

-- Mapping of the IUP mouse buttons to the lua-gl buttons
local buttonmap = {
	[iup.BUTTON1] = C.BUTTON1,
	[iup.BUTTON2] = C.BUTTON2,
	[iup.BUTTON3] = C.BUTTON3,
}

-- Function to convert the IUP status string of a mouse event to the lua-gl status table
local function statusTable(status)
	return {
		shift = iup.isshift(status),
		ctrl = iup.iscontrol(status),
		alt = iup.isalt(status),
		sys = iup.issys(status),
		double = iup.isdouble(status),
		button1 = iup.isbutton1(status),
		button2 = iup.isbutton2(status),
		button3 = iup.isbutton3(status),
	}
end

--------------------------------------------------------------------------------------------------------------
-- CANVAS AND EVENTS
--------------------------------------------------------------------------------------------------------------

-- Function to create the canvas element and connect its events to the lua-gl engine
-- The canvas is stored in cnvobj.cnv. The host application places it in its user interface.
-- width,height is the initial size of the canvas in pixels
-- callbacks is a table with the functions the backend calls:
--[[
{
	button = function(button,pressed,x,y,status),	-- mouse button press (pressed=1) or release (pressed=0). button is a lua-gl button constant.
	motion = function(x,y,status),					-- mouse motion
	resize = function(width,height),				-- canvas size changed
	paint = function(ctx),							-- canvas needs to be drawn on the drawing context ctx
}
x,y are the canvas coordinates. status is a table with boolean keys shift, ctrl, alt, sys, double, button1, button2, button3
]]
function newCanvas(cnvobj,width,height,callbacks)
	local cnv = iup.canvas{BORDER="NO"}
	cnv.rastersize = tostring(width).."x"..tostring(height)
	cnvobj.cnv = cnv
	cnvobj.paint = callbacks.paint	-- used by redraw

	function cnv:map_cb()
		-- Double buffered CD canvas. It is the drawing context of the screen.
		cnvobj.cdbCanvas = cd.CreateCanvas(cd.IUPDBUFFER,cnv)
		cnvobj.screenCtx = {canvas = cnvobj.cdbCanvas}
	end

	function cnv:unmap_cb()
		cnvobj.cdbCanvas:Kill()
		cnvobj.cdbCanvas = nil
		cnvobj.screenCtx = nil
	end

	function cnv:resize_cb(w,h)
		callbacks.resize(w,h)
	end

	function cnv:action()
		redraw(cnvobj)
	end

	function cnv:button_cb(button,pressed,x,y,status)
		button = buttonmap[button]
		if button then
			callbacks.button(button,pressed,x,y,statusTable(status))
		end
	end

	function cnv:motion_cb(x,y,status)
		callbacks.motion(x,y,statusTable(status))
	end

	return cnv
end

-- Function to get the canvas size in pixels
function getCanvasSize(cnvobj)
	local w,h = cnvobj.cnv.rastersize:match("^(%d+)x(%d+)$")
	return tonumber(w),tonumber(h)
end

-- Function to draw the canvas now. Nothing is drawn while the canvas is not shown yet.
function redraw(cnvobj)
	if cnvobj.screenCtx then
		cnvobj.paint(cnvobj.screenCtx)
	end
end

-- Function to return the mouse position on the canvas in canvas coordinates (the same as the mouse events give)
function getMouseOnCanvas(cnvobj)
	local gx,gy = iup.GetGlobal("CURSORPOS"):match("^(-?%d%d*)x(-?%d%d*)$")
	local sx,sy = cnvobj.cnv.SCREENPOSITION:match("^(-?%d%d*),(-?%d%d*)$")
	return gx-sx,gy-sy
end

-- Function to put the mouse pointer on the canvas at the given canvas coordinates
function setMouseOnCanvas(cnvobj,x,y)
	local sx,sy = cnvobj.cnv.SCREENPOSITION:match("^(-?%d%d*),(-?%d%d*)$")
	iup.SetGlobal("CURSORPOS",tostring(sx+x).."x"..tostring(sy+y))
	return true
end

--------------------------------------------------------------------------------------------------------------
-- DRAWING. The CD coordinates have the origin at the bottom left like the view coordinates, so no conversion is needed.
--------------------------------------------------------------------------------------------------------------

function beginDraw(ctx,bgColor)
	local canvas = ctx.canvas
	canvas:Activate()
	canvas:Background(cd.EncodeColor(bgColor[1],bgColor[2],bgColor[3]))
	canvas:Clear()
end

function endDraw(ctx)
	ctx.canvas:Flush()
end

function getContextSize(ctx)
	return ctx.canvas:GetSize()
end

function line(ctx,x1,y1,x2,y2)
	ctx.canvas:Line(x1,y1,x2,y2)
end

function rect(ctx,x1,y1,x2,y2)
	ctx.canvas:Rect(x1,x2,y1,y2)
end

function box(ctx,x1,y1,x2,y2)
	ctx.canvas:Box(x1,x2,y1,y2)
end

function arc(ctx,xc,yc,w,h,a1,a2)
	ctx.canvas:Arc(xc,yc,w,h,a1,a2)
end

function sector(ctx,xc,yc,w,h,a1,a2)
	ctx.canvas:Sector(xc,yc,w,h,a1,a2)
end

function text(ctx,x,y,str)
	ctx.canvas:Text(x,y,str)
end

-- Function to print. Shows the printer dialog and calls drawFunc(ctx) with the page drawing context
function printDrawing(cnvobj,name,drawFunc)	-- the setup of guifw_wx (paper, orientation) is not supported
	local cdpr = cd.CreateCanvas(cd.PRINTER,name.." -d")
	if not cdpr then
		return false
	end
	drawFunc({canvas = cdpr})
	cdpr:Kill()
	return true
end

--------------------------------------------------------------------------------------------------------------
-- VISUAL ATTRIBUTES
-- Each function returns a closure that sets the attributes on a drawing context. The rendering loop calls it before
-- drawing the item. zoom is the number of database units per pixel, sizes given in pixels are divided by it.
--------------------------------------------------------------------------------------------------------------

-- Function to return closure for setting the attributes for text
--[[ Attributes to set are (given a table (attr) with all these keys and attributes)
* Draw color(color)	- Table with RGB e.g. {127,230,111}
* Typeface (typeface) - String containing the name of the font. If cross platform consistency is desired use "Courier", "Times" or "Helvetica".
* Style (style) - PLAIN or a sum of BOLD, ITALIC, UNDERLINE, STRIKEOUT
* Size (size) - should be a number representing the size in pixels (not points as displayed in applications)
* Alignment (align) - should be one of NORTH, SOUTH, EAST, WEST, NORTH_EAST, NORTH_WEST, SOUTH_EAST, SOUTH_WEST, CENTER, BASE_LEFT, BASE_CENTER, or BASE_RIGHT
* Orientation (orient) - angle in degrees
]]
function getTextAttrFunc(attr)
	local typeface = attr.typeface
	local style = cdFontStyle(attr.style)
	local size = attr.size
	local align = cdmap[attr.align]
	local orient = attr.orient
	local color = cd.EncodeColor(attr.color[1],attr.color[2],attr.color[3])

	return function(ctx,zoom)
		local canvas = ctx.canvas
		-- Set the font typeface, style and size (negative size is in pixels)
		canvas:Font(typeface,style,-1*floor(size/zoom))
		canvas:TextAlignment(align)
		canvas:TextOrientation(orient)
		canvas:SetForeground(color)
	end
end

-- Function to return the corners of the text box (array of 8 numbers x1,y1,...x4,y4) when the text is placed at x,y
-- The text attributes are set by calling attrFunc at zoom 1, so the result is in database units.
function textBounds(cnvobj,attrFunc,x,y,str)
	local ctx = cnvobj.screenCtx
	attrFunc(ctx,1)
	return ctx.canvas:GetTextBounds(x,y,str)
end

-- Function to convert the font size in points to pixels on the screen
function fontPt2Pixel(cnvobj,points)
	local width,height,widthmm,heightmm = cnvobj.cdbCanvas:GetSize()
	return floor(width/widthmm*(points/cd.MM2PT)+0.5)
end

-- Function to return closure for setting attributes for non filled objects
--[[ Attributes to set are: (given a table (attr) with all these keys and attributes)
* Draw color(color)	- Table with RGB e.g. {127,230,111}
* Line Style(style)	- string or a table. String should be one of CONTINUOUS, DASHED, DOTTED, DASH_DOT, DASH_DOT_DOT. A table should be an array of integers giving a dash length in pixels and then a gap length in pixels. The pattern repeats
* Line width(width) - number for width in pixels
* Line Join style(join) - should be one of the constants MITER, BEVEL, ROUND
* Line Cap style (cap) - should be one of the constants CAPFLAT, CAPROUND, CAPSQUARE
]]
function getNonFilledObjAttrFunc(attr)
	local color = cd.EncodeColor(attr.color[1],attr.color[2],attr.color[3])
	local style = type(attr.style) == "table" and attr.style or cdmap[attr.style]
	local width = attr.width
	local join = cdmap[attr.join]
	local cap = cdmap[attr.cap]

	-- Function to set the attributes when the line style is a constant
	local function nfoaNUM(ctx,zoom)
		local canvas = ctx.canvas
		canvas:SetForeground(color)
		canvas:LineStyle(style)
		canvas:LineWidth(floor(width/zoom+0.5))
		canvas:LineJoin(join)
		canvas:LineCap(cap)
	end
	-- Function to set the attributes when the line style is a table of dashes
	local function nfoaTAB(ctx,zoom)
		local canvas = ctx.canvas
		canvas:SetForeground(color)
		canvas:LineStyleDashes(style, #style)
		canvas:LineWidth(floor(width/zoom+0.5))
		canvas:LineJoin(join)
		canvas:LineCap(cap)
	end
	if type(style) == "number" then
		return nfoaNUM
	else
		return nfoaTAB
	end
end

-- Function to return closure for setting attributes for filled objects
--[[
The attributes to be set are:
* Fill Color(color)	- Table with RGB e.g. {127,230,111}
* Background Opacity (bopa) - One of the constants OPAQUE, TRANSPARENT
* Fill interior style (style) - One of the constants SOLID, HOLLOW, STIPPLE, HATCH, PATTERN
* Hatch style (hatch) (OPTIONAL) - Needed if style == HATCH. Must be one of the constants HORIZONTAL, VERTICAL, FDIAGONAL, BDIAGONAL, CROSS or DIAGCROSS
* Stipple style (stipple) (OPTIONAL) - Needed if style = STIPPLE. Should be a matrix (array of rows, top row first) of zeros (0) and ones (1). The zeros are mapped to the background color or are transparent, according to the background opacity attribute. The ones are mapped to the foreground color.
* Pattern style (pattern) (OPTIONAL) - Needed if style = PATTERN. Should be a matrix (array of rows, top row first) of {R,G,B} tables
]]
function getFilledObjAttrFunc(attr)
	local color = cd.EncodeColor(attr.color[1],attr.color[2],attr.color[3])
	local bopa = cdmap[attr.bopa]
	local style = cdmap[attr.style]
	local hatch = cdmap[attr.hatch]
	local stipple,pattern
	-- CD stores the stipple and pattern as width x height with index 0 at the bottom left
	if attr.style == C.STIPPLE then
		local h,w = #attr.stipple,#attr.stipple[1]
		stipple = cd.CreateStipple(w,h)
		for i = 0,h-1 do
			for j = 0,w-1 do
				stipple[i*w+j] = attr.stipple[h-i][j+1]
			end
		end
	end

	if attr.style == C.PATTERN then
		local h,w = #attr.pattern,#attr.pattern[1]
		pattern = cd.CreatePattern(w,h)
		for i = 0,h-1 do
			for j = 0,w-1 do
				local col = attr.pattern[h-i][j+1]
				pattern[i*w+j] = cd.EncodeColor(col[1],col[2],col[3])
			end
		end
	end

	-- Solid or hollow
	local function foaSOHO(ctx)
		local canvas = ctx.canvas
		canvas:SetForeground(color)
		canvas:BackOpacity(bopa)
		canvas:InteriorStyle(style)
	end
	local function foaST(ctx)
		local canvas = ctx.canvas
		canvas:SetForeground(color)
		canvas:BackOpacity(bopa)
		canvas:Stipple(stipple)
	end
	local function foaHA(ctx)
		local canvas = ctx.canvas
		canvas:SetForeground(color)
		canvas:BackOpacity(bopa)
		canvas:Hatch(hatch)
	end
	local function foaPA(ctx)
		local canvas = ctx.canvas
		canvas:SetForeground(color)
		canvas:BackOpacity(bopa)
		canvas:Pattern(pattern)
	end

	if attr.style == C.PATTERN then
		return foaPA
	elseif attr.style == C.STIPPLE then
		return foaST
	elseif attr.style == C.HATCH then
		return foaHA
	else
		return foaSOHO
	end
end

-- IMAGE objects: not drawn with IUP (their rectangle is drawn)
function image()
	return false
end
