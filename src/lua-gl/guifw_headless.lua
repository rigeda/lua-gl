-- Graphical backend of lua-gl without any GUI library (headless). It provides the backend interface documented in
-- guifw_iup.lua. Use it for scripts and tests that run without a window, and to make SVG files of drawings.
-- Select it before loading lua-gl:
--	package.loaded["lua-gl.guifw"] = require("lua-gl.guifw_headless")
-- What it does:
--	* the canvas (cnvobj.cnv) is a table with the size and the mouse position. Nothing is shown.
--	* mouse events are given with button(cnvobj,button,pressed,x,y,status) and motion(cnvobj,x,y,status) (canvas
--	  coordinates, see newCanvas for the arguments), the mouse position with setMouseOnCanvas
--	* a drawing context records what is drawn. newContext(width,height) makes one and toSVG(ctx) returns the SVG text:
--		local GUIFW = require("lua-gl.guifw")
--		local ctx = GUIFW.newContext(900,600)
--		require("lua-gl.render").render(cnvobj,ctx)
--		local f = io.open("drawing.svg","w") f:write(GUIFW.toSVG(ctx)) f:close()
--	* printDrawing draws the page on an A4 context at 4 pixels per mm and keeps it in lastPrint (GUIFW.lastPrint)
--	* there is no font engine: the size of a text is estimated from the font size (0.6 of the size for each character),
--	  so the text boxes and the text hit tests are approximate

local C = require("lua-gl.constants")
local band = require("bit").band

local type = type
local floor = math.floor
local abs = math.abs
local cos = math.cos
local sin = math.sin
local rad = math.rad
local tostring = tostring
local pairs = pairs
local ipairs = ipairs
local table = table
local string = string

local M = {}
package.loaded[...] = M
if setfenv and type(setfenv) == "function" then
	setfenv(1,M)	-- Lua 5.1
else
	_ENV = M		-- Lua 5.2+
end

local SCREENPPMM = 96/25.4	-- pixels per mm of the canvas

--------------------------------------------------------------------------------------------------------------
-- CANVAS AND EVENTS
--------------------------------------------------------------------------------------------------------------

-- Function to create the canvas (see guifw_iup.lua for the callbacks)
function newCanvas(cnvobj,width,height,callbacks)
	local cnv = {
		width = width,
		height = height,
		mouse = {x = 0,y = 0},
		callbacks = callbacks,
	}
	cnvobj.cnv = cnv
	return cnv
end

function getCanvasSize(cnvobj)
	return cnvobj.cnv.width,cnvobj.cnv.height
end

-- Function to change the canvas size (headless only: a window would be resized by the user)
function setCanvasSize(cnvobj,width,height)
	local cnv = cnvobj.cnv
	cnv.width,cnv.height = width,height
	cnv.callbacks.resize(width,height)
end

-- Nothing is shown so there is nothing to draw
function redraw(cnvobj)
end

-- Function to return the mouse position in canvas coordinates (headless: the one set with setMouseOnCanvas)
function getMouseOnCanvas(cnvobj)
	return cnvobj.cnv.mouse.x,cnvobj.cnv.mouse.y
end

-- Function to put the mouse pointer at the canvas coordinates (headless: remembered for getMouseOnCanvas)
function setMouseOnCanvas(cnvobj,x,y)
	cnvobj.cnv.mouse.x,cnvobj.cnv.mouse.y = x,y
	return true
end

-- Function to give a mouse button event to the canvas. button is a lua-gl button constant, pressed is 1 or 0,
-- x,y are canvas coordinates (they also become the mouse position), status is the status table (default no keys)
function button(cnvobj,btn,pressed,x,y,status)
	setMouseOnCanvas(cnvobj,x,y)
	cnvobj.cnv.callbacks.button(btn,pressed,x,y,status or {})
end

-- Function to give a mouse motion event to the canvas
function motion(cnvobj,x,y,status)
	setMouseOnCanvas(cnvobj,x,y)
	cnvobj.cnv.callbacks.motion(x,y,status or {})
end

--------------------------------------------------------------------------------------------------------------
-- DRAWING CONTEXT: records the drawing operations
-- ctx = {
--	w,h = <integer>,	size in pixels. The view coordinate y is converted to h-1-y
--	ppmm = <number>,	pixels per mm
--	bg = {R,G,B},		background color set by beginDraw
--	ops = <array>,		the recorded operations {op = <name>, ...}
--	pen,fill,font		the attributes set by the attribute functions (tables, see below)
-- }
--------------------------------------------------------------------------------------------------------------

