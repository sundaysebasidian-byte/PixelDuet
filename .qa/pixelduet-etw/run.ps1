param([Parameter(Mandatory)][string]$QA,[Parameter(Mandatory)][string]$Prior)
$ErrorActionPreference='Stop'
$ev=Join-Path $env:RUNNER_TEMP 'pixelduet-etw-evidence'
$traceRoot=Join-Path $env:RUNNER_TEMP 'pixelduet-etw-private-traces'
if((Test-Path $ev)-or(Test-Path $traceRoot)){throw 'Fresh task-owned roots required'}
New-Item -ItemType Directory -Path $ev,$traceRoot|Out-Null
function Need([bool]$v,[string]$e){if(!$v){throw $e}}
function Hash($p){(Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLowerInvariant()}
function Save($r,$p){Need (!(Test-Path -LiteralPath $p)) 'Immutable evidence path';$r|ConvertTo-Json -Depth 20|Set-Content -LiteralPath $p -Encoding utf8}
$stage='preflight'
try{
 Need ($env:GITHUB_ACTIONS-ceq'true'-and$env:GITHUB_REPOSITORY-ceq'sundaysebasidian-byte/PixelDuet'-and$env:RUNNER_OS-ceq'Windows'-and$env:RUNNER_ARCH-ceq'X64'-and$env:GITHUB_RUN_ATTEMPT-ceq'1'-and$env:GITHUB_REF-ceq'refs/heads/qa/pixelduet-etw-occupancy-1231') 'Exact free hosted calibration only'
 $spec=Get-Content -LiteralPath (Join-Path $QA 'contract.json') -Raw -Encoding UTF8|ConvertFrom-Json
 Get-ChildItem -LiteralPath $QA -File|Copy-Item -Destination $ev
 $Xperf=Join-Path ${env:ProgramFiles(x86)} 'Windows Kits/10/Windows Performance Toolkit/xperf.exe'
 Need (Test-Path -LiteralPath $Xperf -PathType Leaf) 'INBOX_XPERF_UNAVAILABLE: no platform tool download/installation; no native process launched'
 $sig=Get-AuthenticodeSignature -LiteralPath $Xperf
 Need ($sig.Status-eq'Valid'-and$sig.SignerCertificate.Subject-match'Microsoft Corporation') 'INBOX_XPERF_SIGNATURE_UNAVAILABLE: no native process launched'
 $loggers=& "$env:SystemRoot/System32/logman.exe" query -ets 2>&1
 Need ($LASTEXITCODE-eq0-and!(($loggers|Out-String)-match'(?im)^\s*NT Kernel Logger\s')) 'Existing/unverifiable kernel logger; no changes or native launch'
 Save @{schema='pixelduet-etw-preflight-v1';signedMicrosoft=$true;xperfSHA256=(Hash $Xperf);xperfVersion=(Get-Item $Xperf).VersionInfo.FileVersion;existingKernelLogger=$false;noInstall=$true;noProcessStarted=$true} (Join-Path $ev 'preflight.json')
 $stage='prior-actual-artifact-replay'
 Need ((Hash (Join-Path $Prior 'terminal.json'))-ceq$spec.priorTerminalSHA256-and(Hash (Join-Path $Prior 'native/qualification.json'))-ceq$spec.priorQualificationSHA256-and(Hash (Join-Path $Prior 'input-binding.json'))-ceq$spec.priorInputBindingSHA256) 'Exact prior actual valid HOLD'
 foreach($n in 'review.py','oracle.py','contract.json'){
  $old=Join-Path (Join-Path $QA 'prior') $n
  Need ((Hash (Join-Path $Prior $n))-ceq(Hash $old)) "Exact prior frozen raw code $n"
 }
 $py=Get-Command python.exe -CommandType Application -All -ErrorAction Stop | Where-Object {$_.Source -notmatch '[\/]WindowsApps[\/]'}|Select-Object -First 1
 Need ($null-ne$py) 'Python missing'
 & $py.Source -B (Join-Path $QA 'prior/review.py') --root (Join-Path $Prior 'native') --binding (Join-Path $Prior 'input-binding.json') --contract (Join-Path $QA 'prior/contract.json') --mode matrix --read-only | Set-Content -LiteralPath (Join-Path $ev 'prior-replay.json') -Encoding utf8
 Need ($LASTEXITCODE-eq3) 'Prior complete actual original HOLD strict replay exit3 required'
 $pr=Get-Content -LiteralPath (Join-Path $ev 'prior-replay.json') -Raw|ConvertFrom-Json
 Need ($pr.status-ceq'ACTUAL_COMPLETE_PERFORMANCE_GATE_HOLD'-and$pr.actualNativeRuns-eq8-and$pr.holds.Count-eq7) 'Prior complete exact evidence not admitted'
 $A=Join-Path $Prior 'A/PixelDuet.exe';$B=Join-Path $Prior 'B/PixelDuet.exe'
 Need ((Hash $A)-ceq$spec.inputs.baselineSHA256-and(Hash $B)-ceq$spec.inputs.candidateSHA256-and(Get-Item $A).Length-eq$spec.inputs.baselineBytes-and(Get-Item $B).Length-eq$spec.inputs.candidateBytes) 'Same exact compiled stable EXEs'
 Copy-Item -LiteralPath (Join-Path $Prior 'atlas.bin'),(Join-Path $Prior 'catalog.json') -Destination $ev
 $binding=Join-Path $ev 'input-binding.json'
 Save @{schema='pixelduet-etw-reused-input-v1';checkout=$env:GITHUB_SHA;priorRun=$spec.priorRun;priorArtifact=$spec.priorArtifact;priorQualificationSHA256=$spec.priorQualificationSHA256;baseline=(Resolve-Path $A).Path;candidate=(Resolve-Path $B).Path;baselineSHA256=$spec.inputs.baselineSHA256;candidateSHA256=$spec.inputs.candidateSHA256;baselineBytes=$spec.inputs.baselineBytes;candidateBytes=$spec.inputs.candidateBytes;materialRoot=(Resolve-Path $Prior).Path;noRebuild=$true;productionApproval=$false} $binding
 $stage='actual-etw-calibration'
 $legacy=Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell/v1.0/powershell.exe'
 $native=Join-Path $ev 'native'
 & $legacy -NoProfile -NonInteractive -File (Join-Path $QA 'measure.ps1') -Baseline $A -BaselineSHA256 $spec.inputs.baselineSHA256 -Candidate $B -Evidence $native -Binding $binding -Python $py.Source -AuthorizedContractSHA256 (Hash (Join-Path $QA 'contract.json')) -Xperf $Xperf -TraceRoot $traceRoot
 $exit=$LASTEXITCODE
 $qual=Join-Path $native 'calibration-qualification.json'
 Need (Test-Path -LiteralPath $qual -PathType Leaf) 'Actual calibration raw incomplete, preserve first error'
 $q=Get-Content -LiteralPath $qual -Raw|ConvertFrom-Json
 Need ($q.actualOwnedNativeRuns-eq6-and$q.originalIntegratedPerformanceHoldUnchanged-eq$true-and$q.productionApproval-eq$false) 'Actual calibration complete owned roster'
 Save @{status=$q.status;nativeExit=$exit;qualificationSHA256=(Hash $qual);originalPerformanceHoldUnchanged=$true;productionApproval=$false} (Join-Path $ev 'terminal.json')
 if($q.status-ceq'ACTUAL_CALIBRATION_INCONCLUSIVE'){throw 'Valid distinct scheduled-time calibration inconclusive; no repeat'}
 Need ($exit-eq0) 'Actual native calibration exit differs'
}catch{
 if(!(Test-Path -LiteralPath (Join-Path $ev 'terminal.json'))){Save @{status='HOLD';stage=$stage;reason=$_.Exception.Message;productionApproval=$false} (Join-Path $ev 'terminal.json')}
 throw
}
