-- Compares two output directories of regress.lua:  lua regress_compare.lua <dir1> <dir2>
-- The logs are compared line by line after removing what changes from run to run: table addresses, and the order of
-- the segments of a connector (the segments come out of a hash table so their order is not fixed).
-- The image files are matched by name without the number (the numbers shift when scenarios are added) and compared as
-- sorted lines for text files (SVG elements come in hash order too) or byte by byte for binary files.
-- Exits with 0 when everything is the same. The differences of the logs are written to <dir2>/log.diff
local lfs = require("lfs")

local A,B = arg[1],arg[2]
assert(A and B,"Usage: lua regress_compare.lua <dir1> <dir2>")

local function readFile(name)
	local f = io.open(name,"rb")
	if not f then return nil end
	local s = f:read("a")
	f:close()
	return s
end

local function lines(s)
	local t = {}
	for l in (s:gsub("\r\n","\n")):gmatch("([^\n]*)\n?") do t[#t+1] = l end
	if t[#t] == "" then t[#t] = nil end
	return t
end

-- Normalize the log
local function normLog(s)
	local out,segs = {},{}
	local function flush()
		table.sort(segs)
		for i = 1,#segs do out[#out+1] = segs[i] end
		segs = {}
	end
	for _,l in ipairs(lines(s)) do
		l = l:gsub("table: [0-9a-fA-Fx]+","table:ADDR")
		if l:match("^   seg ") then
			segs[#segs+1] = l:gsub("^   seg %d+ ","   seg ")
		else
			flush()
			out[#out+1] = l
		end
	end
	flush()
	return out
end

-- Simple line diff: a longest common subsequence on the lines, written like diff output
local function diff(a,b)
	local n,m = #a,#b
	-- Skip the common start and end so the table stays small
	local s = 1
	while s <= n and s <= m and a[s] == b[s] do s = s + 1 end
	local ea,eb = n,m
	while ea >= s and eb >= s and a[ea] == b[eb] do ea,eb = ea-1,eb-1 end
	local L = {}
	for i = ea+1,s,-1 do
		L[i] = {}
		for j = eb+1,s,-1 do
			if i > ea or j > eb then
				L[i][j] = 0
			elseif a[i] == b[j] then
				L[i][j] = L[i+1][j+1] + 1
			else
				L[i][j] = math.max(L[i+1][j],L[i][j+1])
			end
		end
	end
	local out = {}
	local i,j = s,s
	while i <= ea or j <= eb do
		if i <= ea and j <= eb and a[i] == b[j] then
			i,j = i+1,j+1
		elseif j <= eb and (i > ea or L[i][j+1] >= L[i+1][j]) then
			out[#out+1] = "> "..b[j].."   (line "..j..")"
			j = j + 1
		else
			out[#out+1] = "< "..a[i].."   (line "..i..")"
			i = i + 1
		end
	end
	return out
end

local same = true

-- Images
local function images(dir)
	local t = {}
	for f in lfs.dir(dir) do
		local nm = f:match("^%d+_(.+)$")
		if nm then t[nm] = f end
	end
	return t
end
local imA,imB = images(A),images(B)
local names = {}
for nm in pairs(imA) do names[#names+1] = nm end
for nm in pairs(imB) do if not imA[nm] then names[#names+1] = nm end end
table.sort(names)
for _,nm in ipairs(names) do
	if not imA[nm] or not imB[nm] then
		print("IMAGE ONLY IN "..(imA[nm] and A or B)..": "..nm)
		same = false
	else
		local sa,sb = readFile(A.."/"..imA[nm]),readFile(B.."/"..imB[nm])
		if nm:match("%.svg$") then
			local la,lb = lines(sa),lines(sb)
			table.sort(la) table.sort(lb)
			sa,sb = table.concat(la,"\n"),table.concat(lb,"\n")
		end
		if sa ~= sb then
			print("IMAGE DIFF: "..nm)
			same = false
		end
	end
end

-- Log
local d = diff(normLog(assert(readFile(A.."/log.txt"),"No log in "..A)),normLog(assert(readFile(B.."/log.txt"),"No log in "..B)))
local f = io.open(B.."/log.diff","w")
f:write(table.concat(d,"\n"),"\n")
f:close()
if #d > 0 then
	print("LOG DIFF: "..#d.." lines (see "..B.."/log.diff)")
	same = false
end

if same then
	print("ALL SAME")
end
os.exit(same and 0 or 1)
