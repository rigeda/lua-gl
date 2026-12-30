-- Module to render the drawing. It is independent of the graphical backend.
-- It holds the registry of the shape drawing functions, the view transformation (viewport, zoom and the conversion between
-- canvas and database coordinates), the drawing functions the shapes use, the grid, and the print layout.
-- The backend (lua-gl.guifw) only provides drawing primitives in view coordinates.
--[[ COORDINATE SYSTEMS
* Database coordinates: the coordinates stored in cnvobj.drawn. y increases upwards.
* View coordinates: pixels on the drawing context, origin at the bottom left, y increases upwards. These are what the
  backend drawing primitives take.
* Canvas coordinates: pixels on the canvas, origin at the top left, y increases downwards. These are what the backend gives
  with the mouse events and getMouseOnCanvas.
The viewport (cnvobj.viewPort) gives which database coordinates are visible: xmin,ymin is at the bottom left of the canvas and
xmax at the right edge. The zoom (database units per pixel) follows from xmax and the canvas width.
]]

local GUIFW = require("lua-gl.guifw")
local C = require("lua-gl.constants")

local type = type
local floor = math.floor
local abs = math.abs
local huge = math.huge
local setmetatable = setmetatable
local pairs = pairs
local require = require

local M = {}
package.loaded[...] = M
if setfenv and type(setfenv) == "function" then
	setfenv(1,M)	-- Lua 5.1
else
	_ENV = M		-- Lua 5.2+
end

--[[ Registry of the drawing information of every shape. The shape modules fill it in their init functions.
shapes[<shape name>] = {
	draw = <function>,		-- function(cnvobj,ctx,x,y,obj,zoom,xm,ym) draws the object using the drawing functions below.
							-- x,y are the coordinate arrays of the object. For the connector entry (CONN) the arguments are (cnvobj,ctx,x1,y1,x2,y2,zoom,xm,ym)
	visualAttr = <function>,	-- default visual attribute function (from guifw.get*AttrFunc)
	vAttr = <integer>,		-- index in viewOptions.visualProp of the default attributes
	attr = <table>			-- the default attributes table
}
The key CONN holds the information to draw connector segments.
]]
shapes = {}

--------------------------------------------------------------------------------------------------------------
-- VIEW TRANSFORMATION
--------------------------------------------------------------------------------------------------------------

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

-- Function to convert canvas coordinates (as given by the mouse events) to database coordinates
function sCoor2dCoor(cnvobj,x,y)
	y = cnvobj.height - 1 - y	-- View coordinates have y upwards
	local vp = cnvobj.viewPort
	local xm = vp.xmin
	local ym = vp.ymin
	local zoom = (vp.xmax-xm+1)/(cnvobj.width)
	y = floor(y*zoom+ym)
	x = floor(x*zoom+xm)
	return x,y
end

-- Function to convert database coordinates to canvas coordinates
function dCoor2sCoor(cnvobj,x,y)
	local vp = cnvobj.viewPort
	local xm = vp.xmin
	local ym = vp.ymin
	local zoom = (vp.xmax-xm+1)/(cnvobj.width)
	x = floor((x-xm)/zoom)
	y = floor((y-ym)/zoom)
	y = cnvobj.height - 1 - y
	return x,y
end

--------------------------------------------------------------------------------------------------------------
-- DRAWING FUNCTIONS FOR THE SHAPES (database coordinates)
-- ctx is the drawing context passed to the shape draw function. render sets ctx.xm, ctx.ym and ctx.zoom.
--------------------------------------------------------------------------------------------------------------

-- Line from x1,y1 to x2,y2
function line(ctx,x1,y1,x2,y2)
	local xm,ym,zoom = ctx.xm,ctx.ym,ctx.zoom
	GUIFW.line(ctx,floor((x1-xm)/zoom),floor((y1-ym)/zoom),floor((x2-xm)/zoom),floor((y2-ym)/zoom))
end

