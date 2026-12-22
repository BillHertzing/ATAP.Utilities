BeforeDiscovery {
  # The real inbox is only present in a development checkout, not where a package is tested.
  $repoRoot = $PSScriptRoot
  for ($level = 0; $level -lt 4; $level++) { $repoRoot = Split-Path -Path $repoRoot -Parent }
  $realInbox = $null
  if ((Split-Path -Path $repoRoot -Leaf) -match '-(Sprint-\d+-work-items)$') {
    $realInbox = Get-ChildItem -Path (Split-Path -Path $repoRoot -Parent) -Directory -Filter "_Planning-wt-*-$($Matches[1])" |
      ForEach-Object { Join-Path $_.FullName 'ScopeCreepManagement\ScopeCreep-Inbox.md' } |
      Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
  }
  $realCases = @(if ($realInbox) { @{ RealInbox = $realInbox } })
}

BeforeAll {
  if (-not (Get-Command Write-PSFMessage -ErrorAction SilentlyContinue)) {
    function global:Write-PSFMessage { param([Parameter(ValueFromRemainingArguments = $true)]$Rest) }
  }

  $moduleRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
  . "$moduleRoot\..\ATAP.Utilities.BuildTooling.GitWorktree.PowerShell\public\Resolve-PlanningWorktreeRoot.ps1"
  Get-ChildItem -LiteralPath "$moduleRoot\private" -Filter '*.ps1' | ForEach-Object { . $_.FullName }
  . "$moduleRoot\public\Update-ScopeCreepIdea.ps1"

  $script:Utf8 = [System.Text.UTF8Encoding]::new($false)

  function Set-Inbox { param([string]$Text) [System.IO.File]::WriteAllBytes($script:Inbox, $script:Utf8.GetBytes($Text)) }
  function Get-Inbox { $script:Utf8.GetString([System.IO.File]::ReadAllBytes($script:Inbox)) }
  function Update-Item {
    param([hashtable]$With, [string]$Id = 'SC-0002')
    $common = @{ Id = $Id; AmendedBy = 'Pat'; PlanningRoot = $script:Root; Confirm = $false }
    Update-ScopeCreepIdea @common @With
  }
  # Refused calls must leave the file and the folder exactly as they were.
  function Assert-Refused {
    param([hashtable]$With, [string]$Message, [string]$Id = 'SC-0002')
    $before = Get-Inbox
    { Update-Item -With $With -Id $Id } | Should -Throw $Message
    Get-Inbox | Should -BeExactly $before
    @(Get-ChildItem -LiteralPath $script:Folder).Count | Should -Be 1
  }
  function Assert-Contains {
    param([string]$Expected)
    $text = Get-Inbox
    $text.Contains($Expected) | Should -BeTrue -Because "this text was expected:`n$Expected`n--- in ---`n$text"
  }
  function Get-Outside {
    param([string]$Text, [string]$Id)
    $start = [regex]::Match($Text, "(?m)^## $Id\b").Index
    $next = [regex]::new('(?m)^## ').Match($Text, $start + 3)
    $end = if ($next.Success) { $next.Index } else { $Text.Length }
    return $Text.Remove($start, $end - $start)
  }

  # Mixed line endings, a separator rule, and a description that looks like other structure.
  $script:Sample = @(
    "# Inbox`n`n<!--`n## SC-NNNN`n- **Title**:`n-->`n`n"
    "## SC-0001`n`n- **Title**: First – idea`n- **SuggestedBy**: Self`n- **SuggestedDate**: 2026-01-01 08:00`n"
    "- **Repo**: \_Planning`n- **Context**: Area`n- **InitialSize**: S`n- **Status**: Adopted`n- **Description**: >`n  Settled text.`n`n---`n`n"
    "## SC-0002`n- **Title**: Second idea`n- **SuggestedBy**: Bill`n- **SuggestedDate**: 2026-02-02`n"
    "- **Repo**: Cross-Repo`n- **Context**: Old area`n- **InitialSize**: M`n- **Tags**: One,Two`n- **Status**: Inbox`n- **Description**: >`n"
    "  Line one is right.`r`n  Line two is wrong.`r`n  ## SC-0003 only looks like a heading`r`n  - **Status**: Adopted looks like a field`r`n  same same`r`n`r`n"
    "## SC-0003`n- **Title**: Third idea`n- **SuggestedBy**: Bill`n- **SuggestedDate**: 2026-03-03`n"
    "- **Repo**: SharedVSCode`n- **Context**: Last`n- **InitialSize**: L`n- **Status**: Deferred`n- **Description**: >`n  Last line, no newline"
  ) -join ''
}

