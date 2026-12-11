function Invoke-PkiRawHttpRequest {
  <#
  .SYNOPSIS
  Sends one HTTP/1.1 request over a plain socket and returns status, headers and body.
  .DESCRIPTION
  Nothing (proxy, WinINet URL cache, client path canonicalization) sits between the caller and the
  CRL server, so '..' and other paths reach the server exactly as given. The request asks the
  server to close the connection, and the body is read to end of stream. Chunked bodies (http.sys
  sends HEAD, 404 and 405 replies chunked) are decoded.

  On hosts running Avast Web Shield a loopback request with 'Connection: close' gets no reply; use
  the host's LAN delivery address instead of localhost there.
  .PARAMETER HostName
  Host to connect to.
  .PARAMETER Port
  TCP port.
  .PARAMETER Method
  HTTP method.
  .PARAMETER Path
  Request target, sent verbatim.
  .PARAMETER TimeoutMilliseconds
  Read timeout.
  .OUTPUTS
  System.Management.Automation.PSCustomObject with Status, Headers (lower-case keys) and Body (byte[]).
  #>
  [CmdletBinding()]
  [OutputType([PSCustomObject])]
  param(
    [Parameter(Mandatory)] [string] $HostName,
    [Parameter(Mandatory)] [ValidateRange(1, 65535)] [int] $Port,
    [Parameter(Mandatory)] [ValidateSet('GET', 'HEAD', 'POST', 'PUT', 'DELETE')] [string] $Method,
    [Parameter(Mandatory)] [ValidatePattern('^/')] [string] $Path,
    [ValidateRange(100, 300000)] [int] $TimeoutMilliseconds = 10000
  )
  begin {
    $fn = 'Invoke-PkiRawHttpRequest'
    $mn = 'ATAP.Utilities.Security.PKI.PowerShell'
  }
  process {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Calling $Method http://$($HostName):$Port$Path" -Tag 'RestCall'
    $client = [System.Net.Sockets.TcpClient]::new()
    try {
      $client.SendTimeout = $TimeoutMilliseconds
      $client.ReceiveTimeout = $TimeoutMilliseconds
      if (-not $client.ConnectAsync($HostName, $Port).Wait($TimeoutMilliseconds)) { throw "No connection to $($HostName):$Port within $TimeoutMilliseconds ms." }
      $stream = $client.GetStream()
      $stream.ReadTimeout = $TimeoutMilliseconds
      $contentLength = if ($Method -in 'POST', 'PUT') { "Content-Length: 0`r`n" } else { '' }
      $request = [System.Text.Encoding]::ASCII.GetBytes("$Method $Path HTTP/1.1`r`nHost: $($HostName):$Port`r`nConnection: close`r`n$contentLength`r`n")
      $stream.Write($request, 0, $request.Length)
      $buffer = [System.IO.MemoryStream]::new()
      $stream.CopyTo($buffer)
      $all = $buffer.ToArray()
    } finally {
      $client.Dispose()
    }
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Successfully returned from $Method http://$($HostName):$Port$Path" -Tag 'RestCall'

    $split = -1
    for ($i = 0; $i -lt $all.Length - 3; $i++) {
      if ($all[$i] -eq 13 -and $all[$i + 1] -eq 10 -and $all[$i + 2] -eq 13 -and $all[$i + 3] -eq 10) { $split = $i; break }
    }
    if ($split -lt 0) { throw "The reply from $($HostName):$Port has no header terminator ($($all.Length) bytes)." }
    $head = [System.Text.Encoding]::ASCII.GetString($all, 0, $split)
    $bodyLength = $all.Length - ($split + 4)
    $body = [byte[]]::new([Math]::Max($bodyLength, 0))
    if ($bodyLength -gt 0) { [System.Array]::Copy($all, $split + 4, $body, 0, $bodyLength) }

    $lines = $head -split "`r`n"
    $status = [int](($lines[0] -split ' ')[1])
    $headers = @{}
    foreach ($line in ($lines | Select-Object -Skip 1)) {
      $name, $value = $line -split ':\s*', 2
      if ($name) { $headers[$name.ToLowerInvariant()] = $value }
    }
    if ($headers['transfer-encoding'] -eq 'chunked') {
      $out = [System.IO.MemoryStream]::new()
      $position = 0
      while ($position -lt $body.Length) {
        $end = $position
        while ($end -lt $body.Length - 1 -and -not ($body[$end] -eq 13 -and $body[$end + 1] -eq 10)) { $end++ }
        $size = [Convert]::ToInt32(((([System.Text.Encoding]::ASCII.GetString($body, $position, $end - $position)) -split ';')[0]).Trim(), 16)
        if ($size -eq 0) { break }
        $out.Write($body, $end + 2, $size)
        $position = $end + 2 + $size + 2
      }
      $body = $out.ToArray()
    }
    [PSCustomObject]@{ Status = $status; Headers = $headers; Body = [byte[]]$body }
  }
  end {}
}