-- Rectangle outline with opposite corners x1,y1 and x2,y2
function rect(ctx,x1,y1,x2,y2)
	local xm,ym,zoom = ctx.xm,ctx.ym,ctx.zoom
	GUIFW.rect(ctx,floor((x1-xm)/zoom),floor((y1-ym)/zoom),floor((x2-xm)/zoom),floor((y2-ym)/zoom))
end

-- Filled rectangle with opposite corners x1,y1 and x2,y2
function box(ctx,x1,y1,x2,y2)
	local xm,ym,zoom = ctx.xm,ctx.ym,ctx.zoom
	GUIFW.box(ctx,floor((x1-xm)/zoom),floor((y1-ym)/zoom),floor((x2-xm)/zoom),floor((y2-ym)/zoom))
end

-- Function to convert an ellipse bounding rectangle to the view center and size
local function ellipseView(ctx,x1,y1,x2,y2)
	local xm,ym,zoom = ctx.xm,ctx.ym,ctx.zoom
	x1,x2,y1,y2 = floor((x1-xm)/zoom),floor((x2-xm)/zoom),floor((y1-ym)/zoom),floor((y2-ym)/zoom)
	return floor((x2 + x1) / 2), floor((y2 + y1) / 2), abs(x2 - x1), abs(y2 - y1)
end

-- Elliptic arc in the bounding rectangle x1,y1 - x2,y2 from angle a1 to a2 (degrees, counter clockwise from the x axis)
-- Without angles the full ellipse outline is drawn
function arc(ctx,x1,y1,x2,y2,a1,a2)
	local xc,yc,w,h = ellipseView(ctx,x1,y1,x2,y2)
	GUIFW.arc(ctx,xc,yc,w,h,a1 or 0,a2 or 360)
end

-- Filled elliptic sector in the bounding rectangle x1,y1 - x2,y2 from angle a1 to a2 (degrees, counter clockwise from the x axis)
-- Without angles the full ellipse is filled
function sector(ctx,x1,y1,x2,y2,a1,a2)
	local xc,yc,w,h = ellipseView(ctx,x1,y1,x2,y2)
	GUIFW.sector(ctx,xc,yc,w,h,a1 or 0,a2 or 360)
end

-- An image filling the rectangle with opposite corners x1,y1 and x2,y2 (an IMAGE object: img = {obj =, cnvobj =}).
-- Returns true when the backend drew a picture (else the shape draws the rectangle)
function image(ctx,x1,y1,x2,y2,img)
	local xm,ym,zoom = ctx.xm,ctx.ym,ctx.zoom
	return GUIFW.image(ctx,floor((x1-xm)/zoom),floor((y1-ym)/zoom),floor((x2-xm)/zoom),floor((y2-ym)/zoom),img)
end

-- Text at x,y. The text attributes (font, alignment, orientation) are set by the visual attribute function
function text(ctx,x,y,str)
	local xm,ym,zoom = ctx.xm,ctx.ym,ctx.zoom
	GUIFW.text(ctx,floor((x-xm)/zoom),floor((y-ym)/zoom),str)
end

--------------------------------------------------------------------------------------------------------------
-- RENDERING
--------------------------------------------------------------------------------------------------------------

