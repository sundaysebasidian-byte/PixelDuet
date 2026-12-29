# Source-only inert A/B driver. Run only on an explicitly owned isolated
# Windows hosted desktop after the independently reviewed plan is authorized.
param(
 [Parameter(Mandatory)][string]$Baseline,
 [Parameter(Mandatory)][string]$BaselineSHA256,
 [Parameter(Mandatory)][string]$Candidate,
 [Parameter(Mandatory)][string]$Evidence,
 [Parameter(Mandatory)][string]$AuthorizedContractSHA256
)
$ErrorActionPreference='Stop'
$contract='611b6f0888cbe8231f77edb78482fb7bf44934972c28f81f0a6f511cb66128f8'
if($AuthorizedContractSHA256 -cne $contract -or (Get-FileHash (Join-Path $PSScriptRoot 'PREREG-PROPOSED.md') -Algorithm SHA256).Hash.ToLowerInvariant() -cne $contract){throw 'Exact approved contract required'}
if($env:GITHUB_ACTIONS -cne 'true' -or $env:RUNNER_OS -cne 'Windows' -or $env:RUNNER_ARCH -cne 'X64'){throw 'Owned hosted Windows x64 only'}
if($PSVersionTable.PSEdition -ne 'Desktop'){throw 'Use inbox Windows PowerShell 5.1 as in the accepted native smoke'}
if($BaselineSHA256 -cnotmatch '^[0-9a-f]{64}$'){throw 'Independently pinned baseline digest required'}
$CandidateSHA256='39d9df2a6ecd0ce7294e901e0d86764721acfc87a9b6e92b387ae4dffbbc6c5a'
$Baseline=(Resolve-Path -LiteralPath $Baseline).Path;$Candidate=(Resolve-Path -LiteralPath $Candidate).Path
if($Baseline -eq $Candidate -or (Get-FileHash -LiteralPath $Baseline).Hash.ToLowerInvariant() -cne $BaselineSHA256 -or (Get-FileHash -LiteralPath $Candidate).Hash.ToLowerInvariant() -cne $CandidateSHA256){throw 'Exact distinct input binaries required'}
$hostTemp=(Resolve-Path -LiteralPath $env:RUNNER_TEMP).Path.TrimEnd('\')+'\'
$Evidence=[IO.Path]::GetFullPath($Evidence)
if(!$Evidence.StartsWith($hostTemp,[StringComparison]::OrdinalIgnoreCase) -or (Test-Path -LiteralPath $Evidence)){throw 'Fresh evidence root under hosted runner temp required'}
New-Item -ItemType Directory -Path $Evidence | Out-Null
Add-Type -AssemblyName System.Drawing
Add-Type -ReferencedAssemblies System.Drawing -TypeDefinition (Get-Content -LiteralPath (Join-Path $PSScriptRoot 'native.cs') -Raw)
$prefix='PixelDuet.Win32.Desktop';$zero=[IntPtr]::Zero
function Save-JSON($Object,[string]$Path){$Object|ConvertTo-Json -Depth 18|Set-Content -Encoding UTF8 -LiteralPath $Path}
function Journal($Object,[string]$Path){
 [IO.File]::AppendAllText($Path,($Object|ConvertTo-Json -Depth 10 -Compress)+"`n",(New-Object Text.UTF8Encoding($false)))
}
function Require([bool]$V,[string]$Reason){if(!$V){throw $Reason}}
function Owner([Diagnostics.Process]$Proc,[IntPtr]$H,[bool]$Visible=$true){Require (!$Proc.HasExited -and $H -ne $zero -and [DuetPerfNative]::Owner($H) -eq $Proc.Id) 'Actual window owner/lifetime mismatch';if($Visible){Require ([DuetPerfNative]::IsWindowVisible($H)) 'Actual pet window not visible'}}
function W($title){[DuetPerfNative]::FindWindow($prefix,$title)}
function Pets-Valid($Proc,$Ctl,$Pets){
 Owner $Proc $Ctl $false
 for($i=0;$i -lt 2;$i++){Owner $Proc $Pets[$i];$r=[DuetPerfNative]::Bounds($Pets[$i]);Require ((($r.Rt-$r.L) -eq 64) -and (($r.B-$r.T) -eq 56) -and ([DuetPerfNative]::GetDpiForWindow($Pets[$i]) -eq 96)) 'Actual unexpected DPI/window dimensions'}
}
function No-Children($Proc){Require ([DuetPerfNative]::Children($Proc.Id) -eq 0) 'Unexpected child process'}
function Wait-At($Clock,[int]$Due){while($Clock.Elapsed.TotalMilliseconds -lt $Due){$left=$Due-$Clock.Elapsed.TotalMilliseconds;Start-Sleep -Milliseconds ([math]::Max(1,[int][math]::Floor($left)))}}
function Mark-Sample($Proc,$Ctl,$Pets,$Clock,$Due){
 $measurementStart=$Clock.Elapsed.TotalMilliseconds
 Pets-Valid $Proc $Ctl $Pets
 $card=[DuetPerfNative]::Card($Proc.Id);Require ($card -eq $zero -or ![DuetPerfNative]::IsWindowVisible($card)) 'Unexpected vitals overlay during fixed workload'
 $children=[DuetPerfNative]::Children($Proc.Id);Require ($children -eq 0) 'Unexpected owned child during sample'
 $Proc.Refresh()
 $row=[ordered]@{SlotMS=$Due;SampleStartMS=$measurementStart;AtMS=$Clock.Elapsed.TotalMilliseconds;PID=$Proc.Id;CPUTicks=$Proc.TotalProcessorTime.Ticks;Children=$children;WorkingSet=$Proc.WorkingSet64;PrivateBytes=$Proc.PrivateMemorySize64;Controller=$Ctl.ToInt64();Orange=$Pets[0].ToInt64();Cat=$Pets[1].ToInt64()}
 $row['SampleEndMS']=$Clock.Elapsed.TotalMilliseconds
 return $row
}
function Photo($Proc,$H,$File){Owner $Proc $H;[DuetPerfNative]::Photo($H,$File);Owner $Proc $H;Require ((Get-Item -LiteralPath $File).Length -gt 0) 'Actual frame missing';(Get-FileHash -LiteralPath $File -Algorithm SHA256).Hash.ToLowerInvariant()}
function Phase($Proc,$Ctl,$Pets,$RunDir,[string]$Name,[int]$DurationMS,[bool]$Active){
 $phaseDir=Join-Path $RunDir $Name;New-Item -ItemType Directory -Path $phaseDir | Out-Null
 $journal=Join-Path $phaseDir 'journal.jsonl';Journal ([ordered]@{Kind='phase-start';Name=$Name;PID=$Proc.Id}) $journal
 $samples=[Collections.Generic.List[object]]::new();$actions=[Collections.Generic.List[object]]::new()
 $events=[Collections.Generic.List[object]]::new();$failure=$null
 for($at=0;$at -le $DurationMS;$at+=250){$events.Add([pscustomobject]@{Due=$at;Order=0;Kind='sample';Slot=-1;Pet=-1})}
 if($Active){for($i=0;$i -lt 16;$i++){
  $down=500+2500*$i;$pet=$i%2
  foreach($e in @(@(0,1,'down'),@(90,2,'up'),@(350,3,'frame0'),@(750,4,'frame1'))){$events.Add([pscustomobject]@{Due=$down+[int]$e[0];Order=[int]$e[1];Kind=[string]$e[2];Slot=$i;Pet=$pet})}
 }}
 $started=$false;$clock=$null;$ambientStart=$null;$ambientEnd=$null;$beginPhoto=@();$endPhoto=@();$lastForeground=$zero;$held=$zero;$cancelledCapture=$null
 try{
  Pets-Valid $Proc $Ctl $Pets;No-Children $Proc;Require ([DuetPerfNative]::KeysClear()) 'Unexpected held keyboard/mouse state'
  $card=[DuetPerfNative]::Card($Proc.Id);Require ([DuetPerfNative]::MoveOutside($Pets[0],$Pets[1],$card)) 'Could not park outside owned windows'
  if(!$Active){for($i=0;$i -lt 2;$i++){$f=Join-Path $phaseDir ("idle-start-$i.png");Journal @{Kind='idle-start-begin';Pet=$i} $journal;$v=@{Pet=$i;Name=[IO.Path]::GetFileName($f);SHA256=(Photo $Proc $Pets[$i] $f)};$beginPhoto+= $v;Journal @{Kind='idle-start-end';Row=$v} $journal}}
  $ambientStart=[DuetPerfNative]::Ambient();$clock=[Diagnostics.Stopwatch]::StartNew();$started=$true
  foreach($event in ($events|Sort-Object Due,Order)){
   Wait-At $clock $event.Due
   $before=$clock.Elapsed.TotalMilliseconds
   Require (($before-$event.Due) -le 200) 'First timed event missed >200ms'
   if($event.Kind -eq 'sample'){$row=Mark-Sample $Proc $Ctl $Pets $clock $event.Due;Journal @{Kind='sample';Row=$row} $journal;$row.SampleEndMS=$clock.Elapsed.TotalMilliseconds;$samples.Add($row);continue}
   $h=$Pets[$event.Pet];Owner $Proc $h
   $raw=[ordered]@{Slot=$event.Slot;Pet=$event.Pet;Kind=$event.Kind;DueMS=$event.Due;AtMS=$before;PID=$Proc.Id;HWND=$h.ToInt64();Accepted=$false}
   Journal @{Kind='action-begin';Row=$raw} $journal
   try{
    if($event.Kind -eq 'down'){
     Require ([DuetPerfNative]::KeysClear()) 'Unexpected held input before down'
     $r=[DuetPerfNative]::Bounds($h);$x=[int](($r.L+$r.Rt)/2);$y=[int](($r.T+$r.B)/2)
     $lastForeground=[DuetPerfNative]::Foreground();Require ([DuetPerfNative]::Hit($h,$x,$y)) 'Owner center occluded before click'
     Require ([DuetPerfNative]::SetCursorPos($x,$y)) 'Owned cursor move failed'
     $c=[DuetPerfNative]::Cursor();Require ($c.X -eq $x -and $c.Y -eq $y -and [DuetPerfNative]::Hit($h,$c.X,$c.Y)) 'Cursor actual destination not owned'
     Require ([DuetPerfNative]::Foreground() -eq $lastForeground -and [DuetPerfNative]::KeysClear()) 'Foreground or physical input changed'
     Require ([DuetPerfNative]::DispatchButton($h,0x201,1)) 'Owned down delivery failed';$held=$h;$raw['Foreground']=$lastForeground.ToInt64();$raw['Cursor']=@($c.X,$c.Y)
    }elseif($event.Kind -eq 'up'){
     Require ([DuetPerfNative]::Foreground() -eq $lastForeground -and [DuetPerfNative]::KeysClear()) 'Unexpected foreground/input before up'
     Require ([DuetPerfNative]::DispatchButton($h,0x202,0)) 'Owned up delivery failed';$held=$zero
     $card=[DuetPerfNative]::Card($Proc.Id);Require ([DuetPerfNative]::MoveOutside($Pets[0],$Pets[1],$card)) 'Cursor return outside failed'
     $raw['Foreground']=$lastForeground.ToInt64()
    }else{
     $f=Join-Path $phaseDir ("slot-{0:D2}-{1}.png" -f $event.Slot,$event.Kind)
     $raw['Name']=[IO.Path]::GetFileName($f);$raw['SHA256']=Photo $Proc $h $f
    }
    $raw['AfterMS']=$clock.Elapsed.TotalMilliseconds;Require ($raw.AfterMS-$event.Due -le 200) 'Actual owned event completion missed >200ms';$raw['Accepted']=$true
   }finally{$actions.Add($raw);Journal @{Kind='action-end';Row=$raw} $journal}
  }
  $ambientEnd=[DuetPerfNative]::Ambient();Pets-Valid $Proc $Ctl $Pets;No-Children $Proc
  if(!$Active){for($i=0;$i -lt 2;$i++){$f=Join-Path $phaseDir ("idle-end-$i.png");Journal @{Kind='idle-end-begin';Pet=$i} $journal;$v=@{Pet=$i;Name=[IO.Path]::GetFileName($f);SHA256=(Photo $Proc $Pets[$i] $f)};$endPhoto+= $v;Journal @{Kind='idle-end-end';Row=$v} $journal}}
 }catch{$failure=$_.Exception.Message;throw}
 finally{
  if($held -ne $zero){
   try{Owner $Proc $held;$cancelledCapture=[DuetPerfNative]::DispatchButton($held,0x1f,0)}catch{$cancelledCapture=$false}
  }
  $phase=[ordered]@{Name=$Name;PID=$Proc.Id;DurationExpectedMS=$DurationMS;Started=$started;Failure=$failure;Completed=(!$failure -and $started);Samples=@($samples.ToArray());Actions=@($actions.ToArray());AmbientStart=$ambientStart;AmbientEnd=$ambientEnd;IdleStart=$beginPhoto;IdleEnd=$endPhoto;CancelledCapture=$cancelledCapture}
  Save-JSON $phase (Join-Path $phaseDir 'phase.json');Journal @{Kind='phase-end';Completed=$phase.Completed;Failure=$failure} $journal
 }
}
function Run-One([int]$Index,[string]$Label,[string]$Exe,[string]$SHA){
 Require ((Get-FileHash -LiteralPath $Exe).Hash.ToLowerInvariant() -ceq $SHA) 'Input EXE changed'
 Require ((W 'PixelDuet.Controller') -eq $zero) 'A copy is already running; decline before launch'
 $rd=Join-Path $Evidence ("run-{0}-{1}" -f $Index,$Label);New-Item -ItemType Directory -Path $rd|Out-Null
 $profile=Join-Path $rd 'isolated-user';$conf=Join-Path $profile 'PixelDuet';New-Item -ItemType Directory -Path $conf -Force|Out-Null
 $pref='{"Behavior":1,"Outfits":[0,0],"Reduce":false,"Automatic":false}'
 [IO.File]::WriteAllText((Join-Path $conf 'preferences.json'),$pref,(New-Object Text.UTF8Encoding($false)))
 $p=$null;$ctl=$zero;$pets=$null;Save-JSON @{Index=$Index;Label=$Label;ExecutableSHA256=$SHA;ProfilePrefs=$pref} (Join-Path $rd 'run-start.json');$problem=$null;$normalClose=$false;$policyStart=$null;$policyEnd=$null;$powerStart=$null;$powerEnd=$null;$startupMS=$null;$warmupMS=$null
 try{
  $policyStart=[DuetPerfNative]::MotionPolicy();$powerStart=[DuetPerfNative]::PowerPolicy()
  $cfg=New-Object Diagnostics.ProcessStartInfo;$cfg.FileName=$Exe;$cfg.UseShellExecute=$false;$cfg.EnvironmentVariables['LOCALAPPDATA']=$profile
  $p=[Diagnostics.Process]::Start($cfg);Require ($null -ne $p) 'Owned process start failed'
  $starting=[Diagnostics.Stopwatch]::StartNew()
  while($starting.Elapsed.TotalSeconds -lt 12){
   Require (!$p.HasExited) 'Owned process exited during startup'
   $ctl=W 'PixelDuet.Controller';$o=W 'Pixel Duet · Orange';$c=W 'Pixel Duet · Cat'
   if($ctl -ne $zero -and $o -ne $zero -and $c -ne $zero -and [DuetPerfNative]::Owner($ctl) -eq $p.Id -and [DuetPerfNative]::Owner($o) -eq $p.Id -and [DuetPerfNative]::Owner($c) -eq $p.Id -and [DuetPerfNative]::IsWindowVisible($o) -and [DuetPerfNative]::IsWindowVisible($c)){$pets=@($o,$c);break}
   Start-Sleep -Milliseconds 60
  }
  Require ($null -ne $pets) 'Actual owned startup not ready';$startupMS=$starting.Elapsed.TotalMilliseconds;Pets-Valid $p $ctl $pets;Save-JSON @{PID=$p.Id;Controller=$ctl.ToInt64();Orange=$pets[0].ToInt64();Cat=$pets[1].ToInt64();StartupMS=$startupMS} (Join-Path $rd 'run-owner.json')
  $card=[DuetPerfNative]::Card($p.Id);Require ([DuetPerfNative]::MoveOutside($pets[0],$pets[1],$card)) 'Warm cursor parking failed';$warm=[Diagnostics.Stopwatch]::StartNew();Start-Sleep -Seconds 5;$warmupMS=$warm.Elapsed.TotalMilliseconds
  Phase $p $ctl $pets $rd 'idle' 20000 $false
  Phase $p $ctl $pets $rd 'active' 40000 $true
  $policyEnd=[DuetPerfNative]::MotionPolicy();$powerEnd=[DuetPerfNative]::PowerPolicy();Require (($policyStart -join ',') -ceq ($policyEnd -join ',') -and ($powerStart -join ',') -ceq ($powerEnd -join ',')) 'Actual motion/high contrast/power policy changed'
 }catch{$problem=$_.Exception.Message;throw}
 finally{
  if($p -and !$p.HasExited){
   if($ctl -ne $zero -and [DuetPerfNative]::Owner($ctl) -eq $p.Id){$null=[DuetPerfNative]::Send($ctl,0x10,0)}
   $normalClose=$p.WaitForExit(3000)
   if(!$normalClose){$p.Kill();$null=$p.WaitForExit(5000)}
  }
  $exit=$null;if($p -and $p.HasExited){$exit=$p.ExitCode}
  $run=[ordered]@{Index=$Index;Label=$Label;ExecutableSHA256=$SHA;PID=if($p){$p.Id}else{$null};PolicyStart=$policyStart;PolicyEnd=$policyEnd;PowerStart=$powerStart;PowerEnd=$powerEnd;StartupMS=$startupMS;WarmupMS=$warmupMS;Problem=$problem;NormalClose=$normalClose;ExitCode=$exit;ProfilePrefs=$pref;Completed=(!$problem -and $normalClose -and $exit -eq 0)}
  Save-JSON $run (Join-Path $rd 'run.json')
  if(!$problem -and !$run.Completed){throw 'Owned close not normal'}
 }
}
$oldDPI=[DuetPerfNative]::SetThreadDpiAwarenessContext([IntPtr](-4));$original=[DuetPerfNative]::Cursor()
try{
 Require ([DuetPerfNative]::KeysClear()) 'Ambient input held before matrix'
 $matrix=@('A','A','A','B','B','A')
 for($i=0;$i -lt 6;$i++){if($matrix[$i] -eq 'A'){Run-One $i 'A' $Baseline $BaselineSHA256}else{Run-One $i 'B' $Candidate $CandidateSHA256}}
 Save-JSON ([ordered]@{ContractSHA256=$contract;BaselineSHA256=$BaselineSHA256;CandidateSHA256=$CandidateSHA256;Sequence=$matrix;DriverComplete=$true;OfficialRun=$env:GITHUB_RUN_ID;OfficialAttempt=$env:GITHUB_RUN_ATTEMPT;OfficialCheckout=$env:GITHUB_SHA;GoToolchain='external independently checked baseline + accepted candidate 1.27.5';NativeScope='owned isolated native desktop performance; no install or release'}) (Join-Path $Evidence 'matrix.json')
}finally{
 $null=[DuetPerfNative]::SetCursorPos($original.X,$original.Y)
 if($oldDPI -ne $zero){$null=[DuetPerfNative]::SetThreadDpiAwarenessContext($oldDPI)}
}
