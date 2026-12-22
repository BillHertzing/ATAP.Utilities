function Set-AceOutpostCredentialFreeProxyEnvironment {
  <#
  .SYNOPSIS
    Routes child HTTP and HTTPS to the credential-free, process-private bridge.
  #>
  [CmdletBinding()]
  param(
    [Parameter(Mandatory)]
    [System.Diagnostics.ProcessStartInfo]$StartInfo,

    [Parameter(Mandatory)]
    [ValidatePattern('^http://127\.0\.0\.1:[0-9]{1,5}$')]
    [string]$BridgeEndpoint
  )

  $endpoint = [Uri]$BridgeEndpoint
  if ($endpoint.Port -lt 1 -or $endpoint.Port -gt 65535) {
    throw 'Invalid process-private AceOutpost bridge port.'
  }
  # Remove casing variants as well, even on hosts whose environment dictionary is case-sensitive.
  foreach ($name in @($StartInfo.Environment.Keys)) {
    if ($name -in 'HTTP_PROXY', 'HTTPS_PROXY', 'ALL_PROXY', 'WS_PROXY', 'WSS_PROXY') {
      $null = $StartInfo.Environment.Remove($name)
    }
  }
  $StartInfo.Environment['HTTP_PROXY'] = $BridgeEndpoint
  $StartInfo.Environment['HTTPS_PROXY'] = $BridgeEndpoint
}
