param(
  [Parameter(Mandatory=$true)][string]$Username,
  [Parameter(Mandatory=$true)][string]$Password
)
$ErrorActionPreference = 'Stop'
$usersFile = Join-Path (Get-Location).Path 'users.json'
if (-not (Test-Path $usersFile)) { '[]' | Set-Content -Path $usersFile -Encoding UTF8 }
$users = ConvertFrom-Json (Get-Content -Raw -Encoding UTF8 -Path $usersFile)
if ($users -eq $null) { $users = @() }
$rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
$saltBytes = New-Object byte[] 16
$rng.GetBytes($saltBytes)
$deriver = New-Object System.Security.Cryptography.Rfc2898DeriveBytes($Password,$saltBytes,100000,[System.Security.Cryptography.HashAlgorithmName]::SHA256)
$hashBytes = $deriver.GetBytes(32)
$salt = [Convert]::ToBase64String($saltBytes)
$hash = [Convert]::ToBase64String($hashBytes)
$existing = $users | Where-Object { $_.username -eq $Username } | Select-Object -First 1
if ($existing) {
  $existing.salt = $salt
  $existing.hash = $hash
} else {
  $users += [pscustomobject]@{ username = $Username; salt = $salt; hash = $hash }
}
Set-Content -Path $usersFile -Value ($users | ConvertTo-Json -Depth 5) -Encoding UTF8
Write-Host "User saved: $Username"