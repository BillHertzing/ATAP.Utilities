function Get-KeywordDictionaryStopWord {
  <#
  .SYNOPSIS
    Returns the stop words that the keyword dictionary's TF-IDF pass ignores.
  .OUTPUTS
    System.Collections.Generic.HashSet[string] (ordinal, lower case).
  #>
  [CmdletBinding()]
  param()

  begin {
    $fn = 'Get-KeywordDictionaryStopWord'
    $mn = 'ATAP.Utilities.BuildTooling.ContentSummary.PowerShell'
  }

  process {
    $w = 'the and for are but not you all any can had her was one our out has have this that with from they will would there their what about which when your said each she how them these than then into more some time very only also its see use used using may must should could been being were where while who why other such like just over any too per via etc new get set per yes true false null none see note file files path name type value values default data text example return returns following shown section based within without both same does did don can not out off per any run one two three first second also across between before after under above below here those whose whom whilst whether either neither yet still already often every much many most less least else once upon onto then thus hence'
    $h = [Collections.Generic.HashSet[string]]::new()
    foreach ($x in ($w -split '\s+')) { [void]$h.Add($x) }
    , $h
  }

  end { }
}
