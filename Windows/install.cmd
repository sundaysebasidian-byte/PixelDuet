@echo off
setlocal
cd /d "%~dp0"
powershell.exe -NoProfile -NonInteractive -Command "$ErrorActionPreference='Stop'; $d=Join-Path $env:LOCALAPPDATA 'PixelDuet';$f=Join-Path $d 'PixelDuet.exe';if(Get-Process -Name PixelDuet -ErrorAction SilentlyContinue | Where-Object {$_.Path -eq $f}){throw 'Quit Pixel Duet from the notification area before installing.'};New-Item -ItemType Directory -Path $d -Force|Out-Null;Copy-Item -LiteralPath '.\PixelDuet.exe' -Destination $f -Force; $w=New-Object -ComObject WScript.Shell; foreach($p in @([Environment]::GetFolderPath('DesktopDirectory'),[Environment]::GetFolderPath('Programs'))){if($p){$l=$w.CreateShortcut((Join-Path $p 'Pixel Duet.lnk'));$l.TargetPath=$f;$l.WorkingDirectory=$d;$l.Save()}};Start-Process -FilePath $f"
if errorlevel 1 pause
