# Plan row L-8: the CRL server on the delivery host (UTAT022).
#
# Modes (one at a time):
#   -CheckOnly    Read-only. Checks the six CRL/certificate pairs in the ceremony staging folder and shows,
#                 with Register-PkiCrlServer -WhatIf, every item the live run would create. Writes evidence only.
#   -Rehearsal    Publishes the six pairs into a throwaway folder, serves it with Start-PkiCrlServer on
#                 localhost and a free port in 50020-50099, and checks every response. Nothing live changes.
#   (none)        LIVE. Register-PkiCrlServer (event source, publication folder + read ACL, urlacl, firewall rule,
#                 startup task as SvcPkiCrlServer), publishes the six pairs into Pki.CrlPublishPath, starts the
#                 task and checks every file over http://localhost/pki/. Needs Bill's go.
#   -AfterReboot  Read-only. After Bill reboots: the task started at boot before anyone logged on, and
#                 http://localhost/pki/ returns every file with the published bytes.
#
# Run from an elevated PowerShell 7 with the normal profile:
#   pwsh -NonInteractive -File <this file> [-CheckOnly | -Rehearsal | -AfterReboot]
# No secret value is printed. The run-as password is read by SecretName only inside Register-PkiCrlServer.
[CmdletBinding()]
param([switch] $CheckOnly, [switch] $Rehearsal, [switch] $AfterReboot)

$ErrorActionPreference = 'Stop'
if (@($CheckOnly, $Rehearsal, $AfterReboot | Where-Object { $_ }).Count -gt 1) { throw 'Use at most one of -CheckOnly, -Rehearsal, -AfterReboot.' }
$mode = if ($CheckOnly) { 'CheckOnly' } elseif ($Rehearsal) { 'Rehearsal' } elseif ($AfterReboot) { 'AfterReboot' } else { 'Live' }

$evidenceDir = 'D:\ATAPArtifacts\AgentWork\Sprint0017\UTAT022\PkiDesign-20261129\Evidence\L-8'
$null = New-Item -ItemType Directory -Path $evidenceDir -Force
$stamp = (Get-Date).ToUniversalTime().ToString('yyyyMMddTHHmmss')
$log = Join-Path $evidenceDir "L-8-$mode-$stamp.log"
$jsonPath = Join-Path $evidenceDir "L-8-$mode-$stamp.json"
function Write-L8 { param([string] $Text) $line = "[$((Get-Date).ToString('HH:mm:ss'))] $Text"; $line; Add-Content -LiteralPath $log -Value $line }

