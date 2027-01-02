param([string]$Destination=(Join-Path $PSScriptRoot 'dist'),[string]$Python,[string]$Go='go',[string]$TestEvidenceDir)
$ErrorActionPreference='Stop'
Push-Location $PSScriptRoot
try {
  New-Item -ItemType Directory -Path $Destination -Force | Out-Null
  $env:CGO_ENABLED='0'; $env:GOARCH='amd64'; $env:GOOS='windows'
  $env:PYTHONUTF8='1'
  $pre=@()
  if (-not $Python) {
    foreach ($name in @('python.exe','python3.exe','py.exe')) {
      $cmd=Get-Command $name -CommandType Application -All -ErrorAction SilentlyContinue | Where-Object {$_.Source -notmatch '[\\/]WindowsApps[\\/]'} | Select-Object -First 1
      if ($cmd) { $Python=$cmd.Source; if($name -eq 'py.exe'){$pre=@('-3')}; break }
    }
  } elseif ([IO.Path]::GetFileName($Python) -eq 'py.exe') { $pre=@('-3') }
  if (-not $Python) {throw 'Python 3.10+ not found (Windows Store aliases are not interpreters). Pass -Python C:\path\to\python.exe.'}
  & $Python @pre -X utf8 tools/export.py
  if($LASTEXITCODE){throw 'Art generation failed'}
  if ($TestEvidenceDir) {
    if (Test-Path -LiteralPath $TestEvidenceDir) {throw 'Unexpected previous native test evidence'}
    New-Item -ItemType Directory -Path $TestEvidenceDir | Out-Null
    & $Go test -list '^Test' . 2>&1 | Tee-Object -FilePath (Join-Path $TestEvidenceDir 'list.txt')
    if ($LASTEXITCODE) {throw 'Native test discovery failed'}
    & $Go test -json -count=1 ./... 2>&1 | Tee-Object -FilePath (Join-Path $TestEvidenceDir 'native.jsonl')
    if ($LASTEXITCODE) {throw 'Tests failed'}
  } else {
    & $Go test -count=1 ./...
    if ($LASTEXITCODE) {throw 'Tests failed'}
  }
  & $Go build -buildvcs=false -trimpath -ldflags '-H windowsgui -s -w' -o "$Destination/PixelDuet.exe" .
  if ($LASTEXITCODE) {throw 'Build failed'}
  Copy-Item -LiteralPath ./install.cmd,./recover.cmd,../LICENSE,./README.md -Destination $Destination
  Compress-Archive -Path "$Destination/PixelDuet.exe","$Destination/install.cmd","$Destination/recover.cmd","$Destination/LICENSE","$Destination/README.md" -DestinationPath "$Destination/Pixel-Duet-Windows-x64.zip" -Force
} finally {Pop-Location}
