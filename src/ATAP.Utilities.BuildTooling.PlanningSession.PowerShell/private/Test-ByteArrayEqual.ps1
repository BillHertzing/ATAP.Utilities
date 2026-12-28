function Test-ByteArrayEqual {
  <#
  .SYNOPSIS
    Return true when two byte arrays have the same length and content.
  #>
  [CmdletBinding()]
  [OutputType([bool])]
  param(
    [Parameter(Mandatory)]
    [AllowEmptyCollection()]
    [byte[]]$First,

    [Parameter(Mandatory)]
    [AllowEmptyCollection()]
    [byte[]]$Second
  )

  process {
    return [System.Linq.Enumerable]::SequenceEqual($First, $Second)
  }
}
