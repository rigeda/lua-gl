# lua-gl

## Overview

Lua-GL is a graphical library to handle the hard parts of creating software like electronic schematic editor/flowchart creator/mind maps/block diagrams in Lua with just a few lines of code.

It manages a drawing made of objects (lines, rectangles, ellipses, arcs, text), ports on the objects and connectors between the ports. It provides the interactive operations on them (drawing, moving, dragging with the connectors following, routing connectors around blocking rectangles), undo, grouping, saving and loading, zooming and printing. The application builds its user interface and its own behavior on top of it using the API and hooks.

## Graphical backends

All the code that uses a GUI library is in one backend module. The rest of lua-gl uses only the backend interface, so the same engine runs with any of them:

| Module | Library | Use |
|---|---|---|
| `lua-gl.guifw_wx` | [wxLua](https://github.com/pkulchenko/wxlua) | applications (default) |
| `lua-gl.guifw_iup` | [IUP and CD](https://www.tecgraf.puc-rio.br/iup/) | applications |
| `lua-gl.guifw_headless` | none | scripts, tests, making SVG files of drawings |

`lua-gl.guifw` selects the backend: the one the application put in `package.loaded["lua-gl.guifw"]` before loading lua-gl, else wx if wxLua is loaded, IUP if iuplua is loaded, else wx. The backend interface is documented at the top of `src/lua-gl/guifw_iup.lua`; a new backend (another GUI library, a mobile platform) is one module providing those functions.

The graphical constants (line styles, fill styles, alignments, mouse buttons) are lua-gl's own (`src/lua-gl/constants.lua`, also available as `cnvobj.GRAPHICS` and `cnvobj.MOUSE`). Each backend maps them to its library, so drawings saved with one backend load with any other.

## Quick start (wxLua)

```lua
require("wx")
local LGL = require("lua-gl")

local frame = wx.wxFrame(wx.NULL, wx.wxID_ANY, "lua-gl")
local cnvobj = LGL.new{parent = frame, width = 700, height = 500, grid_x = 10, grid_y = 10,
	snapGrid = true, gridVisibility = true}
local sizer = wx.wxBoxSizer(wx.wxVERTICAL)
sizer:Add(cnvobj.cnv, 1, wx.wxEXPAND)	-- cnvobj.cnv is the canvas window
frame:SetSizerAndFit(sizer)

-- Two blocks with a port each and a connector between them
local b1 = cnvobj:drawObj("RECT", {{x = 100, y = 100}, {x = 200, y = 250}})
local b2 = cnvobj:drawObj("RECT", {{x = 450, y = 200}, {x = 550, y = 350}})
cnvobj:addPort(200, 180, b1.id)
cnvobj:addPort(450, 280, b2.id)
cnvobj:drawConnector({{start_x = 200, start_y = 180, end_x = 450, end_y = 280}})

frame:Show(true)
-- Let the user move the first block: it follows the mouse until the next click
cnvobj:dragObj({b1})
wx.wxGetApp():MainLoop()
```

The database coordinates of the drawing have y upwards. `cnvobj.viewPort = {xmin = , ymin = , xmax = }` sets the visible part (pan and zoom) and `cnvobj:drawingExtent()` gives the extent of the drawing.

## Temporary styles

Use `setStyle` to change the display without editing the saved drawing or adding undo steps. Objects and wires use the same order of precedence.

1. If the item has attributes saved with `setObjVisualAttr`, `setSegVisualAttr` or `setConnVisualAttr`, Lua-GL uses them in full.
2. If only a temporary style is set, Lua-GL applies it over the defaults.
3. If neither is set, Lua-GL uses the default appearance.

For wires, Lua-GL checks the segment before its connector at each step. A selection highlight then replaces only the color, preserving the chosen line width, font and other attributes.

```lua
local line = cnvobj:drawObj("LINE", {{x = 100, y = 300}, {x = 200, y = 300}})
local label = cnvobj:drawObj("TEXT", {{x = 200, y = 320}}, {text = "Load"})
cnvobj:setStyle(line, {color = {0, 100, 200}, width = 3})
cnvobj:setStyle(label, {color = {180, 40, 20}, size = 20})
cnvobj:refresh()

-- Later, restore just the line and leave the label styled.
cnvobj:setStyle(line, nil)
cnvobj:refresh()
```

`cnvobj:clearStyles()` clears all temporary styles, including those on connectors and segments. Refresh the canvas to see the change.

## Logging

Give lua-gl a [LuaLogging](https://github.com/lunarmodules/lualogging) logger (or any object with its methods) with the `logger` option of `lua-gl.new`. lua-gl logs the mouse events and the operation receiving them, operations starting and ending, hooks, undo recording, re-entrant events and errors with their traceback. See `src/lua-gl/logger.lua`.

## Tests

From the `test` directory:

	lua regress.lua <output directory> [iup|wx|headless]
	lua regress_compare.lua <directory 1> <directory 2>

`regress.lua` runs the test cases, loads the sample drawings, drives the interactive operations and logs the drawing data and an image after each step. `regress_compare.lua` compares two runs, for example before and after a change. The headless backend needs no window. See `test/Readme.txt`.

## Demo application

`Demo/DemoProject.lua` (run it from the `Demo` directory) is a drawing application built with lua-gl and wxLua, with a Lua terminal to use the lua-gl API from the command line. See `Demo/README.md`.

## Dependencies

* [Lua](https://www.lua.org/) 5.2 or later
* [tableUtils](https://github.com/aryajur/tableUtils)
* [bit](https://github.com/aryajur/bit)
* the GUI library of the backend: [wxLua](https://github.com/pkulchenko/wxlua) or [IUP and CD](https://www.tecgraf.puc-rio.br/iup/) (none for the headless backend)
* optional: [LuaLogging](https://github.com/lunarmodules/lualogging) for logging

The Demo also uses [LuaTerminal](https://github.com/aryajur/LuaTerminal) and [subModSearcher](https://github.com/aryajur/subModSearcher).

## Resources

[Documentation](https://github.com/Deepak123bharat/lua-gl/wiki)

[Demo Project](https://github.com/rigeda/lua-gl/blob/master/Demo/DemoProject.lua)

## Get in Touch
Gitter: https://gitter.im/Lua-GL/
