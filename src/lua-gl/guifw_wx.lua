-- Graphical backend of lua-gl for wxLua (selected by lua-gl.guifw).
-- Only the backend modules use a GUI library. The backend interface is documented in guifw_iup.lua; this module provides
-- the same functions. Notes specific to wx:
--	* wx windows need a parent: give it to lua-gl.new as the parent option, e.g. LGL.new{parent = frame, width = 900, height = 600, ...}
--	* cnvobj.cnv is the wxWindow of the canvas. The application places it in a sizer and can connect its other events (keys etc.)
--	* drawing is antialiased with wxGCDC unless lua-gl.new is given antialias = false
--	* a TRANSPARENT stipple fill is drawn like an OPAQUE one (wx bitmap brushes ignore masks and alpha on Windows)
--	* contextFromDC(dc,width,height) gives a drawing context for any wxDC, e.g. to render the drawing into a wxBitmap:
--		local bmp = wx.wxBitmap(w,h) local dc = wx.wxMemoryDC() dc:SelectObject(bmp)
--		require("lua-gl.render").render(cnvobj,GUIFW.contextFromDC(dc,w,h))
--		dc:SelectObject(wx.wxNullBitmap) dc:delete() bmp:SaveFile("drawing.png",wx.wxBITMAP_TYPE_PNG)

require("wx")

local C = require("lua-gl.constants")
local UTIL = require("lua-gl.utility")
local band = require("bit").band

local wx = wx

local type = type
local floor = math.floor
local abs = math.abs
local cos = math.cos
local sin = math.sin
local rad = math.rad
local pcall = pcall
local setmetatable = setmetatable
local error = error

local M = {}
package.loaded[...] = M
if setfenv and type(setfenv) == "function" then
	setfenv(1,M)	-- Lua 5.1
else
	_ENV = M		-- Lua 5.2+
end

--------------------------------------------------------------------------------------------------------------
-- MAPPINGS of the backend independent constants (lua-gl.constants) to wx
--------------------------------------------------------------------------------------------------------------

-- Line styles as dash patterns (dash and gap lengths in pixels). The wx dash styles are not used because they look
-- different on each DC (with wxGCDC a 1 pixel DOT line looks solid and LONG_DASH looks like SHORT_DASH)
local lineDashes = {
	[C.DASHED] = {8,4},
	[C.DOTTED] = {2,2},
	[C.DASH_DOT] = {8,3,2,3},
	[C.DASH_DOT_DOT] = {8,3,2,3,2,3},
}

local penJoin = {
	[C.MITER] = wx.wxJOIN_MITER,
	[C.BEVEL] = wx.wxJOIN_BEVEL,
	[C.ROUND] = wx.wxJOIN_ROUND,
}

local penCap = {
	[C.CAPFLAT] = wx.wxCAP_BUTT,
	[C.CAPSQUARE] = wx.wxCAP_PROJECTING,
	[C.CAPROUND] = wx.wxCAP_ROUND,
}

local hatchStyle = {
	[C.HORIZONTAL] = wx.wxBRUSHSTYLE_HORIZONTAL_HATCH,
	[C.VERTICAL] = wx.wxBRUSHSTYLE_VERTICAL_HATCH,
	[C.FDIAGONAL] = wx.wxBRUSHSTYLE_FDIAGONAL_HATCH,
	[C.BDIAGONAL] = wx.wxBRUSHSTYLE_BDIAGONAL_HATCH,
	[C.CROSS] = wx.wxBRUSHSTYLE_CROSS_HATCH,
	[C.DIAGCROSS] = wx.wxBRUSHSTYLE_CROSSDIAG_HATCH,
}

