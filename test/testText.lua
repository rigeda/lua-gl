-- Texts and the mouse: a text is found where it is drawn; an empty text (it shows nothing) is found nowhere, also when
-- the backend measures it as a box of no size (wx gives 0 x 0 for ""), which made the area test of pointInRect find
-- every point in it.
-- Run from src: lua ../test/testText.lua
require("submodsearcher")
local fails = 0
local function check(cond,msg) if not cond then fails = fails + 1 print("FAIL",msg) else print("ok",msg) end end

local GUIFW = require("lua-gl.guifw_headless")
package.loaded["lua-gl.guifw"] = GUIFW
local LGL = require("lua-gl")
local c = assert(LGL.new({grid_x = 10,grid_y = 10,width = 800,height = 600,gridVisibility = false,snapGrid = true}))
c.viewPort = {xmin = 0,ymin = 0,xmax = 799}

local function found(x,y,obj)
	for _,o in ipairs(c:getObjFromXY(x,y) or {}) do
		if o == obj then return true end
	end
	return false
end

local t = assert(c:drawObj("TEXT",{{x = 200,y = 200}},{text = "hello"}))
local e = assert(c:drawObj("TEXT",{{x = 400,y = 200}},{text = ""}))
-- the middle of the box the backend measures for it
local RENDER = require("lua-gl.render")
local b = GUIFW.textBounds(c,(c.attributes.visualAttr[t] or RENDER.shapes.TEXT).visualAttr,200,200,"hello")
local mx,my = (b[1] + b[5])/2,(b[2] + b[6])/2
check(found(mx,my,t),"a text: found where it is drawn")
check(not found(600,500,t),"not far from it")
check(not found(400,200,e) and not found(600,500,e),"an empty text: found nowhere")
-- the backend measures a text as a box of no size (as wx does for an empty text)
local real = GUIFW.textBounds
GUIFW.textBounds = function(cnvobj,attr,x,y,str)
	if str == "x" then return {x,y,x,y,x,y,x,y} end
	return real(cnvobj,attr,x,y,str)
end
local z = assert(c:drawObj("TEXT",{{x = 500,y = 300}},{text = "x"}))
check(not found(100,100,z) and not found(700,500,z),"a text measured as a point: not found everywhere")
local inRect = {}
for _,o in ipairs(c:getObjinRect(0,0,799,599,false) or {}) do inRect[o] = true end
check(not inRect[e] and not inRect[z],"an empty text, or one of no size: in no selection rectangle")
check(inRect[t],"a text: in the rectangle around it")
GUIFW.textBounds = real

print(fails == 0 and "ALL PASSED" or (fails.." FAILED"))
os.exit(fails == 0 and 0 or 1)
