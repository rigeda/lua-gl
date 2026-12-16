-- Group trees: grouping groups nests them, clicks walk down the tree, removing, copying, ungrouping, save and load.
-- Run from src: lua ../test/testGroups.lua
require("submodsearcher")
package.loaded["lua-gl.guifw"] = require("lua-gl.guifw_headless")
local LGL = require("lua-gl")
local fails = 0
local function check(cond,msg) if not cond then fails = fails + 1 print("FAIL",msg) else print("ok",msg) end end

local c = assert(LGL.new({grid_x = 10,grid_y = 10,width = 800,height = 600,gridVisibility = true,snapGrid = true}))
local function line(x1,y1,x2,y2) return c:drawObj("LINE",{{x = x1,y = y1},{x = x2,y = y2}}) end
local l1,l2,l3 = line(0,0,100,0),line(100,0,100,100),line(0,100,100,100)
local t1 = c:drawObj("TEXT",{{x = 0,y = 120}},{text = "R1"})
local t2 = c:drawObj("TEXT",{{x = 0,y = 140}},{text = "10k"})
-- graphics group, then the graphics with the texts
c:groupObjects({l1,l2,l3})
local gNode = c:getGroupRoot(l1.group)
c:groupObjects({l1,t1,t2})
check(#c.drawn.group == 1 and #l1.group == 5,"one group of 5 objects")
local root = c:getGroupRoot(l1.group)
check(#root == 3 and root[1] == gNode and root[2] == t1 and root[3] == t2,"the tree is {graphics, text, text}")
-- clicks
local sel = c:nextGroupNode(nil,t1)
check(sel == root,"first click on a text: the whole")
sel = c:nextGroupNode(sel,t1)
check(sel == t1,"second click on the text: the text")
sel = c:nextGroupNode(sel,t1)
check(sel == root,"third click on the text: the whole again")
sel = c:nextGroupNode(root,l2)
check(sel == gNode,"second click on a line: the graphics")
sel = c:nextGroupNode(sel,l2)
check(sel == l2,"third click on the line: the line")
sel = c:nextGroupNode(sel,l2)
check(sel == root,"fourth click: the whole")
check(#c:getNodeObjects(gNode) == 3,"the graphics node has 3 objects")
-- move only the graphics: the texts stay
c:move(c:getNodeObjects(gNode),10,0,true)
check(l1.x[1] == 10 and t1.x[1] == 0,"moving the graphics node leaves the texts")
c:move({t1},0,10,true)
check(t1.y[1] == 130 and l1.y[1] == 0,"moving the text alone")
c:move({t2},10,0)
check(l1.x[1] == 20 and t1.x[1] == 10,"moving without nogroup moves the whole group")
-- join a node (into): no new level
local t3 = c:drawObj("TEXT",{{x = 0,y = 160}},{text = "x"})
c:groupObjects({t3},l1)
root = c:getGroupRoot(l1.group)
check(#root == 4 and root[4] == t3 and #l1.group == 6,"into: the text joins the top level")
local ok,msg = require("lua-gl.utility").checkDrawn(c)
check(ok,"checkDrawn: "..tostring(msg))
-- save and load keep the tree
local str = c:save()
local c2 = assert(LGL.new({grid_x = 10,grid_y = 10,width = 800,height = 600}))
check(c2:load(str,0,0,0,0),"load")
local o1 = c2.drawn.obj[1]
local r2 = c2:getGroupRoot(o1.group)
check(#r2 == 4 and not r2[1].id and #r2[1] == 3,"the loaded tree is {graphics(3), text, text, text}")
ok,msg = require("lua-gl.utility").checkDrawn(c2)
check(ok,"checkDrawn after load: "..tostring(msg))
-- remove a line: the tree loses it
c:removeObj(l3)
check(#gNode == 2 and #l1.group == 5,"removing takes the object out of the tree")
ok,msg = require("lua-gl.utility").checkDrawn(c)
check(ok,"checkDrawn after remove: "..tostring(msg))
-- undo the removal
c:undo(c.drawndiff)
ok,msg = require("lua-gl.utility").checkDrawn(c)
root = c:getGroupRoot(c.drawn.obj[1].group)
check(ok and #root == 4 and #root[1] == 3,"undo brings the tree back: "..tostring(msg))
-- copy keeps the tree
local items = c:copy({c.drawn.obj[1]})
local cp = type(items) == "string" and require("tableUtils").s2tr(items) or items
local cg = cp.group and cp.group[1]
check(cg and cg.tree and #cg.tree == 4 and #cg.tree[1] == 3,"copy keeps the tree")
-- ungroup: one level off
c:ungroupObjects(c.drawn.obj[1])
local a = c.drawn.obj[1]
check(#c.drawn.group == 1 and #a.group == 3,"ungroup: the graphics group stays, the texts are free")
check(t1.group == nil or c.drawn.obj[4].group == nil,"the texts have no group")
ok,msg = require("lua-gl.utility").checkDrawn(c)
check(ok,"checkDrawn after ungroup: "..tostring(msg))
-- a flat (old) group joined with a text keeps its objects as a sub group
local c3 = assert(LGL.new({grid_x = 10,grid_y = 10,width = 800,height = 600}))
local a1 = c3:drawObj("LINE",{{x = 0,y = 0},{x = 10,y = 0}})
local a2 = c3:drawObj("LINE",{{x = 0,y = 10},{x = 10,y = 10}})
local at = c3:drawObj("TEXT",{{x = 0,y = 20}},{text = "a"})
c3.drawn.group[1] = {a1,a2}
a1.group,a2.group = c3.drawn.group[1],c3.drawn.group[1]
check(c3:nextGroupNode(c3:nextGroupNode(nil,a2),a2) == a2,"a flat group: second click is the object")
c3:groupObjects({at},a1)
local r3 = c3:getGroupRoot(a1.group)
check(#r3 == 3 and r3[3] == at,"into a flat group")
print(fails == 0 and "ALL OK" or (fails.." FAILED"))
