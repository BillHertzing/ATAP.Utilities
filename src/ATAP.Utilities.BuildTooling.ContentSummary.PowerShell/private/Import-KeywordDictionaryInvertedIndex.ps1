function Import-KeywordDictionaryInvertedIndex {
  <#
  .SYNOPSIS
    Reads InvertedIndex.csv from a keyword dictionary folder.
  .DESCRIPTION
    The file has the columns keyword, facet, documentCount and documentPaths, where documentPaths
    is a semicolon-separated list of '<repository>:<relative path>' values. The declared count must
    equal the number of paths. A missing file, wrong header, or count mismatch throws KWD-INDEX-001.
  .PARAMETER DictionaryPath
    Fully qualified keyword dictionary folder.
  .OUTPUTS
    Case-insensitive Dictionary from keyword id to PSCustomObject (Keyword, Facet, DocumentCount, DocumentPaths).
  #>
  [CmdletBinding()]
  param(
    [Parameter(Mandatory = $true)]
    [ValidateNotNullOrEmpty()]
    [string] $DictionaryPath
  )

  begin {
    $fn = 'Import-KeywordDictionaryInvertedIndex'
    $mn = 'ATAP.Utilities.BuildTooling.ContentSummary.PowerShell'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message 'Entering function'
  }

  process {
    $path = Join-Path $DictionaryPath 'InvertedIndex.csv'
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
      throw "KWD-INDEX-001: '$path' does not exist. Run Invoke-KeywordDictionaryBuild first."
    }
    try { $header = [IO.File]::ReadLines($path) | Select-Object -First 1 }
    catch { throw "KWD-INDEX-001: cannot read '$path'. $($_.Exception.Message)" }
    if ($header.TrimStart([char]0xFEFF) -cne '"keyword","facet","documentCount","documentPaths"') {
      throw "KWD-INDEX-001: '$path' does not have the expected header."
    }
    $index = [Collections.Generic.Dictionary[string, object]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($row in (Import-Csv -LiteralPath $path -Encoding utf8)) {
      $paths = if ([string]::IsNullOrEmpty($row.documentPaths)) { [string[]]@() } else { [string[]]($row.documentPaths -split ';') }
      $count = 0
      if (-not [int]::TryParse($row.documentCount, [ref]$count) -or $count -ne $paths.Count) {
        throw "KWD-INDEX-001: keyword '$($row.keyword)' declares $($row.documentCount) documents but lists $($paths.Count)."
      }
      if ($index.ContainsKey($row.keyword)) { throw "KWD-INDEX-001: keyword '$($row.keyword)' appears twice." }
      $index[$row.keyword] = [pscustomobject][ordered]@{
        Keyword       = $row.keyword
        Facet         = $row.facet
        DocumentCount = $count
        DocumentPaths = $paths
      }
    }
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Read $($index.Count) inverted-index rows from '$path'."
    , $index
  }

  end {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message 'Leaving function'
  }
}
