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
}
