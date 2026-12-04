@echo off
rem Drag-and-drop launcher (Windows).
rem
rem   Double-click start.bat        -> a window opens; drag a .lua/.txt file
rem                                    into it and press Enter.
rem   Drag file(s) onto start.bat   -> obfuscates each one directly.
rem
rem For each input it writes <name>.obf.lua and a PRIVATE <name>.map.json
rem next to the original. Change PRESET / SEED just below to taste.

setlocal enabledelayedexpansion
title Luau Obfuscator
cd /d "%~dp0"

if not defined PRESET set "PRESET=balanced"
if not defined SEED set "SEED=default"

rem --- locate a Lua interpreter (first match wins) ---
set "LUA="
for %%L in (lua.exe lua5.4.exe lua54.exe luajit.exe lua5.1.exe lua53.exe) do (
  if not defined LUA (
    where %%L >nul 2>nul && set "LUA=%%L"
  )
)
if not defined LUA if exist "%~dp0lua\lua.exe" set "LUA=%~dp0lua\lua.exe"
if not defined LUA (
  echo.
  echo   No Lua interpreter was found on this PC.
  echo   Install one of these, then run start.bat again:
  echo       scoop install lua            ^(https://scoop.sh^)
  echo       choco install lua
  echo   ...or download lua.exe from https://luabinaries.sourceforge.net
  echo   and place it in a folder named "lua" next to this start.bat.
  echo.
  pause
  exit /b 1
)

rem --- if files were dragged onto the .bat, process them and exit ---
if not "%~1"=="" (
  for %%F in (%*) do call :process "%%~F"
  echo.
  echo Done.
  pause
  exit /b 0
)

rem --- otherwise, interactive drag-into-window loop ---
echo ==================================================
echo   Luau Obfuscator   (preset=%PRESET%  seed=%SEED%^)
echo   Drag a .lua/.txt file into this window + Enter.
echo   Press Enter on an empty line to quit.
echo ==================================================
:loop
echo.
set "INPUT="
set /p "INPUT=file> "
if not defined INPUT goto :end
call :process %INPUT%
goto :loop

:process
set "IN=%~1"
if "%IN%"=="" goto :eof
if not exist "%IN%" (
  echo   ! not found: %IN%
  goto :eof
)
set "OUT=%~dpn1.obf.lua"
set "MAP=%~dpn1.map.json"
echo   -^> "%OUT%"
"%LUA%" "%~dp0bin\obfuscate" --preset %PRESET% --seed %SEED% --map "%MAP%" --stats "%IN%" -o "%OUT%"
if errorlevel 1 (
  echo     FAILED ^(see message above^).
) else (
  echo     done.
)
goto :eof

:end
endlocal
