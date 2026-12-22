BeforeAll {
  . "$PSScriptRoot\PlanningSessionTestHelpers.ps1"
  $moduleRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
  Get-ChildItem -LiteralPath "$moduleRoot\private" -Filter '*.ps1' | ForEach-Object { . $_.FullName }
  . "$moduleRoot\public\Complete-PlanningSession.ps1"

  function New-Item3 {
    param([string]$Id, [string]$Description = 'Text', [string]$Status = "- **Status**: Inbox`n")
    "## $Id`n- **Title**: Idea $Id`n$Status- **Description**: >`n  $Description`n`n"
  }
  # The part of a session document that Start-PlanningSession writes for one item.
  function New-GeneratedItem {
    param([string]$Id, [string]$Description, [string]$Decision = '`[ ] Adopt  [ ] Defer  [ ] Reject`')
    "### $Id — Idea $Id`n`n> **SuggestedBy**: Bill | **Date**: 2026-01-01 | **Repo**: Cross-Repo | **Size**: S`n> **Context**: Area`n>`n" +
    "> $Description`n`n**Decision**: $Decision`n`n**Rationale**: Good`n`n**If Deferred**:`n- DeferredReason: Real reason`n`n---`n`n"
  }
  function Get-ChangedId {
    param($Before, $After)
    @($After.Keys | Where-Object { $After[$_] -cne $Before[$_] })
  }
}

Describe 'Complete-PlanningSession finds the right item' -Tag 'Unit' {
  BeforeEach { $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N')) }

  It 'is not misled by a line that ends in another item''s heading' {
    New-PlanningCopy $root ("# Inbox`n`n" + (New-Item3 'SC-0001' "See also`n  ## SC-0003`n  > ## SC-0003") + (New-Item3 'SC-0002') + (New-Item3 'SC-0003'))
    $before = Get-InboxItem $root
    Complete-TestSession $root "### SC-0003 — Idea`n`n**Decision**: Adopt`n"
    Get-ChangedId $before (Get-InboxItem $root) | Should -Be @('SC-0003')
  }

  It 'stops before writing anything when an item is <Case>' -ForEach @(
    @{ Case = 'without a Status, instead of changing the next item'; Extra = ''; Status = ''; Message = '*0 Status fields*' }
    @{ Case = 'listed twice'; Extra = "## SC-0002`n- **Status**: Inbox`n"; Status = "- **Status**: Inbox`n"; Message = '*2 headings*' }
  ) {
    New-PlanningCopy $root ("# Inbox`n`n" + (New-Item3 'SC-0001') + (New-Item3 'SC-0002' -Status $Status) + (New-Item3 'SC-0003') + $Extra)
    { Complete-TestSession $root "### SC-0001 — Idea`n`n**Decision**: Adopt`n`n### SC-0002 — Idea`n`n**Decision**: Adopt`n" } | Should -Throw $Message
    git -C $root status --porcelain -- ScopeCreepManagement | Should -BeNullOrEmpty
  }

  It 'records every decision in one save and keeps all other bytes' {
    $inbox = "# Inbox`n`n" + (New-Item3 'SC-0001') + (New-Item3 'SC-0002').Replace("`n", "`r`n") + (New-Item3 'SC-0003') + (New-Item3 'SC-0004').TrimEnd()
    New-PlanningCopy $root $inbox
    Complete-TestSession $root ("### SC-0001 — Idea`n`n**Decision**: Adopt`n`n### SC-0002 — Idea`n`n**Decision**: Defer`n- DeferredReason: Later`n`n" +
      "### SC-0003 — Idea`n`n**Decision**: Reject`n")
    $expected = "# Inbox`n`n" + (New-Item3 'SC-0001' -Status "- **Status**: Adopted`n") +
      (New-Item3 'SC-0002' -Status "- **Status**: Deferred`n- **DeferredReason**: Later`n").Replace("`n", "`r`n") +
      (New-Item3 'SC-0003' -Status "- **Status**: Rejected`n") + (New-Item3 'SC-0004').TrimEnd()
    [System.IO.File]::ReadAllText((Join-Path $root 'ScopeCreepManagement\ScopeCreep-Inbox.md')) | Should -BeExactly $expected
  }

  It 'writes nothing under -WhatIf' {
    New-PlanningCopy $root ("# Inbox`n`n" + (New-Item3 'SC-0001'))
    Complete-TestSession $root "### SC-0001 — Idea`n`n**Decision**: Adopt`n" -WhatIf
    git -C $root status --porcelain -- ScopeCreepManagement | Should -BeNullOrEmpty
  }
}

Describe 'Complete-PlanningSession reads decisions, not descriptions' -Tag 'Unit' {
  BeforeEach {
    $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
    New-PlanningCopy $root ("# Inbox`n`n" + (New-Item3 'SC-0001') + (New-Item3 'SC-0002') + (New-Item3 'SC-0003'))
    $before = Get-InboxItem $root
  }

  It 'ignores <Case> in a description when nobody marked a decision' -ForEach @(
    @{ Case = 'a ticked box'; Text = "Options`n[x] Reject it now" }
    @{ Case = 'a decision line'; Text = "Earlier`n**Decision**: Adopt" }
    @{ Case = 'a decision line and then another item''s heading'; Text = "Earlier`n**Decision**: Adopt`n### SC-0003 — Other" }
    @{ Case = 'another item''s heading and a ticked box'; Text = "Earlier`n### SC-0003 — Other`n[x] Adopt" }
  ) {
    Complete-TestSession $root ((New-GeneratedItem 'SC-0001' $Text) + (New-GeneratedItem 'SC-0002' 'Text'))
    Get-ChangedId $before (Get-InboxItem $root) | Should -BeNullOrEmpty
  }

  It 'gives the marked decision and reason to the item, not to a heading inside its description' {
    $text = "Earlier`n**Decision**: Adopt`n### SC-0003 — Other`n- DeferredReason: Wrong reason"
    Complete-TestSession $root ((New-GeneratedItem 'SC-0001' $text '`[ ] Adopt  [x] Defer  [ ] Reject`') + (New-GeneratedItem 'SC-0002' 'Text'))
    $after = Get-InboxItem $root
    Get-ChangedId $before $after | Should -Be @('SC-0001')
    $after['SC-0001'] | Should -Match '(?m)^- \*\*DeferredReason\*\*: Real reason$'
  }

  It 'does not join two bare items when the first has no decision' {
    Complete-TestSession $root "### SC-0001 — Idea`n`n### SC-0002 — Idea`n`n**Decision**: Adopt`n"
    Get-ChangedId $before (Get-InboxItem $root) | Should -Be @('SC-0002')
  }
}
