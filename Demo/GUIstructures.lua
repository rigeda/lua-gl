-- All the Main tables of the Program: the main window with the toolbars and the status bar (wxLua)
--
-- The toolbar buttons are Lua objects in GUI.toolbar.buttons. The application sets their action function:
--	function GUI.toolbar.buttons.saveButton:action() ... end		(a toggle button gets its new state: action(v) with v = 1 or 0)
-- and can change these fields of a button, which update the toolbar:
--	image	the wxBitmap (or wx art ID string) of the button
--	tip		the tool tip
--	active	"YES" or "NO" to enable or disable the button
--	value	"ON" or "OFF" for a toggle button
-- GUI.toolbar.buttons.connModeList is a drop down list: action(text,item,state) with item the 1 based index of the choice
-- The status bar fields are GUI.statBarL, GUI.statBarM and GUI.statBarR: set their title field to show a text.
-- GUI.mainArea is the panel for the canvas: create the canvas with it as the parent and add it with GUI.addCanvas(cnv)

local wx = wx
local colorPicker = require("colorPicker")

local ICONSIZE = wx.wxSize(32,32)

-- The GUI structure
local GUI = {
	_VERSION = "1.26.12.14",
	images = nil,	-- To Load the images
	toolbar = {
		buttons = {},	-- The button objects
		top = nil,		-- top toolbar (wxToolBar)
		right = nil,	-- right toolbar (wxToolBar)
	},		-- toolbar ends
	mainDlg = nil,		-- the main window (wxFrame)
	mainArea = nil,		-- Main area where the canvas is (wxPanel)
	statBarL = nil,	-- Status Bar left: help text
	statBarM = nil,	-- Status Bar middle: selection count
	statBarR = nil,	-- Status Bar right: the mouse coordinates
}

GUI.images = require("images")

GUI.mainDlg = wx.wxFrame(wx.NULL,wx.wxID_ANY,"Lua-gl library demo application "..GUI._VERSION)
do
	local icon = wx.wxIcon()
	icon:CopyFromBitmap(GUI.images.appIcon)
	GUI.mainDlg:SetIcon(icon)
end

--------------------------------------------------------------------------------------------------------
-- Toolbar buttons
--------------------------------------------------------------------------------------------------------
local nextID = wx.wxID_HIGHEST + 1

-- Function to get the bitmap of an image field value: a wxBitmap or a wx art ID string
local function bitmapOf(image)
	if type(image) == "string" then
		return wx.wxArtProvider.GetBitmap(image,wx.wxART_TOOLBAR,ICONSIZE)
	end
	return image
end

-- Fields of a button that change the toolbar
local apply = {
	image = function(b,v)
		local tool = b.tb:FindById(b.id)
		tool:SetNormalBitmap(bitmapOf(v))
		b.tb:Realize()
	end,
	tip = function(b,v)
		b.tb:SetToolShortHelp(b.id,v)
	end,
	active = function(b,v)
		b.tb:EnableTool(b.id,v ~= "NO")
	end,
	value = function(b,v)
		b.tb:ToggleTool(b.id,v == "ON")
	end,
}

local buttonMeta = {
	__index = function(b,k)
		return b._v[k]
	end,
	__newindex = function(b,k,v)
		if apply[k] then
			b._v[k] = v
			if b.tb then
				apply[k](b,v)
			end
		else
			rawset(b,k,v)
		end
	end,
}

-- Function to make a button object. def = {image=,tip=,toggle=true,value="ON",active="NO"}
local function button(def)
	local b = setmetatable({_v = {}, id = nextID, toggle = def.toggle},buttonMeta)
	nextID = nextID + 1
	b._v.image = def.image
	b._v.tip = def.tip
	b._v.active = def.active or "YES"
	b._v.value = def.value or "OFF"
	return b
end

-- Function to add the buttons to a toolbar
local function addButtons(tb,list)
	tb:SetToolBitmapSize(ICONSIZE)
	for i = 1,#list do
		local b = list[i]
		if b == "|" then
			tb:AddSeparator()
		elseif b.control then
			tb:AddControl(b.control)
		else
			b.tb = tb
			if b.toggle then
				tb:AddCheckTool(b.id,"",bitmapOf(b.image),wx.wxNullBitmap,b.tip or "")
			else
				tb:AddTool(b.id,"",bitmapOf(b.image),b.tip or "")
			end
			tb:Connect(b.id,wx.wxEVT_COMMAND_TOOL_CLICKED,function(event)
				if b.toggle then
					b._v.value = event:IsChecked() and "ON" or "OFF"
				end
				if b.action then
					b:action(b.toggle and (event:IsChecked() and 1 or 0) or nil)
				end
			end)
		end
	end
	tb:Realize()
	-- Apply the states given at creation
	for i = 1,#list do
		local b = list[i]
		if type(b) == "table" and b.tb then
			if b.active == "NO" then apply.active(b,"NO") end
			if b.toggle and b.value == "ON" then apply.value(b,"ON") end
		end
	end
