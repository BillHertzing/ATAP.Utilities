function Start-PkiCrlServer {
  <#
  .SYNOPSIS
  Serves the published CRLs and CA certificates over plain HTTP until stopped.
  .DESCRIPTION
  A static, read-only http.sys (HttpListener) server for the CDP and AIA URLs (design section 6.2):

  - GET and HEAD only; any other method gets 405 with an Allow header.
  - The raw request path must match /pki/<organization token>/<file stem>.(crl|crt), with the
    token one of -OrganizationToken. Anything else, including percent-encoding and '..', gets
    404. There is no directory listing.
  - Content-Type is application/pkix-crl or application/pkix-cert; Cache-Control max-age=3600.
  - Each file is read from the publication folder at each request, so a newly published CRL is
    served without a restart.

  The server uses no certificate from this PKI, so revocation checking never depends on itself.
  Normally the \ATAP\PKI\CrlServer scheduled task (Register-PkiCrlServer) runs it at startup.
  .PARAMETER Port
  Listener port. Default: the Pki.CrlServerPort setting.
  .PARAMETER PublishPath
  Publication folder (it contains pki\<token>\...). Default: the Pki.CrlPublishPath setting.
  .PARAMETER OrganizationToken
  Organization tokens served. Default: the tokens in the Pki.Organizations setting.
  .PARAMETER ListenHost
  http.sys host part of the prefix. '+' (default) listens on every address and needs a URL
  reservation (Register-PkiCrlServer); 'localhost' needs none and is what tests use.
  .PARAMETER MaxRequests
  Stop after this many requests (tests). 0 means no limit.
  .PARAMETER Duration
  Stop after this long (tests). Zero means no limit.
  .OUTPUTS
  System.Management.Automation.PSCustomObject summary when the server stops.
  .EXAMPLE
  Start-PkiCrlServer
  .EXAMPLE
  Start-PkiCrlServer -Port 50050 -PublishPath 'D:\Temp\publish' -OrganizationToken testorg -ListenHost localhost -MaxRequests 10
  .NOTES
  Logs each request at Debug level and start, stop and failure as ATAP.PKI events 4110-4112.
  .LINK
  https://github.com/whertzing/ATAP.Utilities
  #>
  [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Low')]
  [OutputType([PSCustomObject])]
  param(
    [ValidateRange(1, 65535)] [int] $Port,
    [string] $PublishPath,
    [string[]] $OrganizationToken,
    [ValidatePattern('^(\+|\*|localhost|[A-Za-z0-9.-]+)$')] [string] $ListenHost = '+',
    [ValidateRange(0, [int]::MaxValue)] [int] $MaxRequests = 0,
    [timespan] $Duration = [timespan]::Zero
  )
  begin {
    $fn = 'Start-PkiCrlServer'
    $mn = 'ATAP.Utilities.Security.PKI.PowerShell'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Entering function.' -Tag 'Trace'

    $listenPort = $Port
    if (-not $PSBoundParameters.ContainsKey('Port')) {
      $configured = Resolve-PkiSetting -Member 'CrlServerPort'
      if ($null -eq $configured) { throw 'No CRL server port: pass -Port or set the Pki.CrlServerPort host setting.' }
      $listenPort = [int]$configured
    }
    $root = $PublishPath
    if ([string]::IsNullOrWhiteSpace($root)) {
      $root = [string](Resolve-PkiSetting -Member 'CrlPublishPath')
      if ([string]::IsNullOrWhiteSpace($root)) { throw 'No publication folder: pass -PublishPath or set the Pki.CrlPublishPath host setting.' }
    }
    $root = [System.IO.Path]::GetFullPath($root)
    $tokens = @($OrganizationToken)
    if (-not $PSBoundParameters.ContainsKey('OrganizationToken')) { $tokens = @(Get-PkiOrganizationSetting | ForEach-Object { $_.Token }) }
    $tokens = @($tokens | Where-Object { $_ })
    if ($tokens.Count -eq 0) { throw 'No organization tokens to serve.' }
    foreach ($token in $tokens) { if ($token -cnotmatch '^[a-z0-9]+(-[a-z0-9]+)*$') { throw "Invalid organization token '$token'." } }
    $pathPattern = [regex]::new('^/pki/(' + (($tokens | ForEach-Object { [regex]::Escape($_) }) -join '|') + ')/([a-z0-9]+(?:-[a-z0-9]+)*)\.(crl|crt)$', [System.Text.RegularExpressions.RegexOptions]::CultureInvariant)
    $prefix = "http://$($ListenHost):$listenPort/pki/"
  }
  process {
    if (-not $PSCmdlet.ShouldProcess($prefix, "Serve '$root' for $($tokens -join ', ')")) { return }

    $listener = [System.Net.HttpListener]::new()
    $listener.Prefixes.Add($prefix)
    $served = 0
    $started = [datetime]::UtcNow
    try {
      $listener.Start()
    } catch {
      Write-PkiEvent -EventId 4112 -EntryType Error -Message "CRL server could not listen on $($prefix): $($_.Exception.Message)"
      throw
    }
    Write-PkiEvent -EventId 4110 -EntryType Information -Message "CRL server listening on $prefix, serving '$root' for $($tokens -join ', ')."
    try {
      while ($listener.IsListening) {
        if ($MaxRequests -gt 0 -and $served -ge $MaxRequests) { break }
        if ($Duration -gt [timespan]::Zero -and ([datetime]::UtcNow - $started) -ge $Duration) { break }
        $pending = $listener.GetContextAsync()
        while (-not $pending.Wait(500)) {
          if ($Duration -gt [timespan]::Zero -and ([datetime]::UtcNow - $started) -ge $Duration) { break }
        }
        if (-not $pending.IsCompleted) { break }
        $context = $pending.Result
        $request = $context.Request
        $response = $context.Response
        $status = 200
        try {
          $rawPath = ($request.RawUrl -split '\?', 2)[0]
          if ($request.HttpMethod -notin @('GET', 'HEAD')) {
            $status = 405
            $response.AddHeader('Allow', 'GET, HEAD')
          } else {
            $match = $pathPattern.Match($rawPath)
            $file = if ($match.Success) { Join-Path $root ("pki\{0}\{1}.{2}" -f $match.Groups[1].Value, $match.Groups[2].Value, $match.Groups[3].Value) } else { $null }
            if ($null -eq $file -or -not (Test-Path -LiteralPath $file -PathType Leaf)) {
              $status = 404
            } else {
              $bytes = [System.IO.File]::ReadAllBytes($file)
              $response.ContentType = if ($match.Groups[3].Value -eq 'crl') { 'application/pkix-crl' } else { 'application/pkix-cert' }
              $response.AddHeader('Cache-Control', 'max-age=3600')
              # HttpListener cannot send a HEAD response with a declared Content-Length and no body
              # (it aborts the connection), so HEAD gets the status and headers without a length.
              if ($request.HttpMethod -eq 'GET') {
                $response.ContentLength64 = $bytes.Length
                $response.OutputStream.Write($bytes, 0, $bytes.Length)
              }
            }
          }
          $response.StatusCode = $status
        } catch {
          $status = 500
          try { $response.StatusCode = 500 } catch { $null = $_ }
          Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message "Request '$($request.RawUrl)' failed: $($_.Exception.Message)"
        } finally {
          try { $response.Close() } catch { $null = $_ }
        }
        $served++
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "$($request.HttpMethod) $($request.RawUrl) from $($request.RemoteEndPoint) -> $status" -Tag 'CrlServer'
      }
    } catch {
      Write-PkiEvent -EventId 4112 -EntryType Error -Message "CRL server failed: $($_.Exception.Message)"
      throw
    } finally {
      if ($listener.IsListening) { $listener.Stop() }
      $listener.Close()
      Write-PkiEvent -EventId 4111 -EntryType Information -Message "CRL server on $prefix stopped after $served requests."
    }
    [PSCustomObject]@{ Prefix = $prefix; PublishPath = $root; RequestsServed = $served; Started = $started; Stopped = [datetime]::UtcNow }
  }
  end {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Leaving function.' -Tag 'Trace'
  }
}
