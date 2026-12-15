package = "lua-gl"
version = "scm-1"
source = {
	url = "git+https://github.com/rigeda/lua-gl.git",
}
description = {
	summary = "Library to make interactive diagram editors (schematics, flowcharts, block diagrams) in Lua",
	detailed = [[
		lua-gl manages a drawing of objects, ports and connectors with the interactive operations on them (drawing,
		moving, dragging with connector routing), undo, grouping, saving, loading, zooming and printing. The graphics
		go through a backend module: wxLua, IUP/CD or headless (no GUI, SVG output).
		It also needs the tableUtils and bit modules (https://github.com/aryajur/tableUtils, https://github.com/aryajur/bit)
		and the GUI library of the backend used.
	]],
	homepage = "https://github.com/rigeda/lua-gl",
	license = "MIT",
}
dependencies = {
	"lua >= 5.2",
}
build = {
	type = "builtin",
	modules = {
		["lua-gl"] = "src/lua-gl.lua",
		["lua-gl.CoordinateCalc"] = "src/lua-gl/CoordinateCalc.lua",
		["lua-gl.connector"] = "src/lua-gl/connector.lua",
		["lua-gl.constants"] = "src/lua-gl/constants.lua",
		["lua-gl.ellipse"] = "src/lua-gl/ellipse.lua",
		["lua-gl.events"] = "src/lua-gl/events.lua",
		["lua-gl.guifw"] = "src/lua-gl/guifw.lua",
		["lua-gl.guifw_headless"] = "src/lua-gl/guifw_headless.lua",
		["lua-gl.guifw_iup"] = "src/lua-gl/guifw_iup.lua",
		["lua-gl.guifw_wx"] = "src/lua-gl/guifw_wx.lua",
		["lua-gl.hooks"] = "src/lua-gl/hooks.lua",
		["lua-gl.line"] = "src/lua-gl/line.lua",
		["lua-gl.logger"] = "src/lua-gl/logger.lua",
		["lua-gl.objects"] = "src/lua-gl/objects.lua",
		["lua-gl.ports"] = "src/lua-gl/ports.lua",
		["lua-gl.rectangle"] = "src/lua-gl/rectangle.lua",
		["lua-gl.render"] = "src/lua-gl/render.lua",
		["lua-gl.router"] = "src/lua-gl/router.lua",
		["lua-gl.text"] = "src/lua-gl/text.lua",
		["lua-gl.utility"] = "src/lua-gl/utility.lua",
	},
}