-- Function to draw the grid. Works in view coordinates.
-- The grid is never drawn finer than 5 pixels: the spacing is a multiple of the grid size if needed.
local function drawGrid(ctx,cnvobj,bColor,xmin,xmax,ymin,ymax,zoom)
	local w,h = GUIFW.getContextSize(ctx)
	local grid_x = cnvobj.grid.grid_x
	local grid_y = cnvobj.grid.grid_y
	-- The grid lines are drawn in viewOptions.gridColor, else the inverse of the background color
	GUIFW.getNonFilledObjAttrFunc({
		color = cnvobj.viewOptions.gridColor or {255-bColor[1],255-bColor[2],255-bColor[3]},
		style = C.CONTINUOUS,
		width = 1,
		join = C.MITER,
		cap = C.CAPFLAT
	})(ctx,1)
	-- Horizontal lines
	local yi,yf = floor(ymin/grid_y)*grid_y,ymax
	local mult = 1
	while floor(mult*grid_y/zoom) < 5 do
		mult = mult + 1
	end
	local yp = floor((yi-ymin)/zoom)
	GUIFW.line(ctx,0,yp,w,yp)
	for y=yi+mult*grid_y, yf, mult*grid_y do
		yp = floor((y-ymin)/zoom)
		GUIFW.line(ctx,0,yp,w,yp)
	end
	local xi,xf = floor(xmin/grid_x)*grid_x,xmax
	local xp = floor((xi-xmin)/zoom)
	mult = 1
	while floor(mult*grid_x/zoom) < 5 do
		mult = mult + 1
	end
	if cnvobj.viewOptions.gridMode == 1 then
		-- Dotted grid: cover the horizontal lines with background color boxes between the vertical grid positions
		GUIFW.getFilledObjAttrFunc({
			color = bColor,
			bopa = C.OPAQUE,
			style = C.SOLID
		})(ctx,1)
		local fac = mult*grid_x-xmin
		GUIFW.box(ctx,xp+1,0,floor((xi+fac)/zoom)-1,h)
		for x = xi+mult*grid_x,xf,mult*grid_x do
			xp = floor((x-xmin)/zoom)
			GUIFW.box(ctx,xp+1,0,floor((x+fac)/zoom)-1,h)
		end
	else
		-- Rectangular grid: vertical lines
		GUIFW.line(ctx,xp,0,xp,h)
		for x = xi+mult*grid_x,xf,mult*grid_x do
			xp = floor((x-xmin)/zoom)
			GUIFW.line(ctx,xp,0,xp,h)
		end
	end
end

-- Styles and highlights change only the display. Copy the attributes so neither the defaults nor the saved
-- attributes change, and keep the base shape's kind of drawing function.
local displayNum = 100000
local function displayShape(base,overrides)
	local a = {}
	for k,v in pairs(base.attr) do
		a[k] = v
	end
	for k,v in pairs(overrides) do
		a[k] = v
	end
	-- A shared style may contain text fields even on a line. Keep the original choice for a later highlight.
	local getAttrFunc = base.getAttrFunc
		or (base.attr.typeface and GUIFW.getTextAttrFunc)
		or (base.attr.bopa and GUIFW.getFilledObjAttrFunc)
		or GUIFW.getNonFilledObjAttrFunc
	displayNum = displayNum + 1
	return {vAttr = displayNum,visualAttr = getAttrFunc(a),attr = a,getAttrFunc = getAttrFunc}
end

-- A highlight replaces only the color of the chosen shape.
local highlightShapes = setmetatable({},{__mode="k"})	-- shape structure -> {[color key] = highlighted shape structure}
local function highlighted(shape,color)
	local byColor = highlightShapes[shape]
	if not byColor then
		byColor = {}
		highlightShapes[shape] = byColor
	end
	local key = color[1]..","..color[2]..","..color[3]
	local hs = byColor[key]
	if not hs then
		hs = displayShape(shape,{color = color})
		byColor[key] = hs
	end
	return hs
end

-- One style table can be shared by different shapes, each with its own attributes.
local styleShapes = setmetatable({},{__mode="k"})
-- Give an object, connector or segment a temporary display style (attr: color, width, style, typeface, size ...),
-- or nil to clear that item's style. Saved attributes (setObjVisualAttr, setSegVisualAttr, setConnVisualAttr) come
-- first; without them the style applies over the defaults; a highlight then replaces only the color. For a wire,
-- the segment is checked before its connector. Styles are never saved or recorded for undo. Refresh to see the change.
function setStyle(cnvobj,item,attr)
	cnvobj.styles = cnvobj.styles or setmetatable({},{__mode="k"})
	cnvobj.styles[item] = attr
	if attr then
		styleShapes[attr] = nil	-- the caller may have edited and reapplied the same table
	end
end

