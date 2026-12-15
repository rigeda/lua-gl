-- Test case 8: load the saved drawing demo.dia
-- A .dia file is a Lua chunk that sets lgl to the string from cnvobj:save()
local f = io.open("../test/demo.dia","r")
local s = f:read("*a")
f:close()
local env = {}
load(s,"demo.dia","t",env)()
-- x,y = 0,0 with anchor xa,ya = 0,0 places the items at their saved coordinates
local stat,msg = cnvobj:load(env.lgl,0,0,0,0)
if not stat then
	print("Load failed: "..tostring(msg))
end
cnvobj:refresh()
