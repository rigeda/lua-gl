-- Module to handle all object functions for Lua-GL

local type = type
local table = table
local pairs = pairs
local tostring = tostring

-- Math Library
local min = math.min
local floor = math.floor
local abs = math.abs

local GUIFW = require("lua-gl.guifw")
local events = require("lua-gl.events")
local LOG = require("lua-gl.logger")
local C = require("lua-gl.constants")
local utility = require("lua-gl.utility")
local tu = require("tableUtils")
local coorc = require("lua-gl.CoordinateCalc")
local CONN = require("lua-gl.connector")
local PORTS = require("lua-gl.ports")
local router = require("lua-gl.router")

local print = print
local next = next
local error = error


local M = {}
package.loaded[...] = M
if setfenv and type(setfenv) == "function" then
	setfenv(1,M)	-- Lua 5.1
else
	_ENV = M		-- Lua 5.2+
end

-- The object structure looks like this:
--[[
{
	id = <string>,			-- Unique identification number for the object. Format is O<num> i.e. O followed by a unique number
	shape = <string>,		-- string indicating the type of object. Each object type has its own handler module
	x = <array>,			-- Array of integer x coordinates
	y = <array>,			-- Array of integer y coordinates
	data = <table>			-- (OPTIONAL) Any table that has number, string, table and keys and number, string, boolean and table as values. The tables can be recursive. The structure of this table will be specific to its respective object handler
	group = <array or nil>,	-- The array of the objects of its group (see GROUPS). nil if this object is in no group
	port = <array>,			-- Array of port structures associated with the object
	order = <integer>		-- Index in the order array
	vattr = <table>			-- (OPTIONAL) table containing the object visual attributes. If not present object drawn with default drawing settings
}
]]
-- The object structure is located at cnvobj.drawn.obj

-- Returns the object structure given the object ID
getObjFromID = function(cnvobj,objID)
	if not cnvobj or type(cnvobj) ~= "table" then
		return nil,"Not a valid lua-gl object"
	end
	if not objID or not objID:match("O%d%d*") then
		return nil,"Need valid object id"
	end
	local objs = cnvobj.drawn.obj
	for i = 1,#objs do
		if objs[i].id == objID then
			return objs[i]
		end
	end
	return nil,"No object found"
end

