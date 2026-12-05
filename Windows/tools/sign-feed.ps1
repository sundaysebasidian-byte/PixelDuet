# Release operator: sign a Windows feed envelope with the non-exportable CurrentUser key.
param([Parameter(Mandatory)][string]$Exe,[Parameter(Mandatory)][string]$Version,[Parameter(Mandatory)][int]$Build,[Parameter(Mandatory)][string]$Output)
$ErrorActionPreference='Stop'
if($Version -notmatch '^\d+\.\d+\.\d+$' -or $Build -lt 1){throw 'Invalid release version/build'}
$c=Get-Item 'Cert:\CurrentUser\My\35CD49ECBD400C3AE0ADCF5891B2D812B27C7E6B'
$r=[System.Security.Cryptography.X509Certificates.RSACertificateExtensions]::GetRSAPrivateKey($c)
try{
 $m=[ordered]@{Schema=1;Build=$Build;Version=$Version;Platform='windows-amd64';SHA256=(Get-FileHash -LiteralPath $Exe -Algorithm SHA256).Hash.ToLowerInvariant();Size=(Get-Item -LiteralPath $Exe).Length}
 $b=[System.Text.Encoding]::UTF8.GetBytes(($m|ConvertTo-Json -Compress))
 $sig=$r.SignData($b,[System.Security.Cryptography.HashAlgorithmName]::SHA256,[System.Security.Cryptography.RSASignaturePadding]::Pkcs1)
 $j=[ordered]@{Payload=[Convert]::ToBase64String($b);Signature=[Convert]::ToBase64String($sig)}|ConvertTo-Json -Compress
 [System.IO.File]::WriteAllText($Output,$j,(New-Object System.Text.UTF8Encoding($false)))
}finally{if($r){$r.Dispose()}}
