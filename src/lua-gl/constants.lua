-- Backend independent constants of lua-gl
-- The engine, the drawing data and the host application only ever use these values. The graphical backend (lua-gl.guifw)
-- maps them to the values of the framework it uses, so the same drawing data works with any backend.
-- Enumerations are strings so that they read well in saved files. Font styles are bit flags that can be added together.

local M = {
	-- Mouse buttons
	BUTTON1 = 1,		-- Left mouse button
	BUTTON2 = 2,		-- Middle mouse button
	BUTTON3 = 3,		-- Right mouse button

	-- Line styles (a line style can also be a table of dash and gap lengths in pixels, see getNonFilledObjAttrFunc)
	CONTINUOUS = "CONTINUOUS",
	DASHED = "DASHED",
	DOTTED = "DOTTED",
	DASH_DOT = "DASH_DOT",
	DASH_DOT_DOT = "DASH_DOT_DOT",
	-- Line join
	MITER = "MITER",
	BEVEL = "BEVEL",
	ROUND = "ROUND",
	-- Line cap
	CAPFLAT = "CAPFLAT",
	CAPSQUARE = "CAPSQUARE",
	CAPROUND = "CAPROUND",
	-- Back opacity (whether the gaps of a hatch or stipple fill show the background color or are transparent)
	OPAQUE = "OPAQUE",
	TRANSPARENT = "TRANSPARENT",
	-- Fill style
	SOLID = "SOLID",
	HOLLOW = "HOLLOW",
	STIPPLE = "STIPPLE",
	HATCH = "HATCH",
	PATTERN = "PATTERN",
	-- Hatch style
	HORIZONTAL = "HORIZONTAL",
	VERTICAL = "VERTICAL",
	FDIAGONAL = "FDIAGONAL",
	BDIAGONAL = "BDIAGONAL",
	CROSS = "CROSS",
	DIAGCROSS = "DIAGCROSS",
	-- Font style bit flags. PLAIN is 0, the others can be added e.g. BOLD+ITALIC
	PLAIN = 0,
	BOLD = 1,
	ITALIC = 2,
	UNDERLINE = 4,
	STRIKEOUT = 8,
	-- Text alignment: which point of the text box is placed on the text coordinate
	NORTH = "NORTH",
	SOUTH = "SOUTH",
	EAST = "EAST",
	WEST = "WEST",
	NORTH_EAST = "NORTH_EAST",
	NORTH_WEST = "NORTH_WEST",
	SOUTH_EAST = "SOUTH_EAST",
	SOUTH_WEST = "SOUTH_WEST",
	CENTER = "CENTER",
	BASE_LEFT = "BASE_LEFT",
	BASE_CENTER = "BASE_CENTER",
	BASE_RIGHT = "BASE_RIGHT",
}

-- Groups of the constants used for validation and by the backends
M.LINESTYLES = {M.CONTINUOUS, M.DASHED, M.DOTTED, M.DASH_DOT, M.DASH_DOT_DOT}
M.JOINS = {M.MITER, M.BEVEL, M.ROUND}
M.CAPS = {M.CAPFLAT, M.CAPSQUARE, M.CAPROUND}
M.OPACITIES = {M.OPAQUE, M.TRANSPARENT}
M.FILLSTYLES = {M.SOLID, M.HOLLOW, M.STIPPLE, M.HATCH, M.PATTERN}
M.HATCHES = {M.HORIZONTAL, M.VERTICAL, M.FDIAGONAL, M.BDIAGONAL, M.CROSS, M.DIAGCROSS}
M.FONTSTYLES = {M.BOLD, M.ITALIC, M.UNDERLINE, M.STRIKEOUT}
M.ALIGNMENTS = {M.NORTH, M.SOUTH, M.EAST, M.WEST, M.NORTH_EAST, M.NORTH_WEST, M.SOUTH_EAST, M.SOUTH_WEST,
	M.CENTER, M.BASE_LEFT, M.BASE_CENTER, M.BASE_RIGHT}

return M