-- Text alignment: the fraction of the text width left of the anchor point
local alignH = {
	[C.NORTH] = 0.5, [C.SOUTH] = 0.5, [C.CENTER] = 0.5, [C.BASE_CENTER] = 0.5,
	[C.EAST] = 1, [C.NORTH_EAST] = 1, [C.SOUTH_EAST] = 1, [C.BASE_RIGHT] = 1,
	[C.WEST] = 0, [C.NORTH_WEST] = 0, [C.SOUTH_WEST] = 0, [C.BASE_LEFT] = 0,
}
-- Text alignment: the bottom of the text box relative to the anchor point (y up) from the text height and descent
local alignV = {
	[C.NORTH] = "top", [C.NORTH_EAST] = "top", [C.NORTH_WEST] = "top",
	[C.SOUTH] = "bottom", [C.SOUTH_EAST] = "bottom", [C.SOUTH_WEST] = "bottom",
	[C.EAST] = "middle", [C.WEST] = "middle", [C.CENTER] = "middle",
	[C.BASE_LEFT] = "base", [C.BASE_CENTER] = "base", [C.BASE_RIGHT] = "base",
}
local function textBottom(align,h,descent)
	local v = alignV[align]
	if v == "top" then
		return -h
	elseif v == "middle" then
		return -h/2
	elseif v == "base" then
		return -descent
	end
	return 0
end

-- Typefaces: the portable names are mapped to the Windows fonts
local faceMap = {}
if wx.__WXMSW__ then
	faceMap = {
		Courier = "Courier New",
		Times = "Times New Roman",
		Helvetica = "Arial",
	}
end
local familyMap = {
	Courier = wx.wxFONTFAMILY_TELETYPE,
	Times = wx.wxFONTFAMILY_ROMAN,
	Helvetica = wx.wxFONTFAMILY_SWISS,
}

-- Mouse buttons and events
local buttonEvents = {
	{wx.wxEVT_LEFT_DOWN, C.BUTTON1, 1, false},
	{wx.wxEVT_LEFT_UP, C.BUTTON1, 0, false},
	{wx.wxEVT_LEFT_DCLICK, C.BUTTON1, 1, true},
	{wx.wxEVT_MIDDLE_DOWN, C.BUTTON2, 1, false},
	{wx.wxEVT_MIDDLE_UP, C.BUTTON2, 0, false},
	{wx.wxEVT_MIDDLE_DCLICK, C.BUTTON2, 1, true},
	{wx.wxEVT_RIGHT_DOWN, C.BUTTON3, 1, false},
	{wx.wxEVT_RIGHT_UP, C.BUTTON3, 0, false},
	{wx.wxEVT_RIGHT_DCLICK, C.BUTTON3, 1, true},
}

-- Function to make the lua-gl status table of a wx mouse event
local function statusTable(event,double)
	return {
		shift = event:ShiftDown(),
		ctrl = event:ControlDown(),
		alt = event:AltDown(),
		sys = event:MetaDown(),
		double = double,
		button1 = event:LeftIsDown(),
		button2 = event:MiddleIsDown(),
		button3 = event:RightIsDown(),
	}
end

local function colour(rgb)
	return wx.wxColour(rgb[1],rgb[2],rgb[3])
end

--------------------------------------------------------------------------------------------------------------
-- DRAWING CONTEXT
-- ctx = {
--	dc = <wxDC>,			the DC drawn on
--	w,h = <integer>,		size in pixels. The view coordinate y is converted to the DC coordinate h-1-y
--	ppix,ppiy = <number>,	pixels per inch
--	pen,brush = <wxPen>,<wxBrush>	set by the attribute functions for lines and fills
--	fillOpaque = <boolean>,	true if the fill brush needs the background drawn first (hatch and stipple with OPAQUE)
--	font,textColour,textAlign,textOrient	set by the text attribute function
--	bgRGB,bgBrush = {R,G,B},<wxBrush>	background color and brush set by beginDraw
--	curPen,curBrush,curFont	what is set on the DC now
-- }
--------------------------------------------------------------------------------------------------------------

-- Function to make a drawing context for any wxDC. ppiDC is the DC to take the resolution from (default dc)
function contextFromDC(dc,width,height,ppiDC)
	local ppi = (ppiDC or dc):GetPPI()
	return {
		dc = dc,
		w = width,
		h = height,
		ppix = ppi:GetWidth(),
		ppiy = ppi:GetHeight(),
	}
end

local function setPen(ctx,pen)
	if ctx.curPen ~= pen then
		ctx.dc:SetPen(pen)
		ctx.curPen = pen
	end
end

local function setBrush(ctx,brush)
	if ctx.curBrush ~= brush then
		ctx.dc:SetBrush(brush)
		ctx.curBrush = brush
	end
end

