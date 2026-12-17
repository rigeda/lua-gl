-- A wx button with an RGB swatch. The optional action runs only on confirmation,
-- even when reapplying the current color to another selection.
local wx = wx
local M = {}

local function rgbOf(color)
	return {color:Red(),color:Green(),color:Blue()}
end

local function swatch(color)
	local bitmap = wx.wxBitmap(18,18,24)
	local dc = wx.wxMemoryDC()
	dc:SelectObject(bitmap)
	dc:SetPen(wx.wxPen(wx.wxColour(96,96,96),1,wx.wxPENSTYLE_SOLID))
	dc:SetBrush(wx.wxBrush(color,wx.wxBRUSHSTYLE_SOLID))
	dc:DrawRectangle(0,0,18,18)
	dc:SelectObject(wx.wxNullBitmap)
	dc:delete()
	return bitmap
end

function M.new(parent,initial,label)
	local button = wx.wxButton(parent,wx.wxID_ANY,label or "#000000")
	local picker = {control = button}
	local color

	function picker:setColor(rgb)
		color = wx.wxColour(rgb[1],rgb[2],rgb[3])
		button:SetBitmap(swatch(color))
		if not label then
			button:SetLabel(string.format("#%02X%02X%02X",rgb[1],rgb[2],rgb[3]))
		end
	end

	function picker:getColor()
		return rgbOf(color)
	end

	picker:setColor(initial or {0,0,0})
	button:SetInitialSize(button:GetBestSize())
	button:Connect(wx.wxEVT_COMMAND_BUTTON_CLICKED,function()
		local chosen = wx.wxGetColourFromUser(parent,color)
		if not chosen:IsOk() then return end
		local rgb = rgbOf(chosen)
		if picker.action and picker:action(rgb) == false then return end
		picker:setColor(rgb)
	end)
	return picker
end

return M
