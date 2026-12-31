param([Parameter(Mandatory)][string]$Work,[Parameter(Mandatory)][string]$QA)
$ErrorActionPreference='Stop'
function Need([bool]$ok,[string]$why){if(!$ok){throw $why}}
function Hash([string]$p){(Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLowerInvariant()}
function Save($v,[string]$p){Need (!(Test-Path -LiteralPath $p)) 'Immutable receipt exists';$v|ConvertTo-Json -Depth 12|Set-Content -LiteralPath $p -Encoding UTF8}
Need ($env:GITHUB_ACTIONS-ceq'true'-and$env:RUNNER_OS-ceq'Windows'-and$env:RUNNER_ARCH-ceq'X64'-and$env:GITHUB_REPOSITORY-ceq'sundaysebasidian-byte/PixelDuet'-and$env:GITHUB_REF-ceq'refs/heads/qa/pixelduet-windows-012-ota-1231'-and$env:GITHUB_RUN_ATTEMPT-ceq'1') 'Exact hosted only'
$c=Get-Content -LiteralPath (Join-Path $QA 'binding.json') -Raw -Encoding UTF8|ConvertFrom-Json
$d=Join-Path $Work 'build-evidence';$tools=Join-Path $env:RUNNER_TEMP 'pixelduet-012-toolchain';Need (!(Test-Path $d)-and!(Test-Path $tools)) 'Fresh owned build outputs'
New-Item -ItemType Directory -Path $d,$tools|Out-Null
$py=Get-Command python.exe -CommandType Application -All -ErrorAction Stop|Where-Object {$_.Source-notmatch '[\\/]WindowsApps[\\/]'}|Select-Object -First 1;Need ($null-ne$py) 'Actual Python'
$zip=Join-Path $tools 'go1.27.5.windows-amd64.zip'
Invoke-WebRequest -Uri 'https://go.dev/dl/go1.27.5.windows-amd64.zip' -OutFile $zip -MaximumRedirection 3 -TimeoutSec 180
Need ((Hash $zip)-ceq$c.go.zipSHA256) 'Official stable Go archive'
Expand-Archive -LiteralPath $zip -DestinationPath $tools
$env:GOROOT=Join-Path $tools 'go';$go=Join-Path $env:GOROOT 'bin/go.exe'
Need ((Hash $go)-ceq$c.go.exeSHA256) 'Exact official Go executable'
Need ([string]::IsNullOrEmpty($env:GOFIPS140)-and[string]::IsNullOrEmpty($env:GODEBUG)-and[string]::IsNullOrEmpty($env:GOEXPERIMENT)) 'Unexpected runtime overrides'
$env:GOTOOLCHAIN='local';$env:GOENV='off';$env:GOWORK='off';$env:GOPROXY='off';$env:GOSUMDB='off';$env:CGO_ENABLED='0';$env:GOOS='windows';$env:GOARCH='amd64';$env:GOAMD64='v1';$env:PYTHONUTF8='1'
$env:GOPATH=Join-Path $tools 'gopath';$env:GOCACHE=Join-Path $tools 'gocache';$env:GOMODCACHE=Join-Path $tools 'gomodcache'
$v=(& $go version).Trim();Need ($LASTEXITCODE-eq0-and$v-ceq'go version go1.27.5 windows/amd64') 'Exact Go version'
Save @{goVersion=$v;archiveSHA256=(Hash $zip);goExeSHA256=(Hash $go);sourceReceiptSHA256=(Hash (Join-Path $Work 'input-receipt.json'))} (Join-Path $d 'toolchain.json')
$oldLocal=$env:LOCALAPPDATA;$local=Join-Path $Work 'build-profile';New-Item -ItemType Directory -Path $local|Out-Null;$env:LOCALAPPDATA=$local
$wa=Join-Path $Work 'product/Windows';Push-Location $wa
try{
 & $py.Source -B -X utf8 tools/export.py;Need ($LASTEXITCODE-eq0) 'Actual generated art'
 $atlas=Hash (Join-Path $wa 'art/atlas.bin');$cat=Hash (Join-Path $wa 'art/catalog.json');$icon=Hash (Join-Path $wa 'art_windows_amd64.syso')
 Need ($atlas-ceq$c.art.'atlas.bin'-and$cat-ceq$c.art.'catalog.json'-and$icon-ceq$c.art.'art_windows_amd64.syso') 'Exact source artwork'
 Copy-Item -LiteralPath (Join-Path $wa 'art/atlas.bin'),(Join-Path $wa 'art/catalog.json') -Destination $Work
 $ordinary=Join-Path $d 'ordinary.jsonl';& $go test -json -count=1 ./... 2>&1|Tee-Object -FilePath $ordinary
 $ordinaryExit=$LASTEXITCODE;Need ($ordinaryExit-eq0) 'Complete ordinary native tests'
 $prod=Join-Path $Work 'candidate.exe';& $go build -buildvcs=false -trimpath -ldflags '-H windowsgui -s -w' -o $prod .
 $prodExit=$LASTEXITCODE;Need ($prodExit-eq0-and(Hash $prod)-ceq$c.candidateSHA256-and(Get-Item $prod).Length-eq$c.candidateBytes) 'Exact independently rebuilt signed product'
 $fixture=Join-Path $wa 'semantic_native_windows_test.go';Need (!(Test-Path $fixture)) 'No source overwrite';Copy-Item -LiteralPath (Join-Path $QA 'semantic_native_windows_test.go') -Destination $fixture
 Need ((Hash $fixture)-ceq(Hash (Join-Path $QA 'semantic_native_windows_test.go'))) 'Exact semantic fixture'
 $native=Join-Path $Work 'semantic.test.exe';& $go test -c -o $native .
 $compile=$LASTEXITCODE;Need ($compile-eq0) 'Actual semantic fixture compile'
 $env:PIXELDUET_QUIET_PROOF='B';$env:PIXELDUET_QUIET_EVIDENCE=Join-Path $d 'semantic-native.json'
 $log=Join-Path $d 'semantic-native.log';& $native '-test.run=^TestReducedBeatNativeProof$' '-test.count=1' '-test.timeout=90s' '-test.v' 2>&1|Tee-Object -FilePath $log
 $exit=$LASTEXITCODE;Save @{ordinaryExit=$ordinaryExit;ordinaryLogSHA256=(Hash $ordinary);productBuildExit=$prodExit;productSHA256=(Hash $prod);productBytes=(Get-Item $prod).Length;nativeCompileExit=$compile;nativeSHA256=(Hash $native);nativeBytes=(Get-Item $native).Length;nativeExit=$exit;nativeRawSHA256=$(if(Test-Path $env:PIXELDUET_QUIET_EVIDENCE){Hash $env:PIXELDUET_QUIET_EVIDENCE}else{$null});nativeLogSHA256=(Hash $log);atlasSHA256=$atlas;catalogSHA256=$cat;iconSHA256=$icon} (Join-Path $d 'build-and-semantic.json')
 Need ($exit-eq0-and(Test-Path $env:PIXELDUET_QUIET_EVIDENCE)) 'Actual reduced/normal/dispatch native fixture'
}finally{Pop-Location;$env:LOCALAPPDATA=$oldLocal;Remove-Item Env:PIXELDUET_QUIET_PROOF -ErrorAction SilentlyContinue;Remove-Item Env:PIXELDUET_QUIET_EVIDENCE -ErrorAction SilentlyContinue}
