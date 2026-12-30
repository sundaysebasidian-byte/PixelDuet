param([Parameter(Mandatory)][string]$QA)
$ErrorActionPreference='Stop'
if($env:RUNNER_OS -ne 'Windows' -or $env:RUNNER_ARCH -ne 'X64' -or $env:GITHUB_REF -cne 'refs/heads/qa/pixelduet-go-rc1-build-proof-1229' -or $env:GITHUB_ACTIONS -cne 'true' -or $env:GITHUB_RUN_ATTEMPT -cne '1'){throw 'Wrong standard hosted QA only'}
$QA=(Resolve-Path -LiteralPath $QA).Path
$ev=Join-Path $env:RUNNER_TEMP 'pixelduet-rc1-build-proof'
if(Test-Path -LiteralPath $ev){throw 'Fresh proof root required'}
New-Item -ItemType Directory -Path $ev|Out-Null
$py=Get-Command python.exe -CommandType Application -All -ErrorAction Stop|Where-Object {$_.Source -notmatch '[\\/]WindowsApps[\\/]'}|Select-Object -First 1
if(!$py){throw 'Actual Python missing'}
$pyVersion=(& $py.Source -c 'import sys; assert sys.version_info >= (3,10); print(sys.version.split()[0])').Trim()
if($LASTEXITCODE -ne 0 -or !$pyVersion){throw 'Actual Python identity failed'}
$checker=Join-Path $PSScriptRoot 'compare.py'
function Check([string]$Mode){& $py.Source -B $checker $Mode $QA $ev;if($LASTEXITCODE -ne 0){throw "Build proof checker failed: $Mode"}}
function Need([bool]$V,[string]$Why){if(!$V){throw $Why}}
function Hash([string]$Path){return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()}
function Save($Value,[string]$Path){Need (!(Test-Path -LiteralPath $Path)) 'Output already exists';$Value|ConvertTo-Json -Depth 12|Set-Content -Encoding utf8 -LiteralPath $Path}
$stage='preflight'
try{
 Check 'preflight'
 foreach($label in @('stable','preview')){
  $p=Join-Path $ev ($label+'-source')
  & git -C $QA worktree add --detach $p 09f3a1718101869be042feee76583b16e842b733
  Need ($LASTEXITCODE -eq 0) 'Exact product worktree creation failed'
 }
 Check 'worktrees'
 foreach($spec in @(
  @{Label='stable';Version='go1.27.5';ZipSHA256='d32fac0b088b92c35df5c230fd5e8a71f3b68c5196c5c53dd349cbcb989e1847';ExeSHA256='cd2b16395b939317e74e2237612ebd7a95cca6d423427f71905fb26341cdb109'},
  @{Label='preview';Version='go1.28rc1';ZipSHA256='61a1e4799954a7cebdfb27f688eff6b9aca04c166e2918ccfb07376ecd30f8e0';ExeSHA256=$null}
 )){
  $label=$spec.Label;$stage="$label-official-download";$td=Join-Path $ev $label;New-Item -ItemType Directory -Path $td|Out-Null
  $zip=Join-Path $td ($spec.Version+'.windows-amd64.zip')
  $uri='https://go.dev/dl/'+$spec.Version+'.windows-amd64.zip'
  Invoke-WebRequest -Uri $uri -OutFile $zip -MaximumRedirection 3 -TimeoutSec 180
  Need ((Hash $zip) -ceq $spec.ZipSHA256) 'Official exact archive SHA mismatch'
  $zipBytes=(Get-Item -LiteralPath $zip).Length
  Save @{URL=$uri;Bytes=$zipBytes;SHA256=(Hash $zip);Source='https://go.dev/dl/'} (Join-Path $td 'official-download.json')
  # Archive is official exact SHA pinned, extract only to new disposable runner path.
  $stage="$label-expand";$tool=Join-Path $td 'toolchain';Expand-Archive -LiteralPath $zip -DestinationPath $tool
  $env:GOROOT=Join-Path $tool 'go';$go=Join-Path $env:GOROOT 'bin/go.exe';Need (Test-Path -LiteralPath $go -PathType Leaf) 'Official pinned executable missing'
  if($spec.ExeSHA256){Need ((Hash $go) -ceq $spec.ExeSHA256) 'Historical stable Go binary mismatch'}
  # No external toolchain or module selection, no user config or FIPS/entropy override.
  Need ([string]::IsNullOrEmpty($env:GOFIPS140) -and [string]::IsNullOrEmpty($env:GODEBUG) -and [string]::IsNullOrEmpty($env:GOEXPERIMENT)) 'Unexpected crypto/runtime/compiler override'
  $env:GOTOOLCHAIN='local';$env:GOENV='off';$env:GOWORK='off';$env:GOPROXY='off';$env:GOSUMDB='off';$env:CGO_ENABLED='0';$env:GOOS='windows';$env:GOARCH='amd64';$env:GOAMD64='v1';$env:GOFLAGS='-v';$env:PYTHONUTF8='1'
  $env:GOPATH=Join-Path $td 'gopath';$env:GOCACHE=Join-Path $td 'gocache';$env:GOMODCACHE=Join-Path $td 'gomodcache'
  $actual=(& $go version).Trim();Need ($LASTEXITCODE -eq 0 -and $actual -ceq ('go version '+$spec.Version+' windows/amd64')) 'Wrong exact selected toolchain; no fallback'
  $keys=@('GOTOOLCHAIN','CGO_ENABLED','GOOS','GOARCH','GOAMD64','GOWORK','GOPROXY','GOSUMDB','GOVERSION','GOROOT','GOCACHE','GOMODCACHE','GOPATH','GOENV','GOFLAGS','GOFIPS140','GOEXPERIMENT')
  $ge=(& $go env -json @keys|Out-String|ConvertFrom-Json);Need ($LASTEXITCODE -eq 0) 'Actual Go env unavailable'
  Need ($ge.GOFIPS140 -ceq 'off' -and $ge.GOEXPERIMENT -ceq '' -and $ge.GOTOOLCHAIN -ceq 'local' -and $ge.GOVERSION -ceq $spec.Version) 'Unexpected toolchain defaults'
  Save @{Label=$label;Version=$actual;GoExeSHA256=(Hash $go);OfficialZipSHA256=$spec.ZipSHA256;Python=$pyVersion;GoEnv=$ge} (Join-Path $td 'toolchain.json')
  $stage="$label-build-existing-tests";$root=Join-Path $ev ($label+'-source');$dist=Join-Path $td 'dist';$log=Join-Path $td 'build-console.log'
  # Unmodified shipping build.ps1 generates art, runs all concrete old tests and builds package.
  # Existing test-owned synthetic helper children are allowed; no GUI candidate or installer launched.
  & (Join-Path $root 'Windows/build.ps1') -Destination $dist -Python $py.Source -Go $go *>&1|Tee-Object -FilePath $log
  $stage="$label-verify";Check $label
 }
 $stage='static-compare';Check 'compare'
 Save @{Status='STATIC_ONLY_COMPLETE';PerformanceApproval=$false;ProductionApproval=$false;Scope='Exact same source, stock stable and official RC1; no UI or install'} (Join-Path $ev 'terminal.json')
}catch{
 Save @{Status='STATIC_ONLY_HOLD';Stage=$stage;Message=$_.Exception.Message;PerformanceApproval=$false;ProductionApproval=$false} (Join-Path $ev 'terminal.json')
 throw
}
