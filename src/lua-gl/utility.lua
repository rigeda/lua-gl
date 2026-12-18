-- Utility functions

local type = type
local table = table
local pairs = pairs
local tostring = tostring
local tonumber = tonumber
local floor = math.floor
local string = string
local require = require

local tu = require("tableUtils")
local bit = require("bit")	-- Use https://github.com/aryajur/bit to maintain same API for Lua 5.1 onwards

local C = require("lua-gl.constants")
local LOG = require("lua-gl.logger")

-- Function to check whether v is one of the values in the array list
local function oneOf(v,list)
	for i = 1,#list do
		if list[i] == v then
			return true
		end
	end
end

local M = {}
package.loaded[...] = M
if setfenv and type(setfenv) == "function" then
	setfenv(1,M)	-- Lua 5.1
else
	_ENV = M		-- Lua 5.2+
end

-- The redo/undo functionality
-- The functionality is based on the tableUtils diff and patch functions
-- Before every action undopre is called to create a copy of cnvobj.drawn table
-- After action completion the diff of cnvobj.drawn with its copy is taken and stored in cnvobj.diff
-- A callback can be associated by the host application to be called whenever a new diff is generated and it can create a stack of them
-- When doundo id called it creates its own diff to undo the action it did. The host application can use that diff to redo the action by calling doundo with it.
local conn,objects,hooks
do
	-- The undo recording state is kept per canvas in cnvobj.undoState = {drawnBAC=<backup of drawn>, map=<copy map>, started=<boolean>}
	local function undoState(cnvobj)
		local st = cnvobj.undoState
		if not st then
			st = {}
			cnvobj.undoState = st
		end
		return st
	end
	-- Function to call before an action to the drawn table
	function undopre(cnvobj)
		local st = undoState(cnvobj)
		if not st.started then
			-- Take a backup of the drawn table
			st.drawnBAC,st.map = tu.copyTable(cnvobj.drawn,{},true)
			cnvobj.drawndiff = nil
			st.started = true
			LOG.get(cnvobj):debug("Undo recording started")
			return st.drawnBAC
		end
	end
	-- Function to call after an action to the drawn table
	function undopost(cnvobj,key)
		local st = undoState(cnvobj)
		if key and key == st.drawnBAC then  -- This is to wrap all the nested actions and just generate 1 undo for all nested actions
			hooks = hooks or require("lua-gl.hooks")
			-- Get the diff object for the drawn table
			cnvobj.drawndiff = tu.diffTable(cnvobj.drawn,st.drawnBAC,st.map.d2s)
			st.started = false		-- Started = false before processing hooks to allow any actions taken by the hook to generate another undo event.
			st.drawnBAC,st.map = nil,nil
			LOG.get(cnvobj):debug("Undo recorded")
			hooks.processHooks(cnvobj,"UNDOADDED",{cnvobj.drawndiff})
		end
	end
	-- Function to stop the undo recording of an operation that could not be ended. The changes it made are not
	-- recorded for undo.
	function abortUndo(cnvobj)
		local st = undoState(cnvobj)
		if st.started then
			st.started = false
			st.drawnBAC,st.map = nil,nil
			LOG.get(cnvobj):warn("Undo recording stopped: the changes of the operation cannot be undone")
		end
	end
	-- Function to do undo from the diff
	-- if norefresh is true then canvas refresh is not done
	function doundo(cnvobj,diff,norefresh)
		local rm = cnvobj.rM
		conn = conn or require("lua-gl.connector")
		objects = objects or require("lua-gl.objects")
		-- Take a backup of the drawn table for redo action
		local key = undopre(cnvobj)
		
		-- Empty routing matrix
		local objs = cnvobj.drawn.obj
		for i = 1,#objs do
			-- Add to routing matrix
			if objs[i].shape == "BLOCKINGRECT" then
				rm:removeBlockingRectangle(objs[i],objs[i].x[1],objs[i].y[1],objs[i].x[2],objs[i].y[2])
			end
		end
		--port array
		local port = cnvobj.drawn.port
		for i = 1,#port do
			-- Add to routing matrix
			rm:removePort(port[i],port[i].x,port[i].y)
		end
		-- conn array
		local conns = cnvobj.drawn.conn
		for i = 1,#conns do
			-- update all segments
			local segs = conns[i].segments
			for j = 1,#segs do
				-- Add to routing Matrix
				rm:removeSegment(segs[j],segs[j].start_x,segs[j].start_y,segs[j].end_x,segs[j].end_y)
			end
		end
		
		-- Undo can remove the first custom color from an item. Drop the cached
		-- drawing functions for saved attributes before rebuilding them below.
		local visual = cnvobj.attributes.visualAttr
		for item in pairs(visual) do
			if item.vattr then visual[item] = nil end
		end
		tu.patch(cnvobj.drawn,diff)
		objs = cnvobj.drawn.obj
		for i = 1,#objs do
			-- Set the obj attribute if any
			if objs[i].vattr then
				objects.setObjVisualAttr(cnvobj,objs[i],objs[i].vattr,-1)	-- -1 because it is a unique attribute
			end			
			-- Add to routing matrix
			if objs[i].shape == "BLOCKINGRECT" then
				rm:addBlockingRectangle(objs[i],objs[i].x[1],objs[i].y[1],objs[i].x[2],objs[i].y[2])
			end
		end
		--port array
		port = cnvobj.drawn.port
		for i = 1,#port do
			-- Add to routing matrix
			rm:addPort(port[i],port[i].x,port[i].y)
		end
		-- conn array
		conns = cnvobj.drawn.conn
		for i = 1,#conns do
			-- Set the connector attribute if any
			if conns[i].vattr then
				conn.setConnVisualAttr(cnvobj,conns[i],conns[i].vattr,-1)	-- -1 because it is a unique attribute
			end
			-- update all segments
			local segs = conns[i].segments
			for j = 1,#segs do
				-- Set the connector attribute if any
				if segs[j].vattr then
					conn.setSegVisualAttr(cnvobj,segs[j],segs[j].vattr,-1)	-- -1 because it is a unique attribute
				end
				-- Add to routing Matrix
				rm:addSegment(segs[j],segs[j].start_x,segs[j].start_y,segs[j].end_x,segs[j].end_y)
			end
		end
		-- Create the drawndiff for the redo action
		undopost(cnvobj,key)
		if not norefresh then
			cnvobj:refresh()
		end
	end
