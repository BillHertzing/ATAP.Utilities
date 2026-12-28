function Get-ScopeCreepItemLayout {
  <#
  .SYNOPSIS
    Locate one item and its fields in the text of ScopeCreep-Inbox.md.
  .DESCRIPTION
    Only headings and fields at the start of a line count, so text inside a description cannot
    be mistaken for them. Throws when the item is missing or has more than one heading.
    All positions are offsets into Text.
  #>
  [CmdletBinding()]
  [OutputType([pscustomobject])]
  param(
    [Parameter(Mandatory)]
    [string]$Text,

    [Parameter(Mandatory)]
    [string]$ItemId
  )

  process {
    $headings = [regex]::Matches($Text, "(?m)^##\s+$([regex]::Escape($ItemId))(?![\w-])[^\n]*")
    if ($headings.Count -eq 0) { throw "$ItemId was not found in ScopeCreep-Inbox.md. Nothing was changed." }
    if ($headings.Count -gt 1) {
      throw "$ItemId has $($headings.Count) headings in ScopeCreep-Inbox.md, so the intended item is unclear. Nothing was changed."
    }

    $start = $headings[0].Index
    $bodyStart = $start + $headings[0].Length
    $next = [regex]::new('(?m)^#{1,2}\s').Match($Text, $bodyStart)
    $end = if ($next.Success) { $next.Index } else { $Text.Length }

    # Leave trailing blank lines, and a separator rule that ends the item, outside its content.
    $body = $Text.Substring($bodyStart, $end - $bodyStart)
    $trimmed = [regex]::Replace($body, '(?:\s*\n---+)?\s*\z', '')
    $contentEnd = $bodyStart + $trimmed.Length

    $found = [regex]::Matches($trimmed, '(?m)^- \*\*(?<Name>[^*\r\n]+)\*\*:')
    $fields = for ($i = 0; $i -lt $found.Count; $i++) {
      $fieldStart = $bodyStart + $found[$i].Index
      $limit = if ($i + 1 -lt $found.Count) { $bodyStart + $found[$i + 1].Index } else { $contentEnd }
      $raw = $Text.Substring($fieldStart, $limit - $fieldStart).TrimEnd()
      [pscustomobject]@{
        Name       = $found[$i].Groups['Name'].Value
        Start      = $fieldStart
        ValueStart = $fieldStart + $found[$i].Length
        End        = $fieldStart + $raw.Length   # after the last visible character
        Raw        = $raw
        Value      = $raw.Substring($found[$i].Length).Trim()
      }
    }

    return [pscustomobject]@{
      Start   = $start
      End     = $end
      Fields  = @($fields)
      RawItem = $Text.Substring($start, $end - $start)
    }
  }
}
