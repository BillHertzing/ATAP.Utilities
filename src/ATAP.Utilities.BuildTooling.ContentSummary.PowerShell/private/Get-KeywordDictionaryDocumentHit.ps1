function Get-KeywordDictionaryDocumentHit {
  <#
  .SYNOPSIS
    Reads per-document, per-section hits for chosen keywords from KeywordDictionary.json.
  .DESCRIPTION
    KeywordDictionary.json is large (tens of MB), so it is parsed once with System.Text.Json and
    only entries for the requested keyword ids are materialized. Keyword ids are matched ignoring
    case. A missing or malformed file throws KWD-DOCS-001.
  .PARAMETER DictionaryPath
    Fully qualified keyword dictionary folder.
  .PARAMETER KeywordId
    The keyword ids to collect.
  .OUTPUTS
    Case-insensitive Dictionary from keyword id to an array of PSCustomObject
    (Repository, Path, Title, Hits, SectionCount, Sections), in document order.
  #>
  [CmdletBinding()]
  param(
    [Parameter(Mandatory = $true)]
    [ValidateNotNullOrEmpty()]
    [string] $DictionaryPath,

    [Parameter(Mandatory = $true)]
    [ValidateNotNullOrEmpty()]
    [string[]] $KeywordId
  )

  begin {
    $fn = 'Get-KeywordDictionaryDocumentHit'
    $mn = 'ATAP.Utilities.BuildTooling.ContentSummary.PowerShell'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message 'Entering function'
  }

  process {
    $path = Join-Path $DictionaryPath 'KeywordDictionary.json'
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
      throw "KWD-DOCS-001: '$path' does not exist. Run Invoke-KeywordDictionaryBuild first."
    }
    $wanted = [Collections.Generic.HashSet[string]]::new([string[]]$KeywordId, [StringComparer]::OrdinalIgnoreCase)
    $result = [Collections.Generic.Dictionary[string, object]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($id in $wanted) { $result[$id] = [Collections.Generic.List[object]]::new() }

    $stream = $null
    $document = $null
    try {
      $stream = [IO.File]::OpenRead($path)
      try { $document = [Text.Json.JsonDocument]::Parse($stream) }
      catch { throw "KWD-DOCS-001: '$path' is not well-formed JSON. $($_.Exception.Message)" }
      # GetProperty throws KeyNotFoundException for a missing property; caught below as KWD-DOCS-001.
      $documents = $document.RootElement.GetProperty('documents')
      if ($documents.ValueKind -ne [Text.Json.JsonValueKind]::Array) {
        throw "KWD-DOCS-001: '$path' has no documents array."
      }
      foreach ($doc in $documents.EnumerateArray()) {
        foreach ($kw in $doc.GetProperty('keywords').EnumerateArray()) {
          $id = $kw.GetProperty('id').GetString()
          if (-not $wanted.Contains($id)) { continue }
          $sections = foreach ($section in $kw.GetProperty('sections').EnumerateArray()) {
            [pscustomobject][ordered]@{
              Heading = $section.GetProperty('heading').GetString()
              Line    = $section.GetProperty('line').GetInt32()
              Hits    = $section.GetProperty('hits').GetInt32()
            }
          }
          $titleElement = $doc.GetProperty('title')
          $result[$id].Add([pscustomobject][ordered]@{
              Repository   = $doc.GetProperty('repo').GetString()
              Path         = $doc.GetProperty('path').GetString()
              Title        = if ($titleElement.ValueKind -eq [Text.Json.JsonValueKind]::String) { $titleElement.GetString() } else { $null }
              Hits         = $kw.GetProperty('hits').GetInt32()
              SectionCount = $kw.GetProperty('sectionCount').GetInt32()
              Sections     = @($sections)
            })
        }
      }
    }
    catch [System.Collections.Generic.KeyNotFoundException] {
      throw "KWD-DOCS-001: '$path' is missing a required document or keyword property."
    }
    finally {
      if ($null -ne $document) { $document.Dispose() }
      if ($null -ne $stream) { $stream.Dispose() }
    }

    $final = [Collections.Generic.Dictionary[string, object]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($entry in $result.GetEnumerator()) { $final[$entry.Key] = $entry.Value.ToArray() }
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Collected document hits for $($final.Count) keywords from '$path'."
    , $final
  }

  end {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message 'Leaving function'
  }
}
