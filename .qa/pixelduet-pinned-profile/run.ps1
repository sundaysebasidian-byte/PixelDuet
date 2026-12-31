param([Parameter(Mandatory)][string]$Repo,[Parameter(Mandatory)][string]$QA)
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -cne 'true' -or $env:RUNNER_OS -cne 'Windows' -or $env:RUNNER_ARCH -cne 'X64' -or $env:GITHUB_RUN_ATTEMPT -cne '1' -or $env:GITHUB_REF -cne 'refs/heads/qa/pixelduet-pinned-resource-profile-1231'){throw 'Exact standard hosted QA only'}
$ev=Join-Path $env:RUNNER_TEMP 'pixelduet-pinned-proof-evidence'
$work=Join-Path $env:RUNNER_TEMP 'pixelduet-pinned-proof-work'
$tools=Join-Path $env:RUNNER_TEMP 'pixelduet-pinned-proof-toolchain'
if((Test-Path $ev)-or(Test-Path $work)-or(Test-Path $tools)){throw 'Fresh owned proof roots required'}
New-Item -ItemType Directory -Path $ev,$tools|Out-Null
$py=Get-Command python.exe -CommandType Application -All -ErrorAction Stop | Where-Object {$_.Source -notmatch '[\/]WindowsApps[\/]'} | Select-Object -First 1
if(!$py){throw 'Actual Python missing'}
function Need([bool]$v,[string]$why){if(!$v){throw $why}}
function Hash([string]$path){return (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant()}
function Save($value,[string]$path){Need (!(Test-Path -LiteralPath $path)) 'Immutable output exists';$value|ConvertTo-Json -Depth 16|Set-Content -LiteralPath $path -Encoding utf8}
$expected=Join-Path $QA 'expected.json'
$contract=Get-Content -LiteralPath $expected -Raw|ConvertFrom-Json
Copy-Item -LiteralPath $expected,(Join-Path $QA 'reduced_native_windows_test.go'),(Join-Path $QA 'profile_native_windows_test.go'),(Join-Path $QA 'prepare.py'),(Join-Path $QA 'review.py'),(Join-Path $QA 'run.ps1'),(Join-Path $QA 'application-resources.ps1'),(Join-Path $QA 'oracle.py'),(Join-Path $QA 'native.cs'),(Join-Path $QA 'native-redraw.cs'),(Join-Path $QA 'owned-memory-accounting.cs') -Destination $ev
$stage='binary-source-admission'
try{
 & $py.Source -B (Join-Path $QA 'prepare.py') $Repo $work $expected
 Need ($LASTEXITCODE-eq0) 'Exact source projection failed'
 Copy-Item -LiteralPath (Join-Path $work 'source-proof.json') -Destination $ev
 $stage='pinned-stable-toolchain'
 $zip=Join-Path $tools 'go1.27.5.windows-amd64.zip'
 Invoke-WebRequest -Uri 'https://go.dev/dl/go1.27.5.windows-amd64.zip' -OutFile $zip -MaximumRedirection 3 -TimeoutSec 180
 Need ((Hash $zip)-ceq$contract.go.zipSHA256) 'Official stable archive digest'
 Expand-Archive -LiteralPath $zip -DestinationPath $tools
 $env:GOROOT=Join-Path $tools 'go'
 $go=Join-Path $env:GOROOT 'bin/go.exe'
 Need ((Hash $go)-ceq$contract.go.exeSHA256) 'Official stable Go executable'
 Need ([string]::IsNullOrEmpty($env:GOFIPS140)-and[string]::IsNullOrEmpty($env:GODEBUG)-and[string]::IsNullOrEmpty($env:GOEXPERIMENT)) 'No unexpected runtime override'
 $env:GOTOOLCHAIN='local';$env:GOENV='off';$env:GOWORK='off';$env:GOPROXY='off';$env:GOSUMDB='off';$env:CGO_ENABLED='0';$env:GOOS='windows';$env:GOARCH='amd64';$env:GOAMD64='v1';$env:PYTHONUTF8='1'
 $env:GOPATH=Join-Path $tools 'gopath';$env:GOCACHE=Join-Path $tools 'gocache';$env:GOMODCACHE=Join-Path $tools 'gomodcache'
 $actual=(& $go version).Trim()
 Need ($LASTEXITCODE-eq0-and$actual-ceq'go version go1.27.5 windows/amd64') 'Exact stable selected toolchain'
 Save @{goVersion=$actual;archiveSHA256=(Hash $zip);goExeSHA256=(Hash $go);sourceProofSHA256=(Hash (Join-Path $ev 'source-proof.json'));noPreview=$true} (Join-Path $ev 'toolchain.json')
 $oldLocal=$env:LOCALAPPDATA
 foreach($label in @('A','B')){
  $stage="$label-prepare"
  $wa=Join-Path $work "$label/Windows";$dir=Join-Path $ev $label
  New-Item -ItemType Directory -Path $dir|Out-Null
  $local=Join-Path $work "$label-owned-appdata"
  New-Item -ItemType Directory -Path $local|Out-Null
  $env:LOCALAPPDATA=$local
  Push-Location $wa
  try{
   # Generate exact identical source art, then execute ordinary complete tests.
   & $py.Source -B -X utf8 tools/export.py
   Need ($LASTEXITCODE-eq0) "$label art generation"
   $atlas=Hash (Join-Path $wa 'art/atlas.bin');$catalog=Hash (Join-Path $wa 'art/catalog.json')
   $icon=Hash (Join-Path $wa 'art_windows_amd64.syso')
   Need ($atlas-ceq$contract.art.'atlas.bin'-and$catalog-ceq$contract.art.'catalog.json'-and$icon-ceq$contract.art.'art_windows_amd64.syso') "$label exact same artwork"
   $stage="$label-ordinary"
   $ordinary=Join-Path $dir 'ordinary.jsonl'
   & $go test -json -count=1 ./... 2>&1 | Tee-Object -FilePath $ordinary
   $ordinaryExit=$LASTEXITCODE
   Need ($ordinaryExit-eq0) "$label ordinary complete test suite"
   $stage="$label-product-build"
   $bindir=Join-Path $work "$label-bin";New-Item -ItemType Directory -Path $bindir|Out-Null;$prod=Join-Path $bindir "PixelDuet.exe"
   & $go build -buildvcs=false -trimpath -ldflags '-H windowsgui -s -w' -o $prod .
   $prodExit=$LASTEXITCODE
   Need ($prodExit-eq0-and(Test-Path $prod -PathType Leaf)) "$label production build"
   if($label-ceq'A'){Need ((Hash $prod)-ceq$contract.stableExeSHA256) 'Rebuilt stable shipping executable identity'}
   $stage="$label-native-test-compile"
   $fixture=Join-Path $wa 'reduced_native_windows_test.go'
   Need (!(Test-Path $fixture)) 'Fresh native fixture path'
   Copy-Item -LiteralPath (Join-Path $QA 'reduced_native_windows_test.go') -Destination $fixture
   Need ((Hash $fixture)-ceq(Hash (Join-Path $QA 'reduced_native_windows_test.go'))) 'Exact same owned native test fixture'
   $profileFixture=Join-Path $wa 'profile_native_windows_test.go'
   Need (!(Test-Path $profileFixture)) 'Fresh profile fixture'
   Copy-Item -LiteralPath (Join-Path $QA 'profile_native_windows_test.go') -Destination $profileFixture
   Need ((Hash $profileFixture)-ceq(Hash (Join-Path $QA 'profile_native_windows_test.go'))) 'Exact same owned profile fixture'
   $native=Join-Path $work "$label-quiet-proof.test.exe"
   & $go test -c -o $native .
   $compileExit=$LASTEXITCODE
   Need ($compileExit-eq0-and(Test-Path $native -PathType Leaf)) "$label native proof compile"
   $stage="$label-native-run-once"
   $env:PIXELDUET_QUIET_PROOF=$label
   $env:PIXELDUET_QUIET_EVIDENCE=Join-Path $dir 'native.json'
   $nlog=Join-Path $dir 'native.log'
   & $native '-test.run=^TestReducedBeatNativeProof$' '-test.count=1' '-test.timeout=90s' '-test.v' 2>&1 | Tee-Object -FilePath $nlog
   $nativeExit=$LASTEXITCODE
   $raw=$env:PIXELDUET_QUIET_EVIDENCE
   Save @{label=$label;ordinaryExit=$ordinaryExit;ordinaryLogSHA256=(Hash $ordinary);productionBuildExit=$prodExit;productionSHA256=(Hash $prod);productionBytes=(Get-Item $prod).Length;compileNativeExit=$compileExit;nativeSHA256=(Hash $native);nativeBytes=(Get-Item $native).Length;nativeExit=$nativeExit;nativeLogSHA256=(Hash $nlog);nativeRawSHA256=$(if(Test-Path $raw){Hash $raw}else{$null});atlasSHA256=$atlas;catalogSHA256=$catalog;iconSHA256=$icon} (Join-Path $dir 'build.json')
   Need ($nativeExit-eq0-and(Test-Path $raw -PathType Leaf)) "$label actual scoped native test first outcome"
   $stage="$label-pinned-profile-native-run-once"
   $env:PIXELDUET_PROFILE_LABEL=$label;$env:PIXELDUET_PROFILE_OUT=Join-Path $dir 'profile-native.json'
   $env:PIXELDUET_PROFILE_CPU=Join-Path $dir 'cpu.pprof'
   & $native '-test.run=^TestPinnedProfileNative$' '-test.count=1' '-test.timeout=155s' '-test.v' 2>&1 | Tee-Object -FilePath (Join-Path $dir 'profile-native.log')
   $profileExit=$LASTEXITCODE
   Need ($profileExit-eq0-and(Test-Path $env:PIXELDUET_PROFILE_OUT -PathType Leaf)-and(Test-Path $env:PIXELDUET_PROFILE_CPU -PathType Leaf)) "$label actual native pinned profile first outcome"
   & $go tool pprof -top -nodecount=25 $native $env:PIXELDUET_PROFILE_CPU 2>&1|Tee-Object -FilePath (Join-Path $dir 'cpu-profile-top.txt')
   $pprofExit=$LASTEXITCODE
   Save @{nativeExit=$profileExit;rawSHA256=(Hash $env:PIXELDUET_PROFILE_OUT);profileSHA256=(Hash $env:PIXELDUET_PROFILE_CPU);profileTopExit=$pprofExit;profileTopSHA256=(Hash (Join-Path $dir 'cpu-profile-top.txt'));diagnosticOnly=$true} (Join-Path $dir 'profile-build.json')

  } finally {
   Pop-Location
   Remove-Item Env:PIXELDUET_QUIET_PROOF,Env:PIXELDUET_QUIET_EVIDENCE,Env:PIXELDUET_PROFILE_LABEL,Env:PIXELDUET_PROFILE_OUT,Env:PIXELDUET_PROFILE_CPU -ErrorAction SilentlyContinue
   $env:LOCALAPPDATA=$oldLocal
  }
 }
 $stage='actual-fixed-product-application-resources'
 $ap=Join-Path $work 'A-bin/PixelDuet.exe';$bp=Join-Path $work 'B-bin/PixelDuet.exe'
 $binding=Join-Path $ev 'binding.json'
 Save @{base=$contract.baseCommit;baseline=$ap;baselineSHA256=(Hash $ap);baselineBytes=(Get-Item -LiteralPath $ap).Length;candidate=$bp;candidateSHA256=(Hash $bp);candidateBytes=(Get-Item -LiteralPath $bp).Length;materialRoot=$work;productionApproval=$false} $binding
 $ps=Join-Path $env:SystemRoot 'System32/WindowsPowerShell/v1.0/powershell.exe'
 Need (Test-Path $ps -PathType Leaf) 'Existing inbox Windows PowerShell'
 & $ps -NoProfile -NonInteractive -ExecutionPolicy Bypass -File (Join-Path $QA 'application-resources.ps1') -Binding $binding -QA $QA -Evidence (Join-Path $ev 'resources')
 Need ($LASTEXITCODE-eq0) 'Actual fixed production resource cohort first outcome'
 $stage='read-only-actual-replay'
 & $py.Source -B (Join-Path $QA 'review.py') $ev $binding (Join-Path $work 'A/Windows/art')
 Need ($LASTEXITCODE-eq0) 'Actual profile/resource evidence gate HOLD'
 Save @{status='PINNED_RESOURCE_NATIVE_PROFILE_COMPLETE_NOT_RELEASE';productionApproval=$false;fullAppPerformanceApproval=$false;priorDirectCallHoldUnchanged=$true;noInstaller=$true;qualifiedScope='fixed pinned workload'} (Join-Path $ev 'terminal.json')
}catch{
 Save @{status='HOLD';stage=$stage;reason=$_.Exception.Message;productionApproval=$false;fullAppPerformanceApproval=$false} (Join-Path $ev 'terminal.json')
 throw
}
