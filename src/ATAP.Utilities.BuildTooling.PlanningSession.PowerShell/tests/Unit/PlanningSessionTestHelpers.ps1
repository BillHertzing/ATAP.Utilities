# Dot-sourced by the Complete-PlanningSession tests. Everything happens in a temporary Git repository.

if (-not (Get-Command Write-PSFMessage -ErrorAction SilentlyContinue)) {
  function global:Write-PSFMessage { param([Parameter(ValueFromRemainingArguments = $true)]$Rest) }
}

# Stands in for the configuration lookup: the value the caller already has.
function Get-PVal { param($ParameterName, $originalPSBoundParameters, $dottedPath, $DefaultValue) $DefaultValue }

function New-PlanningCopy {
  param([string]$Root, [string]$InboxText)

  $folder = Join-Path $Root 'ScopeCreepManagement'
  New-Item -ItemType Directory -Path $folder, (Join-Path $Root 'ReplanningNotebooks') | Out-Null
  [System.IO.File]::WriteAllText((Join-Path $folder 'ScopeCreep-Inbox.md'), $InboxText)
  [System.IO.File]::WriteAllText((Join-Path $folder 'ScopeCreep-Adopted.md'), "# Adopted`n`n<!-- Full entries appended below -->`n")
  [System.IO.File]::WriteAllText((Join-Path $folder 'ScopeCreep-Deferred.md'), "# Deferred`n")
  git -C $Root init --quiet
  git -C $Root config user.name 'Test'
  git -C $Root config user.email 'test@example.invalid'
  git -C $Root config core.autocrlf false
  git -C $Root config commit.gpgsign false
  git -C $Root config core.hooksPath (Join-Path $Root 'no-hooks')
  git -C $Root add -A
  git -C $Root commit --quiet -m 'start'
}

# Runs Complete-PlanningSession on a session document. There is no branch name, so nothing is pushed.
function Complete-TestSession {
  param([string]$Root, [string]$Body, [switch]$WhatIf)

  $header = "# Session`n| **SessionId** | SESSION-9999 |`n| **Date** | 2026-12-21 |`n| **IssueNumber** | 0 |`n| **WorktreePath** | $Root |`n`n"
  $file = Join-Path $Root 'ReplanningNotebooks' -AdditionalChildPath '2026-12-21-Session.md'
  [System.IO.File]::WriteAllText($file, $header + $Body)
  Complete-PlanningSession -SessionFile $file -SkipGitHub -SkipWorktreeRemove -SkipLockFileGuard -Confirm:$false -WhatIf:$WhatIf
}

function Get-InboxItem {
  param([string]$Root)

  $items = [ordered]@{}
  $text = [System.IO.File]::ReadAllText((Join-Path $Root 'ScopeCreepManagement' -AdditionalChildPath 'ScopeCreep-Inbox.md'))
  foreach ($block in [regex]::Split($text, '(?m)(?=^## SC-)')) {
    if ($block -match '^## (SC-\d{4})') { $items[$Matches[1]] = $block.TrimEnd() }
  }
  return $items
}
