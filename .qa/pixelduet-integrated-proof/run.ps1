param([Parameter(Mandatory)][string]$Repo,[Parameter(Mandatory)][string]$QA)
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -cne 'true' -or $env:RUNNER_OS -cne 'Windows' -or $env:RUNNER_ARCH -cne 'X64' -or $env:GITHUB_RUN_ATTEMPT -cne '1' -or $env:GITHUB_REF -cne 'refs/heads/qa/pixelduet-windows-render-1231'){throw 'Exact standard hosted QA only'}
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
 Need ((Hash $expected)-ceq'78d419bf1a1c32db327ee28e5dfc14a64f92937dff7f112c852b094fc0b899a3') 'Prospective exact contract'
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
 $stage='actual-controlled-native-render'
 $render=Join-Path $ev 'render';New-Item -ItemType Directory -Path $render|Out-Null
 $probeSource=Join-Path $QA 'render_probe_windows_test.go'
 Need ((Hash $probeSource)-ceq$contract.render.qaSourceSHA256) 'Exact QA-only Go render fixture'
 $probeBins=@{}
 foreach($label in 'A','B'){
  $wa=Join-Path $work "$label/Windows";$qaCopy=Join-Path $wa 'render_probe_windows_test.go'
  Need (!(Test-Path -LiteralPath $qaCopy)) 'QA fixture unexpectedly present in production source'
  Copy-Item -LiteralPath $probeSource -Destination $qaCopy
  Need ((Hash $qaCopy)-ceq$contract.render.qaSourceSHA256) 'QA fixture exact readback'
  $testBin=Join-Path $render "probe-$label.exe"
  Push-Location $wa
  try{
   & $go test -c -o $testBin .
   $testExit=$LASTEXITCODE
   Need ($testExit-eq0-and(Test-Path -LiteralPath $testBin -PathType Leaf)) "$label actual native probe build"
  }finally{
   Pop-Location
   # Only the just-created exact QA test leaf; product was already built.
   Need ((Hash $qaCopy)-ceq$contract.render.qaSourceSHA256) 'QA fixture changed'
   Remove-Item -LiteralPath $qaCopy
  }
  $probeBins[$label]=$testBin;$th=Hash $testBin
  Save @{label=$label;testBuildExit=$testExit;sourceSHA256=(Hash $probeSource);productSHA256=$hashes[$label];ordinaryBuildReceiptSHA256=$builds[$label];testExeSHA256=$th;testExeBytes=(Get-Item -LiteralPath $testBin).Length} (Join-Path $render "probe-build-$label.json")
  $path=Join-Path $render "pixels-$label.log"
  & $testBin '-test.run=^TestOwnedNativePaintEverySprite$' '-test.v' 2>&1 | Tee-Object -FilePath $path
  $px=$LASTEXITCODE
  Save @{label=$label;exit=$px;testExeSHA256=$th;logSHA256=(Hash $path)} (Join-Path $render "pixels-$label.json")
  Need ($px-eq0) "$label actual exhaustive GDI pixel oracle"
 }
 $index=0
 foreach($label in $contract.render.sequence){
  Need ($label-in@('A','B')) 'render sequence label'
  $testBin=$probeBins[$label];$path=Join-Path $render ("run-{0}-{1}.log" -f $index,$label)
  $th=Hash $testBin;$t=[Diagnostics.Stopwatch]::StartNew()
  & $testBin '-test.run=^TestOwnedNativePaintCounters$' '-test.v' 2>&1 | Tee-Object -FilePath $path
  $re=$LASTEXITCODE;$t.Stop()
  Save @{index=$index;label=$label;exit=$re;testExeSHA256=$th;logSHA256=(Hash $path);actualWallMS=$t.Elapsed.TotalMilliseconds} (Join-Path $render ("run-{0}-{1}.json" -f $index,$label))
  Need ($re-eq0) "$label actual native render/counter case $index"
  $index++
 }
 Need ($index-eq6) 'closed render A/A AB BA roster'
 $renderResult=Join-Path $render 'qualification.json'
 & $py.Source -B (Join-Path $QA 'render_review.py') $render $expected $renderResult
 Need ($LASTEXITCODE-eq0-and(Test-Path -LiteralPath $renderResult -PathType Leaf)) 'Actual render reducer'
 $renderProof=Get-Content -LiteralPath $renderResult -Raw | ConvertFrom-Json
 Need ($renderProof.status-ceq'ACTUAL_CONTROLLED_NATIVE_RENDER_AND_PIXEL_COMPLETE'-and$renderProof.wholeApplicationPerformanceApproval-eq$false-and$renderProof.productionApproval-eq$false) 'Controlled proof scope'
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
 Save @{status=$qual.status;measurementExit=$measurementExit;qualificationSHA256=(Hash $qualification);actualNativeRuns=$qual.actualNativeRuns;controlledRenderQualificationSHA256=(Hash $renderResult);functionalEvidenceComplete=$true;productionApproval=$false;performanceApproval=$qual.performanceApproval} (Join-Path $ev 'terminal.json')
 # The historical strict 20% whole-app gate is preserved and reported. A
 # complete HOLD is not a failed functional test or a production approval;
 # distinguish in the terminal instead of repeatedly rerunning valid noisy data.
 if(!$qual.performanceApproval){Write-Host 'Complete valid actual data: strict whole-app historical target HOLD; separate controlled native evidence saved.'}
}catch{
 if(!(Test-Path -LiteralPath (Join-Path $ev 'terminal.json'))){Save @{status='HOLD';stage=$stage;reason=$_.Exception.Message;productionApproval=$false;performanceApproval=$false} (Join-Path $ev 'terminal.json')}
 throw
}
