-- From src: lua ../test/testDrawingColor.lua
package.path = "../Demo/?.lua;"..package.path
require("submodsearcher")
package.loaded["lua-gl.guifw"] = require("lua-gl.guifw_headless")
local LGL = require("lua-gl")
local colors = require("drawingColor")
local canvas = assert(LGL.new{width=600,height=400,grid_x=5,grid_y=5})
local green = {12,158,92}
local purple = {117,35,189}
local orange = {247,125,34}

local function checkColor(item,expected)
	local attr = canvas:getVisualAttr(item)
	assert(table.concat(attr.color,",") == table.concat(expected,","))
end

local box = assert(canvas:drawObj("FILLEDRECT",{{x=10,y=20},{x=50,y=60}}))
local defaultFill = canvas:getVisualAttr(box)
local textAttr = colors.forShape(canvas,"TEXT",green)
textAttr.orient = 45
local text = assert(canvas:drawObj("TEXT",{{x=100,y=80}},{text="Label"},textAttr))
local wire = colors.forShape(canvas,"CONN",green)
wire.width = 3
assert(canvas:drawConnector({{start_x=10,start_y=200,end_x=400,end_y=200}},nil,nil,nil,nil,wire))
local conn = canvas.drawn.conn[1]
local segment = conn.segments[1]
local items = {box,text,{conn=conn,seg=1}}
local edits = 0
canvas:addHook("UNDOADDED",function() edits = edits + 1 end)
assert(not colors.apply(canvas,items,{0,256,0}))
assert(edits == 0 and not box.vattr)
assert(colors.apply(canvas,items,purple))
assert(colors.apply(canvas,items,purple))
assert(edits == 1,"A multi-selection should produce one undo step and repeated colors none")
assert(text.vattr.orient == 45 and segment.vattr.width == 3)
assert(box.vattr.bopa == defaultFill.bopa)
checkColor(box,purple)
checkColor(segment,purple)
checkColor(conn,green)

canvas:undo(canvas.drawndiff)
checkColor(box,defaultFill.color)
checkColor(text,green)
assert(not canvas.attributes.visualAttr[box] and not canvas.attributes.visualAttr[segment])
canvas:undo(canvas.drawndiff)
local saved = canvas:save()
canvas:erase()
assert(canvas:load(saved,0,0,0,0))
checkColor(canvas.drawn.obj[1],purple)
checkColor(canvas.drawn.obj[2],purple)
checkColor(canvas.drawn.conn[1].segments[1],purple)

-- Attaching a differently colored branch splits the selected segment in two.
local branch = colors.forShape(canvas,"CONN",orange)
assert(canvas:drawConnector({{start_x=200,start_y=200,end_x=200,end_y=300}},nil,nil,nil,nil,branch))
local segments = canvas.drawn.conn[1].segments
assert(#segments == 3)
for _,part in ipairs(segments) do
	checkColor(part,part.start_y == part.end_y and purple or orange)
end
assert(canvas:drawConnector({{start_x=200,start_y=300,end_x=200,end_y=350}},nil,nil,nil,nil,wire))
assert(#segments == 4,"A color boundary must survive a straight wire extension")
assert(canvas.checkData(canvas.drawn))
print("Drawing color tests passed")
