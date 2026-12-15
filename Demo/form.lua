-- A form dialog to ask for some values (wxLua). Used where the IUP version used iup.GetParam
--	form.ask(parent,title,fields) -> values or nil if cancelled
-- fields is an array of field definitions:
--	{label = <string>, kind = <kind>, value = <default>, ...}
-- kinds and their values:
--	"int"		integer. Optional min and max (default 0 and 10000)
--	"text"		single line text
--	"multiline"	text on several lines
--	"choice"	one of options (array of strings). The value is the 1 based index of the choice
--	"font"		a wxFont
--	"colour"	a {R,G,B} table
-- values is an array with the value of each field in the order of the fields
local wx = wx

local M = {}

function M.ask(parent,title,fields)
	local dlg = wx.wxDialog(parent or wx.NULL,wx.wxID_ANY,title,wx.wxDefaultPosition,wx.wxDefaultSize,wx.wxDEFAULT_DIALOG_STYLE+wx.wxRESIZE_BORDER)
	local grid = wx.wxFlexGridSizer(0,2,6,10)
	grid:AddGrowableCol(1)
	local controls = {}
	for i,f in ipairs(fields) do
		grid:Add(wx.wxStaticText(dlg,wx.wxID_ANY,f.label),0,wx.wxALIGN_CENTER_VERTICAL)
		local c
		if f.kind == "int" then
			c = wx.wxSpinCtrl(dlg,wx.wxID_ANY,"",wx.wxDefaultPosition,wx.wxDefaultSize,wx.wxSP_ARROW_KEYS,f.min or 0,f.max or 10000,f.value or 0)
		elseif f.kind == "text" then
			c = wx.wxTextCtrl(dlg,wx.wxID_ANY,f.value or "")
		elseif f.kind == "multiline" then
			c = wx.wxTextCtrl(dlg,wx.wxID_ANY,f.value or "",wx.wxDefaultPosition,wx.wxSize(250,60),wx.wxTE_MULTILINE)
		elseif f.kind == "choice" then
			c = wx.wxChoice(dlg,wx.wxID_ANY,wx.wxDefaultPosition,wx.wxDefaultSize,f.options)
			c:SetSelection((f.value or 1)-1)
		elseif f.kind == "font" then
			c = wx.wxFontPickerCtrl(dlg,wx.wxID_ANY,f.value or wx.wxNORMAL_FONT)
		elseif f.kind == "colour" then
			local v = f.value or {0,0,0}
			c = wx.wxColourPickerCtrl(dlg,wx.wxID_ANY,wx.wxColour(v[1],v[2],v[3]))
		else
			error("Unknown field kind "..tostring(f.kind))
		end
		controls[i] = c
		grid:Add(c,1,wx.wxEXPAND)
	end
	local vbox = wx.wxBoxSizer(wx.wxVERTICAL)
	vbox:Add(grid,1,wx.wxEXPAND+wx.wxALL,10)
	vbox:Add(dlg:CreateStdDialogButtonSizer(wx.wxOK+wx.wxCANCEL),0,wx.wxEXPAND+wx.wxLEFT+wx.wxRIGHT+wx.wxBOTTOM,10)
	dlg:SetSizerAndFit(vbox)
	dlg:Centre(wx.wxBOTH)
	local values
	if dlg:ShowModal() == wx.wxID_OK then
		values = {}
		for i,f in ipairs(fields) do
			local c = controls[i]
			if f.kind == "int" then
				values[i] = c:GetValue()
			elseif f.kind == "text" or f.kind == "multiline" then
				values[i] = c:GetValue()
			elseif f.kind == "choice" then
				values[i] = c:GetSelection()+1
			elseif f.kind == "font" then
				values[i] = c:GetSelectedFont()
			elseif f.kind == "colour" then
				local col = c:GetColour()
				values[i] = {col:Red(),col:Green(),col:Blue()}
			end
		end
	end
	dlg:Destroy()
	return values
end

return M
