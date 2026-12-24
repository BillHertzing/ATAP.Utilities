function Get-SprintStaleReference {
  <#
  .SYNOPSIS
  Finds and classifies sprint-worktree references in configuration files.

  .DESCRIPTION
  Read-only scan shared by Test-SprintEndBoundaryState and the SprintEnd dry run.

  .PARAMETER SearchRoots
  Folders to search.

  .PARAMETER RetainedWorktreePaths
  Sprint worktrees whose root _generated/ is kept. A finding under it is
  classified RetainedGeneratedArtifact.
  #>
  [CmdletBinding()]
  [OutputType([PSCustomObject])]
  param(
    [string[]]$SearchRoots,
    [string[]]$RetainedWorktreePaths = @()
  )
    $staleReferences = [System.Collections.Generic.List[object]]::new()
    # Only a worktree's root _generated/ is retained: that is the tree the
    # GeneratedArtifacts gate checks against the archive.
    $retainedRoots = @($RetainedWorktreePaths | ForEach-Object {
        [IO.Path]::GetFullPath((Join-Path $_ '_generated')) + [IO.Path]::DirectorySeparatorChar
      })
    $extensions = @('*.code-workspace', '*.json', '*.jsonc', '*.toml')
    $alwaysSkipPathPattern = '[\\/]\.git[\\/]'
    # Task 16.91.d (SC-0470, R-38): _generated is no longer exempt as historical
    # evidence. A stale sprint reference inside a search root's _generated is a
    # GeneratedArtifact finding that fails the gate; durable evidence belongs in
    # InformationForTheFuture. The test is relative to the search root so a root
    # that itself lives under a _generated folder is not misclassified.
    $historicalEvidencePathPattern = '(?i)[\\/](?:SprintHistory|SprintRetrospective|Archived|Samples?)[\\/]'
    $generatedArtifactPathPattern = '(?i)(?:^|[\\/])_generated[\\/]'
    $committedTaskEvidencePathPattern = '(?i)[\\/]SolutionDocumentation[\\/][^\\/]*-Task-\d+(?:\.\d+)*\.(?:before|after)\.summary\.json$'
    $planningInputPathPattern = '(?i)[\\/]_Planning(?:-wt-\d+-Sprint-\d{4}-work-items)?[\\/](?:InformationForTheFuture[\\/]|Research[\\/]OrganizationalModel[\\/]SeedData[\\/]).*\.json$'
    $generatedBuildMetadataPathPattern = '(?i)[\\/]obj[\\/](?:[^\\/]+[\\/])*(?:project\.assets\.json|[^\\/]+\.csproj\.nuget\.dgspec\.json|[^\\/]+\.sourcelink\.json)$'
    $activeConfigurationPathPattern = '(?i)(?:[\\/](?:\.mcp\.json|settings\.json|settings\.jsonc)$|[\\/](?:\.codex|\.claude|\.vscode)[\\/]|\.code-workspace$)'
    foreach ($searchRoot in $SearchRoots) {
      if (-not (Test-Path -LiteralPath $searchRoot -PathType Container)) { continue }
      foreach ($extension in $extensions) {
        foreach ($file in @(Get-ChildItem -LiteralPath $searchRoot -Filter $extension -File -Recurse -ErrorAction SilentlyContinue)) {
          if ($file.FullName -match $alwaysSkipPathPattern) { continue }
          $searchRelativePath = [IO.Path]::GetRelativePath($searchRoot, $file.FullName)
          $fileFullPath = [IO.Path]::GetFullPath($file.FullName)
          $classification = if (@($retainedRoots | Where-Object { $fileFullPath.StartsWith($_, [StringComparison]::OrdinalIgnoreCase) }).Count -gt 0) {
            'RetainedGeneratedArtifact'
          } elseif ($searchRelativePath -match $generatedArtifactPathPattern) {
            'GeneratedArtifact'
          } elseif (
            $file.FullName -match $historicalEvidencePathPattern -or
            $file.FullName -match $committedTaskEvidencePathPattern -or (
              ($file.FullName -match $planningInputPathPattern -or
                $file.FullName -match $generatedBuildMetadataPathPattern) -and
              $file.FullName -notmatch $activeConfigurationPathPattern
            )
          ) {
            'HistoricalEvidence'
          } else {
            'LiveConfiguration'
          }
          $referenceMatches = Select-String -LiteralPath $file.FullName `
            -Pattern '-wt-\d+-Sprint-\d{4}-work-items' -AllMatches -ErrorAction SilentlyContinue
          foreach ($match in $referenceMatches) {
            $lineText = $match.Line.Trim()
            $textTruncated = $lineText.Length -gt 512
            $referenceTokens = @($match.Matches | ForEach-Object { $_.Value } | Select-Object -Unique)
            [void]$staleReferences.Add([PSCustomObject]@{
                Path = $file.FullName
                LineNumber = $match.LineNumber
                Text = if ($textTruncated) { $lineText.Substring(0, 512) } else { $lineText }
                TextTruncated = $textTruncated
                MatchedReferenceTokens = $referenceTokens
                Classification = $classification
              })
          }
        }
      }
    }

    return $staleReferences.ToArray()
}