local transparentPen = wx.wxPen(wx.wxColour(0,0,0),1,wx.wxPENSTYLE_TRANSPARENT)
local transparentBrush = wx.wxBrush(wx.wxColour(0,0,0),wx.wxBRUSHSTYLE_TRANSPARENT)
local defaultPen = wx.wxPen(wx.wxColour(0,0,0),1,wx.wxPENSTYLE_SOLID)
local defaultBrush = wx.wxBrush(wx.wxColour(0,0,0),wx.wxBRUSHSTYLE_SOLID)

-- Set the DC for drawing outlines (lines, rectangles, arcs)
local function outline(ctx)
	setPen(ctx,ctx.pen or defaultPen)
	setBrush(ctx,transparentBrush)
end

-- Set the DC for filling. Draws the background first with drawBg(ctx) if the fill is not opaque by itself
local function fill(ctx,drawBg)
	if ctx.fillOpaque then
		setPen(ctx,transparentPen)
		setBrush(ctx,ctx.bgBrush)
		drawBg(ctx)
	end
	setPen(ctx,ctx.fillPen or transparentPen)
	setBrush(ctx,ctx.brush or defaultBrush)
end

--------------------------------------------------------------------------------------------------------------
-- CANVAS AND EVENTS
--------------------------------------------------------------------------------------------------------------

