# Sprint 0017 Task 17.84: the checks on the Codex program and its configuration files. Made-up files only.

#Requires -Module @{ ModuleName = 'Pester'; ModuleVersion = '6.2.0' }

BeforeAll {
  . (Join-Path $PSScriptRoot '..\..\private\Resolve-AceOutpostCodexApiSettings.ps1')
}

Describe 'Resolve-AceOutpostCodexApiSettings' -Tag 'Unit' {
  BeforeEach {
    $script:base = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
    $script:places = @{
      User = Join-Path $script:base 'home\config.toml'; System = Join-Path $script:base 'system\config.toml'
      Folder = Join-Path $script:base 'work\inner\.codex\config.toml'; Parent = Join-Path $script:base 'work\.codex\config.toml'
    }
    foreach ($file in $script:places.Values) { $null = New-Item -ItemType Directory -Path (Split-Path $file) -Force }
    $program = Join-Path $script:base 'codex.exe'
    Set-Content -LiteralPath $program -Value 'stand-in'
    $script:check = @{
      HarnessPath = $program; WorkingDirectory = Join-Path $script:base 'work\inner'; CodexHome = Join-Path $script:base 'home'
      SystemDirectory = Join-Path $script:base 'system'; ApprovedSha256 = (Get-FileHash -LiteralPath $program).Hash
    }
  }

  It 'returns the hash and the standard limit when there are no files' {
    $result = Resolve-AceOutpostCodexApiSettings @check
    $result.HarnessSha256 | Should -Be $check.ApprovedSha256
    $result.ContextWindow | Should -Be 272000
  }

  It 'refuses a program that was not tested' {
    Add-Content -LiteralPath $check.HarnessPath -Value 'changed'
    { Resolve-AceOutpostCodexApiSettings @check } | Should -Throw '*not the version tested for API credits*'
    $check.Remove('ApprovedSha256')
    { Resolve-AceOutpostCodexApiSettings @check } | Should -Throw '*not the version tested for API credits*'
  }

  It 'refuses any requirements file' {
    Set-Content -LiteralPath (Join-Path $check.SystemDirectory 'requirements.toml') -Value ''
    { Resolve-AceOutpostCodexApiSettings @check } | Should -Throw '*ranks above*'
  }

  It 'reads the <Place> configuration' -ForEach @(@{ Place = 'User' }, @{ Place = 'System' }, @{ Place = 'Folder' }, @{ Place = 'Parent' }) {
    Set-Content -LiteralPath $places[$Place] -Value "[model_providers.atap-metered-api]`nenv_key = `"secret-looking`""
    $message = try { Resolve-AceOutpostCodexApiSettings @check } catch { "$_" }
    $message | Should -BeLike '*contains the provider atap-metered-api*'
    $message | Should -Not -Match 'secret-looking'
  }

  It 'refuses <Text>' -ForEach @(
    @{ Text = 'profile = "x"' }, @{ Text = '  "profile"="x"' }, @{ Text = '[permissions.work.network]' }, @{ Text = '[ permissions ]' }
    @{ Text = 'permissions.work.network.enabled = true' }, @{ Text = 'permissions = { a = 1 }' }, @{ Text = '["permissions".work]' }
  ) {
    Set-Content -LiteralPath $places.User -Value "model = `"m`"`n$Text"
    { Resolve-AceOutpostCodexApiSettings @check } | Should -Throw '*cannot start with it*'
  }

  It 'accepts settings that the command line replaces, and comments' {
    Set-Content -LiteralPath $places.User -Value "# profile = `"x`"`nmodel_provider = `"openai`"`nservice_tier = `"fast`"`ndefault_permissions = `":workspace`"`n[profiles.x]`nmodel = `"m`"`n[features]`nfast_mode = true`n# model_context_window = 5"
    (Resolve-AceOutpostCodexApiSettings @check).ContextWindow | Should -Be 272000
  }

  It 'refuses an agent role that sets <Text>, in the <Place> folder' -ForEach @(
    @{ Place = 'User'; Text = 'model = "secret-looking"' }, @{ Place = 'System'; Text = 'service_tier="secret-looking"' }
    @{ Place = 'Folder'; Text = '"model" = "secret-looking"' }, @{ Place = 'Parent'; Text = "  'service_tier' = 'secret-looking'" }
  ) {
    # Codex reads the folders below agents too, also where there is no config.toml.
    $role = New-Item -ItemType File -Force -Path (Join-Path (Split-Path $places[$Place]) 'agents\team\role.toml')
    Set-Content -LiteralPath $role -Value "name = `"r`"`ndescription = `"d`"`n$Text"
    $message = try { Resolve-AceOutpostCodexApiSettings @check } catch { "$_" }
    $message | Should -BeLike '*role.toml* sets *cannot start with it*'
    $message | Should -Not -Match 'secret-looking'
  }

  It 'refuses an agent role that is declared with its own file: <_>' -ForEach "[agents.x]`nconfig_file = `"D:/elsewhere/x.toml`"", 'agents = { x = { "config_file" = "x.toml" } }' {
    Set-Content -LiteralPath $places.User -Value $_
    { Resolve-AceOutpostCodexApiSettings @check } | Should -Throw '*an agent role with its own config_file*'
  }

  It 'accepts an agent role that does not choose a model or tier' {
    $role = New-Item -ItemType File -Force -Path (Join-Path (Split-Path $places.User) 'agents\role.toml')
    Set-Content -LiteralPath $role -Value "name = `"r`"`n# model = `"x`"`nmodel_reasoning_effort = `"low`"`nsandbox_mode = `"read-only`"`ndeveloper_instructions = `"use the model = x`""
    Set-Content -LiteralPath $places.User -Value "[agents]`nmax_depth = 1`n[agents.x]`ndescription = `"d`""
    { Resolve-AceOutpostCodexApiSettings @check } | Should -Not -Throw
  }

  It 'refuses a <Type> as the working folder, and a folder below it' -ForEach @(@{ Type = 'Junction' }, @{ Type = 'SymbolicLink' }) {
    try {
      $link = New-Item -ItemType $Type -Path (Join-Path $script:base "link-$Type") -Target (Join-Path $script:base 'work') -ErrorAction Stop
    } catch [System.UnauthorizedAccessException] {
      # The BuildMaster service account may not create symbolic links. Every account may create a junction.
      if ($Type -ne 'SymbolicLink') { throw }
      Set-ItResult -Skipped -Because 'this account may not create symbolic links'; return
    }
    foreach ($folder in $link.FullName, (Join-Path $link.FullName 'inner')) {
      $check.WorkingDirectory = $folder
      { Resolve-AceOutpostCodexApiSettings @check } | Should -Throw "*'$($link.FullName)' is a link*"
    }
  }

  It 'accepts a cloud folder, which has a reparse point but is not a link' {
    # This repository lies in Dropbox on the development computers. Elsewhere there is no such folder.
    $folder = [System.IO.DirectoryInfo]::new($PSScriptRoot)
    while ($folder -and -not ($folder.Attributes -band [System.IO.FileAttributes]::ReparsePoint)) { $folder = $folder.Parent }
    if (-not $folder) { Set-ItResult -Skipped -Because 'the repository is not in a cloud folder'; return }
    $check.WorkingDirectory = $PSScriptRoot
    (Resolve-AceOutpostCodexApiSettings @check).ContextWindow | Should -BeLessOrEqual 272000
  }

  It 'lowers the context window but never raises it: <Values> gives <Expected>' -ForEach @(
    @{ Values = '100_000'; Expected = 100000 }, @{ Values = '872000'; Expected = 272000 }, @{ Values = '150000 # note', '90000'; Expected = 90000 }
  ) {
    Set-Content -LiteralPath $places.User -Value "model_context_window = $(@($Values)[0])"
    if (@($Values).Count -gt 1) { Set-Content -LiteralPath $places.Parent -Value "[profiles.x]`nmodel_context_window=$(@($Values)[1])" }
    (Resolve-AceOutpostCodexApiSettings @check).ContextWindow | Should -Be $Expected
  }

  It 'refuses a context window that it cannot read: <_>' -ForEach '0x10', '0', '-5', '"9"', '99999999999999' {
    Set-Content -LiteralPath $places.User -Value "model_context_window = $_"
    { Resolve-AceOutpostCodexApiSettings @check } | Should -Throw '*not a plain number*'
  }
}
