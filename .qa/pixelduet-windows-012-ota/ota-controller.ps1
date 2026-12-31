# One consolidated signed old-to-new OTA, actual recovery/fresh install,
# and relative-clock 64-action functional regression. Disposable hosted Windows only.
param([Parameter(Mandatory)][string]$OldExe,[Parameter(Mandatory)][string]$NewExe,[Parameter(Mandatory)][string]$Envelope,[Parameter(Mandatory)][string]$NativeCS,[Parameter(Mandatory)][string]$Binding,[Parameter(Mandatory)][string]$Evidence)
$ErrorActionPreference='Stop'
function Need([bool]$ok,[string]$why){if(!$ok){throw $why}}
function Hash([string]$x){(Get-FileHash -LiteralPath $x -Algorithm SHA256).Hash.ToLowerInvariant()}
function Save($v,[string]$x){Need (!(Test-Path -LiteralPath $x)) "Immutable receipt exists: $x";$v|ConvertTo-Json -Depth 14|Set-Content -LiteralPath $x -Encoding UTF8}
Need ($PSVersionTable.PSEdition-ceq'Desktop'-and$env:GITHUB_ACTIONS-ceq'true'-and$env:RUNNER_OS-ceq'Windows'-and$env:RUNNER_ARCH-ceq'X64'-and$env:GITHUB_REPOSITORY-ceq'sundaysebasidian-byte/PixelDuet'-and$env:GITHUB_RUN_ATTEMPT-ceq'1') 'Hosted Windows only'
$c=Get-Content -LiteralPath $Binding -Raw -Encoding UTF8|ConvertFrom-Json
Need ($c.schema-ceq'pixelduet-windows-signed-ota-admission-v1'-and$c.authorized-eq$true-and$c.previousSHA256-ceq'd173de1fdde6a6c56e4e50e0adce43646e6fed24482ba8029c8a6edcbf23007c'-and$c.previousBytes-eq7402496-and$c.version-ceq'0.1.2'-and$c.build-eq3-and$c.branch-ceq'qa/pixelduet-windows-012-ota-1231'-and$env:GITHUB_REF-ceq('refs/heads/'+$c.branch)) 'Approved immutable signed input binding'
Need ($c.productCommit-ceq'c14fb656220363e7ddcad040382da7767cd8de0f'-and$c.productTree-ceq'3690e90c626b7710bc897d2fc07865bf67c77ca9'-and$c.nativeProofRun-eq52892888380-and$c.nativeProofJob-eq163748949059-and$c.nativeProofArtifact-eq18300751654-and$c.candidateSHA256-ceq'65c0e7f9cc68c0a2bb5238599f48088762eb5810ecd24dd02c72e9ca6a39dcd0'-and$c.candidateBytes-eq7408128-and$c.envelopeSHA256-ceq'9a518b765e21e0bbb62c6eefab0ffa975e1d73813ed8acff9c96143c6535d424') 'Exact proof chain'
$OldExe=(Resolve-Path -LiteralPath $OldExe).Path;$NewExe=(Resolve-Path -LiteralPath $NewExe).Path;$Envelope=(Resolve-Path -LiteralPath $Envelope).Path;$NativeCS=(Resolve-Path -LiteralPath $NativeCS).Path
$hostTemp=(Resolve-Path -LiteralPath $env:RUNNER_TEMP).Path.TrimEnd('\')+'\'
$Evidence=[IO.Path]::GetFullPath($Evidence)
Need ($Evidence.StartsWith($hostTemp,[StringComparison]::OrdinalIgnoreCase)-and!(Test-Path -LiteralPath $Evidence)) 'Fresh task-only hosted output'
foreach($file in $OldExe,$NewExe,$Envelope,$NativeCS,(Resolve-Path -LiteralPath $Binding).Path){
 Need ($file.StartsWith($hostTemp,[StringComparison]::OrdinalIgnoreCase)-and-not((Get-Item -LiteralPath $file).Attributes-band[IO.FileAttributes]::ReparsePoint)) 'Input outside task root'
}
Need ((Hash $OldExe)-ceq$c.previousSHA256-and(Get-Item -LiteralPath $OldExe).Length-eq$c.previousBytes-and(Hash $NewExe)-ceq$c.candidateSHA256-and(Get-Item -LiteralPath $NewExe).Length-eq$c.candidateBytes-and(Hash $Envelope)-ceq$c.envelopeSHA256-and(Hash $NativeCS)-ceq'dbef08b93cbc928c0e1a43117920ba8dd1ed7cce6cdc3e03a3aba10fb9a4598c') 'Exact inputs'
$envv=Get-Content -LiteralPath $Envelope -Raw -Encoding UTF8|ConvertFrom-Json
$manifest=[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($envv.Payload))|ConvertFrom-Json
Need (($manifest.PSObject.Properties.Name -join ',')-ceq'Schema,Build,Version,Platform,SHA256,Size'-and$manifest.Schema-eq1-and$manifest.Build-eq3-and$manifest.Version-ceq'0.1.2'-and$manifest.Platform-ceq'windows-amd64'-and$manifest.SHA256-ceq$c.candidateSHA256-and$manifest.Size-eq$c.candidateBytes-and[Convert]::FromBase64String($envv.Signature).Length-eq384) 'Manifest exact candidate'
# Old helper will independently verify the real original signature.
New-Item -ItemType Directory -Path $Evidence|Out-Null
Add-Type -AssemblyName System.Drawing
Add-Type -ReferencedAssemblies System.Drawing -TypeDefinition (Get-Content -LiteralPath $NativeCS -Raw -Encoding UTF8)
Need ([DuetPerfNative]::DefaultInputDesktop()) 'Actual Default desktop required'
$prefix='PixelDuet.Win32.Desktop';$zero=[IntPtr]::Zero;$owners=[Collections.Generic.List[object]]::new();$originalCursor=[DuetPerfNative]::Cursor();$oldDPI=[DuetPerfNative]::SetThreadDpiAwarenessContext([IntPtr](-4));$held=$zero
function W([string]$name){[DuetPerfNative]::FindWindow($prefix,$name)}
function NoApp {Need ((W 'PixelDuet.Controller')-eq$zero-and@(Get-Process -Name 'PixelDuet','update-helper','portable-qa' -ErrorAction SilentlyContinue).Count-eq0) 'Other application/helper; refuse'}
function Identity($p,[string]$path,[string]$root,[string]$sha,[long]$size,[string]$receipt){
 Need ($null-ne$p-and!$p.HasExited-and$p.SessionId-eq[Diagnostics.Process]::GetCurrentProcess().SessionId) 'Process lifetime/session'
 $born=[uint64]$p.StartTime.ToUniversalTime().ToFileTimeUtc();$h=$p.Handle
 $proof=[OwnedExecutableIdentity]::Read($h,[uint32]$p.Id,$born,$path,$root,$sha,$size)
 Save $proof $receipt
 Need ($proof.Passed-and$proof.Stage-ceq'complete') 'Held image proof failed'
 return [pscustomobject]@{Process=$p;ID=$p.Id;Handle=$h;Birth=$born}
}
function StartOwned([string]$exe,[string]$profile,[string]$argText){
 $cfg=New-Object Diagnostics.ProcessStartInfo;$cfg.FileName=$exe;$cfg.UseShellExecute=$false;$cfg.Arguments=$argText
 $cfg.EnvironmentVariables['LOCALAPPDATA']=$profile
 $p=[Diagnostics.Process]::Start($cfg)
 # Short-lived recovery can exit before a process handle is acquired: the
 # exact input is already pinned and the observed exit+file transition remains required.
 try{
  $handle=$p.Handle;$birth=[uint64]$p.StartTime.ToUniversalTime().ToFileTimeUtc()
  $owners.Add([pscustomobject]@{Process=$p;ID=$p.Id;Handle=$handle;Birth=$birth})
 }catch{if(!$p.HasExited){throw}}
 return $p
}
function Ready([int]$expected=0){
 $sw=[Diagnostics.Stopwatch]::StartNew()
 while($sw.Elapsed.TotalSeconds-lt20){
  $ctl=W 'PixelDuet.Controller';$o=W ('Pixel Duet '+[char]0x00B7+' Orange');$cat=W ('Pixel Duet '+[char]0x00B7+' Cat')
  if($ctl-ne$zero-and$o-ne$zero-and$cat-ne$zero){
   $ownerPID=[DuetPerfNative]::Owner($ctl)
   if($ownerPID-gt0-and($expected-eq0-or$ownerPID-eq$expected)-and[DuetPerfNative]::Owner($o)-eq$ownerPID-and[DuetPerfNative]::Owner($cat)-eq$ownerPID-and[DuetPerfNative]::IsWindowVisible($o)-and[DuetPerfNative]::IsWindowVisible($cat)){
    return [pscustomobject]@{PID=$ownerPID;Controller=$ctl;Orange=$o;Cat=$cat;ReadyMS=$sw.Elapsed.TotalMilliseconds}
   }
  }
  Start-Sleep -Milliseconds 80
 }
 throw 'Exact owned desktop did not become ready'
}
function CloseOwned($p,$owner){
 Need ($p.Id-eq$owner.PID-and!$p.HasExited-and[DuetPerfNative]::Owner($owner.Controller)-eq$p.Id) 'Refuse unowned close'
 Need ([DuetPerfNative]::Send($owner.Controller,0x10,0)) 'Normal close failed'
 Need ($p.WaitForExit(5000)-and$p.ExitCode-eq0) 'Process did not close normally'
}
function Capture($owner,[string]$label){
 foreach($pet in @(@{name='orange';h=$owner.Orange},@{name='cat';h=$owner.Cat})){
  Need ([DuetPerfNative]::Owner($pet.h)-eq$owner.PID) 'Capture owner changed'
  $file=Join-Path $Evidence ($label+'-'+$pet.name+'.png')
  [DuetPerfNative]::Photo($pet.h,$file)
  Need ((Get-Item -LiteralPath $file).Length-gt0-and[DuetPerfNative]::Owner($pet.h)-eq$owner.PID) 'Capture failed'
 }
}
function Profile([string]$label,[string]$kind='upgrade'){
 $profile=Join-Path $Evidence $label;$dir=Join-Path $profile 'PixelDuet'
 Need (!(Test-Path $profile)) 'Fresh isolated profile'
 if($kind-ceq'fresh'){New-Item -ItemType Directory -Path $profile|Out-Null;return $profile}
 New-Item -ItemType Directory -Path $dir -Force|Out-Null
 $pref=if($kind-ceq'functional'){'{"Behavior":1,"Outfits":[0,0],"Reduce":false,"Automatic":false}'}else{'{"Position":true,"X":100,"Y":100,"Outfits":[4,7],"Behavior":1,"Reduce":true,"Automatic":false}'}
 [IO.File]::WriteAllText((Join-Path $dir 'preferences.json'),$pref,(New-Object Text.UTF8Encoding($false)))
 return $profile
}
function CopyExact([string]$from,[string]$to,[string]$expected){
 Need (!(Test-Path -LiteralPath $to)) 'Fresh isolated file required'
 Copy-Item -LiteralPath $from -Destination $to
 Need ((Hash $to)-ceq$expected) 'Copy hash mismatch'
}
function WaitAt($clock,[int]$due){
 while($clock.Elapsed.TotalMilliseconds-lt$due){Start-Sleep -Milliseconds ([Math]::Max(1,[int][Math]::Floor($due-$clock.Elapsed.TotalMilliseconds)))}
}
function PetOwner($p,$owner,[IntPtr]$h){
 Need (!$p.HasExited-and$p.Id-eq$owner.PID-and[DuetPerfNative]::Owner($owner.Controller)-eq$p.Id-and[DuetPerfNative]::Owner($h)-eq$p.Id-and[DuetPerfNative]::IsWindowVisible($h)) 'Actual functional owner/lifetime'
 $r=[DuetPerfNative]::Bounds($h);$client=[DuetPerfNative]::ClientBounds($h)
 Need (($r.Rt-$r.L)-eq64-and($r.B-$r.T)-eq56-and($client.Rt-$client.L)-eq64-and($client.B-$client.T)-eq56-and[DuetPerfNative]::GetDpiForWindow($h)-eq96) 'Actual functional pixel geometry'
 return $r
}
function Journal($v,[string]$file){[IO.File]::AppendAllText($file,($v|ConvertTo-Json -Depth 9 -Compress)+[char]10,(New-Object Text.UTF8Encoding($false)))}
function Functional($p,$owner){
 $dir=Join-Path $Evidence 'functional-frames';New-Item -ItemType Directory -Path $dir|Out-Null
 $pets=@($owner.Orange,$owner.Cat);$journal=Join-Path $dir 'journal.jsonl'
 $power=[DuetPerfNative]::PowerPolicy();$motion=[DuetPerfNative]::MotionPolicy()
 Need ([DuetPerfNative]::KeysClear()-and[DuetPerfNative]::DefaultInputDesktop()-and[DuetPerfNative]::Children($p.Id)-eq0) 'Actual neutral functional desktop'
 $card=[DuetPerfNative]::Card($p.Id)
 Need ([DuetPerfNative]::MoveOutside($pets[0],$pets[1],$card)) 'Neutral cursor parking'
 Start-Sleep -Milliseconds 2200
 $idle=[Diagnostics.Stopwatch]::StartNew()
 for($j=0;$j-le5;$j++){
  WaitAt $idle ($j*3000)
  foreach($pet in 0,1){
   $h=$pets[$pet];$null=PetOwner $p $owner $h
   $f='idle-{0}-{1}.png' -f $j,$pet;$path=Join-Path $dir $f
   [DuetPerfNative]::Photo($h,$path);$null=PetOwner $p $owner $h
   Journal @{Kind='idle';Sample=$j;Pet=$pet;PID=$p.Id;HWND=$h.ToInt64();AtMS=$idle.Elapsed.TotalMilliseconds;Name=$f;SHA256=(Hash $path)} $journal
  }
 }
 $idleActualMS=$idle.Elapsed.TotalMilliseconds;$heldWindow=$zero;$runClock=[Diagnostics.Stopwatch]::StartNew()
 try{
  for($slot=0;$slot-lt64;$slot++){
   $pet=$slot%2;$h=$pets[$pet];$r=PetOwner $p $owner $h
   Need ([DuetPerfNative]::KeysClear()-and[DuetPerfNative]::DefaultInputDesktop()) 'Neutral before actual click'
   $fg=[DuetPerfNative]::Foreground();$x=[int](($r.L+$r.Rt)/2);$y=[int](($r.T+$r.B)/2)
   Need ([DuetPerfNative]::Hit($h,$x,$y)-and[DuetPerfNative]::SetCursorPos($x,$y)) 'Owned center unavailable'
   $cur=[DuetPerfNative]::Cursor()
   Need ($cur.X-eq$x-and$cur.Y-eq$y-and[DuetPerfNative]::Hit($h,$cur.X,$cur.Y)-and[DuetPerfNative]::Foreground()-eq$fg-and[DuetPerfNative]::KeysClear()) 'Owned center and input checks'
   $downBegin=$runClock.Elapsed.TotalMilliseconds;$pressClock=[Diagnostics.Stopwatch]::StartNew()
   Need ([DuetPerfNative]::DispatchButton($h,0x201,1)) 'Actual owned down delivery'
   $heldWindow=$h;$downEnd=$runClock.Elapsed.TotalMilliseconds
   Journal @{Kind='down';Slot=$slot;Pet=$pet;PID=$p.Id;HWND=$h.ToInt64();BeginMS=$downBegin;EndMS=$downEnd;Foreground=$fg.ToInt64();Cursor=@($cur.X,$cur.Y);Accepted=$true} $journal
   WaitAt $pressClock 90
   $null=PetOwner $p $owner $h
   Need ([DuetPerfNative]::KeysClear()-and[DuetPerfNative]::Foreground()-eq$fg) 'Neutral before actual up'
   $upBegin=$runClock.Elapsed.TotalMilliseconds
   Need ($upBegin-$downBegin-ge90-and$upBegin-$downBegin-le250) 'Actual click duration outside90..250ms'
   Need ([DuetPerfNative]::DispatchButton($h,0x202,0)) 'Actual owned up delivery'
   $heldWindow=$zero;$phase=[Diagnostics.Stopwatch]::StartNew();$upEnd=$runClock.Elapsed.TotalMilliseconds
   Journal @{Kind='up';Slot=$slot;Pet=$pet;PID=$p.Id;HWND=$h.ToInt64();BeginMS=$upBegin;EndMS=$upEnd;Foreground=$fg.ToInt64();Accepted=$true} $journal
   Need ([DuetPerfNative]::MoveOutside($pets[0],$pets[1],[DuetPerfNative]::Card($p.Id))) 'Neutral after click'
   $k=0
   foreach($due in 170,320,470,620,770){
    WaitAt $phase $due
    $null=PetOwner $p $owner $h
    $f='slot-{0:D2}-frame{1}.png' -f $slot,$k;$path=Join-Path $dir $f
    $start=$phase.Elapsed.TotalMilliseconds
    [DuetPerfNative]::Photo($h,$path);$end=$phase.Elapsed.TotalMilliseconds
    $null=PetOwner $p $owner $h
    Journal @{Kind='frame';Slot=$slot;Pet=$pet;PID=$p.Id;HWND=$h.ToInt64();Index=$k;DueMS=$due;CaptureStartMS=$start;CaptureEndMS=$end;Name=$f;SHA256=(Hash $path)} $journal
    Need ($start-ge$due-and$end-le$due+200-and$end-le1250) 'Relative actual pose capture outside preregistered window'
    $k++
   }
   # Full source beat 1.5 s (all 32 each); allow inertia to settle independently
   # of other actions. No long global timed schedule or counter sampling.
   WaitAt $phase 2100
  }
 }finally{
  if($heldWindow-ne$zero-and[DuetPerfNative]::Owner($heldWindow)-eq$p.Id){$null=[DuetPerfNative]::DispatchButton($heldWindow,0x1f,0)}
 }
 Need ([DuetPerfNative]::Children($p.Id)-eq0-and($power-join',')-ceq([DuetPerfNative]::PowerPolicy()-join',')-and($motion-join',')-ceq([DuetPerfNative]::MotionPolicy()-join',')) 'Functional ambient policy changed'
 Save @{status='ACTUAL_RELATIVE_FUNCTIONAL_DRIVER_PASS';PID=$p.Id;orange=$pets[0].ToInt64();cat=$pets[1].ToInt64();expectedSlots=64;actualFrames=320;idleSamples=12;actualElapsedMS=$runClock.Elapsed.TotalMilliseconds;idleElapsedMS=$idleActualMS;policy=$motion;power=$power;journalSHA256=(Hash $journal)} (Join-Path $Evidence 'functional-driver.json')
}
NoApp
try{
 $profile=Profile 'upgrade';$dir=Join-Path $profile 'PixelDuet';$target=Join-Path $dir 'PixelDuet.exe'
 $helper=Join-Path $dir 'update-helper.exe';$pending=Join-Path $dir 'pending.exe';$pendingJSON=Join-Path $dir 'pending.json';$prefs=Join-Path $dir 'preferences.json'
 CopyExact $OldExe $target $c.previousSHA256
 $old=StartOwned $target $profile ''; $oldProof=Identity $old $target $dir $c.previousSHA256 $c.previousBytes (Join-Path $Evidence 'old-image.json')
 $oldWindow=Ready $old.Id;Start-Sleep -Milliseconds 300;Capture $oldWindow 'before'
 CopyExact $OldExe $helper $c.previousSHA256;CopyExact $NewExe $pending $c.candidateSHA256;CopyExact $Envelope $pendingJSON $c.envelopeSHA256
 $hp=StartOwned $helper $profile ('--apply '+$old.Id);$helperProof=Identity $hp $helper $dir $c.previousSHA256 $c.previousBytes (Join-Path $Evidence 'helper-image.json')
 # The real old helper must wait for the actual old owner to close.
 CloseOwned $old $oldWindow
 $prefAfterOld=Hash $prefs;$priorPrefs=Get-Content -LiteralPath $prefs -Raw|ConvertFrom-Json
 Need ($priorPrefs.Position-eq$true-and$priorPrefs.Behavior-eq1-and$priorPrefs.Reduce-eq$true-and$priorPrefs.Automatic-eq$false-and($priorPrefs.Outfits-join',')-ceq'4,7') 'Old actual preferences semantic preservation'
 $newWindow=Ready;Need ($newWindow.PID-ne$old.Id-and$newWindow.PID-ne$hp.Id) 'New owner not fresh'
 $new=[Diagnostics.Process]::GetProcessById($newWindow.PID)
 $newProof=Identity $new $target $dir $c.candidateSHA256 $c.candidateBytes (Join-Path $Evidence 'new-image.json');$owners.Add($newProof)
 Need ($hp.WaitForExit(16000)-and$hp.ExitCode-eq0) 'Old signed helper did not complete'
 Need ((Hash $target)-ceq$c.candidateSHA256-and(Hash ($target+'.previous'))-ceq$c.previousSHA256-and!(Test-Path -LiteralPath (Join-Path $dir 'install-in-progress.json'))-and!(Test-Path -LiteralPath $pending)-and!(Test-Path -LiteralPath $pendingJSON)) 'Atomic signed upgrade/backup/retirement failure'
 Capture $newWindow 'after';CloseOwned $new $newWindow
 Need ((Hash $prefs)-ceq$prefAfterOld) 'Actual persisted preferences changed'
 Save @{status='SIGNED_ACTUAL_OLD_TO_NEW_PASS';oldPID=$old.Id;helperPID=$hp.Id;newPID=$new.Id;oldExit=$old.ExitCode;helperExit=$hp.ExitCode;newExit=$new.ExitCode;installedSHA256=(Hash $target);previousSHA256=(Hash ($target+'.previous'));oldPrefsAfterClose=$prefAfterOld;newPrefsAfterClose=(Hash $prefs);normalClose=$true} (Join-Path $Evidence 'upgrade-pass.json')
 NoApp
 # Recover from a separate portable copy, exactly as shipped recover.cmd does.
 # Running the canonical image itself would lock the file being replaced.
 $portable=Join-Path $Evidence 'portable-qa.exe';CopyExact $NewExe $portable $c.candidateSHA256
 # Exercise original exact old/new restore without signing any fault image.
 [IO.File]::WriteAllText((Join-Path $dir 'install-in-progress.json'),([ordered]@{Previous=$c.previousSHA256;Next=$c.candidateSHA256}|ConvertTo-Json -Compress),(New-Object Text.UTF8Encoding($false)))
 $recover=StartOwned $portable $profile '--recover'
 Need ($recover.WaitForExit(12000)-and$recover.ExitCode-eq0) 'Actual recovery command failed'
 Need ((Hash $target)-ceq$c.previousSHA256-and!(Test-Path -LiteralPath (Join-Path $dir 'install-in-progress.json'))-and(Hash $prefs)-ceq$prefAfterOld) 'Exact original restoration failed'
 Save @{status='ACTUAL_INTERRUPTED_RECOVERY_PASS';restoredSHA256=(Hash $target);recoveryPID=$recover.Id;recoverySourceSHA256=(Hash $portable);prefsSHA256=(Hash $prefs);exit=$recover.ExitCode} (Join-Path $Evidence 'recovery-pass.json')
 NoApp
 # Fresh manual installation without shell/shortcut changes.
 $fresh=Profile 'fresh' 'fresh';Need (!(Test-Path -LiteralPath (Join-Path $fresh 'PixelDuet'))) 'Actual empty fresh profile'
 $installer=StartOwned $portable $fresh '--install';$freshWindow=Ready
 $freshProc=[Diagnostics.Process]::GetProcessById($freshWindow.PID);$freshTarget=Join-Path $fresh 'PixelDuet\PixelDuet.exe'
 $freshProof=Identity $freshProc $freshTarget (Split-Path $freshTarget -Parent) $c.candidateSHA256 $c.candidateBytes (Join-Path $Evidence 'fresh-image.json');$owners.Add($freshProof)
 Need ($installer.WaitForExit(16000)-and$installer.ExitCode-eq0-and(Hash $freshTarget)-ceq$c.candidateSHA256-and!(Test-Path -LiteralPath (Join-Path $fresh 'PixelDuet\install-in-progress.json'))) 'Fresh install failed'
 Capture $freshWindow 'fresh';CloseOwned $freshProc $freshWindow;NoApp
 $freshPrefs=Get-Content -LiteralPath (Join-Path $fresh 'PixelDuet\preferences.json') -Raw|ConvertFrom-Json
 Need ($freshPrefs.Position-eq$true-and$freshPrefs.Behavior-eq0-and$false-eq$freshPrefs.Reduce-and$false-eq$freshPrefs.Automatic-and($freshPrefs.Outfits-join',')-ceq'0,0') 'Actual fresh ordinary preferences'
 Save @{status='ACTUAL_FRESH_INSTALL_PASS';installedSHA256=(Hash $freshTarget);freshPID=$freshProc.Id;installerPID=$installer.Id;initiallyEmpty=$true;freshPrefsSHA256=(Hash (Join-Path $fresh 'PixelDuet\preferences.json'));installerExit=$installer.ExitCode;appExit=$freshProc.ExitCode;actualOwnedRemaining=0} (Join-Path $Evidence 'fresh-pass.json')
 # A distinct isolated no-autoplay, default-outfit profile for exact art oracle.
 $fp=Profile 'functional' 'functional';$functional=StartOwned $freshTarget $fp ''
 $functionalProof=Identity $functional $freshTarget (Split-Path $freshTarget -Parent) $c.candidateSHA256 $c.candidateBytes (Join-Path $Evidence 'functional-image.json')
 $fo=Ready $functional.Id;Functional $functional $fo;CloseOwned $functional $fo;NoApp
 Save @{status='ACTUAL_FUNCTIONAL_NORMAL_EXIT';PID=$functional.Id;exit=$functional.ExitCode;ownedRemaining=0} (Join-Path $Evidence 'functional-close.json')
 Save @{status='ACTUAL_SIGNED_UPGRADE_RECOVERY_FRESH_INSTALL_AND_FUNCTIONAL_DRIVER_PASS';bindingSHA256=(Hash $Binding);oldSHA256=$c.previousSHA256;candidateSHA256=$c.candidateSHA256;envelopeSHA256=$c.envelopeSHA256;ownedRemaining=0;productionApproval=$false} (Join-Path $Evidence 'terminal.json')
}catch{
 if(!(Test-Path -LiteralPath (Join-Path $Evidence 'terminal.json'))){Save @{status='HOLD';reason=$_.Exception.Message;productionApproval=$false} (Join-Path $Evidence 'terminal.json')}
 throw
}finally{
 # Only processes launched or independently image-proven in this exact
 # task; no name-based or unrelated termination. Mark forced cleanup.
 $cleanup=@()
 foreach($x in $owners){
  $p=$x.Process
  if(!$p.HasExited-and$p.Id-eq$x.ID-and$p.Handle-eq$x.Handle-and[uint64]$p.StartTime.ToUniversalTime().ToFileTimeUtc()-eq$x.Birth){
   $p.Kill();$closed=$p.WaitForExit(5000);$cleanup+=@{PID=$x.ID;forced=$true;stopped=$closed}
  }
 }
 $cursorRestored=[DuetPerfNative]::SetCursorPos($originalCursor.X,$originalCursor.Y)
 if($oldDPI-ne$zero){$null=[DuetPerfNative]::SetThreadDpiAwarenessContext($oldDPI)}
 $remaining=@(Get-Process -Name 'PixelDuet','update-helper','portable-qa' -ErrorAction SilentlyContinue).Count
 Save @{forced=$cleanup;hostedDisposable=$true;ownedRemaining=$remaining;cursorRestored=$cursorRestored} (Join-Path $Evidence 'cleanup.json')
}
