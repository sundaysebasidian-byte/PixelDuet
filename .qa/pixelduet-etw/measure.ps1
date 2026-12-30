# Distinct ETW scheduler calibration; reuse exact closed stable A/B binaries.
# No product build, no preview, no private user device.
param(
 [Parameter(Mandatory)][string]$Baseline,
 [Parameter(Mandatory)][string]$BaselineSHA256,
 [Parameter(Mandatory)][string]$Candidate,
 [Parameter(Mandatory)][string]$Evidence,
 [Parameter(Mandatory)][string]$Binding,
 [Parameter(Mandatory)][string]$Python,
 [Parameter(Mandatory)][string]$AuthorizedContractSHA256,
 [Parameter(Mandatory)][string]$Xperf,
 [Parameter(Mandatory)][string]$TraceRoot
)
$ErrorActionPreference='Stop'
$contract='153e8754988b00ed1da3db20f0623beff5683d1c9ec6f8d8852bfd988ced8c92'
if($AuthorizedContractSHA256 -cne $contract -or (Get-FileHash -LiteralPath (Join-Path $PSScriptRoot 'contract.json')).Hash.ToLowerInvariant() -cne $contract){throw 'Exact Git-object prospective contract required'}
if($env:GITHUB_ACTIONS -cne 'true' -or $env:RUNNER_OS -cne 'Windows' -or $env:RUNNER_ARCH -cne 'X64' -or $env:GITHUB_REPOSITORY -cne 'sundaysebasidian-byte/PixelDuet' -or $env:GITHUB_REF -cne 'refs/heads/qa/pixelduet-etw-occupancy-1231' -or $env:GITHUB_RUN_ATTEMPT -cne '1' -or [Diagnostics.Process]::GetCurrentProcess().SessionId -eq 0){throw 'Exact fresh owned hosted Windows x64 only'}
if($PSVersionTable.PSEdition -ne 'Desktop'){throw 'Use inbox Windows PowerShell 5.1 as in the accepted native smoke'}
$inputBinding=Get-Content -LiteralPath $Binding -Raw -Encoding UTF8|ConvertFrom-Json
$spec=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'contract.json') -Raw -Encoding UTF8|ConvertFrom-Json
$CandidateSHA256=$spec.inputs.candidateSHA256
$Baseline=(Resolve-Path -LiteralPath $Baseline).Path;$Candidate=(Resolve-Path -LiteralPath $Candidate).Path
if($inputBinding.schema-cne'pixelduet-etw-reused-input-v1'-or$inputBinding.checkout-cne$env:GITHUB_SHA-or$inputBinding.baselineSHA256-cne$spec.inputs.baselineSHA256-or$BaselineSHA256-cne$spec.inputs.baselineSHA256-or$inputBinding.candidateSHA256-cne$CandidateSHA256-or$inputBinding.baselineBytes-ne$spec.inputs.baselineBytes-or$inputBinding.candidateBytes-ne$spec.inputs.candidateBytes){throw 'Exact prior closed native input required'}
if($Baseline-eq$Candidate -or (Get-FileHash -LiteralPath $Baseline).Hash.ToLowerInvariant()-cne$BaselineSHA256 -or (Get-FileHash -LiteralPath $Candidate).Hash.ToLowerInvariant()-cne$CandidateSHA256 -or (Get-Item -LiteralPath $Baseline).Length-ne$inputBinding.baselineBytes -or (Get-Item -LiteralPath $Candidate).Length-ne$inputBinding.candidateBytes){throw 'Exact distinct prior stable binaries required'}
$hostTemp=(Resolve-Path -LiteralPath $env:RUNNER_TEMP).Path.TrimEnd('\')+'\'
$Evidence=[IO.Path]::GetFullPath($Evidence)
if(!$Evidence.StartsWith($hostTemp,[StringComparison]::OrdinalIgnoreCase) -or (Test-Path -LiteralPath $Evidence)){throw 'Fresh evidence root under hosted runner temp required'}
foreach($x in $Baseline,$Candidate,(Resolve-Path -LiteralPath $Binding).Path){if(!$x.StartsWith($hostTemp,[StringComparison]::OrdinalIgnoreCase)){throw 'official input outside runner temp'}}
New-Item -ItemType Directory -Path $Evidence | Out-Null
Add-Type -AssemblyName System.Drawing
if((Get-FileHash -LiteralPath (Join-Path $PSScriptRoot 'native.cs')).Hash.ToLowerInvariant()-cne'dbef08b93cbc928c0e1a43117920ba8dd1ed7cce6cdc3e03a3aba10fb9a4598c'-or(Get-FileHash -LiteralPath (Join-Path $PSScriptRoot 'owned-memory-accounting.cs')).Hash.ToLowerInvariant()-cne'419f2f6f8ec6a2eccaff80841cc4746622997a0429288d838719f267639c43f7'){throw 'Exact audited native/counter sources required'}
Add-Type -ReferencedAssemblies System.Drawing -TypeDefinition (Get-Content -LiteralPath (Join-Path $PSScriptRoot 'native.cs') -Raw -Encoding UTF8)
Add-Type -TypeDefinition (Get-Content -LiteralPath (Join-Path $PSScriptRoot 'owned-memory-accounting.cs') -Raw -Encoding UTF8)
$prefix='PixelDuet.Win32.Desktop';$zero=[IntPtr]::Zero
$script:heldOwner=$zero;$script:createdTime=[uint64]0;$script:ownerPID=[uint32]0
function Save-JSON($Object,[string]$Path){$Object|ConvertTo-Json -Depth 18|Set-Content -Encoding UTF8 -LiteralPath $Path}
function Journal($Object,[string]$Path){
 [IO.File]::AppendAllText($Path,($Object|ConvertTo-Json -Depth 10 -Compress)+"`n",(New-Object Text.UTF8Encoding($false)))
}
function Require([bool]$V,[string]$Reason){if(!$V){throw $Reason}}
function Owner([Diagnostics.Process]$Proc,[IntPtr]$H,[bool]$Visible=$true){Require (!$Proc.HasExited -and $H -ne $zero -and [DuetPerfNative]::Owner($H) -eq $Proc.Id) 'Actual window owner/lifetime mismatch';if($Visible){Require ([DuetPerfNative]::IsWindowVisible($H)) 'Actual pet window not visible'}}
function W($title){[DuetPerfNative]::FindWindow($prefix,$title)}
function Pets-Valid($Proc,$Ctl,$Pets,[bool]$Receipt=$false){
 Owner $Proc $Ctl $false
 for($i=0;$i -lt 2;$i++){Owner $Proc $Pets[$i];$r=[DuetPerfNative]::Bounds($Pets[$i]);$client=[DuetPerfNative]::ClientBounds($Pets[$i]);Require ((($r.Rt-$r.L)-eq64)-and(($r.B-$r.T)-eq56)-and(($client.Rt-$client.L)-eq64)-and(($client.B-$client.T)-eq56)-and([DuetPerfNative]::GetDpiForWindow($Pets[$i])-eq96)) 'Actual unexpected DPI/window/client dimensions';if($Receipt){[ordered]@{Pet=$i;DPI=[DuetPerfNative]::GetDpiForWindow($Pets[$i]);WindowWidth=$r.Rt-$r.L;WindowHeight=$r.B-$r.T;ClientWidth=$client.Rt-$client.L;ClientHeight=$client.B-$client.T}}}
}
function No-Children($Proc){Require ([DuetPerfNative]::Children($Proc.Id) -eq 0) 'Unexpected child process'}
function Wait-At($Clock,[int]$Due){while($Clock.Elapsed.TotalMilliseconds -lt $Due){$left=$Due-$Clock.Elapsed.TotalMilliseconds;Start-Sleep -Milliseconds ([math]::Max(1,[int][math]::Floor($left)))}}
function Native-OwnerSnapshot($Proc){
 Require ($Proc.Id-eq$script:ownerPID-and!$Proc.HasExited-and$Proc.Handle-eq$script:heldOwner) 'Held native owner changed'
 $v=[OwnedMemoryAccounting]::Snapshot($script:heldOwner,$script:ownerPID,$script:createdTime)
 Require ($v.PID-eq$Proc.Id-and$v.CreatedFileTime-eq$script:createdTime) 'Native owner identity'
 return $v
}
function Probe-Brackets($Proc,$RunDir){
 $clock=[Diagnostics.Stopwatch]::StartNew();$journal=Join-Path $RunDir 'counter-brackets.jsonl';$rows=[Collections.Generic.List[object]]::new()
 for($i=0;$i-lt8;$i++){
  Wait-At $clock ($i*100)
  $start=$clock.Elapsed.TotalMilliseconds;$Proc.Refresh()
  $a=@([long]$Proc.TotalProcessorTime.Ticks,[long]$Proc.WorkingSet64,[long]$Proc.PrivateMemorySize64);$n0=$clock.Elapsed.TotalMilliseconds
  $n=Native-OwnerSnapshot $Proc;$n1=$clock.Elapsed.TotalMilliseconds
  $Proc.Refresh();$b=@([long]$Proc.TotalProcessorTime.Ticks,[long]$Proc.WorkingSet64,[long]$Proc.PrivateMemorySize64);$end=$clock.Elapsed.TotalMilliseconds
  $mid=@([long]$n.CPU100ns,[long]$n.WorkingSetBytes,[long]$n.PrivateCommitBytes)
  $ok=$a[0]-le$mid[0]-and$mid[0]-le$b[0]
  foreach($k in 1,2){$ok=$ok-and$mid[$k]-gt0-and$mid[$k]%4096-eq0-and$mid[$k]-ge[math]::Min($a[$k],$b[$k])-and$mid[$k]-le[math]::Max($a[$k],$b[$k])}
  $row=[ordered]@{slot=$i;PID=$Proc.Id;CreatedFileTime=$script:createdTime.ToString();StartMS=$start;NativeStartMS=$n0;NativeEndMS=$n1;EndMS=$end;DotNetBefore=$a;Native=$mid;DotNetAfter=$b;Passed=$ok}
  Journal $row $journal;$rows.Add($row)
  Require $ok 'Actual native/.NET bracket mismatch; do not substitute counters'
 }
 Save-JSON ([ordered]@{Complete=$true;Count=$rows.Count;Rows=@($rows.ToArray());PID=$Proc.Id;CreatedFileTime=$script:createdTime.ToString()}) (Join-Path $RunDir 'counter-brackets.json')
}
function Mark-Sample($Proc,$Ctl,$Pets,$Clock,$Due){
 $measurementStart=$Clock.Elapsed.TotalMilliseconds
 $visual=@(Pets-Valid $Proc $Ctl $Pets $true)
 $card=[DuetPerfNative]::Card($Proc.Id);Require ($card -eq $zero -or ![DuetPerfNative]::IsWindowVisible($card)) 'Unexpected vitals overlay during fixed workload'
 $children=[DuetPerfNative]::Children($Proc.Id);Require ($children -eq 0) 'Unexpected owned child during sample'
 $measured=Native-OwnerSnapshot $Proc
 $row=[ordered]@{SlotMS=$Due;SampleStartMS=$measurementStart;AtMS=$Clock.Elapsed.TotalMilliseconds;PID=$Proc.Id;CreatedFileTime=$script:createdTime.ToString();CPUTicks=[long]$measured.CPU100ns;ProcessCycles=[uint64]$measured.ProcessCycles;Children=$children;WorkingSet=[long]$measured.WorkingSetBytes;PrivateBytes=[long]$measured.PrivateCommitBytes;Controller=$Ctl.ToInt64();Orange=$Pets[0].ToInt64();Cat=$Pets[1].ToInt64();VisualGeometry=$visual}
 $row['SampleEndMS']=$Clock.Elapsed.TotalMilliseconds
 return $row
}
function Photo($Proc,$H,$File){Owner $Proc $H;[DuetPerfNative]::Photo($H,$File);Owner $Proc $H;Require ((Get-Item -LiteralPath $File).Length -gt 0) 'Actual frame missing';(Get-FileHash -LiteralPath $File -Algorithm SHA256).Hash.ToLowerInvariant()}
function Phase($Proc,$Ctl,$Pets,$RunDir,[string]$Name,[int]$DurationMS,[bool]$Active,[int]$Slots=32){
 $phaseDir=Join-Path $RunDir $Name;New-Item -ItemType Directory -Path $phaseDir | Out-Null
 $journal=Join-Path $phaseDir 'journal.jsonl';Journal ([ordered]@{Kind='phase-start';Name=$Name;PID=$Proc.Id}) $journal
 $samples=[Collections.Generic.List[object]]::new();$actions=[Collections.Generic.List[object]]::new()
 $events=[Collections.Generic.List[object]]::new();$failure=$null
 for($at=0;$at -le $DurationMS;$at+=1000){$events.Add([pscustomobject]@{Due=$at;Order=0;Kind='sample';Slot=-1;Pet=-1})}
 if($DurationMS%1000){$events.Add([pscustomobject]@{Due=$DurationMS;Order=0;Kind='sample';Slot=-1;Pet=-1})}
 if($Active){for($i=0;$i -lt $Slots;$i++){
  $down=500+2500*$i+[int]$spec.clickOffsetsMS[$i];$pet=$i%2
  foreach($e in @(@(0,1,'down'),@(90,2,'up'),@(350,3,'frame0'),@(570,4,'frame1'))){$events.Add([pscustomobject]@{Due=$down+[int]$e[0];Order=[int]$e[1];Kind=[string]$e[2];Slot=$i;Pet=$pet})}
 }}
 $started=$false;$clock=$null;$startQPCBefore=$null;$startQPCAfter=$null;$ambientStart=$null;$ambientEnd=$null;$beginPhoto=@();$endPhoto=@();$lastForeground=$zero;$held=$zero;$cancelledCapture=$null
 try{
  Pets-Valid $Proc $Ctl $Pets;No-Children $Proc;Require ([DuetPerfNative]::KeysClear()) 'Unexpected held keyboard/mouse state'
  $card=[DuetPerfNative]::Card($Proc.Id);Require ([DuetPerfNative]::MoveOutside($Pets[0],$Pets[1],$card)) 'Could not park outside owned windows'
  if(!$Active){for($i=0;$i -lt 2;$i++){$f=Join-Path $phaseDir ("idle-start-$i.png");Journal @{Kind='idle-start-begin';Pet=$i} $journal;$v=@{Pet=$i;Name=[IO.Path]::GetFileName($f);SHA256=(Photo $Proc $Pets[$i] $f)};$beginPhoto+= $v;Journal @{Kind='idle-start-end';Row=$v} $journal}}
  $ambientStart=[DuetPerfNative]::Ambient();$startQPCBefore=[Diagnostics.Stopwatch]::GetTimestamp();$clock=[Diagnostics.Stopwatch]::StartNew();$startQPCAfter=[Diagnostics.Stopwatch]::GetTimestamp();$started=$true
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
     $raw['Name']=[IO.Path]::GetFileName($f);$raw['CaptureStartMS']=$clock.Elapsed.TotalMilliseconds;$raw['SHA256']=Photo $Proc $h $f;$raw['CaptureEndMS']=$clock.Elapsed.TotalMilliseconds
     if($event.Kind-eq'frame1'){
      Require ($actions.Count-gt0) 'Missing first exact capture'
      $first=$actions[$actions.Count-1]
      Require ($first.Kind-eq'frame0'-and$first.Slot-eq$raw.Slot-and$first.Pet-eq$raw.Pet-and$first.Accepted) 'Wrong first exact capture'
      Require (($raw.CaptureStartMS-$first.CaptureEndMS-ge120)-and($raw.CaptureEndMS-$first.CaptureStartMS-le320)) 'Capture separation outside prospective120..320ms'
     }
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
  $phase=[ordered]@{Name=$Name;PID=$Proc.Id;DurationExpectedMS=$DurationMS;StartQPCBefore=$startQPCBefore;StartQPCAfter=$startQPCAfter;QPCFrequency=[Diagnostics.Stopwatch]::Frequency;Started=$started;Failure=$failure;Completed=(!$failure -and $started);Samples=@($samples.ToArray());Actions=@($actions.ToArray());AmbientStart=$ambientStart;AmbientEnd=$ambientEnd;IdleStart=$beginPhoto;IdleEnd=$endPhoto;CancelledCapture=$cancelledCapture}
  Save-JSON $phase (Join-Path $phaseDir 'phase.json');Journal @{Kind='phase-end';Completed=$phase.Completed;Failure=$failure} $journal
 }
}
function Run-One([string]$Root,[int]$Index,[string]$Label,[string]$Exe,[string]$SHA,[bool]$Diagnostic){
 Require ((Get-FileHash -LiteralPath $Exe).Hash.ToLowerInvariant() -ceq $SHA) 'Input EXE changed'
 Require ((W 'PixelDuet.Controller') -eq $zero-and@(Get-Process -Name 'PixelDuet','Pixel Duet' -ErrorAction SilentlyContinue).Count-eq0-and[DuetPerfNative]::DefaultInputDesktop()) 'No fresh owned default desktop: decline before launch'
 $rd=Join-Path $Root ("run-{0}-{1}" -f $Index,$Label);New-Item -ItemType Directory -Path $rd|Out-Null
 $profile=Join-Path $rd 'isolated-user';$conf=Join-Path $profile 'PixelDuet';New-Item -ItemType Directory -Path $conf -Force|Out-Null
 $pref='{"Behavior":1,"Outfits":[0,0],"Reduce":false,"Automatic":false}'
 [IO.File]::WriteAllText((Join-Path $conf 'preferences.json'),$pref,(New-Object Text.UTF8Encoding($false)))
 $script:heldOwner=$zero;$script:createdTime=[uint64]0;$script:ownerPID=[uint32]0
 $p=$null;$ctl=$zero;$pets=$null;Save-JSON @{Index=$Index;Label=$Label;ExecutableSHA256=$SHA;ProfilePrefs=$pref} (Join-Path $rd 'run-start.json');$problem=$null;$normalClose=$false;$forcedStop=$false;$policyStart=$null;$policyEnd=$null;$powerStart=$null;$powerEnd=$null;$startupMS=$null;$warmupMS=$null
 try{
  $policyStart=[DuetPerfNative]::MotionPolicy();$powerStart=[DuetPerfNative]::PowerPolicy()
  $cfg=New-Object Diagnostics.ProcessStartInfo;$cfg.FileName=$Exe;$cfg.UseShellExecute=$false;$cfg.EnvironmentVariables['LOCALAPPDATA']=$profile
  $createQPCBefore=[Diagnostics.Stopwatch]::GetTimestamp();$p=[Diagnostics.Process]::Start($cfg);$createQPCAfter=[Diagnostics.Stopwatch]::GetTimestamp();Require ($null -ne $p) 'Owned process start failed'
  $script:ownerPID=[uint32]$p.Id;$script:heldOwner=$p.Handle;$script:createdTime=[uint64]$p.StartTime.ToUniversalTime().ToFileTimeUtc()
  $modulePath=$null;$moduleError=$null
  try{$modulePath=$p.MainModule.FileName;if($modulePath.Length-ge32768){$modulePath=$null;$moduleError='bounded optional MainModule path exceeded'}}catch{$moduleError=$_.Exception.Message;if($moduleError.Length-gt1024){$moduleError=$moduleError.Substring(0,1024)}}
  $expectedBytes=if($Label-ceq'A'){$inputBinding.baselineBytes}else{$inputBinding.candidateBytes}
  $typed=[ordered]@{Schema='pixelduet-held-process-image-proof-v3';PID=$p.Id;CreatedFileTime=$script:createdTime.ToString();ExpectedPath=$Exe;ExpectedPin=$SHA;ExpectedLength=$expectedBytes;MainModuleObserved=$modulePath;MainModuleError=$moduleError;ObservedImagePath=$null;ExpectedFinalPath=$null;ObservedFinalPath=$null;ExpectedFileID=$null;ObservedFileID=$null;ExpectedSHA256=$null;ObservedSHA256=$null;ExpectedBytes=0;ObservedBytes=0;Stage='proof-call';Error=$null;Passed=$false}
  try{
   $proof=[OwnedExecutableIdentity]::Read($script:heldOwner,$script:ownerPID,$script:createdTime,$Exe,$inputBinding.materialRoot,$SHA,[long]$expectedBytes)
   Require ($proof.PID-eq$p.Id-and$proof.CreatedFileTime-eq$typed.CreatedFileTime) 'typed owner identity mismatch'
   foreach($key in 'ObservedImagePath','ExpectedFinalPath','ObservedFinalPath','ExpectedFileID','ObservedFileID','ExpectedSHA256','ObservedSHA256','ExpectedBytes','ObservedBytes','Stage','Error','Passed'){$typed[$key]=$proof.$key}
  }catch{$typed.Error=$_.Exception.Message;if($typed.Error.Length-gt1024){$typed.Error=$typed.Error.Substring(0,1024)};$typed.Passed=$false}
  $proofPath=Join-Path $rd 'owner-image-check.json';Save-JSON $typed $proofPath
  Require ($typed.Passed-and$typed.Stage-ceq'complete') ('Actual held process image identity failed at '+$typed.Stage+': '+$typed.Error)
  Save-JSON ([ordered]@{PID=$p.Id;CreatedFileTime=$script:createdTime.ToString();ExecutableSHA256=$SHA;Executable=$Exe;Session=$p.SessionId;CreateQPCBefore=$createQPCBefore;CreateQPCAfter=$createQPCAfter;QPCFrequency=[Diagnostics.Stopwatch]::Frequency;OwnerImageProofSHA256=(Get-FileHash -LiteralPath $proofPath).Hash.ToLowerInvariant()}) (Join-Path $rd 'run-process.json')
  $null=Native-OwnerSnapshot $p
  $starting=[Diagnostics.Stopwatch]::StartNew()
  while($starting.Elapsed.TotalSeconds -lt 12){
   Require (!$p.HasExited) 'Owned process exited during startup'
   $ctl=W 'PixelDuet.Controller';$o=W ('Pixel Duet '+[char]0x00B7+' Orange');$c=W ('Pixel Duet '+[char]0x00B7+' Cat')
   if($ctl -ne $zero -and $o -ne $zero -and $c -ne $zero -and [DuetPerfNative]::Owner($ctl) -eq $p.Id -and [DuetPerfNative]::Owner($o) -eq $p.Id -and [DuetPerfNative]::Owner($c) -eq $p.Id -and [DuetPerfNative]::IsWindowVisible($o) -and [DuetPerfNative]::IsWindowVisible($c)){$pets=@($o,$c);break}
   Start-Sleep -Milliseconds 60
  }
  Require ($null -ne $pets) 'Actual owned startup not ready';$startupMS=$starting.Elapsed.TotalMilliseconds;$visual=@(Pets-Valid $p $ctl $pets $true);Save-JSON @{PID=$p.Id;CreatedFileTime=$script:createdTime.ToString();Controller=$ctl.ToInt64();Orange=$pets[0].ToInt64();Cat=$pets[1].ToInt64();StartupMS=$startupMS;VisualGeometry=$visual} (Join-Path $rd 'run-owner.json')
  $card=[DuetPerfNative]::Card($p.Id);Require ([DuetPerfNative]::MoveOutside($pets[0],$pets[1],$card)) 'Warm cursor parking failed';$warm=[Diagnostics.Stopwatch]::StartNew();Wait-At $warm 5000;$warmupMS=$warm.Elapsed.TotalMilliseconds
  Require ($warmupMS-ge5000-and$warmupMS-le5500) 'Actual warmup outside5000..5500ms'
  Probe-Brackets $p $rd
  Phase $p $ctl $pets $rd 'active' 80000 $true 32
  $policyEnd=[DuetPerfNative]::MotionPolicy();$powerEnd=[DuetPerfNative]::PowerPolicy();Require (($policyStart -join ',') -ceq ($policyEnd -join ',') -and ($powerStart -join ',') -ceq ($powerEnd -join ',')) 'Actual motion/high contrast/power policy changed'
 }catch{$problem=$_.Exception.Message;throw}
 finally{
  if($p -and !$p.HasExited){
   if($ctl -ne $zero -and [DuetPerfNative]::Owner($ctl) -eq $p.Id){$null=[DuetPerfNative]::Send($ctl,0x10,0)}
   $normalClose=$p.WaitForExit(3000)
   if(!$normalClose){
    try{
     $p.Refresh()
     if(!$p.HasExited){
      Require ($p.Id-eq$script:ownerPID-and$p.Handle-eq$script:heldOwner-and[uint64]$p.StartTime.ToUniversalTime().ToFileTimeUtc()-eq$script:createdTime) 'Refuse unowned forced stop'
      $p.Kill();$forcedStop=$true;$null=$p.WaitForExit(5000)
     }
    }catch{if(!$problem){$problem=$_.Exception.Message}}
   }
  }
  $exit=$null;$exitFileTime=$null;if($p -and $p.HasExited){$exit=$p.ExitCode;$exitFileTime=([uint64]$p.ExitTime.ToUniversalTime().ToFileTimeUtc()).ToString()}
  $remaining=@(Get-Process -Name 'PixelDuet','Pixel Duet' -ErrorAction SilentlyContinue).Count
  $run=[ordered]@{Index=$Index;Label=$Label;ExecutableSHA256=$SHA;PID=if($p){$p.Id}else{$null};CreatedFileTime=$script:createdTime.ToString();Remaining=$remaining;ExitFileTime=$exitFileTime;PolicyStart=$policyStart;PolicyEnd=$policyEnd;PowerStart=$powerStart;PowerEnd=$powerEnd;StartupMS=$startupMS;WarmupMS=$warmupMS;Problem=$problem;NormalClose=$normalClose;ForcedStop=$forcedStop;ExitCode=$exit;ProfilePrefs=$pref;Completed=(!$problem-and$normalClose-and!$forcedStop-and$exit-eq0-and$remaining-eq0)}
  Save-JSON $run (Join-Path $rd 'run.json')
  if(!$problem -and !$run.Completed){throw 'Owned close not normal'}
 }
}
function Trace-Idle {
 $list=& "$env:SystemRoot/System32/logman.exe" query -ets 2>&1
 Require ($LASTEXITCODE-eq0) 'Actual logger inventory failed'
 Require (!(($list|Out-String)-match'(?im)^\s*NT Kernel Logger\s')) 'Existing NT Kernel Logger; refuse to modify it'
}
function Xperf-Checked([string[]]$Arguments){
 & $Xperf @Arguments
 Require ($LASTEXITCODE-eq0) ('Xperf failed: '+($Arguments[0]))
}
$oldDPI=[DuetPerfNative]::SetThreadDpiAwarenessContext([IntPtr](-4));$original=[DuetPerfNative]::Cursor()
try{
 Require ([DuetPerfNative]::KeysClear()-and[DuetPerfNative]::DefaultInputDesktop()) 'Actual neutral default input desktop unavailable'
 Require ((Test-Path -LiteralPath $TraceRoot -PathType Container)-and[IO.Path]::GetFullPath($TraceRoot).StartsWith($hostTemp,[StringComparison]::OrdinalIgnoreCase)) 'Fresh isolated trace root required'
 $sig=Get-AuthenticodeSignature -LiteralPath $Xperf
 Require ($sig.Status-eq'Valid'-and$sig.SignerCertificate.Subject-match'Microsoft Corporation') 'Signed inbox Microsoft xperf only; no substitute'
 Trace-Idle
 Save-JSON ([ordered]@{Schema='pixelduet-etw-hosted-start-v1';Run=$env:GITHUB_RUN_ID;Attempt=$env:GITHUB_RUN_ATTEMPT;Checkout=$env:GITHUB_SHA;ContractSHA256=$contract;InputBindingSHA256=(Get-FileHash -LiteralPath $Binding).Hash.ToLowerInvariant();Session=[Diagnostics.Process]::GetCurrentProcess().SessionId;DefaultDesktop=$true;NoInstall=$true;XperfSHA256=(Get-FileHash -LiteralPath $Xperf).Hash.ToLowerInvariant();XperfVersion=(Get-Item -LiteralPath $Xperf).VersionInfo.FileVersion;SignedMicrosoft=$true;NoExistingTrace=$true}) (Join-Path $Evidence 'hosted-start.json')
 $seq=@('A','A','A','B','B','A');$matrixRoot=Join-Path $Evidence 'matrix';New-Item -ItemType Directory -Path $matrixRoot|Out-Null
 for($i=0;$i-lt$seq.Count;$i++){
  $label=$seq[$i];$tmp=Join-Path $TraceRoot "trace-$i";New-Item -ItemType Directory -Path $tmp|Out-Null
  $raw=Join-Path $tmp 'kernel.etl';$merged=Join-Path $tmp 'merged.etl';$csv=Join-Path $tmp 'dump.csv';$owned=$false
  Trace-Idle
  try{
   Xperf-Checked -Arguments @('-on','LOADER+PROC_THREAD+CSWITCH','-buffersize','256','-minbuffers','64','-maxbuffers','128','-maxfile','128','-filemode','Sequential','-clocktype','PerfCounter','-f',$raw)
   $owned=$true
   if($label-eq'A'){Run-One $matrixRoot $i $label $Baseline $BaselineSHA256 $false}else{Run-One $matrixRoot $i $label $Candidate $CandidateSHA256 $false}
  }finally{
   if($owned){
    # Only stop our just-created kernel session; foreign pre-existing loggers were rejected.
    Xperf-Checked -Arguments @('-stop','NT Kernel Logger','-d',$merged)
    Trace-Idle
   }
  }
  $rd=Join-Path $matrixRoot ("run-$i-$label");$r=Get-Content -LiteralPath (Join-Path $rd 'run.json') -Raw -Encoding UTF8|ConvertFrom-Json
  Require ($r.Completed-eq$true-and$r.Remaining-eq0-and(Test-Path -LiteralPath $merged -PathType Leaf)-and(Get-Item -LiteralPath $merged).Length-lt140000000) 'Complete owned trace only'
  # No -tle/-tti; xperf refuses lost/invalid traces. Only PID-filtered report and sanitized switch boundary rows are uploaded.
  Xperf-Checked -Arguments @('-i',$merged,'-o',(Join-Path $rd 'trace-stats.txt'),'-a','tracestats')
  Xperf-Checked -Arguments @('-i',$merged,'-o',(Join-Path $rd 'owned-cpudisk.txt'),'-a','cpudisk','-pids',([string]$r.PID))
  Xperf-Checked -Arguments @('-i',$merged,'-o',(Join-Path $rd 'owned-cpudisk-threads.txt'),'-a','cpudisk','-pids',([string]$r.PID),'-thread')
  Xperf-Checked -Arguments @('-i',$merged,'-o',$csv,'-a','dumper')
  Require ((Get-Item -LiteralPath $csv).Length-lt1000000000) 'Bounded trace decoding'
  Save-JSON @{schema='pixelduet-etw-owned-trace-v1';PID=$r.PID;CreatedFileTime=$r.CreatedFileTime;ExitFileTime=$r.ExitFileTime;ETLSHA256=(Get-FileHash -LiteralPath $merged).Hash.ToLowerInvariant();ETLBytes=(Get-Item -LiteralPath $merged).Length;RawDumpSHA256=(Get-FileHash -LiteralPath $csv).Hash.ToLowerInvariant();FilteredReportSHA256=(Get-FileHash -LiteralPath (Join-Path $rd 'owned-cpudisk.txt')).Hash.ToLowerInvariant();TraceStatsSHA256=(Get-FileHash -LiteralPath (Join-Path $rd 'trace-stats.txt')).Hash.ToLowerInvariant();ThreadReportSHA256=(Get-FileHash -LiteralPath (Join-Path $rd 'owned-cpudisk-threads.txt')).Hash.ToLowerInvariant();NoLossOverride=$true;TraceStopped=$true} (Join-Path $rd 'trace-receipt.json')
  & $Python -B (Join-Path $PSScriptRoot 'trace_reduce.py') --dump $csv --run $rd
  Require ($LASTEXITCODE-eq0) 'Actual sanitized exact owner trace could not be reduced; no repeat'
  # Generated system trace never leaves the isolated hosted runner; delete only our owned trace directory after reduction.
  Remove-Item -LiteralPath $tmp -Recurse -Force
 }
 Save-JSON @{schema='pixelduet-etw-calibration-complete-v1';DriverComplete=$true;Sequence=$seq;OfficialRun=$env:GITHUB_RUN_ID;OfficialCheckout=$env:GITHUB_SHA;ContractSHA256=$contract;ProductionApproval=$false} (Join-Path $Evidence 'matrix.json')
 & $Python -B (Join-Path $PSScriptRoot 'review_etw.py') --root $Evidence --binding $Binding --contract (Join-Path $PSScriptRoot 'contract.json')
 if($LASTEXITCODE-ne0){throw 'Actual ETW qualification inconclusive or evidence rejected'}
}finally{
 $null=[DuetPerfNative]::SetCursorPos($original.X,$original.Y)
 if($oldDPI-ne$zero){$null=[DuetPerfNative]::SetThreadDpiAwarenessContext($oldDPI)}
}
