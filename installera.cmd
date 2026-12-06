@echo off
rem Copies the mod into a game copy. Set MODS to ...\Binaries\Win64\ue4ss\Mods first; default is the game itself.
if "%MODS%"=="" set "MODS=H:\SteamLibrary\steamapps\common\Voyage\Voyage\Binaries\Win64\ue4ss\Mods"
robocopy "%~dp0RemoteSwitch" "%MODS%\RemoteSwitch" /E /XF pairs.txt /NJH /NJS /NDL /NP
type nul > "%MODS%\RemoteSwitch\enabled.txt"
