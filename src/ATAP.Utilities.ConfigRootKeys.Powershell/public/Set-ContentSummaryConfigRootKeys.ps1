# AI assisted using Powershell.instructions.md as guidelines

<#
.SYNOPSIS
Adds the ATAP.Utilities.BuildTooling.ContentSummary key constants to $global:configRootKeys.

.DESCRIPTION
Appends the ContentSummary configuration key constants to the $global:configRootKeys
hashtable. The values are assigned in $global:settings by the ATAP.IAC fragment
HostSettings.IAC.Fragment.ContentSummary.ps1.

KeywordDictionaryConfigRootKey names ONE settings entry, 'KeywordDictionary', whose value
is a NESTED hashtable, so that Get-PVal can resolve each leaf by dotted path:

  KeywordDictionary.Path             fully qualified keyword dictionary folder
                                     (KeywordDictionary.json, InvertedIndex.csv,
                                     CandidateKeywords.csv, Facets.md)
  KeywordDictionary.KeywordsPath     optional vocabulary file; when absent the module's
                                     shipped Resources\KeywordDictionary\Keywords.json is used
  KeywordDictionary.RepositoryRoots  ordered map: repository name -> worktree root to index

The leaves are nested rather than stored as flat 'KeywordDictionary.Path' keys because
Get-PVal walks a dotted path through nested hashtables and does not find a flat key that
contains a dot.

Path and RepositoryRoots point at sprint worktrees during a sprint and at the stable
worktrees otherwise; the sprint boundary (start and end) retargets them.

Requires $global:configRootKeys to already exist (initialized by Set-CoreConfigRootKeys
via Set-GlobalConfigRootKeys).

.OUTPUTS
None. Populates $global:configRootKeys as a side effect.

.EXAMPLE
Set-ContentSummaryConfigRootKeys

Adds the ContentSummary key constants to $global:configRootKeys.

.EXAMPLE
Set-ContentSummaryConfigRootKeys -WhatIf

Shows which operations would be performed without modifying $global:configRootKeys.

.NOTES
AI assisted using Powershell.instructions.md as guidelines

.LINK
https://github.com/BillHertzing/ATAP.Utilities
#>

function Set-ContentSummaryConfigRootKeys {
  [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Low')]
  [Alias()]
  [OutputType([void])]
  param ()

  begin {
    $fn = 'Set-ContentSummaryConfigRootKeys'
    $mn = 'ATAP.Utilities.ConfigRootKeys.PowerShell'
    if (Get-Module -Name PSFramework) { Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Entering function $fn" }

    if ($null -eq $global:configRootKeys) {
      $errorMessage = '$global:configRootKeys is not initialized. Run Set-GlobalConfigRootKeys (which loads Set-CoreConfigRootKeys first).'
      if (Get-Module -Name PSFramework) { Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message $errorMessage }
      throw $errorMessage
    }
  }

  process {
    try {
      if ($PSCmdlet.ShouldProcess('$global:configRootKeys', 'Add ContentSummary key constants')) {
        # Keyword dictionary: one nested settings entry (Path, KeywordsPath, RepositoryRoots).
        $global:configRootKeys.Add('KeywordDictionaryConfigRootKey', 'KeywordDictionary')
        if (Get-Module -Name PSFramework) { Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message 'Added ContentSummary key constants.' }
      }
    } catch {
      $errorMessage = "Unhandled error in $fn. Exception: $($_.Exception.Message)"
      if (Get-Module -Name PSFramework) { Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message $errorMessage }
      throw
    } finally {
      if (Get-Module -Name PSFramework) { Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Leaving process block in $fn" }
    }
  }

  end {
    if (Get-Module -Name PSFramework) { Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Leaving function $fn" }
  }
}