local function styled(st,base)
	local byBase = styleShapes[st]
	if not byBase then
		byBase = setmetatable({},{__mode="k"})
		styleShapes[st] = byBase
	end
	local shape = byBase[base]
	if not shape then
		shape = displayShape(base,st)
		byBase[base] = shape
	end
	return shape
end

local function objectShape(cnvobj,item)
	local base = shapes[item.shape]
	local st = cnvobj.styles and cnvobj.styles[item]
	return cnvobj.attributes.visualAttr[item] or (st and styled(st,base)) or base
end

-- Measure text with the same font, alignment and orientation used for drawing it.
function textCorners(cnvobj,obj)
	local shape = objectShape(cnvobj,obj)
	return GUIFW.textBounds(cnvobj,shape.visualAttr,obj.x[1],obj.y[1],obj.data.text or "")
end

-- Filled attribute functions to draw junctions in the color of the connector.
local junctionAttr = setmetatable({},{__mode="k"})

local function getJunctionAttr(cshape)
	local f = junctionAttr[cshape]
	if not f then
		f = GUIFW.getFilledObjAttrFunc({
			color = (cshape.attr or shapes.CONN.attr).color,
			bopa = C.OPAQUE,
			style = C.SOLID
		})
		junctionAttr[cshape] = f
	end
	return f
end

-- The attribute function of the port markers (viewOptions.portMarker), cached per attribute table
local portAttr = setmetatable({},{__mode="k"})
local function getPortAttr(attr)
	local f = portAttr[attr]
	if not f then
		f = GUIFW.getNonFilledObjAttrFunc(attr)
		portAttr[attr] = f
	end
	return f
end

-- The attribute function of the resize handles (viewOptions.handleMarker), cached per attribute table
local handleAttr = setmetatable({},{__mode="k"})
local function getHandleAttr(attr)
	local f = handleAttr[attr]
	if not f then
		f = GUIFW.getFilledObjAttrFunc({color = attr.color,bopa = C.OPAQUE,style = C.SOLID})
		handleAttr[attr] = f
	end
	return f
end