end

local images = GUI.images
GUI.toolbar.buttons = {
	lineButton = button{image=images.line,tip="Draw a Line object"},	-- Button to draw line
	rectButton = button{image=images.rectangle,tip="Draw a Rectangle object"},	-- Button to draw rectangle
	fRectButton = button{image=images.filledrectangle,tip="Draw a Filled Rectangle object"},	-- Button to draw filled rectangle
	bRectButton = button{image=images.blockingrectangle,tip="Draw a blocking rectangle"},	-- Button to draw blocking rectangle
	elliButton = button{image=images.ellipse,tip="Draw an Ellipse object"},	-- Button to draw ellipse
	fElliButton = button{image=images.filledellipse,tip="Draw a Filled Ellipse object"},	-- Button to draw filled ellipse
	saveButton = button{image=wx.wxART_FILE_SAVE,tip="Save to file"},	-- Button to save drawing
	loadButton = button{image=wx.wxART_FILE_OPEN,tip="Load from file"},	-- Button to load drawing
	snapGridButton = button{image=images.ongrid,tip="Set snapping off"},
	showGridButton = button{image=images.grid,tip="Turn off grid",toggle=true,value="ON"},
	xygrid = button{image=images.xygrid,tip="Change Grid size"},
	showBlockingRect = button{image=images.blockingRectVisible,tip = "Show blocking rectangles",toggle=true,value="ON"},
	dragButton = button{image=images.drag,tip="Drag Element"},
	moveButton = button{image=images.move,tip="Move Element"},
	groupButton = button{image=images.group,tip="Group Objects"},
	portButton = button{image=images.port,tip="Add Port"},
	refreshButton = button{image="wxART_REFRESH",tip="Refresh Screen"},
	zoomInButton = button{image=images.zoomIn,tip="Zoom in (])"},
	zoomOutButton = button{image=images.zoomOut,tip="Zoom out ([)"},
	zoomResetButton = button{image=images.zoomReset,tip="Reset the zoom and position to the start view"},
	zoomFitButton = button{image=images.zoomFit,tip="Zoom to fit the drawing in the window"},
	terminalButton = button{image=images.terminal,tip="Show the Lua terminal"},
	connButton = button{image=images.connector,tip="Draw connector"},
	connModeList = {
		control = nil,	-- the wxChoice, made below
	},
	newButton = button{image=wx.wxART_NEW,tip="New Drawing"},
	checkButton = button{image=wx.wxART_TICK_MARK,tip="Run Custom function"},
	textButton = button{image = images.T,tip="Add Text"},
	arcButton = button{image = images.arc,tip="Draw Arc"},
	filledarcButton = button{image=images.filledarc,tip = "Draw sector"},
	printButton = button{image=wx.wxART_PRINT,tip="Print Drawing"},
	undoButton = button{image=wx.wxART_UNDO,tip="Undo",active="NO"},
	redoButton = button{image=wx.wxART_REDO,tip="Redo",active="NO"},
	copyButton = button{image=wx.wxART_COPY,tip="Copy"},
	addComponentButton = button{image=images.addcomponent,tip = "Add a file linked diagram"},
	delButton = button{image=wx.wxART_DELETE,tip="Delete"},
	attachObj = button{image=images.attachObj,tip="Attach Object to connector"}
}		-- buttons ends

local B = GUI.toolbar.buttons

GUI.toolbar.top = wx.wxToolBar(GUI.mainDlg,wx.wxID_ANY,wx.wxDefaultPosition,wx.wxDefaultSize,wx.wxTB_HORIZONTAL+wx.wxTB_FLAT+wx.wxTB_NODIVIDER)
B.colorPicker = colorPicker.new(GUI.toolbar.top,nil,"Color...")
B.colorPicker.control:SetToolTip("Recolor selected items and choose the color for new items")
-- The connector mode drop down list
do
	local choices = {"Manual","Manual Orthogonal","Guided Orthogonal","Auto Router"}
	local ch = wx.wxChoice(GUI.toolbar.top,wx.wxID_ANY,wx.wxDefaultPosition,wx.wxDefaultSize,choices)
	ch:SetSelection(0)
	B.connModeList.control = ch
	ch:Connect(wx.wxEVT_COMMAND_CHOICE_SELECTED,function(event)
		if B.connModeList.action then
			local item = ch:GetSelection() + 1
			B.connModeList:action(choices[item],item,1)
		end
	end)
