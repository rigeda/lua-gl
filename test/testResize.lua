-- Resizing shapes by their handles: the handles of each shape, resizing without the mouse (snapped, refused when the
-- shape would have no size, one undo step), an arc keeping its start and end in its box, a blocking rectangle moving in
-- the routing matrix, the interactive resizing with the mouse, the handle hit test and the drawn markers.
-- Run from src: lua ../test/testResize.lua
require("submodsearcher")
local fails = 0
local function check(cond,msg) if not cond then fails = fails + 1 print("FAIL",msg) else print("ok",msg) end end

local GUIFW = require("lua-gl.guifw_headless")
package.loaded["lua-gl.guifw"] = GUIFW
local LGL = require("lua-gl")
local RENDER = require("lua-gl.render")
local c = assert(LGL.new({grid_x = 10,grid_y = 10,width = 800,height = 600,gridVisibility = false,snapGrid = true}))
c.viewPort = {xmin = 0,ymin = 0,xmax = 799}
local UNDO = {}
c:addHook("UNDOADDED",function(diff) UNDO[#UNDO + 1] = diff end)

local r = assert(c:drawObj("RECT",{{x = 100,y = 100},{x = 300,y = 200}}))
local hs = c:getHandles(r)
check(#hs == 8,"a rectangle has 8 handles")
check(hs[1].x == 100 and hs[1].y == 100 and hs[3].x == 300 and hs[3].y == 200,"its corners")
check(hs[5].x == 200 and hs[5].y == 100 and hs[6].x == 300 and hs[6].y == 150,"the middles of its sides")
local t = assert(c:drawObj("TEXT",{{x = 500,y = 500}},{text = "hi"}))
check(#c:getHandles(t) == 0,"a text has none")
local l = assert(c:drawObj("LINE",{{x = 400,y = 100},{x = 500,y = 150}}))
check(#c:getHandles(l) == 2,"a line has its 2 ends")

-- without the mouse
local n = #UNDO
check(c:resizeObj(r,3,402,298),"the corner dragged")
check(r.x[1] == 100 and r.y[1] == 100 and r.x[2] == 400 and r.y[2] == 300,"to the grid: 100,100 400,300")
check(#UNDO == n + 1,"one undo step")
check(c:resizeObj(r,6,500,0) and r.x[2] == 500 and r.y[1] == 100 and r.y[2] == 300,"a side handle changes only x")
check(not c:resizeObj(r,7,0,100),"a rectangle of no height is refused")
check(r.y[2] == 300,"and it stays")
check(not c:resizeObj(r,9,0,0),"no handle 9")
check(not c:resizeObj({x = {1},y = {1},shape = "RECT"},1,0,0),"not an object of the drawing")
c:undo(table.remove(UNDO))
check(r.x[2] == 400 and r.y[2] == 300,"undo")
c:resizeObj(l,2,600,200)
check(l.x[2] == 600 and l.y[2] == 200 and l.x[1] == 400,"a line's end")

-- an arc keeps its start and end in the box
local a = assert(c:drawObj("ARC",{{x = 100,y = 300},{x = 200,y = 400},{x = 200,y = 350},{x = 150,y = 400}}))
c:resizeObj(a,3,300,500)
check(a.x[2] == 300 and a.y[2] == 500,"the arc's box")
check(a.x[3] == 300 and a.y[3] == 400 and a.x[4] == 200 and a.y[4] == 500,"its start and end follow")

-- a blocking rectangle in the routing matrix
local b = assert(c:drawObj("BLOCKINGRECT",{{x = 600,y = 400},{x = 700,y = 500}}))
c:resizeObj(b,3,750,550)
local br = c.rM.blockingRectangles and c.rM.blockingRectangles[b]
check(b.x[2] == 750 and (br == nil or br[3] == 750 or br.x2 == 750),"a blocking rectangle")

-- the handle hit test: only the objects shown (cnvobj.handles), within the marker size on the screen
check(c:getHandleFromXY(100,100) == nil,"no handles shown: none hit")
c.handles = {r}
local o,i = c:getHandleFromXY(103,98)
check(o == r and i == 1,"the corner handle hit near it")
check(c:getHandleFromXY(120,100) == nil,"not farther")
c.viewPort = {xmin = 0,ymin = 0,xmax = 1599}	-- zoomed out by 2: the marker covers twice the distance
check(c:getHandleFromXY(110,100) == r,"zoomed out it reaches farther")
c.viewPort = {xmin = 0,ymin = 0,xmax = 799}

-- the markers are drawn (filled boxes), on screen only
local function boxes(showGrid)
	local ctx = GUIFW.newContext(800,600)
	RENDER.render(c,ctx,nil,showGrid)
	local nb = 0
	for _,op in ipairs(ctx.ops) do if op.op == "box" then nb = nb + 1 end end
	return nb
end
local with = boxes()
c.handles = nil
local without = boxes()
check(with - without == 8,"8 markers drawn: "..(with - without))
c.handles = {r}
check(boxes(false) == without,"not on a print")

-- with the mouse: the handle follows it until a click; one undo step
local function scr(x,y) return c:dCoor2sCoor(x,y) end
-- (c.op[1] is lua-gl's idle "DISP" mode)
local function resizing() return #c.op > 1 end
n = #UNDO
local opi = c:resizeObj(r,1)
check(type(opi) == "number" and c.op[opi].mode == "RESIZEOBJ","interactive: an operation")
GUIFW.motion(c,scr(52,48))
check(r.x[1] == 50 and r.y[1] == 50,"the corner follows the mouse")
GUIFW.motion(c,scr(400,48))
check(r.x[1] == 50,"no width: it keeps the last size")
GUIFW.motion(c,scr(0,0))
GUIFW.button(c,c.MOUSE.BUTTON1,1,scr(0,0))
GUIFW.button(c,c.MOUSE.BUTTON1,0,scr(0,0))
check(not resizing(),"a click ends it")
check(r.x[1] == 0 and r.y[1] == 0 and r.x[2] == 400 and r.y[2] == 300,"resized to 0,0 400,300")
check(#UNDO == n + 1,"one undo step")
c:undo(table.remove(UNDO))
check(r.x[1] == 100 and r.y[1] == 100,"undo")
-- finish ends it too (as the application ends an operation)
opi = c:resizeObj(r,3)
GUIFW.motion(c,scr(500,400))
c.op[opi].finish()
check(not resizing() and r.x[2] == 500 and r.y[2] == 400,"finish ends it where it is")
-- an image too
local img = assert(c:drawObj("IMAGE",{{x = 100,y = 450},{x = 200,y = 550}}))
check(c:resizeObj(img,2,300,400) and img.x[2] == 300 and img.y[1] == 400,"an image")

print(fails == 0 and "all passed" or (fails.." failed"))
os.exit(fails == 0 and 0 or 1)
