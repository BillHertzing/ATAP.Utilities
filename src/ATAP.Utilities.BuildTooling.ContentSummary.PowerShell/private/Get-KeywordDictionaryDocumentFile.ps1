function Get-KeywordDictionaryDocumentFile {
  <#
  .SYNOPSIS
    Lists the .md and .txt files of one repository root that the keyword dictionary indexes.
  .DESCRIPTION
    Walks the tree, pruning .git, bin, obj, node_modules, SprintWorkSessionConversations and
    SprintWorkSessionMemorys. Rendered AI-adapter mirrors (.claude, .codex, .gemini, .agents,
    .github/skills, .github/agents) and _generated (unless -IncludeGenerated) are pruned too, and
    their .md/.txt files are counted into Tally.AdapterMirror and Tally.Generated.
  .PARAMETER Root
    Fully qualified repository root.
  .PARAMETER IncludeGenerated
    Index _generated folders instead of pruning them.
  .PARAMETER Tally
    Hashtable with integer AdapterMirror and Generated entries; incremented in place.
  .OUTPUTS
    System.String[] of full file paths.
  #>
  [CmdletBinding()]
  param(
    [Parameter(Mandatory = $true)][string] $Root,
    [Parameter(Mandatory = $true)][bool] $IncludeGenerated,
    [Parameter(Mandatory = $true)][hashtable] $Tally
  )

  begin {
    $fn = 'Get-KeywordDictionaryDocumentFile'
    $mn = 'ATAP.Utilities.BuildTooling.ContentSummary.PowerShell'
  }

  process {
    $skipDirs = @('.git', 'bin', 'obj', 'node_modules', 'SprintWorkSessionConversations', 'SprintWorkSessionMemorys')
    $mirrorDirs = @('.claude', '.codex', '.gemini', '.agents')
    $files = [Collections.Generic.List[string]]::new()
    $stack = [Collections.Generic.Stack[string]]::new()
    $stack.Push($Root)
    while ($stack.Count -gt 0) {
      $dir = $stack.Pop()
      foreach ($f in [IO.Directory]::EnumerateFiles($dir)) {
        $ext = [IO.Path]::GetExtension($f).ToLowerInvariant()
        if ($ext -eq '.md' -or $ext -eq '.txt') { $files.Add($f) }
      }
      foreach ($d in [IO.Directory]::EnumerateDirectories($dir)) {
        $name = [IO.Path]::GetFileName($d)
        $rel = $d.Substring($Root.Length).TrimStart('\', '/').Replace('\', '/')
        if ($skipDirs -contains $name) { continue }
        $isMirror = ($mirrorDirs -contains $name) -or ($rel -ieq '.github/skills') -or ($rel -ieq '.github/agents')
        if ($isMirror -or ($name -eq '_generated' -and -not $IncludeGenerated)) {
          $key = if ($isMirror) { 'AdapterMirror' } else { 'Generated' }
          $n = 0
          foreach ($x in [IO.Directory]::EnumerateFiles($d, '*', [IO.SearchOption]::AllDirectories)) {
            $e = [IO.Path]::GetExtension($x).ToLowerInvariant()
            if (($e -eq '.md' -or $e -eq '.txt') -and $x -notmatch '[\\/](?:\.git|node_modules)[\\/]') { $n++ }
          }
          $Tally[$key] += $n
          continue
        }
        $stack.Push($d)
      }
    }
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "$($files.Count) candidate files under '$Root'."
    , $files.ToArray()
  }

  end { }
}
