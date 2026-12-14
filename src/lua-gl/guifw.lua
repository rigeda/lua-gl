-- Module containing all graphical and user interface manipulation functions for IUP and CD library.
-- This module aims to abstract away the underlying framework of IUP and CD libraries

require("iuplua")
require("iupluaimglib")
require("cdlua")
require("iupluacd")

local coorc = require("lua-gl.CoordinateCalc")
local C = require("lua-gl.constants")
local band = require("bit").band

local iup = iup
local cd = cd

local type = type
local pairs = pairs
local floor = math.floor
local abs = math.abs
local tostring = tostring
local tonumber = tonumber

local print = print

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

-- Function to create the canvas element and connect its events to the lua-gl engine
-- The canvas is stored in cnvobj.cnv. The host application places it in its user interface.
-- width,height is the initial size of the canvas in pixels
-- callbacks is a table with the functions the backend calls:
--[[
{
	button = function(button,pressed,x,y,status),	-- mouse button press (pressed=1) or release (pressed=0). button is a lua-gl button constant.
	motion = function(x,y,status),					-- mouse motion
	resize = function(width,height),				-- canvas size changed
	paint = function(),								-- canvas needs to be drawn
}
x,y are the canvas coordinates. status is a table with boolean keys shift, ctrl, alt, sys, double, button1, button2, button3
]]
function newCanvas(cnvobj,width,height,callbacks)
	local cnv = iup.canvas{BORDER="NO"}
	cnv.rastersize = tostring(width).."x"..tostring(height)
	cnvobj.cnv = cnv

	function cnv:map_cb()
		cnvobj.cdbCanvas = cd.CreateCanvas(cd.IUPDBUFFER,cnv)
	end

	function cnv:unmap_cb()
		cnvobj.cdbCanvas:Kill()
		cnvobj.cdbCanvas = nil
	end

	function cnv:resize_cb(w,h)
		callbacks.resize(w,h)
	end

	function cnv:action()
		callbacks.paint()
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

-- Function to return the mouse position on the canvas. The returned coordinates are the same that would have been returned on the 
-- motion_cb or button_cb callback functions
function getMouseOnCanvas(cnvobj)
	local gx,gy = iup.GetGlobal("CURSORPOS"):match("^(-?%d%d*)x(-?%d%d*)$")
	--print("CURSOR POSITION: ",gx,gy)
	local sx,sy = cnvobj.cnv.SCREENPOSITION:match("^(-?%d%d*),(-?%d%d*)$")
	return gx-sx,gy-sy
end

-- Function to put the mouse curson on the canvas on the given coordinates.
-- The coordinates x,y should be the coordinates on the canvas equivalent to the ones returned in the motion_cb and button_cb callbacks
function setMouseOnCanvas(cnvobj,x,y)
	local sx,sy = cnvobj.cnv.SCREENPOSITION:match("^(-?%d%d*),(-?%d%d*)$")
	iup.SetGlobal("CURSORPOS",tostring(sx+x).."x"..tostring(sy+y))
	return true
end

-- Function to convert the button_cb/motion_cb returned coordinates to database coordinates
function sCoor2dCoor(cnvobj,x,y)
	y = cnvobj.cdbCanvas:UpdateYAxis(y)
	local vp = cnvobj.viewPort
	local xm = vp.xmin
	local ym = vp.ymin
	local zoom = (vp.xmax-xm+1)/(cnvobj.width)
	y = floor(y*zoom+ym)
	x = floor(x*zoom+xm)
	return x,y
end

-- Function to convert the database coordinate to the canvas on screen coordinate
function dCoor2sCoor(cnvobj,x,y)
	local vp = cnvobj.viewPort
	local xm = vp.xmin
	local ym = vp.ymin
	local zoom = (vp.xmax-xm+1)/(cnvobj.width)
	x = floor((x-xm)/zoom)
	y = floor((y-ym)/zoom)
	y = cnvobj.cdbCanvas:UpdateYAxis(y)
	return x,y
end

-- Function to decode the viewport and provide the xmin,xmax,ymin,ymax and zoom parameters
-- viewport has 3 parameters in it:
-- xmin - minimum x coordinate in viewport
-- xmax - maximum x coordinate in viewport
-- ymin - minimum y coordinate in viewport
function viewportPara(cnvobj,vp)
	local xm = vp.xmin
	local ym = vp.ymin
	local xmax = vp.xmax
	local zoom = (xmax-xm+1)/(cnvobj.width)
	local ymax = floor(zoom*cnvobj.height+ym-1)	
	return xm,xmax,ym,ymax,zoom