-- Function to create the canvas window and connect its events to the lua-gl engine (see guifw_iup.lua for the callbacks)
-- The parent window is cnvobj.parent (the parent option of lua-gl.new)
function newCanvas(cnvobj,width,height,callbacks)
	local parent = cnvobj.parent
	if not parent then
		error("The wx backend of lua-gl needs the parent window: give it as the parent option of lua-gl.new",2)
	end
	local cnv = wx.wxWindow(parent,wx.wxID_ANY,wx.wxDefaultPosition,wx.wxSize(width,height),wx.wxFULL_REPAINT_ON_RESIZE+wx.wxWANTS_CHARS)
	cnv:SetBackgroundStyle(wx.wxBG_STYLE_PAINT)	-- all drawing is done in the paint event, no background erase
	cnv:SetInitialSize(wx.wxSize(width,height))
	cnvobj.cnv = cnv
	local antialias = cnvobj.antialias ~= false

	-- The drawing is done on a back buffer bitmap and then copied to the window, so it does not flicker.
	-- (wxLua's wxGCDC does not take a wxAutoBufferedPaintDC, so the buffering is done here)
	local buffer,bw,bh
	cnv:Connect(wx.wxEVT_PAINT,function(event)
		local dc = wx.wxPaintDC(cnv)
		local w,h = cnv:GetClientSizeWH()
		if w <= 0 or h <= 0 then
			dc:delete()
			return
		end
		if not buffer or bw ~= w or bh ~= h then
			if buffer then buffer:delete() end
			buffer,bw,bh = wx.wxBitmap(w,h,24),w,h
		end
		local mdc = wx.wxMemoryDC()
		mdc:SelectObject(buffer)
		local gdc = antialias and wx.wxGCDC(mdc)
		local ok,msg = pcall(callbacks.paint,contextFromDC(gdc or mdc,w,h,mdc))
		if gdc then gdc:delete() end	-- finishes the drawing on the bitmap
		dc:Blit(0,0,w,h,mdc,0,0)
		mdc:SelectObject(wx.wxNullBitmap)
		mdc:delete()
		dc:delete()
		if not ok then
			error(msg,0)
		end
	end)

	cnv:Connect(wx.wxEVT_SIZE,function(event)
		local w,h = cnv:GetClientSizeWH()
		callbacks.resize(w,h)
		event:Skip()
	end)

	for i = 1,#buttonEvents do
		local evt,button,pressed,double = buttonEvents[i][1],buttonEvents[i][2],buttonEvents[i][3],buttonEvents[i][4]
		cnv:Connect(evt,function(event)
			if pressed == 1 then
				cnv:SetFocus()
				-- Keep getting the mouse events while a button is held, also outside the canvas
				if not cnv:HasCapture() then
					cnv:CaptureMouse()
				end
			elseif cnv:HasCapture() and not (event:LeftIsDown() or event:MiddleIsDown() or event:RightIsDown()) then
				cnv:ReleaseMouse()
			end
			callbacks.button(button,pressed,event:GetX(),event:GetY(),statusTable(event,double))
			event:Skip()
		end)
	end
	cnv:Connect(wx.wxEVT_MOUSE_CAPTURE_LOST,function(event) end)	-- must be handled when capturing the mouse

	cnv:Connect(wx.wxEVT_MOTION,function(event)
		callbacks.motion(event:GetX(),event:GetY(),statusTable(event,false))
		event:Skip()
	end)

	return cnv
end

-- Function to get the canvas size in pixels
function getCanvasSize(cnvobj)
	return cnvobj.cnv:GetClientSizeWH()
end

-- Function to draw the canvas. wx draws it in the next paint event.
function redraw(cnvobj)
	cnvobj.cnv:Refresh(false)
end

-- Function to return the mouse position in canvas coordinates
function getMouseOnCanvas(cnvobj)
	local p = cnvobj.cnv:ScreenToClient(wx.wxGetMousePosition())
	return p:GetX(),p:GetY()
end

-- Function to put the mouse pointer at the canvas coordinates
function setMouseOnCanvas(cnvobj,x,y)
	cnvobj.cnv:WarpPointer(x,y)
	return true
end

--------------------------------------------------------------------------------------------------------------
-- DRAWING. The view coordinates have y upwards; the DC coordinate is h-1-y
--------------------------------------------------------------------------------------------------------------

function beginDraw(ctx,bgColor)
	local bg = colour(bgColor)
	ctx.bgRGB = bgColor
	ctx.bgBrush = wx.wxBrush(bg,wx.wxBRUSHSTYLE_SOLID)
	ctx.dc:SetBackground(ctx.bgBrush)
	ctx.dc:Clear()
	ctx.dc:SetBackgroundMode(wx.wxTRANSPARENT)
	ctx.curPen,ctx.curBrush,ctx.curFont = nil,nil,nil
end

function endDraw(ctx)
end

function getContextSize(ctx)
	return ctx.w,ctx.h,ctx.w*25.4/ctx.ppix,ctx.h*25.4/ctx.ppiy
end

function line(ctx,x1,y1,x2,y2)
	outline(ctx)
	local h = ctx.h-1
	ctx.dc:DrawLine(x1,h-y1,x2,h-y2)
end

-- Rectangle with the corners included (like CD)
local function rectangle(ctx,x1,y1,x2,y2)
	local h = ctx.h-1
	local x,y = x1 < x2 and x1 or x2,h-(y1 > y2 and y1 or y2)
	ctx.dc:DrawRectangle(x,y,abs(x2-x1)+1,abs(y2-y1)+1)
end

function rect(ctx,x1,y1,x2,y2)
	outline(ctx)
	rectangle(ctx,x1,y1,x2,y2)
end

function box(ctx,x1,y1,x2,y2)
	fill(ctx,function(ctx) rectangle(ctx,x1,y1,x2,y2) end)
	rectangle(ctx,x1,y1,x2,y2)
end

-- Elliptic arc or sector with center xc,yc and size w,h from angle a1 to a2
local function ellipticArc(ctx,xc,yc,w,h,a1,a2)
	local x,y = floor(xc-w/2),floor(ctx.h-1-yc-h/2)
	if a2-a1 >= 360 then
		ctx.dc:DrawEllipse(x,y,w,h)
	else
		ctx.dc:DrawEllipticArc(x,y,w,h,a1,a2)
	end
end

function arc(ctx,xc,yc,w,h,a1,a2)
	outline(ctx)
	ellipticArc(ctx,xc,yc,w,h,a1,a2)
end

function sector(ctx,xc,yc,w,h,a1,a2)
	fill(ctx,function(ctx) ellipticArc(ctx,xc,yc,w,h,a1,a2) end)
	ellipticArc(ctx,xc,yc,w,h,a1,a2)
end

-- Function to compute the text box of str for the current text attributes of ctx
-- Returns the width, height and the position of the bottom left corner relative to the anchor point (y up, before rotation)
local function textBox(ctx,str)
	local dc = ctx.dc
	if ctx.font and ctx.curFont ~= ctx.font then
		dc:SetFont(ctx.font)
		ctx.curFont = ctx.font
	end
	local w,h,descent = dc:GetTextExtent(str)
	local align = ctx.textAlign or C.BASE_LEFT
	return w,h,-(alignH[align] or 0)*w,textBottom(align,h,descent)
end

-- Rotate x,y by the angle a (degrees counter clockwise)
local function rotate(x,y,a)
	if a == 0 then
		return x,y
	end
	local r = rad(a)
	local c,s = cos(r),sin(r)
	return x*c-y*s,x*s+y*c
end

function text(ctx,x,y,str)
	local w,h,left,bottom = textBox(ctx,str)
	local orient = ctx.textOrient or 0
	-- Top left corner of the text box rotated around the anchor point
	local tx,ty = rotate(left,bottom+h,orient)
	tx,ty = floor(x+tx+0.5),floor(ctx.h-1-(y+ty)+0.5)
	local dc = ctx.dc
	dc:SetTextForeground(ctx.textColour or wx.wxBLACK)
	if orient == 0 then
		dc:DrawText(str,tx,ty)
	else
		dc:DrawRotatedText(str,tx,ty,orient)
	end
end

local PAPERS = {A2 = "wxPAPER_A2",A3 = "wxPAPER_A3",A4 = "wxPAPER_A4",A5 = "wxPAPER_A5",LETTER = "wxPAPER_LETTER",
	LEGAL = "wxPAPER_LEGAL",TABLOID = "wxPAPER_TABLOID"}

-- Function to print. Shows the print dialog and calls drawFunc(ctx) to draw the page. setup (optional) =
-- {paper = <name>, paperW =, paperH = <mm>, landscape = <boolean>} chooses the paper in the dialog. ctx.paperX and
-- ctx.paperY are the pixels between the paper's left and top edges and the printable area
function printDrawing(cnvobj,name,drawFunc,setup)
	local printout = wx.wxLuaPrintout(name)
	local err
	printout.HasPage = function(self,page)
		return page == 1
	end
	printout.GetPageInfo = function(self)
		return 1,1,1,1
	end
	printout.OnPrintPage = function(self,page)
		local dc = self:GetDC()
		local w,h = dc:GetSize()
		local ctx = contextFromDC(dc,w,h)
		pcall(function()
			local r = self:GetPaperRectPixels()
			ctx.paperX,ctx.paperY = -r:GetX(),-r:GetY()
		end)
		local ok,msg = pcall(drawFunc,ctx)
		if not ok then
			err = msg
		end
		return true
	end
	local printer
	if setup then
		local pd = wx.wxPrintData()
		local id = setup.paper and PAPERS[setup.paper:upper()]
		if id and wx[id] then
			pd:SetPaperId(wx[id])
		elseif setup.paperW and setup.paperH then
			pd:SetPaperId(wx.wxPAPER_NONE)
			pd:SetPaperSize(wx.wxSize(floor(setup.paperW+0.5),floor(setup.paperH+0.5)))
		end
		pd:SetOrientation(setup.landscape and wx.wxLANDSCAPE or wx.wxPORTRAIT)
		printer = wx.wxPrinter(wx.wxPrintDialogData(pd))
	else
		printer = wx.wxPrinter()
	end
	local stat = printer:Print(cnvobj.cnv,printout,true)
	printout:delete()
	if err then
		error(err,0)
	end
	return stat
end

--------------------------------------------------------------------------------------------------------------
-- VISUAL ATTRIBUTES (see guifw_iup.lua for the attribute tables)
-- Each function returns a closure that sets the attributes on a drawing context. zoom is the number of database
-- units per pixel; sizes given in pixels are divided by it. The pens and fonts are kept for each pixel size.
--------------------------------------------------------------------------------------------------------------

-- Function to make a font. size is in pixels, style is the lua-gl font style flags
local function makeFont(typeface,style,size)
	local font = wx.wxFont(wx.wxSize(0,size),familyMap[typeface] or wx.wxFONTFAMILY_DEFAULT,
		band(style,C.ITALIC) ~= 0 and wx.wxFONTSTYLE_ITALIC or wx.wxFONTSTYLE_NORMAL,
		band(style,C.BOLD) ~= 0 and wx.wxFONTWEIGHT_BOLD or wx.wxFONTWEIGHT_NORMAL,
		band(style,C.UNDERLINE) ~= 0,
		faceMap[typeface] or typeface or "")
	if band(style,C.STRIKEOUT) ~= 0 then
		font:SetStrikethrough(true)
	end
	return font
end

-- The function that sets a text's attributes on the canvas, from attr = {color =, typeface =, size =, style =,
-- align =, orient =} (checked by utility.validateVisualAttr)
function getTextAttrFunc(attr)
	local typeface = attr.typeface
	local style = attr.style or C.PLAIN
	local size = attr.size
	local align = attr.align
	local orient = attr.orient or 0
	local col = colour(attr.color)
	local fonts = {}

	return function(ctx,zoom)
		local px = floor(size/zoom)
		if px < 1 then px = 1 end
		local font = fonts[px]
		if not font then
			font = makeFont(typeface,style,px)
			fonts[px] = font
		end
		ctx.font = font
		ctx.textColour = col
		ctx.textAlign = align
		ctx.textOrient = orient
	end
