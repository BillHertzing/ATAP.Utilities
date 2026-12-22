function Test-AceOutpostProxyListener {
  <#
  .SYNOPSIS
    Tests the selected AceOutpost loopback listener with a bounded TCP connection.
  #>
  [CmdletBinding()]
  [OutputType([bool])]
  param(
    [Parameter(Mandatory)]
    [ValidateRange(50000, 50099)]
    [int]$Port,

    [Parameter(Mandatory)]
    [ValidateRange(1, 10000)]
    [int]$TimeoutMilliseconds
  )

  $client = [System.Net.Sockets.TcpClient]::new()
  try {
    $connectTask = $client.ConnectAsync('127.0.0.1', $Port)
    return ($connectTask.Wait($TimeoutMilliseconds) -and $client.Connected)
  } catch [System.Management.Automation.MethodInvocationException] {
    return $false
  } finally {
    $client.Dispose()
  }
}
