function Invoke-KeywordDictionaryBuild {
  <#
  .SYNOPSIS
    Builds the documentation keyword dictionary from the configured repositories.
  .DESCRIPTION
    Scans every .md and .txt file under each repository root, matches the vocabulary
    (Keywords.json) at section level, finds each document's top TF-IDF terms and the frequent
    terms the vocabulary misses, and writes to the dictionary folder:

      KeywordDictionary.json  every document, its keyword hits per section, and top terms;
      InvertedIndex.csv       keyword -> facet, document count, document paths;
      CandidateKeywords.csv   frequent terms not covered by the vocabulary;
      Facets.md               a summary per repository and facet (carries a UTC timestamp).

    Pruned folders: .git, bin, obj, node_modules, SprintWorkSessionConversations,
    SprintWorkSessionMemorys, the rendered AI-adapter mirrors (.claude, .codex, .gemini, .agents,
    .github/skills, .github/agents) and, unless -IncludeGenerated, _generated. Files over
    -MaxFileBytes are skipped and listed. Files inside the dictionary folder are never indexed.
    The scan is read-only against the repositories; only the four files above are written.

    Locations resolve through Get-PVal:
      -DictionaryPath  else settings KeywordDictionary.Path (the folder must exist);
      -KeywordsPath    else settings KeywordDictionary.KeywordsPath, else the vocabulary shipped
                       with this module;
      -RepositoryRoot  else settings KeywordDictionary.RepositoryRoots.

    This replaces the standalone Build-KeywordDictionary.ps1 (KWD-01) and produces the same
    KeywordDictionary.json, InvertedIndex.csv and CandidateKeywords.csv for the same inputs.
  .PARAMETER DictionaryPath
    Fully qualified, existing folder that receives the four output files.
  .PARAMETER KeywordsPath
    Fully qualified path of the vocabulary file.
  .PARAMETER RepositoryRoot
    Map of repository name to fully qualified worktree root. Use [ordered]@{} to fix the order
    of documents in the output; an unordered map is sorted by name.
  .PARAMETER IncludeGenerated
    Index _generated folders too.
  .PARAMETER MaxFileBytes
    Skip files larger than this. Default 2 MB.
  .PARAMETER TopTermsPerDocument
    Top TF-IDF terms kept per document. Default 15.
  .PARAMETER CandidateCount
    Candidate keywords kept. Default 400.
  .OUTPUTS
    PSCustomObject (PSTypeName ATAP.KeywordDictionaryBuildResult): DictionaryPath, KeywordsPath,
    VocabularySha256, Documents, Keywords, Skipped, Candidates, Seconds.
  .EXAMPLE
    Invoke-KeywordDictionaryBuild
    Rebuilds the dictionary configured in the ATAP host settings.
  .EXAMPLE
    Invoke-KeywordDictionaryBuild -DictionaryPath D:\Temp\Kwd -RepositoryRoot ([ordered]@{ 'ATAP.Utilities' = 'C:\Dropbox\whertzing\GitHub\ATAP.Utilities' }) -WhatIf
  .NOTES
    Takes about two minutes for the five ATAP worktrees. Supports -WhatIf and -Confirm; with
    -WhatIf nothing is scanned or written.
  .LINK
    Get-KeywordDictionaryEntry
  #>
  [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium')]
  [OutputType([pscustomobject])]
  param(
    [string] $DictionaryPath,

    [string] $KeywordsPath,

    [Collections.IDictionary] $RepositoryRoot,

    [switch] $IncludeGenerated,

    [ValidateRange(1024, 1073741824)]
    [int] $MaxFileBytes = 2MB,

    [ValidateRange(1, 200)]
    [int] $TopTermsPerDocument = 15,

    [ValidateRange(1, 10000)]
    [int] $CandidateCount = 400
  )

  begin {
    $fn = 'Invoke-KeywordDictionaryBuild'
    $mn = 'ATAP.Utilities.BuildTooling.ContentSummary.PowerShell'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message 'Entering function'
    try {
      $locationParameters = @{}
      foreach ($name in 'DictionaryPath', 'KeywordsPath', 'RepositoryRoot') {
        if ($PSBoundParameters.ContainsKey($name)) { $locationParameters[$name] = $PSBoundParameters[$name] }
      }
      $location = Resolve-KeywordDictionaryLocation -BoundParameters $locationParameters -RequireDictionary -RequireRepositoryRoot
      $vocabulary = Import-KeywordDictionaryVocabulary -Path $location.KeywordsPath
    }
    catch {
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message $_.Exception.Message
      throw
    }
  }

  process {
    $target = "$($location.DictionaryPath) (KeywordDictionary.json, InvertedIndex.csv, CandidateKeywords.csv, Facets.md)"
    if (-not $PSCmdlet.ShouldProcess($target, "Rebuild the keyword dictionary from $($location.RepositoryRoot.Count) repositories")) { return }
    $sw = [Diagnostics.Stopwatch]::StartNew()
    try {
      $scanParameters = @{
        RepositoryRoot   = $location.RepositoryRoot
        OutputDir        = $location.DictionaryPath
        Vocabulary       = $vocabulary
        IncludeGenerated = [bool]$IncludeGenerated
        MaxFileBytes     = $MaxFileBytes
        TopN             = $TopTermsPerDocument
        CandidateCount   = $CandidateCount
      }
      $result = Invoke-KeywordDictionaryScan @scanParameters
      Write-KeywordDictionaryOutput -Result $result -OutputDir $location.DictionaryPath
    }
    catch {
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message "Keyword dictionary build failed: $($_.Exception.Message)"
      throw
    }
    $seconds = [int]$sw.Elapsed.TotalSeconds
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "Done: $($result.Docs.Count) documents, $($result.Skipped.Count) skipped, $seconds s"
    [pscustomobject][ordered]@{
      PSTypeName       = 'ATAP.KeywordDictionaryBuildResult'
      DictionaryPath   = $location.DictionaryPath
      KeywordsPath     = $location.KeywordsPath
      VocabularySha256 = $vocabulary.Sha256
      Documents        = $result.Docs.Count
      Keywords         = $vocabulary.Keywords.Count
      Skipped          = $result.Skipped.Count
      Candidates       = @($result.Candidates).Count
      Seconds          = $seconds
    }
  }

  end {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message 'Leaving function'
  }
}
