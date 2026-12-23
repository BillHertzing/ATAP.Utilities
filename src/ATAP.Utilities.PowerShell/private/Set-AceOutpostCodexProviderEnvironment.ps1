function Set-AceOutpostCodexProviderEnvironment {
  <#
  .SYNOPSIS
    Removes inherited OpenAI keys from a Codex child block. It never adds one.
  .DESCRIPTION
    OPENAI_API_KEY and CODEX_API_KEY are always removed, so that an inherited key cannot turn a
    subscription session into a paid one.

    With -ApiCredits, every inherited name that starts with OPENAI_, AZURE_OPENAI_, CODEX_, CHATGPT_,
    BWS_ or BW_ is removed as well, except CODEX_HOME. Those names choose another address, account or
    project, or let a program read Bitwarden, where the OpenAI key is stored. New names arrive with
    new Codex versions, so the exceptions are listed, not the refusals. The gateway supplies the key,
    organization and project. Only the child's block changes.
  .OUTPUTS
    With -ApiCredits, the names that were removed, never a value.
  #>
  [CmdletBinding()]
  [OutputType([string[]])]
  param(
    [Parameter(Mandatory)]
    [System.Diagnostics.ProcessStartInfo]$StartInfo,

    [switch]$ApiCredits
  )

  foreach ($name in @($StartInfo.Environment.Keys) | Sort-Object) {
    $isKey = $name -in 'OPENAI_API_KEY', 'CODEX_API_KEY'
    if ($isKey -or ($ApiCredits -and $name -match '^_*(OPENAI|AZURE_OPENAI|CODEX|CHATGPT|BWS|BW)_' -and $name -ne 'CODEX_HOME')) {
      $null = $StartInfo.Environment.Remove($name)
      if ($ApiCredits) { $name }
    }
  }
}
