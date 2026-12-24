function Invoke-SprintAIAdapterLifecycle {
  <#
  .SYNOPSIS
    Invokes the SharedVSCode canonical AI adapter sprint lifecycle.
  .DESCRIPTION
    Loads Invoke-AIAdapterLifecycle.ps1 from the selected SharedVSCode stable
    or sprint worktree. SprintStart uses registry-scoped settings/permissions
    rendering; SprintEnd uses the matching adapter drift audit.
  .PARAMETER Boundary
    Start materializes canonical project adapters. End audits for retarget or
    promote/regenerate review.
  .PARAMETER TargetRoot
    Repository or isolated fixture root containing native caller targets.
  .PARAMETER SharedVSCodeWorktreePath
    SharedVSCode stable or sprint worktree containing the canonical .ai tree.
  .PARAMETER FixtureMode
    Redirects user-scope caller targets beneath TargetRoot for isolated tests.
  .PARAMETER AllowUserGlobalWrite
    Explicit approval required before live user/global targets can be written.
    User-global targets change only when this switch is present. Per-repository
    lifecycle calls without it skip the global set; the authoritative
    SharedVSCode lifecycle call supplies it once.
  .PARAMETER CheckpointConfirmed
    Confirms a checkpoint completed before live user/global replacement.
  .PARAMETER EvidenceRoot
    Explicit caller-bound task/worktree directory under configured ATAP Artifacts,
    outside repository worktrees. Holds working evidence, backups and intent ledgers.
  .PARAMETER OmitSprintWorktrees
    For SprintEnd shared-settings renders, resolves sprint-worktree placeholders
    to their stable/closed-state form. This is a render-only recovery path: it
    performs bounded convergence passes, requires a zero-change final pass, and
    writes a metadata-only user/global intent hash ledger beneath EvidenceRoot.
  .OUTPUTS
    PSCustomObject returned by Invoke-AIAdapterLifecycle.
  .EXAMPLE
    Invoke-SprintAIAdapterLifecycle -Boundary Start `
      -TargetRoot $worktreePath `
      -SharedVSCodeWorktreePath $sharedVSCodeSprintPath `
      -EvidenceRoot (Join-Path $OutputRoot 'AIAdapterLifecycle')
  .LINK
    Initialize-SprintAIAdapters
  .LINK
    Set-SprintBoundaryContext
  #>
  [CmdletBinding(SupportsShouldProcess = $true)]
  param(
    [Parameter(Mandatory)]
    [ValidateSet('Start', 'End')]
    [string]$Boundary,

    [Parameter(Mandatory)]
    [ValidateNotNullOrEmpty()]
    [string]$TargetRoot,

    [Parameter(Mandatory)]
    [ValidateNotNullOrEmpty()]
    [string]$SharedVSCodeWorktreePath,

    [switch]$FixtureMode,

    [switch]$AllowUserGlobalWrite,

    [switch]$CheckpointConfirmed,

    [string]$EvidenceRoot,

    [switch]$OmitSprintWorktrees
  )

  begin {
    $fn = $MyInvocation.MyCommand.Name
    $mn = 'ATAP.Utilities.BuildTooling.PowerShell'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Entering function $fn"

    $TargetRoot = [IO.Path]::GetFullPath($TargetRoot)
    $SharedVSCodeWorktreePath = [IO.Path]::GetFullPath($SharedVSCodeWorktreePath)
    if ([string]::IsNullOrWhiteSpace($EvidenceRoot)) {
      if (-not $WhatIfPreference) {
        throw 'Invoke-SprintAIAdapterLifecycle requires an explicit absolute EvidenceRoot in the assigned ATAP Artifacts OutputRoot.'
      }
    } else {
      if (-not [IO.Path]::IsPathFullyQualified($EvidenceRoot)) { throw 'EvidenceRoot must be an absolute path.' }
      $EvidenceRoot = [IO.Path]::GetFullPath($EvidenceRoot)
      for ($ancestor = [IO.DirectoryInfo]::new($EvidenceRoot); $null -ne $ancestor; $ancestor = $ancestor.Parent) {
        if (Test-Path -LiteralPath (Join-Path $ancestor.FullName '.git')) {
          throw "Working EvidenceRoot must be outside repository worktrees: $EvidenceRoot"
        }
      }
    }
    if ($OmitSprintWorktrees -and $AllowUserGlobalWrite -and -not $FixtureMode -and -not $CheckpointConfirmed) {
      throw 'Live user/global stable-only adapter replacement requires -CheckpointConfirmed after a successful sprint checkpoint.'
    }
    $lifecycleScript = Join-Path $SharedVSCodeWorktreePath '.ai/tools/Invoke-AIAdapterLifecycle.ps1'
    $rendererPath = Join-Path $SharedVSCodeWorktreePath '.ai/tools/Render-AIAdapters.ps1'
    if (-not (Test-Path -LiteralPath $lifecycleScript -PathType Leaf)) {
      throw "Invoke-AIAdapterLifecycle.ps1 not found at expected path: $lifecycleScript"
    }

    . $lifecycleScript
  }

  process {
    if ($PSCmdlet.ShouldProcess($TargetRoot, "$Boundary AI adapter lifecycle")) {
      $parameters = @{
        Boundary = $Boundary
        TargetRoot = $TargetRoot
        SourceRoot = $SharedVSCodeWorktreePath
        FixtureMode = $FixtureMode
        AllowUserGlobalWrite = $AllowUserGlobalWrite
        CheckpointConfirmed = $CheckpointConfirmed
        Confirm = $false
      }
      $parameters.EvidenceRoot = $EvidenceRoot

      if ($OmitSprintWorktrees) {
        if ($Boundary -eq 'Start') {
          if (-not (Test-Path -LiteralPath $rendererPath -PathType Leaf)) {
            throw "Render-AIAdapters.ps1 not found at expected path: $rendererPath"
          }
          # Load the renderer selected by this call even when another source
          # version is already present in the session. SprintEnd must execute
          # the exact SharedVSCode worktree supplied by the orchestrator.
          . $rendererPath
          $renderCommand = Get-Command -Name Render-AIAdapters -CommandType Function -ErrorAction Stop
          if (-not $renderCommand.Parameters.ContainsKey('OmitSprintWorktrees')) {
            throw 'Render-AIAdapters does not support -OmitSprintWorktrees in the selected SharedVSCode worktree.'
          }
          $registryPath = Join-Path $SharedVSCodeWorktreePath '.ai/manifests/adapter-registry.json'
          $lifecycleDomains = @(
            'instructions',
            'settings',
            'permissions',
            'hooks',
            'toolsets',
            # SprintStart renders MCP too. Without it here, .mcp.json keeps the
            # sprint worktree paths after the close.
            'mcp'
          )
          $callerOrder = @('AntigravityCli', 'AntigravityApp', 'Codex', 'ClaudeCode', 'Copilot')
          $effectiveEvidenceRoot = $EvidenceRoot
          $renderParameters = @{
            RegistryPath = $registryPath
            Domain = $lifecycleDomains
            TargetRoot = $TargetRoot
            BackupRoot = Join-Path $effectiveEvidenceRoot 'backups'
            FixtureMode = $FixtureMode
            AllowUserGlobalWrite = $AllowUserGlobalWrite
            OmitSprintWorktrees = $true
            Force = $true
            Confirm = $false
            WhatIf = $WhatIfPreference
          }
          if ($renderCommand.Parameters.ContainsKey('RetireCodexProjectAgents')) {
            $renderParameters.RetireCodexProjectAgents = $true
          }
          $maximumRenderPasses = 5
          $renderResults = [System.Collections.Generic.List[object]]::new()
          $convergedRenderResult = $null
          for ($renderPass = 1; $renderPass -le $maximumRenderPasses; $renderPass++) {
            $renderResult = Render-AIAdapters @renderParameters
            $renderResults.Add($renderResult)
            $renderErrorCount = if ($renderResult.PSObject.Properties['ErrorCount']) {
              [int]$renderResult.ErrorCount
            } else {
              @($renderResult.Results | Where-Object Action -EQ 'error').Count
            }
            $nextPassWouldBeClean = if ($renderResult.PSObject.Properties['SecondRunWouldBeClean']) {
              [bool]$renderResult.SecondRunWouldBeClean
            } else {
              $renderErrorCount -eq 0
            }
            if ([int]$renderResult.ChangedCount -eq 0 -and $renderErrorCount -eq 0 -and $nextPassWouldBeClean) {
              $convergedRenderResult = $renderResult
              break
            }
          }

          if ($null -eq $convergedRenderResult) {
            $lastRenderResult = $renderResults[$renderResults.Count - 1]
            $lastErrorCount = if ($lastRenderResult.PSObject.Properties['ErrorCount']) {
              [int]$lastRenderResult.ErrorCount
            } else {
              @($lastRenderResult.Results | Where-Object Action -EQ 'error').Count
            }
            throw "Stable-only AI adapter render did not converge within $maximumRenderPasses passes: final pass changed $($lastRenderResult.ChangedCount) target(s) and reported $lastErrorCount error(s)."
          }

          $firstRenderResult = $renderResults[0]
          $secondRenderResult = if ($renderResults.Count -gt 1) { $renderResults[1] } else { $renderResults[0] }

          $userGlobalIntent = @(
            foreach ($firstRow in @($firstRenderResult.Results | Where-Object { $_.PSObject.Properties['Scope'] -and $_.Scope -in @('user', 'managed') })) {
              $matchingSecondRow = @(
                $convergedRenderResult.Results |
                  Where-Object { $_.Tool -eq $firstRow.Tool -and $_.Path -eq $firstRow.Path -and $_.Scope -eq $firstRow.Scope }
              ) | Select-Object -First 1
              [pscustomobject]@{
                Tool = $firstRow.Tool
                Path = $firstRow.Path
                Scope = $firstRow.Scope
                FirstAction = $firstRow.Action
                FirstSha256 = $firstRow.Sha256
                SecondAction = if ($matchingSecondRow) { $matchingSecondRow.Action } else { $null }
                SecondSha256 = if ($matchingSecondRow) { $matchingSecondRow.Sha256 } else { $null }
              }
            }
          )
          $intentLedgerPath = Join-Path $effectiveEvidenceRoot 'StableRender-UserGlobalIntent.json'
          if (-not $WhatIfPreference) {
            [IO.Directory]::CreateDirectory($effectiveEvidenceRoot) | Out-Null
            $intentLedger = [ordered]@{
              SchemaVersion = 1
              TargetRoot = $TargetRoot
              SourceRoot = $SharedVSCodeWorktreePath
              OmitSprintWorktrees = $true
              AllowUserGlobalWrite = [bool]$AllowUserGlobalWrite
              CheckpointConfirmed = [bool]$CheckpointConfirmed
              FirstPassChangedCount = [int]$firstRenderResult.ChangedCount
              SecondPassChangedCount = [int]$secondRenderResult.ChangedCount
              RenderPassCount = $renderResults.Count
              FinalPassChangedCount = [int]$convergedRenderResult.ChangedCount
              UserGlobalIntent = $userGlobalIntent
            }
            [IO.File]::WriteAllText(
              $intentLedgerPath,
              (($intentLedger | ConvertTo-Json -Depth 20) + [Environment]::NewLine),
              [Text.UTF8Encoding]::new($false))
          }

          return [pscustomobject]@{
            Boundary = $Boundary
            Domain = $lifecycleDomains
            TargetRoot = $TargetRoot
            FixtureMode = [bool]$FixtureMode
            CallerOrder = $callerOrder
            Results = @($firstRenderResult.Results)
            ChangedCount = $firstRenderResult.ChangedCount
            SkippedUserScopeCount = $firstRenderResult.SkippedUserScopeCount
            DriftClean = $true
            RenderResult = $firstRenderResult
            FirstRenderResult = $firstRenderResult
            SecondRenderResult = $secondRenderResult
            SecondPassChangedCount = [int]$secondRenderResult.ChangedCount
            RenderResults = $renderResults.ToArray()
            RenderPassCount = $renderResults.Count
            FinalRenderResult = $convergedRenderResult
            FinalPassChangedCount = [int]$convergedRenderResult.ChangedCount
            Idempotent = $true
            UserGlobalIntent = $userGlobalIntent
            UserGlobalIntentLedgerPath = if ($WhatIfPreference) { $null } else { $intentLedgerPath }
            DriftResult = $null
            OmitSprintWorktrees = $true
          }
        } else {
          throw '-OmitSprintWorktrees is only supported for render-style lifecycle calls.'
        }
      }

      $lifecycleCommand = Get-Command -Name Invoke-AIAdapterLifecycle -CommandType Function -ErrorAction Stop
      $lifecycleResult = Invoke-AIAdapterLifecycle @parameters -WhatIf:$WhatIfPreference
      if ($Boundary -eq 'Start') {
        # The delegate may already have changed targets. Validate its declared
        # renderer evidence before accepting its optimistic DriftClean flag.
        $resultProblems = [Collections.Generic.List[string]]::new()
        $rawRenderResult = $null
        if ($null -eq $lifecycleResult -or $lifecycleResult -is [array]) {
          $resultProblems.Add('Expected one non-null lifecycle result.')
        } else {
          $cleanProperty = $lifecycleResult.PSObject.Properties['DriftClean']
          if ($null -eq $cleanProperty -or $cleanProperty.Value -isnot [bool] -or -not $cleanProperty.Value) {
            $resultProblems.Add('Lifecycle DriftClean must explicitly be Boolean true.')
          }
          $renderProperty = $lifecycleResult.PSObject.Properties['RenderResult']
          if ($null -eq $renderProperty -or $null -eq $renderProperty.Value -or $renderProperty.Value -is [array]) {
            $resultProblems.Add('Expected one non-null RenderResult.')
          } else {
            $rawRenderResult = $renderProperty.Value
            foreach ($countName in @('ErrorCount', 'ChangedCount')) {
              $countProperty = $rawRenderResult.PSObject.Properties[$countName]
              $countIsInteger = $null -ne $countProperty -and (
                $countProperty.Value -is [byte] -or $countProperty.Value -is [sbyte] -or
                $countProperty.Value -is [int16] -or $countProperty.Value -is [uint16] -or
                $countProperty.Value -is [int32] -or $countProperty.Value -is [uint32] -or
                $countProperty.Value -is [int64] -or $countProperty.Value -is [uint64])
              if (-not $countIsInteger -or $countProperty.Value -lt 0) {
                $resultProblems.Add("RenderResult.$countName must explicitly be a nonnegative integer.")
              } elseif ($countName -eq 'ErrorCount' -and $countProperty.Value -ne 0) {
                $resultProblems.Add('RenderResult reports one or more errors.')
              }
            }
            $nextPassProperty = $rawRenderResult.PSObject.Properties['SecondRunWouldBeClean']
            if ($null -eq $nextPassProperty -or $nextPassProperty.Value -isnot [bool] -or -not $nextPassProperty.Value) {
              $resultProblems.Add('RenderResult.SecondRunWouldBeClean must explicitly be Boolean true.')
            }
            $rowsProperty = $rawRenderResult.PSObject.Properties['Results']
            if ($null -eq $rowsProperty -or $rowsProperty.Value -isnot [array]) {
              $resultProblems.Add('RenderResult.Results must explicitly be an array, including when empty.')
            } else {
              foreach ($row in $rowsProperty.Value) {
                $actionProperty = if ($null -ne $row) { $row.PSObject.Properties['Action'] } else { $null }
                if ($null -eq $actionProperty -or $actionProperty.Value -isnot [string] -or [string]::IsNullOrWhiteSpace($actionProperty.Value)) {
                  $resultProblems.Add('A renderer result row has no valid Action.')
                } elseif ($actionProperty.Value -eq 'error') {
                  $resultProblems.Add('A renderer result row reports an error.')
                }
              }
            }
          }
        }
        if ($resultProblems.Count -gt 0) {
          $failure = [pscustomobject]@{
            Status = 'HELD_RECOVERY'
            Boundary = $Boundary
            Reasons = $resultProblems.ToArray()
            RawLifecycleResult = $lifecycleResult
            RawRenderResult = $rawRenderResult
            ObservedEffects = 'The delegate was invoked; retain its raw results. Target effects may already have occurred and are not rolled back here.'
            RollbackAttempted = $false
          }
          $errorRecord = [Management.Automation.ErrorRecord]::new(
            [InvalidOperationException]::new('Normal Start adapter result is not verified clean; retain the reported effects for recovery.'),
            'SprintAIAdapterStartResultUnverified',
            [Management.Automation.ErrorCategory]::InvalidResult,
            $failure)
          $PSCmdlet.ThrowTerminatingError($errorRecord)
        }
      }
      return $lifecycleResult
    }
  }

  end {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Leaving function $fn in module $mn"
  }
}