end

-- DC used to measure text when there is no drawing going on
local measureCtx
local function getMeasureCtx()
	if not measureCtx then
		local bmp = wx.wxBitmap(1,1)
		local dc = wx.wxMemoryDC()
		dc:SelectObject(bmp)
		measureCtx = contextFromDC(dc,1,1)
		measureCtx.bmp = bmp
	end
	return measureCtx
end

-- Function to return the corners of the text box (x1,y1,...,x4,y4: bottom left, bottom right, top right, top left)
-- when the text is placed at x,y. The text attributes are set by calling attrFunc at zoom 1.
function textBounds(cnvobj,attrFunc,x,y,str)
	local ctx = getMeasureCtx()
	attrFunc(ctx,1)
	local w,h,left,bottom = textBox(ctx,str)
	local orient = ctx.textOrient or 0
	local corners = {left,bottom, left+w,bottom, left+w,bottom+h, left,bottom+h}
	for i = 1,8,2 do
		local cx,cy = rotate(corners[i],corners[i+1],orient)
		corners[i],corners[i+1] = x+cx,y+cy
	end
	return corners
end

local screenPPI
-- Function to convert the font size in points to pixels on the screen
function fontPt2Pixel(cnvobj,points)
	if not screenPPI then
		local sdc = wx.wxScreenDC()
		screenPPI = sdc:GetPPI():GetHeight()
		sdc:delete()
	end
	return floor(points*screenPPI/72+0.5)