-- Function to make a drawing context of width x height pixels with ppmm pixels per mm (default the screen's)
function newContext(width,height,ppmm)
	return {
		w = width,
		h = height,
		ppmm = ppmm or SCREENPPMM,
		bg = {255,255,255},
		ops = {},
	}
end

function beginDraw(ctx,bgColor)
	ctx.bg = bgColor
	ctx.ops = {}
end

function endDraw(ctx)
end

function getContextSize(ctx)
	return ctx.w,ctx.h,ctx.w/ctx.ppmm,ctx.h/ctx.ppmm
end

local function record(ctx,t)
	ctx.ops[#ctx.ops + 1] = t
end

function line(ctx,x1,y1,x2,y2)
	record(ctx,{op = "line",pen = ctx.pen,x1,y1,x2,y2})
end

function rect(ctx,x1,y1,x2,y2)
	record(ctx,{op = "rect",pen = ctx.pen,x1,y1,x2,y2})
end

function box(ctx,x1,y1,x2,y2)
	record(ctx,{op = "box",fill = ctx.fill,x1,y1,x2,y2})
end

function arc(ctx,xc,yc,w,h,a1,a2)
	record(ctx,{op = "arc",pen = ctx.pen,xc,yc,w,h,a1,a2})
end

function sector(ctx,xc,yc,w,h,a1,a2)
	record(ctx,{op = "sector",fill = ctx.fill,xc,yc,w,h,a1,a2})
end

function text(ctx,x,y,str)
	record(ctx,{op = "text",font = ctx.font,x,y,str})
end

-- Function to print: the page is drawn on a context of 4 pixels per mm kept in lastPrint: A4 portrait, or the paper of
-- setup ({paperW =, paperH = <mm>, landscape =}; the whole paper is printable)
function printDrawing(cnvobj,name,drawFunc,setup)
	local pw,ph = 210,297
	if setup and setup.paperW and setup.paperH then
		pw,ph = setup.paperW,setup.paperH
	end
	if setup and setup.landscape then
		pw,ph = ph,pw
	end
	local ctx = newContext(floor(pw*4+0.5),floor(ph*4+0.5),4)
	ctx.name = name
	ctx.setup = setup
	drawFunc(ctx)
	M.lastPrint = ctx
	return true
end

--------------------------------------------------------------------------------------------------------------
-- VISUAL ATTRIBUTES (see guifw_iup.lua for the attribute tables)
-- The closures set ctx.pen, ctx.fill or ctx.font to a table describing the attributes at that zoom
--------------------------------------------------------------------------------------------------------------

-- Line styles as dash patterns (dash and gap lengths in pixels)
local lineDashes = {
	[C.DASHED] = {8,4},
	[C.DOTTED] = {2,2},
	[C.DASH_DOT] = {8,3,2,3},
	[C.DASH_DOT_DOT] = {8,3,2,3,2,3},
}

-- The function that sets a line's attributes on the canvas, from attr = {color =, style =, width =, join =, cap =}
function getNonFilledObjAttrFunc(attr)
	local pens = {}	-- for each pixel width
	return function(ctx,zoom)
		local w = floor((attr.width or 1)/zoom+0.5)
		if w < 1 then w = 1 end
		local pen = pens[w]
		if not pen then
			pen = {
				color = attr.color,
				width = w,
				dashes = type(attr.style) == "table" and attr.style or lineDashes[attr.style],
				join = attr.join,
				cap = attr.cap,
			}
			pens[w] = pen
		end
		ctx.pen = pen
	end
end

-- The function that sets a fill's attributes on the canvas, from attr = {color =, bopa =, style =, hatch =,
-- stipple =, pattern =}
function getFilledObjAttrFunc(attr)
	local fill = {
		color = attr.color,
		opaque = attr.bopa == C.OPAQUE,
		style = attr.style,
		hatch = attr.hatch,
		stipple = attr.stipple,
		pattern = attr.pattern,
	}
	return function(ctx,zoom)
		ctx.fill = fill
	end
end

-- The function that sets a text's attributes on the canvas, from attr = {color =, typeface =, size =, style =,
-- align =, orient =} (checked by utility.validateVisualAttr)
function getTextAttrFunc(attr)
	local fonts = {}	-- for each pixel size
	return function(ctx,zoom)
		local px = floor(attr.size/zoom)
		if px < 1 then px = 1 end
		local font = fonts[px]
		if not font then
			font = {
				typeface = attr.typeface,
				style = attr.style or C.PLAIN,
				size = px,
				align = attr.align,
				orient = attr.orient or 0,
				color = attr.color,
			}
			fonts[px] = font
		end
		ctx.font = font
	end