end

-- function to validate the visual attributes table
--[[
For non filled objects attributes to set are: (given a table (attr) with all these keys and attributes
* Draw color(color)	- Table with RGB e.g. {127,230,111}
* Line Style(style)	- number or a table. Number should be one of M.CONTINUOUS, M.DASHED, M.DOTTED, M.DASH_DOT, M.DASH_DOT_DOT. FOr table it should be array of integers specifying line length in pixels and then space length in pixels. Pattern repeats
* Line width(width) - number for width in pixels
* Line Join style(join) - should be one of the constants M.MITER, M.BEVEL, M.ROUND
* Line Cap style (cap) - should be one of the constants M.CAPFLAT, M.CAPROUND, M.CAPSQUARE
]]
--[[
For Filled objects the attributes to be set are:
* Fill Color(color)	- Table with RGB e.g. {127,230,111}
* Background Opacity (bopa) - One of the constants M.OPAQUE, M.TRANSPARENT	
* Fill interior style (style) - One of the constants M.SOLID, M.HOLLOW, M.STIPPLE, M.HATCH, M.PATTERN
* Hatch style (hatch) (OPTIONAL) - Needed if style == M.HATCH. Must be one of the constants M.HORIZONTAL, M.VERTICAL, M.FDIAGONAL, M.BDIAGONAL, M.CROSS or M.DIAGCROSS
* Stipple style (stipple) (OPTIONAL) - Needed if style = M.STIPPLE. Should be a  wxh matrix of zeros (0) and ones (1). The zeros are mapped to the background color or are transparent, according to the background opacity attribute. The ones are mapped to the foreground color.
* Pattern style (pattern) (OPTIONAL) - Needed if style = M.PATTERN. Should be a wxh color matrix of tables with RGB numbers`
]]
--[[ 
For text the attributes to set are (given a table (attr) with all these keys and attributes)
* Draw color(color)	- Table with RGB e.g. {127,230,111}
* Typeface (typeface) - String containing the name of the font. If cross platform consistency is desired use "Courier", "Times" or "Helvetica".
* Style (style) - should be a combination of M.BOLD, M.ITALIC, M.PLAIN, M.UNDERLINE, M.STRIKEOUT
* Size (size) - should be a number representing the size in pixels (not points as displayed in applications)
* Alignment (align) - should be one of M.NORTH, M.SOUTH, M.EAST, M.WEST, M.NORTH_EAST, M.NORTH_WEST, M.SOUTH_EAST, M.SOUTH_WEST, M.CENTER, M.BASE_LEFT, M.BASE_CENTER, or M.BASE_RIGHT
* Orientation (orient) - angle in degrees
]]
function validateVisualAttr(attr)
	if not attr or type(attr) ~= "table" then
		return nil, "Need the attribute table as the second argument"
	end
	-- color is in all cases
	if not attr.color or type(attr.color) ~= "table" or #attr.color ~= 3 then
		return nil,"Color attribute not given as a {R,G,B} table"
	end
	for i = 1,3 do
		if type(attr.color[i]) ~= "number" or floor(attr.color[i]) ~= attr.color[i] then
			return nil,"Color attribute table has non integer values"
		end
		if attr.color[i]<0 or attr.color[i]>255 then
			return nil,"Color attribute table is not in the range [0,255]"
		end
	end
	local objType
	if attr.bopa then
		objType = "FILLED"
	elseif attr.typeface then
		objType = "TEXT"
	else
		objType = "NONFILLED"
	end
	if objType == "FILLED" then
		-- check attr as a filled attributes table
		if not oneOf(attr.bopa,C.OPACITIES) then
			return nil, "Filled attributes given but value of 'bopa' invalid"
		end
		if not oneOf(attr.style,C.FILLSTYLES) then
			return nil, "Filled attributes given but style not given or invalid"
		end
		if attr.style == C.HATCH then
			if not oneOf(attr.hatch,C.HATCHES) then
				return nil, "Filled attributes given but hatch not given or invalid with style set to hatch"
			end			
		elseif attr.style == C.STIPPLE then
			if not attr.stipple or type(attr.stipple) ~= "table" or type(attr.stipple[1]) ~= "table" then 
				return nil,"Filled attributes given with style = stipple, but stipple is not a wxh matrix"
			end
			for i = 1,#attr.stipple do
				if type(attr.stipple[i]) ~= "table" or #attr.stipple[i] ~= #attr.stipple[1] then
					return nil,"Filled attributes given with style = stipple, but stipple is not a wxh matrix"
				end
				for j = 1,#attr.stipple[i] do
					if type(attr.stipple[i][j]) ~= "number" or (attr.stipple[i][j] ~= 0 and attr.stipple[i][j] ~= 1) then
						return nil,"Filled attributes given with style = stipple but stipple matrix does not contain 1 or 0"
					end
				end
			end			
		elseif attr.style == C.PATTERN then
			if not attr.pattern or type(attr.pattern) ~= "table" or type(attr.pattern[1]) ~= "table" then 
				return nil,"Filled attributes given with style = pattern, but pattern is not a wxh matrix"
			end
			for i = 1,#attr.pattern do
				if type(attr.pattern[i]) ~= "table" or #attr.pattern[i] ~= #attr.pattern[1] then
					return nil,"Filled attributes given with style = pattern, but pattern is not a wxh matrix"
				end
				for j = 1,#attr.pattern[i] do
					local col = attr.pattern[i][j]
					if type(col) ~= "table" or #col ~= 3 then
						return nil,"Filled attributes given with style = pattern but pattern matrix does not contain {R,G,B} table"
					end
					
					for k = 1,3 do
						if type(col[k]) ~= "number" or floor(col[k]) ~= col[k] then
							return nil,"Filled attributes given with style = pattern, but color table has non integer values"
						end
						if col[k]<0 or col[k]>255 then
							return nil,"Filled attributes given with style = pattern, but color table values are not in the range [0,255]"
						end
					end
				end
			end			
		end
	elseif objType == "NONFILLED" then
		if not oneOf(attr.cap,C.CAPS) then
			return nil, "Non filled attributes given but cap not given or invalid"
		end
		if not oneOf(attr.join,C.JOINS) then
			return nil, "Non filled attributes given but join not given or invalid"
		end
		if not attr.width or type(attr.width) ~= "number" or floor(attr.width) ~= attr.width then
			return nil, "Non filled attributes given but width not given or invalid"
		end
		if not attr.style then
			return nil, "Non filled attributes given but style not given or invalid"
		end
		if type(attr.style) == "string" then
			if not oneOf(attr.style,C.LINESTYLES) then
				return nil,"Non filled attributes given but attr.style is not a valid line style"
			end
		elseif type(attr.style) == "table" then
			-- table should be an array with all integers
			if #attr.style == 0 then
				return nil,"Non filled attributes given but attr.style is a 0 length table"
			end
			for i = 1,#attr.style do
				if type(attr.style[i]) ~= "number" or floor(attr.style[i]) ~= attr.style[i] then
					return nil,"Non filled attributes given but attr.style table has non integer values"
				end
			end
		else
			return nil,"Non filled attributes given but attr.style is invalid"
		end
	elseif objType == "TEXT" then
		if type(attr.typeface) ~= "string" then
			return nil,"Typeface string should be provided."
		end
		-- Style (style) - should be a combination of M.BOLD, M.ITALIC, M.PLAIN, M.UNDERLINE, M.STRIKEOUT
		local s = attr.style
		if type(s) ~= "number" then
			return nil,"Style should be a number: PLAIN or a sum of BOLD, ITALIC, UNDERLINE, STRIKEOUT"
		end
		local opt = C.FONTSTYLES
		for i = 1,#opt do
			s = bit.band(s,bit.bnot(opt[i]))
		end
		if s ~= 0 then
			return nil,"Style should be a number: PLAIN or a sum of BOLD, ITALIC, UNDERLINE, STRIKEOUT"
		end
		if type(attr.size) ~= "number" or attr.size%1 ~= 0 or attr.size < 1 then
			return nil, "Size should be an integer for the size of the font in pixels."
		end
		-- Alignment (align) - should be one of M.NORTH, M.SOUTH, M.EAST, M.WEST, M.NORTH_EAST, M.NORTH_WEST, M.SOUTH_EAST, M.SOUTH_WEST, M.CENTER, M.BASE_LEFT, M.BASE_CENTER, or M.BASE_RIGHT
		opt = C.ALIGNMENTS
		local found 
		for i = 1,#opt do
			if opt[i] == attr.align then
				found = true
				break
			end
		end
		if not found then
			local str = ""
			for i = 1,#opt do
				str = str..opt[i]..","
			end
			str = str:sub(1,-2)
			return nil,"Alignment should be one of "..str
		end
		-- Orientation (orient) - angle in degrees
		if type(attr.orient) ~= "number" or attr.orient < 0 or attr.orient > 360 then
			return nil,"Orientation should be an angle in degrees from 0 to 360"
		end
	end		-- if objType == "FILLED" then ends here
	return true, objType
end

-- Function to check the cnvobj.drawn structure for inconsistencies
function checkDrawn(cnvobj)
	local CONN = conn or require("lua-gl.connector")
	local drawn = cnvobj.drawn
	-- drawn members are:
	--[=[
		cnvobj.drawn = {
			obj = {ids=0},		-- array of object structures. See structure in objects.lua
			group = {},			-- array of arrays containing objects intended to be grouped together
			port = {ids=0},		-- array of port structures. See structure of port in ports.lua
			conn = {ids=0},		-- array of connector structures. See structure of connector in connector.lua
			order = {},			-- array of structures containing the things to draw in order
			--[[ Order stucture looks like this:
			{
				[i] = {
					type = <string>,	-- string describing what type of item this is. Values are like "object", "connector"
					item = <table>		-- table structure of the item that is at this order position. For object it will be the object structure. For connector it will be the connector structure.
				},
			}
			]]
		}
	
	]=]
	local IDMAP = {}	-- To map IDs
	local portFromObj = {}	-- To store all ports collected from all objects
	local groupFromObj = {}	-- To store all groups collected from all objects
	local stat,msg
	local function addToIDMAP(item)
		if IDMAP[item.id] and IDMAP[item.id] ~= item then
			return nil,"Item ID: "..item.id.." occurs in 2 items: "..IDMAP[item.id].." and "..item
		end
		IDMAP[item.id] = item
		return true
	end
	-- Objects
	for i = 1,#drawn.obj do
		stat,msg = addToIDMAP(drawn.obj[i])
		if not stat then return nil,msg,IDMAP end
		
		-- Check ids
		if tonumber(drawn.obj[i].id:match("O(%d+)")) > drawn.obj.ids then
			return nil,"Invalid object ID "..drawn.obj[i].id.." it is greater than cnvobj.drawn.obj.ids",IDMAP
		end
		-- Collect the ports of the object
		local ports = drawn.obj[i].port
		for j = 1,#ports do
			stat,msg = addToIDMAP(ports[j])
			if not stat then return nil,msg,IDMAP end
			-- Check ids
			if tonumber(ports[j].id:match("P(%d+)")) > drawn.port.ids then
				return nil,"Invalid object ID "..drawn.obj[i].id.." it is greater than cnvobj.drawn.obj.ids",IDMAP
			end
			-- Check associated port
			if ports[j].obj ~= drawn.obj[i] then
				return nil,"Object reference in port: "..ports[j].." with id "..ports[j].id.." is in error.",IDMAP
			end
			portFromObj[#portFromObj + 1] = ports[j]
		end
		-- group
		local group = drawn.obj[i].group
		if group then
			groupFromObj[#groupFromObj + 1] = drawn.obj[i].group
			-- Make sure the object is in the group
			local found
			for j = 1,#group do
				if group[j] == drawn.obj[i] then
					found = true
					break
				end
			end		
			if not found then
				return nil,"Object "..drawn.obj[i].id.." points to group "..group..", but that group does not contain the object.",IDMAP
			end
		end
		-- x and y arrays should be arrays of integers
		local x,y = drawn.obj[i].x,drawn.obj[i].y
		if #x ~= #y then
			return nil,"Object: "..drawn.obj[i].id.." x and y arrays not of the same lenght.",IDMAP
		end
		for j = 1,#x do
			if type(x[j]) ~= "number" or floor(x[j]) ~= x[j] then
				return nil,"Object: "..drawn.obj[i].id.." x["..j.."] is not an integer.",IDMAP
			end
			if type(y[j]) ~= "number" or floor(y[j]) ~= y[j] then
				return nil,"Object: "..drawn.obj[i].id.." y["..j.."] is not an integer.",IDMAP
			end
		end
		-- Order
		if drawn.order[drawn.obj[i].order].item ~= drawn.obj[i] and drawn.order[drawn.obj[i].order].type ~= "object" then
			return nil,"Object: "..drawn.obj[i].id.." order reference is not correct.",IDMAP
		end
		-- vattr
		if drawn.obj[i].vattr then
			stat,msg = validateVisualAttr(drawn.obj[i].vattr)
			if not stat then
				return nil,"Object: "..drawn.obj[i].id.." visual attributes table invalid: "..msg,IDMAP
			end
		end
	end		-- for i = 1,#drawn.obj do ends
	
	-- group
	local objDone = {}
	for i = 1,#drawn.group do
		local grp = drawn.group[i]
		for j = 1,#grp do
			if not IDMAP[grp[j].id] or grp[j] ~= IDMAP[grp[j].id] then
				return nil,"Object: "..grp[j].id.." in groups but not in objects list.",IDMAP
			end
			-- No object should span multiple groups
			if objDone[grp[j]] then
				return nil,"Object: "..grp[j].id.." occurs multiple times in the groups structure.",IDMAP
			end
			objDone[grp[j]] = true
		end
		-- The tree of the group has exactly the objects of the group
		if grp.tree then
			local inTree = {}
			local n = 0
			local function walk(node)
				for j = 1,#node do
					local m = node[j]
					if type(m) ~= "table" then
						return nil
					elseif m.id then
						if inTree[m] or m.group ~= grp then
							return nil
						end
						inTree[m] = true
						n = n + 1
					elseif not walk(m) then
						return nil
					end
				end
				return true
			end
			if not walk(grp.tree) or n ~= #grp then
				return nil,"The tree of group "..i.." does not hold exactly the objects of the group.",IDMAP
			end
		end
	end		-- for i = 1,#drawn.group do ends
	
	-- Ports
	
	-- All ports in drawn.port should be in portFromObj
	for i = 1,#drawn.port do
		-- Add to IDMAP
		stat,msg = addToIDMAP(drawn.port[i])
		if not stat then return nil,msg,IDMAP end
		
		-- Port should be in portFromObj since all ports need to be associated with some object
		if not tu.inArray(portFromObj,drawn.port[i]) then
			return nil,"Port: "..drawn.port[i].id.." not associated with any object.",IDMAP
		end	
		-- drawn.port.ids is already checked in the objects check
		-- Port x and y should be integers
		if type(drawn.port[i].x) ~= "number" or floor(drawn.port[i].x) ~= drawn.port[i].x then
			return nil,"Port: "..drawn.port[i].id.." x is not an integer.",IDMAP
		end
		if type(drawn.port[i].y) ~= "number" or floor(drawn.port[i].y) ~= drawn.port[i].y then
			return nil,"Port: "..drawn.port[i].id.." y is not an integer.",IDMAP
		end
		-- Connectors at the port coordinate
		local allC = CONN.getConnFromXY(cnvobj,drawn.port[i].x,drawn.port[i].y,0)
		-- Connectors in the port
		local conn = drawn.port[i].conn
		if #allC ~= #conn then
			return nil,"Port: "..drawn.port[i].id.." coordinate returns "..#allC.." connectors but the port structure only lists "..#conn..".",IDMAP
		end
		for j = 1,#conn do
			-- Add to IDMAP
			stat,msg = addToIDMAP(conn[j])
			if not stat then return nil,msg,IDMAP end
			-- Check if this exists in allC
			if not tu.inArray(allC,conn[j]) then
				return nil,"Port: "..drawn.port[i].id.." has connector "..conn[j].id.." which is not returned by its coordinate.",IDMAP
			end
			-- This connector should have this port
			if not tu.inArray(conn[j].port,drawn.port[i]) then
				return nil,"Port: "..drawn.port[i].id.." has connector: "..conn[j].id.." but the connector does not refer the port back",IDMAP
			end			
		end		
	end		-- for i = 1,#drawn.port do ends
	
	-- Connectors 
	for i = 1,#drawn.conn do
		-- Add to IDMAP
		stat,msg = addToIDMAP(drawn.conn[i])
		if not stat then return nil,msg,IDMAP end
		-- Check ids
		if tonumber(drawn.conn[i].id:match("C(%d+)")) > drawn.conn.ids then
			return nil,"Invalid connector ID "..drawn.conn[i].id.." it is greater than cnvobj.drawn.conn.ids",IDMAP
		end
		
		-- Order
		if drawn.order[drawn.conn[i].order].item ~= drawn.conn[i] and drawn.order[drawn.conn[i].order].type ~= "connector" then
			return nil,"Connector: "..drawn.conn[i].id.." order reference is not correct.",IDMAP
		end
		
		-- Port array
		local port = drawn.conn[i].port
		for j = 1,#port do
			-- All ports should exist in portFromObj
			if not tu.inArray(portFromObj,drawn.port[j]) then
				return nil,"Port: "..port[j].id.." in connector: "..drawn.conn[i].id.." but not in the drawn ports list.",IDMAP
			end
			-- The port object should have the entry for the connector
			if not tu.inArray(port[j].conn,drawn.conn[i]) then
				return nil,"Port: "..port[j].id.." in connector: "..drawn.conn[i].id.." but does not have the connector in its conn structure.",IDMAP
			end
		end
		
		-- Check the segments
		local segs = drawn.conn[i].segments
		local endPoints = {}	-- To store all the segment end points to calculate junctions
		for j = 1,#segs do
			-- First the coordinates should be all integer
			if type(segs[j].start_x) ~= "number" or floor(segs[j].start_x) ~= segs[j].start_x then
				return nil,"Connector: "..drawn.conn[i].id.." has segment "..j.." whose start_x is not an integer.",IDMAP
			end
			if type(segs[j].start_y) ~= "number" or floor(segs[j].start_y) ~= segs[j].start_y then
				return nil,"Connector: "..drawn.conn[i].id.." has segment "..j.." whose start_y is not an integer.",IDMAP
			end
			if type(segs[j].end_x) ~= "number" or floor(segs[j].end_x) ~= segs[j].end_x then
				return nil,"Connector: "..drawn.conn[i].id.." has segment "..j.." whose end_x is not an integer.",IDMAP
			end
			if type(segs[j].end_y) ~= "number" or floor(segs[j].end_y) ~= segs[j].end_y then
				return nil,"Connector: "..drawn.conn[i].id.." has segment "..j.." whose end_y is not an integer.",IDMAP
			end
			endPoints[segs[j].start_x] = endPoints[segs[j].start_x] or {}
			endPoints[segs[j].start_x][segs[j].start_y] = endPoints[segs[j].start_x][segs[j].start_y] and (endPoints[segs[j].start_x][segs[j].start_y] + 1) or 1
			
			endPoints[segs[j].end_x] = endPoints[segs[j].end_x] or {}
			endPoints[segs[j].end_x][segs[j].end_y] = endPoints[segs[j].end_x][segs[j].end_y] and (endPoints[segs[j].end_x][segs[j].end_y] + 1) or 1
			-- Make sure no end point lies the middle of a segment
			local conns,s = CONN.getConnFromXY(cnvobj,segs[j].start_x,segs[j].start_y,0)
			for k = 1,#s do
				for m = 1,#s[k].seg do
					local segm = drawn.conn[s[k].conn].segments[s[k].seg[m]]
					if not((segm.start_x == segs[j].start_x and segm.start_y == segs[j].start_y) or (segm.end_x == segs[j].start_x and segm.end_y == segs[j].start_y)) then
						-- endpoint in the middle
						return nil,"Connector "..drawn.conn[i].id.." segment "..j.." has start_x, start_y end point which lie on the middle of connector "..drawn.conn[s[k].conn].id.." segment "..s[k].seg[m],IDMAP
					end
				end
			end
			
			conns,s = CONN.getConnFromXY(cnvobj,segs[j].end_x,segs[j].end_y,0)
			for k = 1,#s do
				for m = 1,#s[k].seg do
					local segm = drawn.conn[s[k].conn].segments[s[k].seg[m]]
					if not((segm.start_x == segs[j].end_x and segm.start_y == segs[j].end_y) or (segm.end_x == segs[j].end_x and segm.end_y == segs[j].end_y)) then
						-- endpoint in the middle
						return nil,"Connector "..drawn.conn[i].id.." segment "..j.." has end_x, end_y end point which lie on the middle of connector "..drawn.conn[s[k].conn].id.." segment "..s[k].seg[m],IDMAP
					end
				end
			end
		
			-- vattr
			if segs[j].vattr then
				stat,msg = validateVisualAttr(segs[j].vattr)
				if not stat then
					return nil,"Connector: "..drawn.conn[i].id.." has segment "..j.." with visual attributes table invalid: "..msg,IDMAP
				end
			end
		end		-- for i = 1,#segs do ends
		
		-- Check the junctions
		local junc = drawn.conn[i].junction
		for j = 1,#junc do 
			-- x and y should be integers
			if type(junc[j].x) ~= "number" or floor(junc[j].x) ~= junc[j].x then
				return nil,"Connector: "..drawn.conn[i].id.." has junction "..j.." whose x is not an integer.",IDMAP
			end
			if type(junc[j].y) ~= "number" or floor(junc[j].y) ~= junc[j].y then
				return nil,"Connector: "..drawn.conn[i].id.." has junction "..j.." whose y is not an integer.",IDMAP
			end
			-- The junction coordinate should return only 1 connector
			local conns = CONN.getConnFromXY(cnvobj,junc[j].x,junc[j].y,0)
			if #conns > 1 or conns[1] ~= drawn.conn[i] then
				return nil,"Connector: "..drawn.conn[i].id.." has junction "..j.." whose coordinate does not return the correct connector.",IDMAP
			end
			if not endPoints[junc[j].x] or not endPoints[junc[j].x][junc[j].y] or endPoints[junc[j].x][junc[j].y] < 3 then
				return nil,"Connector: "..drawn.conn[i].id.." has junction "..j.." whose coordinate does not match with segment end point or does not have enough segments.",IDMAP
			end
			endPoints[junc[j].x][junc[j].y] = nil
		end		-- for j = 1,#junc do  ends
		
		-- Recheck the endPoints to see if any junctions are missed
		for x,yc in pairs(endPoints) do
			for y,c in pairs(yc) do
				if c > 2 then
					-- This needs to be a junction
					return nil,"Connector: "..drawn.conn[i].id.." has multiple segments ending at "..x..","..y.." but it is not a junction.",IDMAP
				end
			end
		end
		-- vattr
		if drawn.conn[i].vattr then
			stat,msg = validateVisualAttr(drawn.conn[i].vattr)
			if not stat then
				return nil,"Connector: "..drawn.conn[i].id.." visual attributes table invalid: "..msg,IDMAP
			end
		end
		
	end		-- for i = 1,#drawn.conn do ends
	
	-- Order
	for i = 1,#drawn.order do
		if not drawn.order[i].type then
			return nil,"Order at "..i.." does not have a type.",IDMAP
		end
		if drawn.order[i].type ~= "object" and drawn.order[i].type ~= "connector" then
			return nil,"Order at "..i.." is of the wrong type: "..drawn.order[i].type..".",IDMAP
		end
		if not IDMAP[drawn.order[i].item.id] or drawn.order[i].item ~= IDMAP[drawn.order[i].item.id] then
			return nil,"Order at "..i.." contains an invalid item that does not exist anywhere.",IDMAP
		end		
	end
	
	return true
end		-- function checkDrawn(cnvobj) ends

-- Function to check the routing matrix against the elements in the drawn table
-- The routing matrix functionality should be used from Lua code and not a C module
-- So this function can be used while debugging to check the structures integrity after some step or operation to make sure the code is handling the routing matrix correctly
-- if dump is true then it creates and returns a dump string
function checkRM(cnvobj,dump)
	-- Get the routing matrix
	local rm = cnvobj.rM
	local obj = cnvobj.drawn.obj
	local conn = cnvobj.drawn.conn
	local dumpStr
	local function foundAndMatchingObj(arr,item)
		local found
		local matching = true
		local bs = arr[item]
		if bs then	
			found = true
			if bs.x1 ~= item.x[1] or bs.y1 ~= item.y[1] or bs.x2 ~= item.x[2] or bs.y2 ~= item.y[2] then
				matching = false
			end
		end
		return found,matching
	end
	local function foundAndMatching(arr,item)
		local found
		local matching = true
		local bs = arr[item]
		if bs then	
			found = true
			if bs.x1 ~= item.start_x or bs.y1 ~= item.start_y or bs.x2 ~= item.end_x or bs.y2 ~= item.end_y then
				matching = false
			end
		end
		return found,matching
	end
	local rbs = 0
	for k,v in pairs(rm.blksegs) do
		rbs = rbs + 1
	end
	local rhs,rvs = 0,0
	for k,v in pairs(rm.hsegs) do
		rhs = rhs + 1
	end
	for k,v in pairs(rm.vsegs) do
		rvs = rvs + 1
	end
	if dump then
		-- Create a dump string
		local dmp = {}
		-- First add the blocking rectangles
		dmp[#dmp + 1] = "BLOCKING RECTANGLES:"
		local count = 0
		for i = 1,#obj do
			if obj[i].shape == "BLOCKINGRECT" then
				local found, matching = foundAndMatchingObj(rm.blksegs,obj[i])
				local bs = rm.blksegs[obj[i]]
				dmp[#dmp + 1] = "ID: "..obj[i].id.."\t"..tostring(obj[i]).."\t {"..obj[i].x[1]..","..obj[i].y[1]..","..obj[i].x[2]..","..obj[i].y[2].."}\t"..(found and (matching and "Matching" or "MISMATCH:{"..bs.x1..","..bs.y1..","..bs.x2..","..bs.y2.."}")  or "MISSING!")
				count = count + 1
			end
		end
		dmp[#dmp + 1] = "Total Blocking Rectangles = "..count
		dmp[#dmp + 1] = "Total Blocking Rectangles in routing matrix = "..rbs
		-- Now lets look at the connectors
		dmp[#dmp + 1] = "---------------------------------------------------\nCONNECTORS:"
		local hs,vs = 0,0
		for i = 1,#conn do
			-- Segments of the connector
			for j = 1,#conn[i].segments do
				local seg = conn[i].segments[j]
				if seg.start_x == seg.end_x then
					-- Vertical segment
					vs = vs + 1
					local found, matching = foundAndMatching(rm.vsegs,seg)
					local bs = rm.vsegs[seg]
					dmp[#dmp + 1] = "ID: "..conn[i].id.."S"..j.."\t"..tostring(seg).."\t {"..seg.start_x..","..seg.start_y..","..seg.end_x..","..seg.end_y.."}\t"..(found and (matching and "Matching" or "MISMATCH:{"..bs.x1..","..bs.y1..","..bs.x2..","..bs.y2.."}")  or "MISSING!")
				elseif seg.start_y == seg.end_y then
					-- Horizontal segment
					hs = hs + 1
					local found, matching = foundAndMatching(rm.hsegs,seg)
					local bs = rm.hsegs[seg]
					dmp[#dmp + 1] = "ID: "..conn[i].id.."S"..j.."\t"..tostring(seg).."\t {"..seg.start_x..","..seg.start_y..","..seg.end_x..","..seg.end_y.."}\t"..(found and (matching and "Matching" or "MISMATCH:{"..bs.x1..","..bs.y1..","..bs.x2..","..bs.y2.."}")  or "MISSING!")
				end
			end
		end
		dmp[#dmp + 1] = "Total horizontal segments = "..hs
		dmp[#dmp + 1] = "Total horizontal segments in routing matrix = "..rhs
		dmp[#dmp + 1] = "Total vertical segments = "..vs
		dmp[#dmp + 1] = "Total vertical segments in routing matrix = "..rvs
		-- Now lets see and list the extra stuff in routing matrix
		dmp[#dmp + 1] = "---------------------------------------------------\nEXTRA IN ROUTING MATRIX:"
		dmp[#dmp + 1] = "BLOCKING RECTANGLES:"
		for k,v in pairs(rm.blksegs) do
			local found
			for i = 1,#obj do
				if obj[i] == k then
					found = true
					break
				end
			end
			if not found then
				dmp[#dmp + 1] = "ID: "..k.id.."\t"..tostring(k).."\t {"..k.x[1]..","..k.y[1]..","..k.x[2]..","..k.y[2].."}\tRouting Matrix Entry:{"..v.x1..","..v.y1..","..v.x2..","..v.y2.."}"
			end
		end
		dmp[#dmp + 1] = "HORIZONTAL SEGMENTS:"
		for k,v in pairs(rm.hsegs) do
			local found
			for i = 1,#conn do
				for j = 1,#conn[i].segments do
					if k == conn[i].segments[j] then
						found = true
						break
					end
				end
				if found then
					break
				end
			end
			if not found then
				dmp[#dmp + 1] = "HSEGMENT: "..tostring(k).." {"..k.start_x..","..k.start_y..","..k.end_x..","..k.end_y.."}\tRouting Matrix Entry:{"..v.x1..","..v.y1..","..v.x2..","..v.y2.."}"
			end			
		end
		dmp[#dmp + 1] = "VERTICAL SEGMENTS:"
		for k,v in pairs(rm.vsegs) do
			local found
			for i = 1,#conn do
				for j = 1,#conn[i].segments do
					if k == conn[i].segments[j] then
						found = true
						break
					end
				end
				if found then
					break
				end
			end
			if not found then
				dmp[#dmp + 1] = "VSEGMENT: "..tostring(k).." {"..k.start_x..","..k.start_y..","..k.end_x..","..k.end_y.."}\tRouting Matrix Entry:{"..v.x1..","..v.y1..","..v.x2..","..v.y2.."}"
			end			
		end
		dumpStr = table.concat(dmp,"\n")
	end
	local count,hs,vs = 0,0,0
	for i = 1,#obj do
		if obj[i].shape == "BLOCKINGRECT" then
			local found, matching = foundAndMatchingObj(rm.blksegs,obj[i])
			if not found then
				return nil,dumpStr or obj[i].id.." blocking rectangle not in routing matrix."
			end
			if not matching then
				return nil,dumpStr or obj[i].id.." blocking rectangle does not match."
			end
			count = count + 1
		end
	end
	if count ~= rbs then
		return nil,dumpStr or count.." blocking rectangles found but routing matrix has "..rbs
	end
	for i = 1,#conn do
		-- Segments of the connector
		for j = 1,#conn[i].segments do
			local seg = conn[i].segments[j]
			local found,matching
			if seg.start_x == seg.end_x then
				-- Vertical segment
				vs = vs + 1
				found, matching = foundAndMatching(rm.vsegs,seg)
			elseif seg.start_y == seg.end_y then
				-- Horizontal segment
				hs = hs + 1
				found, matching = foundAndMatching(rm.hsegs,seg)
			else
				found = true
				matching = true
			end
			if not found then
				return nil,dumpStr or conn[i].id.."S"..j.." not in routing matrix."
			end
			if not matching then
				return nil,dumpStr or conn[i].id.."S"..j.." does not match."
			end
		end
	end
	if hs ~= rhs then
		return nil,dumpStr or hs.." horizontal segments found but routing matrix has "..rhs
	end
	if vs ~= rvs then
		return nil,dumpStr or vs.." vertical segments found but routing matrix has "..rvs
	end
	return true,dumpStr
end

-- BASE64 (the image data of IMAGE objects is kept base64 encoded, so that a saved drawing stays text)
local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local B64DEC = {}
for i = 1,64 do B64DEC[B64:byte(i)] = i - 1 end

-- Function to encode a string (any bytes) as base64
function base64Encode(s)
	local out = {}
	for i = 1,#s,3 do
		local a,b,c = s:byte(i,i + 2)
		local n = a*65536 + (b or 0)*256 + (c or 0)
		local c1,c2,c3,c4 = floor(n/262144),floor(n/4096)%64,floor(n/64)%64,n%64
		out[#out + 1] = B64:sub(c1 + 1,c1 + 1)..B64:sub(c2 + 1,c2 + 1)..
			(b and B64:sub(c3 + 1,c3 + 1) or "=")..(c and B64:sub(c4 + 1,c4 + 1) or "=")
	end
	return table.concat(out)
end

-- Function to decode base64 text (characters that are not base64, such as line ends, are skipped)
function base64Decode(s)
	local out,n,bits = {},0,0
	for i = 1,#s do
		local v = B64DEC[s:byte(i)]
		if v then
			n = n*64 + v
			bits = bits + 6
			if bits >= 8 then
				bits = bits - 8
				local byte = floor(n/2^bits)
				out[#out + 1] = string.char(byte)
				n = n - byte*2^bits
			end
		end
	end
	return table.concat(out)
end