end

-- Function to make a pen
local function makePen(col,width,style,join,cap)
	local pen
	local dashes = type(style) == "table" and style or lineDashes[style]
	if dashes then
		-- Dashes are given in pixels, wx takes them in units of the pen width
		local d = {}
		for i = 1,#dashes do
			d[i] = dashes[i]/width
			if d[i] < 1 then d[i] = 1 end
			d[i] = floor(d[i]+0.5)
		end
		pen = wx.wxPen(col,width,wx.wxPENSTYLE_USER_DASH)
		pen:SetDashes(d)
	else
		pen = wx.wxPen(col,width,wx.wxPENSTYLE_SOLID)
	end
	pen:SetJoin(penJoin[join] or wx.wxJOIN_MITER)
	pen:SetCap(penCap[cap] or wx.wxCAP_BUTT)
	return pen
end

-- The function that sets a line's attributes on the canvas, from attr = {color =, style =, width =, join =, cap =}
function getNonFilledObjAttrFunc(attr)
	local col = colour(attr.color)
	local style = attr.style
	local width = attr.width or 1
	local join = attr.join
	local cap = attr.cap
	local pens = {}

	return function(ctx,zoom)
		local w = floor(width/zoom+0.5)
		if w < 1 then w = 1 end
		local pen = pens[w]
		if not pen then
			pen = makePen(col,w,style,join,cap)
			pens[w] = pen
		end
		ctx.pen = pen
	end
end

-- Function to make a brush from a bitmap made of the matrix m (array of rows, top row first). pixel(v) gives the r,g,b of an element
local function bitmapBrush(m,pixel)
	local h,w = #m,#m[1]
	local im = wx.wxImage(w,h)
	for i = 1,h do
		for j = 1,w do
			local r,g,b = pixel(m[i][j])
			im:SetRGB(j-1,i-1,r,g,b)
		end
	end
	local brush = wx.wxBrush(wx.wxBitmap(im))
	im:delete()
	return brush