end
addButtons(GUI.toolbar.top,{
	B.newButton,
	B.saveButton,
	B.loadButton,
	B.snapGridButton,
	B.showGridButton,
	B.xygrid,
	B.showBlockingRect,
	B.refreshButton,
	B.zoomInButton,
	B.zoomOutButton,
	B.zoomResetButton,
	B.zoomFitButton,
	B.copyButton,
	B.delButton,
	B.checkButton,
	B.printButton,
	B.undoButton,
	B.redoButton,
	B.colorPicker,
	B.connModeList,
	B.terminalButton,
})

GUI.toolbar.right = wx.wxToolBar(GUI.mainDlg,wx.wxID_ANY,wx.wxDefaultPosition,wx.wxDefaultSize,wx.wxTB_VERTICAL+wx.wxTB_FLAT+wx.wxTB_NODIVIDER)
addButtons(GUI.toolbar.right,{
	B.lineButton,
	B.rectButton,
	B.fRectButton,
	B.bRectButton,
	B.elliButton,
	B.fElliButton,
	B.arcButton,
	B.filledarcButton,
	B.textButton,
	B.portButton,
	B.connButton,
	B.addComponentButton,
	"|",
	B.dragButton,
	B.moveButton,
	B.groupButton,
	B.attachObj,
})

--------------------------------------------------------------------------------------------------------
-- Main area and status bar
--------------------------------------------------------------------------------------------------------
GUI.mainArea = wx.wxPanel(GUI.mainDlg,wx.wxID_ANY)
GUI.mainArea:SetSizer(wx.wxBoxSizer(wx.wxVERTICAL))

-- Function to put the canvas (created with GUI.mainArea as the parent) in the main area
function GUI.addCanvas(cnv)
	GUI.mainArea:GetSizer():Add(cnv,1,wx.wxEXPAND)
	GUI.mainDlg:Fit()
	GUI.mainDlg:SetMinSize(GUI.mainDlg:GetSize())	-- To limit the minimum size of the window to the natural size
end

do
	local sb = GUI.mainDlg:CreateStatusBar(3)
	-- Status bar field object: set its title to show a text
	local function field(i,text)
		local f = {_title = text}
		sb:SetStatusText(text,i)
		return setmetatable(f,{
			__index = function(t,k) if k == "title" then return t._title end end,
			__newindex = function(t,k,v)
				if k == "title" then
					t._title = v
					sb:SetStatusText(tostring(v or ""),i)
				else
					rawset(t,k,v)
				end
			end,
		})
	end
	GUI.statBarL = field(0,"Ready")
	GUI.statBarM = field(1,"")
	GUI.statBarR = field(2,"")
end

do
	local hbox = wx.wxBoxSizer(wx.wxHORIZONTAL)
	hbox:Add(GUI.mainArea,1,wx.wxEXPAND)
	hbox:Add(GUI.toolbar.right,0,wx.wxEXPAND)
	local vbox = wx.wxBoxSizer(wx.wxVERTICAL)
	vbox:Add(GUI.toolbar.top,0,wx.wxEXPAND)
	vbox:Add(hbox,1,wx.wxEXPAND)
	GUI.mainDlg:SetSizer(vbox)
end

--------------------------------------------------------------------------------------------------------
-- Dialog helpers
--------------------------------------------------------------------------------------------------------

-- Function to show an error message
function GUI.errorMessage(title,text)
	wx.wxMessageBox(text,title,wx.wxOK+wx.wxICON_ERROR,GUI.mainDlg)
end

-- Function to ask for a .dia file name. mode is "OPEN" or "SAVE". Returns the path or nil if cancelled
function GUI.fileDialog(mode,title)
	local style = mode == "SAVE" and (wx.wxFD_SAVE+wx.wxFD_OVERWRITE_PROMPT) or (wx.wxFD_OPEN+wx.wxFD_FILE_MUST_EXIST)
	local dlg = wx.wxFileDialog(GUI.mainDlg,title,"","","Demo Files (*.dia)|*.dia|All files (*.*)|*.*",style)
	local path
	if dlg:ShowModal() == wx.wxID_OK then
		path = dlg:GetPath()
		if mode == "SAVE" and not path:lower():match("%.dia$") and dlg:GetFilterIndex() == 0 then
			path = path..".dia"
		end
	end
	dlg:Destroy()
	return path
end

return GUI
