
require("submodsearcher")
require("wx")	-- before lua-gl so that lua-gl uses its wx backend
local LGL = require("lua-gl")
local tu = require("tableUtils")
local form = require("form")
local pickList = require("pickList")

local sel = require("selection")
local unre = require("undoredo")
local comp = require("component")
local GUI = require("GUIStructures")
local netobj = require("netobj")


-------------<<<<<<<<<<< ##### LuaTerminal ##### >>>>>>>>>>>>>-------------
local LT = require("LuaTerminal")
LT.USESCINTILLA = true

-- The terminal is in its own window. Its print, io.write and io.read replace the global ones.
-- Closing the terminal window only hides it; it is destroyed with the main window.
local LTframe = wx.wxFrame(wx.NULL,wx.wxID_ANY,"LuaTerminal",wx.wxDefaultPosition,wx.wxSize(700,400))
do
	local term
	term,print,io.write,io.read = LT.newTerm(LTframe,_ENV,true)
	local sizer = wx.wxBoxSizer(wx.wxVERTICAL)
	sizer:Add(term.term,1,wx.wxEXPAND)
	LTframe:SetSizer(sizer)
	local icon = wx.wxIcon()
	icon:CopyFromBitmap(GUI.images.appIcon)
	LTframe:SetIcon(icon)
	LTframe:Connect(wx.wxEVT_CLOSE_WINDOW,function(event)
		if event:CanVeto() then
			LTframe:Show(false)
			event:Veto()
		else
			event:Skip()
		end
	end)
	-- On the right of the screen
	local ds = wx.wxGetDisplaySize()
	LTframe:SetPosition(wx.wxPoint(ds:GetWidth()-720,20))
	LTframe:Show(true)
end
-------------<<<<<<<<<<< ##### LuaTerminal End ##### >>>>>>>>>>>>>-------------

-------------<<<<<<<<<<< ##### Logging ##### >>>>>>>>>>>>>-------------
-- lua-gl logs to this logger (see src/lua-gl/logger.lua). The Demo's own print messages go to the log too so the
-- log shows them in order with what lua-gl does.
local logging = require("logging")
require("logging.file")
logger = logging.file{
	filename = "luagl.log",
	logPattern = "%date %level %message\n",
	timestampPattern = "%H:%M:%S",
}
logger:setLevel(logger.DEBUG)
logger:info("===== Demo started =====")
do
	local termPrint = print
	print = function(...)
		local t = table.pack(...)
		for i = 1,t.n do t[i] = tostring(t[i]) end
		logger:info("[Demo] "..table.concat(t,"\t"))
		return termPrint(...)
	end
end
-------------<<<<<<<<<<< ##### Logging End ##### >>>>>>>>>>>>>-------------

--*************** Main (Part 1/2) ******************************

cnvobj = LGL.new{ 
	grid_x = 5, 
	grid_y = 5, 
	width = 900, 
	height = 600, 
	gridVisibility = true,
	snapGrid = true,
	showBlockingRect = true,
	--usecrouter = true,
	logger = logger,
	parent = GUI.mainArea,	-- the wx window the canvas is in
}
GUI.addCanvas(cnvobj.cnv)

-- To track interactive operations
-- op has the following keys"
-- mode - This can have values "LUAGL" and "DEMOAPP". 
--		LUAGL value means that the operation going on also involves some action of LuaGL library going on. So it the operation is aborted and has to be rolled back then undo for LuaGL will have to be called.
--		DEMOAPP means the operation consists of things being done purely above the LuaGL library.
-- finish - This is a function to end the operation in its current state
local op = {}	

-- Undo Redo module Initialize
unre.init(cnvobj,GUI.toolbar.buttons.undoButton,GUI.toolbar.buttons.redoButton)

-- Selection module initialize
sel.init(cnvobj,GUI)
-- Initialize component system
comp.init(cnvobj)
-- Initialize the netobj system
netobj.init(cnvobj)

sel.resumeSelection()

-- Help text system on the status bar
local pushHelpText,popHelpText,clearHelpTextStack

