-- The IMAGE shape: a rectangle with a picture (obj.image, base64), selected by a click inside it, moved, turned,
-- saved and loaded with its picture; the headless backend records it and puts it in the SVG. With wxLua it also
-- draws the picture (and an application's imageSource) on a bitmap.
-- Run from src: lua ../test/testImage.lua
require("submodsearcher")
local fails = 0
local function check(cond,msg) if not cond then fails = fails + 1 print("FAIL",msg) else print("ok",msg) end end

-- base64
local UTIL = require("lua-gl.utility")
local bytes = {}
for i = 0,255 do bytes[#bytes + 1] = string.char(i) end
bytes = table.concat(bytes)
for _,s in ipairs{"","a","ab","abc","abcd",bytes,bytes.."x"} do
	check(UTIL.base64Decode(UTIL.base64Encode(s)) == s,"base64 round trip of "..#s.." bytes")
end
check(UTIL.base64Encode("Man") == "TWFu" and UTIL.base64Encode("Ma") == "TWE=" and UTIL.base64Encode("M") == "TQ==",
	"base64 of the standard examples")
check(UTIL.base64Decode("TW\nFu") == "Man","line ends in base64 text are skipped")

-- headless
local GUIFW = require("lua-gl.guifw_headless")
package.loaded["lua-gl.guifw"] = GUIFW
local LGL = require("lua-gl")
local RENDER = require("lua-gl.render")
local c = assert(LGL.new({grid_x = 10,grid_y = 10,width = 800,height = 600,gridVisibility = false,snapGrid = true}))
local DATA = UTIL.base64Encode("not really a picture")
local img = assert(c:drawObj("IMAGE",{{x = 100,y = 100},{x = 300,y = 220}},{kind = "test"}))
img.image = DATA
check(img.shape == "IMAGE","an IMAGE object")
check(not c:drawObj("IMAGE",{{x = 0,y = 0},{x = 0,y = 50}}),"one without a width is refused (as a rectangle)")
local hit = c:getObjFromXY(200,160)
check(hit and hit[1] == img,"a click inside selects it")
check(#(c:getObjFromXY(500,500) or {}) == 0,"a click outside does not")
local function ops()
	c.viewPort = {xmin = 0,ymin = 0,xmax = 799}
	local ctx = GUIFW.newContext(800,600)
	RENDER.render(c,ctx)
	return ctx
end
local ctx = ops()
local imageOp
for _,o in ipairs(ctx.ops) do if o.op == "image" then imageOp = o end end
check(imageOp and imageOp.data == DATA,"drawn as an image with its data")
check(GUIFW.toSVG(ctx):find('<image x="',1,true) and GUIFW.toSVG(ctx):find(DATA,1,true),"the SVG has it")
img.image = nil
local rectOp
for _,o in ipairs(ops().ops) do if o.op == "rect" then rectOp = o end end
check(rectOp ~= nil,"without a picture its rectangle is drawn")
img.image = DATA
-- moved and turned: still two corners
c:moveObj({img},50,10)
check(img.x[1] == 150 and img.y[1] == 110 and img.x[2] == 350 and img.y[2] == 230,"moved")
c:rotateFlipItems({img},250,170,90)
check(#img.x == 2 and math.abs(img.x[2]-img.x[1]) == 120 and math.abs(img.y[2]-img.y[1]) == 200,"turned: 120 by 200")
-- saved and loaded with its picture and data
local str = c:save()
local c2 = assert(LGL.new({grid_x = 10,grid_y = 10,width = 800,height = 600,gridVisibility = false}))
assert(c2:load(str))
local img2 = c2.drawn.obj[1]
check(img2 and img2.shape == "IMAGE" and img2.image == DATA and img2.data and img2.data.kind == "test",
	"saved and loaded with its picture and its data")

-- wx: the picture drawn on a bitmap, scaled; an application's imageSource first
local okWx = pcall(require,"wx")
if not okWx then
	print("(wxLua not found: the wx drawing is not tested)")
else
	-- a 2 x 2 red picture as PNG, through a file (this wxLua does not copy memory streams out)
	local tmp = os.tmpname()
	local red = wx.wxImage(2,2)
	for x = 0,1 do for y = 0,1 do red:SetRGB(x,y,255,0,0) end end
	red:SaveFile(tmp,wx.wxBITMAP_TYPE_PNG)
	local png = io.open(tmp,"rb"):read("a")
	os.remove(tmp)
	local WX = require("lua-gl.guifw_wx")
	-- drawn as the canvas paints: on a wxGCDC over a memory DC (plain: on the memory DC, as a print)
	local function draw(obj,cnvobj,x1,y1,x2,y2,plain)
		local bmp = wx.wxBitmap(100,100,24)
		local mdc = wx.wxMemoryDC() mdc:SelectObject(bmp)
		mdc:SetBackground(wx.wxWHITE_BRUSH) mdc:Clear()
		local dc = plain and mdc or wx.wxGCDC(mdc)
		local wctx = WX.contextFromDC(dc,100,100,mdc)
		local drawn = WX.image(wctx,x1 or 10,y1 or 10,x2 or 59,y2 or 59,{obj = obj,cnvobj = cnvobj})
		if not plain then dc:delete() end
		mdc:SelectObject(wx.wxNullBitmap)
		local im = bmp:ConvertToImage()
		return drawn,{im:GetRed(30,60),im:GetGreen(30,60),im:GetBlue(30,60)},{im:GetRed(80,20),im:GetGreen(80,20)}
	end
	local obj = {image = UTIL.base64Encode(png)}
	local drawn,inside,outside = draw(obj,{options = {}})
	check(drawn and inside[1] == 255 and inside[2] == 0 and inside[3] == 0,"wx: the picture fills the rectangle")
	check(outside[1] == 255 and outside[2] == 255,"wx: and only the rectangle")
	local asked
	local cnv = {options = {imageSource = function(_,o,w,h)
		asked = {o,w,h}
		local b = wx.wxBitmap(w,h,24)
		local d = wx.wxMemoryDC() d:SelectObject(b)
		d:SetBackground(wx.wxBrush(wx.wxColour(0,0,255),wx.wxBRUSHSTYLE_SOLID)) d:Clear()
		d:SelectObject(wx.wxNullBitmap)
		return b
	end}}
	drawn,inside = draw(obj,cnv)
	check(asked and asked[1] == obj and asked[2] == 50 and asked[3] == 50,"wx: imageSource is asked at the size drawn")
	check(drawn and inside[3] == 255 and inside[1] == 0,"wx: and its picture is drawn")
	check(not (draw({image = UTIL.base64Encode("garbage")},{options = {}})),"wx: data that is no picture draws nothing")
	-- zoomed far in (a picture 40000 pixels across on a 100 x 100 context): only the visible part is made
	asked = nil
	local t0 = os.clock()
	drawn,inside = draw(obj,cnv,-20000,-20000,20000,20000)
	check(drawn and inside[3] == 255,"wx: zoomed far in, its picture is drawn")
	check(asked and asked[2] <= 1000 and asked[3] <= 1000,"wx: imageSource is asked for at most the limit: "..
		tostring(asked and asked[2]))
	drawn,inside = draw(obj,{options = {}},-20000,-20000,20000,20000)
	check(drawn and inside[1] == 255 and inside[2] == 0,"wx: a kept picture zoomed far in: its visible part")
	drawn,inside = draw(obj,{options = {}},-20000,-20000,20000,20000,true)
	check(drawn and inside[1] == 255 and inside[2] == 0,"wx: and on a plain DC")
	drawn,inside = draw(obj,{options = {}},-100,-100,300,300)
	check(drawn and inside[1] == 255 and inside[2] == 0,"wx: a kept picture partly on the context")
	-- a bigger picture a little enlarged and partly on the context: its visible part scaled (and kept)
	local big = wx.wxImage(100,100)
	for bx = 0,99 do for by = 0,99 do big:SetRGB(bx,by,255,0,0) end end
	local tmp2 = os.tmpname()
	big:SaveFile(tmp2,wx.wxBITMAP_TYPE_PNG)
	local bigObj = {image = UTIL.base64Encode(io.open(tmp2,"rb"):read("a"))}
	os.remove(tmp2)
	for _ = 1,2 do
		drawn,inside,outside = draw(bigObj,{options = {}},-100,-100,199,199)
		check(drawn and inside[1] == 255 and inside[2] == 0 and outside[1] == 255 and outside[2] == 0,
			"wx: a picture 3 times enlarged, partly on the context")
	end
	check(os.clock()-t0 < 2,"wx: quickly ("..string.format("%.2f",os.clock()-t0).." s)")
	check(draw(obj,cnv,200,200,300,300) and true,"wx: a picture off the context: nothing to draw")
	-- imageDraw: the application draws it, clipped to the part on the context
	local args
	local cnvD = {options = {imageSource = cnv.options.imageSource,imageDraw = function(_,o,dc,x,y,w,h,clip)
		args = {o = o,x = x,y = y,w = w,h = h,clip = clip}
		dc:SetPen(wx.wxTRANSPARENT_PEN)
		dc:SetBrush(wx.wxBrush(wx.wxColour(0,200,0),wx.wxBRUSHSTYLE_SOLID))
		dc:DrawRectangle(clip[1],clip[2],clip[3],clip[4])
		return true
	end}}
	asked = nil
	drawn,inside,outside = draw(obj,cnvD)
	check(drawn and inside[2] == 200 and inside[1] == 0,"wx: imageDraw draws it")
	check(outside[1] == 255,"wx: inside its clip only")
	check(args.o == obj and args.x == 10 and args.w == 50 and args.h == 50 and args.clip[3] == 50,"wx: at its place and size")
	check(asked == nil,"wx: imageSource is not asked then")
	draw(obj,cnvD,-20000,-20000,20000,20000)
	check(args.w == 40001 and args.clip[1] == 0 and args.clip[2] == 0 and args.clip[3] == 100 and args.clip[4] == 100,
		"wx: zoomed far in: its whole size, clipped to the context")
	cnvD.options.imageDraw = function() return false end
	drawn,inside = draw(obj,cnvD)
	check(drawn and inside[3] == 255,"wx: imageDraw giving false: imageSource")
end

print(fails == 0 and "all passed" or (fails.." failed"))
os.exit(fails == 0 and 0 or 1)
