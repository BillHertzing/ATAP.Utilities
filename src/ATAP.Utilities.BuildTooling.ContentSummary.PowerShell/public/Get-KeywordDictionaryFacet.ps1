function Get-KeywordDictionaryFacet {
  <#
  .SYNOPSIS
    Lists the keyword dictionary facets and the keywords in each.
  .DESCRIPTION
    Reads the vocabulary and returns one object per facet, in vocabulary order. Use it to choose
    a subset of keywords, for example for a component's own keyword dictionary. The vocabulary
    resolves through Get-PVal: -KeywordsPath, else settings KeywordDictionary.KeywordsPath, else
    the vocabulary shipped with this module.
  .PARAMETER Facet
    Return only these facets. An unknown facet name is an error.
  .PARAMETER KeywordsPath
    Fully qualified path of the vocabulary file.
  .OUTPUTS
    PSCustomObject (PSTypeName ATAP.KeywordDictionaryFacet): Facet, KeywordCount, Keywords.
  .EXAMPLE
    Get-KeywordDictionaryFacet
  .EXAMPLE
    Get-KeywordDictionaryFacet -Facet CodeFiles | Select-Object -ExpandProperty Keywords | Get-KeywordDictionaryEntry
  .NOTES
    Read-only.
  .LINK
    Get-KeywordDictionaryEntry
  #>
  [CmdletBinding()]
  [OutputType([pscustomobject])]
  param(
    [Parameter(Position = 0)]
    [string[]] $Facet,

    [string] $KeywordsPath
  )

  begin {
    $fn = 'Get-KeywordDictionaryFacet'
    $mn = 'ATAP.Utilities.BuildTooling.ContentSummary.PowerShell'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message 'Entering function'
    try {
      $locationParameters = @{}
      if ($PSBoundParameters.ContainsKey('KeywordsPath')) { $locationParameters['KeywordsPath'] = $KeywordsPath }
      $location = Resolve-KeywordDictionaryLocation -BoundParameters $locationParameters
      $vocabulary = Import-KeywordDictionaryVocabulary -Path $location.KeywordsPath
    }
    catch {
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message $_.Exception.Message
      throw
    }
    if ($Facet) {
      foreach ($name in $Facet) {
        if ($vocabulary.Facets -notcontains $name) {
          $message = "KWD-ARG-001: facet '$name' is not one of: $($vocabulary.Facets -join ', ')."
          Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message $message
          throw $message
        }
      }
    }
  }

  process {
    foreach ($name in $vocabulary.Facets) {
      if ($Facet -and $Facet -notcontains $name) { continue }
      $ids = [string[]]@($vocabulary.Keywords | Where-Object Facet -eq $name | ForEach-Object Id)
      [pscustomobject][ordered]@{
        PSTypeName   = 'ATAP.KeywordDictionaryFacet'
        Facet        = $name
        KeywordCount = $ids.Count
        Keywords     = $ids
      }
    }
  }

  end {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message 'Leaving function'
  }
}
