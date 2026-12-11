function Test-PkiCrlServer {
  <#
  .SYNOPSIS
  Checks that the CRL server returns every published CRL and CA certificate byte for byte, and refuses everything else.
  .DESCRIPTION
  The serving checks of plan L-8 (formerly Invoke-L8-CrlServer.ps1), made repeatable. Read-only.

  For every <PublishPath>\pki\<token>\<stem>.crl and .crt (or only the -Target CAs), a GET of
  /pki/<token>/<file> must return 200, the content type application/pkix-crl or
  application/pkix-cert, and exactly the bytes in the publication folder (SHA-256).

  Then the negative cases, against the first published CRL: HEAD 200; POST 405; a '..' path,
  an unknown organization, an unknown extension, a missing file and a directory listing all 404.

  Requests go over a plain socket, so no proxy or URL cache is involved and paths reach the
  server unnormalized. On a host running Avast Web Shield, loopback requests that send
  'Connection: close' get no reply: test against the LAN delivery address (the default).

  Get-PkiCrlHealth checks expiry through the URL alias; this function checks the server itself.
  .PARAMETER HostName
  Address to connect to. Default: the Pki.CrlDeliveryAddress setting.
  .PARAMETER Port
  Server port. Default: the Pki.CrlServerPort setting.
  .PARAMETER PublishPath
  Publication folder the server serves. Default: the Pki.CrlPublishPath setting.
  .PARAMETER Target
  Only these CAs: objects with OrganizationToken and CaFileStem.
  .PARAMETER SkipNegativeTests
  Do not send the negative requests.
  .PARAMETER TimeoutMilliseconds
  Per-request timeout.
  .PARAMETER EvidencePath
  Optional folder for a JSON evidence file (PkiCrlServer-<UTC stamp>.json).
  .OUTPUTS
  System.Management.Automation.PSCustomObject with Files, Negative, Failures and Passed.
  .EXAMPLE
  Test-PkiCrlServer
  .EXAMPLE
  Test-PkiCrlServer -HostName localhost -Port 50160 -PublishPath 'C:\Temp\CrlRehearsal' -EvidencePath $evidence
  .NOTES
  Sends HTTP requests only; changes nothing.
  .LINK
  https://github.com/whertzing/ATAP.Utilities
  #>
  [CmdletBinding()]
  [OutputType([PSCustomObject])]
  param(
    [string] $HostName,
    [ValidateRange(1, 65535)] [int] $Port,
    [string] $PublishPath,
    [object[]] $Target,
    [switch] $SkipNegativeTests,
    [ValidateRange(100, 300000)] [int] $TimeoutMilliseconds = 10000,
    [string] $EvidencePath
  )
  begin {
    $fn = 'Test-PkiCrlServer'
    $mn = 'ATAP.Utilities.Security.PKI.PowerShell'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Entering function.' -Tag 'Trace'
    $serveHost = if ($PSBoundParameters.ContainsKey('HostName')) { $HostName } else { [string](Resolve-PkiSetting -Member 'CrlDeliveryAddress') }
    $servePort = if ($PSBoundParameters.ContainsKey('Port')) { $Port } else { [int](Resolve-PkiSetting -Member 'CrlServerPort') }
    $root = if ($PSBoundParameters.ContainsKey('PublishPath')) { $PublishPath } else { [string](Resolve-PkiSetting -Member 'CrlPublishPath') }
    if ([string]::IsNullOrWhiteSpace($serveHost)) { throw 'No host: pass -HostName or set Pki.CrlDeliveryAddress.' }
    if (-not $servePort) { throw 'No port: pass -Port or set Pki.CrlServerPort.' }
    if ([string]::IsNullOrWhiteSpace($root) -or -not (Test-Path -LiteralPath $root -PathType Container)) { throw "The publication folder does not exist: '$root'." }
    $pkiRoot = Join-Path $root 'pki'
    $files = @(Get-ChildItem -LiteralPath $pkiRoot -Directory -ErrorAction SilentlyContinue | ForEach-Object {
        Get-ChildItem -LiteralPath $_.FullName -File | Where-Object Extension -In '.crl', '.crt'
      })
    if ($PSBoundParameters.ContainsKey('Target')) {
      $wanted = @($Target | ForEach-Object {
          $t = $_
          $token = if ($t -is [System.Collections.IDictionary]) { $t['OrganizationToken'] } else { $t.OrganizationToken }
          $stem = if ($t -is [System.Collections.IDictionary]) { $t['CaFileStem'] } else { $t.CaFileStem }
          "$token/$stem"
        })
      $files = @($files | Where-Object { "$($_.Directory.Name)/$($_.BaseName)" -in $wanted })
    }
    if ($files.Count -eq 0) { throw "Nothing to check under '$pkiRoot'." }
    $request = { param([string] $Method, [string] $Path) Invoke-PkiRawHttpRequest -HostName $serveHost -Port $servePort -Method $Method -Path $Path -TimeoutMilliseconds $TimeoutMilliseconds }
  }
  process {
    $failures = [System.Collections.Generic.List[string]]::new()
    $fileResults = [System.Collections.Generic.List[object]]::new()
    $negative = [System.Collections.Generic.List[object]]::new()
    foreach ($file in ($files | Sort-Object FullName)) {
      $path = "/pki/$($file.Directory.Name)/$($file.Name)"
      $expected = (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash
      $wantType = if ($file.Extension -eq '.crl') { 'application/pkix-crl' } else { 'application/pkix-cert' }
      $entry = [ordered]@{ Path = $path; Status = $null; ContentType = $null; Bytes = $null; Sha256 = $null; ExpectedSha256 = $expected; Matches = $false }
      try {
        $reply = & $request 'GET' $path
        $entry.Status = $reply.Status
        $entry.ContentType = $reply.Headers['content-type']
        $entry.Bytes = $reply.Body.Length
        $entry.Sha256 = [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData([byte[]]$reply.Body))
        $entry.Matches = $reply.Status -eq 200 -and $entry.Sha256 -eq $expected -and $entry.ContentType -eq $wantType
      } catch {
        $entry.Status = "Error: $($_.Exception.Message)"
      }
      if (-not $entry.Matches) { $failures.Add("GET $path returned $($entry.Status) / $($entry.ContentType) / bytes match $($entry.Sha256 -eq $expected)") }
      $fileResults.Add([PSCustomObject]$entry)
    }

    if (-not $SkipNegativeTests) {
      $first = $files | Where-Object Extension -EQ '.crl' | Sort-Object FullName | Select-Object -First 1
      if (-not $first) { $first = $files | Sort-Object FullName | Select-Object -First 1 }
      $org = $first.Directory.Name
      $otherOrg = @(Get-ChildItem -LiteralPath $pkiRoot -Directory | Where-Object Name -NE $org | Select-Object -First 1 -ExpandProperty Name)
      $dotDotTarget = if ($otherOrg) { $otherOrg[0] } else { $org }
      $cases = @(
        @{ Case = 'HEAD'; Method = 'HEAD'; Path = "/pki/$org/$($first.Name)"; Expected = 200 }
        @{ Case = 'POST'; Method = 'POST'; Path = "/pki/$org/$($first.Name)"; Expected = 405 }
        @{ Case = 'DotDot'; Method = 'GET'; Path = "/pki/$org/../$dotDotTarget/$($first.Name)"; Expected = 404 }
        @{ Case = 'UnknownOrg'; Method = 'GET'; Path = "/pki/nosuchorg/$($first.Name)"; Expected = 404 }
        @{ Case = 'UnknownExt'; Method = 'GET'; Path = "/pki/$org/$($first.BaseName).key"; Expected = 404 }
        @{ Case = 'MissingFile'; Method = 'GET'; Path = "/pki/$org/nosuch.crl"; Expected = 404 }
        @{ Case = 'DirectoryListing'; Method = 'GET'; Path = "/pki/$org/"; Expected = 404 }
      )
      foreach ($case in $cases) {
        $status = try { (& $request $case.Method $case.Path).Status } catch { "Error: $($_.Exception.Message)" }
        $negative.Add([PSCustomObject][ordered]@{ Case = $case.Case; Path = $case.Path; Expected = $case.Expected; Status = $status })
        if ($status -ne $case.Expected) { $failures.Add("$($case.Case) returned $status, expected $($case.Expected)") }
      }
    }

    $stamp = [datetime]::UtcNow.ToString('yyyyMMddTHHmmss')
    $result = [PSCustomObject][ordered]@{
      HostName = $serveHost; Port = $servePort; PublishPath = $root; CheckedAtUtc = $stamp
      Files = @($fileResults); Negative = @($negative); Failures = @($failures); Passed = $failures.Count -eq 0
    }
    $level = if ($result.Passed) { 'Verbose' } else { 'Important' }
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level $level -Message "CRL server http://$($serveHost):$servePort/pki/: $($fileResults.Count) files, $($failures.Count) failures." -Tag 'CrlServer'
    if ($EvidencePath) {
      $null = New-Item -ItemType Directory -Path $EvidencePath -Force
      $json = Join-Path $EvidencePath "PkiCrlServer-$stamp.json"
      $result | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $json -Encoding utf8
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "Evidence written to '$json'." -Tag 'Evidence'
    }
    $result
  }
  end {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Leaving function.' -Tag 'Trace'
  }
}