end

-- Text alignment: the fraction of the text width left of the anchor point
local alignH = {
	[C.NORTH] = 0.5, [C.SOUTH] = 0.5, [C.CENTER] = 0.5, [C.BASE_CENTER] = 0.5,
	[C.EAST] = 1, [C.NORTH_EAST] = 1, [C.SOUTH_EAST] = 1, [C.BASE_RIGHT] = 1,
	[C.WEST] = 0, [C.NORTH_WEST] = 0, [C.SOUTH_WEST] = 0, [C.BASE_LEFT] = 0,
}
local alignV = {
	[C.NORTH] = "top", [C.NORTH_EAST] = "top", [C.NORTH_WEST] = "top",
	[C.SOUTH] = "bottom", [C.SOUTH_EAST] = "bottom", [C.SOUTH_WEST] = "bottom",
	[C.EAST] = "middle", [C.WEST] = "middle", [C.CENTER] = "middle",
	[C.BASE_LEFT] = "base", [C.BASE_CENTER] = "base", [C.BASE_RIGHT] = "base",
}

-- Estimated text metrics: width, height and descent in pixels
local function textMetrics(font,str)
	local size = font.size
	return 0.6*size*#str,1.2*size,0.25*size
end

-- Function to compute the text box: width, height, descent and the bottom left corner relative to the anchor point
-- (y up, before rotation)
local function textBox(font,str)
	local w,h,descent = textMetrics(font,str)
	local align = font.align or C.BASE_LEFT
	local v = alignV[align]
	local bottom = 0
	if v == "top" then
		bottom = -h
	elseif v == "middle" then
		bottom = -h/2
	elseif v == "base" then
		bottom = -descent
	end
	return w,h,descent,-(alignH[align] or 0)*w,bottom
end

local function rotate(x,y,a)
	if a == 0 then
		return x,y
	end
	local r = rad(a)
	local c,s = cos(r),sin(r)
	return x*c-y*s,x*s+y*c
end

function textBounds(cnvobj,attrFunc,x,y,str)
	local ctx = {}
	attrFunc(ctx,1)
	local font = ctx.font
	local w,h,descent,left,bottom = textBox(font,str)
	local corners = {left,bottom, left+w,bottom, left+w,bottom+h, left,bottom+h}
	for i = 1,8,2 do
		local cx,cy = rotate(corners[i],corners[i+1],font.orient)
		corners[i],corners[i+1] = x+cx,y+cy
	end
	return corners
end

-- Function to convert the font size in points to pixels on the screen (headless: 96 pixels per inch)
function fontPt2Pixel(cnvobj,points)
	return floor(points*96/72+0.5)
end

--------------------------------------------------------------------------------------------------------------
-- SVG OUTPUT
--------------------------------------------------------------------------------------------------------------

local function rgb(c)
	return string.format("rgb(%d,%d,%d)",c[1],c[2],c[3])
end

local function num(v)
	if v == floor(v) then
		return string.format("%d",v)
	end
	return string.format("%.2f",v)
end

local function xmlEscape(s)
	return (s:gsub("&","&amp;"):gsub("<","&lt;"):gsub(">","&gt;"):gsub('"',"&quot;"))
end

local svgJoin = {[C.MITER] = "miter",[C.BEVEL] = "bevel",[C.ROUND] = "round"}
local svgCap = {[C.CAPFLAT] = "butt",[C.CAPSQUARE] = "square",[C.CAPROUND] = "round"}
local faces = {
	Courier = "Courier New, Courier, monospace",
	Times = "Times New Roman, Times, serif",
	Helvetica = "Arial, Helvetica, sans-serif",
}

local function strokeAttr(pen)
	pen = pen or {color = {0,0,0},width = 1}
	local s = 'stroke="'..rgb(pen.color)..'" stroke-width="'..pen.width..'"'
	if pen.dashes then
		local d = {}
		for i = 1,#pen.dashes do d[i] = num(pen.dashes[i]) end
		s = s..' stroke-dasharray="'..table.concat(d,",")..'"'
	end
	s = s..' stroke-linejoin="'..(svgJoin[pen.join] or "miter")..'" stroke-linecap="'..(svgCap[pen.cap] or "butt")..'"'
	return s
