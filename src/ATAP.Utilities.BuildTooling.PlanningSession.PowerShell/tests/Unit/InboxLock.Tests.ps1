BeforeAll {
  . "$PSScriptRoot\PlanningSessionTestHelpers.ps1"
  $script:ModuleRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
  $script:Sources = @(
    "$script:ModuleRoot\..\ATAP.Utilities.BuildTooling.GitWorktree.PowerShell\public\Resolve-PlanningWorktreeRoot.ps1"
    (Get-ChildItem -LiteralPath "$script:ModuleRoot\private" -Filter '*.ps1').FullName
    "$script:ModuleRoot\public\Add-ScopeCreepIdea.ps1"
    "$script:ModuleRoot\public\Update-ScopeCreepIdea.ps1"
    "$script:ModuleRoot\public\Close-ScopeCreepIdea.ps1"
    "$script:ModuleRoot\public\Complete-PlanningSession.ps1"
  )
  foreach ($source in $script:Sources) { . $source }

  # Give every call in this file its own lock name, so that a test run never holds up real use.
  $script:LockSource = "$script:ModuleRoot\private\Enter-ScopeCreepLock.ps1"
  $script:LockName = "Global\ATAP-Test-$([guid]::NewGuid().ToString('N'))"
  $global:PSDefaultParameterValues['Enter-ScopeCreepLock:Name'] = $script:LockName

  function Wait-ForFile {
    param([string]$Path, [int]$Seconds = 40)
    $clock = [System.Diagnostics.Stopwatch]::StartNew()
    while (-not [System.IO.File]::Exists($Path)) {
      if ($clock.Elapsed.TotalSeconds -gt $Seconds) { throw "Timed out waiting for $Path" }
      Start-Sleep -Milliseconds 50
    }
  }
  function New-TestInbox {
    param([int]$Count)
    "# Inbox`n" + (-join (1..$Count | ForEach-Object {
          "`n## SC-{0:D4}`n- **Title**: Idea {0}`n- **InitialSize**: S`n- **Status**: Inbox`n- **Description**: >`n  Text {0}`n" -f $_ }))
  }
}

AfterAll { $global:PSDefaultParameterValues.Remove('Enter-ScopeCreepLock:Name') }

Describe 'Enter-ScopeCreepLock' -Tag 'Unit' {
  It 'ends the wait with a clear error, and is free again after release' {
    $path = Join-Path $TestDrive 'timeout.md'
    $job = Start-ThreadJob -ArgumentList $script:LockSource, $script:LockName, $path -ScriptBlock {
      param($Source, $LockName, $Path)
      . $Source
      $lock = Enter-ScopeCreepLock -Name $LockName
      [System.IO.File]::WriteAllText("$Path.held", '')
      Start-Sleep -Seconds 3
      $lock.ReleaseMutex(); $lock.Dispose()
    }
    Wait-ForFile "$path.held"
    { Enter-ScopeCreepLock -TimeoutSeconds 1 } | Should -Throw '*more than 1 seconds*Nothing was changed*'
    $job | Receive-Job -Wait -AutoRemoveJob
    $lock = Enter-ScopeCreepLock -TimeoutSeconds 1
    $lock.ReleaseMutex(); $lock.Dispose()
  }

  It 'passes to a waiting caller when the process that holds it is killed' {
    $path = Join-Path $TestDrive 'killed.md'
    $script = Join-Path $TestDrive 'killed.ps1'
    Set-Content -LiteralPath $script -Value @(
      "param(`$Source, `$LockName, `$Path)"
      ". `$Source"
      "`$lock = Enter-ScopeCreepLock -Name `$LockName"
      "[System.IO.File]::WriteAllText(`"`$Path.held`", '')"
      'Start-Sleep -Seconds 60')
    $process = Start-Process -FilePath (Get-Process -Id $PID).Path -PassThru -WindowStyle Hidden -ArgumentList @(
      '-NonInteractive', '-File', "`"$script`"", "`"$script:LockSource`"", $script:LockName, "`"$path`"")
    try {
      Wait-ForFile "$path.held"
      { Enter-ScopeCreepLock -TimeoutSeconds 1 } | Should -Throw '*more than 1 seconds*'
      # Someone must be waiting at that moment; otherwise Windows simply discards the lock.
      $waiter = Start-ThreadJob -ArgumentList $script:LockSource, $script:LockName, $path -ScriptBlock {
        param($Source, $LockName, $Path)
        . $Source
        [System.IO.File]::WriteAllText("$Path.waiting", '')
        $lock = Enter-ScopeCreepLock -Name $LockName -TimeoutSeconds 20
        $lock.ReleaseMutex(); $lock.Dispose()
        'entered'
      }
      Wait-ForFile "$path.waiting"
      Start-Sleep -Seconds 1
      $waiter.State | Should -Be 'Running'
    } finally { $process.Kill(); $process.WaitForExit() }
    $waiter | Receive-Job -Wait -AutoRemoveJob | Should -Be 'entered'
  }
}

