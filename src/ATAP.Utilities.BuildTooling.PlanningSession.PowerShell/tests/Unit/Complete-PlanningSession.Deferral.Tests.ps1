BeforeAll {
  . "$PSScriptRoot\PlanningSessionTestHelpers.ps1"
  $moduleRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
  Get-ChildItem -LiteralPath "$moduleRoot\private" -Filter '*.ps1' | ForEach-Object { . $_.FullName }
  . "$moduleRoot\public\Complete-PlanningSession.ps1"
}

Describe 'Complete-PlanningSession deferral reason' -Tag 'Unit' {
  It 'writes the reason into the deferred item only, exactly as given' {
    $root = Join-Path $TestDrive 'deferral'
    $inbox = "# Inbox`n"
    foreach ($entry in @('SC-0001 Deferred', 'SC-0002 Deferred', 'SC-0003 Inbox', 'SC-0004 Deferred', 'SC-0005 Inbox')) {
      $id, $status = $entry -split ' '
      $inbox += "`n## $id`n- **Title**: Idea $id`n- **Status**: $status`n- **Description**: >`n  Text`n"
    }
    New-PlanningCopy -Root $root -InboxText $inbox
    $before = Get-InboxItem -Root $root

    Complete-TestSession -Root $root -Body "### SC-0003 — Idea`n`n**Decision**: Defer`n- DeferredReason: Costs `$1 now`n"

    $after = Get-InboxItem -Root $root
    @($after.Keys | Where-Object { $after[$_] -cne $before[$_] }) | Should -Be @('SC-0003')
    $after['SC-0003'] | Should -BeExactly $before['SC-0003'].Replace("- **Status**: Inbox`n", "- **Status**: Deferred`n- **DeferredReason**: Costs `$1 now`n")
  }

  It 'keeps one reason, the new one, when an item is deferred again: <Case>, <Name> line ends' -ForEach @(
    foreach ($ending in @{ Name = 'LF'; NewLine = "`n" }, @{ Name = 'CRLF'; NewLine = "`r`n" }) {
      @{ Case = 'below the status'; Before = "- **Status**: Deferred`n- **DeferredReason**: Old`n"; After = "- **Status**: Deferred`n- **DeferredReason**: New`n"; Name = $ending.Name; NewLine = $ending.NewLine }
      @{ Case = 'above the status'; Before = "- **DeferredReason**: Old reason`n- **DeferredUntil**: Later`n- **Status**: Deferred`n"; After = "- **DeferredReason**: New`n- **DeferredUntil**: Later`n- **Status**: Deferred`n"; Name = $ending.Name; NewLine = $ending.NewLine }
      @{ Case = 'on two lines, with other text after it'; Before = "- **Status**: Inbox`n- **DeferredReason**: Old`n  and more`n`nOther text`n"; After = "- **Status**: Deferred`n- **DeferredReason**: New`n`nOther text`n"; Name = $ending.Name; NewLine = $ending.NewLine }
    }
  ) {
    $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
    $inbox = "# Inbox`n`n## SC-0001`n- **Title**: One`n$Before- **Description**: >`n  Text`n`n## SC-0002`n- **Title**: Two`n- **Status**: Inbox`n"
    New-PlanningCopy -Root $root -InboxText $inbox.Replace("`n", $NewLine)
    Complete-TestSession -Root $root -Body "### SC-0001 — One`n`n**Decision**: Defer`n- DeferredReason: New`n"
    [System.IO.File]::ReadAllText("$root\ScopeCreepManagement\ScopeCreep-Inbox.md") | Should -BeExactly $inbox.Replace($Before, $After).Replace("`n", $NewLine)
  }

  It 'keeps the earlier reason when the new answer is blank' {
    $root = Join-Path $TestDrive 'blank'
    $inbox = "# Inbox`n`n## SC-0001`n- **Title**: One`n- **Status**: Deferred`n- **DeferredReason**: Old`n"
    New-PlanningCopy -Root $root -InboxText $inbox
    Complete-TestSession -Root $root -Body "### SC-0001 — One`n`n**Decision**: Defer`n- DeferredReason:`n"
    [System.IO.File]::ReadAllText("$root\ScopeCreepManagement\ScopeCreep-Inbox.md") | Should -BeExactly $inbox
  }

  It 'changes nothing when an item already has two reasons' {
    $root = Join-Path $TestDrive 'two'
    New-PlanningCopy -Root $root -InboxText "# Inbox`n`n## SC-0001`n- **Title**: One`n- **Status**: Deferred`n- **DeferredReason**: A`n- **DeferredReason**: B`n"
    { Complete-TestSession -Root $root -Body "### SC-0001 — One`n`n**Decision**: Defer`n- DeferredReason: New`n" } | Should -Throw '*2 DeferredReason fields*Nothing was changed*'
    git -C $root status --porcelain -- ScopeCreepManagement | Should -BeNullOrEmpty
  }
}