-- The objects at the point x,y (a click), each by its shape's rule (README: What a point hits): near a line, an edge
-- of a hollow rectangle, an outline or a curve; anywhere inside a filled shape, a picture, a blocking rectangle or a
-- text's box. Near: within half a grid step
getObjFromXY = function(cnvobj,x,y)
	if not cnvobj or type(cnvobj) ~= "table" then
		return nil,"Not a valid lua-gl object"
	end
	--print("Check object at ",x,y)
	local objs = cnvobj.drawn.obj
	if #objs == 0 then
		return {}
	end
	local res = floor(min(cnvobj.grid.grid_x,cnvobj.grid.grid_y)/2)
	local allObjs = {}
	for i = 1,#objs do
		if M[objs[i].shape] and M[objs[i].shape].checkXY(cnvobj,objs[i],x,y,res) then
			allObjs[#allObjs + 1] = objs[i]
		end
	end
	return allObjs
end

-- Function to return list of objects in the bounding rectangle given by the diagnolly opposite coordinates x1,y1 and x2,y2
-- If full is true then the object is only returned if fully enclosed in the rectangle
getObjinRect = function(cnvobj,x1,y1,x2,y2,full)
	if not cnvobj or type(cnvobj) ~= "table" then
		return nil,"Not a valid lua-gl object"
	end
	local objs = cnvobj.drawn.obj
	if #objs == 0 then
		return {}
	end
	local allObjs = {}
	for i = 1,#objs do
		if M[objs[i].shape] and M[objs[i].shape].checkRectOverlap(cnvobj,objs[i],x1,y1,x2,y2,full) then
			allObjs[#allObjs + 1] = objs[i]
		end
	end
	return allObjs	
end

-- Function to fix the order of all the items in the order table
local function fixOrder(cnvobj)
	-- Fix the order of all the items
	for i = 1,#cnvobj.drawn.order do
		cnvobj.drawn.order[i].item.order = i
	end
	return true
end

-- Function just offsets the objects (in grp array) and associated port coordinates. It does not handle the port connections which have to be updated
shiftObjList = function(grp,offx,offy,rm)
	for i = 1,#grp do
		local objx,objy = grp[i].x,grp[i].y
		for j = 1,#objx do
			objx[j] = objx[j] + offx
			objy[j] = objy[j] + offy
		end
		-- If blocking rectangle then remove from routing matrix and add the new postion
		if grp[i].shape == "BLOCKINGRECT" then
			rm:removeBlockingRectangle(grp[i])
			rm:addBlockingRectangle(grp[i],grp[i].x[1],grp[i].y[1],grp[i].x[2],grp[i].y[2])
		end
		-- Update port coordinates
		local portT = grp[i].port
		for j = 1,#portT do
			rm:removePort(portT[j])	-- Remove the port from the routing matrix
			portT[j].x = portT[j].x + offx
			portT[j].y = portT[j].y + offy
			-- Place the port in the routing matrix in the new position
			rm:addPort(portT[j],portT[j].x,portT[j].y)
		end
	end
	return true
end

-- GROUPS
-- A group is the array of all its objects (in cnvobj.drawn.group; each member's obj.group points to it): they move
-- together. Its structure is the tree group.tree: an array whose members are objects or sub groups (arrays of the same
-- kind). Grouping groups nests them: grouping a group G with a text T makes the tree {G's tree, T}. A group without a
-- tree (older drawings) has one level: its members are its objects.
-- A node of the tree is either an object or an array of nodes. Objects have an id, arrays of nodes do not.

-- The top node of the group grp
function groupRoot(grp)
	return grp.tree or grp
end

-- All the objects of a node (an object or an array of nodes), in tree order. out: the array to fill (optional)
function nodeObjects(node,out)
	out = out or {}
	if node.id then
		out[#out + 1] = node
		return out
	end
	for i = 1,#node do
		nodeObjects(node[i],out)
	end
	return out
end

-- The path in the group tree from the top node to the object obj: {top node, ..., obj}. An object of no group: {obj}
getGroupPath = function(_,obj)
	if not obj.group then
		return {obj}
	end
	local path = {}
	local function find(node)
		path[#path + 1] = node
		if node == obj then
			return true
		end
		if not node.id then
			for i = 1,#node do
				if find(node[i]) then
					return true
				end
			end
		end
		path[#path] = nil
	end
	local root = groupRoot(obj.group)
	if find(root) then
		return path
	end
	return {root,obj}	-- not in the tree (an inconsistent tree): one level
end

-- Selection by clicks that walk down the group tree. obj: the object clicked; current: the node selected now (or nil).
-- If current is on the path from the top of obj's group to obj (and is not obj) the next node down that path is
-- returned, else the top node (so a click on the deepest node comes back to the whole group).
nextGroupNode = function(cnvobj,current,obj)
	local path = getGroupPath(cnvobj,obj)
	for i = 1,#path-1 do
		if path[i] == current then
			return path[i + 1]
		end
	end
	return path[1]
end

-- Put the objects of the group grp in one block of the drawing order (just under its top object)
local function orderGroup(cnvobj,grp)
	table.sort(grp,function(one,two)
			return one.order < two.order
	end)
	local order = cnvobj.drawn.order
	local grpOrder = {}
	for i = 1,#grp do
		grpOrder[i] = grp[i].order	-- record the object's order here
	end
	-- All objects in the group get moved along the object with the highest order
	local pos = grpOrder[#grpOrder]-1	-- -1 because we delete the item from order before inserting it just before the highest order object
	for i = #grp-1,1,-1 do	-- grp is already sorted in ascending order number so grp[#grp] has the highest order. So start with #grp - 1
		local item = order[grpOrder[i]]
		-- Move this item to just above the last one
		table.remove(order,grpOrder[i])
		table.insert(order,pos,item)
	end
	-- Update the order number for all items
	for i = 1,#order do
		order[i].item.order = i
	end
end

-- Function to group a bunch of objects listed in objList. An item of objList can also be a node of a group tree. Each
-- item takes its whole group along: the groups and objects of the list become the members of a new top level (the
-- groups keep their trees as sub groups).
-- into (optional): an object or a node of a group: the items join that node instead (an object: the top node of its
-- group) and no new level is made
groupObjects = function(cnvobj,objList,into)
	if not cnvobj or type(cnvobj) ~= "table" then
		return nil,"Not a valid lua-gl object"
	end
	local objs = cnvobj.drawn.obj	-- Data structure of all drawn objects
	if #objs == 0 then
		return
	end
	local groups = cnvobj.drawn.group	-- Data structure of all groups
	-- The members: the group of each item (or the object if it is in no group), once each
	local members,seen = {},{}
	local function add(item)
		local leaf = item.id and item or nodeObjects(item)[1]
		if not leaf then return end
		local m = leaf.group or leaf
		if not seen[m] then
			seen[m] = true
			members[#members + 1] = m
		end
	end
	local tgtGrp
	if into then
		if into.id and not into.group then
			add(into)	-- an object of no group: an ordinary group with it
			into = nil
		else
			local leaf = into.id and into or nodeObjects(into)[1]
			if not leaf or not leaf.group then
				return nil,"into is not in a group"
			end
			tgtGrp = leaf.group
			if into.id then
				into = groupRoot(tgtGrp)
			end
			seen[tgtGrp] = true
		end
	end
	for k = 1,#objList do
		add(objList[k])
	end
	if not tgtGrp and #members < 2 then
		return true	-- nothing to group
	end
	-- Setup undo
	local key = utility.undopre(cnvobj)
	local grp,node
	if tgtGrp then
		grp = tgtGrp
		if not grp.tree then
			-- The flat group gets a tree so that sub groups can be added
			grp.tree = {}
			for i = 1,#grp do
				grp.tree[i] = grp[i]
			end
			if into == grp then
				into = grp.tree
			end
		end
		node = into
	else
		grp = {}
		node = {}
		grp.tree = node
		groups[#groups + 1] = grp
	end
	for k = 1,#members do
		local m = members[k]
		if m.id then
			node[#node + 1] = m
			grp[#grp + 1] = m
		else
			node[#node + 1] = groupRoot(m)
			for j = 1,#m do
				grp[#grp + 1] = m[j]
			end
			table.remove(groups,tu.inArray(groups,m))
		end
	end
	for i = 1,#grp do
		grp[i].group = grp		-- Set the object's group to grp
	end
	orderGroup(cnvobj,grp)
	utility.undopost(cnvobj,key)
	return true
end

-- Remove the top level of a group: its members become groups of their own (sub groups) or objects of no group. item:
-- an object of the group or a node of its tree. Returns true or nil,msg
ungroupObjects = function(cnvobj,item)
	if not cnvobj or type(cnvobj) ~= "table" then
		return nil,"Not a valid lua-gl object"
	end
	local leaf = item.id and item or nodeObjects(item)[1]
	if not leaf or not leaf.group then
		return nil,"Not a group"
	end
	local key = utility.undopre(cnvobj)
	local groups = cnvobj.drawn.group
	local grp = leaf.group
	table.remove(groups,tu.inArray(groups,grp))
	local root = groupRoot(grp)
	for i = 1,#root do
		local m = root[i]
		if m.id then
			m.group = nil
		else
			local ng = nodeObjects(m)
			for j = 1,#m do
				if not m[j].id then
					ng.tree = m		-- m has sub groups: keep its structure
					break
				end
			end
			for j = 1,#ng do
				ng[j].group = ng
			end
			groups[#groups + 1] = ng
		end
	end
	utility.undopost(cnvobj,key)
	return true
end

-- Take obj out of the tree node (and out of its sub nodes). Sub nodes left empty go too
local function removeFromTree(node,obj)
	for i = #node,1,-1 do
		local m = node[i]
		if m == obj then
			table.remove(node,i)
		elseif not m.id then
			removeFromTree(m,obj)
			if #m == 0 then
				table.remove(node,i)
			end
		end
	end
end

-- Function to set the object Visual attributes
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
-- The function does not know whether the object is filled or not. It just checks the validity of the attr table and sets it for that object.
-- num is a index for the visual attribute definition and adds it to the defaults and other items can use it as well by referring to the number. It optimizes the render function as well since it does not have to reexecute the visual attributes settings if the number is the same for the next item to draw.
-- Set num to -1 to make it unique. -1 is reserved for uniqueness
function setObjVisualAttr(cnvobj,obj,attr,num)
	local res,attrType = utility.validateVisualAttr(attr)
	if not res then
		return res,attrType
	end
	num = num or -1
	-- Setup undo
	local key = utility.undopre(cnvobj)
	
	-- attr is valid now associate it with the object
	obj.vattr = tu.copyTable(attr,{},true)	-- Perform full recursive copy of the attributes table
	-- Set the attributes function in the visual properties table
	if attrType == "FILLED" then
		cnvobj.attributes.visualAttr[obj] = {
					vAttr = num, 
					visualAttr = GUIFW.getFilledObjAttrFunc(attr),
					attr = attr
				}
	elseif attrType == "NONFILLED" then
		cnvobj.attributes.visualAttr[obj] = {
					vAttr = num, 
					visualAttr = GUIFW.getNonFilledObjAttrFunc(attr),
					attr = attr
				}
	elseif attrType == "TEXT" then
		cnvobj.attributes.visualAttr[obj] = {
					vAttr = num, 
					visualAttr = GUIFW.getTextAttrFunc(attr),
					attr = attr
				}
	end
	utility.undopost(cnvobj,key)
	return true
end

-- Function to remove an object from all data structures
-- Removes all references of the object from everywhere:
-- * cnvobj.drawn.obj
-- * cnvobj.drawn.group
-- * cnvobj.drawn.order
-- * cnvobj.drawn.port because ports attached to the object are also removed
-- * Routing Matrix
removeObj = function(cnvobj,obj)
	if not cnvobj or type(cnvobj) ~= "table" then
		return nil,"Not a valid lua-gl object"
	end
	-- Setup undo
	local key = utility.undopre(cnvobj)
	-- First update the routing matrix
	if obj.shape == "BLOCKINGRECT" then
		cnvobj.rM:removeBlockingRectangle(obj)
	end
	-- Remove from the order array
	table.remove(cnvobj.drawn.order,obj.order)
	fixOrder(cnvobj)
	-- Remove the ports
	local ind
	for i = 1,#obj.port do
		-- Remove references from any connectors it connects to
		for j = 1,#obj.port[i].conn do
			ind = tu.inArray(obj.port[i].conn[j].port,obj.port[i])
			table.remove(obj.port[i].conn[j].port,ind)
		end
		-- Remove the port from the port array
		ind = tu.inArray(cnvobj.drawn.port,obj.port[i])
		table.remove(cnvobj.drawn.port,ind)
		-- Remove the port from the routing matrix
		cnvobj.rM:removePort(obj.port[i])
	end
	-- Remove references from any groups
	if obj.group then
		local ind = tu.inArray(obj.group,obj)
		if #obj.group <= 1 then
			table.remove(cnvobj.drawn.group,tu.inArray(cnvobj.drawn.group,obj.group))
		end
		table.remove(obj.group,ind)
		if obj.group.tree then
			removeFromTree(obj.group.tree,obj)
		end
	end
	-- remove from object array
	ind = tu.inArray(cnvobj.drawn.obj,obj)
	table.remove(cnvobj.drawn.obj,ind)
	utility.undopost(cnvobj,key)
	-- All done
	return true
end

-- Function to return a list of all objects in objList as well as objects grouped with objects in objList
function populateGroupMembers(objList)
	-- Collect all the objects that need to be dragged together by checking group memberships
	local grp = {}
	local grpsDone = {}
	for i = 1,#objList do
		local obj = objList[i]
		if obj.group then
			if not grpsDone[obj.group] then
				for j = 1,#obj.group do
					grp[#grp + 1] = obj.group[j]
				end
				grpsDone[obj.group] = true
			end
		else
			grp[#grp + 1] = obj
		end
	end
	return grp
end

-- Function to disconnect all the connectors from the list of objects given
-- Returns the list of connectors that were disconnected and the list of all ports in all the objects
disconnectAllConnectors = function(objList)
	local allConns = {}
	local allPorts = {}
	for i = 1,#objList do
		-- Object and ports move is already done in motion_cb
		-- Disconnect the connectors
		local ports = objList[i].port
		for j = 1,#ports do
			-- Disconnect any connectors
			local conns = ports[j].conn	-- table of connectors connected to this port
			for k = 1,#conns do		-- For every connector check its port table
				table.remove(conns[k].port,tu.inArray(conns[k].port,ports[j]))	-- Remove the port entry from the connector port table
				allConns[#allConns + 1] = conns[k]
			end
			ports[j].conn = {}	-- Delete all the connectors from the port
			allPorts[#allPorts + 1] = ports[j]
		end
	end
	return allConns, allPorts
end

-- Function to get the list of all ports and connectors in objList
getAllPortsAndConnectors = function(objList)
	local allPorts = {}
	local allConns = {}
	for i = 1,#objList do
		-- Object and ports move is already done in motion_cb
		-- Disconnect the connectors
		local ports = objList[i].port
		for j = 1,#ports do
			local conns = ports[j].conn	-- table of connectors connected to this port
			for k = 1,#conns do		-- For every connector check its port table
				allConns[#allConns + 1] = conns[k]
			end
			allPorts[#allPorts + 1] = ports[j]
		end
	end
	return allPorts, allConns
end

-- Function to move a list of objects provided with the given offset offx,offy which are added to the coordinates
-- if offx is not a number or not given then the move is done interactively
-- objList is a list of object structures of the objects to be moved
-- nogroup if true only the objects in the items will be moved not their associated grouped objects
moveObj = function(cnvobj,objList,offx,offy,nogroup)
	if not cnvobj or type(cnvobj) ~= "table" then
		return nil,"Not a valid lua-gl object"
	end
	-- Check whether this is an interactive move or not
	--print("MOVE OBJECT BEGIN")
	local interactive
	if not offx or type(offx) ~= "number" then
		interactive = true
	elseif not offy or type(offy) ~= "number" then
		return nil, "Coordinates not given"
	end
	local rm = cnvobj.rM
	-- Setup undo
	local key = utility.undopre(cnvobj)
	
	local grp
	if nogroup then
		grp = objList
	else
		-- Compile a list of objects by adding objects in the same group as the given objects
		grp = populateGroupMembers(objList)
	end
	if #grp == 0 then
		return nil,"No objects to move"
	end
	
	-- Sort the group elements in ascending order ranking
	table.sort(grp,function(one,two) 
			return one.order < two.order
	end)

	-- Disconnect all the connectors from the objects being moved
	local allConns, allPorts = disconnectAllConnectors(grp)

	if not interactive then
		-- Take care of grid snapping
		offx,offy = cnvobj:snap(offx,offy)
		-- Shift all the objects in the list
		shiftObjList(grp,offx,offy,rm)
		-- Make all the port reconnections
		-- Short and Merge all the connectors that were connected to ports
		CONN.shortAndMergeConnectors(cnvobj,allConns)
		-- Connect ports to any overlapping connector on the port
		CONN.connectOverlapPorts(cnvobj,nil,allPorts)	-- This takes care of splitting the connector segments as well if needed
		-- Check whether this port now overlaps with another port then this connector is shorted to that port as well so 
		PORTS.connectOverlapPorts(cnvobj,allPorts)		
		utility.undopost(cnvobj,key)
		return true
	end
	-- Setup the interactive move operation here
	-- Set refX,refY as the mouse coordinate on the canvas
	local refX,refY = cnvobj:sCoor2dCoor(GUIFW.getMouseOnCanvas(cnvobj))
	local hid	-- ID of the mouse event handlers of this operation
	
	-- Backup the orders of the elements to move and change their orders to display in the front
	local order = cnvobj.drawn.order
	local oldOrder = {}
	for i = 1,#grp do
		oldOrder[i] = grp[i].order
	end
	-- Move the last item in the list to the end. Last item because it is te one with the highest order
	local item = cnvobj.drawn.order[grp[#grp].order]
	table.remove(cnvobj.drawn.order,grp[#grp].order)
	table.insert(cnvobj.drawn.order,item)
	-- Move the rest of the items on the last position
	for i = 1,#grp-1 do
		item = cnvobj.drawn.order[grp[i].order]
		table.remove(cnvobj.drawn.order,grp[i].order)
		table.insert(cnvobj.drawn.order,#cnvobj.drawn.order,item)
	end
	-- Update the order number for all items 
	fixOrder(cnvobj)
	
	local opptr = #cnvobj.op + 1
	
	local function moveEnd()
		-- Disconnect connectors connected to the ports and reconnect any connectors touching the current port positions
		-- Reset the orders back
		for i = 1,#grp do
			local item = cnvobj.drawn.order[grp[i].order]
			table.remove(cnvobj.drawn.order,grp[i].order)
			table.insert(cnvobj.drawn.order,oldOrder[i],item)
		end
		-- Update the order number for all items 
		fixOrder(cnvobj)
		-- Remove the mouse event handlers of this operation
		events.popHandlers(cnvobj,hid)
		-- Make all the port reconnections here
		-- Short and Merge all the connectors that were connected to ports
		CONN.shortAndMergeConnectors(cnvobj,allConns)
		-- Connect ports to any overlapping connector on the port
		CONN.connectOverlapPorts(cnvobj,nil,allPorts)	-- This takes care of splitting the connector segments as well if needed
		-- Check whether this port now overlaps with another port then this connector is shorted to that port as well so 
		PORTS.connectOverlapPorts(cnvobj,allPorts)	
		cnvobj.op[opptr] = nil
		utility.undopost(cnvobj,key)
	end
	
	local op = {}
	cnvobj.op[opptr] = op
	op.mode = "MOVEOBJ"	-- Set the mode to drawing object
	op.finish = moveEnd
	op.coor1 = {x=grp[1].x[1],y=grp[1].y[1]}	-- Initial starting coordinate of the 1st object in the objList to serve as reference of the total movement
	op.ref = {x=refX,y=refY}
	op.objList = grp
	
	-- Mouse button handler to handle interactive move ending (x,y are database coordinates)
	local function buttonH(button,pressed,x,y,status)
		--print("BUTTON_CB execution",button,C.BUTTON1,pressed)
		if button == C.BUTTON1 and pressed == 1 then
			-- End the move
			moveEnd()
		end
	end
	
	local function motionH(x,y,status)
		-- Move all items in the grp 
		--local xo,yo = x,y
		if op.mode == "MOVEOBJ" then
			x,y = cnvobj:snap(x-refX,y-refY)
			local offx,offy = x+op.coor1.x-grp[1].x[1],y+op.coor1.y-grp[1].y[1]
			shiftObjList(grp,offx,offy,rm)
			cnvobj:refresh()
		end
	end	
	hid = events.pushHandlers(cnvobj,buttonH,motionH,"moveObj",op.finish)
	op.motion = motionH
	return opptr
end

-- RESIZING
-- The handles of a shape are the points that resizing drags. Each is {xi,yi}: the handle is at (obj.x[xi],obj.y[yi]),
-- and dragging it changes those coordinates; an index false is the middle of the two first coordinates in that
-- direction, which the handle does not change (the handles in the middle of the sides of a box). A shape module may
-- give its own in OBJ.<shape>.handles; the boxes (rectangles, ellipses, arcs, images) have 8 and lines their 2 ends.
-- Texts have none. An arc's 3rd and 4th points (its start and end) keep their place in the box.
local BOX = {{1,1},{2,1},{2,2},{1,2},{false,1},{2,false},{false,2},{1,false}}
local HANDLES = {
	RECT = BOX, FILLEDRECT = BOX, BLOCKINGRECT = BOX, IMAGE = BOX,
	ELLIPSE = BOX, FILLEDELLIPSE = BOX, ARC = BOX, FILLEDARC = BOX,
	LINE = {{1,1},{2,2}},
}

local function handleSpec(obj)
	return M[obj.shape] and M[obj.shape].handles or HANDLES[obj.shape]
end

-- The handles of the object: an array of {x=,y=} (database coordinates), empty if it cannot be resized
getHandles = function(cnvobj,obj)
	if not cnvobj or type(cnvobj) ~= "table" then
		return nil,"Not a valid lua-gl object"
	end
	local spec = type(obj) == "table" and obj.x and handleSpec(obj)
	local hs = {}
	if not spec then return hs end
	local ox,oy = obj.x,obj.y
	for i = 1,#spec do
		local xi,yi = spec[i][1],spec[i][2]
		hs[i] = {
			x = xi and ox[xi] or floor((ox[1]+ox[2])/2),
			y = yi and oy[yi] or floor((oy[1]+oy[2])/2)
		}
	end
	return hs
end

-- The handle at x,y (database coordinates) of the objects whose handles are shown (cnvobj.handles): obj,index, else
-- nil. A handle is hit within the size of its marker on the screen (viewOptions.handleMarker.size, in pixels)
getHandleFromXY = function(cnvobj,x,y)
	if not cnvobj or type(cnvobj) ~= "table" then
		return nil,"Not a valid lua-gl object"
	end
	local objs = cnvobj.handles
	if not objs or #objs == 0 then return end
	local vp = cnvobj.viewPort
	local zoom = vp and cnvobj.width and cnvobj.width > 0 and (vp.xmax-vp.xmin+1)/cnvobj.width or 1
	local hm = cnvobj.viewOptions.handleMarker
	local d = ((hm and hm.size or 4)+2)*zoom
	for i = #objs,1,-1 do
		local hs = getHandles(cnvobj,objs[i])
		for j = 1,#hs do
			if abs(hs[j].x-x) <= d and abs(hs[j].y-y) <= d then
				return objs[i],j
			end
		end
	end
end

-- The coordinates of obj with its handle h (a spec entry) at x,y: new x and y arrays
local function resized(obj,h,x,y)
	local ox,oy = obj.x,obj.y
	local nx,ny = {},{}
	for i = 1,#ox do
		nx[i],ny[i] = ox[i],oy[i]
	end
	if h[1] then nx[h[1]] = x end
	if h[2] then ny[h[2]] = y end
	if (obj.shape == "ARC" or obj.shape == "FILLEDARC") and #ox >= 4 then
		-- the start and end points keep their place in the box
		for k = 3,4 do
			if ox[2] ~= ox[1] then
				nx[k] = floor(nx[1]+(ox[k]-ox[1])*(nx[2]-nx[1])/(ox[2]-ox[1])+0.5)
			end
			if oy[2] ~= oy[1] then
				ny[k] = floor(ny[1]+(oy[k]-oy[1])*(ny[2]-ny[1])/(oy[2]-oy[1])+0.5)
			end
		end
	end
	return nx,ny
end

-- Put the coordinates in the object (the routing matrix follows a blocking rectangle)
local function setCoords(cnvobj,obj,nx,ny)
	for i = 1,#nx do
		obj.x[i],obj.y[i] = nx[i],ny[i]
	end
	if obj.shape == "BLOCKINGRECT" then
		cnvobj.rM:removeBlockingRectangle(obj)
		cnvobj.rM:addBlockingRectangle(obj,obj.x[1],obj.y[1],obj.x[2],obj.y[2])
	end
end

-- Function to resize an object by moving one of its handles (getHandles gives them; handle is the index) to x,y
-- (snapped to the grid). A shape that would have no size is refused. The object's ports stay where they are.
-- If x is not a number the resizing is interactive: the handle follows the mouse until a click (returns the index of
-- the operation in cnvobj.op; its finish ends it). One undo step either way
resizeObj = function(cnvobj,obj,handle,x,y)
	if not cnvobj or type(cnvobj) ~= "table" then
		return nil,"Not a valid lua-gl object"
	end
	if type(obj) ~= "table" or not tu.inArray(cnvobj.drawn.obj,obj) then
		return nil,"Not an object of the drawing"
	end
	local spec = handleSpec(obj)
	local h = spec and spec[handle]
	if not h then
		return nil,"The object has no handle "..tostring(handle)
	end
	local validate = M[obj.shape].validateCoords
	if type(x) == "number" then
		if type(y) ~= "number" then
			return nil,"Coordinates not given"
		end
		x,y = cnvobj:snap(x,y)
		local nx,ny = resized(obj,h,x,y)
		if validate then
			local ok,msg = validate(cnvobj,nx,ny)
			if not ok then return nil,msg end
		end
		local key = utility.undopre(cnvobj)
		setCoords(cnvobj,obj,nx,ny)
		utility.undopost(cnvobj,key)
		return true
	end
	-- Interactive
	local key = utility.undopre(cnvobj)
	local hid
	local opptr = #cnvobj.op + 1
	local op = {}
	local function resizeEnd()
		events.popHandlers(cnvobj,hid)
		cnvobj.op[opptr] = nil
		utility.undopost(cnvobj,key)
	end
	local function buttonH(button,pressed)
		if button == C.BUTTON1 and pressed == 1 then
			resizeEnd()
		end
	end
	local function motionH(mx,my)
		if op.mode ~= "RESIZEOBJ" then return end
		mx,my = cnvobj:snap(mx,my)
		local nx,ny = resized(obj,h,mx,my)
		-- the shape keeps its last size while the mouse would make it of no size
		if not validate or validate(cnvobj,nx,ny) then
			setCoords(cnvobj,obj,nx,ny)
			cnvobj:refresh()
		end
	end
	cnvobj.op[opptr] = op
	op.mode = "RESIZEOBJ"
	op.finish = resizeEnd
	op.obj = obj
	op.handle = handle
	op.motion = motionH
	hid = events.pushHandlers(cnvobj,buttonH,motionH,"resizeObj",op.finish)
	return opptr
end

-- Function to draw a shape on the canvas
-- shape is the shape that is being drawn: a shape module registered it (LINE, RECT, FILLEDRECT, BLOCKINGRECT, ELLIPSE,
-- FILLEDELLIPSE, ARC, FILLEDARC, TEXT, IMAGE: a rectangle with a picture, see rectangle.lua)
-- coords is the table containing the coordinates of the shape the number of coordinates have to be pts
-- if coords is not a table then this will be an interactive drawing
-- data is an optional parameter which is set to obj.data. This is object handler specific and should be provided as such. The object handler will validate it.
-- attr is an optional parameter to set the visual attribute for the object
-- num is the number associated with the visual attribute. If not given then set to -1. See the section in lua-gl file describing how visual attributes work
drawObj = function(cnvobj,shape,coords,data,attr,num)
	if not cnvobj or type(cnvobj) ~= "table" then
		return nil,"Not a valid lua-gl object"
	end
	if not M[shape] then
		return nil,"Shape not available"
	end
	num = num or -1
	if M[shape].validateData then
		local stat,msg = M[shape].validateData(data)
		if not stat then
			return nil,msg
		end
	end
	if attr then
		local stat,msg = utility.validateVisualAttr(attr)
		if not stat then
			return nil,msg
		end
	end
	-- pts is the number of pts of the shape
	local pts = M[shape].pts
	-- Check whether this is an interactive move or not
	local interactive
	if type(coords) ~= "table" then
		interactive = true
	end

	local objs = cnvobj.drawn.obj	-- All drawn objects data structure
	local rm = cnvobj.rM

	if not interactive then
		-- Validate the coords table
		local x,y = {},{}
		for i = 1,pts do
			if type(coords[i]) ~= "table" or type(coords[i].x) ~= "number" or type(coords[i].y) ~= "number" then
				return nil, "Coordinates not given"
			end
			-- Take care of coordinate snapping
			x[i],y[i] = cnvobj:snap(coords[i].x,coords[i].y)
		end
		local stat,msg = M[shape].validateCoords(cnvobj,x,y)
		if not stat then
			return nil,msg
		end
		-- Setup undo
		local key = utility.undopre(cnvobj)
		-- Draw the object by adding it to the data structures
		local t = {}
		t.id = "O"..tostring(objs.ids + 1)
		t.shape = shape
		t.x = x
		t.y = y
		t.data = data
		t.group = nil
		t.order = #cnvobj.drawn.order + 1
		t.port = {}
		objs[#objs + 1] = t
		if attr then
			setObjVisualAttr(cnvobj,t,attr,num)
		end
		objs.ids = objs.ids + 1
		-- Add the object to be drawn in the order array
		cnvobj.drawn.order[#cnvobj.drawn.order + 1] = {
			type = "object",
			item = objs[#objs]
		}
		-- If blocking rectangle then add to routing matrix
		if shape == "BLOCKINGRECT" then
			rm:addBlockingRectangle(t,t.x[1],t.y[1],t.x[2],t.y[2])
		end		
		utility.undopost(cnvobj,key)
		return t
	end
	-- Setup the interactive draw

	-- Setup undo
	local key = utility.undopre(cnvobj)
	local hid	-- ID of the mouse event handlers of this operation
	
	local opptr
	-- Function to end the interactive drawing mode
	local function drawEnd()
		--print("drawEnd called")
		-- End the drawing
		-- Check if this is a zero dimension object then do not add anything
		local t = objs[cnvobj.op[opptr].index]
		-- Check if coordinates are valid
		local stat,msg = M[shape].validateCoords(cnvobj,t.x,t.y)
		if not stat then
			-- Coordinates not valid
			-- Remove object from the object and the order arrays
			table.remove(cnvobj.drawn.order,t.order)
			fixOrder(cnvobj)
			table.remove(objs,cnvobj.op[opptr].index)
		else
			-- If blocking rectangle then add to routing matrix
			if shape == "BLOCKINGRECT" then
				rm:addBlockingRectangle(t,t.x[1],t.y[1],t.x[2],t.y[2])
			end		
		end
		cnvobj.op[opptr] = nil
		events.popHandlers(cnvobj,hid)
		cnvobj:refresh()
		utility.undopost(cnvobj,key)
	end
	
	-- Object drawing methodology
	-- Object drawing starts at the coordinate the mouse is at the moment
	-- When mouse is clicked then the object drawing can end if the object module allows
	
	-- Set refX,refY as the mouse coordinate on the canvas
	local refX,refY = cnvobj:snap(cnvobj:sCoor2dCoor(GUIFW.getMouseOnCanvas(cnvobj)))
	
	-- Start the drawing
	local op = {}
	cnvobj.op[#cnvobj.op + 1] = op
	opptr = #cnvobj.op
	op.mode = "DRAWOBJ"	-- Set the mode to drawing object
	op.obj = shape
	op.finish = drawEnd
	op.order = #cnvobj.drawn.order + 1
	op.index = #objs + 1
	op.cindex = 2	-- this is the index in the x and y arrays where the next x,y coordinates will be placed
	local t = {}
	t.id = "O"..tostring(objs.ids + 1)
	t.shape = shape
	t.x,t.y = M[shape].initObj(refX,refY)	-- create the initial x and y coordinate array from the refX,refY starting coordinate
	t.group = nil
	t.data = data
	t.order = #cnvobj.drawn.order + 1
	t.port = {}
	objs[#objs + 1] = t
	if attr then
		setObjVisualAttr(cnvobj,t,attr,num)
	end
	objs.ids = objs.ids + 1
	-- Add the object to be drawn in the order array
	cnvobj.drawn.order[op.order] = {
		type = "object",
		item = t
	}
	-- Mouse button handler to handle object drawing (x,y are database coordinates)
	local function buttonH(button,pressed,x,y,status)
		x,y = cnvobj:snap(x,y)
		
		if button == C.BUTTON1 and pressed == 1 then
			if opptr and cnvobj.op[opptr].mode == "DRAWOBJ" then
				local x,y = objs[cnvobj.op[opptr].index].x,objs[cnvobj.op[opptr].index].y
				if M[shape].endDraw(x,y) then	-- Check if the object allows drawing to end otherwise continue drawing, this allows for dynamic shape modules
					drawEnd()
				else
					cnvobj.op[opptr].cindex = #x + 1
				end
			end
		end
	end
	
	local function motionH(x,y,status)
		if opptr and cnvobj.op[opptr].mode == "DRAWOBJ" then
			x,y = cnvobj:snap(x,y)
			local cindex = cnvobj.op[opptr].cindex
			objs[#objs].x[cindex] = x
			objs[#objs].y[cindex] = y
			cnvobj:refresh()
		end
	end    
	hid = events.pushHandlers(cnvobj,buttonH,motionH,"drawObj",op.finish)
	op.motion = motionH
	-- A single point shape is complete right away. This has to be after the handlers are set up since drawEnd removes them
	if pts == 1 then
		drawEnd()
	end
	return opptr
end	-- end drawObj function

-- Function to return the list of nodes from where each connector needs to be routed to a particular port when an object is dragged. If the segment connected to the port exists in segList then that node is not added to be routed
-- segList is a list of structures like this:
--[[
{
	conn = <connector structure>,	-- Connector structure to whom this segment belongs to 
	seg = <integer>					-- segment index of the connector
}
]]
-- objList is a list of objects
generateRoutingStartNodes = function(cnvobj,objList,segList)
	-- For all the connectors that would be affected create a list of starting points from where each connector would be routed from
	segList = segList or {}
	local connSrc = {}	-- To store the x,y coordinate for each connector (for a particular port of an object) from which rerouting has to be applied and also store the segments that need to be removed
	local delSegs = {}	-- To accumulate all segments to delete stored in connSrc so that they are not duplicated
	for i = 1,#objList do	-- For every object in the group that is moving
		connSrc[objList[i]] = {}	-- New table for this object
		local portT = objList[i].port	-- The port table of the object
		for j = 1,#portT do		-- check every port for the object
			connSrc[objList[i]][portT[j]] = {}	-- Each port can have multiple connectors that may need routing
			local conn = portT[j].conn	-- Connector table of the port
			local enx,eny = portT[j].x,portT[j].y	-- This will be the end point where the segments connect to
			-- Check if there are other ports here
			local prts = PORTS.getPortFromXY(cnvobj,enx,eny)
			found = false		-- if true then all ports at this point are in the list of items to drag
			for l = 1,#prts do
				found = true
				if not tu.inArray(objList,prts[l].obj) then	-- Not all ports are in the list of items to drag so x,y can be used
					found = false
					break
				end
			end
			if #prts == 1 or (#prts > 1 and found) then
				-- Only this port here or More ports at this point and all of them are moving so we need to find the connector routing points
				for k = 1,#conn do		-- for all connectors connected to this port of this object
					-- Find the 1st junction or if none the starting point of the connector
					local segTable = conn[k].segments
					local x,y = enx,eny
					local jT = conn[k].junction
					local found,segDragging	-- segDragging if true means that the segment of conn[k] connected to portT[j] is in segList so this connector routing to the port should not be done and it is skipped from adding to connSrc
					local checkedSegs = {}		-- Array to store segments already traversed to prevent traversing them again
					local checkedSegsCount = 0
					local prex,prey
					while not found do
						-- Check if a junction exists on x,y
						for l = 1,#jT do
							if jT[l].x == x and jT[l].y == y then
								found = true
								break
							end
						end
						if found then break end
						-- Find a segment whose one end is on x,y if none found this is the other end of the connector and would be the starting point for the connector routing
						found = true
						for l = 1,#segTable do
							if not tu.inArray(checkedSegs,segTable[l]) then
								-- This segment is not traversed
								if segTable[l].end_x == x and segTable[l].end_y == y then
									found = false
									x,y = segTable[l].start_x,segTable[l].start_y	-- Set x,y to the other end to traverse this segment
									checkedSegsCount = checkedSegsCount + 1
									checkedSegs[checkedSegsCount] = segTable[l]		-- add it to the segments traversed
									-- Check if this segment exists in segList
									for m = 1,#segList do
										if segList[m].conn == conn[k] and l == segList[m].seg then
											segDragging = true
											found = true
											if checkedSegsCount > 2 then
												-- For the segment that is being dragged if it is the 1st or second then don't include the routing since the segment drag will include these segments to drag together, if it is after second segment then the routing has to be done from prex and prey since that will be used as a dragNode in the segment drag as well
												x,y = prex,prey
											end
											break
										end
									end
									prex,prey = segTable[l].end_x,segTable[l].end_y
									break
								elseif segTable[l].start_x == x and segTable[l].start_y == y then
									found = false
									x,y = segTable[l].end_x,segTable[l].end_y
									checkedSegsCount = checkedSegsCount + 1
									checkedSegs[checkedSegsCount] = segTable[l]		-- add it to the segments traversed
									-- Check if this segment exists in segList
									for m = 1,#segList do
										if segList[m].conn == conn[k] and l == segList[m].seg then
											segDragging = true
											found = true
											if checkedSegsCount > 2 then
												-- For the segment that is being dragged if it is the 1st or second then don't include the routing since the segment drag will include these segments to drag together, if it is after second segment then the routing has to be done from prex and prey since that will be used as a dragNode in the segment drag as well
												x,y = prex,prey
											end
											break
										end
									end
									prex,prey = segTable[l].start_x,segTable[l].start_y
									break
								end		-- if segTable[l].end_x == x and segTable[l].end_y == y ends here
							end		-- if not tu.inArray(checkedSegs,segTable[l]) ends here
						end		-- for l (segTable) ends here
					end		-- while not found ends here
					-- Remove the segments that are already added to delSegs
					for m = checkedSegsCount,1,-1 do
						if tu.inArray(delSegs,checkedSegs[m]) then
							table.remove(checkedSegs,m)
						else
							delSegs[#delSegs + 1] = checkedSegs[m]
						end
					end
					if not segDragging then	-- if segDragging then the segment of this connector connected to portT[j] or a subsequent segment
						-- Check if x,y is a port on another object being dragged
						local prts = PORTS.getPortFromXY(cnvobj,x,y)
						found = false		-- if true then all ports at this point are in the list of items to drag
						for l = 1,#prts do
							found = true
							if not tu.inArray(objList,prts[l].obj) then	-- Not all ports are in the list of items to drag so x,y can be used
								found = false
								break
							end
						end
						if found then
							connSrc[objList[i]][portT[j]][conn[k].id] = {coor=prts[1],segs=checkedSegs}	-- To make the routing point linked to the port
						else
							connSrc[objList[i]][portT[j]][conn[k].id] = {coor={x=x,y=y},segs=checkedSegs}		-- Source point to use for routing of the connector
						end
					else	-- if not segDragging else
						if checkedSegsCount > 2 then
							-- Remove the last 2 segments in checkedSegs
							table.remove(checkedSegs)
							table.remove(checkedSegs)
							connSrc[objList[i]][portT[j]][conn[k].id] = {coor={x=x,y=y},segs=checkedSegs}		-- Source point to use for routing of the connector
						end
					end		-- if not segDragging ends
				end		-- For k (connector table) ends here
			else	-- -- if #prts > 1 and found then else
				-- More ports here and not all of them are moving
				-- So routing point will be here for the connector connecting this port to one of the other ports
				local found
				for k = 1,#prts do
					for m = 1,#prts[k].conn do
						if tu.inArray(conn,prts[k].conn[m]) then
							connSrc[objList[i]][portT[j]][prts[k].conn[m].id] = {coor={x=enx,y=eny},segs={}}
							found = true
							break
						end
					end
					if found then break end
				end
			end		-- if #prts > 1 and found then ends
		end		-- For j (port table) ends here
	end		-- for i (group) ends here	
	return connSrc
end

-- Function to regenerate the connector to the ports after an object is moved based on the coordinates present in connSrc
-- connSrc is the data structure generated by generateRoutingStartNodes
function regenConn(cnvobj,rm,objList,connSrc,rtr,js)
	-- Now redo the connectors
	local delSegs = {}			-- To accumulate all segments to that were added to the connector so that repeated segments are not added
	--[[
	local stat,dump = utility.checkRM(cnvobj,true)
	if not stat then
		print("ROUTING MATRIX ERROR AT regenConn BEGIN: ",dump)
		error()
	end
	]]
	for i = 1,#objList do
		local portT = objList[i].port
		for j = 1,#portT do
			local conn = portT[j].conn
			for k = 1,#conn do
				delSegs[conn[k]] = delSegs[conn[k]] or {}	-- Maintain separate lists for each connector
				local cS = connSrc[objList[i]][portT[j]][conn[k].id]
				if cS then
					local segsToRemove = cS.segs
					-- Remove the previously geenrated segments
					for l = 1,#segsToRemove do
						local ind = tu.inArray(conn[k].segments,segsToRemove[l])
						if not ind then
							local s = segsToRemove[l]
							LOG.get(cnvobj):error(function()
								local function segStr(sg) return tostring(sg.start_x)..","..tostring(sg.start_y).."-"..tostring(sg.end_x)..","..tostring(sg.end_y) end
								local t = {}
								for m = 1,#conn[k].segments do t[m] = segStr(conn[k].segments[m]) end
								local holder = "none"
								for m = 1,#cnvobj.drawn.conn do
									if tu.inArray(cnvobj.drawn.conn[m].segments,s) then holder = cnvobj.drawn.conn[m].id end
								end
								return "regenConn: segment "..segStr(s).." generated for object "..tostring(objList[i].id).." port "..tostring(portT[j].id)..
									" is no longer in connector "..tostring(conn[k].id).." (connector in the drawing: "..tostring(tu.inArray(cnvobj.drawn.conn,conn[k]) and "yes" or "no")..
									", segment now in connector: "..holder.."). Connector segments: "..table.concat(t,"  ")
							end)
							error("regenConn: a segment generated for connector "..tostring(conn[k].id).." is no longer in it (see the log)",0)
						end
						rm:removeSegment(segsToRemove[l])
						table.remove(conn[k].segments,ind)
					end
					-- Regenerate the connector segments here
					-- Add the new segments into checkedSegs for this connector for next time
					local newsegs = {}
					-- Check if source and destination points already exist on the connector
					local connSegs = conn[k].segments
					local stfound,enfound
					for m = 1,#connSegs do
						if connSegs[m].start_x == cS.coor.x and connSegs[m].start_y == cS.coor.y then
							stfound = true
						end
						if connSegs[m].end_x == cS.coor.x and connSegs[m].end_y == cS.coor.y then
							stfound = true
						end
						if connSegs[m].start_x == portT[j].x and connSegs[m].start_y == portT[j].y then
							enfound = true
						end
						if connSegs[m].end_x == portT[j].x and connSegs[m].end_y == portT[j].y then
							enfound = true
						end	
						if enfound and stfound then
							break
						end
					end
					if not enfound or not stfound then
						router.generateSegments(cnvobj,cS.coor.x,cS.coor.y,portT[j].x,portT[j].y,newsegs,rtr,js)
					end
					-- Remove the segments that are already added to delSegs
					for m = #newsegs,1,-1 do
						if tu.inArray(delSegs[conn[k]],newsegs[m],function(v1,v2)
							return v1.start_x == v2.start_x and v1.start_y == v2.start_y and v1.end_x == v2.end_x and v1.end_y == v2.end_y
						  end) then
							rm:removeSegment(newsegs[m])
							table.remove(newsegs,m)
						else
							delSegs[conn[k]][#delSegs[conn[k]] + 1] = newsegs[m]
							-- Add the segment to conn[k] segments
							connSegs[#connSegs + 1] = newsegs[m]
						end
					end
					cS.segs = newsegs
				end		-- if cS then ends here
			end		-- for k = 1,#conn do ends here
		end		-- for j = 1,#portT do ends here
	end		-- for i = 1,#objList do ends here
	--[[
	stat,dump = utility.checkRM(cnvobj,true)
	if not stat then
		print("ROUTING MATRIX ERROR AT regenConn END: ",dump)
		error()
	end
	]]
	return true
end

-- Function to drag objects (dragging implies connector connections are maintained)
-- objList is a list of object structures of the objects to be dragged
-- if offx is not a number or not given then the move is done interactively
-- dragRouter is the routing function to be using during dragging	-- only used if offx and offy are not given since then it will be interactive - default is cnvobj.options[0]
-- finalRouter is the routing function to be used after the drag has ended to finally route all the connectors - default is cnvobj.options.router[9]
-- jsFinal = jumpSeg parameter to be given to generateSegments functions to be used with the routing function (finalRouter) after drag has ended, default = 1
-- jsDrag = jumpSeg parameter to be given to generateSegments functions to be used with the routing function (dragRouter) durin drag operation, default = 1
-- jumpSeg parameter documentation says:
-- jumpSeg indicates whether to generate a jumping segment or not and if to set its attributes
--	= 1 generate jumping Segment and set its visual attribute to the default jumping segment visual attribute from the visualProp table
-- 	= 2 generate jumping segment but don't set any special attribute
--  = false or nil then do not generate jumping segment
-- nogroup if true only the objects in the items will be moved not their associated grouped objects
dragObj = function(cnvobj,objList,offx,offy,dragRouter,jsDrag,finalRouter,jsFinal,nogroup)
	if not cnvobj or type(cnvobj) ~= "table" then
		return nil,"Not a valid lua-gl object"
	end
	-- Check whether this is an interactive move or not
	local interactive
	if not offx or type(offx) ~= "number" then
		interactive = true
	elseif not offy or type(offy) ~= "number" then
		return nil, "Coordinates not given"
	end
	
	finalRouter = finalRouter or cnvobj.options.router[9]
	jsFinal = jsFinal or 1
	
	dragRouter = dragRouter or cnvobj.options.router[0]
	jsDrag = jsDrag or 2
	
	local rm = cnvobj.rM
	
	local grp
	if nogroup then
		grp = objList
	else
		-- Collect all the objects that need to be dragged together by checking group memberships
		grp = populateGroupMembers(objList)
	end
	if #grp == 0 then
		return nil,"No objects to drag"
	end
	-- Setup undo
	local key = utility.undopre(cnvobj)
	
	-- Sort the group elements in ascending order ranking
	table.sort(grp,function(one,two) 
			return one.order < two.order
	end)

	local p = print
	local n = next
	
	-- For all the connectors that would be affected create a list of starting points from where each connector would be routed from
	local connSrc = generateRoutingStartNodes(cnvobj,grp)
		
	if not interactive then
		-- Take care of grid snapping
		offx,offy = cnvobj:snap(offx,offy)
		shiftObjList(grp,offx,offy,rm)
		local allPorts,allConns = getAllPortsAndConnectors(grp)
		-- Regenerate the segments according to the coordinates calculated in connSrc
		regenConn(cnvobj,rm,grp,connSrc,finalRouter,jsFinal)
		-- Short and Merge all the connectors that were connected to ports
		CONN.shortAndMergeConnectors(cnvobj,allConns)
		-- Check whether after drag the ports are touching other connectors then those get connected to the port
		CONN.connectOverlapPorts(cnvobj,nil,allPorts)	-- This takes care of splitting the connector segments as well if needed
		-- Check whether this port now overlaps with another port then this connector is shorted to that port as well so 
		PORTS.connectOverlapPorts(cnvobj,allPorts)
		utility.undopost(cnvobj,key)
		return true
	end
	-- Setup the interactive move operation here
	-- Set refX,refY as the mouse coordinate on the canvas equivalent to database coordinates
	local refX,refY = cnvobj:sCoor2dCoor(GUIFW.getMouseOnCanvas(cnvobj))
	local hid	-- ID of the mouse event handlers of this operation
	-- Backup the orders of the elements to move and change their orders to display in the front
	local order = cnvobj.drawn.order
	local oldOrder = {}
	for i = 1,#grp do
		oldOrder[i] = grp[i].order
	end
	-- Move the last item in the list to the end. Last item because it is te one with the highest order
	local item = cnvobj.drawn.order[grp[#grp].order]
	table.remove(cnvobj.drawn.order,grp[#grp].order)
	table.insert(cnvobj.drawn.order,item)
	-- Move the rest of the items on the last position
	for i = 1,#grp-1 do
		item = cnvobj.drawn.order[grp[i].order]
		table.remove(cnvobj.drawn.order,grp[i].order)
		table.insert(cnvobj.drawn.order,#cnvobj.drawn.order,item)
	end
	-- Update the order number for all items 
	fixOrder(cnvobj)
	
	local opptr = #cnvobj.op + 1
		
	local function dragEnd()
		local log = LOG.get(cnvobj)
		log:debug("dragObj#%s end: final routing",tostring(hid))
		-- End the drag at this point
		-- Regenerate the segments according to the coordinates calculated in connSrc
		regenConn(cnvobj,rm,grp,connSrc,finalRouter,jsFinal)
		-- Reset the orders back
		for i = 1,#grp do
			local item = cnvobj.drawn.order[grp[i].order]
			table.remove(cnvobj.drawn.order,grp[i].order)
			table.insert(cnvobj.drawn.order,oldOrder[i],item)
		end
		-- Update the order number for all items 
		fixOrder(cnvobj)
		local stat,dump = utility.checkRM(cnvobj,true)
		if not stat then
			print("ROUTING MATRIX ERROR AT dragEnd BEGIN: ",dump)
			error()
		end
		-- Remove the mouse event handlers of this operation
		events.popHandlers(cnvobj,hid)
		log:debug("dragObj#%s end: short and merge connectors",tostring(hid))
		-- Get all the ports that were dragged
		local allPorts,allConns = getAllPortsAndConnectors(grp)
		-- Short and Merge all the connectors that were connected to ports
		CONN.shortAndMergeConnectors(cnvobj,allConns)
		stat,dump = utility.checkRM(cnvobj,true)
		if not stat then
			print("ROUTING MATRIX ERROR AT dragEnd after Short and Merge: ",dump)
			error()
		end
		-- Check whether after drag the ports are touching other connectors then those get connected to the port
		CONN.connectOverlapPorts(cnvobj)--,nil,allPorts)	-- This takes care of splitting the connector segments as well if needed
		stat,dump = utility.checkRM(cnvobj,true)
		if not stat then
			print("ROUTING MATRIX ERROR AT dragEnd after CONN.connectOverlapPorts: ",dump)
			error()
		end
		-- Check whether this port now overlaps with another port then this connector is shorted to that port as well so 
		PORTS.connectOverlapPorts(cnvobj,allPorts)
		stat,dump = utility.checkRM(cnvobj,true)
		if not stat then
			print("ROUTING MATRIX ERROR AT dragEnd after PORTS.connectOverlapPorts: ",dump)
			error()
		end
		-- Reset mode
		cnvobj.op[opptr] = nil
		utility.undopost(cnvobj,key)
		cnvobj:refresh()
	end
	
	local op = {}
	cnvobj.op[opptr] = op
	op.mode = "DRAGOBJ"
	op.grp = grp
	op.oldOrder = oldOrder
	op.coor1 = {x=grp[1].x[1],y=grp[1].y[1]}
	op.ref = {x=refX,y=refY}
	op.finish = dragEnd
	op.objList = grp
	
	-- Mouse button handler to handle object dragging (x,y are database coordinates)
	local function buttonH(button,pressed,x,y,status)
		--print("DRAG button_Cb")
		if button == C.BUTTON1 and pressed == 1 then
			--print("Drag end")
			dragEnd()
		end
	end
	
	-- Mouse motion handler to handle object dragging (x,y are database coordinates)
	local function motionH(x,y,status)
		-- Move all items in the grp 
		--local xo,yo = x,y
		x,y = cnvobj:snap(x-refX,y-refY)
		local offx,offy = x+op.coor1.x-grp[1].x[1],y+op.coor1.y-grp[1].y[1]
		shiftObjList(grp,offx,offy,rm)
		-- Regenerate the segments according to the coordinates calculated in connSrc
		regenConn(cnvobj,rm,grp,connSrc,dragRouter,jsDrag)
		cnvobj:refresh()
	end
	hid = events.pushHandlers(cnvobj,buttonH,motionH,"dragObj",op.finish)
	LOG.get(cnvobj):info(function()
		local t = {}
		for i = 1,#grp do t[i] = tostring(grp[i].id) end
		return "dragObj#"..tostring(hid).." objects "..table.concat(t,",").." from "..tostring(refX)..","..tostring(refY)
	end)
	op.motion = motionH
	return opptr
end