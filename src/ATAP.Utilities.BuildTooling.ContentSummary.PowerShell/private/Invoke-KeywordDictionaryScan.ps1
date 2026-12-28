function Invoke-KeywordDictionaryScan {
  <#
  .SYNOPSIS
    Scans the repositories and builds the in-memory keyword dictionary.
  .DESCRIPTION
    For every indexed document: SHA-256, title, per-keyword hits grouped by section (at most 25
    sections kept per keyword), and term counts. Then a TF-IDF pass picks each document's top
    terms (terms in more than a quarter of documents are ignored), and frequent terms that the
    vocabulary does not cover become candidate keywords. Files over MaxFileBytes are skipped and
    reported. Files inside OutputDir are never indexed. Read-only against the repositories.
  .PARAMETER RepositoryRoot
    Ordered map of repository name to fully qualified root.
  .PARAMETER OutputDir
    The dictionary folder; its own files are excluded from the scan.
  .PARAMETER Vocabulary
    Output of Import-KeywordDictionaryVocabulary.
  .PARAMETER IncludeGenerated
    Index _generated folders.
  .PARAMETER MaxFileBytes
    Files larger than this are skipped.
  .PARAMETER TopN
    Top TF-IDF terms kept per document.
  .PARAMETER CandidateCount
    Candidate keywords kept.
  .OUTPUTS
    PSCustomObject with Docs, Skipped, Tallies, Candidates, Vocab, Repos, IncludeGenerated, MaxFileBytes.
  #>
  [CmdletBinding()]
  param(
    [Parameter(Mandatory = $true)][Collections.Specialized.IOrderedDictionary] $RepositoryRoot,
    [Parameter(Mandatory = $true)][string] $OutputDir,
    [Parameter(Mandatory = $true)][object] $Vocabulary,
    [Parameter(Mandatory = $true)][bool] $IncludeGenerated,
    [Parameter(Mandatory = $true)][int] $MaxFileBytes,
    [Parameter(Mandatory = $true)][int] $TopN,
    [Parameter(Mandatory = $true)][int] $CandidateCount
  )

  begin {
    $fn = 'Invoke-KeywordDictionaryScan'
    $mn = 'ATAP.Utilities.BuildTooling.ContentSummary.PowerShell'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message 'Entering function'
  }

  process {
    $vocab = $Vocabulary
    $stop = Get-KeywordDictionaryStopWord
    $sha = [Security.Cryptography.SHA256]::Create()
    $docs = [Collections.Generic.List[object]]::new()
    $skipped = [Collections.Generic.List[object]]::new()
    $tallies = [ordered]@{}
    $termCounts = @{}
    $df = [Collections.Generic.Dictionary[string, int]]::new()
    $covered = [Collections.Generic.HashSet[string]]::new()
    $outputPrefix = $OutputDir.TrimEnd('\', '/') + [IO.Path]::DirectorySeparatorChar
    foreach ($k in $vocab.Keywords) { foreach ($p in ($k.Id -creplace '([a-z])([A-Z])', '$1 $2').ToLowerInvariant() -split '\s+') { [void]$covered.Add($p) } }

    try {
      foreach ($repo in $RepositoryRoot.Keys) {
        $root = $RepositoryRoot[$repo]
        $tally = @{ AdapterMirror = 0; Generated = 0 }
        $files = Get-KeywordDictionaryDocumentFile -Root $root -IncludeGenerated $IncludeGenerated -Tally $tally
        $tallies[$repo] = $tally
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "$repo : $($files.Count) candidate files"
        foreach ($f in ($files | Sort-Object { $_.Replace('\', '/') } -CaseSensitive)) {
          if ($f.StartsWith($outputPrefix, [StringComparison]::OrdinalIgnoreCase)) { continue }  # never index our own outputs
          $rel = $f.Substring($root.Length).TrimStart('\', '/').Replace('\', '/')
          $fi = [IO.FileInfo]::new($f)
          if ($fi.Length -gt $MaxFileBytes) { $skipped.Add([pscustomobject]@{ repo = $repo; path = $rel; bytes = $fi.Length; reason = 'OverSizeLimit' }); continue }
          try { $bytes = [IO.File]::ReadAllBytes($f) } catch { $skipped.Add([pscustomobject]@{ repo = $repo; path = $rel; bytes = $fi.Length; reason = "ReadError: $($_.Exception.Message)" }); continue }
          $hash = ([BitConverter]::ToString($sha.ComputeHash($bytes))).Replace('-', '')
          $text = [Text.Encoding]::UTF8.GetString($bytes)
          $ext = $fi.Extension.ToLowerInvariant()
          $parsed = Get-KeywordDictionarySection -Text $text -Extension $ext
          $starts = [int[]]($parsed.Sections | ForEach-Object { $_.Start })
          $kwOut = [Collections.Generic.List[object]]::new()
          foreach ($k in $vocab.Keywords) {
            $bySection = @{}
            $hits = 0
            try { $ms = $k.Regex.Matches($text) } catch { continue }
            foreach ($m in $ms) {
              $hits++
              $i = [Array]::BinarySearch($starts, $m.Index)
              if ($i -lt 0) { $i = (-bnot $i) - 1 }
              $bySection[$i] = 1 + [int]$bySection[$i]
              if ($hits -le 30) { foreach ($t in ($m.Value.ToLowerInvariant() -split '[^a-z0-9]+')) { if ($t.Length -ge 3) { [void]$covered.Add($t) } } }
            }
            if ($hits -gt 0) {
              $secList = foreach ($i in ($bySection.Keys | Sort-Object)) { [ordered]@{ heading = $parsed.Sections[$i].Heading; line = $parsed.Sections[$i].Line; hits = $bySection[$i] } }
              $kwOut.Add([ordered]@{ id = $k.Id; facet = $k.Facet; hits = $hits; sectionCount = $bySection.Count; sections = @($secList | Select-Object -First 25) })
            }
          }
          $idx = $docs.Count
          $tc = Get-KeywordDictionaryToken -Text $text -Stop $stop
          $termCounts[$idx] = $tc
          foreach ($t in $tc.Keys) { if ($df.ContainsKey($t)) { $df[$t]++ } else { $df[$t] = 1 } }
          $docs.Add([ordered]@{
              repo = $repo; path = $rel; bytes = $fi.Length; sha256 = $hash
              lastWriteUtc = $fi.LastWriteTimeUtc.ToString('yyyy-MM-ddTHH:mm:ssZ')
              title = $parsed.Title; keywords = $kwOut.ToArray(); topTerms = @()
            })
        }
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "$repo done; documents so far $($docs.Count)"
      }
    }
    finally {
      $sha.Dispose()
    }

    # TF-IDF pass
    $n = $docs.Count
    $maxDf = [math]::Max(5, [int]($n * 0.25))
    for ($d = 0; $d -lt $n; $d++) {
      $tc = $termCounts[$d]
      $scored = foreach ($t in $tc.Keys) {
        $f = [int]$df[$t]
        if ($f -gt $maxDf) { continue }
        [pscustomobject]@{ T = $t; S = (1 + [math]::Log($tc[$t])) * [math]::Log($n / $f) }
      }
      $docs[$d].topTerms = @($scored | Sort-Object -Property @{Expression = 'S'; Descending = $true }, @{Expression = 'T'; Descending = $false } | Select-Object -First $TopN | ForEach-Object { $_.T })
    }

    # Candidate keywords: frequent terms not covered by the vocabulary
    $candTop = @()
    if ($n -gt 0) {
      $candMax = [math]::Max(20, [int]($n * 0.10))
      $cand = foreach ($t in $df.Keys) {
        if ($df[$t] -lt 8 -or $df[$t] -gt $candMax -or $covered.Contains($t)) { continue }
        $total = 0; foreach ($d in 0..($n - 1)) { if ($termCounts[$d].ContainsKey($t)) { $total += $termCounts[$d][$t] } }
        [pscustomobject]@{ term = $t; docCount = $df[$t]; totalCount = $total }
      }
      $candTop = @($cand | Sort-Object -Property @{Expression = 'docCount'; Descending = $true }, @{Expression = 'term'; Descending = $false } | Select-Object -First $CandidateCount)
    }

    [pscustomobject]@{ Docs = $docs.ToArray(); Skipped = $skipped.ToArray(); Tallies = $tallies; Candidates = $candTop; Vocab = $vocab; Repos = $RepositoryRoot; IncludeGenerated = $IncludeGenerated; MaxFileBytes = $MaxFileBytes }
  }

  end {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message 'Leaving function'
  }
}
