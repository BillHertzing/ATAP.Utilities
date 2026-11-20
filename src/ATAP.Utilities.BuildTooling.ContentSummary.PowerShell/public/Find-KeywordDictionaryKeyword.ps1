function Find-KeywordDictionaryKeyword {
  <#
  .SYNOPSIS
    Finds which keyword dictionary keywords occur in the given text.
  .DESCRIPTION
    Runs every vocabulary keyword's patterns (case-insensitive .NET regular expressions, the same
    ones the dictionary build uses) over each input string, and returns one result per input and
    matching keyword. Use it to map tag codes, headings or whole documents onto existing keywords.
    Inputs with no match return nothing.

    The vocabulary resolves through Get-PVal: -KeywordsPath, else settings
    KeywordDictionary.KeywordsPath, else the vocabulary shipped with this module.
  .PARAMETER Text
    One or more strings to scan. Accepts pipeline input.
  .PARAMETER Facet
    Test only keywords in these facets.
  .PARAMETER KeywordsPath
    Fully qualified path of the vocabulary file.
  .OUTPUTS
    PSCustomObject (PSTypeName ATAP.KeywordDictionaryMatch): InputIndex, Text, Keyword, Facet,
    MatchCount, MatchedValues (distinct, first 10, in first-seen order).
  .EXAMPLE
    'Flyway migration V00090 adds TagRelation' | Find-KeywordDictionaryKeyword
  .EXAMPLE
    Get-Content .\Design.md -Raw | Find-KeywordDictionaryKeyword -Facet Database
  .NOTES
    Read-only. A pattern that exceeds its 5-second match timeout writes a non-terminating error
    with ErrorId KeywordDictionaryMatchTimeout and that keyword is skipped for that input.
  .LINK
    Get-KeywordDictionaryEntry
  #>
  [CmdletBinding()]
  [OutputType([pscustomobject])]
  param(
    [Parameter(Mandatory = $true, Position = 0, ValueFromPipeline = $true)]
    [AllowEmptyString()]
    [string[]] $Text,

    [string[]] $Facet,

    [string] $KeywordsPath
  )

  begin {
    $fn = 'Find-KeywordDictionaryKeyword'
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
    $candidates = @($vocabulary.Keywords | Where-Object { -not $Facet -or $Facet -contains $_.Facet })
    $inputIndex = 0
  }

  process {
    foreach ($item in $Text) {
      if ([string]::IsNullOrEmpty($item)) { $inputIndex++; continue }
      foreach ($keyword in $candidates) {
        try { $found = $keyword.Regex.Matches($item); $count = $found.Count }
        catch [System.Text.RegularExpressions.RegexMatchTimeoutException] {
          Write-Error -Message "Keyword '$($keyword.Id)' timed out on input $inputIndex." -ErrorId 'KeywordDictionaryMatchTimeout' -Category LimitsExceeded -TargetObject $keyword.Id
          continue
        }
        if ($count -eq 0) { continue }
        $values = [Collections.Generic.List[string]]::new()
        $distinct = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($m in $found) {
          if ($values.Count -ge 10) { break }
          if ($distinct.Add($m.Value)) { $values.Add($m.Value) }
        }
        [pscustomobject][ordered]@{
          PSTypeName    = 'ATAP.KeywordDictionaryMatch'
          InputIndex    = $inputIndex
          Text          = if ($item.Length -gt 200) { $item.Substring(0, 200) } else { $item }
          Keyword       = $keyword.Id
          Facet         = $keyword.Facet
          MatchCount    = $count
          MatchedValues = $values.ToArray()
        }
      }
      $inputIndex++
    }
  }

  end {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message "Leaving function; scanned $inputIndex inputs"
  }
}
