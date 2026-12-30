param([Parameter(Mandatory)][string]$Repo,[Parameter(Mandatory)][string]$QA)
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -cne 'true' -or $env:RUNNER_OS -cne 'Windows' -or $env:RUNNER_ARCH -cne 'X64' -or $env:GITHUB_RUN_ATTEMPT -cne '1' -or $env:GITHUB_REF -cne 'refs/heads/qa/pixelduet-integrated-stable-ab-1231'){throw 'Exact standard hosted QA only'}
$ev=Join-Path $env:RUNNER_TEMP 'pixelduet-integrated-proof-evidence'
$work=Join-Path $env:RUNNER_TEMP 'pixelduet-integrated-proof-work'
$tools=Join-Path $env:RUNNER_TEMP 'pixelduet-integrated-proof-toolchain'
if((Test-Path $ev)-or(Test-Path $work)-or(Test-Path $tools)){throw 'Fresh owned proof roots required'}
New-Item -ItemType Directory -Path $ev,$tools|Out-Null
$py=Get-Command python.exe -CommandType Application -All -ErrorAction Stop | Where-Object {$_.Source -notmatch '[\/]WindowsApps[\/]'} | Select-Object -First 1
if(!$py){throw 'Actual Python missing'}
function Need([bool]$v,[string]$why){if(!$v){throw $why}}
function Hash([string]$path){return (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant()}
function Save($value,[string]$path){Need (!(Test-Path -LiteralPath $path)) 'Immutable output exists';$value|ConvertTo-Json -Depth 16|Set-Content -LiteralPath $path -Encoding utf8}
$expected=Join-Path $QA 'contract.json'
$contract=Get-Content -LiteralPath $expected -Raw|ConvertFrom-Json
 Need ((Hash $expected)-ceq'e0f4987062c2c38ff00138aaf79f62edbbc995017a538c8f5e8baad6d261ca40') 'Prospective exact contract'
Get-ChildItem -LiteralPath $QA -File | Copy-Item -Destination $ev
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
 $builds=@{};$bins=@{};$hashes=@{};$sizes=@{}
 foreach($label in 'A','B'){
  $stage="$label-prepare"
  $wa=Join-Path $work "$label/Windows";$dir=Join-Path $ev $label
  $bin=Join-Path $work "$label-product";$local=Join-Path $work "$label-owned-appdata"
  New-Item -ItemType Directory -Path $dir,$local,$bin|Out-Null
  $env:LOCALAPPDATA=$local
  Push-Location $wa
  try{
   & $py.Source -B -X utf8 tools/export.py
   Need ($LASTEXITCODE-eq0) "$label art generation"
   $arts=[ordered]@{}
   foreach($p in 'Windows/art/atlas.bin','Windows/art/catalog.json','Windows/art_windows_amd64.syso'){
    $h=Hash (Join-Path (Join-Path $work $label) $p)
    Need ($h-ceq$contract.source.art.$label.$p) "$label exact same artwork: $p"
    $arts[$p]=$h
   }
   $stage="$label-ordinary";$ordinary=Join-Path $dir 'ordinary.jsonl'
   & $go test -json -count=1 ./... 2>&1 | Tee-Object -FilePath $ordinary
   $ordinaryExit=$LASTEXITCODE
   Need ($ordinaryExit-eq0) "$label ordinary complete test suite"
   $stage="$label-product-build"
   $prod=Join-Path $bin 'PixelDuet.exe'
   & $go build -buildvcs=false -trimpath -ldflags '-H windowsgui -s -w' -o $prod .
   $prodExit=$LASTEXITCODE
   Need ($prodExit-eq0-and(Test-Path $prod -PathType Leaf)) "$label production build"
   $hashes[$label]=Hash $prod;$sizes[$label]=(Get-Item -LiteralPath $prod).Length;$bins[$label]=$prod
   Copy-Item -LiteralPath $prod -Destination (Join-Path $dir 'PixelDuet.exe')
   Need ((Hash (Join-Path $dir 'PixelDuet.exe'))-ceq$hashes[$label]) 'Exact built EXE artifact readback'
   $br=Join-Path $dir 'build.json'
   Save @{label=$label;ordinaryExit=$ordinaryExit;ordinaryLogSHA256=(Hash $ordinary);productionBuildExit=$prodExit;productionSHA256=$hashes[$label];productionBytes=$sizes[$label];art=$arts} $br
   $builds[$label]=Hash $br
  }finally{Pop-Location;$env:LOCALAPPDATA=$oldLocal}
 }
 $stage='candidate-normal-desktop-smoke'
 $legacy=Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell/v1.0/powershell.exe'
 Need (Test-Path -LiteralPath $legacy -PathType Leaf) 'Inbox Windows PowerShell desktop host missing'
 $desktop=Join-Path $ev 'desktop'
 & $legacy -NoProfile -NonInteractive -File (Join-Path $work 'B/Windows/tools/desktop-smoke.ps1') -Exe $bins.B -Evidence $desktop
 Need ($LASTEXITCODE-eq0) 'Native product standard desktop smoke'
 Need (@(Get-Process -Name 'PixelDuet','Pixel Duet' -ErrorAction SilentlyContinue).Count-eq0) 'Standard owned smoke still present'
 $result=Join-Path $desktop 'result.json';$smoke=Get-Content -LiteralPath $result -Raw|ConvertFrom-Json
 Need ($smoke.Pass-eq$true-and$smoke.ExecutableSHA256.ToLowerInvariant()-ceq$hashes.B) 'Native product exact smoke receipt'
 $pictures=[ordered]@{}
 foreach($name in 'vitals.png','orange.png','cat.png','orange-click.png'){$pictures[$name]=Hash (Join-Path $desktop $name)}
 Copy-Item -LiteralPath (Join-Path $work 'B/Windows/art/atlas.bin'),(Join-Path $work 'B/Windows/art/catalog.json') -Destination $ev
 $embedded=[ordered]@{}
 foreach($name in 'atlas.bin','catalog.json'){$p=Join-Path $ev $name;$embedded[$name]=@{sha256=(Hash $p);bytes=(Get-Item $p).Length}}
 $source=Get-Content -LiteralPath (Join-Path $ev 'source-proof.json') -Raw|ConvertFrom-Json
 $binding=Join-Path $ev 'input-binding.json'
 Save @{schema='pixelduet-integrated-actual-input-v1';checkout=$source.head;base=$source.base;baseTree=$source.baseTree;product=$source.parent;productTree=$source.productTree;sourceProofSHA256=(Hash (Join-Path $ev 'source-proof.json'));toolchainSHA256=(Hash (Join-Path $ev 'toolchain.json'));contractSHA256=(Hash $expected);buildReceipts=$builds;baseline=$bins.A;candidate=$bins.B;baselineSHA256=$hashes.A;candidateSHA256=$hashes.B;baselineBytes=$sizes.A;candidateBytes=$sizes.B;materialRoot=$work;embedded=$embedded;desktopSHA256=(Hash $result);desktopPictures=$pictures;stableGo='go1.27.5';productionApproval=$false} $binding
 $stage='actual-paired-whole-application'
 $native=Join-Path $ev 'native'
 & $legacy -NoProfile -NonInteractive -File (Join-Path $QA 'measure.ps1') -Baseline $bins.A -BaselineSHA256 $hashes.A -Candidate $bins.B -Evidence $native -Binding $binding -Python $py.Source -AuthorizedContractSHA256 (Hash $expected)
 $measurementExit=$LASTEXITCODE
 $qualification=Join-Path $native 'qualification.json'
 Need (Test-Path -LiteralPath $qualification -PathType Leaf) 'Actual performance report missing (retain raw first failure)'
 $qual=Get-Content -LiteralPath $qualification -Raw -Encoding UTF8|ConvertFrom-Json
 Need ($qual.status-in@('ACTUAL_STABLE_INTEGRATED_PERFORMANCE_GATE_PASS_NOT_RELEASE','ACTUAL_COMPLETE_PERFORMANCE_GATE_HOLD')-and$qual.actualNativeRuns-eq8-and$qual.measuredMatrixRuns-eq6-and$qual.actualDiagnosticRuns-eq2) 'Actual native full evidence invalid'
 Need (($measurementExit-eq0-and$qual.performanceApproval-eq$true)-or($measurementExit-ne0-and$qual.performanceApproval-eq$false)) 'Native terminal/gate mismatch'
 Save @{status=$qual.status;measurementExit=$measurementExit;qualificationSHA256=(Hash $qualification);actualNativeRuns=$qual.actualNativeRuns;productionApproval=$false;performanceApproval=$qual.performanceApproval} (Join-Path $ev 'terminal.json')
 if(!$qual.performanceApproval){throw 'Complete valid native evidence; prospective performance target HOLD (not a functional failure)'}
}catch{
 if(!(Test-Path -LiteralPath (Join-Path $ev 'terminal.json'))){Save @{status='HOLD';stage=$stage;reason=$_.Exception.Message;productionApproval=$false;performanceApproval=$false} (Join-Path $ev 'terminal.json')}
 throw
}
