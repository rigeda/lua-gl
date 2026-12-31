
local setmetatable = setmetatable
local type = type
local insert = table.insert
local remove = table.remove
local pairs = pairs
local min = math.min
local max = math.max
local abs = math.abs
local floor = math.floor
local rep = string.rep
local next = next
local concat = table.concat

local tu = require("tableUtils")
local coorc = require("lua-gl.CoordinateCalc")
local GUIFW = require("lua-gl.guifw")

local print = print

local M = {}
package.loaded[...] = M
if setfenv and type(setfenv) == "function" then
	setfenv(1,M)	-- Lua 5.1
else
	_ENV = M		-- Lua 5.2+
end

local function fillLimits(rm,x,y)
	if x < rm.minX then
		rm.minX = x
	elseif x > rm.maxX then
		rm.maxX = x
	end
	if y < rm.minY then
		rm.minY = y
	elseif y > rm.maxY then
		rm.maxY = y
	end
end

-- The size of a bucket of the blocking rectangle index (in coordinate units)
local BUCKET = 64

-- Whether the blocking rectangle v stops the step x1,y1 to x2,y2 (isDst: x2,y2 is the final destination)
local function blockedBy(v,x1,y1,x2,y2,isDst)
	-- doIntersect (p1,q1 the rectangle edge, p2,q2 the step):
	-- Returns 5 if they intersect
	-- Returns 1 if p2 lies on p1 q1
	-- Returns 2 if q2 lies on p1 q1
	-- Returns 3 if p1 lies on p2 q2 
	-- Returns 4 if q1 lies on p2 q2
	-- Returns false if no intersection
	-- 3,4,5 are not allowed i.e. crossing the blk segment (5), blk segment end lies on the step line (3,4)
	-- 1: the step starts on the edge (p2 is the source, already allowed): the other checks still apply
	-- 2: stepping on the edge is allowed only to connect there: the final destination
	local doIntersect = coorc.doIntersect
	local r = doIntersect(v.x1,v.y1,v.x1,v.y2,x1,y1,x2,y2)
	if r and (r > 2 or (r == 2 and not isDst)) then return true end
	r = doIntersect(v.x1,v.y1,v.x2,v.y1,x1,y1,x2,y2)
	if r and (r > 2 or (r == 2 and not isDst)) then return true end
	r = doIntersect(v.x1,v.y2,v.x2,v.y2,x1,y1,x2,y2)
	if r and (r > 2 or (r == 2 and not isDst)) then return true end
	r = doIntersect(v.x2,v.y1,v.x2,v.y2,x1,y1,x2,y2)
	if r and (r > 2 or (r == 2 and not isDst)) then return true end
	return false
end

