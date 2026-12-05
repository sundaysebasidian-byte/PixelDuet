param([string]$Destination=(Join-Path $PSScriptRoot 'dist'))
$ErrorActionPreference='Stop'
Push-Location $PSScriptRoot
try {
  New-Item -ItemType Directory -Path $Destination -Force | Out-Null
  $env:CGO_ENABLED='0'; $env:GOARCH='amd64'; $env:GOOS='windows'
  if(Get-Command py -ErrorAction SilentlyContinue){ py -3 tools/export.py } else { python tools/export.py }
  if($LASTEXITCODE){throw 'Art generation failed'}
  go test -count=1 ./...
  if ($LASTEXITCODE) {throw 'Tests failed'}
  go build -buildvcs=false -trimpath -ldflags '-H windowsgui -s -w' -o "$Destination/PixelDuet.exe" .
  if ($LASTEXITCODE) {throw 'Build failed'}
  Copy-Item -LiteralPath ./install.cmd,../LICENSE,./README.md -Destination $Destination
  Compress-Archive -Path "$Destination/PixelDuet.exe","$Destination/install.cmd","$Destination/LICENSE","$Destination/README.md" -DestinationPath "$Destination/Pixel-Duet-Windows-x64.zip" -Force
} finally {Pop-Location}