do
	local order = {}
	local ID = 0
	local helpTextStack = {}
	function pushHelpText(text)
		if text then
			ID = ID + 1
			helpTextStack[ID] = text
			order[#order + 1] = ID
			GUI.statBarL.title = text
			return ID
		end
	end

	function popHelpText(ID)
		if not ID then
			return	-- Probably log here that popHelpText called without ID
		end
		helpTextStack[ID] = nil
		local ind = tu.inArray(order,ID)
		if ind then
			table.remove(order,ind)
			if #order == 0 then
				GUI.statBarL.title = "Ready"
			else
				GUI.statBarL.title = helpTextStack[order[#order]]
			end
			return true
		end
	end

	function clearHelpTextStack()
		helpTextStack = {}
		order = {}
		ID = 0
		GUI.statBarL.title = "Ready"
	end
end

--********************* Callbacks *************

-- Undo button action
function GUI.toolbar.buttons.undoButton:action()
	unre.doUndo()
end

-- Redo button action
function GUI.toolbar.buttons.redoButton:action()
	unre.doRedo()
end

-- TO save data to file
function GUI.toolbar.buttons.saveButton:action()
	local fileName = GUI.fileDialog("SAVE","Select file to save drawing...")
	if not fileName then
		return
	end
	local lgl = cnvobj:save()
	local comps = tu.t2sr(comp.saveComponents())
	local f = io.open(fileName,"w+")
	f:write("lgl=[["..lgl.."]]\ncomps=[["..comps.."]]")
	f:close()
end

-- Turn ON/OFF snapping on the grid
function GUI.toolbar.buttons.snapGridButton:action()
	if self.image == GUI.images.ongrid then
		self.image = GUI.images.offgrid
		self.tip = "Set Snapping On"
		cnvobj.grid.snapGrid = false
	else
		self.image = GUI.images.ongrid
		self.tip = "Set Snapping Off"
		cnvobj.grid.snapGrid = true
	end
end

-- Show/Hide the grid
function GUI.toolbar.buttons.showGridButton:action(v)
	if v == 1 then
		self.tip = "Turn grid off"
		cnvobj.viewOptions.gridVisibility = true
	else 
		self.tip = "Turn grid on"
		cnvobj.viewOptions.gridVisibility = false
	end
	cnvobj:refresh()
end

-- Show/Hide the Blocking Rectangles
function GUI.toolbar.buttons.showBlockingRect:action(v)
	if v == 1 then
		self.tip = "Hide Blocking Rectangles"
		self.image = GUI.images.blockingRectVisible
		cnvobj.viewOptions.showBlockingRect = true
	else 
		self.tip = "Show Blocking Rectangles"
		self.image = GUI.images.blockingRectHidden
		cnvobj.viewOptions.showBlockingRect = false
	end
	cnvobj:refresh()
end

-- Change the grid action
function GUI.toolbar.buttons.xygrid:action()
	local v = form.ask(GUI.mainDlg,"Enter the Grid Size",{
			{label = "X Grid",kind = "int",min = 1,value = cnvobj.grid.grid_x},
			{label = "Y Grid",kind = "int",min = 1,value = cnvobj.grid.grid_y},
		})
	local x,y = v and v[1],v and v[2]
	if v and x > 0 and y > 0 then
		cnvobj.grid.grid_x = x
		cnvobj.grid.grid_y = y
		cnvobj:refresh()
	end
end

-- Function to manage clicks for interactive functions
-- msg is the help message table
-- cb is the operation callback table
-- finish is a operation finish table
-- The function will handle n successive left clicks where n is the max of #msg-1,#cb-2
-- finish can have a max of #msg,#cb-1 number of finishers
-- If finish[1] is present it will be called if the operation finish is called before the 1st click
-- If cb[1] is present it will be called as soon as undo grouping is enabled.
-- If a cb call returns true then the mode of op entry is LUAGL otherwise it remains unchanged (it starts off with DEMOAPP). If a cb call returns "STOP" then manageClicks ends immediately (after doing its cleanup) without adding a UNDOADDED hook or waiting for any more clicks if those remain
-- All the operations that happen with Manageclicks are grouped into 1 group of Undo operation
-- The timeline is as follows:
--[[
	Callback[1] + Display Message [1] ----> Left Click [1] ----> Display Message [2] + callback[2] ----> .....
	(finish[1] is the finish function)			                 (finish[2] is the finish function)
												
												
	........... Left Click [i-1] ----> Display Message [i] + callback[i] + Setup operation end hook in UNDOADDED ----> .....
	                                  (finish[i] is the finish function)
									
	........... Cleanup + callback[i+1]
									
	NOTE: in the above time line #cb = i+1 and #msg = i so max(#msg-1,#cb-2) = i-1
									
	EXAMPLE 1:
	For Rectangle drawing it needs 2 clicks so the function is called for 1 click and 2 messages so the timeline looks as:
	Display Message [1] ----> Left Click [1] ----> Display Message [2] + callback[1] + Setup operation end hook
	                                                (finish[1] is the finish function)
													
	EXAMPLE 2: 
	For Arc drawing it needs 4 clicks so the function is called for 3 clicks and 4 messages. The timeline looks as:
	
	Display Message [1] + dummy cb[1] ----> Left Click [1] ----> Display Message [2] + callback[2] ----> Left Click [2] ----
			(dummy finish[1])										        (finish [2])
	----> Display Message [3] ----> Left Click [3] ----> Display Message [4] + Setup operation end hook
	        (finish [3])												(finish[4])
]]
local function manageClicks(msg,cb,finish)
	local hook,helpID,opptr,unregrp
	local index = 1
	print("Manageclicks:#msg,#cb,#finish",#msg,#cb,#finish)
	-- Function for operation end
	local function cleanup(params,stop)
		popHelpText(helpID)
		print("Manageclicks: Do cleanup",stop,index)
		if not stop and cb[index] then
			cb[index]()
		end
		cnvobj:removeHook(hook)
		sel.resumeSelection()
		unre.endGroup(unregrp)
		table.remove(op,opptr)
	end
	local function doCallback(x,y,status)
		popHelpText(helpID)
		local fi = index
		op[opptr].finish = function()
			if finish[fi] then
				finish[fi]()
			end
			cleanup(nil,true)
		end
		local cbret
		if cb[index] then
			print("Call callback number:",index)
			cbret = cb[index](x,y,status)
			if cbret and cbret ~= "STOP" then
				op[opptr].mode = "LUAGL"
			end
		end
		helpID = pushHelpText(msg[index])
		index = index + 1
		if index > #msg and index > #cb - 1 then
			cnvobj:removeHook(hook)
			-- If the last callback returned STOP i.e. the last callback did something which did not involve a Lua-GL operation then we cannot wait for the UNDOADDED hook to be triggerred so just call resumeSel immediately
			if cbret == "STOP" then
				cleanup(nil,true)
			else
				hook = cnvobj:addHook("UNDOADDED",cleanup,"To cleanup manageClicks")
			end
		end
	end
	local function getClick(button,pressed,x,y,status)
		if button == cnvobj.MOUSE.BUTTON1 and pressed == 1 then
			doCallback(x,y,status)
		end
	end
	sel.pauseSelection()	-- clicks won't start the selection rectangle or select anything
	unregrp = unre.beginGroup()	-- Start a undo-redo group
	-- Add the hook
	hook = cnvobj:addHook("MOUSECLICKPOST",getClick,"To get clicks for manageClicks")
	-- Setup the operation
	opptr = #op + 1
	op[opptr] = {
		mode = "DEMOAPP",
	}
	doCallback()
end

-- To load data from a file
--[[ Steps:
1. The file selection dialog is displayed
2. Load the string from the file, validate it and call LuaGL load function for interactive placement
3. After 
]]
function GUI.toolbar.buttons.loadButton:action()
	local comps,stat,msg,IDMAP
	local fileName = GUI.fileDialog("OPEN","Select file to load drawing...")
	if not fileName then
		return
	end
	local f = io.open(fileName,"r")
	local s = f:read("*a")
	f:close()
	local env = {}
	local func = load(s,nil,nil,env)
	stat,msg = pcall(func)
	
	if not stat then
		print("Error loading file...")
		GUI.errorMessage("Error loading file...","File cannot be loaded.\n"..msg)
	else
		local lgl = env.lgl
		local cont = true
		if env.comps then
			comps = tu.s2tr(env.comps)
			if not comps then
				GUI.errorMessage("Error loading file...","Components cannot be loaded.\n"..tostring(msg))
				cont = false
			end
		end
		if cont then
			local function cb1()
				stat,msg,IDMAP = cnvobj:load(lgl,nil,nil,nil,nil,true)
				--local stat,msg = cnvobj:load(s,450,300)	-- Non interactive load at the given coordinate
				if not stat then
					print("Error loading file: ",msg)
					GUI.errorMessage("Error loading file...","File cannot be loaded.\n"..msg)
					return "STOP"
				end
				return true	-- To set op mode to LUAGL
			end
			local function cb2()
				if comps then
					local cids = comp.loadComponents(comps,msg,IDMAP)
				end				
			end
			local function finish()
				cnvobj.op[stat].finish()	-- stat is the cnvobj.op index returned by load
			end
			manageClicks({
					"Click to place the diagram"
				},{cb1,cb2},{finish}
			)	
		end
	end
end

-- To load data from a file
function GUI.toolbar.buttons.addComponentButton:action()
	local fileName,stat,msg,IDMAP,lgl
	fileName = GUI.fileDialog("OPEN","Select file to load linked component...")
	if not fileName then
		return
	end
	local f = io.open(fileName,"r")
	local s = f:read("*a")
	f:close()
	local env = {}
	local func = load(s,nil,nil,env)
	stat,msg = pcall(func)
	
	if not stat then
		print("Error loading file...")
		GUI.errorMessage("Error loading file...","File cannot be loaded.\n"..msg)
	else
		lgl = env.lgl
		-- Ignore any comps inside comps since nested comps provide no advantage just more complexity
		local function cb1()
			stat,msg,IDMAP = cnvobj:load(lgl,nil,nil,nil,nil,true)
			--local stat,msg = cnvobj:load(s,450,300)	-- Non interactive load at the given coordinate
			if not stat then
				print("Error loading file: ",msg)
				GUI.errorMessage("Error loading file...","File cannot be loaded.\n"..msg)
				return "STOP"
			end
			return true	-- To set op mode to LUAGL
		end
		local function cb2()
			-- Add the items in the components table
			if IDMAP then
				local file = fileName
				local c = comp.newComponent(file,lgl,msg,IDMAP)	-- msg contains the list of items in load
																-- IDMAP contains the ID mapping from file data to drawn data
			end			
		end
		local function finish()
			cnvobj.op[stat].finish()	-- stat is the cnvobj.op index returned by load
		end
		manageClicks({
				"Click to place component"
			},{cb1,cb2},{finish}
		)
	end
end

-- Draw line object
function GUI.toolbar.buttons.lineButton:action()
	-- Non interactive line draw
	--[[cnvobj:drawObj("LINE",{
			{x=10,y=10},
			{x=100,y=100}
		})]]
	--cnvobj:refresh()
	local opptr
	local function cb()
		opptr = cnvobj:drawObj("LINE")	-- interactive line drawing
		return true	-- To set op mode to LUAGL
	end
	local function finish()
		cnvobj.op[opptr].finish()
	end
	local function dummy() end
	manageClicks({			-- 1 click and then operation end
			"Click starting point for line",
			"Click ending point for line"
		},{dummy,cb},{dummy,finish}
	)
end

-- Draw rectangle object
function GUI.toolbar.buttons.rectButton:action()
	local opptr
	local function cb()
		opptr = cnvobj:drawObj("RECT")	-- interactive rectangle drawing
		return true	-- To set op mode to LUAGL
	end
	local function finish()
		cnvobj.op[opptr].finish()
	end
	local function dummy() end
	manageClicks({			-- 1 click and then operation end
			"Click starting point for rectangle",
			"Click ending point for rectangle"
		},{dummy,cb},{dummy,finish}
	)
end

-- Draw filled rectangle object
function GUI.toolbar.buttons.fRectButton:action()
	local opptr
	local function cb()
		opptr = cnvobj:drawObj("FILLEDRECT")	-- interactive filled rectangle drawing
		return true	-- To set op mode to LUAGL		
	end
	local function finish()
		cnvobj.op[opptr].finish()
	end
	local function dummy() end
	manageClicks({			-- 1 click and then operation end
			"Click starting point for rectangle",
			"Click ending point for rectangle"
		},{dummy,cb},{dummy,finish}
	)
end

-- Draw blocking rectangle object
function GUI.toolbar.buttons.bRectButton:action()
	local opptr
	local function cb()
		opptr = cnvobj:drawObj("BLOCKINGRECT")	-- interactive blocking rectangle drawing
		return true	-- To set op mode to LUAGL
	end
	local function finish()
		cnvobj.op[opptr].finish()
	end
	local function dummy() end
	manageClicks({			-- 1 click and then operation end
			"Click starting point for rectangle",
			"Click ending point for rectangle"
		},{dummy,cb},{dummy,finish}
	)
end

-- Draw ellipse object
function GUI.toolbar.buttons.elliButton:action()
	local opptr
	local function cb()
		opptr = cnvobj:drawObj("ELLIPSE")	-- interactive ellipse drawing
		return true	-- To set op mode to LUAGL
	end
	local function finish()
		cnvobj.op[opptr].finish()
	end
	local function dummy() end
	manageClicks({			-- 1 click and then operation end
			"Click starting point for ellipse",
			"Click ending point for ellipse"
		},{dummy,cb},{dummy,finish}
	)
end

-- Draw filled ellipse object
function GUI.toolbar.buttons.fElliButton:action()
	local opptr
	local function cb()
		opptr = cnvobj:drawObj("FILLEDELLIPSE")	-- interactive filled ellipse drawing
		return true	-- To set op mode to LUAGL
	end
	local function finish()
		cnvobj.op[opptr].finish()
	end
	local function dummy() end
	manageClicks({			-- 1 click and then operation end
			"Click starting point for ellipse",
			"Click ending point for ellipse"
		},{dummy,cb},{dummy,finish}
	)
end

-- Draw Arc
function GUI.toolbar.buttons.arcButton:action()
	local opptr
	local function cb()
		opptr = cnvobj:drawObj("ARC")
		return true	-- To set op mode to LUAGL
	end
	local function finish()
		cnvobj.op[opptr].finish()
	end
	local function dummy() end
	manageClicks({		-- 3 clicks and then operation end
			"Click starting point for ellipse",
			"Click ending point for ellipse",
			"Click to mark starting angle of the arc",
			"Click to mark ending angle of the arc"
		},{dummy,cb},{dummy,finish,finish,finish}
	)
end

-- Draw Sector
function GUI.toolbar.buttons.filledarcButton:action()
	local opptr
	local function cb()
		opptr = cnvobj:drawObj("FILLEDARC")
		return true	-- To set op mode to LUAGL
	end
	local function finish()
		cnvobj.op[opptr].finish()
	end
	local function dummy() end
	manageClicks({		-- 3 clicks and then operation end
			"Click starting point for ellipse",
			"Click ending point for ellipse",
			"Click to mark starting angle of the arc",
			"Click to mark ending angle of the arc"
		},{dummy,cb},{dummy,finish,finish,finish}
	)
end

-- Draw text object
function GUI.toolbar.buttons.textButton:action()
	local c = cnvobj.viewOptions.constants
	-- The alignments in the order shown in the list
	local alignList = {"north","south","east","west","north east","north west","south east","south west","center","base left","base center","base right"}
	local align = {
		north = c.NORTH,
		south = c.SOUTH,
		east = c.EAST,
		west = c.WEST,
		["north east"] = c.NORTH_EAST,
		["north west"] = c.NORTH_WEST,
		["south east"] = c.SOUTH_EAST,
		["south west"] = c.SOUTH_WEST,
		["center"] = c.CENTER,
		["base left"] = c.BASE_LEFT,
		["base center"] = c.BASE_CENTER,
		["base right"] = c.BASE_RIGHT
	}
	local DEFAULTALIGN = 12	-- base right
	local defaultFont = wx.wxFont(12,wx.wxFONTFAMILY_TELETYPE,wx.wxFONTSTYLE_NORMAL,wx.wxFONTWEIGHT_NORMAL,false,"Courier New")
	local v = form.ask(GUI.mainDlg,"Enter Text information",{
			{label = "Text",kind = "multiline",value = ""},
			{label = "Font",kind = "font",value = defaultFont},
			{label = "Color",kind = "colour",value = {0,0,0}},
			{label = "Alignment",kind = "choice",options = alignList,value = DEFAULTALIGN},
			{label = "Orientation (degrees)",kind = "int",min = 0,max = 360,value = 0},
		})
	if v then
		local text,font,color,as,ori = v[1],v[2],v[3],v[4],v[5]
		local opptrlgl
		local function cb()
			-- Create a representation of the text at the location of the mouse pointer and then start its move
			-- Set refX,refY as the mouse coordinate on the canvas
			local refX,refY = cnvobj:snap(cnvobj:sCoor2dCoor(cnvobj:getMouseOnCanvas()))
			local o = cnvobj:drawObj("TEXT",{{x=refX,y=refY}},{text=text})
			-- If the formatting is not the same as the default then add a formatting attribute for the text
			local style = c.PLAIN
			if font:GetWeight() >= wx.wxFONTWEIGHT_BOLD then style = style + c.BOLD end
			if font:GetStyle() ~= wx.wxFONTSTYLE_NORMAL then style = style + c.ITALIC end
			if font:GetUnderlined() then style = style + c.UNDERLINE end
			if font:GetStrikethrough() then style = style + c.STRIKEOUT end
			local isDefault = color[1] == 0 and color[2] == 0 and color[3] == 0 and as == DEFAULTALIGN and ori == 0 and
				style == c.PLAIN and font:GetFaceName() == defaultFont:GetFaceName() and font:GetPointSize() == defaultFont:GetPointSize()
			if not isDefault then
				-- Also add the attribute to the object
				o.vattr = {color = color,typeface = font:GetFaceName(),style = style,size = cnvobj:fontPt2Pixel(font:GetPointSize()),align = align[alignList[as]],orient = ori}
				cnvobj.attributes.visualAttr[o] = {
					visualAttr = cnvobj.getTextAttrFunc(o.vattr),
					vAttr = -1	-- Unique attribute not stored in the bank
				}
			end
			opptrlgl = cnvobj:moveObj({o})
			return true	-- Set operation as LUAGL
		end
		local function finish()
			cnvobj.op[opptrlgl].finish()
		end
		manageClicks({		-- No clicks just setup operation end after 1st call back
				"Click to place text"
			},{cb},{finish}
		)
	end		-- if ret ends here
end

function GUI.toolbar.buttons.printButton:action()
	local v = form.ask(GUI.mainDlg,"Enter Print Information",{
			{label = "Margin Left (mm)",kind = "int",value = 10},
			{label = "Margin Right (mm)",kind = "int",value = 10},
			{label = "Margin Up (mm)",kind = "int",value = 10},
			{label = "Margin Down (mm)",kind = "int",value = 10},
		})
	if v then
		local mL,mR,mU,mD = v[1],v[2],v[3],v[4]
		cnvobj:doprint("Lua-GL diagram",mL,mR,mU,mD)
	end
end

-- To run code to debug
function GUI.toolbar.buttons.checkButton:action()
	--local f = io.open("../test/schematic.dia")
	--local s = f:read("*a")
	--f:close()
	local c = cnvobj
	--cnvobj:load(s)
end

-- Start Copy operation
function GUI.toolbar.buttons.copyButton:action()
	local hook, helpID, opptrlgl, opptr, copyStr
	local function cb()
		local x,y = cnvobj:snap(cnvobj:sCoor2dCoor(cnvobj:getMouseOnCanvas()))
		opptrlgl = cnvobj:load(copyStr,nil,nil,x,y,true)
		return true	-- To set op mode to LUAGL
	end
	local function finish()
		cnvobj.op[opptrlgl].finish()
	end
	local function dummy() end
	local function copycb()
		-- Remove the callback from the selection 
		sel.pauseSelection()
		sel.resumeSelection()
		popHelpText(helpID)
		if opptr then
			table.remove(op,opptr)	-- manageClicks manages its own operation table
		end
		-- Get the copy of the selected items
		sel.turnOFFVisuals()	-- Turn off the selection visuals so that when Lua-GL copies those elements they selection visual attributes do not become the default visual attributes of the copied items
		local copy = cnvobj:copy((sel.selListCopy()))
		sel.turnONVisuals()
		copyStr = tu.t2sr(copy)
		manageClicks({		-- 1 click then setup operation end
				"Click to copy",
				"Click to place"
			},{dummy,cb},{dummy,finish}
		)
	end
	-- First get items to copy
	if #sel.selListCopy() == 0 then
		-- No items so stop the selection and resume it with a callback which is called as soon as a selection is made.
		sel.pauseSelection()
		helpID = pushHelpText("Select items to copy")
		-- Setup operation entry
		opptr = #op + 1
		op[opptr] = {
			mode = "DEMOAPP",
			finish = function()
				popHelpText(helpID)
				table.remove(op,opptr)
				-- Remove the callback from the selection 
				sel.pauseSelection()
				sel.resumeSelection()
			end
		}
		sel.resumeSelection(copycb)
	else
		copycb()
	end
end

-- Start Move operation
function GUI.toolbar.buttons.moveButton:action()
	local hook, helpID, opptrlgl, opptr
	local function cb()
		opptrlgl = cnvobj:move(sel.selListCopy())
		return true	-- To set op mode to LUAGL
	end
	local function finish()
		cnvobj.op[opptrlgl].finish()
	end
	local function dummy() end
	local function movecb()
		-- Remove the callback from the selection 
		sel.pauseSelection()
		sel.resumeSelection()
		popHelpText(helpID)
		if opptr then
			table.remove(op,opptr)	-- manageClicks manages its own operation table
		end
		manageClicks({		-- 1 click then setup operation end
				"Click to start move",
				"Click to place"
			},{dummy,cb},{dummy,finish}
		)
	end
	-- First get items to move
	if #sel.selListCopy() == 0 then
		-- No items so stop the selection and resume it with a callback which is called as soon as a selection is made.
		sel.pauseSelection()
		helpID = pushHelpText("Select items to move")
		-- Setup operation entry
		opptr = #op + 1
		op[opptr] = {
			mode = "DEMOAPP",
			finish = function()
				popHelpText(helpID)
				table.remove(op,opptr)
				-- Remove the callback from the selection 
				sel.pauseSelection()
				sel.resumeSelection()
			end
		}
		sel.resumeSelection(movecb)
	else
		movecb()
	end
end

-- Drag an object to associate with a connector segment
function GUI.toolbar.buttons.attachObj:action()
	local hook, helpID, opptrlgl, opptr, msgs,callBacks,finishers,obj
	local function finish()
		cnvobj.op[opptrlgl].finish()
	end
	local function dummy() end
	local function cb2(x,y,status)
		-- Check if there is a connector here
		local conn,segs = cnvobj:getConnFromXY(x,y)
		if #segs == 0 then
			-- Need to keep clicking so add callback and msg to the tables passed to manageClicks
			table.insert(callBacks,#callBacks,cb2)
			finishers[#finishers + 1] = finish
			msgs[#msgs + 1] = "Click connector to attach"
			opptrlgl = cnvobj:drag({obj})
			return true	-- To set op mode to LUAGL
		else
			local s = {
				conn = segs[1].conn,
				seg = segs[1].seg[1]
			}
			local function attach()
				print("Attach object "..obj.id.." to connector "..cnvobj.drawn.conn[s.conn].id.." segment "..s.seg)
				-- Attach the obj to the segment in s
				netobj.newNetobj(obj,s,x,y)
			end
			if #segs > 1 or #segs[1].seg > 1 then
				-- We need to give the option to select which segment
				local items = {}
				for j = 1,#segs do
					for k = 1,#segs[j].seg do
						items[#items + 1] = "Connector: "..segs[j].conn.." Segment: "..segs[j].seg[k]
					end
				end
				-- val is the 1 based index of the picked item (0 for none)
				local function getSelected(val)
					val = tonumber(val)
					if val and val ~= 0 then
						-- This is a connector segment
						local c = val
						local ci = 0
						for k = 1,#segs do
							if #segs[k].seg+ci >= c then
								s = {
									conn = segs[k].conn,
									seg = segs[k].seg[c-ci]
								}
								break
							else
								ci = ci + #segs[k].seg
							end
						end		-- for k = 1,#s do ends
					else
						unre.doUndo(true)	-- Skip Redo
					end		-- if val ~= 0 then ends
					attach()
				end		-- local function getSelected() ends
				pickList.popup(GUI.mainDlg,items,{
						onDone = getSelected,
						onCancel = function()
							unre.doUndo(true)	-- Skip Redo. Undo the entire operation
						end
					})
			else
				attach()
			end
			return "STOP"	-- So that manageClicks ends
		end
	end		-- local function cb2 ends here
	local function cb1(x,y,status)
		opptrlgl = cnvobj:drag({obj})
		return true	-- To set op mode to LUAGL		
	end		-- local function cb1 ends here
	local function dragcb()
		local sList,objs,conns = sel.selListCopy()
		if #objs == 1 and #conns == 0 then
			-- Remove the callback from the selection 
			sel.pauseSelection()
			sel.resumeSelection()
			obj = objs[1]
			popHelpText(helpID)
			if opptr then
				table.remove(op,opptr)	-- manageClicks manages its own operation table
			end
			msgs = {
				"Click to set anchor point and drag",
				"Click connector to attach",
				"Click connector to attach",
			}
			callBacks = {dummy,cb1,cb2,dummy}
			finishers = {dummy,finish,finish,finish}
			manageClicks(msgs,callBacks,finishers)
		else
			sel.deselectAll()
			cnvobj:refresh()
		end
	end
	-- First get the object to drag and attach
	local sList,objs,conns = sel.selListCopy()
	if not (#objs == 1 and #conns == 0)then
		sel.deselectAll()
		cnvobj:refresh()
		-- Number of items not 1 so stop the selection and resume it with a callback which is called as soon as a selection is made.
		sel.pauseSelection()
		helpID = pushHelpText("Select object to attach")
		-- Setup operation entry
		opptr = #op + 1
		op[opptr] = {
			mode = "DEMOAPP",
			finish = function()
				popHelpText(helpID)
				table.remove(op,opptr)
				-- Remove the callback from the selection 
				sel.pauseSelection()
				sel.resumeSelection()
			end
		}
		sel.resumeSelection(dragcb)
	else
		dragcb()
	end	
end

-- Start Drag operation
function GUI.toolbar.buttons.dragButton:action()
	local hook, helpID, opptrlgl, opptr
	local function cb()
		opptrlgl = cnvobj:drag(sel.selListCopy())
		return true	-- To set op mode to LUAGL
	end
	local function finish()
		cnvobj.op[opptrlgl].finish()
	end
	local function dummy() end
	local function dragcb()
		-- Remove the callback from the selection 
		sel.pauseSelection()
		sel.resumeSelection()
		popHelpText(helpID)
		if opptr then
			table.remove(op,opptr)	-- manageClicks manages its own operation table
		end
		manageClicks({		-- 1 click then setup operation end
				"Click to start drag",
				"Click to place"
			},{dummy,cb},{dummy,finish}
		)
	end
	-- First get items to drag
	if #sel.selListCopy() == 0 then
		-- No items so stop the selection and resume it with a callback which is called as soon as a selection is made.
		sel.pauseSelection()
		helpID = pushHelpText("Select items to drag")
		-- Setup operation entry
		opptr = #op + 1
		op[opptr] = {
			mode = "DEMOAPP",
			finish = function()
				popHelpText(helpID)
				table.remove(op,opptr)
				-- Remove the callback from the selection 
				sel.pauseSelection()
				sel.resumeSelection()
			end
		}
		sel.resumeSelection(dragcb)
	else
		dragcb()
	end
end

function GUI.toolbar.buttons.delButton:action()
	-- Function to delete
	local helpID, opptr
	local function delcb()
		local _,objs,conns = sel.selListCopy() 
		sel.pauseSelection()
		popHelpText(helpID)
		local unregrp = unre.beginGroup()		
		for i = 1,#objs do
			cnvobj:removeObj(objs[i])
		end
		cnvobj:removeSegments(conns)
		comp.updateComponents()
		unre.endGroup(unregrp)
		sel.resumeSelection()
		cnvobj:refresh()
	end
	-- First get items to delete
	local _,objs,conns = sel.selListCopy() 
	if #objs == 0 and #conns == 0 then
		-- No items so stop the selection and resume it with a callback which is called as soon as a selection is made.
		sel.pauseSelection()
		helpID = pushHelpText("Select items to delete")
		-- Setup operation entry
		opptr = #op + 1
		op[opptr] = {
			mode = "DEMOAPP",
			finish = function()
				popHelpText(helpID)
				table.remove(op,opptr)
				-- Remove the callback from the selection 
				sel.pauseSelection()
				sel.resumeSelection()
			end
		}
		sel.resumeSelection(delcb)
	else
		delcb()
	end	
end

function GUI.toolbar.buttons.groupButton:action()
	-- Function to group objects together
	local helpID, opptr
	local function groupcb()
		local _,objs = sel.selListCopy() 
		if #objs < 2 then
			return
		end
		sel.pauseSelection()
		popHelpText(helpID)
		cnvobj:groupObjects(objs)
		sel.resumeSelection()
	end
	-- First get objects to group
	local _,objs = sel.selListCopy() 
	if #objs < 2 then
		-- No items so stop the selection and resume it with a callback which is called as soon as a selection is made.
		sel.pauseSelection()
		helpID = pushHelpText("Select objects to group")
		-- Setup operation entry
		opptr = #op + 1
		op[opptr] = {
			mode = "DEMOAPP",
			finish = function()
				popHelpText(helpID)
				table.remove(op,opptr)
				-- Remove the callback from the selection 
				sel.pauseSelection()
				sel.resumeSelection()
			end
		}
		sel.resumeSelection(groupcb)
	else
		groupcb()
	end	
end

do
	local MODE

	function GUI.toolbar.buttons.portButton:action()
		-- Check if port mode already on then do nothing
		if MODE == "ADDPORT" then
			print("Already in addport")
			return
		end
		local opptrlgl
		local function cb()
			-- Create a representation of the port at the location of the mouse pointer and then start its move
			-- Create a MOUSECLICKPOST hook to check whether the move ended on a object. If not continue the move
			-- Set refX,refY as the mouse coordinate on the canvas transformed to the database coordinates snapped
			local x,y = cnvobj:snap(cnvobj:sCoor2dCoor(cnvobj:getMouseOnCanvas()))
			cnvobj.grid.snapGrid = false
			local o = cnvobj:drawObj("FILLEDRECT",{{x=x-3,y=y-3},{x=x+3,y=y+3}})
			cnvobj.grid.snapGrid = true
			cnvobj:addPort(x,y,o.id)
			-- Now we need to put the mouse exactly on the center of the filled rectangle
			-- Set the cursor position to be right on the center of the object
			local rx,ry = cnvobj:setMouseOnCanvas(cnvobj:dCoor2sCoor(x,y))
			-- Start the interactive move
			MODE = "ADDPORT"
			opptrlgl = cnvobj:moveObj({o})
			return true
		end
		local function finish()
			cnvobj.op[opptrlgl].finish()
			MODE = nil
		end
		local function dummy() end
		manageClicks({		-- No clicks just setup operation end after 1st call back
				"Click to place port"
			},{cb,function() MODE=nil end},{finish}
		)
	end
end

function GUI.toolbar.buttons.refreshButton:action()
	-- First refresh all the components from their files
	-- We are just going to refresh the objects in the component items since connectors may already be used and if they are at the same place they will just be overlapped and merged when we reload the component from the file
	local coData = {}	-- To store data for all components to load
	local errs = {}
	local function getFileData(file)
		if not coData[file] then
			local f = io.open(file,"r")
			if not f then
				if not errs[file] then
					errs[file] = "Cannot open file."
				end
				return false
			else
				local fData = f:read("*a")
				f:close()
				local env = {}
				local func = load(fData,nil,nil,env)
				local stat,msg = pcall(func)
				
				if not stat then
					if not errs[file] then
						errs[file] = "Error loading file data: "..msg
					end
				else
					coData[file] = env.lgl
				end
				return true
			end
		end
		return true
	end
	local function deleteComponent(component)
		local items = component.items
		local id = component.id
		for i = 1,#items do
			if items[i].type == "object" and items[i].obj then
				cnvobj:removeObj(items[i].obj)
			end			
		end
		comp.deleteComponent(id)
		return true
	end
	local unregrp = unre.beginGroup()
	local compDone = {}
	-- Store the previous components in prevCo
	local prevCo = {}
	for component in comp.comps() do
		prevCo[#prevCo + 1] = component
		if not compDone[component.id] then
			-- Read the file of the component
			local file = component.file
			if getFileData(file) then
				local dData = tu.s2tr(coData[file])
				local stat,msg = cnvobj.checkData(dData)
				if not stat then
					errs[#errs + 1] = {file=file,msg = msg}
				else
					-- Get the placement point
					local idmap = component.IDMAP
					local items = component.items
					for i = 1,#items do
						if items[i].type == "object" and items[i].obj then
							local id = items[i].obj.id
							local fid = idmap[id]
							local x = items[i].obj.x[1]
							local y = items[i].obj.y[1]
							local xa,ya = items[i].xa,items[i].ya
							-- Delete the component
							deleteComponent(component)
							-- Load the file data at the right spot
							stat,msg,idmap = cnvobj:load(coData[file],x,y,xa,ya)
							-- load the component into components database
							local c = comp.newComponent(file,coData[file],msg,idmap)
							compDone[c.id] = true
							break
						end		-- if items[i].type == "object" and items[i].obj then ends
					end		-- for i = 1,#items do ends			
				end		-- if not stat then ends
			end		-- if getFileData(file) then ends
		end		-- if not compDone[component.id] then ends
	end		-- for component in comp.comps() do ends
	unre.endGroup(unregrp)
	-- Now refresh the canvas
	cnvobj:refresh()
end

do 
	local mode = 0

	function GUI.toolbar.buttons.connButton:action()
		local router1,router2
		local js1,js2
		if mode == 0 then
			router1 = cnvobj.options.router[0]
			router2 = router1
			js1 = 2
			js2 = 2
		elseif mode == 1 then
			router1 = cnvobj.options.router[1]
			router2 = router1
			js1 = 0
			js2 = 0
		elseif mode == 2 then
			router1 = cnvobj.options.router[2]
			router2 = router1
			js1 = 0
			js2 = 0
		else
			router1 = cnvobj.options.router[9]
			router2 = router1
			js1 = 1
			js2 = 1
		end
		local opptr
		local function cb()
			opptr = cnvobj:drawConnector(nil,router1,js1,router2,js2)
			return true	-- To set op mode to LUAGL
		end
		local function finish()
			cnvobj.op[opptr].finish()
		end
		local function dummy() end
		manageClicks({		-- 1 click then operation end
				"Click starting point for connector",
				"Click ending point/waypoint for connector"
			},{dummy,cb},{dummy,finish}
		)
	end
	function GUI.toolbar.buttons.connModeList:action(text,item,state)
		mode = item-1
		if item == 4 then
			mode = 9
		end
	end 
end

function GUI.toolbar.buttons.newButton:action()
	cnvobj:erase()
	sel.deselectAll()
	clearHelpTextStack()
	sel.pauseSelection()
	-- Initialize undo/redo system
	unre.init(cnvobj,GUI.toolbar.buttons.undoButton,GUI.toolbar.buttons.redoButton)
	-- Initialize selection system
	sel.init(cnvobj,GUI)
	-- Initialize component system
	comp.init(cnvobj)
	-- Initialize the netobj system
	netobj.init(cnvobj)
	sel.resumeSelection()
	cnvobj:refresh()
end

-- 90 degree rotate
local function rotateFlip(para)
	local op = cnvobj.op[#cnvobj.op]
	local mode = op.mode
	local refX,refY = cnvobj:snap(cnvobj:sCoor2dCoor(cnvobj:getMouseOnCanvas()))
	if mode == "DRAG" or  mode == "DRAGSEG" or mode == "DRAGOBJ" then
		-- Compile item list
		local items = {}
		if op.objList then
			for i = 1,#op.objList do
				items[#items + 1] = op.objList[i]
			end
		end
		if op.connList then
			for i = 1,#op.connList do
				items[#items + 1] = op.connList[i]
			end
		end
		-- Do the rotation 
		cnvobj:rotateFlipItems(items,refX,refY,para)
		local prx,pry = cnvobj:snap(op.ref.x,op.ref.y)
		-- Rotate/Flip the reference coordinate for the drag operation
		op.coor1.x,op.coor1.y = cnvobj:rotateFlip(op.coor1.x,op.coor1.y,prx,pry,para)
		-- Update the operation for the current mouse position (op.motion takes database coordinates)
		op.motion(cnvobj:sCoor2dCoor(cnvobj:getMouseOnCanvas()))
		cnvobj:refresh()
	elseif mode == "MOVE" or mode == "MOVESEG" or mode == "MOVEOBJ" then
		-- Compile item list
		local items = {}
		if op.objList then
			for i = 1,#op.objList do
				items[#items + 1] = op.objList[i]
			end
		end
		if op.connList then
			for i = 1,#op.connList do
				local conn = op.connList[i]
				for j = 1,#conn.segments do
					items[#items + 1] = {
						conn = conn,
						seg = j
					}
				end
			end
		end
		-- Do the rotation 
		cnvobj:rotateFlipItems(items,refX,refY,para)
		local prx,pry = cnvobj:snap(op.ref.x,op.ref.y)
		op.coor1.x,op.coor1.y = cnvobj:rotateFlip(op.coor1.x,op.coor1.y,prx,pry,para)
		-- Update the operation for the current mouse position (op.motion takes database coordinates)
		op.motion(cnvobj:sCoor2dCoor(cnvobj:getMouseOnCanvas()))
		cnvobj:refresh()
	else
		-- Get list of items
		local helpID, opptr
		local function rotateItems()
			local items = sel.selListCopy()
			local refX,refY = cnvobj:snap(cnvobj:sCoor2dCoor(cnvobj:getMouseOnCanvas()))
			-- get all group memebers for the objects selected
			local objList = {}
			local segList = {}
			for i = 1,#items do
				if items[i].id then
					-- This must be an object
					objList[#objList + 1] = items[i]
				else
					-- This must be a segment specification
					segList[#segList + 1] = items[i]
				end
			end			
			objList = cnvobj.populateGroupMembers(objList)
			items = objList
			for i = 1,#segList do
				items[#items + 1] = segList[i]
			end
			cnvobj:rotateFlipItems(items,refX,refY,para)
			cnvobj:refresh()
			return true	-- To set op mode to LUAGL
		end
		local function dummy() end
		local function startRotation()
			-- Remove the callback from the selection 
			sel.pauseSelection()
			sel.resumeSelection()
			popHelpText(helpID)
			if opptr then
				table.remove(op,opptr)
			end
			manageClicks({
					"Click at coordinate about which to rotate/flip"
				},{dummy,rotateItems},{dummy,dummy}
			)
		end
		-- first we need to select items
		if #sel.selListCopy() == 0 then
			-- No items so stop the selection and resume it with a callback which is called as soon as a selection is made.
			sel.pauseSelection()
			helpID = pushHelpText("Select items to rotate/flip")
			-- Setup operation entry
			opptr = #op + 1
			op[opptr] = {
				mode = "DEMOAPP",
				finish = function()
					popHelpText(helpID)
					table.remove(op,opptr)
					-- Remove the callback from the selection 
					sel.pauseSelection()
					sel.resumeSelection()
				end
			}
			sel.resumeSelection(startRotation)
		else
			startRotation()
		end	
	end
end

-- Zoom: the view is changed by the factor f (more than 1 zooms in) keeping its center in the center
local function zoomBy(f)
	local vp = cnvobj.viewPort
	local xm,xmax,ym,ymax = cnvobj:viewportPara(vp)
	local w,h = xmax-xm+1,ymax-ym+1
	local nw,nh = w/f,h/f
	if nw < 20 then
		return	-- Do not zoom in further than 20 units across the view
	end
	local cx,cy = xm+w/2,ym+h/2
	vp.xmin = math.floor(cx-nw/2)
	vp.xmax = math.floor(cx+nw/2)-1
	vp.ymin = math.floor(cy-nh/2)
	cnvobj:refresh()
end

local ZOOMFACTOR = 1.5
function zoomIn()
	zoomBy(ZOOMFACTOR)
end

function zoomOut()
	zoomBy(1/ZOOMFACTOR)
end

-- Back to the start view: 1 database unit per pixel with the origin at the bottom left
function zoomReset()
	cnvobj.viewPort = {
		xmin = 0,
		ymin = 0,
		xmax = cnvobj.width-1
	}
	cnvobj:refresh()
end

-- Zoom to show the whole drawing with a margin of 10%
function zoomFit()
	local xmin,ymin,xmax,ymax = cnvobj:drawingExtent()
	if not xmin then
		return zoomReset()	-- nothing drawn
	end
	local w,h = cnvobj.width,cnvobj.height
	local zoom = math.max((xmax-xmin+1)/w,(ymax-ymin+1)/h)*1.1	-- database units per pixel
	if zoom*w < 20 then
		zoom = 20/w		-- the same limit as zoomIn
	end
	local cx,cy = (xmin+xmax)/2,(ymin+ymax)/2
	local vw = math.floor(zoom*w)
	cnvobj.viewPort = {
		xmin = math.floor(cx-vw/2),
		xmax = math.floor(cx-vw/2)+vw-1,
		ymin = math.floor(cy-zoom*h/2),
	}
	cnvobj:refresh()
end

function GUI.toolbar.buttons.zoomFitButton:action()
	zoomFit()
end

function GUI.toolbar.buttons.zoomInButton:action()
	zoomIn()
end

function GUI.toolbar.buttons.zoomOutButton:action()
	zoomOut()
end

function GUI.toolbar.buttons.zoomResetButton:action()
	zoomReset()
end

-- Show the terminal window (closing it only hides it)
function GUI.toolbar.buttons.terminalButton:action()
	LTframe:Show(true)
	LTframe:Raise()
end

-- Key press handler. c is the key code (letters in lower case unless shift is pressed). Returns true if the key was used
local K = {
	LEFT = wx.WXK_LEFT,
	RIGHT = wx.WXK_RIGHT,
	UP = wx.WXK_UP,
	DOWN = wx.WXK_DOWN,
	ESC = wx.WXK_ESCAPE,
	bracketleft = string.byte("["),
	bracketright = string.byte("]"),
}
local function keyPress(c)
	--print("Key pressed MAIN DIALOG")
	if c < 255 then
		print("Pressed "..string.char(c))
		local map = {
			r = 90,
			e = 180,
			w = 270,
			h = "h",
			v = "v"
		}
		if map[string.char(c)] then
			rotateFlip(map[string.char(c)])
			return true 
		end
	end
	if c == K.LEFT then
		-- Change the viewport and refresh
		-- Move the viewport 10% to the left
		local vp = cnvobj.viewPort
		local dx = vp.xmax - vp.xmin + 1
		local shift = math.floor(dx/10)
		vp.xmin = vp.xmin - shift
		vp.xmax = vp.xmax - shift
		cnvobj:refresh()
		return true 
	elseif c == K.RIGHT then
		-- Change the viewport and refresh
		-- Move the viewport 10% to the right
		local vp = cnvobj.viewPort
		local dx = vp.xmax - vp.xmin + 1
		local shift = math.floor(dx/10)
		vp.xmin = vp.xmin + shift
		vp.xmax = vp.xmax + shift
		cnvobj:refresh()
		return true 
	elseif c == K.DOWN then
		-- Change the viewport and refresh
		-- Move the viewport 10% to the down
		local vp = cnvobj.viewPort
		local xm,xmax,ym,ymax,zoom = cnvobj:viewportPara(vp)
		
		local dy = ymax - ym + 1
		local shift = math.floor(dy/10)
		vp.ymin = vp.ymin - shift
		cnvobj:refresh()	
		return true 
	elseif c == K.UP then
		-- Change the viewport and refresh
		-- Move the viewport 10% to the up
		local vp = cnvobj.viewPort
		local xm,xmax,ym,ymax,zoom = cnvobj:viewportPara(vp)
		
		local dy = ymax - ym + 1
		local shift = math.floor(dy/10)
		vp.ymin = vp.ymin + shift
		cnvobj:refresh()				
		return true 
	elseif c == K.bracketleft then
		zoomOut()
		return true
	elseif c == K.bracketright then
		zoomIn()
		return true
	elseif c == K.ESC then
		-- Check if any operation is going on
		if #op > 0 then
			-- End the operation
			local mode = op[#op].mode
			op[#op].finish()
			if mode == "LUAGL" then
				unre.doUndo(true)	-- Skip Redo
			end
			cnvobj:refresh()				
			return true 		
		end
		--print("ESCAPE pressed MAIN DIALOG")
	end
	return false
end

GUI.mainDlg:Connect(wx.wxEVT_CHAR_HOOK,function(event)
	-- Keys typed in the connector mode list are for the list
	if wx.wxWindow.FindFocus() == GUI.toolbar.buttons.connModeList.control then
		event:Skip()
		return
	end
	local c = event:GetKeyCode()
	if c >= string.byte("A") and c <= string.byte("Z") and not event:ShiftDown() then
		c = c + 32	-- lower case
	end
	if not keyPress(c) then
		event:Skip()
	end
end)

-- Show the mouse position in database coordinates on the status bar
local timer = wx.wxTimer(GUI.mainDlg)
GUI.mainDlg:Connect(wx.wxEVT_TIMER,function()
	local refX,refY = cnvobj:sCoor2dCoor(cnvobj:getMouseOnCanvas())	-- mouse position on canvas coordinates
	GUI.statBarR.title = "X="..refX..", Y="..refY
end)
timer:Start(50)

-- Closing the main window ends the application
GUI.mainDlg:Connect(wx.wxEVT_CLOSE_WINDOW,function(event)
	timer:Stop()
	LTframe:Destroy()
	event:Skip()
end)

GUI.mainDlg:Centre(wx.wxBOTH)
GUI.mainDlg:Show(true)
cnvobj.cnv:SetFocus()

wx.wxGetApp():MainLoop()
