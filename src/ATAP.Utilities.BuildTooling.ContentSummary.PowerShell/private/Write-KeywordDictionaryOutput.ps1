function Write-KeywordDictionaryOutput {
  <#
  .SYNOPSIS
    Writes the keyword dictionary files from a scan result.
  .DESCRIPTION
    Writes, in OutputDir, UTF-8 without BOM:
      KeywordDictionary.json  every document with its keyword and section hits and top terms;
      InvertedIndex.csv       keyword -> facet, document count and document paths;
      CandidateKeywords.csv   frequent terms the vocabulary does not cover;
      Facets.md               a human summary per repository and facet.
    The first three are deterministic for unchanged inputs; Facets.md carries a UTC timestamp.
  .PARAMETER Result
    Output of Invoke-KeywordDictionaryScan.
  .PARAMETER OutputDir
    Existing, fully qualified dictionary folder.
  .OUTPUTS
    None.
  #>
  [CmdletBinding()]
  param(
    [Parameter(Mandatory = $true)][object] $Result,
    [Parameter(Mandatory = $true)][string] $OutputDir
  )

  begin {
    $fn = 'Write-KeywordDictionaryOutput'
    $mn = 'ATAP.Utilities.BuildTooling.ContentSummary.PowerShell'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message 'Entering function'
  }

  process {
    $docs = $Result.Docs
    $utf8 = [Text.UTF8Encoding]::new($false)
    # KeywordDictionary.json
    $dict = [ordered]@{
      schemaVersion = '1.0'; includeGenerated = [bool]$Result.IncludeGenerated; maxFileBytes = $Result.MaxFileBytes
      documentCount = $docs.Count; keywordCount = $Result.Vocab.Keywords.Count
      skippedFiles = $Result.Skipped; documents = $docs
    }
    [IO.File]::WriteAllText((Join-Path $OutputDir 'KeywordDictionary.json'), ($dict | ConvertTo-Json -Depth 8), $utf8)

    # Inverted index
    $map = @{}
    foreach ($d in $docs) { foreach ($k in $d.keywords) { if (-not $map.ContainsKey($k.id)) { $map[$k.id] = [pscustomobject]@{ Facet = $k.facet; Paths = [Collections.Generic.List[string]]::new() } }; $map[$k.id].Paths.Add("$($d.repo):$($d.path)") } }
    $rows = foreach ($kw in $Result.Vocab.Keywords) {
      $e = $map[$kw.Id]
      [pscustomobject]@{ keyword = $kw.Id; facet = $kw.Facet; documentCount = $(if ($e) { $e.Paths.Count } else { 0 }); documentPaths = $(if ($e) { $e.Paths -join ';' } else { '' }) }
    }
    $rows | Sort-Object facet, @{Expression = 'documentCount'; Descending = $true }, keyword | Export-Csv -LiteralPath (Join-Path $OutputDir 'InvertedIndex.csv') -NoTypeInformation -Encoding utf8
    @($Result.Candidates) | Export-Csv -LiteralPath (Join-Path $OutputDir 'CandidateKeywords.csv') -NoTypeInformation -Encoding utf8

    # Facets.md
    $sb = [Text.StringBuilder]::new()
    [void]$sb.AppendLine('# Keyword dictionary - facet summary (KWD-01)')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine("Generated $((Get-Date).ToUniversalTime().ToString('yyyy-MM-dd HH:mm')) UTC by Invoke-KeywordDictionaryBuild (ATAP.Utilities.BuildTooling.ContentSummary.PowerShell). Documents indexed: **$($docs.Count)**; vocabulary keywords: **$($Result.Vocab.Keywords.Count)**; files skipped: **$($Result.Skipped.Count)**.")
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('## Exclusions applied (defaults)')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('- Folders pruned: `.git`, `bin`, `obj`, `node_modules`, `SprintWorkSessionConversations`, `SprintWorkSessionMemorys`.')
    [void]$sb.AppendLine('- Rendered AI-adapter mirrors pruned: `.claude`, `.codex`, `.gemini`, `.agents`, `.github/skills`, `.github/agents` (canonical `.ai` sources are indexed once).')
    [void]$sb.AppendLine("- ``_generated\`` $(if ($Result.IncludeGenerated) { 'INCLUDED (-IncludeGenerated)' } else { 'excluded (use -IncludeGenerated to include)' }); counts below.")
    [void]$sb.AppendLine("- ``.txt`` treated like ``.md``. Files over $([int]($Result.MaxFileBytes / 1MB)) MB skipped and listed in KeywordDictionary.json ``skippedFiles``.")
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('## Documents and excluded counts per repo')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('| Repo | Indexed docs | _generated .md/.txt (excluded) | Adapter-mirror .md/.txt (excluded) |')
    [void]$sb.AppendLine('| --- | ---: | ---: | ---: |')
    foreach ($r in $Result.Repos.Keys) {
      $c = @($docs | Where-Object { $_.repo -eq $r }).Count
      [void]$sb.AppendLine("| $r | $c | $($Result.Tallies[$r].Generated) | $($Result.Tallies[$r].AdapterMirror) |")
    }
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('## Documents per facet and repo (a document counts once per facet)')
    [void]$sb.AppendLine('')
    $repoNames = @($Result.Repos.Keys)
    [void]$sb.AppendLine('| Facet | ' + ($repoNames -join ' | ') + ' | Total |')
    [void]$sb.AppendLine('| --- |' + (' ---: |' * ($repoNames.Count + 1)))
    foreach ($facet in $Result.Vocab.Facets) {
      $cells = foreach ($r in $repoNames) { @($docs | Where-Object { $_.repo -eq $r -and (@($_.keywords | Where-Object { $_.facet -eq $facet }).Count -gt 0) }).Count }
      $tot = ($cells | Measure-Object -Sum).Sum
      [void]$sb.AppendLine("| $facet | $($cells -join ' | ') | $tot |")
    }
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('## Top documents per facet (top 8 by raw hits, and top 8 by hits per KB)')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('Hits are summed over all keywords of the facet. Density = hits per KB, with the size floored at 2 KB so tiny files do not dominate.')
    foreach ($facet in $Result.Vocab.Facets) {
      $scored = [Collections.Generic.List[object]]::new()
      foreach ($doc in $docs) {
        $h = 0
        foreach ($k in $doc.keywords) { if ($k['facet'] -eq $facet) { $h += [int]$k['hits'] } }
        if ($h -gt 0) {
          $kb = [math]::Max([double]$doc.bytes, 2048.0) / 1024.0
          $scored.Add([pscustomobject]@{ Repo = $doc.repo; Path = $doc.path; Bytes = $doc.bytes; Hits = $h; Density = [math]::Round($h / $kb, 2) })
        }
      }
      [void]$sb.AppendLine(''); [void]$sb.AppendLine("### $facet ($($scored.Count) documents)")
      $byHits = @($scored | Sort-Object -Property @{Expression = 'Hits'; Descending = $true }, @{Expression = 'Repo'; Descending = $false }, @{Expression = 'Path'; Descending = $false } | Select-Object -First 8)
      $byDensity = @($scored | Sort-Object -Property @{Expression = 'Density'; Descending = $true }, @{Expression = 'Repo'; Descending = $false }, @{Expression = 'Path'; Descending = $false } | Select-Object -First 8)
      [void]$sb.AppendLine(''); [void]$sb.AppendLine('By raw hits:'); [void]$sb.AppendLine('')
      [void]$sb.AppendLine('| Path | Repo | Hits | KB | Hits/KB |'); [void]$sb.AppendLine('| --- | --- | ---: | ---: | ---: |')
      foreach ($t in $byHits) { [void]$sb.AppendLine("| ``$($t.Path)`` | $($t.Repo) | $($t.Hits) | $([math]::Round($t.Bytes / 1024.0, 1)) | $($t.Density) |") }
      [void]$sb.AppendLine(''); [void]$sb.AppendLine('By hits per KB:'); [void]$sb.AppendLine('')
      [void]$sb.AppendLine('| Path | Repo | Hits | KB | Hits/KB |'); [void]$sb.AppendLine('| --- | --- | ---: | ---: | ---: |')
      foreach ($t in $byDensity) { [void]$sb.AppendLine("| ``$($t.Path)`` | $($t.Repo) | $($t.Hits) | $([math]::Round($t.Bytes / 1024.0, 1)) | $($t.Density) |") }
    }
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('## Keyword document counts')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('| Facet | Keyword | Docs |'); [void]$sb.AppendLine('| --- | --- | ---: |')
    foreach ($r in ($rows | Sort-Object facet, @{Expression = 'documentCount'; Descending = $true }, keyword)) { [void]$sb.AppendLine("| $($r.facet) | $($r.keyword) | $($r.documentCount) |") }
    [IO.File]::WriteAllText((Join-Path $OutputDir 'Facets.md'), $sb.ToString(), $utf8)
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Wrote KeywordDictionary.json, InvertedIndex.csv, CandidateKeywords.csv and Facets.md to '$OutputDir'."
  }

  end {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message 'Leaving function'
  }
}