Describe 'Update-ScopeCreepIdea' -Tag 'Unit' {
  BeforeEach {
    $script:Root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
    $script:Folder = Join-Path $script:Root 'ScopeCreepManagement'
    $script:Inbox = Join-Path $script:Folder 'ScopeCreep-Inbox.md'
    New-Item -ItemType Directory -Path $script:Folder | Out-Null
    Set-Inbox $script:Sample
    Mock Get-Date { '2026-12-21 20:15' }
    Mock Read-Host { throw 'The function must never prompt.' }
  }

  AfterEach { Should -Invoke Read-Host -Times 0 -Exactly }

  Context 'description text' {
    It 'adds text at the end and records who and when, keeping all other bytes' {
      $result = Update-Item @{ AddText = "New fact.`n`n## SC-0009 as text`n- **Status**: Done as text"; Reason = 'More detail' }

      $result.Updated | Should -BeTrue
      $amended = "- **Amended**: 2026-12-21 20:15 by Pat; added description text; reason: More detail`n"
      $added = "`r`n  Added 2026-12-21 20:15 by Pat:`r`n  New fact.`r`n`r`n  ## SC-0009 as text`r`n  - **Status**: Done as text`r`n"
      $expected = $script:Sample.Replace("- **Status**: Inbox`n", "- **Status**: Inbox`n$amended").Replace("  same same`r`n", "  same same`r`n$added")
      Get-Inbox | Should -BeExactly $expected
      @(Get-ChildItem -LiteralPath $script:Folder).Count | Should -Be 1
    }

    It 'amends the last item when the file has no final newline' {
      Update-Item @{ AddText = 'More.' } -Id 'SC-0003' | Out-Null
      (Get-Inbox).EndsWith("  Last line, no newline`n`n  Added 2026-12-21 20:15 by Pat:`n  More.") | Should -BeTrue
      Get-Outside (Get-Inbox) 'SC-0003' | Should -BeExactly (Get-Outside $script:Sample 'SC-0003')
    }

    It 'replaces text literally, across lines, and keeps the old text in the record' {
      Update-Item @{ ReplaceText = "is right.`nLine two"; NewText = "costs `$1 & `$0.`nThis line" } | Out-Null
      Assert-Contains "  Line one costs `$1 & `$0.`r`n  This line is wrong.`r`n"
      Assert-Contains "  > Replaced description text:`n  > is right.`n  > Line two`n- **Description**"
      Get-Outside (Get-Inbox) 'SC-0002' | Should -BeExactly (Get-Outside $script:Sample 'SC-0002')
    }

    It 'removes whole lines, and text that was copied with its indent' {
      Update-Item @{ RemoveText = "  Line two is wrong.`n  ## SC-0003 only looks like a heading" } | Out-Null
      Assert-Contains "  Line one is right.`r`n  - **Status**: Adopted looks"
      Assert-Contains "  > Removed description text:`n  > Line two is wrong.`n  > ## SC-0003 only looks like a heading`n"
      Get-Outside (Get-Inbox) 'SC-0002' | Should -BeExactly (Get-Outside $script:Sample 'SC-0002')
    }

    It 'removes part of a line' {
      Update-Item @{ RemoveText = ' looks like a field' } | Out-Null
      Assert-Contains "  - **Status**: Adopted`r`n  same same"
    }

    It 'does not repeat field syntax when it records removed text' {
      Update-Item @{ RemoveText = '- **Status**: Adopted looks like a field' } | Out-Null
      Assert-Contains '  > - \*\*Status**: Adopted looks like a field'
    }

    It 'refuses text that is <Case>' -ForEach @(
      @{ Case = 'missing'; Text = 'not there'; Message = '*was not found*' }
      @{ Case = 'different in case'; Text = 'line one'; Message = '*was not found*' }
      @{ Case = 'repeated'; Text = 'same'; Message = '*occurs 2 times*' }
      @{ Case = 'only in another field'; Text = 'Old area'; Message = '*was not found*' }
      @{ Case = 'only in another item'; Text = 'Settled text.'; Message = '*was not found*' }
    ) {
      Assert-Refused @{ RemoveText = $Text } $Message
      Assert-Refused @{ ReplaceText = $Text; NewText = 'x' } $Message
    }

    It 'counts overlapping matches as more than one' {
      Set-Inbox $script:Sample.Replace('same same', 'aaa')
      Assert-Refused @{ RemoveText = 'aa' } '*occurs 2 times*'
    }

    It 'refuses to empty a description' {
      Assert-Refused @{ RemoveText = 'Last line, no newline' } '*without a description*' -Id 'SC-0003'
    }

    It 'refuses a replacement that would create a heading or a field' {
      Set-Inbox $script:Sample.Replace("  same same`r`n", "unindented`r`n")
      Assert-Refused @{ ReplaceText = 'unindented'; NewText = '## SC-0777' } '*heading*'
      Assert-Refused @{ ReplaceText = 'unindented'; NewText = '- **Status**: Done' } '*add or remove a field*'
    }

    It 'refuses a heading written with <Case>, which would change the next ID' -ForEach @(
      @{ Case = 'a line break'; Text = "##`nSC-9990" }
      @{ Case = 'a non-breaking space'; Text = "##$([char]0xA0)SC-9990" }
    ) {
      Set-Inbox $script:Sample.Replace("  same same`r`n", "unindented`r`n")
      Assert-Refused @{ ReplaceText = 'unindented'; NewText = $Text } '*heading*'
    }

    It 'refuses text that the planning tools would read as a missing <Field>' -ForEach @(@{ Field = 'Tags' }, @{ Field = 'DeferredReason' }) {
      Assert-Refused @{ AddText = "Note`n- **$Field**: Wrong" } "*read it as the item's $Field*" -Id 'SC-0003'
    }

    It 'accepts the same text when the item already has that field' {
      (Update-Item @{ AddText = "Note`n- **Tags**: Other" }).Updated | Should -BeTrue
    }

    It 'refuses comment markers, and breaks them up in the record' {
      foreach ($marker in '<!--', '-->', '<!-- x -->') {
        Assert-Refused @{ AddText = "a $marker b" } '*can hide other items*'
        Assert-Refused @{ Title = "a $marker b" } '*can hide other items*'
      }
      Set-Inbox $script:Sample.Replace('  same same', '  <!-- hidden --> shown')
      Assert-Refused @{ RemoveText = '-->' } '*without its partner*'
      Update-Item @{ RemoveText = '<!-- hidden -->' } | Out-Null
      Assert-Contains '  > <\!-- hidden --\>'
    }

    It 'refuses status-like text ahead of the real Status' {
      Set-Inbox "## SC-0002`n- **Title**: T`n- **Description**: >`n  Text`n- **Status**: Inbox`n"
      Assert-Refused @{ AddText = '- **Status**: Done' } '*would read it as the item*'
      (Update-Item @{ AddText = 'Fine' }).Updated | Should -BeTrue
    }
  }

  Context 'fields' {
    It 'changes every editable field and records the previous values' {
      $result = Update-Item @{ Title = 'Better $1 title'; Repo = 'AceCommander'; Context = 'New area'; InitialSize = 'XL'; Tags = 'Three', 'Four' }
      $result.Changes.Count | Should -Be 5
      $record = "- **Amended**: 2026-12-21 20:15 by Pat; changed Title, changed Repo, changed Context, changed InitialSize, changed Tags`n" +
        "  > Title was: Second idea`n  > Repo was: Cross-Repo`n  > Context was: Old area`n  > InitialSize was: M`n  > Tags was: One,Two`n"
      $expected = $script:Sample.Replace('Second idea', 'Better $1 title').Replace('Repo**: Cross-Repo', 'Repo**: AceCommander')
      $expected = $expected.Replace('Old area', 'New area').Replace('InitialSize**: M', 'InitialSize**: XL').Replace('One,Two', 'Three,Four')
      $expected = $expected.Replace("- **Status**: Inbox`n", "- **Status**: Inbox`n$record")
      Get-Inbox | Should -BeExactly $expected
    }

    It 'adds missing tags and removes existing tags' {
      Update-Item @{ Tags = 'New' } -Id 'SC-0003' | Out-Null
      Assert-Contains "- **InitialSize**: L`n- **Tags**: New`n- **Status**: Deferred"
      Update-Item @{ Tags = '' } | Out-Null
      Assert-Contains "- **InitialSize**: M`n- **Status**: Inbox`n"
      Assert-Contains "removed Tags`n  > Tags was: One,Two`n"
    }

    It 'keeps earlier amendments, in order' {
      Update-Item @{ Title = 'A'; Reason = 'first' } | Out-Null
      Update-Item @{ Title = 'B'; AddText = 'More'; Reason = 'second' } | Out-Null
      Assert-Contains ("reason: first`n  > Title was: Second idea`n- **Amended**: 2026-12-21 20:15 by Pat; " +
        "changed Title, added description text; reason: second`n  > Title was: A`n- **Description**")
    }

    It 'writes nothing when the values are already present' {
      $result = Update-Item @{ Title = 'Second idea'; ReplaceText = 'Line one'; NewText = 'Line one' }
      $result.Updated | Should -BeFalse
      Get-Inbox | Should -BeExactly $script:Sample
    }

    It 'refuses an unusable request: <Message>' -ForEach @(
      @{ With = @{ Title = ' ' }; Message = '*-Title is required*' }
      @{ With = @{ Title = "a`nb" }; Message = '*single line*' }
      @{ With = @{ Context = 'x - **Status**: Done' }; Message = '*marks a field*' }
      @{ With = @{ AddText = "`n " }; Message = '*-AddText cannot be blank*' }
      @{ With = @{ AddText = 'a'; RemoveText = 'b' }; Message = '*only one of*' }
      @{ With = @{ ReplaceText = 'a' }; Message = '*used together*' }
      @{ With = @{ }; Message = '*Nothing to change*' }
    ) {
      Assert-Refused $With $Message
    }

    It 'requires AmendedBy instead of guessing or prompting' {
      { Update-ScopeCreepIdea -Id 'SC-0002' -AddText 'x' -PlanningRoot $script:Root } | Should -Throw '*-AmendedBy is required*'
    }
  }

  Context 'which item and which status' {
    It 'refuses an unknown, malformed or duplicated ID' {
      Assert-Refused @{ AddText = 'x' } '*was not found*' -Id 'SC-0999'
      Assert-Refused @{ AddText = 'x' } '*must look like*' -Id 'SC-NNNN'
      Set-Inbox ($script:Sample + "`n`n## SC-0002`n- **Status**: Inbox`n")
      Assert-Refused @{ AddText = 'x' } '*2 headings*'
    }

    It 'refuses an item with a repeated field' {
      Set-Inbox $script:Sample.Replace("- **Context**: Old area`n", "- **Context**: Old area`n- **Context**: Again`n")
      Assert-Refused @{ Context = 'x' } "*2 'Context' fields*"
    }

    It 'lets a decided item gain a note but not lose or change text' {
      Assert-Refused @{ Title = 'x' } "*Status 'Adopted'*" -Id 'SC-0001'
      Assert-Refused @{ RemoveText = 'Settled' } "*Status 'Adopted'*" -Id 'SC-0001'
      Assert-Refused @{ Title = 'x'; AddText = 'y' } "*Status 'Adopted'*" -Id 'SC-0001'

      $result = Update-Item @{ AddText = 'Correction.' } -Id 'SC-0001'
      $result.Note | Should -BeLike 'ScopeCreep-Adopted.md*not edited*'
      Assert-Contains "  Settled text.`n`n  Added 2026-12-21 20:15 by Pat:`n  Correction.`n`n---`n`n## SC-0002"
    }

    It 'edits a deferred item in the inbox and leaves the log alone' {
      $log = Join-Path $script:Folder 'ScopeCreep-Deferred.md'
      [System.IO.File]::WriteAllText($log, "### SC-0003 — Third idea`n")
      $result = Update-Item @{ Title = 'Renamed' } -Id 'SC-0003'
      $result.Updated | Should -BeTrue
      $result.Note | Should -BeLike 'ScopeCreep-Deferred.md*'
      [System.IO.File]::ReadAllText($log) | Should -BeExactly "### SC-0003 — Third idea`n"
    }
  }

  Context 'file safety' {
    It 'writes nothing under -WhatIf' {
      $result = Update-Item @{ AddText = 'x'; WhatIf = $true }
      $result.Updated | Should -BeFalse
      $result.Changes | Should -Be @('added description text')
      Get-Inbox | Should -BeExactly $script:Sample
    }

    It 'keeps a byte-order mark and refuses invalid UTF-8' {
      Set-Inbox ([char]0xFEFF + $script:Sample)
      Update-Item @{ AddText = 'x' } | Out-Null
      [System.IO.File]::ReadAllBytes($script:Inbox)[0..3] | Should -Be @(0xEF, 0xBB, 0xBF, 0x23)

      $bad = [byte[]](@($script:Utf8.GetBytes($script:Sample)) + 0xFF)
      [System.IO.File]::WriteAllBytes($script:Inbox, $bad)
      { Update-Item @{ AddText = 'x' } } | Should -Throw '*not valid UTF-8*'
      [System.IO.File]::ReadAllBytes($script:Inbox) | Should -Be $bad
    }

    It 'does not overwrite a change made after the file was read' {
      Mock Get-Date { [System.IO.File]::AppendAllText($script:Inbox, "`nSomeone else"); '2026-12-21 20:15' }
      { Update-Item @{ AddText = 'x' } } | Should -Throw '*changed by someone else*'
      Get-Inbox | Should -BeExactly ($script:Sample + "`nSomeone else")
    }

    It 'puts back a change made between the last check and the swap' {
      $script:compareCount = 0
      Mock Test-ByteArrayEqual {
        $script:compareCount++
        if ($script:compareCount -eq 1) {
          [System.IO.File]::WriteAllText("$($script:Inbox).other", 'Their version')
          [System.IO.File]::Replace("$($script:Inbox).other", $script:Inbox, [NullString]::Value)
          return $true
        }
        return [System.Linq.Enumerable]::SequenceEqual([byte[]]$First, [byte[]]$Second)
      }
      { Update-Item @{ AddText = 'x' } } | Should -Throw '*Their version was kept*'
      Get-Inbox | Should -BeExactly 'Their version'
      @(Get-ChildItem -LiteralPath $script:Folder).Count | Should -Be 1
    }

    It 'leaves the original intact when the file is <Case>' -ForEach @(
      @{ Case = 'open for writing elsewhere'; Access = 'ReadWrite'; Share = 'ReadWrite, Delete' }
      @{ Case = 'held so that it cannot be replaced'; Access = 'Read'; Share = 'ReadWrite' }
    ) {
      $handle = [System.IO.FileStream]::new($script:Inbox, [System.IO.FileMode]::Open, [System.IO.FileAccess]$Access, [System.IO.FileShare]$Share)
      try { { Update-Item @{ AddText = 'x' } } | Should -Throw } finally { $handle.Dispose() }
      Get-Inbox | Should -BeExactly $script:Sample
      @(Get-ChildItem -LiteralPath $script:Folder).Count | Should -Be 1
    }
  }

  Context '-GitCommit' {
    BeforeEach {
      git -C $script:Root init --quiet
      git -C $script:Root config user.name 'Test'
      git -C $script:Root config user.email 'test@example.invalid'
      git -C $script:Root config core.autocrlf false
      git -C $script:Root config commit.gpgsign false
      git -C $script:Root config core.hooksPath (Join-Path $script:Root 'no-hooks')
      git -C $script:Root add -A
      git -C $script:Root commit --quiet -m 'start'
    }

    It 'commits the inbox and leaves other staged files alone' {
      Set-Content -LiteralPath (Join-Path $script:Root 'other.txt') -Value 'staged'
      git -C $script:Root add other.txt
      $result = Update-Item @{ AddText = 'x'; GitCommit = $true }
      $result.GitCommitted | Should -BeTrue
      git -C $script:Root show --name-only --format=%s HEAD | Where-Object { $_ } |
        Should -Be @('chore(inbox): amend SC-0002 - added description text', 'ScopeCreepManagement/ScopeCreep-Inbox.md')
      git -C $script:Root status --porcelain | Should -Be 'A  other.txt'
    }

    It 'refuses when the inbox already has uncommitted changes' {
      Set-Inbox ($script:Sample + "`nSomeone else")
      { Update-Item @{ AddText = 'x'; GitCommit = $true } } | Should -Throw '*already has uncommitted changes*'
      Get-Inbox | Should -BeExactly ($script:Sample + "`nSomeone else")
    }

    It 'neither writes nor commits under -WhatIf' {
      (Update-Item @{ AddText = 'x'; GitCommit = $true; WhatIf = $true }).GitCommitted | Should -BeFalse
      git -C $script:Root status --porcelain | Should -BeNullOrEmpty
      git -C $script:Root rev-list --count HEAD | Should -Be '1'
    }
  }

  Context 'a copy of the real inbox' {
    It 'changes only the named item' -ForEach $realCases -AllowNullOrEmptyForEach {
      [System.IO.File]::Copy($RealInbox, $script:Inbox, $true)
      $text = Get-Inbox
      $open = @([regex]::Split($text, '(?m)(?=^## )') | Where-Object { $_ -match '(?m)^- \*\*Status\*\*: Inbox\r?$' } |
          ForEach-Object { if ($_ -match '^## (SC-\d{4})\r?\n') { $Matches[1] } } | Group-Object | Where-Object Count -EQ 1 | ForEach-Object Name)
      $open.Count | Should -BeGreaterThan 2
      foreach ($id in @($open[0], $open[[int]($open.Count / 2)], $open[-1])) {
        $before = Get-Inbox
        (Update-Item @{ AddText = "Unique marker 5d1c.`nSecond line"; Title = 'Changed title' } -Id $id).Updated | Should -BeTrue
        (Update-Item @{ RemoveText = 'Unique marker 5d1c.' } -Id $id).Updated | Should -BeTrue
        $after = Get-Inbox
        $after -ceq $before | Should -BeFalse
        (Get-Outside $after $id) -ceq (Get-Outside $before $id) | Should -BeTrue
      }
    }
  }
}