$principal = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'Run L-8 from an elevated PowerShell 7.' }
Import-Module ATAP.Utilities.Security.PKI.PowerShell -ErrorAction Stop -WarningAction SilentlyContinue
$module = Get-Module ATAP.Utilities.Security.PKI.PowerShell
if ($module.Version -lt [version]'0.1.7') { throw "PKI module $($module.Version) is older than 0.1.7." }
$openssl = (Get-Command openssl -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source

$stageRoot = 'C:\ProgramData\ATAP\PKI\Ceremony\public\pki'
$caRoot = 'C:\ProgramData\ATAP\PKI\CA'
$port = [int](& $module { Resolve-PkiSetting -Member 'CrlServerPort' })
$publishPath = [string](& $module { Resolve-PkiSetting -Member 'CrlPublishPath' })
if (-not $port -or [string]::IsNullOrWhiteSpace($publishPath)) { throw 'Pki.CrlServerPort or Pki.CrlPublishPath is not set.' }
# HTTP checks go to the delivery address (what 'atap-pki' maps to), not loopback: on hosts running Avast Web Shield,
# loopback requests that send 'Connection: close' get no reply (found 2026-12-02); real clients use the LAN address.
$serveHost = [string](& $module { Resolve-PkiSetting -Member 'CrlDeliveryAddress' })
if ([string]::IsNullOrWhiteSpace($serveHost)) { throw 'Pki.CrlDeliveryAddress is not set.' }
$tokens = @(& $module { Get-PkiOrganizationSetting } | ForEach-Object { $_.Token })

# Root and issuing CAs only (plan L-8). Device CA CRLs come from AceCommander (R-PKI-1); interception is L-6a.
$pairs = @(
  [ordered]@{ Org = 'consulting'; Stem = 'root-r2'; Kind = 'Root'; Root = 'root-r2' }
  [ordered]@{ Org = 'consulting'; Stem = 'issuing-r2-1'; Kind = 'Issuing'; Root = 'root-r2' }
  [ordered]@{ Org = 'foundation'; Stem = 'root-r2'; Kind = 'Root'; Root = 'root-r2' }
  [ordered]@{ Org = 'foundation'; Stem = 'issuing-r2-1'; Kind = 'Issuing'; Root = 'root-r2' }
  [ordered]@{ Org = 'hhertz'; Stem = 'root-r1'; Kind = 'Root'; Root = 'root-r1' }
  [ordered]@{ Org = 'hhertz'; Stem = 'issuing-r1-1'; Kind = 'Issuing'; Root = 'root-r1' }
)

$result = [ordered]@{ Mode = $mode; Host = $env:COMPUTERNAME; StartedUtc = (Get-Date).ToUniversalTime().ToString('o'); PkiModule = "$($module.Version)"; Port = $port; PublishPath = $publishPath; Pairs = @(); Register = @(); Http = @(); Negative = @(); Task = $null; Failures = @() }
function Add-L8Failure { param([string] $Text) $script:result.Failures += $Text; Write-L8 "FAIL: $Text" }

function Get-L8Http {
  # Raw HTTP/1.1 over a socket so nothing (proxy, URL cache) sits between the test and the server.
  param([string] $HostName, [int] $Port, [string] $Method, [string] $Path)
  $client = [System.Net.Sockets.TcpClient]::new()
  try {
    $client.Connect($HostName, $Port)
    $stream = $client.GetStream()
    $stream.ReadTimeout = 10000
    $request = [Text.Encoding]::ASCII.GetBytes("$Method $Path HTTP/1.1`r`nHost: $($HostName):$Port`r`nConnection: close`r`n$(if ($Method -eq 'POST') { "Content-Length: 0`r`n" })`r`n")
    $stream.Write($request, 0, $request.Length)
    $buffer = [System.IO.MemoryStream]::new()
    $stream.CopyTo($buffer)
    $all = $buffer.ToArray()
  } finally { $client.Dispose() }
  $split = -1
  for ($i = 0; $i -lt $all.Length - 3; $i++) { if ($all[$i] -eq 13 -and $all[$i + 1] -eq 10 -and $all[$i + 2] -eq 13 -and $all[$i + 3] -eq 10) { $split = $i; break } }
  $head = [Text.Encoding]::ASCII.GetString($all, 0, [Math]::Max($split, 0))
  $body = if ($split -ge 0) { [byte[]]($all[($split + 4)..($all.Length - 1)]) } else { [byte[]]@() }
  if ($split -ge 0 -and $split + 4 -ge $all.Length) { $body = [byte[]]@() }
  $lines = $head -split "`r`n"
  $status = [int](($lines[0] -split ' ')[1])
  $headers = @{}
  foreach ($l in $lines | Select-Object -Skip 1) { $k, $v = $l -split ':\s*', 2; if ($k) { $headers[$k.ToLowerInvariant()] = $v } }
  # HttpListener sends replies without a declared length (HEAD, 404, 405) chunked; decode the body.
  if ($headers['transfer-encoding'] -eq 'chunked') {
    $out = [System.IO.MemoryStream]::new()
    $pos = 0
    while ($pos -lt $body.Length) {
      $eol = $pos; while ($eol -lt $body.Length - 1 -and -not ($body[$eol] -eq 13 -and $body[$eol + 1] -eq 10)) { $eol++ }
      $size = [Convert]::ToInt32((([Text.Encoding]::ASCII.GetString($body, $pos, $eol - $pos)) -split ';')[0].Trim(), 16)
      if ($size -eq 0) { break }
      $out.Write($body, $eol + 2, $size)
      $pos = $eol + 2 + $size + 2
    }
    $body = $out.ToArray()
  }
  [PSCustomObject]@{ Status = $status; Headers = $headers; Body = $body }
}

function Test-L8Serving {
  # Every published file returns its exact bytes and content type; then the negative cases.
  param([string] $HostName, [int] $Port, [string] $Root)
  foreach ($p in $script:pairs) {
    foreach ($ext in 'crl', 'crt') {
      $path = "/pki/$($p.Org)/$($p.Stem).$ext"
      $file = Join-Path $Root "pki\$($p.Org)\$($p.Stem).$ext"
      $expected = (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash
      $r = Get-L8Http -HostName $HostName -Port $Port -Method GET -Path $path
      $actual = [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData($r.Body))
      $wantType = if ($ext -eq 'crl') { 'application/pkix-crl' } else { 'application/pkix-cert' }
      $ok = $r.Status -eq 200 -and $actual -eq $expected -and $r.Headers['content-type'] -eq $wantType
      $script:result.Http += [ordered]@{ Path = $path; Status = $r.Status; ContentType = $r.Headers['content-type']; Bytes = $r.Body.Length; Sha256 = $actual; Matches = $ok }
      Write-L8 "GET $path -> $($r.Status) $($r.Headers['content-type']) $($r.Body.Length) bytes, bytes match: $($actual -eq $expected)"
      if (-not $ok) { Add-L8Failure "GET $path returned $($r.Status) / $($r.Headers['content-type']) / hash match $($actual -eq $expected)" }
    }
  }
  $head = Get-L8Http -HostName $HostName -Port $Port -Method HEAD -Path "/pki/$($script:pairs[0].Org)/$($script:pairs[0].Stem).crl"
  $negatives = @(
    @{ Name = 'HEAD'; Want = 200; Got = $head.Status }
    @{ Name = 'POST'; Want = 405; Got = (Get-L8Http -HostName $HostName -Port $Port -Method POST -Path "/pki/$($script:pairs[0].Org)/$($script:pairs[0].Stem).crl").Status }
    @{ Name = 'DotDot'; Want = 404; Got = (Get-L8Http -HostName $HostName -Port $Port -Method GET -Path '/pki/foundation/../consulting/root-r2.crl').Status }
    @{ Name = 'UnknownOrg'; Want = 404; Got = (Get-L8Http -HostName $HostName -Port $Port -Method GET -Path '/pki/nosuchorg/root-r2.crl').Status }
    @{ Name = 'UnknownExt'; Want = 404; Got = (Get-L8Http -HostName $HostName -Port $Port -Method GET -Path '/pki/foundation/root-r2.key').Status }
    @{ Name = 'MissingFile'; Want = 404; Got = (Get-L8Http -HostName $HostName -Port $Port -Method GET -Path '/pki/foundation/nosuch.crl').Status }
    @{ Name = 'DirectoryListing'; Want = 404; Got = (Get-L8Http -HostName $HostName -Port $Port -Method GET -Path '/pki/foundation/').Status }
  )
  foreach ($n in $negatives) {
    $script:result.Negative += [ordered]@{ Case = $n.Name; Expected = $n.Want; Status = $n.Got }
    Write-L8 "$($n.Name): $($n.Got) (expected $($n.Want))"
    if ($n.Got -ne $n.Want) { Add-L8Failure "$($n.Name) returned $($n.Got), expected $($n.Want)" }
  }
}

Write-L8 "L-8 $mode on $env:COMPUTERNAME; PKI module $($module.Version); port $port; publication folder $publishPath; organizations $($tokens -join ', ')"

# ---- Source checks (every mode except AfterReboot) ----
if ($mode -ne 'AfterReboot') {
  foreach ($p in $pairs) {
    $crl = Join-Path $stageRoot "$($p.Org)\$($p.Stem).crl"
    $crt = Join-Path $stageRoot "$($p.Org)\$($p.Stem).crt"
    $rootCrt = Join-Path $stageRoot "$($p.Org)\$($p.Root).crt"
    $entry = [ordered]@{ Org = $p.Org; Stem = $p.Stem; Kind = $p.Kind; CrlSha256 = $null; CrtSha256 = $null; CrlNumberHex = $null; NextUpdate = $null; Revoked = $null; Checks = [ordered]@{} }
    try {
      foreach ($f in $crl, $crt, $rootCrt) { if (-not (Test-Path -LiteralPath $f -PathType Leaf)) { throw "Missing $f" } }
      $entry.CrlSha256 = (Get-FileHash -LiteralPath $crl).Hash
      $entry.CrtSha256 = (Get-FileHash -LiteralPath $crt).Hash
      $verify = (& $openssl verify -x509_strict -CAfile $rootCrt $crt 2>&1) -join ' '
      $entry.Checks.ChainsToRoot = ($LASTEXITCODE -eq 0 -and $verify -match ': OK$')
      if ($p.Kind -eq 'Issuing') {
        $caCrt = Join-Path $caRoot "$($p.Org)\$($p.Stem)\$($p.Stem).crt"
        $caCrl = Join-Path $caRoot "$($p.Org)\$($p.Stem)\crl\$($p.Stem).crl"
        $entry.Checks.CrtEqualsCaFolder = ((Get-FileHash -LiteralPath $caCrt).Hash -eq $entry.CrtSha256)
        $entry.Checks.CrlEqualsCaFolder = ((Get-FileHash -LiteralPath $caCrl).Hash -eq $entry.CrlSha256)
      }
      $t = Test-PkiCertificateRevocationList -CrlPath $crl -CaCertificatePath $crt
      $entry.CrlNumberHex = $t.CrlNumberHex
      $entry.NextUpdate = $t.NextUpdate.ToUniversalTime().ToString('u')
      $entry.Revoked = @($t.RevokedSerialNumbers).Count
      $entry.Checks.CrlValid = [bool]$t.IsValid
      $entry.Checks.CrlDer = ($t.Encoding -eq 'DER')
      $entry.Checks.NotExpiringWithin7Days = ($t.NextUpdate.ToUniversalTime() -gt (Get-Date).ToUniversalTime().AddDays(7))
      $sslCrl = (& $openssl crl -inform DER -in $crl -CAfile $crt -noout 2>&1) -join ' '
      $entry.Checks.OpenSslVerifies = ($LASTEXITCODE -eq 0 -and $sslCrl -match 'verify OK')
    } catch { $entry.Checks.Error = $_.Exception.Message }
    $result.Pairs += $entry
    $failed = @($entry.Checks.GetEnumerator() | Where-Object { $_.Value -ne $true } | ForEach-Object { "$($_.Key)=$($_.Value)" })
    Write-L8 "$($p.Org)/$($p.Stem): CRL $($entry.CrlNumberHex), nextUpdate $($entry.NextUpdate), revoked $($entry.Revoked); checks $(if ($failed) { 'FAILED ' + ($failed -join ', ') } else { 'all pass' })"
    if ($failed) { Add-L8Failure "$($p.Org)/$($p.Stem): $($failed -join ', ')" }
  }
}

function Publish-L8Pairs {
  param([string] $Root)
  foreach ($p in $script:pairs) {
    $out = @(Publish-PkiCertificateRevocationList -CrlPath (Join-Path $script:stageRoot "$($p.Org)\$($p.Stem).crl") -CaCertificatePath (Join-Path $script:stageRoot "$($p.Org)\$($p.Stem).crt") `
        -OrganizationToken $p.Org -CaFileStem $p.Stem -PublishPath $Root -IncludeCaCertificate -Confirm:$false)
    foreach ($o in $out) { Write-L8 "Publish $($o.RelativePath): $($o.Status)" }
  }
}

try {
  if ($result.Failures.Count -gt 0) { throw 'Source checks failed; nothing else was run.' }

  switch ($mode) {
    'CheckOnly' {
      $plan = @(Register-PkiCrlServer -WhatIf 3>$null)
      foreach ($i in $plan) { $result.Register += [ordered]@{ Item = $i.Item; Status = $i.Status; Detail = $i.Detail }; Write-L8 "Would: $($i.Item) $($i.Status) $($i.Detail)" }
      $other = @((& netsh http show urlacl) | Select-String ":$port/" | ForEach-Object { $_.Line.Trim() })
      Write-L8 "Existing http.sys reservations on port $($port): $($other -join ' | ')"
      $listening = @(Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue)
      Write-L8 "TCP listeners on $($port): $($listening.Count) (http.sys shares the port by URL prefix)"
    }
    'Rehearsal' {
      $dir = Join-Path ([System.IO.Path]::GetTempPath()) "L8-Rehearsal-$stamp"
      $null = New-Item -ItemType Directory -Path $dir -Force
      try {
        Publish-L8Pairs -Root $dir
        # 50000-50159 is a Windows port exclusion on UTAT022, so pick outside every excluded range and every port in use.
        $excluded = @((& netsh int ipv4 show excludedportrange protocol=tcp) | ForEach-Object { if ($_ -match '^\s*(\d+)\s+(\d+)') { , @([int]$Matches[1], [int]$Matches[2]) } })
        $inUse = @(Get-NetTCPConnection -ErrorAction SilentlyContinue | ForEach-Object { $_.LocalPort }) | Sort-Object -Unique
        $testPort = 50160..50259 | Where-Object { $port2 = $_; $_ -notin $inUse -and -not ($excluded | Where-Object { $port2 -ge $_[0] -and $port2 -le $_[1] }) } | Get-Random
        if (-not $testPort) { throw 'No free, non-excluded port in 50160-50259 for the rehearsal server.' }
        Write-L8 "Rehearsal server: http://localhost:$testPort/pki/ serving $dir"
        $job = Start-ThreadJob -ScriptBlock {
          param($Port, $Root, $Tokens)
          Import-Module ATAP.Utilities.Security.PKI.PowerShell -WarningAction SilentlyContinue
          Start-PkiCrlServer -Port $Port -PublishPath $Root -OrganizationToken $Tokens -ListenHost localhost -Duration ([timespan]::FromSeconds(60)) -Confirm:$false
        } -ArgumentList $testPort, $dir, $tokens
        $deadline = (Get-Date).AddSeconds(20)
        while ((Get-Date) -lt $deadline -and $job.State -in 'NotStarted', 'Running' -and -not (Get-NetTCPConnection -LocalPort $testPort -State Listen -ErrorAction SilentlyContinue)) { Start-Sleep -Milliseconds 250 }
        if ($job.State -notin 'NotStarted', 'Running') { throw "Rehearsal server stopped: $((Receive-Job $job 2>&1 | Out-String).Trim())" }
        Test-L8Serving -HostName 'localhost' -Port $testPort -Root $dir
        # A file replaced on disk is served without restart.
        $probe = Join-Path $dir 'pki\foundation\issuing-r2-1.crt'
        $orig = [System.IO.File]::ReadAllBytes($probe)
        [System.IO.File]::WriteAllBytes($probe, [byte[]](1, 2, 3))
        $replaced = Get-L8Http -HostName 'localhost' -Port $testPort -Method GET -Path '/pki/foundation/issuing-r2-1.crt'
        [System.IO.File]::WriteAllBytes($probe, $orig)
        $ok = ($replaced.Body.Length -eq 3)
        $result.Negative += [ordered]@{ Case = 'ReplacedFileServedWithoutRestart'; Expected = 3; Status = $replaced.Body.Length }
        Write-L8 "Replaced file served without restart: $ok"
        if (-not $ok) { Add-L8Failure 'A replaced file was not served without restart.' }
        Stop-Job $job -ErrorAction SilentlyContinue; Remove-Job $job -Force -ErrorAction SilentlyContinue
      } finally {
        Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
        Write-L8 "Rehearsal folder removed: $(-not (Test-Path -LiteralPath $dir))"
      }
    }
    'Live' {
      $reg = @(Register-PkiCrlServer -Confirm:$false 3>$null)
      foreach ($i in $reg) { $result.Register += [ordered]@{ Item = $i.Item; Status = $i.Status; Detail = $i.Detail }; Write-L8 "Register: $($i.Item) $($i.Status) $($i.Detail)" }
      Publish-L8Pairs -Root $publishPath
      Start-ScheduledTask -TaskPath '\ATAP\PKI\' -TaskName 'CrlServer'
      $deadline = (Get-Date).AddSeconds(90)
      $up = $false
      while ((Get-Date) -lt $deadline -and -not $up) {
        try { $up = (Get-L8Http -HostName $serveHost -Port $port -Method HEAD -Path "/pki/$($pairs[0].Org)/$($pairs[0].Stem).crl").Status -eq 200 } catch { Start-Sleep -Seconds 2 }
      }
      $task = Get-ScheduledTask -TaskPath '\ATAP\PKI\' -TaskName 'CrlServer'
      $info = $task | Get-ScheduledTaskInfo
      $result.Task = [ordered]@{ State = "$($task.State)"; RunAs = $task.Principal.UserId; LogonType = "$($task.Principal.LogonType)"; LastRunTime = "$($info.LastRunTime)"; LastTaskResult = $info.LastTaskResult }
      Write-L8 "Task \ATAP\PKI\CrlServer: $($task.State), as $($task.Principal.UserId) ($($task.Principal.LogonType)); server answering: $up"
      if (-not $up) { Add-L8Failure "The CRL server did not answer on http://$serveHost within 90 seconds." } else { Test-L8Serving -HostName $serveHost -Port $port -Root $publishPath }
    }
    'AfterReboot' {
      $boot = (Get-CimInstance Win32_OperatingSystem).LastBootUpTime
      $task = Get-ScheduledTask -TaskPath '\ATAP\PKI\' -TaskName 'CrlServer'
      $info = $task | Get-ScheduledTaskInfo
      $started = Get-WinEvent -FilterHashtable @{ LogName = 'Application'; ProviderName = 'ATAP.PKI'; Id = 4110; StartTime = $boot } -ErrorAction SilentlyContinue | Sort-Object TimeCreated | Select-Object -First 1
      # Security 4624: Properties[5] TargetUserName, [6] TargetDomainName, [8] LogonType. The boot-trigger run is the
      # task account's first batch (type 4) logon after boot; it survives later manual restarts of the task.
      # A user logon is type 2/10/11 by a real account: not the UMFD-*/DWM-* system sessions ('Font Driver Host',
      # 'Window Manager') and not a machine account.
      $runAs = ($task.Principal.UserId -split '\\')[-1]
      $logonEvents = @(Get-WinEvent -FilterHashtable @{ LogName = 'Security'; Id = 4624; StartTime = $boot } -ErrorAction SilentlyContinue | Sort-Object TimeCreated)
      $taskLogon = $logonEvents | Where-Object { $_.Properties[5].Value -eq $runAs -and $_.Properties[8].Value -eq 4 } | Select-Object -First 1
      $userLogon = $logonEvents | Where-Object { $_.Properties[8].Value -in 2, 10, 11 -and $_.Properties[6].Value -notin 'Font Driver Host', 'Window Manager' -and $_.Properties[5].Value -notmatch '\$$' } | Select-Object -First 1
      $firstLogon = if ($userLogon) { $userLogon.TimeCreated } else { $null }
      $beforeLogon = $taskLogon -and (-not $firstLogon -or $taskLogon.TimeCreated -lt $firstLogon)
      $result.Task = [ordered]@{ State = "$($task.State)"; RunAs = $task.Principal.UserId; Boot = $boot.ToString('o'); TaskBootLogon = if ($taskLogon) { $taskLogon.TimeCreated.ToString('o') } else { $null }; ServerStarted = if ($started) { $started.TimeCreated.ToString('o') } else { $null }; FirstUserLogon = if ($firstLogon) { $firstLogon.ToString('o') } else { $null }; FirstUser = if ($userLogon) { "$($userLogon.Properties[6].Value)\$($userLogon.Properties[5].Value)" } else { $null }; StartedBeforeLogon = [bool]$beforeLogon; LastTaskResult = $info.LastTaskResult }
      Write-L8 "Boot $boot; task account $runAs batch logon $(if ($taskLogon) { $taskLogon.TimeCreated } else { 'NOT FOUND' }); server listening (event 4110) $(if ($started) { $started.TimeCreated } else { 'NOT FOUND' }); first user logon $firstLogon $(if ($userLogon) { "($($result.Task.FirstUser))" }); task $($task.State)"
      if (-not $started) { Add-L8Failure 'No ATAP.PKI 4110 event since boot.' }
      if (-not $beforeLogon) { Add-L8Failure "The task account's boot logon is not before the first user logon." }
      if ("$($task.State)" -ne 'Running') { Add-L8Failure "The task is $($task.State), not Running." }
      Test-L8Serving -HostName $serveHost -Port $port -Root $publishPath
    }
  }
} catch {
  Add-L8Failure $_.Exception.Message
} finally {
  $result.FinishedUtc = (Get-Date).ToUniversalTime().ToString('o')
  $result | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $jsonPath -Encoding utf8
  Write-L8 "Evidence: $jsonPath"
}

if ($result.Failures.Count -gt 0) { Write-L8 "L-8 $($mode.ToUpperInvariant()): FAILED ($($result.Failures.Count))"; exit 1 }
Write-L8 "L-8 $($mode.ToUpperInvariant()): ALL CHECKS PASSED"