Describe 'Every writer waits for the inbox lock' -Tag 'Unit' {
  It '<Name> keeps a change that was being saved when it started' -ForEach @(
    @{ Name = 'Update-ScopeCreepIdea'; Expected = '*Added*by Pat:*'; Run = {
        param($Root) Update-ScopeCreepIdea -Id SC-0001 -AmendedBy Pat -AddText 'More' -PlanningRoot $Root -Confirm:$false }
    }
    @{ Name = 'Close-ScopeCreepIdea'; Expected = '*closed as Completed*'; Run = {
        param($Root) Close-ScopeCreepIdea -Id SC-0001 -ClosedBy Pat -Reason 'Built' -PlanningRoot $Root -Confirm:$false }
    }
    @{ Name = 'Add-ScopeCreepIdea'; Expected = '*## SC-0004*Title*: Added later*'; Run = {
        param($Root) Add-ScopeCreepIdea -Title 'Added later' -SuggestedBy Pat -Repo Cross-Repo -Context C -InitialSize S -Tags T -Description D -PlanningRoot $Root -Confirm:$false }
    }
    @{ Name = 'Complete-PlanningSession'; Expected = '*: Adopted*'; Run = {
        param($Root) Complete-TestSession $Root "### SC-0001 — Idea`n`n**Decision**: Adopt`n" }
    }
  ) {
    $root = Join-Path $TestDrive $Name
    New-PlanningCopy $root (New-TestInbox 2)
    $inbox = Join-Path $root 'ScopeCreepManagement\ScopeCreep-Inbox.md'
    # The holder reads, pauses, then writes back what it read plus a new item.
    $job = Start-ThreadJob -ArgumentList $script:LockSource, $script:LockName, $inbox, "$root.held" -ScriptBlock {
      param($Source, $LockName, $Path, $Signal)
      . $Source
      $lock = Enter-ScopeCreepLock -Name $LockName
      $text = [System.IO.File]::ReadAllText($Path)
      [System.IO.File]::WriteAllText($Signal, '')
      Start-Sleep -Seconds 2
      [System.IO.File]::WriteAllText($Path, "$text`n## SC-0003`n- **Title**: From the holder`n- **Status**: Inbox`n- **Description**: >`n  Text`n")
      $lock.ReleaseMutex(); $lock.Dispose()
    }
    Wait-ForFile "$root.held"
    & $Run $root | Out-Null
    $job | Receive-Job -Wait -AutoRemoveJob

    $text = [System.IO.File]::ReadAllText($inbox)
    $text | Should -BeLike '*From the holder*'
    $text | Should -BeLike $Expected
  }
}

Describe 'The folder search waits for the inbox lock' -Tag 'Unit' {
  It '<Name> <Case> finds the right list while its inbox is absent during a save' -ForEach @(
    foreach ($name in 'Update-ScopeCreepIdea', 'Add-ScopeCreepIdea') {
      @{ Name = $name; Case = 'without -PlanningRoot'; Explicit = $false }
      @{ Name = $name; Case = 'with -PlanningRoot'; Explicit = $true }
    }
  ) {
    # A sprint list, a stable list the search would fall back to, and the function in a folder beside them.
    $parent = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
    $sprint = Join-Path $parent '_Planning-wt-2-Sprint-0002-work-items'
    $stable = Join-Path $parent '_Planning'
    foreach ($folder in $sprint, $stable) {
      New-Item -ItemType Directory -Path "$folder\ScopeCreepManagement" | Out-Null
      [System.IO.File]::WriteAllText("$folder\ScopeCreepManagement\ScopeCreep-Inbox.md", (New-TestInbox 1))
    }
    Set-Content -LiteralPath "$parent\Overview.Sprint.0002.code-workspace" -Value '{"folders":[{"path":"_Planning-wt-2-Sprint-0002-work-items"}]}'
    New-Item -ItemType Directory -Path "$parent\a\b\c\public" | Out-Null
    Copy-Item -LiteralPath "$script:ModuleRoot\public\$Name.ps1" -Destination "$parent\a\b\c\public"
    . "$parent\a\b\c\public\$Name.ps1"

    $inbox = "$sprint\ScopeCreepManagement\ScopeCreep-Inbox.md"
    $job = Start-ThreadJob -ArgumentList $script:LockSource, $script:LockName, $inbox -ScriptBlock {
      param($Source, $LockName, $Path)
      . $Source
      $lock = Enter-ScopeCreepLock -Name $LockName
      [System.IO.File]::Move($Path, "$Path.away")
      Start-Sleep -Seconds 2
      [System.IO.File]::Move("$Path.away", $Path)
      $lock.ReleaseMutex(); $lock.Dispose()
    }
    Wait-ForFile "$inbox.away"
    $arguments = if ($Name -like 'Update*') {
      @{ Id = 'SC-0001'; AmendedBy = 'Pat'; AddText = 'New text' }
    } else {
      @{ Title = 'New text'; SuggestedBy = 'Pat'; Repo = 'Cross-Repo'; Context = 'C'; InitialSize = 'S'; Tags = 'T'; Description = 'D' }
    }
    if ($Explicit) { $arguments.PlanningRoot = $sprint }
    Push-Location -LiteralPath $TestDrive
    try { & $Name @arguments -Confirm:$false | Out-Null } finally { Pop-Location; $job | Receive-Job -Wait -AutoRemoveJob }

    [System.IO.File]::ReadAllText($inbox) | Should -BeLike '*New text*'
    [System.IO.File]::ReadAllText("$stable\ScopeCreepManagement\ScopeCreep-Inbox.md") | Should -BeExactly (New-TestInbox 1)
  }
}

