function Resolve-AceOutpostCodexApiBinding {
  <#
  .SYNOPSIS
    Reads the file that names the OpenAI project and key an API-credit Codex session may use.
  .DESCRIPTION
    The file holds no secret. It names the organization, project and key that Bill confirmed in the
    OpenAI console, the SHA-256 of the key, the monthly limit set there, and the models, service
    tiers and OpenAI-run tools that may be used. The gateway (AceOutpostCodexApiGateway) compares the key it is given with keySha256 and
    refuses any other key, so a changed secret stops the session before anything is spent.

      {
        "schemaVersion": 1,
        "endpoint": "https://api.openai.com/v1/responses",
        "organizationId": "org-...",
        "organizationHeader": null,
        "projectId": "proj_...",
        "keyId": "key_...",
        "keySha256": "<64 hex, SHA-256 of the key's ASCII text>",
        "monthlyLimitUsd": 1,
        "allowedModels": ["..."],
        "allowedServiceTiers": ["default"],
        "allowedHostedTools": []
      }

    organizationHeader is the value OpenAI returns in its openai-organization header. It stays null
    until the first paid request has shown it; the gateway then only records the value.

    The first name in allowedModels is the model of a session that names none. The gateway refuses every
    model that is not in the list, also one chosen later with /model in Codex.

    keyId is only recorded, and may be null or missing: the OpenAI console may not show it. keySha256
    decides which key is accepted.

    "default" is the standard tier, and an empty tool list keeps web search and image generation by
    OpenAI off. Anything else changes the price and needs Bill's decision.

    The function fails closed when the file is missing, is a reparse point, can be written by an
    account other than SYSTEM, Administrators or TrustedInstaller, or has missing, unknown or
    invalid fields.
  .PARAMETER Path
    Path of the binding file. The default is in the same protected folder as the environment map.
  .OUTPUTS
    PSCustomObject with the fields above plus Path and BindingSha256, the digest of the bytes read.
  #>
  [CmdletBinding()]
  [OutputType([PSCustomObject])]
  param(
    [ValidateNotNullOrEmpty()]
    [string]$Path = 'C:\ProgramData\ATAP\AceOutpost\Public\CodexApiBinding.json'
  )

  begin {
    $fn = 'Resolve-AceOutpostCodexApiBinding'
    $mn = 'ATAP.Utilities.PowerShell'
    # The same writers and rights as in Resolve-AceOutpostInterceptionEnvironment.
    $trustedWriters = @('S-1-5-18', 'S-1-5-32-544', 'S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464')
    $writeRights = [System.Security.AccessControl.FileSystemRights]'WriteData, AppendData, WriteExtendedAttributes, WriteAttributes, Delete, ChangePermissions, TakeOwnership'
    $fields = 'schemaVersion', 'endpoint', 'organizationId', 'organizationHeader', 'projectId', 'keyId', 'keySha256', 'monthlyLimitUsd', 'allowedModels',
      'allowedServiceTiers', 'allowedHostedTools'
    # The gateway accepts the same names (KnownServiceTiers and KnownHostedTools).
    $knownTiers = 'default', 'flex', 'priority', 'fast', 'ultrafast'
    $knownTools = 'image_generation', 'web_search'
    $endpoint = 'https://api.openai.com/v1/responses'
  }

  process {
    if (-not [System.IO.Path]::IsPathFullyQualified($Path)) { throw "The Codex API binding path '$Path' is not an absolute path." }
    $item = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    if ($null -eq $item -or $item.PSIsContainer) { throw "The Codex API binding was not found at '$Path'. API credits are not set up on this computer." }
    if ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) { throw "The Codex API binding at '$Path' is a reparse point." }
    $acl = Get-Acl -LiteralPath $Path
    if ($acl.GetOwner([System.Security.Principal.SecurityIdentifier]).Value -notin $trustedWriters) {
      throw "The Codex API binding at '$Path' is not owned by SYSTEM, Administrators or TrustedInstaller."
    }
    foreach ($rule in $acl.GetAccessRules($true, $true, [System.Security.Principal.SecurityIdentifier])) {
      if ($rule.AccessControlType -eq 'Allow' -and ($rule.FileSystemRights -band $writeRights) -and $rule.IdentityReference.Value -notin $trustedWriters) {
        throw "The Codex API binding at '$Path' can be changed by '$($rule.IdentityReference.Value)'."
      }
    }

    $bytes = [System.IO.File]::ReadAllBytes($Path)
    # Messages name the field, not its value: a key pasted into the wrong field must not be shown.
    $binding = $null
    try {
      $binding = [System.Text.Encoding]::UTF8.GetString($bytes).TrimStart([char]0xFEFF) | ConvertFrom-Json -AsHashtable -DateKind String -ErrorAction Stop
    } catch {
      throw "The Codex API binding at '$Path' is not valid JSON."
    }
    if ($binding -isnot [System.Collections.IDictionary] -or
        @($binding.Keys | Where-Object { $_ -cnotin $fields }).Count -or
        @($fields | Where-Object { $_ -cne 'keyId' -and $_ -cnotin $binding.Keys }).Count) {
      throw "The Codex API binding at '$Path' must have exactly these fields (only keyId may be missing): $($fields -join ', ')."
    }

    $models = $binding['allowedModels']
    $tiers = $binding['allowedServiceTiers']
    $tools = $binding['allowedHostedTools']
    $limit = $binding['monthlyLimitUsd']
    $valid = [ordered]@{
      schemaVersion      = $binding['schemaVersion'] -is [long] -and $binding['schemaVersion'] -eq 1
      endpoint           = $binding['endpoint'] -is [string] -and $binding['endpoint'] -ceq $endpoint
      organizationId     = $binding['organizationId'] -is [string] -and $binding['organizationId'] -cmatch '\Aorg-[A-Za-z0-9_-]{1,100}\z'
      organizationHeader = $null -eq $binding['organizationHeader'] -or
        ($binding['organizationHeader'] -is [string] -and $binding['organizationHeader'] -cmatch '\A[A-Za-z0-9_.-]{1,128}\z')
      projectId          = $binding['projectId'] -is [string] -and $binding['projectId'] -cmatch '\Aproj_[A-Za-z0-9_-]{1,100}\z'
      keyId              = $null -eq $binding['keyId'] -or
        ($binding['keyId'] -is [string] -and $binding['keyId'] -cmatch '\Akey_[A-Za-z0-9_-]{1,100}\z')
      keySha256          = $binding['keySha256'] -is [string] -and $binding['keySha256'] -match '\A[0-9A-Fa-f]{64}\z'
      monthlyLimitUsd    = $limit -is [long] -and $limit -ge 1 -and $limit -le 1000
      allowedModels      = $models -is [array] -and $models.Count -ge 1 -and
        @($models | Where-Object { $_ -isnot [string] -or $_ -cnotmatch '\A[A-Za-z0-9_.-]{1,128}\z' }).Count -eq 0
      allowedServiceTiers = $tiers -is [array] -and $tiers.Count -ge 1 -and @($tiers | Where-Object { $_ -cnotin $knownTiers }).Count -eq 0
      allowedHostedTools = $tools -is [array] -and @($tools | Where-Object { $_ -cnotin $knownTools }).Count -eq 0
    }
    $invalid = @($valid.Keys | Where-Object { -not $valid[$_] })
    if ($invalid.Count) { throw "The Codex API binding at '$Path' has an invalid value in: $($invalid -join ', ')." }

    $result = [pscustomobject]@{
      Endpoint           = $endpoint
      OrganizationId     = $binding['organizationId']
      OrganizationHeader = $binding['organizationHeader']
      ProjectId          = $binding['projectId']
      KeyId              = $binding['keyId']
      KeySha256          = $binding['keySha256'].ToUpperInvariant()
      MonthlyLimitUsd    = [int]$limit
      AllowedModels      = [string[]]$models
      AllowedServiceTiers = [string[]]$tiers
      AllowedHostedTools = [string[]]$tools
      Path               = $Path
      BindingSha256      = [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData($bytes))
    }
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message "Codex API binding: project $($result.ProjectId), key ID $($result.KeyId), digest $($result.BindingSha256)."
    $result
  }

  end {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Function completed'
  }
}
