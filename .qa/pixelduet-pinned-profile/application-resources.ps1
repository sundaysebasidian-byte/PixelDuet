# Actual released-process pinned quiet and ordinary owned click workload; no forced repaint pressure.
param([string]$Binding,[string]$QA,[string]$Evidence)
$ErrorActionPreference='Stop'
function Need([bool]$v,[string]$m){if(!$v){throw $m}}
function Hash([string]$x){(Get-FileHash -LiteralPath $x).Hash.ToLowerInvariant()}
function Save($x,[string]$p){Need (!(Test-Path -LiteralPath $p)) 'Immutable evidence';$x|ConvertTo-Json -Depth 12|Set-Content -LiteralPath $p -Encoding UTF8}
function Journal($x,[string]$p){[IO.File]::AppendAllText($p,($x|ConvertTo-Json -Depth 9 -Compress)+[char]10,(New-Object Text.UTF8Encoding($false)))}
function WaitAt($clock,[int]$due){while($clock.Elapsed.TotalMilliseconds-lt$due){Start-Sleep -Milliseconds ([Math]::Max(1,[int][Math]::Floor($due-$clock.Elapsed.TotalMilliseconds)))}}
Need ($PSVersionTable.PSEdition-ceq'Desktop'-and$env:GITHUB_ACTIONS-ceq'true'-and$env:GITHUB_REPOSITORY-ceq'sundaysebasidian-byte/PixelDuet'-and$env:GITHUB_REF-ceq'refs/heads/qa/pixelduet-pinned-resource-profile-1231'-and$env:GITHUB_RUN_ATTEMPT-ceq'1') 'Dedicated fresh hosted QA'
$c=Get-Content -LiteralPath $Binding -Raw|ConvertFrom-Json
Need ($c.base-ceq'56a00f14f3eef255ed494bf1897eaf748dac0faf'-and$c.baselineSHA256-ceq'd173de1fdde6a6c56e4e50e0adce43646e6fed24482ba8029c8a6edcbf23007c'-and$c.baselineBytes-eq7402496-and$c.productionApproval-eq$false) 'Exact released baseline'
$rt=(Resolve-Path -LiteralPath $env:RUNNER_TEMP).Path.TrimEnd('\')+'\';$Evidence=[IO.Path]::GetFullPath($Evidence)
Need ($Evidence.StartsWith($rt,[StringComparison]::OrdinalIgnoreCase)-and!(Test-Path -LiteralPath $Evidence)) 'Fresh isolated output'
New-Item -ItemType Directory -Path $Evidence|Out-Null
Add-Type -AssemblyName System.Drawing
Add-Type -ReferencedAssemblies System.Drawing -TypeDefinition ((Get-Content -LiteralPath (Join-Path $QA 'native.cs') -Raw -Encoding UTF8)+[char]10+(Get-Content -LiteralPath (Join-Path $QA 'native-redraw.cs') -Raw -Encoding UTF8))
Add-Type -TypeDefinition (Get-Content -LiteralPath (Join-Path $QA 'owned-memory-accounting.cs') -Raw -Encoding UTF8)
$zero=[IntPtr]::Zero;$prefix='PixelDuet.Win32.Desktop'
function Win([string]$name){[DuetPerfNative]::FindWindow($prefix,$name)}
function NoApp {Need ((Win 'PixelDuet.Controller')-eq$zero-and@(Get-Process -Name PixelDuet -ErrorAction SilentlyContinue).Count-eq0-and[DuetPerfNative]::DefaultInputDesktop()) 'Fresh owned desktop'}
function Snapshot($p,$h,[uint64]$birth){
 Need (!$p.HasExited-and$p.Handle-eq$h) 'Held process'
 $o=[OwnedMemoryAccounting]::Snapshot($h,[uint32]$p.Id,$birth)
 $resources=[NativeRedraw]::Resources($h)
 return @{PID=$o.PID;CreatedFileTime=$birth.ToString();CPU100ns=[long]$o.CPU100ns;ProcessCycles=[uint64]$o.ProcessCycles;WS=[long]$o.WorkingSetBytes;Private=[long]$o.PrivateCommitBytes;GDI=[uint32]$resources[0];UserObjects=[uint32]$resources[1]}
}
function Geometry($p,$ctl,$pets){
 Need (!$p.HasExited-and[DuetPerfNative]::Owner($ctl)-eq$p.Id-and[DuetPerfNative]::Children($p.Id)-eq0) 'Actual controller and no child'
 foreach($h in $pets){
  $r=[DuetPerfNative]::Bounds($h);$cl=[DuetPerfNative]::ClientBounds($h)
  Need ([DuetPerfNative]::Owner($h)-eq$p.Id-and[DuetPerfNative]::IsWindowVisible($h)-and($r.Rt-$r.L)-eq64-and($r.B-$r.T)-eq56-and($cl.Rt-$cl.L)-eq64-and($cl.B-$cl.T)-eq56-and[DuetPerfNative]::GetDpiForWindow($h)-eq96) 'Actual geometry'
 }
}
function Capture($p,$ctl,$pets,$dir,[string]$label){
 Geometry $p $ctl $pets
 $rows=@();for($i=0;$i-lt2;$i++){$name="$label-$i.png";$f=Join-Path $dir $name;[DuetPerfNative]::Photo($pets[$i],$f);$rows+=@{Pet=$i;Name=$name;SHA256=(Hash $f)}}
 Geometry $p $ctl $pets;return ,$rows
}
function Run([int]$index,[string]$label){
 NoApp
 $exe=if($label-ceq'B'){$c.candidate}else{$c.baseline};$sha=if($label-ceq'B'){$c.candidateSHA256}else{$c.baselineSHA256};$size=if($label-ceq'B'){$c.candidateBytes}else{$c.baselineBytes}
 Need ((Hash $exe)-ceq$sha-and(Get-Item -LiteralPath $exe).Length-eq$size) 'Exact actual executable'
 $dir=Join-Path $Evidence "run-$index-$label";$profile=Join-Path $dir 'profile';$prefs=Join-Path $profile 'PixelDuet';New-Item -ItemType Directory -Path $prefs -Force|Out-Null
 $cursorStart=[DuetPerfNative]::Cursor();$foregroundStart=[DuetPerfNative]::Foreground();$x=if($cursorStart.X-lt400-and$cursorStart.Y-lt400){500}else{32};$profileJSON=@{Behavior=1;Outfits=@(0,0);Reduce=$true;Automatic=$false;Position=$true;X=$x;Y=80}|ConvertTo-Json -Compress
 [IO.File]::WriteAllText((Join-Path $prefs 'preferences.json'),$profileJSON,(New-Object Text.UTF8Encoding($false)))
 $p=$null;$h=$zero;$birth=[uint64]0;$ctl=$zero;$problem=$null;$forced=$false;$exit=$null
 try{
  $motion=[DuetPerfNative]::MotionPolicy();$power=[DuetPerfNative]::PowerPolicy()
  $cfg=New-Object Diagnostics.ProcessStartInfo;$cfg.FileName=$exe;$cfg.Arguments='--show-stats';$cfg.UseShellExecute=$false;$cfg.EnvironmentVariables['LOCALAPPDATA']=$profile
  $cfg.EnvironmentVariables.Remove('GOMAXPROCS');if($label-ceq'G'){$cfg.EnvironmentVariables['GOMAXPROCS']='2'}
  $p=[Diagnostics.Process]::Start($cfg);$h=$p.Handle;$birth=[uint64]$p.StartTime.ToUniversalTime().ToFileTimeUtc()
  $owner=[OwnedExecutableIdentity]::Read($h,[uint32]$p.Id,$birth,$exe,$c.materialRoot,$sha,$size)
  Save $owner (Join-Path $dir 'owner-image.json')
  Need ($owner.Passed-and$owner.Stage-ceq'complete') 'Exact held actual image'
  $clock=[Diagnostics.Stopwatch]::StartNew();$pets=$null
  while($clock.Elapsed.TotalSeconds-lt12){
   Need (!$p.HasExited) 'Actual early process exit'
   $ctl=Win 'PixelDuet.Controller';$o=Win ('Pixel Duet '+[char]0x00B7+' Orange');$cat=Win ('Pixel Duet '+[char]0x00B7+' Cat')
   if($ctl-ne$zero-and$o-ne$zero-and$cat-ne$zero-and[DuetPerfNative]::Owner($ctl)-eq$p.Id-and[DuetPerfNative]::Owner($o)-eq$p.Id-and[DuetPerfNative]::Owner($cat)-eq$p.Id-and[DuetPerfNative]::IsWindowVisible($o)-and[DuetPerfNative]::IsWindowVisible($cat)){$pets=@($o,$cat);break};Start-Sleep -Milliseconds 80
  }
  Need ($null-ne$pets) 'Actual desktop start'
  $startupMS=$clock.Elapsed.TotalMilliseconds;Geometry $p $ctl $pets
  $card=[DuetPerfNative]::Card($p.Id);$ready=[Diagnostics.Stopwatch]::StartNew()
  while(($card-eq$zero-or![DuetPerfNative]::IsWindowVisible($card))-and$ready.Elapsed.TotalSeconds-lt5){Start-Sleep -Milliseconds 100;$card=[DuetPerfNative]::Card($p.Id)}
  Need ($card-ne$zero-and[DuetPerfNative]::Owner($card)-eq$p.Id-and[DuetPerfNative]::IsWindowVisible($card)-and[DuetPerfNative]::GetDpiForWindow($card)-eq96) 'Actual pinned card'
  $under=[DuetPerfNative]::WindowFromPoint([DuetPerfNative]::Cursor());Need ([DuetPerfNative]::KeysClear()-and$under-ne$pets[0]-and$under-ne$pets[1]-and$under-ne$card) 'Neutral actual input without moving global pointer'
  Start-Sleep -Milliseconds 6000
  $idleBegin=Capture $p $ctl $pets $dir 'idle-start';[DuetPerfNative]::Photo($card,(Join-Path $dir 'card-start.png'))
  $idle=[Diagnostics.Stopwatch]::StartNew();$idleSamples=@();$idleDuration=if($label-ceq'G'){30000}else{60000}
  $ambientIdleStart=[DuetPerfNative]::Ambient()
  for($due=0;$due-le$idleDuration;$due+=5000){WaitAt $idle $due;$idleSamples+=@{due=$due;at=$idle.Elapsed.TotalMilliseconds;Counters=(Snapshot $p $h $birth)}}
  $ambientIdleEnd=[DuetPerfNative]::Ambient()
  $idleElapsed=$idle.Elapsed.TotalMilliseconds
  $idleEnd=Capture $p $ctl $pets $dir 'idle-end'
  [DuetPerfNative]::Photo($card,(Join-Path $dir 'card-idle-end.png'))
  Save @{samples=$idleSamples;start=$idleBegin;end=$idleEnd;policy=$motion;power=$power;elapsedMS=$idleElapsed;minimumMS=$idleDuration;ambientStart=$ambientIdleStart;ambientEnd=$ambientIdleEnd;cardSHA256=(Hash (Join-Path $dir 'card-idle-end.png'));cardTitle=[DuetPerfNative]::Title($card)} (Join-Path $dir 'idle-phase.json')
  # Native census is intentionally outside timed CPU windows, read-only and non-atomic.
  $census=[OwnedMemoryAccounting]::Read($h,[uint32]$p.Id,$birth)
  Save $census (Join-Path $dir 'idle-memory-census.json')
  $active=$null
  if($label-cne'G'){
   $ambientStart=[DuetPerfNative]::Ambient();$before=Snapshot $p $h $birth
   $clock2=[Diagnostics.Stopwatch]::StartNew();$rows=@();$journal=Join-Path $dir 'active-journal.jsonl'
   for($i=0;$i-lt20;$i++){
    $due=250+$i*2900;WaitAt $clock2 $due
    $start=$clock2.Elapsed.TotalMilliseconds;$pet=$i%2;$target=$pets[$pet]
    Need ([DuetPerfNative]::Owner($target)-eq$p.Id-and[DuetPerfNative]::IsWindowVisible($card)-and[DuetPerfNative]::Owner($card)-eq$p.Id) 'Actual exact action and pinned card owner'
    Journal @{status='begin';index=$i;due=$due;actualStartMS=$start;pet=$pet} $journal
    Need ([DuetPerfNative]::DispatchButton($target,0x201,1)) 'Actual owned button-down dispatch'
    Start-Sleep -Milliseconds 120
    Need ([DuetPerfNative]::DispatchButton($target,0x202,0)) 'Actual owned button-up dispatch'
    Start-Sleep -Milliseconds 180
    $pic=Capture $p $ctl $pets $dir ("action-"+$i)
    $row=@{index=$i;due=$due;pet=$pet;BeginMS=$start;EndMS=$clock2.Elapsed.TotalMilliseconds;Pictures=$pic;Counters=(Snapshot $p $h $birth)}
    Journal @{status='end';row=$row} $journal;$rows+=$row
   }
   WaitAt $clock2 60000;$after=Snapshot $p $h $birth;$activeElapsed=$clock2.Elapsed.TotalMilliseconds;$ambientEnd=[DuetPerfNative]::Ambient()
   [DuetPerfNative]::Photo($card,(Join-Path $dir 'card-active-end.png'))
   $active=@{start=$before;end=$after;elapsedMS=$activeElapsed;minimumMS=60000;actions=$rows;count=20;journalSHA256=(Hash $journal);ambientStart=$ambientStart;ambientEnd=$ambientEnd;cardSHA256=(Hash (Join-Path $dir 'card-active-end.png'))}
   Save $active (Join-Path $dir 'active-phase.json')
   Save ([OwnedMemoryAccounting]::Read($h,[uint32]$p.Id,$birth)) (Join-Path $dir 'active-memory-census.json')
  }
  $cursorEnd=[DuetPerfNative]::Cursor();$foregroundEnd=[DuetPerfNative]::Foreground()
  Need (($motion-join',')-ceq([DuetPerfNative]::MotionPolicy()-join',')-and($power-join',')-ceq([DuetPerfNative]::PowerPolicy()-join',')-and[DuetPerfNative]::KeysClear()-and$cursorStart.X-eq$cursorEnd.X-and$cursorStart.Y-eq$cursorEnd.Y-and$foregroundStart-eq$foregroundEnd) 'Actual policy and no global input/focus change'
  Save @{label=$label;index=$index;PID=$p.Id;birth=$birth.ToString();ownerSHA256=(Hash (Join-Path $dir 'owner-image.json'));startupMS=$startupMS;motion=$motion;power=$power;idlePhaseSHA256=(Hash (Join-Path $dir 'idle-phase.json'));idleCensusSHA256=(Hash (Join-Path $dir 'idle-memory-census.json'));activePhaseSHA256=$(if($active){Hash (Join-Path $dir 'active-phase.json')}else{$null});activeCensusSHA256=$(if($active){Hash (Join-Path $dir 'active-memory-census.json')}else{$null});scope='Actual product pinned card, reduced preference, ordinary owned clicks; no synthetic paint pressure';schedulerEnvDiagnostic=($label-ceq'G');dpi=[DuetPerfNative]::GetDpiForWindow($card);cursorUnchanged=$true;foregroundUnchanged=$true} (Join-Path $dir 'actual.json')
 }catch{$problem=$_.Exception.Message;throw}
 finally{
  if($p-and!$p.HasExited){
   if($ctl-ne$zero-and[DuetPerfNative]::Owner($ctl)-eq$p.Id){$null=[DuetPerfNative]::Send($ctl,0x10,0)}
   if(!$p.WaitForExit(5000)){
    Need ($p.Handle-eq$h-and[uint64]$p.StartTime.ToUniversalTime().ToFileTimeUtc()-eq$birth) 'Refuse unowned cleanup';$p.Kill();$forced=$true;$null=$p.WaitForExit(5000)
   }
  }
  $closedPID=if($p){$p.Id}else{0};$released=$false
  if($p-and$p.HasExited){$exit=$p.ExitCode;$p.Dispose();$released=$true}
  # The original run observed real exit code 0 but a single immediate
  # name-enumeration result. Do not infer a race or kill an unknown image.
  # Preserve exact PID/birth/lifetime rows; require the same final zero owner.
  $trace=[Collections.Generic.List[object]]::new();$clock=[Diagnostics.Stopwatch]::StartNew()
  $foreign=$false;$controller=0;$remaining=-1
  do{
   $seen=@()
   foreach($q in @(Get-Process -Name PixelDuet -ErrorAction SilentlyContinue)){
    $qID=$q.Id;$qBirth=$null;$qExited=$null;$birthReadable=$false;$exitReadable=$false
    try{$qBirth=([uint64]$q.StartTime.ToUniversalTime().ToFileTimeUtc()).ToString();$birthReadable=$true}catch{}
    try{$qExited=$q.HasExited;$exitReadable=$true}catch{}
    if($qID-ne$closedPID-or($birthReadable-and$qBirth-ne$birth.ToString())){$foreign=$true}
    $seen+=@{PID=$qID;CreatedFileTime=$qBirth;BirthReadable=$birthReadable;HasExited=$qExited;ExitReadable=$exitReadable}
    $q.Dispose()
   }
   $w=Win 'PixelDuet.Controller';$controller=$w.ToInt64();$ctlPID=0
   if($w-ne$zero){$ctlPID=[DuetPerfNative]::Owner($w);if($ctlPID-gt0-and$ctlPID-ne$closedPID){$foreign=$true}}
   $remaining=$seen.Count
   $trace.Add(@{AtMS=$clock.Elapsed.TotalMilliseconds;Processes=$seen;Controller=$controller;ControllerPID=$ctlPID;Foreign=$foreign})
   if($foreign-or($remaining-eq0-and$controller-eq0)-or$clock.Elapsed.TotalMilliseconds-ge5000){break}
   Start-Sleep -Milliseconds 75
  }while($true)
  $clean=(!$foreign-and$remaining-eq0-and$controller-eq0)
  $cleanupPath=Join-Path $dir 'cleanup-trace.json'
  Save @{closedPID=$closedPID;closedBirth=$birth.ToString();exit=$exit;originalOwnerHandleReleased=$released;forced=$forced;foreign=$foreign;remaining=$remaining;controller=$controller;clean=$clean;trace=@($trace.ToArray())} $cleanupPath
  Save @{index=$index;label=$label;PID=$closedPID;exit=$exit;forced=$forced;problem=$problem;remaining=$remaining;controllerRemaining=$controller;foreign=$foreign;cleanupSHA256=(Hash $cleanupPath);completed=(!$problem-and!$forced-and$exit-eq0-and$released-and$clean)} (Join-Path $dir 'terminal.json')
  if(!$problem){Need (!$forced-and$exit-eq0-and$released-and$clean) 'Actual owner did not close normally or unowned process observed'}
 }
}
$dpi=[DuetPerfNative]::SetThreadDpiAwarenessContext([IntPtr](-4))
try{
 $seq=@('A','A','B','B','A');if([Environment]::ProcessorCount-gt2){$seq+=@('G')}
 for($i=0;$i-lt$seq.Count;$i++){Run $i $seq[$i]}
 Save @{status='ACTUAL_PINNED_RESOURCE_COHORT_COMPLETE';sequence=$seq;idleMS=60000;activeMS=60000;actionsEach=20;processorCount=[Environment]::ProcessorCount;bindingSHA256=(Hash $Binding);productionApproval=$false;globalInputChanged=$false} (Join-Path $Evidence 'terminal.json')
}finally{if($dpi-ne$zero){[DuetPerfNative]::SetThreadDpiAwarenessContext($dpi)|Out-Null}}
