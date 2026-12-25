# Sprint 0017 Task 17.84: the non-secret file that names the OpenAI project and key. Made-up values only.

#Requires -Module @{ ModuleName = 'Pester'; ModuleVersion = '6.2.0' }

BeforeAll {
  . (Join-Path $PSScriptRoot '..\..\private\Resolve-AceOutpostCodexApiBinding.ps1')
  if (Get-Module -ListAvailable -Name PSFramework) { Import-Module PSFramework -ErrorAction SilentlyContinue }

  function New-TestBinding([hashtable]$With = @{}, [string[]]$Without = @()) {
    $binding = [ordered]@{
      schemaVersion = 1; endpoint = 'https://api.openai.com/v1/responses'; organizationId = 'org-MadeUp1'; organizationHeader = $null
      projectId = 'proj_MadeUp1'; keyId = 'key_MadeUp1'; keySha256 = 'ab' * 32; monthlyLimitUsd = 1; allowedModels = @('model-a')
      allowedServiceTiers = @('default'); allowedHostedTools = @()
    }
    foreach ($name in $With.Keys) { $binding[$name] = $With[$name] }
    foreach ($name in $Without) { $binding.Remove($name) }
    $path = Join-Path $TestDrive ([guid]::NewGuid().ToString('N') + '.json')
    ConvertTo-Json -InputObject $binding -Depth 4 | Set-Content -LiteralPath $path
    $path
  }
}