end

-- The function that sets a fill's attributes on the canvas, from attr = {color =, bopa =, style =, hatch =,
-- stipple =, pattern =}
function getFilledObjAttrFunc(attr)
	local col = colour(attr.color)
	local opaque = attr.bopa == C.OPAQUE
	local brush,fillPen
	local fillOpaque = false
	if attr.style == C.HATCH then
		brush = wx.wxBrush(col,hatchStyle[attr.hatch] or wx.wxBRUSHSTYLE_CROSS_HATCH)
		fillOpaque = opaque
	elseif attr.style == C.STIPPLE then
		-- The ones are the color and the zeros the background color. wx bitmap brushes ignore masks and alpha on Windows,
		-- so a TRANSPARENT stipple is drawn like an OPAQUE one: it covers what is under it.
		-- The brush is made for each background color.
		local c,stipple = attr.color,attr.stipple
		local brushes = {}
		return function(ctx,zoom)
			local bg = ctx.bgRGB
			local key = bg[1]..","..bg[2]..","..bg[3]
			local b = brushes[key]
			if not b then
				b = bitmapBrush(stipple,function(v)
					if v == 1 then
						return c[1],c[2],c[3]
					end
					return bg[1],bg[2],bg[3]
				end)
				brushes[key] = b
			end
			ctx.brush = b
			ctx.fillPen = nil
			ctx.fillOpaque = false
		end
	elseif attr.style == C.PATTERN then
		brush = bitmapBrush(attr.pattern,function(v) return v[1],v[2],v[3] end)
	elseif attr.style == C.HOLLOW then
		-- Hollow fill draws only the boundary
		brush = transparentBrush
		fillPen = wx.wxPen(col,1,wx.wxPENSTYLE_SOLID)
	else
		brush = wx.wxBrush(col,wx.wxBRUSHSTYLE_SOLID)
	end

	return function(ctx,zoom)
		ctx.brush = brush
		ctx.fillPen = fillPen
		ctx.fillOpaque = fillOpaque
	end
end

-- IMAGE objects. The picture: cnvobj.options.imageSource(cnvobj,obj,w,h) (a wxBitmap of w x h pixels, made by the
-- application at the size it is drawn: sharp at any zoom), else obj.image (base64 data of any format wx reads)
-- decoded once and scaled to the size (both kept until the data or the size changes). Nothing is drawn for a
-- picture of more than 25 million pixels (zoomed far in): the rectangle is drawn instead
local imageCache = setmetatable({},{__mode = "k"})	-- obj -> {data =, image = <wxImage>, w =, h =, bitmap =}
function image(ctx,x1,y1,x2,y2,img)
	local h = ctx.h-1
	local x,y = x1 < x2 and x1 or x2,h-(y1 > y2 and y1 or y2)
	local w,hh = abs(x2-x1)+1,abs(y2-y1)+1
	if w < 2 or hh < 2 or w*hh > 25e6 then return false end
	local obj,cnvobj = img.obj,img.cnvobj
	local bmp
	local source = cnvobj and cnvobj.options and cnvobj.options.imageSource
	if source then
		bmp = source(cnvobj,obj,w,hh)
	end
	if not bmp and type(obj.image) == "string" then
		local c = imageCache[obj]
		if not c or c.data ~= obj.image then
			local bytes = UTIL.base64Decode(obj.image)
			local ok,im = pcall(function()
				return wx.wxImage(wx.wxMemoryInputStream(bytes,#bytes),wx.wxBITMAP_TYPE_ANY)
			end)
			c = {data = obj.image,image = ok and im:IsOk() and im or nil}
			imageCache[obj] = c
		end
		if c.image then
			if c.w ~= w or c.h ~= hh then
				c.bitmap = wx.wxBitmap(c.image:Scale(w,hh,wx.wxIMAGE_QUALITY_HIGH))
				c.w,c.h = w,hh
			end
			bmp = c.bitmap
		end
	end
	if not bmp then return false end
	ctx.dc:DrawBitmap(bmp,x,y,true)
	return true
end
