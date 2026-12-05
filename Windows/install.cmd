@echo off
setlocal
cd /d "%~dp0"
start "" /wait "%~dp0PixelDuet.exe" --install
if errorlevel 1 exit /b 1
powershell.exe -NoProfile -NonInteractive -Command "$ErrorActionPreference='Stop'; $d=Join-Path $env:LOCALAPPDATA 'PixelDuet';$f=Join-Path $d 'PixelDuet.exe';$w=New-Object -ComObject WScript.Shell;foreach($p in @([Environment]::GetFolderPath('DesktopDirectory'),[Environment]::GetFolderPath('Programs'))){if($p){$l=$w.CreateShortcut((Join-Path $p 'Pixel Duet.lnk'));$l.TargetPath=$f;$l.WorkingDirectory=$d;$l.Save()}}"
if errorlevel 1 pause
