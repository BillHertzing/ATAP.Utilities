function Update-ScopeCreepIdea {
  <#
  .SYNOPSIS
    Amend one existing scope-creep item in ScopeCreep-Inbox.md.
  .DESCRIPTION
    Changes the title, repo, context, size or tags of an item, or adds, replaces or removes
    text in its description. Every change adds an Amended line to the item with the time, the
    person and the previous text. Everything outside the item keeps its exact bytes.

    Items with Status Inbox or Deferred accept every change. Items with any other status have
    been decided, so they accept -AddText only.

    The ID, SuggestedBy, SuggestedDate and Status cannot be changed here. Status belongs to
    Complete-PlanningSession. ScopeCreep-Adopted.md and ScopeCreep-Deferred.md are decision
    logs and are never edited.

    The function never prompts. Removed text stays in the Amended record, so do not rely on
    this function to erase a secret.
  .PARAMETER Id
    The item to amend, for example SC-0294.
  .PARAMETER AmendedBy
    Name or handle of the person making the amendment. Required.
  .PARAMETER Reason
    Optional short reason, recorded with the amendment.
  .PARAMETER Title
    New title.
  .PARAMETER Repo
    New primary repository.
  .PARAMETER Context
    New feature area, plugin or layer.
  .PARAMETER InitialSize
    New rough effort: XS, S, M, L, or XL.
  .PARAMETER Tags
    New comma-separated PascalCase tags from Tags-Taxonomy.md. Pass '' to remove the tags.
  .PARAMETER AddText
    Text to add at the end of the description. Can be multi-line.
  .PARAMETER ReplaceText
    Existing description text to replace. It must occur exactly once. Requires -NewText.
  .PARAMETER NewText
    The text that takes the place of -ReplaceText.
  .PARAMETER RemoveText
    Existing description text to remove. It must occur exactly once.
  .PARAMETER GitCommit
    Commits ScopeCreep-Inbox.md, and no other file, with a structured message. Refused when
    the file already has uncommitted changes.
  .PARAMETER PlanningRoot
    Explicit _Planning worktree root to target. Overrides automatic worktree resolution,
    as in Add-ScopeCreepIdea.
  .OUTPUTS
    PSCustomObject describing the amended item. Updated is false when nothing was written.
  .EXAMPLE
    Update-ScopeCreepIdea -Id SC-0294 -AmendedBy Bill -AddText 'Also cover deferred items.'
  .EXAMPLE
    Update-ScopeCreepIdea -Id SC-0294 -AmendedBy Bill -ReplaceText 'two days' -NewText 'four days' -Reason 'New estimate'
  .EXAMPLE
    Update-ScopeCreepIdea -Id SC-0294 -AmendedBy Bill -RemoveText 'It also affects the installer.' -WhatIf
  .NOTES
    AI assisted using Powershell.instructions.md as guidelines
  .LINK
    Add-ScopeCreepIdea
  #>
  [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium', PositionalBinding = $false)]
  [OutputType([pscustomobject])]
  param(
    [Parameter(Position = 0)]
    [string]$Id,

    [string]$AmendedBy,

    [string]$Reason,

    [string]$Title,

    [ValidateSet('AceCommander', 'ATAP.Utilities', 'SharedVSCode', '_Planning', 'Cross-Repo')]
    [string]$Repo,

    [string]$Context,

    [ValidateSet('XS', 'S', 'M', 'L', 'XL')]
    [string]$InitialSize,

    [AllowEmptyString()]
    [string[]]$Tags,

    [string]$AddText,

    [string]$ReplaceText,

    [string]$NewText,

    [string]$RemoveText,

    [switch]$GitCommit,

    [string]$PlanningRoot
  )

  begin {
    $fn = $MyInvocation.MyCommand.Name
    $mn = 'ATAP.Utilities.BuildTooling.PlanningSession.PowerShell'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Entering function $fn"
    Set-StrictMode -Version Latest

    # Dependency fallbacks for direct source execution. Normal module import loads these.
    if (-not (Get-Command -Name 'Resolve-PlanningWorktreeRoot' -ErrorAction SilentlyContinue)) {
      Import-Module ATAP.Utilities.BuildTooling.GitWorktree.PowerShell -MinimumVersion 0.1.3 -ErrorAction Stop
    }
    foreach ($helper in @('Test-ByteArrayEqual', 'Save-FileIfUnchanged', 'Enter-ScopeCreepLock', 'Get-ScopeCreepItemLayout')) {
      if (-not (Get-Command -Name $helper -ErrorAction SilentlyContinue)) {
        . (Join-Path -Path $PSScriptRoot -ChildPath "..\private\$helper.ps1")
      }
    }

    function Get-SingleField {
      param($Layout, [string]$Name, [switch]$Optional)

      $fieldMatches = @($Layout.Fields | Where-Object { $_.Name -ceq $Name })
      if ($fieldMatches.Count -eq 1) { return $fieldMatches[0] }
      if ($fieldMatches.Count -eq 0 -and $Optional) { return $null }
      throw "$scId has $($fieldMatches.Count) '$Name' fields; expected one. Nothing was changed."
    }

    # The line ending in use just before a position.
    function Get-NewLineAt {
      param([string]$Text, [int]$Position)

      $index = if ($Position -gt 0) { $Text.LastIndexOf("`n", $Position - 1) } else { -1 }
      if ($index -gt 0 -and $Text[$index - 1] -eq "`r") { return "`r`n" }
      return "`n"
    }

    # An edit that inserts whole lines after the line that contains Position.
    function Get-LineInsertion {
      param([string]$Text, [int]$Position, [string[]]$Lines)

      $lineEnd = $Text.IndexOf("`n", $Position)
      if ($lineEnd -lt 0) {
        $newLine = Get-NewLineAt -Text $Text -Position $Text.Length
        return [pscustomobject]@{ Start = $Text.Length; Length = 0; Text = $newLine + ($Lines -join $newLine) }
      }
      $newLine = Get-NewLineAt -Text $Text -Position ($lineEnd + 1)
      return [pscustomobject]@{ Start = $lineEnd + 1; Length = 0; Text = ($Lines -join $newLine) + $newLine }
    }

    # The description as a person reads it, with a map back to file offsets.
    function Get-DescriptionView {
      param([string]$Text, $Field)

      $builder = [System.Text.StringBuilder]::new()
      $map = [System.Collections.Generic.List[int]]::new()
      $position = $Field.Start
      while ($position -lt $Field.End) {
        $newLineIndex = $Text.IndexOf("`n", $position)
        $isLast = $newLineIndex -lt 0 -or $newLineIndex -ge $Field.End
        $visibleEnd = if ($isLast) { $Field.End } else { $newLineIndex }
        if (-not $isLast -and $visibleEnd -gt $position -and $Text[$visibleEnd - 1] -eq "`r") { $visibleEnd-- }

        $line = $Text.Substring($position, $visibleEnd - $position)
        $isFirst = $position -eq $Field.Start
        $skip = if ($isFirst) {
          [regex]::Match($line, '^- \*\*Description\*\*:[ \t]*(?:[>|][+-]?[ \t]*$)?').Length
        } else {
          [regex]::Match($line, '^ {0,2}').Length
        }

        if (-not $isFirst -or $skip -lt $line.Length) {
          for ($i = $skip; $i -lt $line.Length; $i++) {
            [void]$builder.Append($line[$i])
            $map.Add($position + $i)
          }
          if (-not $isLast) {
            [void]$builder.Append("`n")
            $map.Add($visibleEnd)
          }
        }
        if ($isLast) { break }
        $position = $newLineIndex + 1
      }
      return [pscustomobject]@{ Text = $builder.ToString(); Map = $map }
    }

    # Find text that must occur exactly once. A copy taken with its two-space indent also matches.
    function Find-UniqueText {
      param([string]$Haystack, [string]$Needle, [string]$ParameterName)

      foreach ($candidate in @($Needle, [regex]::Replace($Needle, '(?m)^  ', '')) | Select-Object -Unique) {
        $positions = [System.Collections.Generic.List[int]]::new()
        $index = $Haystack.IndexOf($candidate, [System.StringComparison]::Ordinal)
        while ($index -ge 0) {
          $positions.Add($index)
          if ($index + 1 -ge $Haystack.Length) { break }
          $index = $Haystack.IndexOf($candidate, $index + 1, [System.StringComparison]::Ordinal)
        }
        if ($positions.Count -eq 1) { return [pscustomobject]@{ Index = $positions[0]; Text = $candidate } }
        if ($positions.Count -gt 1) {
          throw "The -$ParameterName text occurs $($positions.Count) times in the description of $scId. Use a longer passage. Nothing was changed."
        }
      }
      throw "The -$ParameterName text was not found in the description of $scId. Nothing was changed."
    }

    function ConvertTo-QuotedLine {
      param([string]$Text)

      foreach ($line in ($Text -replace "`r`n?", "`n") -split "`n") {
        # Planning-session parsers look for '- **Field**', so do not repeat that form.
        # Comment markers are broken up too, because an unpaired one hides the items after it.
        "  > $($line.Replace('- **', '- \*\*').Replace('<!--', '<\!--').Replace('-->', '--\>'))".TrimEnd()
      }
    }

    # True when a comment marker in the item could hide text that follows it.
    function Test-UnpairedComment {
      param([string]$Text)
      return [regex]::Replace($Text, '(?s)<!--.*?-->', '') -match '<!--|-->'
    }

    # --- Check the request before touching any file -----------------------------------
    if ($Id -notmatch '^\s*SC-(\d{4}|[A-Za-z]+-\d{3})\s*$') {
      throw "-Id is required and must look like SC-0294. Received: '$Id'."
    }
    $scId = $Id.Trim().ToUpperInvariant()

    $fieldChanges = [ordered]@{}
    foreach ($name in @('Title', 'Repo', 'Context', 'InitialSize')) {
      if ($PSBoundParameters.ContainsKey($name)) { $fieldChanges[$name] = ([string]$PSBoundParameters[$name]).Trim() }
    }
    if ($PSBoundParameters.ContainsKey('Tags')) {
      $fieldChanges['Tags'] = (@($Tags) | Where-Object { $_ } | ForEach-Object { $_.Trim() } | Where-Object { $_ }) -join ','
    }

    $singleLineValues = [ordered]@{ AmendedBy = ([string]$AmendedBy).Trim(); Reason = ([string]$Reason).Trim() }
    foreach ($name in $fieldChanges.Keys) { $singleLineValues[$name] = $fieldChanges[$name] }
    foreach ($name in $singleLineValues.Keys) {
      $value = $singleLineValues[$name]
      if (-not $value -and $name -notin @('Reason', 'Tags')) { throw "-$name is required and cannot be blank." }
      if ($value -match '[\r\n]') { throw "-$name must be a single line." }
      if ($value.Contains('- **')) { throw "-$name cannot contain '- **', which marks a field." }
      if ($value -match '<!--|-->') { throw "-$name cannot contain '<!--' or '-->', which can hide other items." }
    }

    $textOperations = @(@('AddText', 'ReplaceText', 'RemoveText') | Where-Object { $PSBoundParameters.ContainsKey($_) })
    if ($textOperations.Count -gt 1) { throw 'Use only one of -AddText, -ReplaceText and -RemoveText in a call.' }
    if ($PSBoundParameters.ContainsKey('NewText') -ne $PSBoundParameters.ContainsKey('ReplaceText')) {
      throw '-ReplaceText and -NewText must be used together.'
    }
    $texts = @{}
    foreach ($name in @($textOperations) + @('NewText')) {
      if (-not $PSBoundParameters.ContainsKey($name)) { continue }
      $texts[$name] = ([string]$PSBoundParameters[$name] -replace "`r`n?", "`n").Trim("`n")
      if ([string]::IsNullOrWhiteSpace($texts[$name])) { throw "-$name cannot be blank." }
      if ($name -in @('AddText', 'NewText') -and $texts[$name] -match '<!--|-->') {
        throw "-$name cannot contain '<!--' or '-->', which can hide other items."
      }
    }
    if ($fieldChanges.Count -eq 0 -and $textOperations.Count -eq 0) {
      throw 'Nothing to change. Use a field parameter, -AddText, -ReplaceText with -NewText, or -RemoveText.'
    }
  }

  process {
    # --- Resolve and read the inbox ---------------------------------------------------
    $contextPaths = @()
    try {
      $contextPaths += (Get-Location).Path
    } catch {
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Could not read current location for sprint-context detection: $($_.Exception.Message)"
    }
    $reposParent = $PSScriptRoot
    if ($PSScriptRoot) {
      $contextPaths += $PSScriptRoot
      for ($level = 0; $level -lt 4 -and $reposParent; $level++) { $reposParent = Split-Path -Path $reposParent -Parent }
    }

    # Taken before the folder search, which passes over a folder whose inbox is being saved. Held
    # until the save, and the commit if there is one, are confirmed.
    $lock = Enter-ScopeCreepLock
    try {
      $resolution = Resolve-PlanningWorktreeRoot -PlanningRoot $PlanningRoot -ContextPath $contextPaths -ReposParent $reposParent
      $targetRoot = $resolution.PlanningRoot
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "ScopeCreep target _Planning worktree: $targetRoot (method=$($resolution.Method), sprint=$($resolution.IsSprint))"

      $inboxPath = Join-Path -Path $targetRoot -ChildPath 'ScopeCreepManagement' -AdditionalChildPath 'ScopeCreep-Inbox.md'
      $inboxPath = $PSCmdlet.GetUnresolvedProviderPathFromPSPath($inboxPath)
      if (-not (Test-Path -LiteralPath $inboxPath -PathType Leaf)) { throw "ScopeCreep-Inbox.md not found at: $inboxPath" }
      $originalBytes = [System.IO.File]::ReadAllBytes($inboxPath)
      # Strict decoding keeps a byte-order mark as a character and rejects invalid bytes, so
      # encoding the text again always gives back the same bytes.
      $encoding = [System.Text.UTF8Encoding]::new($false, $true)
      try {
        $original = $encoding.GetString($originalBytes)
      } catch {
        throw "'$inboxPath' is not valid UTF-8. Nothing was changed. $($_.Exception.Message)"
      }

      $relativeInbox = 'ScopeCreepManagement/ScopeCreep-Inbox.md'
      if ($GitCommit) {
        $gitStatus = git -C $targetRoot status --porcelain -- $relativeInbox 2>&1
        if ($LASTEXITCODE -ne 0) { throw "git status failed, so -GitCommit cannot be used. Nothing was changed. $gitStatus" }
        if ($gitStatus) {
          throw 'ScopeCreep-Inbox.md already has uncommitted changes, and -GitCommit would commit them too. Nothing was changed. Commit them first or omit -GitCommit.'
        }
      }

      # --- Build the edits --------------------------------------------------------------
      $layout = Get-ScopeCreepItemLayout -Text $original -ItemId $scId
      $statusField = Get-SingleField -Layout $layout -Name 'Status'
      $status = $statusField.Value
      $isOpen = $status -in @('Inbox', 'Deferred')
      if (-not $isOpen -and ($fieldChanges.Count -gt 0 -or $textOperations -notcontains 'AddText')) {
        throw "$scId has Status '$status'. A decided item keeps its recorded text; use -AddText alone to add a correction. Nothing was changed."
      }

      $timestamp = Get-Date -Format 'yyyy-MM-dd HH:mm'
      $author = $singleLineValues['AmendedBy']
      $edits = [System.Collections.Generic.List[object]]::new()
      $changes = [System.Collections.Generic.List[string]]::new()
      $history = [System.Collections.Generic.List[string]]::new()
      $changedNames = [System.Collections.Generic.List[string]]::new()
      $expectedNames = [System.Collections.Generic.List[string]]::new()
      foreach ($field in $layout.Fields) { $expectedNames.Add($field.Name) }

      foreach ($name in $fieldChanges.Keys) {
        $value = $fieldChanges[$name]
        $field = Get-SingleField -Layout $layout -Name $name -Optional:($name -eq 'Tags')

        if (-not $field) {
          if (-not $value) { continue }
          $sizeField = Get-SingleField -Layout $layout -Name 'InitialSize'
          $edits.Add((Get-LineInsertion -Text $original -Position $sizeField.End -Lines @("- **Tags**: $value")))
          $expectedNames.Add('Tags')
          $changes.Add('added Tags')
          continue
        }
        if ($field.Value.Replace('\_', '_') -ceq $value.Replace('\_', '_')) { continue }

        if ($value) {
          $edits.Add([pscustomobject]@{ Start = $field.ValueStart; Length = $field.End - $field.ValueStart; Text = " $value" })
          $changes.Add("changed $name")
        } else {
          $lineEnd = $original.IndexOf("`n", $field.End)
          $removeEnd = if ($lineEnd -lt 0) { $original.Length } else { $lineEnd + 1 }
          $edits.Add([pscustomobject]@{ Start = $field.Start; Length = $removeEnd - $field.Start; Text = '' })
          [void]$expectedNames.Remove($name)
          $changes.Add("removed $name")
        }
        $changedNames.Add($name)
        foreach ($line in ConvertTo-QuotedLine -Text "$name was: $($field.Value)") { $history.Add($line) }
      }

      $descriptionField = Get-SingleField -Layout $layout -Name 'Description' -Optional:($textOperations.Count -eq 0)
      if ($texts.ContainsKey('AddText')) {
        $lines = @('', "  Added $timestamp by ${author}:") +
          @($texts['AddText'] -split "`n" | ForEach-Object { if ($_.Trim()) { "  $_" } else { '' } })
        $edits.Add((Get-LineInsertion -Text $original -Position $descriptionField.End -Lines $lines))
        $changes.Add('added description text')
      } elseif ($textOperations.Count -eq 1) {
        $operation = $textOperations[0]
        $view = Get-DescriptionView -Text $original -Field $descriptionField
        $hit = Find-UniqueText -Haystack $view.Text -Needle $texts[$operation] -ParameterName $operation
        $hitEnd = $hit.Index + $hit.Text.Length
        $rawStart = $view.Map[$hit.Index]
        $rawEnd = $view.Map[$hitEnd - 1] + 1

        if ($operation -eq 'ReplaceText') {
          if ($hit.Text -cne $texts['NewText']) {
            # Use the ending of the line being changed, or of the line before it at the end of the file.
            $ownLineEnd = $original.IndexOf("`n", $rawStart)
            $newLine = Get-NewLineAt -Text $original -Position $(if ($ownLineEnd -lt 0) { $original.Length } else { $ownLineEnd + 1 })
            $newLines = @($texts['NewText'] -split "`n")
            for ($i = 1; $i -lt $newLines.Count; $i++) {
              $newLines[$i] = if ($newLines[$i].Trim()) { "  $($newLines[$i])" } else { '' }
            }
            $edits.Add([pscustomobject]@{ Start = $rawStart; Length = $rawEnd - $rawStart; Text = $newLines -join $newLine })
            $changes.Add('replaced description text')
            $history.Add('  > Replaced description text:')
            foreach ($line in ConvertTo-QuotedLine -Text $hit.Text) { $history.Add($line) }
          }
        } else {
          if ([string]::IsNullOrWhiteSpace($view.Text.Remove($hit.Index, $hit.Text.Length))) {
            throw "Removing that text would leave $scId without a description. Use -ReplaceText with -NewText. Nothing was changed."
          }
          # When nothing else is on the affected lines, remove the lines and not just their text.
          $rawLineStart = $original.LastIndexOf("`n", $rawStart) + 1
          $rawLineEnd = $original.IndexOf("`n", $rawEnd)
          $rawLineEnd = if ($rawLineEnd -lt 0) { $original.Length } else { $rawLineEnd + 1 }
          if ($rawLineStart -gt $descriptionField.Start -and
            [string]::IsNullOrWhiteSpace($original.Substring($rawLineStart, $rawStart - $rawLineStart)) -and
            [string]::IsNullOrWhiteSpace($original.Substring($rawEnd, $rawLineEnd - $rawEnd))) {
            $rawStart = $rawLineStart
            $rawEnd = $rawLineEnd
          }
          $edits.Add([pscustomobject]@{ Start = $rawStart; Length = $rawEnd - $rawStart; Text = '' })
          $changes.Add('removed description text')
          $history.Add('  > Removed description text:')
          foreach ($line in ConvertTo-QuotedLine -Text $hit.Text) { $history.Add($line) }
        }
      }

      $logName = if ($status -like 'Adopted*') { 'ScopeCreep-Adopted.md' } elseif ($status -eq 'Deferred') { 'ScopeCreep-Deferred.md' } else { $null }
      $result = [pscustomobject]@{
        ScopeCreepId   = $scId
        Updated        = $false
        Changes        = @($changes)
        Status         = $status
        InboxPath      = $inboxPath
        PlanningRoot   = $targetRoot
        ResolvedVia    = $resolution.Method
        IsSprintTarget = $resolution.IsSprint
        GitCommitted   = $false
        Note           = $(if ($logName) { "$logName records the decision as it was made and was not edited." } else { '' })
      }

      if ($edits.Count -eq 0) {
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "$scId already has the requested values; nothing was written."
        return $result
      }

      # --- Record the amendment, newest last, before the Description ---------------------
      $summary = "- **Amended**: $timestamp by $author; $($changes -join ', ')"
      if ($singleLineValues['Reason']) { $summary += "; reason: $($singleLineValues['Reason'])" }
      $previousAmendments = @($layout.Fields | Where-Object { $_.Name -ceq 'Amended' })
      $anchor = if ($previousAmendments.Count -gt 0) {
        $previousAmendments[-1]
      } elseif ($descriptionField -and $descriptionField.Start -gt $statusField.Start) {
        @($layout.Fields | Where-Object { $_.Start -lt $descriptionField.Start })[-1]
      } else {
        $statusField
      }
      # Tags may be the anchor and be removed in the same call; the insertion follows its line either way.
      $edits.Add((Get-LineInsertion -Text $original -Position $anchor.End -Lines (@($summary) + @($history))))
      $expectedNames.Add('Amended')

      $updated = $original
      foreach ($edit in @($edits | Sort-Object -Property Start, Length -Descending -Stable)) {
        $updated = $updated.Remove($edit.Start, $edit.Length).Insert($edit.Start, $edit.Text)
      }

      # --- Read the result back and prove that only the intended parts changed -----------
      $headingPattern = '(?m)^#{1,2}\s+[^\r\n]*'
      $headingsBefore = @([regex]::Matches($original, $headingPattern).Value) -join "`n"
      $headingsAfter = @([regex]::Matches($updated, $headingPattern).Value) -join "`n"
      if ($headingsBefore -cne $headingsAfter) {
        throw "The new text would add, change or remove a heading in ScopeCreep-Inbox.md. Nothing was changed."
      }
      $check = Get-ScopeCreepItemLayout -Text $updated -ItemId $scId
      $sameOutside = [string]::Equals($original.Substring(0, $layout.Start), $updated.Substring(0, $check.Start), [System.StringComparison]::Ordinal) -and
        [string]::Equals($original.Substring($layout.End), $updated.Substring($check.End), [System.StringComparison]::Ordinal)
      if (-not $sameOutside) { throw "Internal check failed: text outside $scId would change. Nothing was changed." }

      $namesAfter = @($check.Fields | ForEach-Object { $_.Name } | Sort-Object -CaseSensitive) -join "`n"
      if ((@($expectedNames | Sort-Object -CaseSensitive) -join "`n") -cne $namesAfter) {
        throw "The new text would add or remove a field in $scId. Nothing was changed."
      }
      $keptBefore = @($layout.Fields | Where-Object { $_.Name -notin (@($changedNames) + @('Description')) } | ForEach-Object { $_.Raw })
      $rawAfter = @($check.Fields | ForEach-Object { $_.Raw })
      if (@($keptBefore | Where-Object { $rawAfter -cnotcontains $_ }).Count -gt 0) {
        throw "Internal check failed: another field of $scId would change. Nothing was changed."
      }
      # Start-PlanningSession and Complete-PlanningSession take the first text that looks like a
      # field, indented or not. It must be the real field, or no text at all when there is none.
      foreach ($name in @('Title', 'SuggestedBy', 'SuggestedDate', 'Repo', 'Context', 'InitialSize', 'Tags', 'DeferredReason', 'Status', 'Description')) {
        $lineStart = if ($name -in @('Status', 'Description')) { '' } else { '(?m)^\s*' }
        $looksLikeField = [regex]::new("$lineStart(?<Field>- \*\*$name\*\*)")
        $before = $looksLikeField.Match($layout.RawItem)
        $after = $looksLikeField.Match($check.RawItem)
        $wasRight = -not $before.Success -or $layout.Fields.Start -contains ($layout.Start + $before.Groups['Field'].Index)
        $isRight = -not $after.Success -or $check.Fields.Start -contains ($check.Start + $after.Groups['Field'].Index)
        if ($wasRight -and -not $isRight) {
          throw "The description would contain '- **$name**' where the planning-session tools would read it as the item's $name. Leave out the '- ' or the asterisks. Nothing was changed."
        }
      }
      if ((Test-UnpairedComment -Text $check.RawItem) -and -not (Test-UnpairedComment -Text $layout.RawItem)) {
        throw "The change would leave a comment marker without its partner, which can hide other items. Nothing was changed."
      }
      $updatedBytes = $encoding.GetBytes($updated)
      if (-not $PSCmdlet.ShouldProcess($inboxPath, "Amend ${scId}: $($changes -join ', ')")) { return $result }

      try {
        Save-FileIfUnchanged -Path $inboxPath -ExpectedBytes $originalBytes -NewBytes $updatedBytes
      } catch {
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message "$scId was not amended. $($_.Exception.Message)"
        throw
      }
      $result.Updated = $true
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "Amended ${scId}: $($changes -join ', ')"

      if ($GitCommit -and $PSCmdlet.ShouldProcess($targetRoot, "Commit the amendment of $scId")) {
        # Naming the path commits this file only, whatever else is staged.
        $gitOutput = git -C $targetRoot commit -m "chore(inbox): amend $scId - $($changes -join ', ')" -- $relativeInbox 2>&1
        if ($LASTEXITCODE -ne 0) {
          $message = "$scId was amended and saved, but git commit failed with exit code $LASTEXITCODE. $gitOutput"
          Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message $message
          throw $message
        }
        $result.GitCommitted = $true
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message 'Committed scope-creep amendment to git.'
      }

      return $result
    } finally {
      $lock.ReleaseMutex()
      $lock.Dispose()
    }
  }

  end {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Leaving function $fn in module $mn"
  }
}
