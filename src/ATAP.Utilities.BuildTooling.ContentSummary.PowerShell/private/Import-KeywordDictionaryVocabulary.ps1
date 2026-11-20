function Import-KeywordDictionaryVocabulary {
  <#
  .SYNOPSIS
    Reads, validates and compiles the keyword dictionary vocabulary (Keywords.json).
  .DESCRIPTION
    The vocabulary has a facets array and a keywords array. Each keyword has an id, a facet named
    in facets, a non-empty patterns array of .NET regular expressions, and an optional source.
    Ids are unique ignoring case. Each keyword's patterns are joined into one case-insensitive,
    culture-invariant regex with a 5-second match timeout, exactly as the dictionary build uses them.
    Any violation throws KWD-VOCAB-001; nothing is skipped silently.
  .PARAMETER Path
    Fully qualified path of Keywords.json.
  .OUTPUTS
    PSCustomObject with Path, Sha256, SchemaVersion, Facets, Keywords and ById
    (a case-insensitive Dictionary from keyword id to keyword object).
  #>
  [CmdletBinding()]
  param(
    [Parameter(Mandatory = $true)]
    [ValidateNotNullOrEmpty()]
    [string] $Path
  )

  begin {
    $fn = 'Import-KeywordDictionaryVocabulary'
    $mn = 'ATAP.Utilities.BuildTooling.ContentSummary.PowerShell'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message 'Entering function'
  }

  process {
    try { $bytes = [IO.File]::ReadAllBytes($Path) }
    catch { throw "KWD-VOCAB-001: cannot read vocabulary '$Path'. $($_.Exception.Message)" }
    $sha256 = Get-ContentSummarySha256 -Bytes $bytes
    try {
      $text = [Text.UTF8Encoding]::new($false, $true).GetString($bytes)
      if ($text.Length -gt 0 -and $text[0] -eq [char]0xFEFF) { $text = $text.Substring(1) }
      $json = $text | ConvertFrom-Json -Depth 10 -ErrorAction Stop
    }
    catch { throw "KWD-VOCAB-001: vocabulary '$Path' is not well-formed UTF-8 JSON." }

    if ($null -eq $json.PSObject.Properties['facets'] -or $null -eq $json.PSObject.Properties['keywords']) {
      throw 'KWD-VOCAB-001: vocabulary must have facets and keywords arrays.'
    }
    $facets = @($json.facets)
    if ($facets.Count -lt 1) { throw 'KWD-VOCAB-001: vocabulary must name at least one facet.' }
    $facetSet = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($facet in $facets) {
      if ($facet -isnot [string] -or [string]::IsNullOrWhiteSpace($facet) -or -not $facetSet.Add($facet)) {
        throw "KWD-VOCAB-001: facet '$facet' is empty, not a string, or duplicated."
      }
    }

    $options = [Text.RegularExpressions.RegexOptions]::IgnoreCase -bor [Text.RegularExpressions.RegexOptions]::CultureInvariant
    $byId = [Collections.Generic.Dictionary[string, object]]::new([StringComparer]::OrdinalIgnoreCase)
    $keywords = [Collections.Generic.List[object]]::new()
    foreach ($entry in @($json.keywords)) {
      $id = [string]$entry.id
      if ($id -cnotmatch '^[A-Za-z][A-Za-z0-9]{0,127}$') { throw "KWD-VOCAB-001: keyword id '$id' must be PascalCase letters and digits." }
      if ($byId.ContainsKey($id)) { throw "KWD-VOCAB-001: keyword id '$id' is duplicated (ids are compared ignoring case)." }
      $facet = [string]$entry.facet
      if (-not $facetSet.Contains($facet)) { throw "KWD-VOCAB-001: keyword '$id' names facet '$facet', which is not in facets." }
      $patterns = @($entry.patterns)
      if ($patterns.Count -lt 1) { throw "KWD-VOCAB-001: keyword '$id' has no patterns." }
      foreach ($pattern in $patterns) {
        if ($pattern -isnot [string] -or [string]::IsNullOrEmpty($pattern)) { throw "KWD-VOCAB-001: keyword '$id' has an empty or non-string pattern." }
      }
      $combined = ($patterns | ForEach-Object { "(?:$_)" }) -join '|'
      try { $regex = [regex]::new($combined, $options, [TimeSpan]::FromSeconds(5)) }
      catch { throw "KWD-VOCAB-001: keyword '$id' has an invalid pattern. $($_.Exception.Message)" }
      $keyword = [pscustomobject][ordered]@{
        Id       = $id
        Facet    = $facet
        Patterns = [string[]]$patterns
        Source   = if ($null -ne $entry.PSObject.Properties['source']) { [string]$entry.source } else { $null }
        Regex    = $regex
      }
      $byId[$id] = $keyword
      $keywords.Add($keyword)
    }
    if ($keywords.Count -lt 1) { throw 'KWD-VOCAB-001: vocabulary has no keywords.' }

    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Loaded $($keywords.Count) keywords in $($facets.Count) facets from '$Path' ($sha256)."
    [pscustomobject][ordered]@{
      Path          = $Path
      Sha256        = $sha256
      SchemaVersion = [string]$json.schemaVersion
      Facets        = [string[]]$facets
      Keywords      = $keywords.ToArray()
      ById          = $byId
    }
  }

  end {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message 'Leaving function'
  }
}
