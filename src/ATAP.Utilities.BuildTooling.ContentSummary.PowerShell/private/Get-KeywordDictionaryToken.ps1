function Get-KeywordDictionaryToken {
  <#
  .SYNOPSIS
    Counts the candidate terms in a document for the TF-IDF pass.
  .DESCRIPTION
    A term is 3 to 40 characters, starting with a letter, of letters, digits and underscores,
    lower-cased. Stop words, hex-like strings of 8+ characters and terms that are more than half
    digits are dropped. A Dictionary is used rather than a hashtable, because a term named 'keys'
    would shadow a hashtable's Keys property.
  .PARAMETER Text
    The document text.
  .PARAMETER Stop
    The stop-word set from Get-KeywordDictionaryStopWord.
  .OUTPUTS
    System.Collections.Generic.Dictionary[string,int] of term counts.
  #>
  [CmdletBinding()]
  param(
    [Parameter(Mandatory = $true)][AllowEmptyString()][string] $Text,
    [Parameter(Mandatory = $true)][Collections.Generic.HashSet[string]] $Stop
  )

  begin {
    $fn = 'Get-KeywordDictionaryToken'
    $mn = 'ATAP.Utilities.BuildTooling.ContentSummary.PowerShell'
  }

  process {
    $counts = [Collections.Generic.Dictionary[string, int]]::new()
    foreach ($m in [regex]::Matches($Text, '[A-Za-z][A-Za-z0-9_]{2,39}')) {
      $t = $m.Value.ToLowerInvariant()
      if ($Stop.Contains($t)) { continue }
      if ($t -match '^[a-f0-9]{8,}$') { continue }
      $digits = ($t -replace '[^0-9]', '').Length
      if ($digits * 2 -gt $t.Length) { continue }
      if ($counts.ContainsKey($t)) { $counts[$t]++ } else { $counts[$t] = 1 }
    }
    , $counts
  }

  end { }
}
