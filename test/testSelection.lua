-- Run from src with lua ../test/testSelection.lua
require("submodsearcher")
package.loaded["lua-gl.guifw"] = require("lua-gl.guifw_headless")
local LGL = require("lua-gl")

for _,grid in ipairs({1,5,10}) do
	local function canvas(shape,x1,y1,x2,y2)
		local c = assert(LGL.new{width = 1200,height = 600,grid_x = grid,grid_y = grid,snapGrid = true})
		assert(c:drawObj(shape,{{x = x1,y = y1},{x = x2,y = y2}}))
		return c
	end
	local offset = math.floor(grid/2)
	local line = canvas("LINE",0,0,20,0)
	assert(#line:getObjFromXY(1000,0) == 0,"past the line endpoint")
	assert(#line:getObjFromXY(20,0) == 1,"exact endpoint")
	assert(#line:getObjFromXY(10,offset) == 1,"at the line tolerance")
	local diagonal = canvas("LINE",20,20,0,0)
	assert(#diagonal:getObjFromXY(10,10) == 1,"on a reversed diagonal")
	assert(#diagonal:getObjFromXY(100,100) == 0,"past the diagonal")
	local rect = canvas("RECT",20,20,0,0)
	assert(#rect:getObjFromXY(1000,0) == 0,"past the rectangle edge")
	assert(#rect:getObjFromXY(10,-offset) == 1,"at the rectangle tolerance")
	assert(#rect:getObjFromXY(10,10) == 0,"inside a hollow rectangle")
	assert(#rect:getObjFromXY(10,-offset-1) == 0,"outside the rectangle tolerance")
	local blk = canvas("BLOCKINGRECT",20,20,0,0)
	assert(#blk:getObjFromXY(10,10) == 1,"inside a blocking rectangle: an area")
	assert(#blk:getObjFromXY(30,10) == 0,"outside a blocking rectangle")
end