end

-- Set of functions to setup attributes of something that is being drawn. Each function returns a closure (function with associated up values). The rendering loop just calls the function before drawing it
--[[
There are 6 types of items for which attributes need to be set:
		- Non filled object		(1)
		- Blocking rectangle	(2)	-- attribute set using getNonFilledObjAttrFunc function
		- Filled object			(3)
		- Normal Connector		(4)	-- attribute set using getNonFilledObjAttrFunc function
		- Jumping Connector		(5)	-- attribute set using getNonFilledObjAttrFunc function
		- Text					(6)	-- attribute set using getTextAttrFunc function
	So there are 2 functions below:
]]

-- Function to return closure for setting the attributes for text
--[[ Attributes to set are (given a table (attr) with all these keys and attributes)
* Draw color(color)	- Table with RGB e.g. {127,230,111}
* Typeface (typeface) - String containing the name of the font. If cross platform consistency is desired use "Courier", "Times" or "Helvetica".
* Style (style) - should be a combination of BOLD, ITALIC, PLAIN, UNDERLINE, STRIKEOUT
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
	
	return function(canvas,zoom)
		-- Set the font typeface, style and size
		canvas:Font(typeface,style,-1*floor(size/zoom))
		-- Set the text alignment
		canvas:TextAlignment(align)
		-- Set the text orientation
		canvas:TextOrientation(orient)
		-- Set the color of the text
		canvas:SetForeground(color)
	end	
end

-- Function to get the font properties
function getFont(cnv)
	return cnv:GetFont()
end

-- Function to convert the font size in points to pixels
function fontPt2Pixel(cnvobj,points,canvas)
	canvas = canvas or cnvobj.cdbCanvas
	local width,height,widthmm,heightmm = canvas:GetSize()
	return floor(width/widthmm*(points/cd.MM2PT)+0.5)
end

-- Function to return closure for setting attributes for non filled objects
--[[ Attributes to set are: (given a table (attr) with all these keys and attributes)
* Draw color(color)	- Table with RGB e.g. {127,230,111}
* Line Style(style)	- string or a table. String should be one of CONTINUOUS, DASHED, DOTTED, DASH_DOT, DASH_DOT_DOT. FOr table it should be array of integers specifying line length in pixels and then space length in pixels. Pattern repeats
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

	-- Function to set the attributes when the line style is a number
	local function nfoaNUM(canvas,zoom)
		-- Set the foreground color
		canvas:SetForeground(color)
		-- Set the line style
		canvas:LineStyle(style)
		-- Set line width
		canvas:LineWidth(floor(width/zoom+0.5))
		-- Set Line Join
		canvas:LineJoin(join)
		-- Set Line cap
		canvas:LineCap(cap)
	end
	-- Function to set the attributes when the line style is a table
	local function nfoaTAB(canvas,zoom)
		-- Set the foreground color
		canvas:SetForeground(color)
		-- Set the line style
		canvas:LineStyleDashes(style, #style)
		-- Set line width
		canvas:LineWidth(floor(width/zoom+0.5))
		-- Set Line Join
		canvas:LineJoin(join)
		-- Set Line cap
		canvas:LineCap(cap)	
	end
	if type(style) == "number" then
		return nfoaNUM
	else
		return nfoaTAB
	end
end

-- Function to return closure for setting attributes for non filled objects
--[[
The attributes to be set are:
* Fill Color(color)	- Table with RGB e.g. {127,230,111}
* Background Opacity (bopa) - One of the constants OPAQUE, TRANSPARENT	
* Fill interior style (style) - One of the constants SOLID, HOLLOW, STIPPLE, HATCH, PATTERN
* Hatch style (hatch) (OPTIONAL) - Needed if style == HATCH. Must be one of the constants HORIZONTAL, VERTICAL, FDIAGONAL, BDIAGONAL, CROSS or DIAGCROSS
* Stipple style (stipple) (OPTIONAL) - Needed if style = STIPPLE. Should be a  wxh matrix of zeros (0) and ones (1). The zeros are mapped to the background color or are transparent, according to the background opacity attribute. The ones are mapped to the foreground color.
* Pattern style (pattern) (OPTIONAL) - Needed if style = PATTERN. Should be a wxh color matrix of tables with RGB numbers`
]]
function getFilledObjAttrFunc(attr)
	local color = cd.EncodeColor(attr.color[1],attr.color[2],attr.color[3])
	local bopa = cdmap[attr.bopa]
	local style = cdmap[attr.style]
	local hatch = cdmap[attr.hatch]
	local stipple,pattern
	-- The stipple and pattern matrices are given as rows from top to bottom. CD stores them as width x height with
	-- index 0 at the bottom left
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

	local function foaSOHO(canvas)
		-- Set the foreground color
		canvas:SetForeground(color)
		-- Set the background opacity
		canvas:BackOpacity(bopa)
		-- Set interior style
		canvas:InteriorStyle(style)		
	end
	local function foaST(canvas)
		-- Set the foreground color
		canvas:SetForeground(color)		
		-- Set the background opacity
		canvas:BackOpacity(bopa)
		-- Set the stipple
		canvas:Stipple(stipple)		
	end
	local function foaHA(canvas)
		-- Set the foreground color
		canvas:SetForeground(color)		
		-- Set the background opacity
		canvas:BackOpacity(bopa)
		-- Set the hatch style
		canvas:Hatch(hatch)
	end
	local function foaPA(canvas)
		-- Set the foreground color
		canvas:SetForeground(color)		
		-- Set the background opacity
		canvas:BackOpacity(bopa)
		-- Set the pattern style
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

-- to draw grid
-- One experiment was to draw the grid using a stipple but was told there is no guaranteed way to align the stipple pattern to
-- known canvas coordinates so always drawing the grid manually
local function drawGrid(cnv,cnvobj,bColore,br,bg,bb,xmin,xmax,ymin,ymax,zoom)
	--print("DRAWGRID!")
    --local w,h = cnvobj.width, cnvobj.height
	local w,h = cnv:GetSize()
    local x,y
    local grid_x = cnvobj.grid.grid_x
    local grid_y = cnvobj.grid.grid_y
	
	if cnvobj.viewOptions.gridMode == 1 then
		--print("Set dotted grid!")
		cnv:SetForeground(cd.EncodeColor(255-br,255-bg,255-bb))	-- Bitwise NOT of the background color
		--cnv:LineStyleDashes({1,grid_x-1},2)
		-- Set the new custom line style
		cnv:LineStyle(cd.CONTINUOUS)
		cnv:LineWidth(1)
		cnv:LineJoin(cd.MITER)
		cnv:LineCap(cd.CAPFLAT)
		local yi,yf = floor(ymin/grid_y)*grid_y,ymax
		local mult = 1
		while floor(mult*grid_y/zoom) < 5 do
			mult = mult + 1
		end
		local yp = floor((yi-ymin)/zoom)
		cnv:Line(0,yp,w,yp)
		for y=yi+mult*grid_y, yf, mult*grid_y do
			yp = floor((y-ymin)/zoom)
			cnv:Line(0,yp,w,yp)
		end
		-- Now draw the background rectangles
		cnv:SetForeground(bColore)
		cnv:BackOpacity(cd.OPAQUE)
		cnv:InteriorStyle(cd.SOLID)	
		local xi,xf = floor(xmin/grid_x)*grid_x,xmax
		local xp = floor((xi-xmin)/zoom)
		mult = 1
		while floor(mult*grid_x/zoom) < 5 do
			mult = mult + 1
		end
		local fac =mult* grid_x-xmin
		cnv:Box(xp+1,floor((xi+fac)/zoom)-1,0,h)
		for x = xi+mult*grid_x,xf,mult*grid_x do
			xp = floor((x-xmin)/zoom)
			cnv:Box(xp+1, floor((x+fac)/zoom)-1, 0, h)
		end
	else
		cnv:SetForeground(cd.EncodeColor(255-br,255-bg,255-bb))	-- Bitwise NOT of the background color
		cnv:LineStyle(cd.CONTINUOUS)
		cnv:LineWidth(1)
		cnv:LineJoin(cd.MITER)
		cnv:LineCap(cd.CAPFLAT)
		--first for loop to draw horizontal line
		local yi,yf = floor(ymin/grid_y)*grid_y,ymax
		local mult = 1
		while floor(mult*grid_y/zoom) < 5 do
			mult = mult + 1
		end
		local yp = floor((yi-ymin)/zoom)
		cnv:Line(0,yp,w,yp)
		for y=yi+mult*grid_y, yf, mult*grid_y do
			yp = floor((y-ymin)/zoom)
			cnv:Line(0,yp,w,yp)
		end
		-- for loop used to draw vertical line
		local xi,xf = floor(xmin/grid_x)*grid_x,xmax
		local xp = floor((xi-xmin)/zoom)
		mult = 1
		while floor(mult*grid_x/zoom) < 5 do
			mult = mult + 1
		end
		local fac =mult* grid_x-xmin
		cnv:Line(xp,0,xp,h)
		for x = xi+mult*grid_x,xf,mult*grid_x do
			xp = floor((x-xmin)/zoom)
			cnv:Line(xp,0,xp,h)
		end
	end
end

function  render(cnvobj,cd_bcanvas, vp, showGrid)
	cd_bcanvas = cd_bcanvas or cnvobj.cdbCanvas
	local attr = cnvobj.attributes
	local vOptions = cnvobj.viewOptions
	local jdx = vOptions.junction.dx
	local jdy = vOptions.junction.dy
	local jshape = vOptions.junction.shape
	local bColor = vOptions.backgroundColor
	local bColore = cd.EncodeColor(bColor[1], bColor[2], bColor[3])

	cd_bcanvas:Activate()
	cd_bcanvas:Background(bColore)
	cd_bcanvas:Clear()
	
	local width,height = cd_bcanvas:GetSize()
	
	vp = vp or cnvobj.viewPort
	local xm = vp.xmin
	local ym = vp.ymin
	local xmax = vp.xmax
	local zoom = (xmax-xm+1)/(width)
	local ymax = floor(zoom*height+ym-1)
	
	if (type(showGrid) == "boolean" and showGrid) or (type(showGrid) ~= "boolean" and cnvobj.viewOptions.gridVisibility) then
		drawGrid(cd_bcanvas,cnvobj,bColore,bColor[1], bColor[2], bColor[3],xm,xmax,ym,ymax,zoom)
	end
	-- Now loop through the order array to draw every element in order
	local vAttr = -1		-- Special case number which forces the run of the next visual attributes run
	local shape,cshape
	local order = cnvobj.drawn.order
	local x1,y1,x2,y2
	local item
	local segs
	local juncs
	local s
	for i = 1,#order do
		item = order[i].item
		if order[i].type == "object" then
			-- This is an object
			--cd_bcanvas:SetForeground(cd.EncodeColor(0, 162, 232))
			-- Run the visual attributes
			shape = attr.visualAttr[item] or M[item.shape]	-- validity is not checked for the registered shape structure
			if vAttr == -1 or vAttr ~= shape.vAttr then
				vAttr = shape.vAttr
				shape.visualAttr(cd_bcanvas,zoom)
			end
			x1,y1 = item.x,item.y
			--[[
			y2 = {}
			for j = 1,#y1 do
				y2[j] = cnvobj.height - y1[j]
			end
			]]
			
			M[item.shape].draw(cnvobj,cd_bcanvas,x1,y1,item,zoom,xm,ym)
		else
			-- This is a connector
			--cd_bcanvas:SetForeground(cd.EncodeColor(255, 128, 0))
			cshape = attr.visualAttr[item] or M.CONN
			if vAttr == -1 or vAttr ~= cshape.vAttr then
				vAttr = cshape.vAttr
				cshape.visualAttr(cd_bcanvas,zoom)
			end
			segs = item.segments
			for j = 1,#segs do
				s = segs[j]
				shape = attr.visualAttr[s] or M.CONN
				if vAttr == -1 or vAttr ~= shape.vAttr then
					vAttr = shape.vAttr
					shape.visualAttr(cd_bcanvas,zoom)
				end
				x1,y1,x2,y2 = s.start_x,s.start_y,s.end_x,s.end_y
				--y1 = cnvobj.height - y1
				--y2 = cnvobj.height - y2
				M.CONN.draw(cnvobj,cd_bcanvas,x1,y1,x2,y2,zoom,xm,ym)
			end
			-- Draw the junctions
			if jdx~=0 and jdy~=0 then
				if vAttr == -1 or vAttr ~= cshape.vAttr then
					vAttr = cshape.vAttr
					cshape.visualAttr(cd_bcanvas,zoom)
				end
				cd_bcanvas:InteriorStyle(cd.SOLID)	-- This doesn't effect the current vAttr because connector attribute is for non filled object		
				juncs = item.junction
				for j = 1,#juncs do
					x1,y1 = {juncs[j].x-jdx,juncs[j].x+jdx},{juncs[j].y-jdy,juncs[j].y+jdy}
					--y1[1] = cnvobj.height - y1[1]
					--y1[2] = cnvobj.height - y1[2]
					M.FILLEDELLIPSE.draw(cnvobj,cd_bcanvas,x1,y1,item,zoom,xm,ym)
				end
			end
		end
	end
	cd_bcanvas:Flush()
end

function update(cnvobj)
	render(cnvobj)
end

-- The margins are provided in mm
function doprint(cnvobj,name,marginLeft,marginRight,marginUp,marginDown)
	name = name or "Lua-GL drawing"
	-- Figure out the maximum extremes
	local xmin,xmax,ymin,ymax
	local order = cnvobj.drawn.order
	if #order == 0 then return false end
	xmin,ymin = order[1].item.x[1],order[1].item.y[1]
	xmax,ymax = xmin,ymin
	for i = 1,#order do
		if order[i].type == "object" then
			local x,y = order[i].item.x,order[i].item.y
			for j = 1,#x do
				if x[j] < xmin then
					xmin = x[j]
				end
				if x[j] > xmax then
					xmax = x[j]
				end
				if y[j] < ymin then
					ymin = y[j]
				end
				if y[j] > ymax then
					ymax = y[j]
				end
			end
		elseif order[i].type == "connector" then
			local segs = order[i].item.segments
			for j = 1,#segs do
				if segs[j].start_x < xmin then
					xmin = segs[j].start_x
				end
				if segs[j].start_x > xmax then
					xmax = segs[j].start_x
				end
				if segs[j].end_x < xmin then
					xmin = segs[j].end_x
				end
				if segs[j].end_x > xmax then
					xmax = segs[j].end_x
				end
				if segs[j].start_y < ymin then
					ymin = segs[j].start_y
				end
				if segs[j].start_y > ymax then
					ymax = segs[j].start_y
				end
				if segs[j].end_y < ymin then
					ymin = segs[j].end_y
				end
				if segs[j].end_y > ymax then
					ymax = segs[j].end_y
				end
			end
		end
	end
	local cdpr = cd.CreateCanvas(cd.PRINTER,name.." -d")
	if not cdpr then
		--print("Could not get the print canvas")
		return false
	end
	local w,h,wm,hm = cdpr:GetSize()
	local mL = floor(w/wm*marginLeft+0.5)
	local mR = floor(w/wm*marginRight+0.5)
	local mU = floor(h/hm*marginUp+0.5)
	local mD = floor(h/hm*marginDown+0.5)
	
	local dx = xmax-xmin+1
	local dy = ymax-ymin+1
	
	if dy/dx>(h-mU-mD)/(w-mL-mR) then
		-- y dimension is more so set xmax so that whole y is visible
		-- y direction fits
		ymin = ymin - floor(dy/(h-mD-mU)*mD+0.5)
		--ymax = ymax + mU
		local mLN = floor((w-(h-mU-mD)/dy*dx)/2)
		if mLN < mL then
			xmin = xmin - floor(dy/(h-mD-mU)*mL+0.5)
			xmax = xmax + floor(dy/(h-mD-mU)*(w-mL)+0.5)-dx
		else
			xmin = xmin - floor(dy/(h-mD-mU)*mLN+0.5)
			xmax = xmax + floor(dy/(h-mD-mU)*(w-mLN)+0.5)-dx
		end
	else
		-- x direction fits
		xmin = xmin - floor(dx/(w-mL-mR)*mL+0.5)
		xmax = xmax + floor(dx/(w-mL-mR)*mR+0.5)
		local mDN = floor((h-(w-mL-mR)/dx*dy)/2+0.5)
		if mDN < mD then
			ymin = ymin - floor(dx/(w-mL-mR)*mD+0.5)
		else
			ymin = ymin - floor(dx/(w-mL-mR)*mDN+0.5)
		end
	end
	local vp = {
		xmin = xmin,
		xmax = xmax,
		ymin = ymin
	}
	--print(cdpr.rastersize)
	render(cnvobj,cdpr,vp,false)
	cdpr:Kill()	
end

function init(cnvobj)
	local t = {}
	for k,v in pairs(C) do
		t[k] = v
	end
	cnvobj.viewOptions.constants = t
end
