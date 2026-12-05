# Isolated desktop acceptance for the shipped binary. Only PixelDuet windows receive
# button messages. The pointer is restored and no running copy is interrupted.
param([Parameter(Mandatory)][string]$Exe,[Parameter(Mandatory)][string]$Evidence)
if ($PSVersionTable.PSEdition -eq 'Core') {
 $legacy=Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
 if(!(Test-Path -LiteralPath $legacy)){throw 'This native smoke harness requires Windows PowerShell 5.1 and its inbox System.Drawing assembly.'}
 & $legacy -NoProfile -NonInteractive -File $PSCommandPath -Exe $Exe -Evidence $Evidence
 exit $LASTEXITCODE
}
$ErrorActionPreference='Stop'
$Exe=(Resolve-Path -LiteralPath $Exe).Path
New-Item -ItemType Directory -Path $Evidence -Force|Out-Null
$Evidence=(Resolve-Path -LiteralPath $Evidence).Path
Add-Type -AssemblyName System.Drawing
Add-Type -ReferencedAssemblies System.Drawing -TypeDefinition @'
using System;
using System.Drawing;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;
using System.Text;
public static class DuetSmoke {
  [StructLayout(LayoutKind.Sequential)]public struct P{public int X,Y;}
  [StructLayout(LayoutKind.Sequential)]public struct R{public int L,T,Rt,B;}
  [DllImport("user32",CharSet=CharSet.Unicode)]public static extern IntPtr FindWindow(string c,string n);
  [DllImport("user32",CharSet=CharSet.Unicode)]public static extern int GetWindowText(IntPtr w,StringBuilder b,int n);
  [DllImport("user32")]public static extern uint GetWindowThreadProcessId(IntPtr w,out uint id);
  [DllImport("user32")]public static extern bool IsWindowVisible(IntPtr w);
  [DllImport("user32")]public static extern bool GetWindowRect(IntPtr w,out R r);
  [DllImport("user32")]public static extern bool SetCursorPos(int x,int y);
  [DllImport("user32")]public static extern bool GetCursorPos(out P p);
  [DllImport("user32")]public static extern IntPtr WindowFromPoint(P p);
  [DllImport("user32")]public static extern bool PostMessage(IntPtr w,uint m,IntPtr a,IntPtr b);
  [DllImport("user32")]public static extern bool SetProcessDpiAwarenessContext(IntPtr c);
  [DllImport("user32")]public static extern IntPtr SetThreadDpiAwarenessContext(IntPtr c);
  [DllImport("user32")]public static extern bool PrintWindow(IntPtr w,IntPtr dc,uint flags);
  [DllImport("user32")]public static extern uint GetDpiForWindow(IntPtr w);
  public static int Owner(IntPtr w){uint p;GetWindowThreadProcessId(w,out p);return (int)p;}
  public static R Bounds(IntPtr w){R r;GetWindowRect(w,out r);return r;}
  public static P Cursor(){P p;GetCursorPos(out p);return p;}
  [StructLayout(LayoutKind.Sequential)]struct MI{public int Size;public R Monitor,Work;public uint Flags;}
  [DllImport("user32")]static extern IntPtr MonitorFromWindow(IntPtr h,uint flags);
  [DllImport("user32",CharSet=CharSet.Unicode)]static extern bool GetMonitorInfo(IntPtr h,ref MI m);
  public static bool MoveOutside(IntPtr a,IntPtr b,IntPtr c){
    MI m=new MI();m.Size=Marshal.SizeOf(typeof(MI));if(!GetMonitorInfo(MonitorFromWindow(a,2),ref m))return false;
    R area=m.Work;for(int i=0;i<5;i++)for(int j=0;j<5;j++){
      int x=area.L+8+(area.Rt-area.L-16)*i/4,y=area.T+8+(area.B-area.T-16)*j/4;
      P p=new P();p.X=x;p.Y=y;IntPtr h=WindowFromPoint(p);
      if(h!=a&&h!=b&&h!=c&&SetCursorPos(x,y)){P got=Cursor();h=WindowFromPoint(got);if(h!=a&&h!=b&&h!=c)return true;}
    }return false;}
  public static bool Hit(IntPtr h,int x,int y){P p=new P();p.X=x;p.Y=y;return WindowFromPoint(p)==h;}
  public static void Message(IntPtr h,uint m,int a){PostMessage(h,m,(IntPtr)a,IntPtr.Zero);}
  public static string Title(IntPtr h){var b=new StringBuilder(512);GetWindowText(h,b,b.Capacity);return b.ToString();}
  public static void Photo(IntPtr h,string path){R r=Bounds(h);using(var b=new Bitmap(r.Rt-r.L,r.B-r.T))using(var g=Graphics.FromImage(b)){IntPtr dc=g.GetHdc();bool ok;try{ok=PrintWindow(h,dc,1);}finally{g.ReleaseHdc(dc);}if(!ok)throw new Exception("PrintWindow failed");b.Save(path,ImageFormat.Png);}}
  public delegate bool E(IntPtr w,IntPtr p);
  [DllImport("user32")] static extern bool EnumWindows(E e,IntPtr p);
  public static string[] Owned(int pid){var items=new System.Collections.Generic.List<string>();EnumWindows((w,p)=>{if(Owner(w)==pid&&items.Count<12){var r=Bounds(w);var title=Title(w);if(title.Length>200)title=title.Substring(0,200);items.Add(title+" visible="+IsWindowVisible(w)+" rect="+r.L+","+r.T+","+r.Rt+","+r.B);}return true;},IntPtr.Zero);return items.ToArray();}
  public static IntPtr Card(int pid){IntPtr found=IntPtr.Zero;EnumWindows((w,p)=>{if(Owner(w)==pid&&Title(w).StartsWith("Pixel Duet • CPU")){found=w;return false;}return true;},IntPtr.Zero);return found;}
}
'@
$prefix='PixelDuet.Win32.Desktop';$zero=[IntPtr]::Zero
if([DuetSmoke]::FindWindow($prefix,'PixelDuet.Controller') -ne $zero){throw 'A copy is already running; the smoke test did not touch it.'}
$oldDPI=[DuetSmoke]::SetThreadDpiAwarenessContext([IntPtr](-4));$original=[DuetSmoke]::Cursor();$proc=$null
$fixture=Join-Path $Evidence 'isolated-user';$profile=Join-Path $fixture 'PixelDuet';New-Item -ItemType Directory -Path $profile -Force|Out-Null
# Quiet ensures a resting pet remains targetable during pointer assertions.
[IO.File]::WriteAllText((Join-Path $profile 'preferences.json'),'{"Behavior":1}',(New-Object Text.UTF8Encoding($false)))
function Wait-Until($operation,$reason){for($n=0;$n -lt 120;$n++){if($proc -and $proc.HasExited){throw ("App exited before "+$reason+" (exit "+$proc.ExitCode+")")};if(&$operation){return};Start-Sleep -Milliseconds 60};throw $reason}
try{
 $cfg=New-Object Diagnostics.ProcessStartInfo;$cfg.FileName=$Exe;$cfg.UseShellExecute=$false;$cfg.EnvironmentVariables['LOCALAPPDATA']=$fixture;$proc=[Diagnostics.Process]::Start($cfg)
 Wait-Until { $h=[DuetSmoke]::FindWindow($prefix,'PixelDuet.Controller');$h -ne $zero -and [DuetSmoke]::Owner($h) -eq $proc.Id } 'Controller did not start'
 $ctl=[DuetSmoke]::FindWindow($prefix,'PixelDuet.Controller')
 Wait-Until {
    $o=[DuetSmoke]::FindWindow($prefix,'Pixel Duet · Orange');$c=[DuetSmoke]::FindWindow($prefix,'Pixel Duet · Cat')
    if($o -eq $zero -or $c -eq $zero){return $false}
    if([DuetSmoke]::Owner($o) -ne $proc.Id -or [DuetSmoke]::Owner($c) -ne $proc.Id){return $false}
    $ro=[DuetSmoke]::Bounds($o);$rc=[DuetSmoke]::Bounds($c)
    return ([DuetSmoke]::IsWindowVisible($o) -and [DuetSmoke]::IsWindowVisible($c) -and $ro.Rt -gt $ro.L -and $rc.B -gt $rc.T)
 } 'Both pet windows did not become visible and nonempty'
 $orange=[DuetSmoke]::FindWindow($prefix,'Pixel Duet · Orange');$cat=[DuetSmoke]::FindWindow($prefix,'Pixel Duet · Cat')
 $r=[DuetSmoke]::Bounds($orange);$x=[int](($r.L+$r.Rt)/2);$y=[int](($r.T+$r.B)/2);if(![DuetSmoke]::Hit($orange,$x,$y)){throw 'Pet center not hit on this desktop (locked or occluded?)'}
 [DuetSmoke]::SetCursorPos($x,$y)|Out-Null
 Wait-Until {$c=[DuetSmoke]::Card($proc.Id);$c -ne $zero -and [DuetSmoke]::IsWindowVisible($c)} 'Hover did not show vitals'
 $card=[DuetSmoke]::Card($proc.Id);$cr=[DuetSmoke]::Bounds($card);[DuetSmoke]::SetCursorPos([int](($cr.L+$cr.Rt)/2),[int](($cr.T+$cr.B)/2))|Out-Null
 Start-Sleep -Milliseconds 850
 if(![DuetSmoke]::IsWindowVisible($card)){throw 'Card incorrectly disappeared on pet-to-card hover'}
 [DuetSmoke]::Photo($card,(Join-Path $Evidence 'vitals.png'));$reading=[DuetSmoke]::Title($card)
 if(![DuetSmoke]::MoveOutside($orange,$cat,$card)){throw 'Could not select a cursor position outside both pets and the card on this monitor'}
 Wait-Until {![DuetSmoke]::IsWindowVisible($card)} 'Card stayed open after leaving both windows'
 [DuetSmoke]::Photo($orange,(Join-Path $Evidence 'orange.png'));[DuetSmoke]::Photo($cat,(Join-Path $Evidence 'cat.png'))
 [DuetSmoke]::SetCursorPos($x,$y)|Out-Null;[DuetSmoke]::Message($orange,0x201,1);Start-Sleep -Milliseconds 90;[DuetSmoke]::Message($orange,0x202,0)
 Start-Sleep -Milliseconds 280;[DuetSmoke]::Photo($orange,(Join-Path $Evidence 'orange-click.png'))
 if((Get-FileHash (Join-Path $Evidence 'orange.png')).Hash -eq (Get-FileHash (Join-Path $Evidence 'orange-click.png')).Hash){throw 'Click did not change rendered artwork'}
 Start-Sleep -Milliseconds 1800;$r=[DuetSmoke]::Bounds($orange);$x=[int](($r.L+$r.Rt)/2);$y=[int](($r.T+$r.B)/2);[DuetSmoke]::SetCursorPos($x,$y)|Out-Null;[DuetSmoke]::Message($orange,0x201,1)
 Start-Sleep -Milliseconds 120;[DuetSmoke]::SetCursorPos($x-45,$y-38)|Out-Null;Start-Sleep -Milliseconds 150;[DuetSmoke]::Message($orange,0x202,0)
 Wait-Until {[math]::Abs([DuetSmoke]::Bounds($orange).L-$r.L) -gt 15} 'Drag did not move the pair'
 [DuetSmoke]::Message($ctl,0x218,18);Start-Sleep -Milliseconds 180
 $r=[DuetSmoke]::Bounds($orange);[DuetSmoke]::SetCursorPos([int](($r.L+$r.Rt)/2),[int](($r.T+$r.B)/2))|Out-Null
 Wait-Until {[DuetSmoke]::IsWindowVisible([DuetSmoke]::Card($proc.Id))} 'Hover unavailable after simulated resume notification'
 $proc.Refresh();[ordered]@{ExecutableSHA256=(Get-FileHash $Exe).Hash;Input='real cursor, button messages only to test-owned HWNDs';Resume='simulated power notification, no machine sleep';DPI=[DuetSmoke]::GetDpiForWindow($orange);Vitals=$reading;WorkingSetBytes=$proc.WorkingSet64;PrivateBytes=$proc.PrivateMemorySize64;Pass=$true}|ConvertTo-Json|Set-Content -Encoding UTF8 (Join-Path $Evidence 'result.json')
}catch{
 $problem=$_.Exception.Message
 if($proc){$proc.Refresh();$ended=$proc.HasExited;$exit=$null;$windows=@();if($ended){$exit=$proc.ExitCode}else{$windows=@([DuetSmoke]::Owned($proc.Id))}
 [ordered]@{Pass=$false;Problem=$problem;PID=$proc.Id;Exited=$ended;ExitCode=$exit;ExeSHA256=(Get-FileHash $Exe).Hash;Windows=$windows}|ConvertTo-Json -Depth 3|Set-Content -Encoding UTF8 (Join-Path $Evidence 'failure.json')}
 throw
}finally{
 [DuetSmoke]::SetCursorPos($original.X,$original.Y)|Out-Null
 if($proc -and !$proc.HasExited){$h=[DuetSmoke]::FindWindow($prefix,'PixelDuet.Controller');if([DuetSmoke]::Owner($h) -eq $proc.Id){[DuetSmoke]::Message($h,0x10,0)};if(!$proc.WaitForExit(3000)){$proc.Kill()}}
 if($oldDPI -ne $zero){[DuetSmoke]::SetThreadDpiAwarenessContext($oldDPI)|Out-Null}
}
