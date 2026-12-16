-- Display styles of connectors and segments (setStyle), and junctions sized by the widest wire meeting at them.
-- Run from src: lua ../test/testStyles.lua
require("submodsearcher")
local GUIFW = require("lua-gl.guifw_headless")
package.loaded["lua-gl.guifw"] = GUIFW
local LGL = require("lua-gl")
local RENDER = require("lua-gl.render")
local fails = 0
local function check(cond,msg) if not cond then fails = fails + 1 print("FAIL",msg) else print("ok",msg) end end

local c = assert(LGL.new({grid_x = 10,grid_y = 10,width = 800,height = 600,gridVisibility = false,snapGrid = true}))
c.viewOptions.junction = {dx = 3,dy = 3,shape = "ELLIPSE"}
-- a horizontal wire and a vertical one ending on its middle: one connector with a junction at 100,0
assert(c:drawConnector({{start_x = 0,start_y = 0,end_x = 200,end_y = 0}}))
assert(c:drawConnector({{start_x = 100,start_y = 0,end_x = 100,end_y = 100}}))
check(#c.drawn.conn == 1,"one connector")
local conn = c.drawn.conn[1]
check(#conn.segments == 3 and #conn.junction == 1,"three segments and a junction")
local tap
for _,s in ipairs(conn.segments) do
	if s.start_x == s.end_x then tap = s end
end

-- Render 1:1 (the view from 0,0) and return the line pens by segment (the x of their middle) and the junction ops
local function draw()
	c.viewPort = {xmin = 0,ymin = -300,xmax = 799}
	local ctx = GUIFW.newContext(800,600)
	RENDER.render(c,ctx)
	local lines,juncs = {},{}
	for _,op in ipairs(ctx.ops) do
		if op.op == "line" then
			lines[#lines + 1] = op
		elseif op.op ~= "text" then
			juncs[#juncs + 1] = op
		end
	end
	return lines,juncs
end
local function penOfVertical(lines)
	for _,l in ipairs(lines) do
		if l[1] == l[3] then return l.pen end
	end
end
local function penOfHorizontal(lines)
	for _,l in ipairs(lines) do
		if l[2] == l[4] then return l.pen end
	end
end
local function juncSize(j)
	-- the ellipse's bounding box width (sector: xc,yc,w,h; box: x1,y1,x2,y2)
	if j.op == "sector" then return j[3] end
	return math.abs(j[3] - j[1])
end

local lines,juncs = draw()
local defColor = penOfHorizontal(lines).color
check(penOfHorizontal(lines).width == 1,"default width")
check(#juncs == 1,"one junction drawn")
local size0 = juncSize(juncs[1])

-- the connector styled: all its segments
local BLUE,RED = {0,0,255},{255,0,0}
c:setStyle(conn,{color = BLUE,width = 3})
lines,juncs = draw()
check(penOfHorizontal(lines).color == BLUE and penOfVertical(lines).color == BLUE,"the connector style on every segment")
check(penOfHorizontal(lines).width == 3,"the style's width")
check(juncSize(juncs[1]) == size0 + 4,"the junction grows by the width beyond the default")
check(juncs[1].fill.color == BLUE,"the junction in the widest wire's color")
-- a segment's style comes before the connector's
c:setStyle(tap,{color = RED})
lines,juncs = draw()
check(penOfVertical(lines).color == RED and penOfVertical(lines).width == 1,"the segment style, the rest default")
check(penOfHorizontal(lines).color == BLUE,"the others keep the connector style")
check(juncs[1].fill.color == BLUE,"the junction follows the wider wire")
-- the item's own attributes come first
local own = {}
for k,v in pairs(c.getDefVisualAttr(4)) do own[k] = v end
own.color = {0,200,0}
assert(c:setSegVisualAttr(tap,own,-1))
lines = draw()
check(penOfVertical(lines).color[2] == 200,"own attributes before the style")
-- display only: not saved, not in the undo
local saved = c:save()
c:clearStyles()
check(c:save() == saved,"styles are not saved")
lines,juncs = draw()
check(penOfHorizontal(lines).color == defColor,"cleared")
check(juncSize(juncs[1]) == size0,"the junction back to its size")
-- erase drops the styles
c:setStyle(conn,{width = 5})
c:erase()
check(c.styles == nil,"erase drops the styles")

print(fails == 0 and "ALL OK" or (fails.." FAILED"))
os.exit(fails == 0 and 0 or 1)
