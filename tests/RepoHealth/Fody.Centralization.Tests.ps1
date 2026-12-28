#Requires -Module @{ ModuleName = 'Pester'; ModuleVersion = '6.2.0' }

BeforeAll {
  $script:repoRoot = (Resolve-Path (Join-Path (Split-Path -Parent $PSCommandPath) '..\..')).Path
  $script:rootXml = Join-Path $script:repoRoot 'FodyWeavers.xml'
  $script:sourcePaths = @(git -C $script:repoRoot ls-files --cached --others --exclude-standard |
      Where-Object {
        $_ -match '(^|/)FodyWeavers\.(xml|xsd)$' -and
        $_ -notmatch '(^|/)OpenHardwareMonitorLib(/|$)' -and
        (Test-Path -LiteralPath (Join-Path $script:repoRoot $_) -PathType Leaf)
      })
}

Describe 'Task 15.180.j canonical Fody configuration' -Tag 'RepoHealth', 'Fody' {
  It 'has exactly one non-OHM Fody configuration at repository root' {
    @($script:sourcePaths | Where-Object { $_ -match '\.xml$' }).Count | Should -Be 1
    @($script:sourcePaths | Where-Object { $_ -eq 'FodyWeavers.xml' }).Count | Should -Be 1
  }

  It 'has no non-OHM Fody XSD' {
    @($script:sourcePaths | Where-Object { $_ -match '\.xsd$' }).Count | Should -Be 0
  }

  It 'preserves the verified canonical payload' {
    Test-Path -LiteralPath $script:rootXml -PathType Leaf | Should -BeTrue
    # The expected value is the raw UTF-8 BOM and LF bytes that .gitattributes (eol=lf) checks out.
    # A CRLF copy on disk is a working-tree defect to repair, not something this gate tolerates.
    (Get-FileHash -LiteralPath $script:rootXml -Algorithm SHA256).Hash |
      Should -BeExactly 'F901A6AD89D8E5E2695B47088C5BBF7D772FDE431049B685127FBE9BA111D084'
    { [xml] (Get-Content -LiteralPath $script:rootXml -Raw) } | Should -Not -Throw
  }

  It 'sets the canonical path before Fody targets and suppresses XSD generation' {
    [xml] $props = Get-Content -LiteralPath (Join-Path $script:repoRoot 'Directory.Build.props') -Raw
    ([string] $props.Project.PropertyGroup.ProjectWeaverXml).Trim() | Should -BeExactly '$(MSBuildThisFileDirectory)FodyWeavers.xml'
    ([string] $props.Project.PropertyGroup.FodyGenerateXsd).Trim() | Should -BeExactly 'false'
  }

  It 'requires an approved project opt-in, honors DisableFody, and excludes the deferred project' {
    $targetsText = Get-Content -LiteralPath (Join-Path $script:repoRoot 'Directory.Build.targets') -Raw
    $targetsText | Should -Match "'\$\(ATAPEnableFody\)' == 'true'"
    $targetsText | Should -Match "'\$\(DisableFody\)' != 'true'"
    $targetsText | Should -Match 'ATAPDeferredOpenHardwareMonitorLib'
    $providerProject = Get-Content -LiteralPath (Join-Path $script:repoRoot 'src\ATAP.Utilities.ETW\ATAP.Utilities.ETW.csproj') -Raw
    $providerProject | Should -Match '<DisableFody>true</DisableFody>'
    $providerProject | Should -Match '<PackageReference Include="MethodBoundaryAspect.Fody">'
  }
}
