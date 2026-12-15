-- A list to pick items from, shown at the mouse pointer (wxLua). Used where the IUP version used iupcFocusDialog
--	pickList.popup(parent,items,opts)
-- items is an array of strings. opts:
--	multiple = <boolean>	several items can be picked
--	selected = <table>		selected[i] true for the items picked at the start
--	onDone = function(value)	called when the user is done: with the DONE button, Enter, a double click (single pick)
--								or by clicking elsewhere (the list loses the focus).
--								value is as the IUP list value: the 1 based index of the picked item (0 for none),
--								or with multiple a string with a "+" for each picked item and a "-" for the others
--	onCancel = function()	called if the user presses Escape
-- Only one of onDone and onCancel is called, once.
local wx = wx

local M = {}

function M.popup(parent,items,opts)
	opts = opts or {}
	local pos = wx.wxGetMousePosition()
	local dlg = wx.wxDialog(parent or wx.NULL,wx.wxID_ANY,"",pos,wx.wxDefaultSize,wx.wxBORDER_SIMPLE+wx.wxSTAY_ON_TOP)
	local lines = #items < 5 and #items or 5
	local list = wx.wxListBox(dlg,wx.wxID_ANY,wx.wxDefaultPosition,wx.wxDefaultSize,items,opts.multiple and wx.wxLB_MULTIPLE or wx.wxLB_SINGLE)
	list:SetMinSize(wx.wxSize(list:GetBestSize():GetWidth()+20,list:GetCharHeight()*lines+8))
	for i = 1,#items do
		if opts.selected and opts.selected[i] then
			list:SetSelection(i-1)
		end
	end
	local doneButton = wx.wxButton(dlg,wx.wxID_OK,"DONE")
	local vbox = wx.wxBoxSizer(wx.wxVERTICAL)
	vbox:Add(list,1,wx.wxEXPAND)
	vbox:Add(doneButton,0,wx.wxEXPAND)
	dlg:SetSizerAndFit(vbox)

	local finished
	local function value()
		local _,sel = list:GetSelections()
		local picked = {}
		for _,i in ipairs(sel or {}) do
			picked[i+1] = true
		end
		if opts.multiple then
			local s = ""
			for i = 1,#items do
				s = s..(picked[i] and "+" or "-")
			end
			return s
		end
		for i = 1,#items do
			if picked[i] then return i end
		end
		return 0
	end
	local function finish(cancel)
		if finished then return end
		finished = true
		local v = not cancel and value()
		dlg:Destroy()
		if cancel then
			if opts.onCancel then opts.onCancel() end
		elseif opts.onDone then
			opts.onDone(v)
		end
	end

	doneButton:Connect(wx.wxEVT_COMMAND_BUTTON_CLICKED,function() finish() end)
	if not opts.multiple then
		list:Connect(wx.wxEVT_COMMAND_LISTBOX_DOUBLECLICKED,function() finish() end)
	end
	dlg:Connect(wx.wxEVT_CHAR_HOOK,function(event)
		local k = event:GetKeyCode()
		if k == wx.WXK_ESCAPE then
			finish(true)
		elseif k == wx.WXK_RETURN or k == wx.WXK_NUMPAD_ENTER then
			finish()
		else
			event:Skip()
		end
	end)
	dlg:Connect(wx.wxEVT_ACTIVATE,function(event)
		if not event:GetActive() then
			finish()
		end
		event:Skip()
	end)
	dlg:Connect(wx.wxEVT_CLOSE_WINDOW,function() finish(true) end)
	dlg:Show(true)
	list:SetFocus()
	return dlg
end

return M