-- Function to render the drawing on the drawing context ctx (from the backend)
-- vp is the viewport to render (default is cnvobj.viewPort)
-- showGrid if a boolean overrides cnvobj.viewOptions.gridVisibility. false is a print: then the port markers
-- (viewOptions.showPorts) are not drawn either
function render(cnvobj,ctx,vp,showGrid)
	local attr = cnvobj.attributes
	local vOptions = cnvobj.viewOptions
	local jdx = vOptions.junction.dx
	local jdy = vOptions.junction.dy
	local jshape = shapes["FILLED"..vOptions.junction.shape] or shapes[vOptions.junction.shape] or shapes.FILLEDELLIPSE
	local bColor = vOptions.backgroundColor

	GUIFW.beginDraw(ctx,bColor)
	ctx.print = showGrid == false	-- (the backends' image tells the application: a print is drawn exactly)

	local width,height = GUIFW.getContextSize(ctx)

	vp = vp or cnvobj.viewPort
	local xm = vp.xmin
	local ym = vp.ymin
	local xmax = vp.xmax
	local zoom = (xmax-xm+1)/(width)
	local ymax = floor(zoom*height+ym-1)
	ctx.xm,ctx.ym,ctx.zoom = xm,ym,zoom

	if (type(showGrid) == "boolean" and showGrid) or (type(showGrid) ~= "boolean" and cnvobj.viewOptions.gridVisibility) then
		drawGrid(ctx,cnvobj,bColor,xm,xmax,ym,ymax,zoom)
	end

	-- Now loop through the order array to draw every element in order
	local vAttr = -1		-- Special case number which forces the run of the next visual attributes run
	local shape,cshape
	local order = cnvobj.drawn.order
	local item
	local segs,s
	local juncs
	local conn = shapes.CONN
	local hl = cnvobj.highlights or {}
	local sty = cnvobj.styles or {}
	local hc
	local own,cstyle,juncAt,ws,w0,k1,k2
	local baseWidth = conn.attr.width or 1
	for i = 1,#order do
		item = order[i].item
		if order[i].type == "object" then
			shape = objectShape(cnvobj,item)
			if hl[item] then
				shape = highlighted(shape,hl[item])
			end
			if vAttr == -1 or vAttr ~= shape.vAttr then
				vAttr = shape.vAttr
				shape.visualAttr(ctx,zoom)
			end
			shapes[item.shape].draw(cnvobj,ctx,item.x,item.y,item,zoom,xm,ym)
		else
			-- This is a connector
			own = attr.visualAttr[item]
			cstyle = sty[item] and styled(sty[item],conn)
			cshape = own or cstyle or conn
			-- the widest segment at each junction: the junction's size and color
			juncAt = jdx~=0 and jdy~=0 and #item.junction > 0 and {}
			if hl[item] then
				cshape = highlighted(cshape,hl[item])
			end
			if vAttr == -1 or vAttr ~= cshape.vAttr then
				vAttr = cshape.vAttr
				cshape.visualAttr(ctx,zoom)
			end
			segs = item.segments
			for j = 1,#segs do
				s = segs[j]
				shape = attr.visualAttr[s] or own or (sty[s] and styled(sty[s],conn)) or cstyle or conn
				if juncAt then
					ws = shape.attr and shape.attr.width or baseWidth
					k1,k2 = s.start_x..","..s.start_y,s.end_x..","..s.end_y
					w0 = juncAt[k1]
					if not w0 or (w0.attr and w0.attr.width or baseWidth) < ws then
						juncAt[k1] = shape
					end
					w0 = juncAt[k2]
					if not w0 or (w0.attr and w0.attr.width or baseWidth) < ws then
						juncAt[k2] = shape
					end
				end
				hc = hl[s] or hl[item]
				if hc then
					shape = highlighted(shape,hc)
				end
				if vAttr == -1 or vAttr ~= shape.vAttr then
					vAttr = shape.vAttr
					shape.visualAttr(ctx,zoom)
				end
				conn.draw(cnvobj,ctx,s.start_x,s.start_y,s.end_x,s.end_y,zoom,xm,ym)
			end
			-- Draw the junctions, filled with the connector color
			-- (a junction grows with the widest wire meeting at it: by its width beyond the default width)
			if juncAt then
				vAttr = -1	-- The attributes changed so the next item must set its attributes
				juncs = item.junction
				for j = 1,#juncs do
					w0 = juncAt[juncs[j].x..","..juncs[j].y] or cshape
					ws = (w0.attr and w0.attr.width or baseWidth) - baseWidth
					if ws < 0 then ws = 0 end
					getJunctionAttr(hl[item] and cshape or w0)(ctx,zoom)
					jshape.draw(cnvobj,ctx,{juncs[j].x-jdx-ws,juncs[j].x+jdx+ws},{juncs[j].y-jdy-ws,juncs[j].y+jdy+ws},item,zoom,xm,ym)
				end
			end
		end
	end
	-- The leader lines of the application: cnvobj.leaders, an array {{x1,y1,x2,y2}, ...} in database coordinates or a
	-- function(cnvobj) giving one (e.g. from a text moved away to the point it names), drawn with
	-- viewOptions.leaderAttr, on screen and in prints
	local leaders = cnvobj.leaders
	if type(leaders) == "function" then leaders = leaders(cnvobj) end
	if type(leaders) == "table" and #leaders > 0 and vOptions.leaderAttr then
		getPortAttr(vOptions.leaderAttr)(ctx,1)	-- zoom 1: the line width is in pixels at any zoom
		local lineDraw = shapes.LINE.draw
		for j = 1,#leaders do
			local l = leaders[j]
			lineDraw(cnvobj,ctx,{l[1],l[3]},{l[2],l[4]},l,zoom,xm,ym)
		end
	end
	-- The port markers over everything: a small square of the same size on the screen at any zoom
	local pm = vOptions.portMarker
	if vOptions.showPorts and showGrid ~= false and pm and #cnvobj.drawn.port > 0 then
		getPortAttr(pm)(ctx,1)	-- zoom 1: the line width is in pixels at any zoom
		local d = (pm.size or 4)*zoom
		local rect = shapes.RECT.draw
		local ports = cnvobj.drawn.port
		for j = 1,#ports do
			local p = ports[j]
			rect(cnvobj,ctx,{p.x-d,p.x+d},{p.y-d,p.y+d},p,zoom,xm,ym)
		end
	end
	-- The resize handles of the objects in cnvobj.handles (the application shows them, e.g. on the selection): small
	-- filled squares of the same size on the screen at any zoom (viewOptions.handleMarker), on screen only
	local hm = vOptions.handleMarker
	local hobjs = cnvobj.handles
	if hobjs and #hobjs > 0 and showGrid ~= false and hm then
		getHandleAttr(hm)(ctx,1)
		local d = (hm.size or 4)*zoom
		local box = shapes.FILLEDRECT.draw
		local objects = require("lua-gl.objects")
		for j = 1,#hobjs do
			local hs = objects.getHandles(cnvobj,hobjs[j]) or {}
			for k = 1,#hs do
				local h = hs[k]
				box(cnvobj,ctx,{h.x-d,h.x+d},{h.y-d,h.y+d},h,zoom,xm,ym)
			end
		end
	end
	-- The rubber band of the application (a selection rectangle being drawn): cnvobj.rubberBand = {x1,y1,x2,y2} in
	-- database coordinates, drawn with viewOptions.rubberBandAttr, on screen only
	local rb = cnvobj.rubberBand
	if rb and showGrid ~= false and vOptions.rubberBandAttr then
		getPortAttr(vOptions.rubberBandAttr)(ctx,1)
		shapes.RECT.draw(cnvobj,ctx,{rb[1],rb[3]},{rb[2],rb[4]},rb,zoom,xm,ym)
	end
	GUIFW.endDraw(ctx)
end

--------------------------------------------------------------------------------------------------------------
-- PRINTING
--------------------------------------------------------------------------------------------------------------

-- Function to return the extent of the drawing in database coordinates: xmin,ymin,xmax,ymax
-- It covers the coordinates of all objects, the connector segments and the boxes of the texts.
-- Returns nil if nothing is drawn
function drawingExtent(cnvobj)
	local order = cnvobj.drawn.order
	local xmin,ymin,xmax,ymax = huge,huge,-huge,-huge
	local function extend(x,y)
		if x < xmin then xmin = x end
		if x > xmax then xmax = x end
		if y < ymin then ymin = y end
		if y > ymax then ymax = y end
	end
	for i = 1,#order do
		if order[i].type == "object" then
			local item = order[i].item
			local x,y = item.x,item.y
			for j = 1,#x do
				extend(x[j],y[j])
			end
			if item.shape == "TEXT" and item.data and item.data.text then
				-- The text box around the anchor point
				local b = textCorners(cnvobj,item)
				for j = 1,8,2 do
					extend(b[j],b[j+1])
				end
			end
		elseif order[i].type == "connector" then
			local segs = order[i].item.segments
			for j = 1,#segs do
				extend(segs[j].start_x,segs[j].start_y)
				extend(segs[j].end_x,segs[j].end_y)
			end
		end
	end
	if xmin == huge then return nil end
	return xmin,ymin,xmax,ymax
end

-- Print at a fixed scale: opts = {
--   mmPerUnit = <number>,		-- mm on paper of one database unit
--   area = {xmin=,ymin=,xmax=,ymax=},	-- (OPTIONAL) database area whose top left corner goes to the top left corner of the
--								paper (default: the drawing, centered on the page)
--   paper = <string>,			-- (OPTIONAL) paper name for the print setup: A0..A5, LETTER, LEGAL, TABLOID
--   paperW = <number>, paperH = <number>,	-- (OPTIONAL) paper size in mm (portrait), for papers without a name
--   landscape = <boolean>,		-- (OPTIONAL) paper orientation
-- }
-- The backend gives the offset of the printable area from the paper edge (ctx.paperX, ctx.paperY in pixels) when it
-- knows it, so the area lands where it is on the paper
local function printScaled(cnvobj,name,opts)
	local area = opts.area
	local xmin,ymin,xmax,ymax
	if area then
		xmin,ymin,xmax,ymax = area.xmin,area.ymin,area.xmax,area.ymax
	else
		xmin,ymin,xmax,ymax = drawingExtent(cnvobj)
		if not xmin then return false end
	end
	return GUIFW.printDrawing(cnvobj,name,function(ctx)
		local w,h,wm = GUIFW.getContextSize(ctx)
		local zoom = 1/(opts.mmPerUnit*w/wm)	-- database units per pixel
		local ox,oy = ctx.paperX or 0,ctx.paperY or 0
		local xm,ym
		if area then
			-- top left of the area at the top left of the paper (ox,oy pixels left and above the printable area)
			xm = xmin + ox*zoom
			ym = ymax - (h + oy)*zoom
		else
			-- centered on the printable area
			xm = (xmin+xmax)/2 - w*zoom/2
			ym = (ymin+ymax)/2 - h*zoom/2
		end
		render(cnvobj,ctx,{xmin = xm,xmax = xm+w*zoom-1,ymin = ym},false)
	end,{paper = opts.paper,paperW = opts.paperW,paperH = opts.paperH,landscape = opts.landscape})
end

-- Function to print the drawing fitted on the page. The margins are in mm (default 0)
-- doprint(name, opts) with an options table prints at a fixed scale (see printScaled)
function doprint(cnvobj,name,marginLeft,marginRight,marginUp,marginDown)
	name = name or "Lua-GL drawing"
	if type(marginLeft) == "table" then
		return printScaled(cnvobj,name,marginLeft)
	end
	marginLeft,marginRight,marginUp,marginDown = marginLeft or 0,marginRight or 0,marginUp or 0,marginDown or 0
	-- Figure out the extent of the drawing
	local xmin,ymin,xmax,ymax = drawingExtent(cnvobj)
	if not xmin then return false end
	return GUIFW.printDrawing(cnvobj,name,function(ctx)
		local w,h,wm,hm = GUIFW.getContextSize(ctx)
		local mL = floor(w/wm*marginLeft+0.5)
		local mR = floor(w/wm*marginRight+0.5)
		local mU = floor(h/hm*marginUp+0.5)
		local mD = floor(h/hm*marginDown+0.5)

		local dx = xmax-xmin+1
		local dy = ymax-ymin+1
		local vxmin,vxmax,vymin = xmin,xmax,ymin

		if dy/dx>(h-mU-mD)/(w-mL-mR) then
			-- y direction fits, set xmin and xmax so that the whole y extent is visible
			vymin = ymin - floor(dy/(h-mD-mU)*mD+0.5)
			local mLN = floor((w-(h-mU-mD)/dy*dx)/2)
			if mLN < mL then
				vxmin = xmin - floor(dy/(h-mD-mU)*mL+0.5)
				vxmax = xmax + floor(dy/(h-mD-mU)*(w-mL)+0.5)-dx
			else
				vxmin = xmin - floor(dy/(h-mD-mU)*mLN+0.5)
				vxmax = xmax + floor(dy/(h-mD-mU)*(w-mLN)+0.5)-dx
			end
		else
			-- x direction fits
			vxmin = xmin - floor(dx/(w-mL-mR)*mL+0.5)
			vxmax = xmax + floor(dx/(w-mL-mR)*mR+0.5)
			local mDN = floor((h-(w-mL-mR)/dx*dy)/2+0.5)
			if mDN < mD then
				vymin = ymin - floor(dx/(w-mL-mR)*mD+0.5)
			else
				vymin = ymin - floor(dx/(w-mL-mR)*mDN+0.5)
			end
		end
		render(cnvobj,ctx,{xmin = vxmin,xmax = vxmax,ymin = vymin},false)
	end)
end
