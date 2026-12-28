-- Display styles of objects, connectors and segments, and junctions sized by the widest wire meeting at them.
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
check(penOfHorizontal(lines).color == BLUE and penOfVertical(lines).color == BLUE,"connector style on all segments")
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

-- Objects share the same style API, but draw with different kinds of attributes.
local line = assert(c:drawObj("LINE",{{x = 10,y = 10},{x = 200,y = 10}}))
local label = assert(c:drawObj("TEXT",{{x = 300,y = 300}},{text = "Load"}))
local box = assert(c:drawObj("FILLEDRECT",{{x = 10,y = 100},{x = 30,y = 120}}))
assert(c:drawConnector({{start_x = 50,start_y = 150,end_x = 200,end_y = 150}}))
local wire = c.drawn.conn[1]
local function drawObjects()
	local ctx = GUIFW.newContext(800,600)
	RENDER.render(c,ctx)
	return ctx.ops[1].pen,ctx.ops[2].font,ctx.ops[3].fill,ctx.ops[4].pen
end
local defaultPen,defaultFont,defaultFill,defaultWire = drawObjects()
local undo = {}
c:addHook("UNDOADDED",function(diff) undo[#undo + 1] = diff end)
local original = c:save()
local defaultLeft = c:textBounds(label)
local preview = {color = BLUE,typeface = "Helvetica",size = 32}
c:setStyle(line,preview)
c:setStyle(label,preview)
c:setStyle(box,preview)
c:setStyle(wire,{color = RED})
local pen,font,fill,wirePen = drawObjects()
check(pen.color == BLUE and font.color == BLUE and font.typeface == "Helvetica" and fill.color == BLUE,
	"one style on a line, text and fill")
check(font.size == 32 and c:textBounds(label) < defaultLeft,"the style enlarges text without saved attributes")
check(c:getObjFromXY(defaultLeft-5,300)[1] == label,"hit test follows the larger text")
check(select(4,c:drawingExtent()) == select(4,c:textBounds(label)),"the drawing extent includes the larger text")
check(wirePen.color == RED,"the wire has its own style")
c:highlight(label,RED)
local _,highlightedFont = drawObjects()
check(highlightedFont.color == RED and highlightedFont.size == 32,"highlight keeps the temporary text size")
c:clearHighlights()
c:setStyle(wire,nil)
pen,font,fill,wirePen = drawObjects()
check(wirePen.color == defaultWire.color,"clearing the wire restores its default color")
check(pen.color == BLUE and font.color == BLUE and fill.color == BLUE,"the objects keep their styles")
check(c:save() == original and #undo == 0,"applying styles leaves the drawing and undo history alone")
local stroke = {width = 5}
c:setStyle(line,stroke)
pen = drawObjects()
check(pen.width == 5 and pen.color == defaultPen.color,"a style inherits omitted fields from the default")
c:setStyle(line,nil)
pen,font,fill = drawObjects()
check(pen.width == defaultPen.width and font.color == BLUE and fill.color == BLUE,"clear just the line")
stroke.width = 3
c:setStyle(line,stroke)
check(drawObjects().width == 3,"reapply an edited style table")
c:clearStyles()
pen,font,fill = drawObjects()
check(pen.width == defaultPen.width and font.color == defaultFont.color and fill.color == defaultFill.color,
	"clear all restores the defaults")
check(c:textBounds(label) == defaultLeft and #c:getObjFromXY(defaultLeft-5,300) == 0,"text bounds restored")
check(c:save() == original and #undo == 0,"clearing styles leaves the drawing and undo history alone")

-- As on wires, saved attributes take precedence over the entire temporary style.
local lineAttr,textAttr = {},{}
for k,v in pairs(c.getDefVisualAttr(1)) do lineAttr[k] = v end
for k,v in pairs(c.getDefVisualAttr(6)) do textAttr[k] = v end
lineAttr.color,lineAttr.width = {20,80,40},4
textAttr.color,textAttr.typeface,textAttr.size = {80,40,20},"Times",18
assert(c:setObjVisualAttr(line,lineAttr))
assert(c:setObjVisualAttr(label,textAttr))
check(#undo == 2,"two saved attribute edits")
local before = c:save()
local savedLeft = c:textBounds(label)
local savedTop = select(4,c:drawingExtent())
c:setStyle(line,{color = BLUE,width = 8})
c:setStyle(label,preview)
c:highlight(line,RED)
c:highlight(label,RED)
pen,font = drawObjects()
check(pen.color == RED and pen.width == 4,"highlight keeps the saved line width")
check(font.color == RED and font.typeface == "Times" and font.size == 18,"highlight keeps the saved font")
c:clearHighlights()
pen,font = drawObjects()
check(pen.color == lineAttr.color and pen.width == 4,"saved line color and width win over the style")
check(font.color == textAttr.color and font.typeface == "Times" and font.size == 18,
	"saved text color, typeface and size win over the style")
check(c:textBounds(label) == savedLeft and #c:getObjFromXY(savedLeft-5,300) == 0,"hit test uses the saved font")
check(select(4,c:drawingExtent()) == savedTop,"drawing extent uses the saved font")
c:setStyle(line,nil)
pen = drawObjects()
check(pen.color == lineAttr.color and pen.width == 4,"clearing the style leaves the saved line unchanged")
check(c:save() == before and #undo == 2,"temporary styles leave both saved edits and undo history intact")
c:undo(undo[2])
pen,font = drawObjects()
check(label.vattr == nil and pen.width == 4,"undo still reverts only the last saved edit")
check(font.color == BLUE and font.typeface == "Helvetica" and font.size == 32,
	"undoing the saved font reveals the temporary style")
c:setStyle(label,nil)
pen,font = drawObjects()
check(font.typeface == defaultFont.typeface and font.size == defaultFont.size and pen.width == 4,
	"clearing the text style reveals the default font and leaves the saved line alone")

print(fails == 0 and "ALL OK" or (fails.." FAILED"))
os.exit(fails == 0 and 0 or 1)
