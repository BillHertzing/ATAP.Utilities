function Get-KeywordDictionarySection {
  <#
  .SYNOPSIS
    Splits a document into sections at Markdown headings and finds its title.
  .DESCRIPTION
    Returns the ordered sections (heading, 1-based line, start character offset). The first
    section is '(preamble)' at offset 0. Headings inside ``` or ~~~ fences are ignored. The title
    is the first level-1 heading; for a .txt file with none, the first non-blank line; otherwise
    the first heading of any level.
  .PARAMETER Text
    The document text.
  .PARAMETER Extension
    Lower-case file extension including the dot.
  .OUTPUTS
    PSCustomObject with Sections (array of Heading, Line, Start) and Title.
  #>
  [CmdletBinding()]
  param(
    [Parameter(Mandatory = $true)][AllowEmptyString()][string] $Text,
    [Parameter(Mandatory = $true)][string] $Extension
  )

  begin {
    $fn = 'Get-KeywordDictionarySection'
    $mn = 'ATAP.Utilities.BuildTooling.ContentSummary.PowerShell'
  }

  process {
    $sections = [Collections.Generic.List[object]]::new()
    $sections.Add([pscustomobject]@{ Heading = '(preamble)'; Line = 1; Start = 0 })
    $title = $null
    $offset = 0; $lineNo = 0; $inFence = $false
    foreach ($line in $Text.Split("`n")) {
      $lineNo++
      $trim = $line.TrimEnd("`r")
      if ($trim -match '^\s*(```|~~~)') { $inFence = -not $inFence }
      elseif (-not $inFence -and $trim -match '^(#{1,6})\s+(.+?)\s*#*\s*$') {
        $h = $Matches[2].Trim()
        if (-not $title -and $Matches[1].Length -eq 1) { $title = $h }
        $sections.Add([pscustomobject]@{ Heading = $h; Line = $lineNo; Start = $offset })
      }
      elseif ($Extension -eq '.txt' -and -not $title -and $trim.Trim()) { $title = $trim.Trim() }
      $offset += $line.Length + 1
    }
    if (-not $title -and $sections.Count -gt 1) { $title = $sections[1].Heading }
    [pscustomobject]@{ Sections = $sections.ToArray(); Title = $title }
  }

  end { }
}
