function Set-AceOutpostCodexProviderEnvironment {
  <#
  .SYNOPSIS
    Removes inherited Codex API keys and optionally sets the selected provider key in the child block.
  #>
  [CmdletBinding()]
  param(
    [Parameter(Mandatory)]
    [System.Diagnostics.ProcessStartInfo]$StartInfo,

    [AllowNull()]
    [string]$ProviderApiKey
  )

  foreach ($name in @($StartInfo.Environment.Keys)) {
    if ($name -in 'OPENAI_API_KEY', 'CODEX_API_KEY') {
      $null = $StartInfo.Environment.Remove($name)
    }
  }
  if (-not [string]::IsNullOrWhiteSpace($ProviderApiKey)) {
    $StartInfo.Environment['OPENAI_API_KEY'] = $ProviderApiKey
  }
}