Describe 'Resolve-AceOutpostCodexApiBinding' -Tag 'Unit' {
  BeforeEach {
    # Files in TestDrive belong to the test user; model the access rules of the real Public folder.
    $script:sddl = 'O:BAG:BAD:PAI(A;;FA;;;SY)(A;;FA;;;BA)(A;;0x1200a9;;;BU)'
    Mock Get-Acl { $s = [System.Security.AccessControl.FileSecurity]::new(); $s.SetSecurityDescriptorSddlForm($script:sddl); $s }
  }

  It 'returns the values and the digest of the file' {
    $path = New-TestBinding @{ organizationHeader = 'made-up-org'; allowedModels = @('model-a', 'model-b.1') }
    $result = Resolve-AceOutpostCodexApiBinding -Path $path
    $result.Endpoint | Should -BeExactly 'https://api.openai.com/v1/responses'
    $result.OrganizationId | Should -BeExactly 'org-MadeUp1'
    $result.OrganizationHeader | Should -BeExactly 'made-up-org'
    $result.ProjectId | Should -BeExactly 'proj_MadeUp1'
    $result.KeyId | Should -BeExactly 'key_MadeUp1'
    $result.KeySha256 | Should -BeExactly ('AB' * 32)
    $result.MonthlyLimitUsd | Should -Be 1
    $result.AllowedModels | Should -Be @('model-a', 'model-b.1')
    $result.BindingSha256 | Should -Be (Get-FileHash -LiteralPath $path).Hash
  }

  It 'accepts one model and no organization header' {
    $result = Resolve-AceOutpostCodexApiBinding -Path (New-TestBinding)
    , $result.AllowedModels | Should -BeOfType [string[]]
    $result.AllowedModels.Count | Should -Be 1
    $result.OrganizationHeader | Should -BeNullOrEmpty
    , $result.AllowedServiceTiers | Should -BeOfType [string[]]
    $result.AllowedServiceTiers | Should -Be 'default'
    , $result.AllowedHostedTools | Should -BeOfType [string[]]
    $result.AllowedHostedTools.Count | Should -Be 0
  }

  It 'accepts a key ID that is <Label>' -ForEach @(@{ Label = 'null'; With = @{ keyId = $null }; Without = @() }, @{ Label = 'missing'; With = @{}; Without = 'keyId' }) {
    $result = Resolve-AceOutpostCodexApiBinding -Path (New-TestBinding -With $With -Without $Without)
    $result.KeyId | Should -BeNullOrEmpty
    $result.KeySha256 | Should -BeExactly ('AB' * 32)
  }

  It 'keeps the order of the models, because the first one is the default' {
    (Resolve-AceOutpostCodexApiBinding -Path (New-TestBinding @{ allowedModels = @('model-z', 'model-a') })).AllowedModels[0] | Should -BeExactly 'model-z'
  }

  It 'refuses an empty key ID' {
    { Resolve-AceOutpostCodexApiBinding -Path (New-TestBinding @{ keyId = '' }) } | Should -Throw '*invalid value in: keyId.'
  }

  It 'returns other tiers and tools that the file allows' {
    $result = Resolve-AceOutpostCodexApiBinding -Path (New-TestBinding @{ allowedServiceTiers = @('default', 'priority'); allowedHostedTools = @('web_search', 'image_generation') })
    $result.AllowedServiceTiers | Should -Be 'default', 'priority'
    $result.AllowedHostedTools | Should -Be 'web_search', 'image_generation'
  }

  It 'refuses an invalid <Field> and does not show the value' -ForEach @(
    @{ Field = 'schemaVersion'; Value = 2 }
    @{ Field = 'schemaVersion'; Value = '1' }
    @{ Field = 'endpoint'; Value = 'https://chatgpt.com/secret-looking' }
    @{ Field = 'endpoint'; Value = 'https://api.openai.com/v1/responses/' }
    @{ Field = 'organizationId'; Value = 'secret-looking' }
    @{ Field = 'organizationId'; Value = "org-secret-looking`n" }
    @{ Field = 'organizationHeader'; Value = "secret-looking`r`nx: y" }
    @{ Field = 'projectId'; Value = 'sk-secret-looking' }
    @{ Field = 'keyId'; Value = 'sk-secret-looking' }
    @{ Field = 'keySha256'; Value = 'sk-secret-looking' }
    @{ Field = 'monthlyLimitUsd'; Value = 0 }
    @{ Field = 'monthlyLimitUsd'; Value = 1001 }
    @{ Field = 'monthlyLimitUsd'; Value = '25' }
    @{ Field = 'monthlyLimitUsd'; Value = $null }
    @{ Field = 'allowedModels'; Value = @() }
    @{ Field = 'allowedModels'; Value = 'secret-looking' }
    @{ Field = 'allowedModels'; Value = @('model-a', 'secret looking') }
    @{ Field = 'allowedServiceTiers'; Value = @() }
    @{ Field = 'allowedServiceTiers'; Value = 'default' }
    @{ Field = 'allowedServiceTiers'; Value = @('default', 'auto') }
    @{ Field = 'allowedServiceTiers'; Value = @('Default') }
    @{ Field = 'allowedServiceTiers'; Value = @('secret-looking') }
    @{ Field = 'allowedHostedTools'; Value = $null }
    @{ Field = 'allowedHostedTools'; Value = 'web_search' }
    @{ Field = 'allowedHostedTools'; Value = @('mcp') }
    @{ Field = 'allowedHostedTools'; Value = @('secret-looking') }
  ) {
    $caught = $null
    try { $null = Resolve-AceOutpostCodexApiBinding -Path (New-TestBinding @{ $Field = $Value }) } catch { $caught = $_ }
    "$caught" | Should -Match "invalid value in: $Field\."
    "$caught" | Should -Not -Match 'secret.looking'
  }

  It 'refuses a missing, unknown or differently cased field' {
    { Resolve-AceOutpostCodexApiBinding -Path (New-TestBinding -Without 'monthlyLimitUsd') } | Should -Throw '*exactly these fields*'
    { Resolve-AceOutpostCodexApiBinding -Path (New-TestBinding @{ apiKey = 'x' }) } | Should -Throw '*exactly these fields*'
    { Resolve-AceOutpostCodexApiBinding -Path (New-TestBinding @{ apiKey = 'x' } -Without 'keyId') } | Should -Throw '*exactly these fields*'
    # Changed in the text: the table of the helper does not tell the two spellings apart.
    $path = New-TestBinding
    (Get-Content -LiteralPath $path -Raw).Replace('"keyId"', '"KeyID"') | Set-Content -LiteralPath $path
    Get-Content -LiteralPath $path -Raw | Should -MatchExactly '"KeyID"'
    { Resolve-AceOutpostCodexApiBinding -Path $path } | Should -Throw '*exactly these fields*'
  }

  It 'refuses text that is not JSON without showing it' {
    $path = Join-Path $TestDrive 'bad.json'
    Set-Content -LiteralPath $path -Value 'sk-secret-looking'
    $caught = $null
    try { $null = Resolve-AceOutpostCodexApiBinding -Path $path } catch { $caught = $_ }
    "$caught" | Should -Match 'not valid JSON'
    "$caught" | Should -Not -Match 'secret-looking'
  }

  It 'refuses a missing file, a folder and a relative path' {
    { Resolve-AceOutpostCodexApiBinding -Path (Join-Path $TestDrive 'none.json') } | Should -Throw '*not found*'
    { Resolve-AceOutpostCodexApiBinding -Path "$TestDrive" } | Should -Throw '*not found*'
    { Resolve-AceOutpostCodexApiBinding -Path 'binding.json' } | Should -Throw '*not an absolute path*'
  }

  It 'refuses a file that <Label>' -ForEach @(
    @{ Label = 'ordinary users can change'; Sddl = 'O:BAG:BAD:PAI(A;;FA;;;BA)(A;;0x1301bf;;;BU)'; Expected = '*can be changed by*' }
    @{ Label = 'an ordinary user owns'; Sddl = 'O:BUG:BAD:PAI(A;;FA;;;BA)'; Expected = '*is not owned by*' }
  ) {
    $script:sddl = $Sddl
    { Resolve-AceOutpostCodexApiBinding -Path (New-TestBinding) } | Should -Throw $Expected
  }
}
