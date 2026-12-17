-- Drawing colors are per item, so choosing a new color leaves earlier work intact.
local utility = require("lua-gl.utility")
local M = {}

local function recolored(attr,rgb)
	local copy = {}
	for key,value in pairs(attr) do
		copy[key] = value
	end
	copy.color = {rgb[1],rgb[2],rgb[3]}
	return copy
end

function M.forShape(canvas,shape,rgb)
	if rgb then
		return recolored(canvas:getVisualAttr({shape = shape}),rgb)
	end
end

-- The selection format is the same as for canvas:move and canvas:copy.
function M.apply(canvas,items,rgb)
	local changes = {}
	for _,entry in ipairs(items) do
		local item,attr,setAttr
		if entry.id then
			item = entry
			attr = canvas:getVisualAttr(item)
			setAttr = canvas.setObjVisualAttr
		else
			item = entry.conn.segments[entry.seg]
			local _,_,own = canvas:getVisualAttr(item)
			attr = own and own.attr or canvas:getVisualAttr(entry.conn)
			setAttr = canvas.setSegVisualAttr
		end
		local color = attr.color
		if color[1] ~= rgb[1] or color[2] ~= rgb[2] or color[3] ~= rgb[3] then
			local updated = recolored(attr,rgb)
			local ok,err = utility.validateVisualAttr(updated)
			if not ok then return nil,err end
			changes[#changes + 1] = {item = item, attr = updated, setAttr = setAttr}
		end
	end
	if #changes == 0 then return true end

	-- Validate first, then take one snapshot for the whole selection.
	local key = utility.undopre(canvas)
	for _,change in ipairs(changes) do
		change.setAttr(canvas,change.item,change.attr)
	end
	utility.undopost(canvas,key)
	return true
end

return M
