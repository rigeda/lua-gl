-- Blocking rectangles and the router: a route may start or end on an edge (connect there), never cross or run along it.
-- Run from src: lua ../test/testBlocking.lua
require("submodsearcher")
local router = require("lua-gl.router")
local function rm(...)
	local r = router.newRoutingMatrix({grid = {snapGrid = true,grid_x = 10,grid_y = 10}})
	for i,b in ipairs{...} do r:addBlockingRectangle("B"..i,b[1],b[2],b[3],b[4]) end
	return r
end
-- walk a path string from x,y and check no step crosses the box interior
local function walk(path,x,y)
	local pts = {x..","..y}
	for c in path:gmatch(".") do
		if c == "L" then x = x - 10 elseif c == "R" then x = x + 10 elseif c == "U" then y = y - 10 else y = y + 10 end
		pts[#pts + 1] = x..","..y
	end
	return x,y,pts
end
local fails = 0
local function check(cond,msg) if not cond then fails = fails + 1 print("FAIL",msg) else print("ok",msg) end end
local function route(r,sx,sy,dx,dy) return router.BFS(r,sx,sy,dx,dy,10,10) end
-- box 100..200 x 100..200
local r = rm({100,100,200,200})
local p = route(r,150,50,150,100)	-- end on the top edge
local x,y = walk(p,150,50)
check(x == 150 and y == 100,"ends on the top edge: "..p)
p = route(r,150,100,150,50)	-- start on the top edge, go away
x,y = walk(p,150,100)
check(x == 150 and y == 50,"starts on the top edge: "..p)
p = route(r,150,50,150,250)	-- across: must go around
local _,_,pts = walk(p,150,50)
local inside
for _,q in ipairs(pts) do local a,b = q:match("(-?%d+),(-?%d+)") a,b = tonumber(a),tonumber(b) if a > 100 and a < 200 and b > 100 and b < 200 then inside = true end end
check(p ~= "" and not inside,"goes around: "..p)
p = route(r,100,50,100,250)	-- along the left edge line: not allowed to run on the edge
_,_,pts = walk(p,100,50)
local onEdge
for i = 2,#pts-1 do local a,b = pts[i]:match("(-?%d+),(-?%d+)") if tonumber(a) == 100 and tonumber(b) >= 100 and tonumber(b) <= 200 then onEdge = true end end
check(p ~= "" and not onEdge,"does not run along the edge: "..p)
-- zero height box at y=520, x 400..420 (stored reversed)
r = rm({420,520,400,520})
p = route(r,410,490,410,560)
_,_,pts = walk(p,410,490)
local through
for i = 1,#pts-1 do local a,b = pts[i]:match("(-?%d+),(-?%d+)") local c,d = pts[i+1]:match("(-?%d+),(-?%d+)") a,b,c,d = tonumber(a),tonumber(b),tonumber(c),tonumber(d)
	if a == c and a >= 400 and a <= 420 and math.min(b,d) < 520 and math.max(b,d) > 520 then through = true end end
check(p ~= "" and not through,"zero height: goes around: "..p)
p = route(r,400,530,400,540)
check(p == "D","zero height: a step below it: "..p)
p = route(r,410,490,410,520)
x,y = walk(p,410,490)
check(x == 410 and y == 520,"zero height: ends on it: "..p)
p = route(r,410,520,410,560)
x,y = walk(p,410,520)
check(x == 410 and y == 560,"zero height: starts on it: "..p)
print(fails == 0 and "ALL OK" or (fails.." FAILED"))
os.exit(fails == 0 and 0 or 1)