Describe 'Competing processes' -Tag 'Unit' {
  It 'loses no save that was reported as done, and refuses none' {
    $root = Join-Path $TestDrive 'competing'
    New-PlanningCopy $root (New-TestInbox 12)
    $inbox = Join-Path $root 'ScopeCreepManagement\ScopeCreep-Inbox.md'

    $worker = Join-Path $TestDrive 'worker.ps1'
    Set-Content -LiteralPath $worker -Value (@("param(`$Kind, `$Name, `$Root, `$Folder)", "`$ErrorActionPreference = 'Stop'", "`$PSDefaultParameterValues = @{ 'Enter-ScopeCreepLock:Name' = '$script:LockName' }", ". '$PSScriptRoot\PlanningSessionTestHelpers.ps1'") +
      @($script:Sources | ForEach-Object { ". '$_'" }) + @'
[System.IO.File]::WriteAllText("$Folder\$Name.ready", '')
while (-not [System.IO.File]::Exists("$Folder\go")) { Start-Sleep -Milliseconds 10 }
$report = foreach ($i in 1..10) {
  $mark = "mark-$Name-$i."
  try {
    switch ($Kind) {
      'Update' { $done = (Update-ScopeCreepIdea -Id ('SC-{0:D4}' -f (1 + $i % 2)) -AmendedBy $Name -AddText $mark -PlanningRoot $Root -Confirm:$false).Updated }
      'Add' { $done = [bool](Add-ScopeCreepIdea -Title $mark -SuggestedBy $Name -Repo Cross-Repo -Context C -InitialSize S -Tags T -Description D -PlanningRoot $Root -Confirm:$false) }
      'Complete' { Complete-TestSession $Root "### SC-$('{0:D4}' -f (2 + $i)) — Idea`n`n**Decision**: Defer`n- DeferredReason: $mark`n" | Out-Null; $done = $true }
    }
    if ($done) { "DONE $mark" } else { "FAIL $mark not updated" }
  } catch { "FAIL $mark $($_.Exception.Message)" }
}
[System.IO.File]::WriteAllLines("$Folder\$Name.report", [string[]]$report)
'@)
    $folder = New-Item -ItemType Directory -Path (Join-Path $TestDrive 'signals')
    $names = [ordered]@{ u1 = 'Update'; u2 = 'Update'; u3 = 'Update'; a1 = 'Add'; a2 = 'Add'; c1 = 'Complete' }
    $processes = foreach ($name in $names.Keys) {
      Start-Process -FilePath (Get-Process -Id $PID).Path -PassThru -WindowStyle Hidden -ArgumentList @(
        '-NonInteractive', '-File', "`"$worker`"", $names[$name], $name, "`"$root`"", "`"$folder`"")
    }
    try {
      foreach ($name in $names.Keys) { Wait-ForFile (Join-Path $folder "$name.ready") }
      [System.IO.File]::WriteAllText((Join-Path $folder 'go'), '')
      foreach ($name in $names.Keys) { Wait-ForFile (Join-Path $folder "$name.report") 60 }
    } finally {
      foreach ($process in $processes) { if (-not $process.WaitForExit(10000)) { $process.Kill() } }
    }

    $report = @($names.Keys | ForEach-Object { [System.IO.File]::ReadAllLines((Join-Path $folder "$_.report")) })
    $text = [System.IO.File]::ReadAllText($inbox)
    $done = @($report | Where-Object { $_ -clike 'DONE *' } | ForEach-Object { $_.Substring(5) })
    @($done | Where-Object { -not $text.Contains($_) }) | Should -BeNullOrEmpty -Because 'these were reported as done'
    @($report | Where-Object { $_ -cnotlike 'DONE *' }) | Should -BeNullOrEmpty
    $done.Count | Should -Be 60
    $ids = @([regex]::Matches($text, '(?m)^## (SC-\d{4})') | ForEach-Object { $_.Groups[1].Value })
    $ids.Count | Should -Be 32
    @($ids | Select-Object -Unique).Count | Should -Be 32
    @(Get-ChildItem -LiteralPath (Split-Path $inbox)).Count | Should -Be 3
  }
}
