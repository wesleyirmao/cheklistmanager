$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Net
Add-Type -AssemblyName System.IO
$listener = New-Object System.Net.HttpListener
$listener.Prefixes.Add('http://localhost:8080/')
$listener.Start()
$basePath = (Get-Location).Path
$dataFile = Join-Path $basePath 'data.json'
if (-not (Test-Path $dataFile)) { '{"brands":[],"stores":[],"checklists":{}}' | Set-Content -Path $dataFile -Encoding UTF8 }
$usersFile = Join-Path $basePath 'users.json'
if (-not (Test-Path $usersFile)) { '[]' | Set-Content -Path $usersFile -Encoding UTF8 }
$sessions = @{}
function Write-Response($context, $statusCode, $contentType, $body) {
  $res = $context.Response
  $res.StatusCode = $statusCode
  $origin = $context.Request.Headers['Origin']
  if ($origin) {
    $res.Headers.Add('Access-Control-Allow-Origin',$origin)
    $res.Headers.Add('Vary','Origin')
    $res.Headers.Add('Access-Control-Allow-Credentials','true')
  } else {
    $res.Headers.Add('Access-Control-Allow-Origin','*')
  }
  $res.Headers.Add('Access-Control-Allow-Methods','GET, POST, OPTIONS')
  $res.Headers.Add('Access-Control-Allow-Headers','Content-Type')
  $res.ContentType = $contentType
  $bytes = [System.Text.Encoding]::UTF8.GetBytes($body)
  $res.ContentLength64 = $bytes.Length
  $res.OutputStream.Write($bytes, 0, $bytes.Length)
  $res.OutputStream.Close()
}
function Get-Users {
  if (-not (Test-Path $usersFile)) { return @() }
  $txt = Get-Content -Path $usersFile -Raw -Encoding UTF8
  if ([string]::IsNullOrWhiteSpace($txt)) { return @() }
  return (ConvertFrom-Json -InputObject $txt)
}
function Save-Users($users) {
  $json = ($users | ConvertTo-Json -Depth 5)
  Set-Content -Path $usersFile -Value $json -Encoding UTF8
}
if ((Get-Users).Count -eq 0) {
  $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
  $saltBytes = New-Object byte[] 16
  $rng.GetBytes($saltBytes)
  $deriver = New-Object System.Security.Cryptography.Rfc2898DeriveBytes('Admin@123',$saltBytes,100000,[System.Security.Cryptography.HashAlgorithmName]::SHA256)
  $hashBytes = $deriver.GetBytes(32)
  $salt = [Convert]::ToBase64String($saltBytes)
  $hash = [Convert]::ToBase64String($hashBytes)
  $default = @(@{ username = 'admin'; salt = $salt; hash = $hash })
  Save-Users $default
}
function Verify-Password($user,$password) {
  try {
    $salt = [Convert]::FromBase64String($user.salt)
    $deriver = New-Object System.Security.Cryptography.Rfc2898DeriveBytes($password,$salt,100000,[System.Security.Cryptography.HashAlgorithmName]::SHA256)
    $hash = [Convert]::ToBase64String($deriver.GetBytes(32))
    return ($hash -eq $user.hash)
  } catch { return $false }
}
function New-Session($username) {
  $id = [Guid]::NewGuid().ToString('n')
  $sessions[$id] = @{ username = $username; expires = [DateTime]::UtcNow.AddDays(7) }
  return $id
}
function Get-Session($context) {
  $req = $context.Request
  $cookieHeader = $req.Headers['Cookie']
  if (-not $cookieHeader) { return $null }
  $parts = $cookieHeader.Split(';')
  foreach ($p in $parts) {
    $kv = $p.Trim().Split('=')
    if ($kv.Length -ge 2 -and $kv[0] -eq 'checklist_session') {
      $sid = $kv[1]
      if ($sessions.ContainsKey($sid)) {
        $s = $sessions[$sid]
        if ($s.expires -gt [DateTime]::UtcNow) { return $s }
      }
    }
  }
  return $null
}
function Set-Session-Cookie($context,$sid) {
  $secureAttr = ''
  if ($context.Request.IsSecureConnection) { $secureAttr = '; Secure' }
  $exp = $sessions[$sid].expires
  $expStr = $exp.ToUniversalTime().ToString('R')
  $maxAge = 60*60*24*7
  $cookie = "checklist_session=$sid; Path=/; HttpOnly; SameSite=Lax$secureAttr; Expires=$expStr; Max-Age=$maxAge"
  $context.Response.Headers.Add('Set-Cookie', $cookie)
}
function Clear-Session-Cookie($context) {
  $context.Response.Headers.Add('Set-Cookie', 'checklist_session=deleted; Path=/; Max-Age=0; HttpOnly; SameSite=Lax')
}
function Serve-Static($context) {
  $req = $context.Request
  $path = $req.Url.AbsolutePath
  if ($path -eq '/') { $path = '/index.html' }
  $filePath = Join-Path $basePath ($path.TrimStart('/'))
  if (Test-Path $filePath) {
    $ext = [System.IO.Path]::GetExtension($filePath).ToLower()
    $contentType = switch ($ext) {
      '.html' { 'text/html' }
      '.css'  { 'text/css' }
      '.js'   { 'text/javascript' }
      '.json' { 'application/json' }
      '.png'  { 'image/png' }
      '.jpg'  { 'image/jpeg' }
      '.jpeg' { 'image/jpeg' }
      '.svg'  { 'image/svg+xml' }
      default { 'application/octet-stream' }
    }
    $bytes = [System.IO.File]::ReadAllBytes($filePath)
    $res = $context.Response
    $res.StatusCode = 200
    $origin = $context.Request.Headers['Origin']
    if ($origin) {
      $res.Headers.Add('Access-Control-Allow-Origin',$origin)
      $res.Headers.Add('Vary','Origin')
      $res.Headers.Add('Access-Control-Allow-Credentials','true')
    } else {
      $res.Headers.Add('Access-Control-Allow-Origin','*')
    }
    $res.ContentType = $contentType
    $res.ContentLength64 = $bytes.Length
    $res.OutputStream.Write($bytes,0,$bytes.Length)
    $res.OutputStream.Close()
  } else {
    Write-Response $context 404 'text/plain' 'Not Found'
  }
}
while ($true) {
  $context = $listener.GetContext()
  $req = $context.Request
  try {
    if ($req.HttpMethod -eq 'OPTIONS') { Write-Response $context 204 'text/plain' '' ; continue }
    if ($req.Url.AbsolutePath -eq '/health') { Write-Response $context 200 'text/plain' 'ok' ; continue }
    if ($req.Url.AbsolutePath -eq '/data') {
      if ($req.HttpMethod -eq 'GET') {
        $json = Get-Content -Path $dataFile -Raw -Encoding UTF8
        Write-Response $context 200 'application/json' $json
        continue
      }
      if ($req.HttpMethod -eq 'POST') {
        $reader = New-Object System.IO.StreamReader($req.InputStream)
        $body = $reader.ReadToEnd()
        $reader.Close()
        $tmp = Join-Path $basePath 'data.tmp.json'
        [System.IO.File]::WriteAllText($tmp, $body, [System.Text.Encoding]::UTF8)
        if (Test-Path $dataFile) { Remove-Item -Path $dataFile -Force }
        Move-Item -Path $tmp -Destination $dataFile -Force
        Write-Response $context 200 'application/json' '{"status":"ok"}'
        continue
      }
      Write-Response $context 405 'text/plain' 'Method Not Allowed'
      continue
    }
    Serve-Static $context
  } catch {
    Write-Response $context 500 'text/plain' 'Server Error'
  }
}