end

-- Hatch lines in an 8x8 tile
local hatchPath = {
	[C.HORIZONTAL] = "M0 4H8",
	[C.VERTICAL] = "M4 0V8",
	[C.FDIAGONAL] = "M0 0L8 8M-1 7L1 9M7 -1L9 1",
	[C.BDIAGONAL] = "M0 8L8 0M-1 1L1 -1M7 9L9 7",
	[C.CROSS] = "M0 4H8M4 0V8",
	[C.DIAGCROSS] = "M0 0L8 8M0 8L8 0",
}

-- Function to return the SVG fill attributes of a fill and add any pattern it needs to defs
local function fillAttr(fill,bg,defs,ids)
	fill = fill or {color = {0,0,0},style = C.SOLID}
	local style = fill.style
	if style == C.HOLLOW then
		return 'fill="none" stroke="'..rgb(fill.color)..'" stroke-width="1"'
	end
	if style ~= C.HATCH and style ~= C.STIPPLE and style ~= C.PATTERN then
		return 'fill="'..rgb(fill.color)..'"'
	end
	-- A pattern made once for each fill and background
	local key = tostring(fill)..rgb(bg)
	local id = ids[key]
	if not id then
		id = "p"..(#defs + 1)
		ids[key] = id
		local p = {}
		if style == C.HATCH then
			p[1] = '<pattern id="'..id..'" width="8" height="8" patternUnits="userSpaceOnUse">'
			if fill.opaque then
				p[#p+1] = '<rect width="8" height="8" fill="'..rgb(bg)..'"/>'
			end
			p[#p+1] = '<path d="'..(hatchPath[fill.hatch] or hatchPath[C.CROSS])..'" stroke="'..rgb(fill.color)..'" stroke-width="1"/>'
		else
			local m = style == C.STIPPLE and fill.stipple or fill.pattern
			local h,w = #m,#m[1]
			p[1] = '<pattern id="'..id..'" width="'..w..'" height="'..h..'" patternUnits="userSpaceOnUse">'
			for i = 1,h do
				for j = 1,w do
					local c
					if style == C.STIPPLE then
						c = m[i][j] == 1 and fill.color or (fill.opaque and bg)
					else
						c = m[i][j]
					end
					if c then
						p[#p+1] = '<rect x="'..(j-1)..'" y="'..(i-1)..'" width="1" height="1" fill="'..rgb(c)..'"/>'
					end
				end
			end
		end
		p[#p+1] = '</pattern>'
		defs[#defs + 1] = table.concat(p)
	end
	return 'fill="url(#'..id..')"'
end

-- Offset to put a line of the pen on the pixel centers so it is not blurred over 2 pixels: 0.5 for odd widths
local function penOffset(pen)
	return (pen and pen.width or 1)%2 == 1 and 0.5 or 0
end

-- The point of an ellipse at angle a (degrees counter clockwise, view coordinates) in SVG coordinates
local function ellipsePoint(cx,cy,rx,ry,a)
	local r = rad(a)
	return cx+rx*cos(r),cy-ry*sin(r)
end

-- SVG path of an elliptic arc from a1 to a2 (counter clockwise on the screen)
local function arcPath(cx,cy,rx,ry,a1,a2)
	local x1,y1 = ellipsePoint(cx,cy,rx,ry,a1)
	local x2,y2 = ellipsePoint(cx,cy,rx,ry,a2)
	local span = (a2-a1)%360
	return "M"..num(x1).." "..num(y1).." A"..num(rx).." "..num(ry).." 0 "..(span > 180 and 1 or 0).." 0 "..num(x2).." "..num(y2),x1,y1
end

-- Function to return the SVG text of a drawing context
function toSVG(ctx)
	local H = ctx.h-1
	local out,defs,ids = {},{},{}
	out[#out+1] = '<rect x="0" y="0" width="'..ctx.w..'" height="'..ctx.h..'" fill="'..rgb(ctx.bg)..'"/>'
	for _,o in ipairs(ctx.ops) do
		if o.op == "line" then
			local d = penOffset(o.pen)
			out[#out+1] = '<line x1="'..num(o[1]+d)..'" y1="'..num(H-o[2]+d)..'" x2="'..num(o[3]+d)..'" y2="'..num(H-o[4]+d)..'" '..strokeAttr(o.pen)..'/>'
		elseif o.op == "rect" or o.op == "box" then
			local x1,y1,x2,y2 = o[1],o[2],o[3],o[4]
			local x,y = x1 < x2 and x1 or x2,H-(y1 > y2 and y1 or y2)
			local w,h = abs(x2-x1)+1,abs(y2-y1)+1
			local a
			if o.op == "rect" then
				-- The outline goes through the centers of the corner pixels
				local d = penOffset(o.pen)
				x,y,w,h = x+d,y+d,w-2*d,h-2*d
				a = 'fill="none" '..strokeAttr(o.pen)
			else
				a = fillAttr(o.fill,ctx.bg,defs,ids)
			end
			out[#out+1] = '<rect x="'..num(x)..'" y="'..num(y)..'" width="'..num(w)..'" height="'..num(h)..'" '..a..'/>'
		elseif o.op == "image" then
			local x1,y1,x2,y2 = o[1],o[2],o[3],o[4]
			local x,y = x1 < x2 and x1 or x2,H-(y1 > y2 and y1 or y2)
			out[#out+1] = '<image x="'..num(x)..'" y="'..num(y)..'" width="'..num(abs(x2-x1)+1)..'" height="'..
				num(abs(y2-y1)+1)..'" preserveAspectRatio="none" href="data:image/png;base64,'..o.data..'"/>'
		elseif o.op == "arc" or o.op == "sector" then
			local cx,cy,rx,ry = o[1],H-o[2],o[3]/2,o[4]/2
			local a1,a2 = o[5],o[6]
			local a = o.op == "arc" and ('fill="none" '..strokeAttr(o.pen)) or fillAttr(o.fill,ctx.bg,defs,ids)
			if a2-a1 >= 360 then
				out[#out+1] = '<ellipse cx="'..num(cx)..'" cy="'..num(cy)..'" rx="'..num(rx)..'" ry="'..num(ry)..'" '..a..'/>'
			else
				local d = arcPath(cx,cy,rx,ry,a1,a2)
				if o.op == "sector" then
					d = "M"..num(cx).." "..num(cy).." L"..d:sub(2).." Z"
				end
				out[#out+1] = '<path d="'..d..'" '..a..'/>'
			end
		elseif o.op == "text" then
			local font = o.font or {size = 12,orient = 0,color = {0,0,0},style = C.PLAIN}
			local str = o[3]
			local w,h,descent,left,bottom = textBox(font,str)
			-- The left end of the base line, rotated around the anchor point
			local bx,by = rotate(left,bottom+descent,font.orient)
			bx,by = o[1]+bx,H-(o[2]+by)
			local style = font.style
			local a = 'font-family="'..xmlEscape(faces[font.typeface] or font.typeface or "sans-serif")..'" font-size="'..font.size..'"'
			if band(style,C.BOLD) ~= 0 then a = a..' font-weight="bold"' end
			if band(style,C.ITALIC) ~= 0 then a = a..' font-style="italic"' end
			local deco = {}
			if band(style,C.UNDERLINE) ~= 0 then deco[#deco+1] = "underline" end
			if band(style,C.STRIKEOUT) ~= 0 then deco[#deco+1] = "line-through" end
			if #deco > 0 then a = a..' text-decoration="'..table.concat(deco," ")..'"' end
			if font.orient ~= 0 then
				a = a..' transform="rotate('..num(-font.orient)..' '..num(bx)..' '..num(by)..')"'
			end
			out[#out+1] = '<text x="'..num(bx)..'" y="'..num(by)..'" '..a..' fill="'..rgb(font.color or {0,0,0})..'">'..xmlEscape(str)..'</text>'
		end
	end
	local mmw,mmh = ctx.w/ctx.ppmm,ctx.h/ctx.ppmm
	return '<?xml version="1.0" encoding="UTF-8"?>\n'..
		'<svg xmlns="http://www.w3.org/2000/svg" width="'..num(mmw)..'mm" height="'..num(mmh)..'mm" viewBox="0 0 '..ctx.w..' '..ctx.h..'">\n'..
		(#defs > 0 and ('<defs>\n'..table.concat(defs,"\n")..'\n</defs>\n') or "")..
		table.concat(out,"\n")..'\n</svg>\n'
end

-- IMAGE objects: recorded with their data (the SVG has them as <image>). An image source (imageSource) is not called:
-- it gives backend pictures. false when the object has no data
function image(ctx,x1,y1,x2,y2,img)
	local data = img and img.obj and img.obj.image
	if not data then return false end
	record(ctx,{op = "image",data = data,x1,y1,x2,y2})
	return true
end
