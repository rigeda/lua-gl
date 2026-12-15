-- Regression test of lua-gl: runs the test cases, loads the .dia files and drives the interactive operations.
-- For every scenario it logs a dump of cnvobj.drawn, the hook calls and other results, and saves an image of the drawing.
-- Run it from this directory:  lua regress.lua <output directory> [iup|wx|headless]
-- headless needs no window: the images are SVG files made by the headless backend (its text sizes are estimates)
-- Compare two runs (for example before and after a change) with:  lua regress_compare.lua <dir1> <dir2>
-- The mouse is simulated by calling the event functions the engine gives to the backend (GUIFW.newCanvas callbacks),
-- so the same script tests every backend. The backend specific parts (window, image files, print redirection) are in BACKEND below.
local OUT = assert(arg[1],"Usage: lua regress.lua <output directory> [iup|wx|headless]")
local BACKENDNAME = arg[2] or "iup"
require("submodsearcher")

local log = {}
local function L(...)
	local t = {}
	for i = 1,select("#",...) do t[#t+1] = tostring((select(i,...))) end
	log[#log+1] = table.concat(t," ")
end

--------------------------------------------------------------------------------------------------------
-- BACKEND specific parts
--	init()						load the GUI library (before lua-gl so that lua-gl.guifw picks this backend)
--	options						(optional) table of extra options for lua-gl.new
--	show(cnvobj)				put the canvas in a window and show it
--	image(name,showGrid)		save an image of the drawing to OUT/<number>_<name>.<ext>
--	redirectPrint(fname)		make the next prints go to the file fname (without the extension) and return a function to undo it
--	window(L,events)			(optional) check the real window: its events and painting. L logs, events are the engine's event functions
--	close()
--------------------------------------------------------------------------------------------------------
local BACKEND = {}
local imageN = 0
local function imageName(name,ext)
	imageN = imageN + 1
	return OUT.."/"..string.format("%02d",imageN).."_"..name.."."..ext
end

BACKEND.iup = {
	init = function()
		require("iuplua")
		require("cdlua")
		require("iupluacd")
	end,
	show = function(cnvobj)
		BACKEND.dlg = iup.dialog{iup.vbox{cnvobj.cnv}; title="regress"}
		BACKEND.dlg:showxy(iup.CENTER,iup.CENTER)
	end,
	image = function(name,showGrid)
		-- SVG of 900x600 pixels at 3.7795 px/mm
		local c = cd.CreateCanvas(cd.SVG,imageName(name,"svg").." 238.125x158.75 3.7795")
		require("lua-gl.render").render(cnvobj,{canvas = c},nil,showGrid)
		c:Kill()
	end,
	redirectPrint = function(fname)
		local cc = cd.CreateCanvas
		cd.CreateCanvas = function(driver,data,...)
			if driver == cd.PRINTER then
				return cc(cd.SVG,fname..".svg 210x297 4")	-- A4 at 4 px/mm
			end
			return cc(driver,data,...)
		end
		return function() cd.CreateCanvas = cc end
	end,
	close = function()
		BACKEND.dlg:destroy()
		iup.Close()
	end,
}

BACKEND.wx = {
	init = function()
		require("wx")
		wx.wxInitAllImageHandlers()
		BACKEND.frame = wx.wxFrame(wx.NULL,wx.wxID_ANY,"regress")
		BACKEND.wx.options = {parent = BACKEND.frame}
	end,
	show = function(cnvobj)
		local sizer = wx.wxBoxSizer(wx.wxVERTICAL)
		sizer:Add(cnvobj.cnv,1,wx.wxEXPAND)
		BACKEND.frame:SetSizerAndFit(sizer)
		BACKEND.frame:Show(true)
	end,
	-- Render on a bitmap of w x h pixels through the same kind of DC as the screen and save it as a PNG file
	-- ppmm sets the resolution in pixels per mm (default: the bitmap's)
	render = function(fname,w,h,draw,ppmm)
		local GUIFW = require("lua-gl.guifw")
		local bmp = wx.wxBitmap(w,h,24)
		local mdc = wx.wxMemoryDC()
		mdc:SelectObject(bmp)
		local gdc = wx.wxGCDC(mdc)
		local ctx = GUIFW.contextFromDC(gdc,w,h,mdc)
		if ppmm then
			ctx.ppix,ctx.ppiy = ppmm*25.4,ppmm*25.4
		end
		draw(ctx)
		gdc:delete()
		mdc:SelectObject(wx.wxNullBitmap)
		mdc:delete()
		bmp:SaveFile(fname,wx.wxBITMAP_TYPE_PNG)
		bmp:delete()
	end,
	image = function(name,showGrid)
		BACKEND.wx.render(imageName(name,"png"),900,600,function(ctx)
			require("lua-gl.render").render(cnvobj,ctx,nil,showGrid)
		end)
	end,
	-- The print dialog cannot be used here: the page is drawn on an A4 bitmap at 4 px/mm instead
	redirectPrint = function(fname)
		local GUIFW = require("lua-gl.guifw")
		local printDrawing = GUIFW.printDrawing
		GUIFW.printDrawing = function(cnvobj,name,drawFunc)
			BACKEND.wx.render(fname..".png",840,1188,drawFunc,4)
			return true
		end
		return function() GUIFW.printDrawing = printDrawing end
	end,
	-- Check the window: wx mouse events go through the backend's handlers (wxLua cannot set the position of a made up
	-- mouse event, so they are all at 0,0) and the paint event draws the window. Saves a copy of the window contents.
	window = function(L,events)
		local cnv = cnvobj.cnv
		local paints = 0
		local sending	-- true while the test sends its events: the real mouse may move over the window too
		local paint,button,motion = events.paint,events.button,events.motion
		events.paint = function(...) paints = paints + 1 return paint(...) end
		events.button = function(b,p,x,y,st)
			local s = {}
			for k,v in pairs(st) do if v then s[#s+1] = k end end
			table.sort(s)
			if sending then L("wx button",b,p,x,y,"status="..table.concat(s,",")) end
			return button(b,p,x,y,st)
		end
		events.motion = function(x,y,st) if sending then L("wx motion",x,y) end return motion(x,y,st) end
		-- the events must not start anything in the engine
		sending = true
		for _,t in ipairs{wx.wxEVT_MOTION,wx.wxEVT_LEFT_DOWN,wx.wxEVT_LEFT_UP,wx.wxEVT_LEFT_DCLICK,wx.wxEVT_LEFT_UP,
		  wx.wxEVT_MIDDLE_DOWN,wx.wxEVT_MIDDLE_UP,wx.wxEVT_RIGHT_DOWN,wx.wxEVT_RIGHT_UP} do
			local e = wx.wxMouseEvent(t)
			e:SetEventObject(cnv)
			cnv:GetEventHandler():ProcessEvent(e)
		end
		sending = false
		L("wx mouse capture released",not cnv:HasCapture())
		-- Paint: run the event loop until the window has been painted
		cnvobj:refresh()
		local timer = wx.wxTimer(BACKEND.frame)
		local ticks = 0
		BACKEND.frame:Connect(wx.wxEVT_TIMER,function()
			ticks = ticks + 1
			if paints > 0 or ticks > 50 then
				timer:Stop()
				wx.wxGetApp():ExitMainLoop()
			end
		end)
		timer:Start(100)
		wx.wxGetApp():MainLoop()
		L("wx painted",paints > 0)
		local w,h = cnv:GetClientSizeWH()
		L("wx canvas size",w,h,"engine size",cnvobj.width,cnvobj.height)
		local bmp = wx.wxBitmap(w,h,24)
		local mdc = wx.wxMemoryDC()
		mdc:SelectObject(bmp)
		local cdc = wx.wxClientDC(cnv)
		mdc:Blit(0,0,w,h,cdc,0,0)
		cdc:delete()
		mdc:SelectObject(wx.wxNullBitmap)
		mdc:delete()
		bmp:SaveFile(imageName("window","png"),wx.wxBITMAP_TYPE_PNG)
		events.paint,events.button,events.motion = paint,button,motion
	end,
	close = function()
		BACKEND.frame:Destroy()
	end,
}

BACKEND.headless = {
	init = function()
		package.loaded["lua-gl.guifw"] = require("lua-gl.guifw_headless")
	end,
	show = function(cnvobj)
	end,
	-- Write the SVG of a drawing context of the headless backend
	write = function(fname,ctx)
		local f = io.open(fname,"w")
		f:write(require("lua-gl.guifw").toSVG(ctx))
		f:close()
	end,
	image = function(name,showGrid)
		local GUIFW = require("lua-gl.guifw")
		local ctx = GUIFW.newContext(900,600)
		require("lua-gl.render").render(cnvobj,ctx,nil,showGrid)
		BACKEND.headless.write(imageName(name,"svg"),ctx)
	end,
	-- The headless backend keeps the printed page: write it after each print
	redirectPrint = function(fname)
		local GUIFW = require("lua-gl.guifw")
		local printDrawing = GUIFW.printDrawing
		GUIFW.printDrawing = function(...)
			local ok = printDrawing(...)
			BACKEND.headless.write(fname..".svg",GUIFW.lastPrint)
			return ok
		end
		return function() GUIFW.printDrawing = printDrawing end
	end,
	close = function()
	end,
}

local B = assert(BACKEND[BACKENDNAME],"Unknown backend "..BACKENDNAME)
B.init()

local LGL = require("lua-gl")
tu = require("tableUtils")
local GUIFW = require("lua-gl.guifw")
local C = require("lua-gl.constants")

-- Fake mouse position (canvas coordinates)
local mouse = {x=0,y=0}
GUIFW.getMouseOnCanvas = function() return mouse.x,mouse.y end

-- Function to create a lua-gl canvas with the options the backend needs
local function newLGL(para)
	for k,v in pairs(B.options or {}) do
		para[k] = v
	end
	return assert(LGL.new(para))
end

-- Keep the event functions the engine gives to the backend
local events
do
	local newCanvas = GUIFW.newCanvas
	GUIFW.newCanvas = function(cnvobj,width,height,callbacks,...)
		events = callbacks
		return newCanvas(cnvobj,width,height,callbacks,...)
	end
	cnvobj = newLGL{grid_x = 5, grid_y = 5, width = 900, height = 600, gridVisibility = true, snapGrid = true, showBlockingRect = true}
	GUIFW.newCanvas = newCanvas
end
B.show(cnvobj)

local function sortedKeys(t)
	local k = {}
	for key in pairs(t) do k[#k+1] = key end
	table.sort(k,function(a,b) return tostring(a) < tostring(b) end)
	return k
end
local function ser(v,depth)
	depth = depth or 0
	if type(v) ~= "table" then return type(v)=="string" and string.format("%q",v) or tostring(v) end
	if depth > 4 then return "{...}" end
	local p = {}
	for _,k in ipairs(sortedKeys(v)) do p[#p+1] = tostring(k).."="..ser(v[k],depth+1) end
	return "{"..table.concat(p,",").."}"
end
local function arr(a) return a and table.concat(a,",") or "nil" end

local function dump(name)
	L("=== DUMP",name)
	local d = cnvobj.drawn
	for i,o in ipairs(d.order) do
		local it = o.item
		if o.type == "object" then
			local grp = {}
			if it.group then for _,g in ipairs(it.group) do grp[#grp+1] = g.id end end
			local prt = {}
			for _,p in ipairs(it.port) do prt[#prt+1] = p.id end
			L(i,"OBJ",it.id,it.shape,"x="..arr(it.x),"y="..arr(it.y),"order="..tostring(it.order),"grp="..arr(grp),"ports="..arr(prt),
				"data="..ser(it.data),"vattr="..ser(it.vattr))
		else
			L(i,"CONN",it.id,"order="..tostring(it.order),"vattr="..ser(it.vattr))
			for j,s in ipairs(it.segments) do
				L("   seg",j,s.start_x,s.start_y,s.end_x,s.end_y,"vattr="..ser(s.vattr))
			end
			for j,jn in ipairs(it.junction) do L("   junc",j,jn.x,jn.y) end
			local prt = {}
			for _,p in ipairs(it.port) do prt[#prt+1] = p.id end
			L("   ports="..arr(prt))
		end
	end
	for _,p in ipairs(d.port) do
		local c = {}
		for _,cc in ipairs(p.conn) do c[#c+1] = cc.id end
		L("PORT",p.id,p.x,p.y,"obj="..tostring(p.obj and p.obj.id),"conn="..arr(c))
	end
	L("ids",d.obj.ids,d.port.ids,d.conn.ids,"groups="..#d.group,"ops="..#cnvobj.op)
	local ok,msg = cnvobj.checkData(d)
	L("checkData",ok,msg)
end


local function snapshot(name)
	dump(name)
	B.image(name,false)
end

-- Event simulation (database coordinates)
local function scr(x,y) return cnvobj:dCoor2sCoor(x,y) end
local function nostatus() return {} end	-- no key or button held
local function moveTo(x,y)
	local sx,sy = scr(x,y)
	mouse.x,mouse.y = sx,sy
	events.motion(sx,sy,nostatus())
end
local function setMouse(x,y)
	mouse.x,mouse.y = scr(x,y)
end
local function click(x,y,button)
	button = button or C.BUTTON1
	local sx,sy = scr(x,y)
	mouse.x,mouse.y = sx,sy
	events.button(button,1,sx,sy,nostatus())
	events.button(button,0,sx,sy,nostatus())
end

cnvobj:addHook("MOUSECLICKPRE",function(b,p,x,y) L("HOOK PRE",b,p,x,y) end,"pre")
cnvobj:addHook("MOUSECLICKPOST",function(b,p,x,y) L("HOOK POST",b,p,x,y) end,"post")

local function scenario(name,f)
	L("##### SCENARIO",name)
	local ok,err = xpcall(f,debug.traceback)
	if not ok then L("ERROR",(tostring(err):match("^[^\n]*"))) end
	-- Make sure no operation remains for the next scenario
	local op = cnvobj.op
	while #op > 1 and op[#op].finish do
		local n = #op
		local ok2,e2 = pcall(op[#op].finish)
		if not ok2 then L("FINISH ERROR",(tostring(e2):match("^[^\n]*"))) end
		if #op == n then op[n] = nil end
	end
end

local function fresh()
	-- erase resets hooks too so re-add them
	cnvobj:erase()
	cnvobj:addHook("MOUSECLICKPRE",function(b,p,x,y) L("HOOK PRE",b,p,x,y) end,"pre")
	cnvobj:addHook("MOUSECLICKPOST",function(b,p,x,y) L("HOOK POST",b,p,x,y) end,"post")
	UNDO = {}
	cnvobj:addHook("UNDOADDED",function(d) UNDO[#UNDO+1] = d end,"undo")
end

-- 1. Scripted test cases
for _,tc in ipairs{"testcase1","testcase1-1","testcase2","testcase3","testcase4","testcase5","testcase6","testcase7","testcase8","testcase9"} do
	scenario(tc,function()
		fresh()
		dofile(tc..".lua")
		snapshot(tc)
	end)
end

-- 2. Load .dia files
for _,f in ipairs{"comp1","compA","compB","compC","demo","mos3","nmos3","nmos4","schematic","testcase-baddata"} do
	scenario("load_"..f,function()
		fresh()
		local fh = io.open(f..".dia","r")
		local s = fh:read("*a")
		fh:close()
		local env = {}
		local chunk = load(s,f,"t",env)
		chunk()
		local ok,msg = cnvobj:load(env.lgl,0,0,0,0)
		L("load",f,ok,msg)
		snapshot("load_"..f)
	end)
end

-- 3. Interactive operations
scenario("interactive",function()
	fresh()
	setMouse(100,100)
	cnvobj:drawObj("RECT")
	moveTo(150,130) moveTo(200,160)
	click(200,160)
	dump("after RECT draw")

	setMouse(300,100)
	cnvobj:drawObj("FILLEDELLIPSE")
	moveTo(400,180)
	click(400,180)

	setMouse(500,300)
	cnvobj:drawObj("ARC")
	moveTo(600,400) click(600,400)
	moveTo(600,350) click(600,350)
	moveTo(550,400) click(550,400)
	dump("after ARC draw")

	setMouse(100,400)
	cnvobj:drawObj("LINE")
	moveTo(200,450) click(200,450)
	snapshot("interactive_draws")

	-- ports and connector
	local o1 = cnvobj.drawn.obj[1]
	local p1 = cnvobj:addPort(200,130,o1.id)
	local o2 = cnvobj:drawObj("RECT",{{x=600,y=100},{x=700,y=200}})
	local p2 = cnvobj:addPort(600,150,o2.id)
	setMouse(200,130)
	cnvobj:drawConnector()
	moveTo(300,130) moveTo(400,140)
	click(400,140)
	moveTo(500,150) moveTo(600,150)
	click(600,150)
	snapshot("interactive_conn")

	-- Right click end of connector in free space
	setMouse(100,300)
	cnvobj:drawConnector()
	moveTo(150,300) moveTo(200,330)
	click(200,330,C.BUTTON3)
	dump("after right click conn")

	-- moveObj interactive
	setMouse(150,130)
	cnvobj:moveObj({o2})
	moveTo(170,140) moveTo(180,160)
	click(180,160)
	snapshot("moveObj")

	-- dragObj interactive
	setMouse(620,170)
	cnvobj:dragObj({o2})
	moveTo(640,200) moveTo(660,240)
	click(660,240)
	snapshot("dragObj")

	-- moveConn interactive
	local c = cnvobj.drawn.conn[#cnvobj.drawn.conn]
	setMouse(150,300)
	cnvobj:moveConn({c})
	moveTo(160,310) moveTo(170,320)
	click(170,320)
	snapshot("moveConn")

	-- dragSegment interactive
	local c1 = cnvobj.drawn.conn[1]
	setMouse(300,130)
	cnvobj:dragSegment({{conn=c1,seg=1}})
	moveTo(300,100) moveTo(300,80)
	click(300,80)
	snapshot("dragSegment")

	-- move (generic) interactive
	setMouse(350,150)
	cnvobj:move({cnvobj.drawn.obj[2]})
	moveTo(360,160) moveTo(380,170)
	click(380,170)
	snapshot("move")

	-- drag (generic) interactive
	setMouse(150,130)
	cnvobj:drag({o1})
	moveTo(140,120) moveTo(120,100)
	click(120,100)
	snapshot("drag")

	-- non interactive versions
	cnvobj:moveObj({o1},20,10)
	cnvobj:dragObj({o2},-20,10)
	snapshot("noninteractive")

	-- undo few times
	cnvobj:undo(table.remove(UNDO)) cnvobj:undo(table.remove(UNDO))
	snapshot("undo2")
end)

scenario("text_interactive",function()
	fresh()
	setMouse(300,300)
	local r1,r2 = cnvobj:drawObj("TEXT",nil,{text="Hello"})
	L("text draw returned",r1,r2)
	dump("after TEXT draw")
	-- Next click should not misbehave
	click(310,310)
	dump("after click post TEXT")
	snapshot("text_interactive")
end)

-- 4. Visual attributes
scenario("attributes",function()
	fresh()
	local G = cnvobj.GRAPHICS
	local o = cnvobj:drawObj("RECT",{{x=50,y=50},{x=150,y=150}},nil,{color={255,0,0},style=G.DASHED,width=3,join=G.ROUND,cap=G.CAPROUND})
	cnvobj:drawObj("RECT",{{x=200,y=50},{x=300,y=150}},nil,{color={0,128,0},style={8,4,2,4},width=2,join=G.MITER,cap=G.CAPFLAT})
	cnvobj:drawObj("FILLEDRECT",{{x=350,y=50},{x=450,y=150}},nil,{color={0,0,255},bopa=G.TRANSPARENT,style=G.HATCH,hatch=G.CROSS})
	cnvobj:drawObj("FILLEDRECT",{{x=500,y=50},{x=600,y=150}},nil,{color={0,0,255},bopa=G.OPAQUE,style=G.HATCH,hatch=G.HORIZONTAL})
	cnvobj:drawObj("FILLEDELLIPSE",{{x=650,y=50},{x=750,y=150}},nil,{color={200,0,200},bopa=G.OPAQUE,style=G.SOLID})
	for i,al in ipairs{"NORTH","SOUTH","EAST","WEST","CENTER","BASE_LEFT","BASE_RIGHT"} do
		cnvobj:drawObj("TEXT",{{x=100*i,y=300}},{text=al},{color={0,0,0},typeface="Helvetica",style=G.BOLD,size=14,align=G[al],orient=(i%2==0) and 30 or 0})
	end
	cnvobj:drawObj("BLOCKINGRECT",{{x=50,y=400},{x=200,y=500}})
	cnvobj:drawObj("ARC",{{x=300,y=400},{x=400,y=500},{x=400,y=450},{x=350,y=500}})
	cnvobj:drawObj("FILLEDARC",{{x=450,y=400},{x=550,y=500},{x=550,y=450},{x=500,y=500}})
	cnvobj:drawObj("ELLIPSE",{{x=600,y=400},{x=700,y=480}})
	cnvobj:drawObj("LINE",{{x=720,y=400},{x=850,y=500}})
	snapshot("attributes")
	-- text hit testing
	L("text hit",#cnvobj:getObjFromXY(100,300),#cnvobj:getObjFromXY(105,305),#cnvobj:getObjFromXY(800,580))
	L("rect sel", #cnvobj:getObjinRect(0,250,900,350,true), #cnvobj:getObjinRect(0,250,900,350,false))
	-- zoomed / panned render
	cnvobj.viewPort = {xmin=100,ymin=50,xmax=549}
	B.image("attributes_zoom",false)
	B.image("grid_lines_zoom",true)
	cnvobj.viewOptions.gridMode = 2
	B.image("grid_rect_zoom",true)
	cnvobj.viewPort = {xmin=0,ymin=0,xmax=899}
	B.image("grid_rect",true)
	cnvobj.viewOptions.gridMode = 1
	B.image("grid_dots",true)
	L("coords", cnvobj:sCoor2dCoor(100,100), cnvobj:dCoor2sCoor(100,100))
	L("viewportPara", cnvobj:viewportPara(cnvobj.viewPort))
	L("fontPt2Pixel", cnvobj:fontPt2Pixel(12))
	L("MOUSE", cnvobj.MOUSE.BUTTON1, cnvobj.MOUSE.BUTTON2, cnvobj.MOUSE.BUTTON3)
end)

-- 5. Fill styles
scenario("fills",function()
	fresh()
	local G = cnvobj.GRAPHICS
	local r = function(...) local a,b = cnvobj:drawObj(...) L("draw",a and a.id,b) end
	r("FILLEDRECT",{{x=50,y=50},{x=150,y=150}},nil,{color={255,0,0},bopa=G.OPAQUE,style=G.HATCH,hatch=G.FDIAGONAL})
	r("FILLEDRECT",{{x=200,y=50},{x=300,y=150}},nil,{color={255,0,0},bopa=G.TRANSPARENT,style=G.HATCH,hatch=G.BDIAGONAL})
	r("FILLEDRECT",{{x=350,y=50},{x=450,y=150}},nil,{color={0,0,255},bopa=G.OPAQUE,style=G.STIPPLE,stipple={{1,0,0,0},{0,1,0,0},{0,0,1,0},{0,0,0,1}}})
	r("FILLEDRECT",{{x=500,y=50},{x=600,y=150}},nil,{color={0,0,255},bopa=G.OPAQUE,style=G.PATTERN,pattern={{{255,0,0},{0,255,0}},{{0,0,255},{255,255,0}}}})
	r("FILLEDRECT",{{x=650,y=50},{x=750,y=150}},nil,{color={0,0,255},bopa=G.OPAQUE,style="BOGUS"})
	snapshot("fills")
end)

-- 6. Printing: the printer is redirected to an image file
scenario("highlight",function()
	fresh()
	local o = cnvobj:drawObj("RECT",{{x=50,y=50},{x=150,y=150}})
	local t = cnvobj:drawObj("TEXT",{{x=200,y=100}},{text="High"})
	local fr = cnvobj:drawObj("FILLEDRECT",{{x=300,y=50},{x=400,y=150}})
	cnvobj:drawObj("ELLIPSE",{{x=450,y=50},{x=550,y=150}})
	cnvobj:drawConnector({{start_x=50,start_y=250,end_x=400,end_y=250}})
	local before = cnvobj:save()
	for _,it in ipairs{o,t,fr,cnvobj.drawn.conn[1]} do
		cnvobj:highlight(it,{255,0,255})
	end
	snapshot("highlight")
	L("highlight not saved",cnvobj:save() == before)
	cnvobj:highlight(o,nil)
	cnvobj:clearHighlights()
	snapshot("highlight_cleared")
end)

scenario("motion_hook",function()
	fresh()
	local h = cnvobj:addHook("MOUSEMOTION",function(x,y,st) L("MOTION HOOK",x,y,type(st)) end,"motion")
	moveTo(100,100)
	click(100,100)
	moveTo(200,150)
	click(200,150)
	cnvobj:removeHook(h)
	moveTo(300,300)	-- no hook any more
end)

scenario("arc_flip_copy",function()
	fresh()
	local arc = cnvobj:drawObj("ARC",{{x=100,y=100},{x=200,y=200},{x=200,y=150},{x=150,y=100}})
	L("ARC before",table.concat(arc.x,","),table.concat(arc.y,","))
	cnvobj:rotateFlipItems({arc},150,150,"h")
	L("ARC flipped h",table.concat(arc.x,","),table.concat(arc.y,","))
	cnvobj:rotateFlipItems({arc},150,150,90)
	L("ARC rotated",table.concat(arc.x,","),table.concat(arc.y,","))
	snapshot("arc_flip")
	local l = cnvobj:drawObj("LINE",{{x=300,y=100},{x=300,y=200}})
	local p = cnvobj:addPort(300,200,l.id)
	p.name = "A"
	cnvobj:drawConnector({{start_x=300,start_y=200,end_x=400,end_y=200}})
	local cp,map = cnvobj:copy({l,{conn=cnvobj.drawn.conn[1],seg=1}})
	L("COPY port name",cp.port[1].name,"map",map[cp.obj[1].id],map[cp.port[1].id],map[cp.conn[1].id])
end)

scenario("print",function()
	fresh()
	local undoRedirect = B.redirectPrint(OUT.."/99_print")
	-- First item is a connector (doprint used to crash on it)
	cnvobj:drawConnector({{start_x=100,start_y=100,end_x=300,end_y=100}})
	dofile("testcase1.lua")
	local ok,e = pcall(cnvobj.doprint,cnvobj,"test",10,10,10,10)
	L("doprint connector first",ok,ok and "" or tostring(e):match("[^\n]*"))
	fresh()
	dofile("testcase1.lua")
	ok,e = pcall(cnvobj.doprint,cnvobj,"test",10,10,10,10)
	L("doprint",ok,ok and "" or tostring(e):match("[^\n]*"))
	undoRedirect()
	-- At a fixed scale: 0.254 mm per unit, the area's top left at the paper's top left
	undoRedirect = B.redirectPrint(OUT.."/99_print_scaled")
	ok,e = pcall(cnvobj.doprint,cnvobj,"test",{mmPerUnit = 0.254,area = {xmin = 0,ymin = 0,xmax = 1000,ymax = 500},
		paper = "A4",paperW = 210,paperH = 297,landscape = true})
	L("doprint scaled",ok,ok and "" or tostring(e):match("[^\n]*"))
	local GUIFW = require("lua-gl.guifw")
	local lp = GUIFW.lastPrint
	if lp and lp.zoom then
		L("scaled page",lp.w,lp.h,string.format("%.4f %.2f %.2f",lp.zoom,lp.xm,lp.ym))
	end
	undoRedirect()
end)

-- 7. getVisualAttr on every object and segment (the Demo selection calls it)
scenario("getVisualAttr",function()
	for _,f in ipairs{"testcase1.lua","testcase3.lua","testcase5.lua"} do
		fresh()
		dofile(f)
		local n,bad = 0,0
		for _,o in ipairs(cnvobj.drawn.order) do
			local items = o.type == "object" and {o.item} or o.item.segments
			for _,it in ipairs(items) do
				n = n + 1
				local ok,attr,tab = pcall(cnvobj.getVisualAttr,cnvobj,it)
				if not ok or type(attr) ~= "table" or type(tab) ~= "table" or type(tab.visualAttr) ~= "function" then
					bad = bad + 1
					L("getVisualAttr BAD",f,it.id or "seg",ok and "" or tostring(attr):match("[^\n]*"))
				end
			end
		end
		L("getVisualAttr",f,n,"items",bad,"bad")
	end
end)

-- 8. Fix: drawObj rejects a bad attribute table; failed calls do not leave undo recording started
scenario("fix_drawObj_attr",function()
	fresh()
	local n0 = #cnvobj.drawn.obj
	local t,msg = cnvobj:drawObj("RECT",{{x=10,y=10},{x=100,y=100}},nil,{color = "red"})
	L("bad attr",tostring(t),msg,"objects added",#cnvobj.drawn.obj-n0,"undos",#UNDO)
	t,msg = cnvobj:drawObj("RECT",{{x=10,y=10}})
	L("bad coords",tostring(t),msg,"undos",#UNDO)
	t = cnvobj:drawObj("RECT",{{x=10,y=10},{x=100,y=100}},nil,{color = {255,0,0},style=cnvobj.GRAPHICS.DASHED,width=2,join=cnvobj.GRAPHICS.MITER,cap=cnvobj.GRAPHICS.CAPFLAT})
	L("good attr",t and t.id,"vattr",t and ser(t.vattr),"undos",#UNDO)
	cnvobj:drawObj("ELLIPSE",{{x=200,y=10},{x=300,y=100}})
	L("undos after 2 draws",#UNDO)
	cnvobj:undo(table.remove(UNDO))
	L("objects after 1 undo",#cnvobj.drawn.obj)
end)

-- 9. Fix: each canvas keeps its own undo recording state
scenario("fix_undo_per_canvas",function()
	fresh()
	local c2 = newLGL{grid_x = 5, grid_y = 5, width = 400, height = 300}
	local U2 = {}
	c2:addHook("UNDOADDED",function(d) U2[#U2+1] = d end,"undo2")
	-- Start an interactive draw on canvas 1 and leave it in progress
	setMouse(100,100)
	cnvobj:drawObj("RECT")
	L("canvas1 op in progress",cnvobj.op[#cnvobj.op].mode)
	-- Canvas 2 must still record its own undo
	c2:drawObj("RECT",{{x=10,y=10},{x=50,y=50}})
	L("canvas2 undos",#U2,"canvas1 undos",#UNDO)
	c2:undo(table.remove(U2))
	L("canvas2 objects after undo",#c2.drawn.obj)
	-- Finish canvas 1's draw: it records one undo on canvas 1 only
	moveTo(200,200)
	click(200,200)
	L("canvas1 undos",#UNDO,"canvas1 objects",#cnvobj.drawn.obj,"canvas2 undos",#U2)
	if BACKENDNAME == "wx" then
		c2.cnv:Destroy()	-- it is a child of the test window and would cover the first canvas
	end
end)

-- 10. Fix: text rectangle selection checks all 4 corners of the text bounds
scenario("fix_text_rect_overlap",function()
	fresh()
	local OBJ = require("lua-gl.objects")
	local t = cnvobj:drawObj("TEXT",{{x=100,y=100}},{text="Hello World"})
	local shape = cnvobj.attributes.visualAttr[t] or require("lua-gl.render").shapes.TEXT
	local b = GUIFW.textBounds(cnvobj,shape.visualAttr,t.x[1],t.y[1],t.data.text)
	L("bounds",table.concat(b,","))
	local function box(i,j)	-- box just around corners i and j
		local xs,ys = {b[2*i-1],b[2*j-1]},{b[2*i],b[2*j]}
		return math.min(xs[1],xs[2])-1,math.min(ys[1],ys[2])-1,math.max(xs[1],xs[2])+1,math.max(ys[1],ys[2])+1
	end
	local f = OBJ.TEXT.checkRectOverlap
	local x1,y1,x2,y2 = box(1,2)
	L("full, box around corners 1,2",f(cnvobj,t,x1,y1,x2,y2,true))
	x1,y1,x2,y2 = box(1,3)
	L("full, box around all corners",f(cnvobj,t,x1,y1,x2,y2,true))
	x1,y1,x2,y2 = box(3,4)
	L("partial, box around corners 3,4",f(cnvobj,t,x1,y1,x2,y2,false))
	L("partial, box away from text",f(cnvobj,t,500,500,600,600,false))
end)

-- 11. Logging: the logger given to lua-gl gets the errors in handlers with the traceback, re-entrant events and
-- inconsistent data found by regenConn
scenario("logging",function()
	fresh()
	local logging = require("logging")
	local msgs = {}
	cnvobj.logger = logging.new(function(self,level,message)
		msgs[#msgs+1] = {level = level,message = message}
		return true
	end,{})
	local function count(level,pattern)
		local n = 0
		for _,m in ipairs(msgs) do
			if m.level == level and m.message:find(pattern) then n = n + 1 end
		end
		return n
	end
	local EV = require("lua-gl.events")
	-- An error in a handler: logged with the traceback, raised again, and the event depth goes back to 0
	local hid = EV.pushHandlers(cnvobj,function() error("handler failure") end,nil,"failing")
	local ok = pcall(click,100,100)
	EV.popHandlers(cnvobj,hid)
	L("error raised",not ok,"logged",count("ERROR","handler failure"),"with traceback",count("ERROR","stack traceback"),"depth",cnvobj.handlers.depth)
	-- A re-entrant event: a motion that arrives while a button event is processed
	hid = EV.pushHandlers(cnvobj,function(b,p) if p == 1 then moveTo(105,105) end end,function() end,"reentrant")
	click(100,100)
	EV.popHandlers(cnvobj,hid)
	L("re-entrant warnings",count("WARN","Re%-entrant event"),"depth",cnvobj.handlers.depth)
	L("operations logged",count("INFO","Start reentrant#"),count("INFO","End reentrant#"))
	-- regenConn finds a segment it generated missing from its connector
	dofile("testcase1.lua")
	local o2 = cnvobj.drawn.obj[2]
	setMouse(o2.x[1],o2.y[1])
	cnvobj:dragObj({o2})
	moveTo(o2.x[1]+5,o2.y[1]-10)
	-- remove the newest segment of every connector behind the drag's back
	for _,c in ipairs(cnvobj.drawn.conn) do c.segments[#c.segments] = nil end
	ok = pcall(moveTo,o2.x[1]+10,o2.y[1]-20)
	L("regenConn error raised",not ok,"logged",count("ERROR","regenConn: segment .* is no longer in connector"))
	cnvobj.logger = nil
end)

-- 12. Robustness: an error in an operation's handler ends the operation; save/erase end operations that do not end
scenario("robustness",function()
	fresh()
	dofile("testcase1.lua")
	local o2 = cnvobj.drawn.obj[2]
	setMouse(o2.x[1],o2.y[1])
	cnvobj:dragObj({o2})
	moveTo(o2.x[1]+5,o2.y[1]-10)
	-- Break the drag: remove the newest segment of every connector so regenConn fails on the next motion
	for _,c in ipairs(cnvobj.drawn.conn) do c.segments[#c.segments] = nil end
	local ok = pcall(moveTo,o2.x[1]+10,o2.y[1]-20)
	L("handler error raised",not ok,"operations left",#cnvobj.op-1,"handlers left",#cnvobj.handlers,"undo recording",tostring(cnvobj.undoState and cnvobj.undoState.started))
	ok = pcall(moveTo,o2.x[1]+15,o2.y[1]-25)
	L("next motion fails",not ok)
	local nUndo = #UNDO
	cnvobj:drawObj("RECT",{{x=600,y=400},{x=700,y=500}})
	L("undo recorded after the error",#UNDO-nUndo)
	-- An operation whose finish fails and does not end it
	cnvobj.op[#cnvobj.op + 1] = {mode = "BROKEN",finish = function() error("broken finish") end}
	cnvobj.op[#cnvobj.op + 1] = {mode = "STUCK",finish = function() end}
	local s = cnvobj:save()
	L("save with broken operations",type(s),"operations left",#cnvobj.op-1)
	cnvobj.op[#cnvobj.op + 1] = {mode = "STUCK",finish = function() end}
	L("erase with a stuck operation",cnvobj:erase(),"operations left",#cnvobj.op-1)
	-- load without coordinates places the drawing in the center of the visible area
	fresh()
	cnvobj.viewPort = {xmin=1000,ymin=2000,xmax=1899}
	dofile("testcase1.lua")
	local saved = cnvobj:save()
	fresh()
	cnvobj.viewPort = {xmin=1000,ymin=2000,xmax=1899}
	cnvobj:load(saved)
	local xmin,ymin,xmax,ymax = cnvobj:drawingExtent()
	local vx,vxmax,vy,vymax = cnvobj:viewportPara(cnvobj.viewPort)
	L("loaded inside the view",xmin >= vx and xmax <= vxmax and ymin >= vy and ymax <= vymax)
	cnvobj.viewPort = {xmin=0,ymin=0,xmax=899}
end)

-- 13. The real window (only backends that can check it)
if B.window then
	scenario("window",function()
		fresh()
		dofile("testcase1.lua")
		B.window(L,events)
	end)
end

local fh = io.open(OUT.."/log.txt","w")
fh:write(table.concat(log,"\n"),"\n")
fh:close()
B.close()
print("DONE",#log,"lines")
