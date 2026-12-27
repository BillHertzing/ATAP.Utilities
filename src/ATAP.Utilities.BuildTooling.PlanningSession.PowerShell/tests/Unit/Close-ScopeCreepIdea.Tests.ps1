BeforeAll {
  if (-not (Get-Command Write-PSFMessage -ErrorAction SilentlyContinue)) {
    function global:Write-PSFMessage { param([Parameter(ValueFromRemainingArguments = $true)]$Rest) }
  }

  $moduleRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
  . "$moduleRoot\..\ATAP.Utilities.BuildTooling.GitWorktree.PowerShell\public\Resolve-PlanningWorktreeRoot.ps1"
  Get-ChildItem -LiteralPath "$moduleRoot\private" -Filter '*.ps1' | ForEach-Object { . $_.FullName }
  . "$moduleRoot\public\Close-ScopeCreepIdea.ps1"

  $script:Utf8 = [System.Text.UTF8Encoding]::new($false)
  function Set-Inbox { param([string]$Text) [System.IO.File]::WriteAllBytes($script:Inbox, $script:Utf8.GetBytes($Text)) }
  function Get-Inbox { $script:Utf8.GetString([System.IO.File]::ReadAllBytes($script:Inbox)) }
  function Close-Item {
    param([string]$Id = 'SC-0002', [hashtable]$With = @{})
    $call = @{ Id = $Id; ClosedBy = 'Pat'; Reason = 'It is built.'; PlanningRoot = $script:Root; Confirm = $false }
    foreach ($key in $With.Keys) { $call[$key] = $With[$key] }
    Close-ScopeCreepIdea @call
  }

  $script:Amended = '- **Amended**: 2026-12-27 09:00 by Pat; closed as Completed, Status was Inbox; reason: It is built.'
  # Mixed line endings, a template in a comment, and a description that looks like fields.
  $script:Sample = @(
    "# Inbox`n`n<!--`n## SC-NNNN`n- **Status**: Inbox`n-->`n`n"
    "## SC-0001`n- **Title**: First – idea`n- **Status**: Adopted`n- **Description**: >`n  Settled.`n`n---`n`n"
    "## SC-0002`r`n- **Title**: Second`r`n- **Status**: Inbox`r`n- **Description**: >`r`n  Text.`r`n  - **Status**: Inbox looks like a field`r`n`r`n"
    "## SC-0003`n- **Title**: Third`n- **Status**: Inbox`n- **Amended**: 2026-01-01 08:00 by Bill; added description text`n- **Description**: >`n  Text.`n`n"
    "## SC-0004`n- **Title**: Fourth`n- **Status**: Completed`n- **Description**: >`n  Text.`n`n"
    "## SC-0005`n- **Title**: Fifth`n- **Description**: >`n  Last line.`n- **Status**: Inbox"
  ) -join ''
}

Describe 'Close-ScopeCreepIdea' -Tag 'Unit' {
  BeforeEach {
    $script:Root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
    $script:Folder = Join-Path $script:Root 'ScopeCreepManagement'
    $script:Inbox = Join-Path $script:Folder 'ScopeCreep-Inbox.md'
    New-Item -ItemType Directory -Path $script:Folder | Out-Null
    Set-Inbox $script:Sample
    Mock Get-Date { '2026-12-27 09:00' }
    Mock Read-Host { throw 'The function must never prompt.' }
  }

  AfterEach {
    Should -Invoke Read-Host -Times 0 -Exactly
    @(Get-ChildItem -LiteralPath $script:Folder).Count | Should -Be 1
  }

  It 'changes the Status, records who and why, and keeps every other byte' {
    $result = Close-Item
    $result.Updated | Should -BeTrue
    $result.PreviousStatus | Should -BeExactly 'Inbox'
    $result.Status | Should -BeExactly 'Completed'
    $old = "- **Title**: Second`r`n- **Status**: Inbox`r`n"
    $new = "- **Title**: Second`r`n- **Status**: Completed`r`n$script:Amended`r`n"
    Get-Inbox | Should -BeExactly $script:Sample.Replace($old, $new)
  }

  It 'adds its record after an earlier one' {
    Close-Item -Id 'sc-0003' | Out-Null
    $line = "- **Amended**: 2026-01-01 08:00 by Bill; added description text`n"
    $expected = $script:Sample.Replace("- **Title**: Third`n- **Status**: Inbox`n$line", "- **Title**: Third`n- **Status**: Completed`n$line$script:Amended`n")
    Get-Inbox | Should -BeExactly $expected
  }

  It 'closes the last item when its Status is last and the file has no final newline' {
    Close-Item -Id 'SC-0005' | Out-Null
    $text = Get-Inbox
    $text.StartsWith($script:Sample.Substring(0, $script:Sample.LastIndexOf('- **Status**'))) | Should -BeTrue
    $text | Should -Match '- \*\*Status\*\*: Completed\r?\n- \*\*Amended\*\*: [^\n]*It is built\.$'
  }

  It 'keeps a byte-order mark' {
    Set-Inbox ([char]0xFEFF + $script:Sample)
    Close-Item | Out-Null
    [System.IO.File]::ReadAllBytes($script:Inbox)[0..2] | Should -Be @(0xEF, 0xBB, 0xBF)
  }

  It 'leaves an item alone that is Completed already' {
    (Close-Item -Id 'SC-0004').Updated | Should -BeFalse
    Get-Inbox | Should -BeExactly $script:Sample
  }

  It 'writes nothing with -WhatIf' {
    $result = Close-Item -With @{ WhatIf = $true }
    $result.Updated | Should -BeFalse
    $result.Status | Should -BeExactly 'Inbox'
    Get-Inbox | Should -BeExactly $script:Sample
  }

  It 'refuses <Name> and changes nothing' -ForEach @(
    @{ Name = 'an adopted item'; Id = 'SC-0001'; With = @{}; Message = "*Status 'Adopted'*" }
    @{ Name = 'an unknown item'; Id = 'SC-0999'; With = @{}; Message = '*was not found*' }
    @{ Name = 'a wrong number'; Id = '294'; With = @{}; Message = '*must look like SC-0294*' }
    @{ Name = 'a blank reason'; Id = 'SC-0002'; With = @{ Reason = ' ' }; Message = '*-Reason is required*' }
    @{ Name = 'a blank person'; Id = 'SC-0002'; With = @{ ClosedBy = '' }; Message = '*-ClosedBy is required*' }
    @{ Name = 'a reason with two lines'; Id = 'SC-0002'; With = @{ Reason = "a`nb" }; Message = '*single line*' }
    @{ Name = 'a reason with a field mark'; Id = 'SC-0002'; With = @{ Reason = 'x - **Status**: y' }; Message = '*marks a field*' }
    @{ Name = 'a reason with a comment mark'; Id = 'SC-0002'; With = @{ Reason = 'x <!-- y' }; Message = '*hide other items*' }
  ) {
    { Close-Item -Id $Id -With $With } | Should -Throw $Message
    Get-Inbox | Should -BeExactly $script:Sample
  }

  It 'refuses an item with two Status fields' {
    $double = $script:Sample.Replace("- **Title**: Third`n", "- **Title**: Third`n- **Status**: Inbox`n")
    Set-Inbox $double
    { Close-Item -Id 'SC-0003' } | Should -Throw "*2 'Status' fields*"
    Get-Inbox | Should -BeExactly $double
  }

  It 'reports a failed save' {
    Mock Save-FileIfUnchanged { throw 'The file is open in another program.' }
    { Close-Item } | Should -Throw '*open in another program*'
    Get-Inbox | Should -BeExactly $script:Sample
  }
}
