# Dedicated exact public old/new hosted QA. No production signing or release.
param([Parameter(Mandatory)][string]$Binding,
      [Parameter(Mandatory)][string]$ExpectedQACommit,
      [Parameter(Mandatory)][string]$OldZip,
      [Parameter(Mandatory)][string]$NewZip,
      [Parameter(Mandatory)][string]$NativeCS,
      [Parameter(Mandatory)][string]$Evidence)
$ErrorActionPreference='Stop'
function Need([bool]$ok,[string]$why){if(!$ok){throw $why}}
function Hash([string]$p){(Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLowerInvariant()}
function Save($v,[string]$name){
 $p=Join-Path $Evidence $name;Need (!(Test-Path -LiteralPath $p)) 'Immutable receipt exists'
 $v|ConvertTo-Json -Depth 12|Set-Content -LiteralPath $p -Encoding UTF8
}
$c=Get-Content -LiteralPath $Binding -Raw -Encoding UTF8|ConvertFrom-Json
Need ($c.schema-ceq'pixelduet-windows-public-ui-shell-ota-v1'-and$c.authorized-is[bool]-and$c.authorized) 'INERT: requires separate exact source and one hosted runner admission'
Need ($PSVersionTable.PSEdition-ceq'Desktop'-and$env:GITHUB_ACTIONS-ceq'true'-and$env:RUNNER_OS-ceq'Windows'-and$env:RUNNER_ARCH-ceq'X64'-and$env:GITHUB_REPOSITORY-ceq'sundaysebasidian-byte/PixelDuet'-and$env:GITHUB_RUN_ATTEMPT-ceq'1'-and$env:GITHUB_REF-ceq'refs/heads/qa/pixelduet-windows-public-ui-shell-011-012-r3') 'Dedicated disposable hosted branch only'
Need ($ExpectedQACommit-match'^[0-9a-f]{40}$'-and$env:GITHUB_SHA-ceq$ExpectedQACommit-and(git rev-parse HEAD).Trim()-ceq$ExpectedQACommit-and$LASTEXITCODE-eq0) 'Exact admitted checkout'
Need ($c.base-ceq'c2d285866bfc37ef36d4b6f7e70e827d8a24e54d'-and$c.repository-ceq$env:GITHUB_REPOSITORY-and$c.plannedBranch-ceq'qa/pixelduet-windows-public-ui-shell-011-012-r3') 'Exact original current formal binding'
Need ($c.old.version-ceq'0.1.1'-and$c.old.build-eq2-and$c.old.zipSHA256-ceq'8f7d9ec554cb6b8c332cf4a4202d40063209e54001dbef59a07658b7e59f9c53'-and$c.old.exeSHA256-ceq'd173de1fdde6a6c56e4e50e0adce43646e6fed24482ba8029c8a6edcbf23007c'-and$c.old.zipBytes-eq3197968-and$c.old.exeBytes-eq7402496) 'Exact original old release'
Need ($c.next.version-ceq'0.1.2'-and$c.next.build-eq3-and$c.next.zipSHA256-ceq'19cb11768e77fb2878f27340d5a93bf7c197c4f5c46934d7cc6999b7bf4719cf'-and$c.next.exeSHA256-ceq'65c0e7f9cc68c0a2bb5238599f48088762eb5810ecd24dd02c72e9ca6a39dcd0'-and$c.next.zipBytes-eq3217871-and$c.next.exeBytes-eq7408128-and$c.feed.sha256-ceq'9a518b765e21e0bbb62c6eefab0ffa975e1d73813ed8acff9c96143c6535d424') 'Exact original new release and signed public feed'
$hostTemp=(Resolve-Path -LiteralPath $env:RUNNER_TEMP).Path.TrimEnd('\')+'\'
$Evidence=[IO.Path]::GetFullPath($Evidence)
Need ($Evidence.StartsWith($hostTemp,[StringComparison]::OrdinalIgnoreCase)-and!(Test-Path -LiteralPath $Evidence)) 'Fresh isolated hosted evidence'
$OldZip=(Resolve-Path -LiteralPath $OldZip).Path;$NewZip=(Resolve-Path -LiteralPath $NewZip).Path;$NativeCS=(Resolve-Path -LiteralPath $NativeCS).Path
foreach($f in $OldZip,$NewZip,$NativeCS){
 Need ($f.StartsWith($hostTemp,[StringComparison]::OrdinalIgnoreCase)-and-not((Get-Item -LiteralPath $f).Attributes-band[IO.FileAttributes]::ReparsePoint)) 'Task-owned exact original input only'
}
Need ((Hash $OldZip)-ceq$c.old.zipSHA256-and(Get-Item -LiteralPath $OldZip).Length-eq$c.old.zipBytes-and(Hash $NewZip)-ceq$c.next.zipSHA256-and(Get-Item -LiteralPath $NewZip).Length-eq$c.next.zipBytes-and(Hash $NativeCS)-ceq'dbef08b93cbc928c0e1a43117920ba8dd1ed7cce6cdc3e03a3aba10fb9a4598c') 'Original signed release ZIPs and exact reused prior native helper'
New-Item -ItemType Directory -Path $Evidence|Out-Null
Add-Type -AssemblyName System.IO.Compression.FileSystem
Add-Type -AssemblyName System.Drawing
Add-Type -ReferencedAssemblies System.Drawing -TypeDefinition (Get-Content -LiteralPath $NativeCS -Raw -Encoding UTF8)
Add-Type -AssemblyName UIAutomationTypes
Add-Type -AssemblyName UIAutomationClient
Need ([DuetPerfNative]::DefaultInputDesktop()-and[DuetPerfNative]::KeysClear()) 'Owned interactive default hosted desktop'
$prefix='PixelDuet.Win32.Desktop';$zero=[IntPtr]::Zero
$owners=[Collections.Generic.List[object]]::new()
$cursor=[DuetPerfNative]::Cursor();$oldDPI=[DuetPerfNative]::SetThreadDpiAwarenessContext([IntPtr](-4))
$links=@();$knownLinks=@{};$activeShortcutProfile=$null
$sh=New-Object -ComObject WScript.Shell
function NoApp {
 Need ([DuetPerfNative]::FindWindow($prefix,'PixelDuet.Controller')-eq$zero-and@(Get-Process -Name PixelDuet,update-helper -ErrorAction SilentlyContinue).Count-eq0) 'Unowned app/helper present'
}
function ExactZip([string]$zip,[string]$label,$pin){
 $out=Join-Path $Evidence ($label+'-package')
 $z=[IO.Compression.ZipFile]::OpenRead($zip)
 try{
  $names=@($z.Entries|ForEach-Object FullName|Sort-Object)
  Need ($names.Count-eq5-and($names-join',')-ceq'install.cmd,LICENSE,PixelDuet.exe,README.md,recover.cmd') 'Exact known original ZIP member roster'
 }finally{$z.Dispose()}
 Expand-Archive -LiteralPath $zip -DestinationPath $out
 Need ((Hash (Join-Path $out 'PixelDuet.exe'))-ceq$pin.exeSHA256-and(Get-Item -LiteralPath (Join-Path $out 'PixelDuet.exe')).Length-eq$pin.exeBytes) 'Package executable exact original'
 return $out
}
function RecordOwner($p){
 try{
  $h=$p.Handle;$born=[uint64]$p.StartTime.ToUniversalTime().ToFileTimeUtc()
  $owners.Add([pscustomobject]@{Process=$p;ID=$p.Id;Handle=$h;Birth=$born})
 }catch{if(!$p.HasExited){throw}}
}
function RunWrapper([string]$pkg,[string]$file,[string]$profile){
 Need ($file-ceq'install.cmd'-or$file-ceq'recover.cmd') 'Original wrapper only'
 $wrapper=Join-Path $pkg $file
 Need ($wrapper-notmatch '["%&|<>^!\r\n]') 'Unexpected shell metacharacter in owned wrapper path'
 $cfg=New-Object Diagnostics.ProcessStartInfo
 $cfg.FileName=Join-Path ([Environment]::SystemDirectory) 'cmd.exe'
 $cfg.WorkingDirectory=$pkg;$cfg.UseShellExecute=$false
 $cfg.Arguments='/d /s /c ""'+$wrapper+'""'
 $cfg.EnvironmentVariables['LOCALAPPDATA']=$profile
 $p=[Diagnostics.Process]::Start($cfg);RecordOwner $p
 return $p
}
function Ready([int]$differentFrom=0){
 $watch=[Diagnostics.Stopwatch]::StartNew()
 while($watch.Elapsed.TotalSeconds-lt24){
  $h=[DuetPerfNative]::FindWindow($prefix,'PixelDuet.Controller')
  $orange=[DuetPerfNative]::FindWindow($prefix,('Pixel Duet '+[char]0x00B7+' Orange'))
  $cat=[DuetPerfNative]::FindWindow($prefix,('Pixel Duet '+[char]0x00B7+' Cat'))
  if($h-ne$zero-and$orange-ne$zero-and$cat-ne$zero){
   $id=[DuetPerfNative]::Owner($h)
   if($id-gt0-and$id-ne$differentFrom-and[DuetPerfNative]::Owner($orange)-eq$id-and[DuetPerfNative]::Owner($cat)-eq$id-and[DuetPerfNative]::IsWindowVisible($orange)-and[DuetPerfNative]::IsWindowVisible($cat)){
    return [pscustomobject]@{ID=$id;Controller=$h;Orange=$orange;Cat=$cat;ReadyMS=$watch.Elapsed.TotalMilliseconds}
   }
  }
  Start-Sleep -Milliseconds 100
 }
 throw 'Owned desktop did not become ready'
}
function Prove($owner,[string]$profile,$pin,[string]$name){
 $p=[Diagnostics.Process]::GetProcessById($owner.ID)
 $dir=Join-Path $profile 'PixelDuet';$exe=Join-Path $dir 'PixelDuet.exe'
 Need (!$p.HasExited-and$p.SessionId-eq[Diagnostics.Process]::GetCurrentProcess().SessionId) 'Exact current process session'
 $h=$p.Handle;$born=[uint64]$p.StartTime.ToUniversalTime().ToFileTimeUtc()
 $proof=[OwnedExecutableIdentity]::Read($h,[uint32]$p.Id,$born,$exe,$dir,$pin.exeSHA256,$pin.exeBytes)
 Save $proof $name;Need ($proof.Passed-and$proof.Stage-ceq'complete') 'Held process-image identity failed'
 RecordOwner $p
 return $p
}
function CloseOwned($p,$owner){
 Need (!$p.HasExited-and$p.Id-eq$owner.ID-and[DuetPerfNative]::Owner($owner.Controller)-eq$p.Id) 'Refuse unowned close'
 Need ([DuetPerfNative]::Send($owner.Controller,0x10,0)) 'Close dispatch failed'
 Need ($p.WaitForExit(5000)-and$p.ExitCode-eq0) 'Normal owned close failed'
}
function Capture($owner,[string]$name){
 foreach($pet in @(@{name='orange';h=$owner.Orange},@{name='cat';h=$owner.Cat})){
  Need ([DuetPerfNative]::Owner($pet.h)-eq$owner.ID) 'Capture ownership changed'
  [DuetPerfNative]::Photo($pet.h,(Join-Path $Evidence ($name+'-'+$pet.name+'.png')))
 }
}
function ReadLinks([string]$profile){
 $target=Join-Path $profile 'PixelDuet\PixelDuet.exe';$working=Split-Path $target -Parent
 $records=@()
 foreach($link in $links){
  Need ((Test-Path -LiteralPath $link -PathType Leaf)-and-not((Get-Item -LiteralPath $link).Attributes-band[IO.FileAttributes]::ReparsePoint)) 'Actual original shell shortcut missing'
  $lnk=$sh.CreateShortcut($link)
  Need ([string]::Equals($lnk.TargetPath,$target,[StringComparison]::OrdinalIgnoreCase)-and[string]::Equals($lnk.WorkingDirectory,$working,[StringComparison]::OrdinalIgnoreCase)) 'Shell shortcut target mismatch'
  $digest=Hash $link;$knownLinks[$link]=@{Target=$target;Working=$working;SHA256=$digest}
  $records+=@{Name=(Split-Path (Split-Path $link -Parent) -Leaf);SHA256=$digest;Target=$target;WorkingDirectory=$working}
 }
 Need ($records.Count-eq2) 'Both Start and Desktop links required'
 return $records
}
function RemoveOwnedLinks {
 # Capture only a partially-created shortcut targeting the exact owned profile;
 # the path was absent before this wrapper. Never adopt a different target.
 if($script:activeShortcutProfile){
  $target=Join-Path $script:activeShortcutProfile 'PixelDuet\PixelDuet.exe';$working=Split-Path $target -Parent
  foreach($link in $links){
   if(!$knownLinks.ContainsKey($link)-and(Test-Path -LiteralPath $link -PathType Leaf)-and-not((Get-Item -LiteralPath $link).Attributes-band[IO.FileAttributes]::ReparsePoint)){
    $current=$sh.CreateShortcut($link)
    if([string]::Equals($current.TargetPath,$target,[StringComparison]::OrdinalIgnoreCase)-and[string]::Equals($current.WorkingDirectory,$working,[StringComparison]::OrdinalIgnoreCase)){
     $knownLinks[$link]=@{Target=$target;Working=$working;SHA256=(Hash $link)}
    }
   }
  }
 }
 foreach($link in @($knownLinks.Keys)){
  if(!(Test-Path -LiteralPath $link)){continue}
  $saved=$knownLinks[$link];$current=$sh.CreateShortcut($link)
  if((Hash $link)-ceq$saved.SHA256-and[string]::Equals($current.TargetPath,$saved.Target,[StringComparison]::OrdinalIgnoreCase)-and[string]::Equals($current.WorkingDirectory,$saved.Working,[StringComparison]::OrdinalIgnoreCase)){
   Remove-Item -LiteralPath $link -Force
  }
 }
 $knownLinks.Clear();$script:activeShortcutProfile=$null
}
function InstallShell([string]$pkg,[string]$profile,$pin,[string]$receipt){
 Need (!(Test-Path -LiteralPath $profile)) 'Fresh installed test profile'
 New-Item -ItemType Directory -Path $profile|Out-Null
 foreach($link in $links){Need (!(Test-Path -LiteralPath $link)) 'Potential pre-existing shell shortcut'}
 $script:activeShortcutProfile=$profile
 $wrapper=RunWrapper $pkg 'install.cmd' $profile
 $owner=Ready;$p=Prove $owner $profile $pin ($receipt+'-image.json')
 Need ($wrapper.WaitForExit(20000)-and$wrapper.ExitCode-eq0) 'Actual install.cmd failed or paused'
 $lnks=@(ReadLinks $profile)
 Save @{oldOrNewVersion=$pin.version;wrapperExit=$wrapper.ExitCode;wrapperPID=$wrapper.Id;pid=$p.Id;exeSHA256=$pin.exeSHA256;profileWasAbsent=$true;shortcuts=$lnks;actualReady=$true} ($receipt+'.json')
 Capture $owner $receipt
 return [pscustomobject]@{Owner=$owner;Process=$p}
}
function OwnedTop([int]$id,[string]$kind){
 $watch=[Diagnostics.Stopwatch]::StartNew()
 $condition=[System.Windows.Automation.PropertyCondition]::new([System.Windows.Automation.AutomationElement]::ProcessIdProperty,[int]$id)
 while($watch.Elapsed.TotalSeconds-lt35){
  $found=@()
  $all=[System.Windows.Automation.AutomationElement]::RootElement.FindAll([System.Windows.Automation.TreeScope]::Children,$condition)
  foreach($e in $all){
   $x=$e.Current;$hwnd=[IntPtr]$x.NativeWindowHandle
   if($x.ClassName-ceq$kind-and!$x.IsOffscreen-and$hwnd-ne$zero-and[DuetPerfNative]::Owner($hwnd)-eq$id-and[DuetPerfNative]::IsWindowVisible($hwnd)){$found+=,$e}
  }
  Need ($found.Count-le1) 'Ambiguous owned native popup'
  if($found.Count-eq1){return $found[0]}
  Start-Sleep -Milliseconds 100
 }
 $observed=@()
 try{
  $all=[System.Windows.Automation.AutomationElement]::RootElement.FindAll([System.Windows.Automation.TreeScope]::Children,$condition)
  foreach($e in $all){
   $x=$e.Current;$hwnd=[IntPtr]$x.NativeWindowHandle
   if($hwnd-ne$zero-and[DuetPerfNative]::Owner($hwnd)-eq$id){$observed+=@{Class=$x.ClassName;Name=$x.Name;Visible=[DuetPerfNative]::IsWindowVisible($hwnd);Offscreen=$x.IsOffscreen}}
  }
 }catch{}
 Save @{pid=$id;requestedClass=$kind;observed=$observed} ('popup-missing-'+$kind.TrimStart('#')+'.json')
 throw 'Owned native UIA popup unavailable; HOLD without alternate dispatch'
}
function UniqueControl($container,[int]$id,$type,[string[]]$labels,[string]$automationID=''){
 $condition=[System.Windows.Automation.PropertyCondition]::new([System.Windows.Automation.AutomationElement]::ControlTypeProperty,$type)
 $all=$container.FindAll([System.Windows.Automation.TreeScope]::Descendants,$condition)
 $found=@()
 foreach($e in $all){
  $x=$e.Current
  if($x.ProcessId-eq$id-and!$x.IsOffscreen-and($type-eq[System.Windows.Automation.ControlType]::Text-or$x.IsEnabled)-and(!$labels.Count-or$labels-ccontains$x.Name)-and(!$automationID-or$x.AutomationId-ceq$automationID)){$found+=,$e}
 }
 if($found.Count-ne1){
  $observed=@()
  foreach($e in $all){
   try{$x=$e.Current;if($x.ProcessId-eq$id){$observed+=@{Name=$x.Name;AutomationID=$x.AutomationId;Enabled=$x.IsEnabled;Offscreen=$x.IsOffscreen}}}catch{}
  }
  Save @{pid=$id;matchCount=$found.Count;expectedLabels=$labels;expectedAutomationID=$automationID;observed=$observed} ('control-missing-'+$type.ProgrammaticName.Replace('.','-')+'.json')
 }
 Need ($found.Count-eq1) 'Missing/ambiguous exact owned UIA control'
 return $found[0]
}
function InvokeOnce($element,[string]$receipt,[int]$id,[string]$purpose){
 $x=$element.Current;Need ($x.ProcessId-eq$id-and$x.IsEnabled-and!$x.IsOffscreen) 'UIA control ownership changed'
 $pattern=$null
 Need ($element.TryGetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern,[ref]$pattern)) 'Actual UIA Invoke unsupported; HOLD'
 $label=[string]$x.Name;$controlID=[string]$x.AutomationId
 Save @{pid=$id;purpose=$purpose;label=$label;automationID=$controlID;attempts=1} ($receipt+'-attempt.json')
 # A disappearing native provider may report an exception after delivering an
 # action. Never retry. The distinct downstream stage/PID gates still must pass.
 $returned=$false;$errType=$null
 try{$pattern.Invoke();$returned=$true}catch{$errType=$_.Exception.GetType().FullName}
 Save @{pid=$id;purpose=$purpose;label=$label;automationID=$controlID;attempts=1;invokeReturned=$returned;exceptionType=$errType} ($receipt+'.json')
}
function PrefDigest([string]$profile){Hash (Join-Path $profile 'PixelDuet\preferences.json')}
function WaitNoHelper {
 $watch=[Diagnostics.Stopwatch]::StartNew()
 while($watch.Elapsed.TotalSeconds-lt20){
  if(@(Get-Process -Name update-helper -ErrorAction SilentlyContinue).Count-eq0){return}
  Start-Sleep -Milliseconds 100
 }
 throw 'Actual update helper not retired'
}
try{
 NoApp
 $rootUser=[IO.Path]::GetFullPath($env:USERPROFILE).TrimEnd('\')+'\'
 foreach($kind in @('DesktopDirectory','Programs')){
  $folder=[Environment]::GetFolderPath($kind)
  Need ($folder-and([IO.Path]::GetFullPath($folder).StartsWith($rootUser,[StringComparison]::OrdinalIgnoreCase))-and(Test-Path -LiteralPath $folder -PathType Container)-and-not((Get-Item -LiteralPath $folder).Attributes-band[IO.FileAttributes]::ReparsePoint)) 'Actual disposable user shell folder not available'
  $links+=,(Join-Path $folder 'Pixel Duet.lnk')
 }
 Need ($links.Count-eq2-and$links[0]-cne$links[1]) 'Distinct actual shell folders'
 foreach($link in $links){Need (!(Test-Path -LiteralPath $link)) 'Pre-existing shortcut; HOLD without touching'}
 $oldPkg=ExactZip $OldZip 'old' $c.old;$newPkg=ExactZip $NewZip 'new' $c.next
 Save @{oldZIP=(Hash $OldZip);newZIP=(Hash $NewZip);oldEXE=(Hash (Join-Path $oldPkg 'PixelDuet.exe'));newEXE=(Hash (Join-Path $newPkg 'PixelDuet.exe'));actualRunner=$env:RUNNER_OS;checkout=$ExpectedQACommit;hostedOnly=$true} 'inputs.json'
 $profile=Join-Path $Evidence 'upgrade-profile'
 $initial=InstallShell $oldPkg $profile $c.old 'old-shell'
 $old=$initial.Process;$owner=$initial.Owner
 $dir=Join-Path $profile 'PixelDuet';$target=Join-Path $dir 'PixelDuet.exe';$prefs=Join-Path $dir 'preferences.json';$pending=Join-Path $dir 'pending.exe';$manifest=Join-Path $dir 'pending.json';$helper=Join-Path $dir 'update-helper.exe';$last=Join-Path $dir 'last-check'
 foreach($f in $pending,$manifest,$helper,$last){Need (!(Test-Path -LiteralPath $f)) 'No seeded or stale product update files'}
 Save @{pid=$old.Id;pendingAbsent=$true;feedAbsent=$true;helperAbsent=$true;lastCheckAbsent=$true} 'preupdate-absence.json'
 $r=[DuetPerfNative]::Bounds($owner.Orange);$x=[int](($r.L+$r.Rt)/2);$y=[int](($r.T+$r.B)/2)
 Need ([DuetPerfNative]::Owner($owner.Orange)-eq$old.Id-and[DuetPerfNative]::KeysClear()-and[DuetPerfNative]::Hit($owner.Orange,$x,$y)-and[DuetPerfNative]::SetCursorPos($x,$y)) 'Owned menu trigger unavailable'
 Need ([DuetPerfNative]::Send($owner.Orange,0x205,0)) 'Actual owned right-button menu dispatch failed'
 $menu=OwnedTop $old.Id '#32768'
 $menuHWND=[IntPtr]$menu.Current.NativeWindowHandle
 Save @{pid=$old.Id;popupOwner=[DuetPerfNative]::Owner($menuHWND);class=$menu.Current.ClassName;hwnd=$menuHWND.ToInt64()} 'menu-owned.json'
 $weekly=UniqueControl $menu $old.Id ([System.Windows.Automation.ControlType]::MenuItem) @('Check weekly','每周检查更新')
 InvokeOnce $weekly 'weekly-menu' $old.Id 'actual opt-in weekly check'
 $dialog=OwnedTop $old.Id '#32770'
 Need ($dialog.Current.Name-ceq'Pixel Duet') 'Unexpected actual owned update dialog'
 $announcement=UniqueControl $dialog $old.Id ([System.Windows.Automation.ControlType]::Text) @('Version 0.1.2 is ready. Install and restart?','0.1.2 版已准备好，安装并重启？')
 Need ((Test-Path -LiteralPath $pending -PathType Leaf)-and(Test-Path -LiteralPath $manifest -PathType Leaf)-and(Test-Path -LiteralPath $last -PathType Leaf)-and!(Test-Path -LiteralPath $helper)-and(Hash $pending)-ceq$c.next.exeSHA256-and(Get-Item -LiteralPath $pending).Length-eq$c.next.exeBytes-and(Hash $manifest)-ceq$c.feed.sha256) 'Actual product-only signed public stage must precede consent, never seeded'
 $prefBefore=Get-Content -LiteralPath $prefs -Raw -Encoding UTF8|ConvertFrom-Json
 Need ($prefBefore.Automatic-is[bool]-and$prefBefore.Automatic-and$prefBefore.Position-is[bool]-and$prefBefore.Position-and$prefBefore.Reduce-is[bool]-and$prefBefore.Behavior-ge0-and$prefBefore.Behavior-le2-and@($prefBefore.Outfits).Count-eq2) 'Actual weekly opt-in or preference state not persisted'
 # Capture old app state while the old owned dialog blocks consent. This is
 # the authoritative pre-consent baseline, never a digest taken after relaunch.
 $prefPreConsent=PrefDigest $profile
 Need (!$old.HasExited-and[DuetPerfNative]::Owner([IntPtr]$dialog.Current.NativeWindowHandle)-eq$old.Id) 'Old preference baseline not witnessed before consent'
 $dialogHWND=[IntPtr]$dialog.Current.NativeWindowHandle;$dialogPicture=$false
 Need ([DuetPerfNative]::Owner($dialogHWND)-eq$old.Id) 'Owned consent dialog changed'
 try{[DuetPerfNative]::Photo($dialogHWND,(Join-Path $Evidence 'public-ready-dialog.png'));$dialogPicture=$true}catch{}
 Save @{pid=$old.Id;dialogOwner=[DuetPerfNative]::Owner($dialogHWND);dialogHWND=$dialogHWND.ToInt64();dialogScreenshot=$dialogPicture;message=$announcement.Current.Name;pendingSHA256=(Hash $pending);pendingBytes=(Get-Item -LiteralPath $pending).Length;feedSHA256=(Hash $manifest);actualLastCheck=$true;helperAbsent=$true;automatic=$prefBefore.Automatic;preferencesSHA256=$prefPreConsent;preConsentOldStillRunning=$true;noSeededUpdateFiles=$true} 'public-staged-before-consent.json'
 $yes=UniqueControl $dialog $old.Id ([System.Windows.Automation.ControlType]::Button) @() '6'
 InvokeOnce $yes 'consent' $old.Id 'actual owned install and restart confirmation'
 Need ($old.WaitForExit(24000)-and$old.ExitCode-eq0) 'Real old app did not exit'
 $newOwner=Ready $old.Id;$new=Prove $newOwner $profile $c.next 'upgraded-image.json'
 WaitNoHelper
 Need ((Hash $target)-ceq$c.next.exeSHA256-and(Hash ($target+'.previous'))-ceq$c.old.exeSHA256-and!(Test-Path -LiteralPath $pending)-and!(Test-Path -LiteralPath $manifest)-and!(Test-Path -LiteralPath (Join-Path $dir 'install-in-progress.json'))) 'Actual signed replacement/backup/retirement mismatch'
 $prefNewReady=PrefDigest $profile;Need ($prefNewReady-ceq$prefPreConsent) 'Actual persisted preferences changed upon relaunch'
 Capture $newOwner 'upgraded';CloseOwned $new $newOwner;NoApp
 $prefNewExit=PrefDigest $profile;Need ($prefPreConsent-ceq$prefNewExit) 'Actual persisted preferences changed after new normal close'
 Save @{oldPID=$old.Id;oldExit=$old.ExitCode;newPID=$new.Id;newExit=$new.ExitCode;installedSHA256=(Hash $target);previousSHA256=(Hash ($target+'.previous'));oldPreConsentPrefsSHA256=$prefPreConsent;newReadyPrefsSHA256=$prefNewReady;newPrefsSHA256=$prefNewExit;automatic=$prefBefore.Automatic;helperRetired=$true;pendingRetired=$true;journalRetired=$true} 'upgrade.json'
 # Distinct shell-wrapper recovery uses the original tested interrupted-journal scenario.
 # It is not an automatic rollback induced by a real outage.
 $journal=Join-Path $dir 'install-in-progress.json'
 [IO.File]::WriteAllText($journal,([ordered]@{Previous=$c.old.exeSHA256;Next=$c.next.exeSHA256}|ConvertTo-Json -Compress),(New-Object Text.UTF8Encoding($false)))
 $recovery=RunWrapper $newPkg 'recover.cmd' $profile
 Need ($recovery.WaitForExit(15000)-and$recovery.ExitCode-eq0-and(Hash $target)-ceq$c.old.exeSHA256-and!(Test-Path -LiteralPath $journal)-and(PrefDigest $profile)-ceq$prefNewExit) 'Actual original recover.cmd wrapper failed'
 Save @{wrapperPID=$recovery.Id;wrapperExit=$recovery.ExitCode;restoredSHA256=(Hash $target);preferencesSHA256=(PrefDigest $profile);simulatedInterruptedJournal=$true;journalRetired=$true} 'recovery-shell.json'
 RemoveOwnedLinks;foreach($link in $links){Need (!(Test-Path -LiteralPath $link)) 'Old owned shortcut not retired'}
 $freshProfile=Join-Path $Evidence 'fresh-current-profile'
 $fresh=InstallShell $newPkg $freshProfile $c.next 'current-shell'
 CloseOwned $fresh.Process $fresh.Owner;NoApp
 $fp=Get-Content -LiteralPath (Join-Path $freshProfile 'PixelDuet\preferences.json') -Raw|ConvertFrom-Json
 Need ($fp.Automatic-is[bool]-and!$fp.Automatic-and$fp.Reduce-is[bool]-and!$fp.Reduce-and$fp.Position-is[bool]-and$fp.Position-and$fp.Behavior-eq0-and($fp.Outfits-join',')-ceq'0,0') 'Actual fresh current ordinary preferences'
 Save @{pid=$fresh.Process.Id;automatic=$fp.Automatic;reduce=$fp.Reduce;position=$fp.Position;behavior=$fp.Behavior;outfits=@($fp.Outfits);preferencesSHA256=(PrefDigest $freshProfile)} 'fresh-defaults.json'
 RemoveOwnedLinks;foreach($link in $links){Need (!(Test-Path -LiteralPath $link)) 'Current owned shortcut not retired'}
 Save @{status='ACTUAL_PUBLIC_OLD_UI_SIGNED_UPDATE_AND_SHELL_WRAPPERS_PASS';old=$c.old.version;next=$c.next.version;noSeededUpdate=$true;productionSignerInvoked=$false;newRelease=$false} 'terminal.json'
}catch{
 if(!(Test-Path -LiteralPath (Join-Path $Evidence 'terminal.json'))){Save @{status='HOLD';reason=$_.Exception.Message;productionSignerInvoked=$false;newRelease=$false} 'terminal.json'}
 throw
}finally{
 $forced=@()
 foreach($x in $owners){
  $p=$x.Process
  if(!$p.HasExited-and$p.Id-eq$x.ID-and$p.Handle-eq$x.Handle-and[uint64]$p.StartTime.ToUniversalTime().ToFileTimeUtc()-eq$x.Birth){
   $p.Kill();$forced+=@{ID=$x.ID;stopped=$p.WaitForExit(5000)}
  }
 }
 RemoveOwnedLinks
 $left=@($links|Where-Object{Test-Path -LiteralPath $_})
 $cursorRestored=[DuetPerfNative]::SetCursorPos($cursor.X,$cursor.Y)
 if($oldDPI-ne$zero){$null=[DuetPerfNative]::SetThreadDpiAwarenessContext($oldDPI)}
 Save @{forced=$forced;remainingLinks=$left;remainingAppOrHelper=@(Get-Process -Name PixelDuet,update-helper -ErrorAction SilentlyContinue).Count;cursorRestored=$cursorRestored;hostedDisposable=$true} 'cleanup.json'
}
