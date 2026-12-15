experiments - Experiment scripts
testcaseN.lua	- file to be used with the Demoproject in Demo sub directory. Refer to the doc/Testing/Testing Cases compilation.doc for guidance on how to use the test cases to test the library interactively
testRouter.lua	- file to benchmark and test the router module
regress.lua	- regression test of the library: lua regress.lua <output directory> [iup|wx]. Logs the drawing data and saves an image after each scenario
regress_compare.lua	- compares two output directories of regress.lua: lua regress_compare.lua <dir1> <dir2>