-- Make the index validStep uses to find the items near a step: the segment end points (ends[x][y]), the spans of
-- the vertical segments on each x (vx[x] = {lo,hi,lo,hi...}) and horizontal ones on each y (hy[y]), and the
-- blocking rectangles in each bucket they touch (blk[bx][by] = {rect...}, a bucket is BUCKET units square) and all
-- of them (blkList). Any change to the matrix drops it (rm.idx = nil).
local function buildIndex(rm)
	local ends,vx,hy,blk,blkList = {},{},{},{},{}
	local function addEnd(x,y)
		local e = ends[x]
		if not e then
			e = {}
			ends[x] = e
		end
		e[y] = true
	end
	local function addSpan(t,k,a,b)
		local l = t[k]
		if not l then
			l = {}
			t[k] = l
		end
		l[#l+1] = min(a,b)
		l[#l+1] = max(a,b)
	end
	for _,v in pairs(rm.vsegs) do
		addSpan(vx,v.x1,v.y1,v.y2)
		addEnd(v.x1,v.y1)
		addEnd(v.x1,v.y2)
	end
	for _,v in pairs(rm.hsegs) do
		addSpan(hy,v.y1,v.x1,v.x2)
		addEnd(v.x1,v.y1)
		addEnd(v.x2,v.y1)
	end
	for _,v in pairs(rm.blksegs) do
		blkList[#blkList+1] = v
		for bx = floor(min(v.x1,v.x2)/BUCKET),floor(max(v.x1,v.x2)/BUCKET) do
			local col = blk[bx]
			if not col then
				col = {}
				blk[bx] = col
			end
			for by = floor(min(v.y1,v.y2)/BUCKET),floor(max(v.y1,v.y2)/BUCKET) do
				local cell = col[by]
				if not cell then
					cell = {}
					col[by] = cell
				end
				cell[#cell+1] = v
			end
		end
	end
	rm.idx = {ends = ends,vx = vx,hy = hy,blk = blk,blkList = blkList}
	return rm.idx
end

-- routing matrix metatable
local rmMeta = {
	__index = {
		addSegment = function(rm,key,x1,y1,x2,y2)	-- key can be anything to index the router segment. In lua-gl it is actually the segment table itself.
			if y1 == y2 then
				-- This segment is horizontal
				rm.hsegs[key] ={x1 = x1,x2=x2,y1=y1,y2=y2}
			elseif x1 == x2 then
				-- This segment is vertical
				rm.vsegs[key] ={x1 = x1,x2=x2,y1=y1,y2=y2}
			end
			rm.idx = nil
			fillLimits(rm,x1,y1)
			fillLimits(rm,x2,y2)
			return true
		end,
		removeSegment = function(rm,key)
			rm.hsegs[key] = nil
			rm.vsegs[key] = nil
			rm.idx = nil
			return true
		end,
		getSegment = function(rm,key)	-- Returns the copy of the structure stored in the outing matrix fot the given key
			if rm.hsegs[key] then
				return {
					x1 = rm.hsegs[key].x1, 
					y1 = rm.hsegs[key].y1, 
					x2 = rm.hsegs[key].x2, 
					y2 = rm.hsegs[key].y2
				}
			elseif rm.vsegs[key] then
				return {
					x1 = rm.vsegs[key].x1, 
					y1 = rm.vsegs[key].y1, 
					x2 = rm.vsegs[key].x2, 
					y2 = rm.vsegs[key].y2
				}
			end
			return nil
		end,
		addBlockingRectangle = function(rm,key,x1,y1,x2,y2)
			rm.blksegs[key] = {x1=x1,y1=y1,x2=x2,y2=y2}
			rm.idx = nil
			fillLimits(rm,x1,y1)
			fillLimits(rm,x2,y2)
			return true
		end,
		removeBlockingRectangle = function(rm,key)
			rm.blksegs[key] = nil
			rm.idx = nil
		end,
		getBlockingRectangle = function(rm,key)
			if rm.blksegs[key] then
				return {
					x1 = rm.blksegs[key].x1, 
					y1 = rm.blksegs[key].y1, 
					x2 = rm.blksegs[key].x2, 
					y2 = rm.blksegs[key].y2
				}
			end
			return nil
		end,
		addPort = function(rm,key,x,y)
			if not rm.ports[x] then
				rm.ports[x] = {}
			end
			if not rm.ports[x][y] then
				rm.ports[x][y] = 0
			end
			rm.ports[key] = {x=x,y=y}
			rm.ports[x][y] = rm.ports[x][y] + 1
			fillLimits(rm,x,y)
			return true
		end,
		removePort = function(rm,key)
			local x,y = rm.ports[key].x,rm.ports[key].y
			rm.ports[key] = nil
			rm.ports[x][y] = rm.ports[x][y] - 1
			if rm.ports[x][y] == 0 then
				rm.ports[x][y] = nil
			end
			return true
		end,
		validStep = function(rm,x1,y1,x2,y2,dstX,dstY)
			-- Function to check whether a step from x1,y1 to x2,y2 is allowed. 
			-- dstX and dstY is the final destination
			-- The rules in order are as follows:
			--[[
				# Check whether we are crossing a blocking segment, stepping on it or none. Crossing a blocking segment is not allowed. Stepping on it is allowed only to end there (the final destination: a route may connect at the edge), and a route may start on it.
				# Check if this is a horizontal move then it should not be overlapping any horizontal segment
				# Check if this is a vertical move then it should not be overlapping any vertical segment
				# Check if x2,y2 is a port and x2==dstX and y2=dstY. x2,y2 can only be a port if it is the destination and not crossing a blocking segment
				# Check if stepping on segment end points. If it is not the destination then it is not allowed.
			]]
			-- Only the items near the step are checked: the index (made again after the matrix changes) finds them
			local idx = rm.idx or buildIndex(rm)
			local isDst = x2 == dstX and y2 == dstY
			-- The blocking rectangles in the buckets the step touches (all of them for a step over many buckets)
			local bx1,bx2 = floor(min(x1,x2)/BUCKET),floor(max(x1,x2)/BUCKET)
			local by1,by2 = floor(min(y1,y2)/BUCKET),floor(max(y1,y2)/BUCKET)
			if (bx2-bx1+1)*(by2-by1+1) > 16 then
				local list = idx.blkList
				for i = 1,#list do
					if blockedBy(list[i],x1,y1,x2,y2,isDst) then
						return false
					end
				end
			else
				local blk = idx.blk
				for bx = bx1,bx2 do
					local col = blk[bx]
					if col then
						for by = by1,by2 do
							local cell = col[by]
							if cell then
								for i = 1,#cell do
									if blockedBy(cell[i],x1,y1,x2,y2,isDst) then
										return false
									end
								end
							end
						end
					end
				end
			end
			-- The segments on the line of the step: a move may not go along a segment
			if x1 == x2 then
				local l = idx.vx[x1]
				if l then
					for i = 1,#l,2 do
						local lo,hi = l[i],l[i+1]
						if (y2 > lo and y2 < hi) or (y1 > lo and y1 < hi) then
							-- cannot do vertical move on a vertical segment
							return false
						end
					end
				end
			end
			if y1 == y2 then
				local l = idx.hy[y1]
				if l then
					for i = 1,#l,2 do
						local lo,hi = l[i],l[i+1]
						if (x2 > lo and x2 < hi) or (x1 > lo and x1 < hi) then
							-- cannot do horizontal move on a horizontal segment
							return false
						end
					end
				end
			end
			-- stepping on a segment end point or a port (only allowed if that is the destination)
			local e = idx.ends[x2]
			if e and e[y2] then
				return isDst
			end
			if rm.ports[x2] and rm.ports[x2][y2] then
				return isDst
			end
			return true	-- step is allowed
		end,
	}
}

-- Function to generate and return a new routing Matrix
function newRoutingMatrix(cnvobj)
	if not cnvobj or type(cnvobj) ~= "table" then
		return nil,"Not a valid lua-gl object"
	end
	
	local rm = {
		cnvobj = cnvobj,
		minX = 0,
		maxX = 0,
		minY = 0,
		maxY = 0,
		hsegs = {},		-- To store horizontal segments
		vsegs = {},		-- To store vertical segments
		blksegs = {},	-- To store blocking segments
		ports = {}		-- To store the ports
	}	-- routing Matrix table
	setmetatable(rm,rmMeta)
	return rm
end

-- Routing functions for different modes
-- Fully Manual. A single segment is made from source to destination irrespective of routing matrix
-- use noRoute function below with jumpSeg=2 in generateSegments
function noRoute()
	return ""
end

-- Fully Manual orthogonal. Segments can only be vertical or horizontal. From source to destination whichever is longer of the 2 would be returned
-- FOr the above use this function with jumpSegs = nil
function orthoRoute(rM,srcX,srcY,destX,destY,stepX,stepY)
	if abs(srcX-destX) > abs(srcY-destY) then
		-- Create a horizontal path
		if srcX > destX then
			return rep("L",(srcX-destX)/stepX)
		else
			return rep("R",(destX-srcX)/stepX)
		end
	else
		-- Create a vertical path
		if srcY > destY then
			return rep("U",(srcY-destY)/stepY)
		else
			return rep("D",(destY-srcY)/stepY)
		end
	end
end

-- Manual orthogonal with routing matrix guidance?
function orthoRouteRM(rM,srcX,srcY,destX,destY,stepX,stepY,minX,minY,maxX,maxY)
	local xmul,ymul,cX,cY
	if srcX > destX then
		xmul = 1
		cX = "L"
	else
		xmul = -1
		cX = "R"
	end
	if srcY > destY then
		ymul = 1
		cY = "U"
	else
		ymul = -1
		cY = "D"
	end
	local function doX(x1,y1,x2,y2)
		while not rM:validStep(x1,y1,x2,y2,destX,destY) do
			x2 = x2 + xmul*stepX
			if xmul*x2 >= xmul*srcX then
				break
			end
		end
		if xmul*x2 > xmul*srcX then 
			return nil
		end
		return rep(cX,abs(x1-x2)/stepX)		
	end
	local function doY(x1,y1,x2,y2)
		while not rM:validStep(x1,y1,x2,y2,destX,destY) do
			y2 = y2 + ymul*stepY
			if ymul*y2 >= ymul*srcY then
				break
			end
		end
		if ymul*y2 > ymul*srcY then 
			return nil
		end
		return rep(cY,abs(y1-y2)/stepY)		
	end
	if abs(srcX-destX) > abs(srcY-destY) then
		-- Create a horizontal path
		local ret = doX(srcX,srcY,destX,destY)
		if not ret then
			return doY(srcX,srcY,destX,destY) or ""
		else
			return ret
		end
	else
		-- Create a vertical path
		local ret = doY(srcX,srcY,destX,destY)
		if not ret then
			return doX(srcX,srcY,destX,destY) or ""
		else
			return ret
		end
	end	
end

-- The cost of a bend in a BFS route, in grid steps. 0: the route is a shortest one and of those the one with the
-- fewest bends. More: a route may be longer by up to this many steps to save a bend (set router.bendCost)
bendCost = 0

-- A binary heap of route states ordered by cost, then bends, then the order they were added (so the route found is
-- always the same)
local function before(a,b)
	if a.cost ~= b.cost then return a.cost < b.cost end
	if a.bends ~= b.bends then return a.bends < b.bends end
	return a.seq < b.seq
end

local function heapPush(h,v)
	local n = #h + 1
	h[n] = v
	while n > 1 do
		local p = floor(n/2)
		if before(h[n],h[p]) then
			h[n],h[p] = h[p],h[n]
			n = p
		else
			break
		end
	end
end

local function heapPop(h)
	local top = h[1]
	local n = #h
	h[1] = h[n]
	h[n] = nil
	n = n - 1
	local i = 1
	while true do
		local l,r,m = 2*i,2*i+1,i
		if l <= n and before(h[l],h[m]) then m = l end
		if r <= n and before(h[r],h[m]) then m = r end
		if m == i then break end
		h[i],h[m] = h[m],h[i]
		i = m
	end
	return top
end

-- Autorouting for a connector: a search over the grid points for the route from the source to the destination
-- with the least cost: its length in steps plus bendCost for each bend, and of those the one with the fewest bends.
-- So with bendCost 0 the route is a shortest one with the fewest bends.
-- rM is the routing Matrix object which is used to check for valid paths. rM is not modified in any way
-- srcX and srcY are the starting coordinates
-- destX and destY are the ending coordinates
-- stepX and stepY are the increments to apply to X and Y to get to the next coordinate in the X and Y directions
-- minX,minY,maxX,maxY (optional) limit the search area: the routing matrix's extent and the end points by default
-- bendCostArg (optional) the cost of a bend in steps for this route (the module's bendCost by default)
-- Returns the route as a string of steps: L, U, D, R. When the destination cannot be reached, the route to the
-- point closest to it.
function BFS(rM,srcX,srcY,destX,destY,stepX,stepY,minX,minY,maxX,maxY,bendCostArg) 

	-- Setup the Matrix width and height according to the min and max in the routing matrix
	minX = minX or min(rM.minX - stepX,destX-stepX,srcX-stepX)
	minY = minY or min(rM.minY - stepY,destY-stepY,srcY-stepY)
	maxX = maxX or max(rM.maxX + stepX,destX+stepX,srcX+stepX)
	maxY = maxY or max(rM.maxY + stepY,destY+stepY,srcY+stepY)
	local bc = bendCostArg or M.bendCost or 0
	
	-- These arrays are used to get row and column 
	-- numbers of 4 neighbours of a given cell 
	local delX = {-stepX, 0, 0, stepX}
	local delY = {0, -stepY, stepY, 0} 
	local stepStr = {"L","U","D","R"}
	
	-- A grid point has a number key: its step counts from the source in x and y (KX steps apart in x)
	local KX = 2^21
	local delK = {-KX, -1, 1, KX}
	local best = {}		-- best[key*8+dir]: the best state found at a point going in direction dir (0 at the source)
	local valid = {}	-- valid[key*8+dir]: the cached validStep answer for the step from a point in direction dir
	-- The route to a state: follow the parents back
	local function route(st)
		local t = {}
		while st.parent do
			t[#t+1] = stepStr[st.dir]
			st = st.parent
		end
		-- reverse
		local n = #t
		for i = 1,floor(n/2) do
			t[i],t[n-i+1] = t[n-i+1],t[i]
		end
		return concat(t)
	end
	
	local seq = 0
	local start = {x = srcX,y = srcY,k = 0,dir = 0,cost = 0,bends = 0,seq = seq}
	best[0] = start
	-- The closest approach, for a destination that cannot be reached
	local closest,closeDist = start,abs(destX-srcX)+abs(destY-srcY)
	-- The states to go on from: with a whole number bend cost in buckets by cost (every step costs at least 1, so a
	-- state's cost and bends are final once the buckets before it are done), else in a heap
	local buckets = bc == floor(bc) and {[0] = {start}}
	local h = not buckets and {start}
	local cur,curList,ci = 0,buckets and buckets[0],0
	local found	-- the state at the destination with the fewest bends at the least cost
	local function nextState()
		if not buckets then
			return heapPop(h)
		end
		while true do
			ci = ci + 1
			local st = curList and curList[ci]
			if st then
				return st
			end
			buckets[cur] = nil
			if found or not next(buckets) then	-- the destination is reached at this cost: done
				return nil
			end
			cur,ci = cur + 1,0
			curList = buckets[cur]
		end
	end
	local function add(ns)
		if buckets then
			local l = buckets[ns.cost]
			if not l then
				l = {}
				buckets[ns.cost] = l
			end
			l[#l+1] = ns
		else
			heapPush(h,ns)
		end
	end
	
	while true do
		local st = nextState()
		if not st then break end
		local sk = st.k
		if best[sk*8+st.dir] == st then	-- not replaced by a better way to the same state
			if st.x == destX and st.y == destY then
				if not buckets then
					return route(st)	-- the heap gives the fewest bends first
				end
				-- the others of this cost may have fewer bends
				if not found or st.bends < found.bends then
					found = st
				end
			end
			for i = 1,(found and 0 or 4) do
				local nx,ny = st.x + delX[i],st.y + delY[i]
				if nx >= minX and nx <= maxX and ny >= minY and ny <= maxY and 
				  (st.dir == 0 or st.dir + i ~= 5) then	-- not going back the way it came (L+R, U+D are 5)
					local bend = (st.dir ~= 0 and st.dir ~= i) and 1 or 0
					local c,b = st.cost + 1 + bend*bc,st.bends + bend
					local nk = sk + delK[i]
					local old = best[nk*8+i]
					-- Skip it when for every way it can go on from the point, a state already there does as well: the
					-- rest of a route depends only on the point and the direction it leaves in
					local dominated = true
					for j = 1,4 do
						if j + i ~= 5 then	-- it cannot go back
							local jc,jb = c,b
							if j ~= i then
								jc,jb = c + bc,b + 1
							end
							local covered = false
							for e = 1,4 do
								local es = e ~= i and best[nk*8+e]
								if es and es.dir + j ~= 5 then
									local ec,eb = es.cost,es.bends
									if e ~= j then
										ec,eb = ec + bc,eb + 1
									end
									if ec < jc or (ec == jc and eb <= jb) then
										covered = true
										break
									end
								end
							end
							if not covered then
								dominated = false
								break
							end
						end
					end
					if not dominated and (not old or c < old.cost or (c == old.cost and b < old.bends)) then
						local vk = sk*8+i
						local v = valid[vk]
						if v == nil then
							v = rM:validStep(st.x,st.y,nx,ny,destX,destY)
							valid[vk] = v
						end
						if v then
							seq = seq + 1
							local ns = {x = nx,y = ny,k = nk,dir = i,cost = c,bends = b,seq = seq,parent = st}
							best[nk*8+i] = ns
							add(ns)
							local d = abs(destX-nx)+abs(destY-ny)
							if d < closeDist or (d == closeDist and before(ns,closest)) then
								closest,closeDist = ns,d
							end
						end
					end
				end
			end
		end
	end
  
	if found then
		return route(found)
	end
	-- Could not reach destination, return the closest approached step
	return route(closest)
end

-- Function to generate connector segment coordinates given the starting X, Y and the ending x,y coordinates
-- The new segments are added to the end of the segments array passed to it
-- router is a auto-routing function to be used for routing the connector
-- jumpSeg indicates whether to generate a jumping segment or not and if to set its attributes
--	= 1 generate jumping Segment and set its visual attribute to the default jumping segment visual attribute from the visualProp table
-- 	= 2 generate jumping segment but don't set any special attribute
--  = 0 then do not generate jumping segment
-- Function returns the x,y coordinates up to which the segments were generated
function generateSegments(cnvobj, X,Y,x, y,segments,router,jumpSeg)
	--print("GENERATE SEGMENTS",X,Y,x,y,"jumpSeg="..jumpSeg,jumpSeg>0)
	local grdx,grdy = cnvobj.grid.snapGrid and cnvobj.grid.grid_x or 1, cnvobj.grid.snapGrid and cnvobj.grid.grid_y or 1
	local minX = cnvobj.size and -floor(cnvobj.size.width/2)
	local maxX = cnvobj.size and floor(cnvobj.size.width/2)
	local minY = cnvobj.size and -floor(cnvobj.size.height/2)
	local maxY = cnvobj.size and floor(cnvobj.size.height/2)
    
	-- The start and end points
    local srcX  =  coorc.snapX(X, grdx)
    local srcY  =  coorc.snapY(Y, grdy)
    local destX =  coorc.snapX(x, grdx)
    local destY =  coorc.snapY(y, grdy)
	
	if srcX == destX and srcY == destY then
		-- No distance yet so no segments should be generated (the route ends where it starts)
		return srcX,srcY
	end
	local rM = cnvobj.rM
	--print("Do BFS srcX="..srcX..",srcY="..srcY..",destX="..destX..",destY="..destY..",stepX="..grdx..",stepY="..grdy..",minX="..(minX or "NIL")..",minY="..(minY or "NIL")..",maxX="..(maxX or "NIL")..",maxY="..(maxY or "NIL"))
    local shortestPathString = router(rM, srcX, srcY, destX, destY, grdx, grdy, minX, minY, maxX, maxY)
	--print("GENSEGS:",shortestPathString,#shortestPathString)
	
	local xstep = {
		U = 0,
		D = 0,
		L = -1,
		R = 1
	}
	local ystep = {
		U = -1,
		D = 1,
		L = 0,
		R = 0,
	}
	
	local reX,reY
	if shortestPathString == "" then
		reX = srcX
		reY = srcY
	end
	
	-- Now generate the segments
	local i = 1
	while i <= #shortestPathString do
		local c = shortestPathString:sub(i,i)	-- Get the character at position i
		-- Now count how many of them are repeated
		local st = shortestPathString:find("[^"..c.."]",i+1) or #shortestPathString+1
		local t = {}
		if i == 1 then
			t.start_x = srcX
			t.start_y = srcY
		else
			t.start_x = segments[#segments].end_x
			t.start_y = segments[#segments].end_y
		end
		reX = t.start_x + grdx* (st-i)*xstep[c]
		t.end_x = reX
		reY = t.start_y + grdy* (st-i)*ystep[c]
		t.end_y = reY
		segments[#segments + 1] = t
		--print("Generated Segment")
		-- Add the segment to routing matrix with t as the key
		--print("Add segment",t.start_x,t.start_y,t.end_x,t.end_y)
		rM:addSegment(t,t.start_x,t.start_y,t.end_x,t.end_y)
		i = st
    end
	if jumpSeg>0 and (reX ~= destX or reY ~= destY) then
		-- Add a segment for the last jump, this is a jumping connector
		--print("Generate jumpSeg")
		local s = {
			start_x = reX,
			start_y = reY,
			end_x = destX,
			end_y = destY
		}
		segments[#segments + 1] = s
		rM:addSegment(s,reX,reY,destX,destY)
		reX = destX
		reY = destY
		-- Set the attribute for the jumping segment
		cnvobj.attributes.visualAttr[s] = jumpSeg == 1 and {vAttr = 5,visualAttr = GUIFW.getNonFilledObjAttrFunc(cnvobj.viewOptions.visualProp[5]),attr = cnvobj.viewOptions.visualProp[5]}	-- The default jumping connector attribute
	end
	--print("FINISH GENSEGS")
	return reX,reY
end
