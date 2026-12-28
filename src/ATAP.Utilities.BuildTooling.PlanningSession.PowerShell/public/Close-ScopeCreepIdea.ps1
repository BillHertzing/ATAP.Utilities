function Close-ScopeCreepIdea {
  <#
  .SYNOPSIS
    Mark one finished scope-creep item in ScopeCreep-Inbox.md as Completed.
  .DESCRIPTION
    Changes the Status of the item from Inbox to Completed and adds an Amended line with the
    time, the person, the previous Status and the reason. The rest of the file keeps its exact
    bytes. The item stays in the inbox file.

    Only an item with Status Inbox can be closed. An item that is Completed already is left as
    it is. Any other Status is a decision of a planning session and is refused.

    The function never prompts, and it edits no other file. A triage file that lists the open
    items must be updated separately.
  .PARAMETER Id
    The item to close, for example SC-0294.
  .PARAMETER ClosedBy
    Name or handle of the person who decided that the item is finished. Required.
  .PARAMETER Reason
    Why the item is finished, in one line. Required.
  .PARAMETER PlanningRoot
    Explicit _Planning worktree root to target. Overrides automatic worktree resolution,
    as in Add-ScopeCreepIdea.
  .OUTPUTS
    PSCustomObject describing the item. Updated is false when nothing was written.
  .EXAMPLE
    Close-ScopeCreepIdea -Id SC-0294 -ClosedBy Bill -Reason 'Released with version 0.1.5.'
  .EXAMPLE
    Close-ScopeCreepIdea -Id SC-0294 -ClosedBy Bill -Reason 'Released with version 0.1.5.' -WhatIf
  .NOTES
    AI assisted using Powershell.instructions.md as guidelines
  .LINK
    Update-ScopeCreepIdea
  #>
  [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium', PositionalBinding = $false)]
  [OutputType([pscustomobject])]
  param(
    [Parameter(Position = 0)]
    [string]$Id,

    [string]$ClosedBy,

    [string]$Reason,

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

    # --- Check the request before touching any file -----------------------------------
    if ($Id -notmatch '^\s*SC-(\d{4}|[A-Za-z]+-\d{3})\s*$') {
      throw "-Id is required and must look like SC-0294. Received: '$Id'."
    }
    $scId = $Id.Trim().ToUpperInvariant()
    $values = @{ ClosedBy = ([string]$ClosedBy).Trim(); Reason = ([string]$Reason).Trim() }
    foreach ($name in $values.Keys) {
      if (-not $values[$name]) { throw "-$name is required and cannot be blank." }
      if ($values[$name] -match '[\r\n]') { throw "-$name must be a single line." }
      if ($values[$name].Contains('- **')) { throw "-$name cannot contain '- **', which marks a field." }
      if ($values[$name] -match '<!--|-->') { throw "-$name cannot contain '<!--' or '-->', which can hide other items." }
    }
  }

  process {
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

    # Taken before the folder search, which passes over a folder whose inbox is being saved.
    $lock = Enter-ScopeCreepLock
    try {
      $resolution = Resolve-PlanningWorktreeRoot -PlanningRoot $PlanningRoot -ContextPath $contextPaths -ReposParent $reposParent
      $targetRoot = $resolution.PlanningRoot
      $inboxPath = Join-Path -Path $targetRoot -ChildPath 'ScopeCreepManagement' -AdditionalChildPath 'ScopeCreep-Inbox.md'
      $inboxPath = $PSCmdlet.GetUnresolvedProviderPathFromPSPath($inboxPath)
      if (-not (Test-Path -LiteralPath $inboxPath -PathType Leaf)) { throw "ScopeCreep-Inbox.md not found at: $inboxPath" }

      # Strict decoding keeps a byte-order mark and rejects invalid bytes, so encoding the
      # text again always gives back the same bytes.
      $originalBytes = [System.IO.File]::ReadAllBytes($inboxPath)
      $encoding = [System.Text.UTF8Encoding]::new($false, $true)
      try {
        $original = $encoding.GetString($originalBytes)
      } catch {
        throw "'$inboxPath' is not valid UTF-8. Nothing was changed. $($_.Exception.Message)"
      }

      $layout = Get-ScopeCreepItemLayout -Text $original -ItemId $scId
      $statusFields = @($layout.Fields | Where-Object { $_.Name -ceq 'Status' })
      if ($statusFields.Count -ne 1) { throw "$scId has $($statusFields.Count) 'Status' fields; expected one. Nothing was changed." }
      $status = $statusFields[0]

      $result = [pscustomobject]@{
        ScopeCreepId   = $scId
        Updated        = $false
        PreviousStatus = $status.Value
        Status         = $status.Value
        InboxPath      = $inboxPath
        PlanningRoot   = $targetRoot
      }
      if ($status.Value -ceq 'Completed') {
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "$scId is Completed already; nothing was written."
        return $result
      }
      if ($status.Value -cne 'Inbox') {
        throw "$scId has Status '$($status.Value)'. Only an item with Status Inbox can be closed here. Nothing was changed."
      }

      # Newest amendment last, before the Description, as in Update-ScopeCreepIdea.
      $amended = "- **Amended**: $(Get-Date -Format 'yyyy-MM-dd HH:mm') by $($values.ClosedBy); closed as Completed, Status was Inbox; reason: $($values.Reason)"
      $previous = @($layout.Fields | Where-Object { $_.Name -ceq 'Amended' })
      $description = @($layout.Fields | Where-Object { $_.Name -ceq 'Description' }) | Select-Object -First 1
      $anchor = if ($previous.Count -gt 0) {
        $previous[-1]
      } elseif ($description -and $description.Start -gt $status.Start) {
        @($layout.Fields | Where-Object { $_.Start -lt $description.Start })[-1]
      } else {
        $status
      }
      $lineEnd = $original.IndexOf("`n", $anchor.End)
      if ($lineEnd -lt 0) {
        $newLine = if ($original.Contains("`r`n")) { "`r`n" } else { "`n" }
        $insertAt = $original.Length
        $insertion = $newLine + $amended
      } else {
        $newLine = if ($lineEnd -gt 0 -and $original[$lineEnd - 1] -eq "`r") { "`r`n" } else { "`n" }
        $insertAt = $lineEnd + 1
        $insertion = $amended + $newLine
      }

      # The later position first, so that the earlier one stays right.
      $updated = $original
      $edits = @(
        [pscustomobject]@{ Start = $status.ValueStart; Length = $status.End - $status.ValueStart; Text = ' Completed' }
        [pscustomobject]@{ Start = $insertAt; Length = 0; Text = $insertion }
      )
      foreach ($edit in @($edits | Sort-Object -Property Start -Descending)) {
        $updated = $updated.Remove($edit.Start, $edit.Length).Insert($edit.Start, $edit.Text)
      }

      # Read the result back and prove that only the intended parts changed.
      $check = Get-ScopeCreepItemLayout -Text $updated -ItemId $scId
      $sameOutside = [string]::Equals($original.Substring(0, $layout.Start), $updated.Substring(0, $check.Start), [System.StringComparison]::Ordinal) -and
        [string]::Equals($original.Substring($layout.End), $updated.Substring($check.End), [System.StringComparison]::Ordinal)
      $before = @($layout.Fields | Where-Object { $_.Name -cne 'Status' } | ForEach-Object { $_.Raw })
      $after = @($check.Fields | Where-Object { $_.Name -cne 'Status' -and $_.Raw -cne $amended } | ForEach-Object { $_.Raw })
      $newStatus = @($check.Fields | Where-Object { $_.Name -ceq 'Status' } | ForEach-Object { $_.Value })
      if (-not $sameOutside -or ($before -join "`n") -cne ($after -join "`n") -or
        $check.Fields.Count -ne $layout.Fields.Count + 1 -or ($newStatus -join '|') -cne 'Completed') {
        throw "Internal check failed: more than the Status of $scId would change. Nothing was changed."
      }

      if (-not $PSCmdlet.ShouldProcess($inboxPath, "Close $scId as Completed")) { return $result }
      try {
        Save-FileIfUnchanged -Path $inboxPath -ExpectedBytes $originalBytes -NewBytes $encoding.GetBytes($updated)
      } catch {
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message "$scId was not closed. $($_.Exception.Message)"
        throw
      }
      $result.Updated = $true
      $result.Status = 'Completed'
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "Closed $scId as Completed."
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
