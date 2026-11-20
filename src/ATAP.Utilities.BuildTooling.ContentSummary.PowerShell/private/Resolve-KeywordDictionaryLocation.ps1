function Resolve-KeywordDictionaryLocation {
  <#
  .SYNOPSIS
    Resolves the keyword dictionary folder, the vocabulary file and the indexed repository roots.
  .DESCRIPTION
    Each value is resolved through Get-PVal: an explicitly bound caller parameter wins, then the
    ATAP settings under the KeywordDictionary key, then a module default where one exists.

      DictionaryPath  <- -DictionaryPath, else settings KeywordDictionary.Path. No default.
      KeywordsPath    <- -KeywordsPath, else settings KeywordDictionary.KeywordsPath, else the
                         Keywords.json shipped in this module's Resources\KeywordDictionary folder.
      RepositoryRoot  <- -RepositoryRoot, else settings KeywordDictionary.RepositoryRoots. No default.

    Every path must be fully qualified. A required value that does not resolve, or does not exist,
    fails closed with a KWD-CONFIG-001 error; nothing falls back to a guessed path.
  .PARAMETER BoundParameters
    The calling function's $PSBoundParameters.
  .PARAMETER RequireDictionary
    The dictionary folder must resolve and exist.
  .PARAMETER RequireRepositoryRoot
    The repository-root map must resolve, and every root must exist.
  .OUTPUTS
    PSCustomObject with DictionaryPath, KeywordsPath and RepositoryRoot (ordered dictionary or $null).
  #>
  [CmdletBinding()]
  param(
    [Parameter(Mandatory = $true)]
    [AllowEmptyCollection()]
    [hashtable] $BoundParameters,

    [switch] $RequireDictionary,

    [switch] $RequireRepositoryRoot
  )

  begin {
    $fn = 'Resolve-KeywordDictionaryLocation'
    $mn = 'ATAP.Utilities.BuildTooling.ContentSummary.PowerShell'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message 'Entering function'

    if (-not (Get-Command -Name 'Get-PVal' -ErrorAction SilentlyContinue)) {
      Import-Module -Name 'ATAP.Utilities.Powershell' -MinimumVersion '0.2.1' -ErrorAction SilentlyContinue
    }
    if (-not (Get-Command -Name 'Get-PVal' -ErrorAction SilentlyContinue)) {
      # Running from source: the sibling ATAP.Utilities.PowerShell project holds Get-PVal.
      $sourceRoot = Split-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -Parent
      $getPValSource = Join-Path $sourceRoot 'ATAP.Utilities.PowerShell\public\Get-ParameterValueFromNeoConfigurationRoot.ps1'
      if (Test-Path -LiteralPath $getPValSource -PathType Leaf) { . $getPValSource }
    }
    if (-not (Get-Command -Name 'Get-PVal' -ErrorAction SilentlyContinue)) {
      $message = "KWD-CONFIG-001: required command 'Get-PVal' is unavailable from installed modules and source fallback."
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message $message
      throw $message
    }
  }

  process {
    $assertFullPath = {
      param([string] $Value, [string] $Name)
      if ([string]::IsNullOrWhiteSpace($Value) -or -not [IO.Path]::IsPathFullyQualified($Value)) {
        throw "KWD-CONFIG-001: $Name '$Value' must be a fully qualified path."
      }
      [IO.Path]::GetFullPath($Value)
    }

    # Dictionary folder
    $dictionaryPath = Get-PVal -ParameterName 'DictionaryPath' -originalPSBoundParameters $BoundParameters `
      -dottedPath 'KeywordDictionary.Path' -AllowMissing -AsType ([string])
    if ([string]::IsNullOrWhiteSpace($dictionaryPath)) {
      $dictionaryPath = $null
      if ($RequireDictionary) {
        throw 'KWD-CONFIG-001: the keyword dictionary folder is not configured. Pass -DictionaryPath or set KeywordDictionary.Path in the ATAP host settings.'
      }
    }
    else {
      $dictionaryPath = & $assertFullPath $dictionaryPath 'DictionaryPath'
      if ($RequireDictionary -and -not (Test-Path -LiteralPath $dictionaryPath -PathType Container)) {
        throw "KWD-CONFIG-001: the keyword dictionary folder '$dictionaryPath' does not exist."
      }
    }

    # Vocabulary file
    $keywordsPath = Get-PVal -ParameterName 'KeywordsPath' -originalPSBoundParameters $BoundParameters `
      -dottedPath 'KeywordDictionary.KeywordsPath' -AllowMissing -AsType ([string])
    if ([string]::IsNullOrWhiteSpace($keywordsPath)) {
      $moduleBase = $ExecutionContext.SessionState.Module.ModuleBase
      if ([string]::IsNullOrEmpty($moduleBase)) {
        # Dot-sourced from source: this file lives in <module>\private.
        $moduleBase = Split-Path -Path $PSScriptRoot -Parent
      }
      $keywordsPath = Join-Path $moduleBase 'Resources\KeywordDictionary\Keywords.json'
    }
    $keywordsPath = & $assertFullPath $keywordsPath 'KeywordsPath'
    if (-not (Test-Path -LiteralPath $keywordsPath -PathType Leaf)) {
      throw "KWD-CONFIG-001: the keyword vocabulary file '$keywordsPath' does not exist."
    }

    # Repository roots (the build only)
    $repositoryRoot = $null
    if ($RequireRepositoryRoot) {
      $rawRoots = Get-PVal -ParameterName 'RepositoryRoot' -originalPSBoundParameters $BoundParameters `
        -dottedPath 'KeywordDictionary.RepositoryRoots' -AllowMissing
      if ($null -eq $rawRoots -or $rawRoots -isnot [System.Collections.IDictionary] -or $rawRoots.Count -lt 1) {
        throw 'KWD-CONFIG-001: the repositories to index are not configured. Pass -RepositoryRoot or set KeywordDictionary.RepositoryRoots (repository name -> worktree root) in the ATAP host settings.'
      }
      # Keep the caller's order when it is ordered; otherwise sort names ordinally so output is deterministic.
      $names = if ($rawRoots -is [System.Collections.Specialized.IOrderedDictionary]) { @($rawRoots.Keys) }
      else { @($rawRoots.Keys | Sort-Object -CaseSensitive) }
      $repositoryRoot = [ordered]@{}
      foreach ($name in $names) {
        if ([string]$name -notmatch '^[A-Za-z0-9_][A-Za-z0-9._-]*$') {
          throw "KWD-CONFIG-001: repository name '$name' is not valid."
        }
        $root = & $assertFullPath ([string]$rawRoots[$name]) "RepositoryRoot[$name]"
        if (-not (Test-Path -LiteralPath $root -PathType Container)) {
          throw "KWD-CONFIG-001: repository root '$root' for '$name' does not exist."
        }
        $repositoryRoot[[string]$name] = $root.TrimEnd('\', '/')
      }
    }

    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "DictionaryPath='$dictionaryPath' KeywordsPath='$keywordsPath' Repositories=$(if ($repositoryRoot) { $repositoryRoot.Count } else { 0 })"
    [pscustomobject][ordered]@{
      DictionaryPath = $dictionaryPath
      KeywordsPath   = $keywordsPath
      RepositoryRoot = $repositoryRoot
    }
  }

  end {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message 'Leaving function'
  }
}
