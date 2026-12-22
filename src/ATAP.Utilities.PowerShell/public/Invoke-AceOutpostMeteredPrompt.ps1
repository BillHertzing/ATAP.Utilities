function Invoke-AceOutpostMeteredPrompt {
  <#
  .SYNOPSIS
    Runs one non-interactive AI harness prompt through the AceOutpost metered launch core.
  .DESCRIPTION
    The terminal-skill adapter ratified by Task 15.190.a section 4.4 and Decision B (section 5.2).
    An agent-invoked skill calls this function instead of setting any proxy variable in its own
    shell. The function composes the harness's non-interactive invocation (codex exec / claude -p),
    hands it to Start-AceOutpostMeteredHarness in Wait mode, and returns the child's exit code and
    both drained output streams to the caller as properties of one object. Nothing is written to the
    pipeline as a side effect; the caller decides what to do with the output.

    The prompt and the caller's argument vector are never interpreted here. Each element is placed
    in the child's ArgumentList as a discrete item - the harness sub-command or flag, then the
    caller's arguments, then an end-of-options marker, then the prompt - so a prompt containing
    spaces, embedded quotes, newlines, dollar signs, backticks, or a literal '--' arrives
    byte-for-byte. No string concatenation or re-quoting occurs at any point.

    Fail-closed behaviour is inherited from the core and is not softened. A dead listener, a
    missing interception root, or an unresolvable credential is a terminating error here, exactly
    as it is in the core, so a skill can never believe it ran metered when it did not. The function
    never disables TLS verification, never writes an environment variable at any scope,
    never builds a proxy URL, and never carries a credential value; only a SecretName moves, and it
    is passed to the core untouched. For Claude Code only, the adapter also supplies an
    invocation-scoped --settings document that points Node at the same public interception-root
    PEM already preflighted by the core and explicitly keeps TLS verification enabled. The core adds
    the proxy route to the same document, so a Claude settings file cannot replace it. This is
    child configuration, not an ambient or durable environment mutation.

    NESTED INVOCATIONS. A skill running inside a metered harness can launch another metered
    harness. Every call generates its own InvocationId and records two independent lines of
    evidence about whether it is nested: (1) the ACEOUTPOST_METERED_INVOCATION marker in the
    current process's own block, read as ParentInvocationId when present; and (2) a walk of the
    current process's ancestry looking for a harness executable, which yields the ancestor harness
    process id. The second mechanism works today with no environment involvement; the first depends
    on a core extension that does not yet exist (see NOTES). The ids surface in the return object
    and in the PSFramework log, and a nested call's AncestorHarnessProcessId joins to its parent
    call's HarnessProcessId within the two calls' StartedAt/EndedAt windows.

    METERING CLAIM, PER CLIENT. The claim this function can honestly make differs by harness and is
    reported in the MeteringClaim property rather than left to the caller to infer. It describes
    what was seen: traffic on the proxy does not prove that all of the run's traffic was metered.

      Codex      - the harness's own provider traffic is routed to the proxy. Its tool shells are not: Codex's
                   shell_environment_policy inherit = "core" strips every proxy and CA variable
                   from the shells it spawns (Task 15.190.f section 2.5). Harness traffic only.
      ClaudeCode - the harness's own provider traffic is routed to the proxy. The adapter supplies the proven
                   invocation-scoped Node CA settings automatically. Claude tool shells inherit
                   the harness block, so commands launched as tools may also route through the
                   listener (Task 15.190.f section 4); child-tool isolation is not claimed.
  .PARAMETER Client
    The AceOutpost client identity: ClaudeCode or Codex. Passed to the core as-is.
  .PARAMETER Prompt
    The prompt text, passed to the harness as one discrete argument after an end-of-options marker.
    Never parsed, trimmed, re-quoted, or joined with anything.
  .PARAMETER ArgumentList
    Additional harness arguments (for example a model or output-format flag). Collected from the
    remaining arguments and placed, in order, between the harness's non-interactive flag and the
    end-of-options marker. Claude Code callers must not supply --settings or --settings=; that
    option is reserved for the adapter's fail-closed CA trust document.
  .PARAMETER OmitEndOfOptionsMarker
    Suppresses the '--' placed before the prompt. Both harness CLIs are expected to honour '--' as
    end-of-options; this switch exists only so a caller can work around a harness that does not,
    at the cost of a prompt beginning with '-' being read by the harness as an option.
  .PARAMETER ProxyPort
    Passed through to the core when bound. Otherwise the core's own default applies.
  .PARAMETER NoProxy
    Passed through to the core when bound. Otherwise the core's own default applies.
  .PARAMETER ExcludeCurrentHostFromNoProxy
    Passed through to the core when bound. Otherwise the core appends the current host name to
    the child's NO_PROXY entry.
  .PARAMETER CredentialSecretName
    SecretName passed through to the core when bound, untouched. This function never resolves it.
  .PARAMETER AuthMode
    Codex only. Subscription (the default) runs Codex on its existing ChatGPT sign-in, exactly as
    before this parameter existed. ApiKey runs Codex on OpenAI API credits: the adapter places
    '--profile', 'apikey' right after 'exec' and passes ProviderApiKeySecretName to the core, which
    resolves the key and gives it only to the child as OPENAI_API_KEY. The 'apikey' profile
    ($CODEX_HOME\apikey.config.toml, rendered from SharedVSCode) selects the 'openai-api'
    provider that reads that variable. ApiKey mode spends API credits; callers opt in explicitly.
    The traffic is still metered by AIProxy on the api.openai.com route.
  .PARAMETER ProviderApiKeySecretName
    SecretName of the OpenAI API key used in ApiKey mode. Defaults to 'OpenAI.Codex.API.Key'.
    Passed to the core untouched; this function never resolves it. Binding it in Subscription
    mode is refused.
  .PARAMETER StateDirectory
    Legacy explicit directory of AceOutpost-Interception-Root.pem. When neither StateDirectory nor
    ProxyPort is bound, the selected AceOutpost environment supplies the port and PEM instead, and
    Claude's settings name that environment's PEM.
  .PARAMETER Environment
    AceOutpost environment (Production, QA, Integration, Dev<User>, Exp<User>). Defaults to
    ATAP_ACEOUTPOST_ENVIRONMENT; with neither, the prompt is refused.
  .PARAMETER EnvironmentMapPath
    Overrides the protected environment map path (tests).
  .PARAMETER WorkingDirectory
    Passed through to the core when bound. Otherwise the core's own default applies.
  .PARAMETER HarnessPath
    Passed through to the core when bound. Otherwise the core resolves the client's CLI from PATH.
  .OUTPUTS
    PSCustomObject carrying ExitCode, StdOut, StdErr, Client, ClientId, ProxyPort, ProxyEndpoint,
    the invocation identifiers (InvocationId, ParentInvocationId, IsNested, NestingEvidence,
    AncestorHarnessProcessId, AncestorHarnessName, CallerProcessId, HarnessProcessId), the
    composed argument vector shape (HarnessFlag, ArgumentCount), StartedAt/EndedAt, MeteringClaim,
    ChildMarkerDelivered, CredentialBridgeUsed (true when the core's private bridge kept the
    proxy credential out of the harness's environment), and ClaudeRoutePinned (true when the core
    pinned the proxy route in Claude Code's --settings document). ClaudeRemovedVariableNames lists
    inherited Claude names the core did not pass on. MeteredTrafficObserved is false,
    and MeteringClaim says so, when the harness made no connection through the bridge. When nothing
    was started, MeteringClaim makes no claim. No property ever carries a credential value.
  .EXAMPLE
    $result = Invoke-AceOutpostMeteredPrompt -Client Codex -Prompt 'Summarize this repository'
    $result.ExitCode; $result.StdOut

    Runs one metered Codex prompt to completion and inspects its exit code and output.
  .EXAMPLE
    Invoke-AceOutpostMeteredPrompt -Client Codex -Prompt $prompt --model o4-mini

    Passes a harness flag through the remaining-arguments vector without interpreting it.
  .EXAMPLE
    Invoke-AceOutpostMeteredPrompt -Client Codex -AuthMode ApiKey -Prompt 'Reply OK'

    Runs one metered Codex prompt billed to OpenAI API credits instead of the ChatGPT
    subscription. The key is resolved from 'OpenAI.Codex.API.Key' by the core.
  .NOTES
    Ratified design: Task15.190.a-SharedLaunchCoreDecisionPacket.md sections 4.1, 4.4, 5.2, 6, and
    7 Q1/Q3. Coverage narrowing: Task15.190.f-ChildProcessDirectionCharacterization.md sections
    2.5, 4, and 7. Contract: Task15.190.e-TerminalSkillAdapterContract.md.

    Harness flags are taken from the published CLI references and are recorded as asserted, not
    verified, because confirming them requires launching a harness: Claude Code's non-interactive
    mode is 'claude -p <prompt>' (-p is --print); Codex's is 'codex exec [OPTIONS] [PROMPT]'. Note
    that in the Codex CLI '-p' is --profile, so the form 'codex exec -p <prompt>' that appears in
    earlier packet text would be misparsed; this function never emits it.

    The core now accepts InvocationId and ParentInvocationId and overwrites stale inherited
    markers in the child block. This function still detects those parameters at run time so an
    older installed core fails observably through ChildMarkerDelivered rather than receiving an
    unsupported parameter. Codex's inherit = "core" strips the marker from its tool shells, which
    is why process ancestry remains the second nested-identification signal.
  .LINK
    Start-AceOutpostMeteredHarness
  #>
  [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Low')]
  [OutputType([PSCustomObject])]
  param(
    [Parameter(Mandatory)]
    [ValidateSet('ClaudeCode', 'Codex')]
    [string]$Client,

    [Parameter(Mandatory)]
    [AllowEmptyString()]
    [string]$Prompt,

    [switch]$OmitEndOfOptionsMarker,

    [ValidateRange(50000, 50099)]
    [int]$ProxyPort,

    [ValidateNotNullOrEmpty()]
    [string]$NoProxy,

    [switch]$ExcludeCurrentHostFromNoProxy,

    [ValidateNotNullOrEmpty()]
    [string]$CredentialSecretName,

    [ValidateSet('Subscription', 'ApiKey')]
    [string]$AuthMode = 'Subscription',

    [ValidateNotNullOrEmpty()]
    [string]$ProviderApiKeySecretName = 'OpenAI.Codex.API.Key',

    [ValidateNotNullOrEmpty()]
    [string]$StateDirectory = 'C:\ProgramData\ATAP\AceOutpostService\state',

    [ValidatePattern('^(Production|QA|Integration|(Dev|Exp)[A-Za-z][A-Za-z0-9]{0,31})$')]
    [string]$Environment,

    [ValidateNotNullOrEmpty()]
    [string]$EnvironmentMapPath,

    [ValidateScript({ Test-Path -LiteralPath $_ -PathType Container })]
    [string]$WorkingDirectory,

    [string]$HarnessPath,

    [Parameter(ValueFromRemainingArguments)]
    [string[]]$ArgumentList = @()
  )

  begin {
    $fn = 'Invoke-AceOutpostMeteredPrompt'
    $mn = 'ATAP.Utilities.PowerShell'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Function started'

    # Helper-load fallback for running this file from source without the module imported.
    if (-not (Get-Command -Name 'Start-AceOutpostMeteredHarness' -ErrorAction SilentlyContinue)) {
      $corePath = Join-Path -Path $PSScriptRoot -ChildPath 'Start-AceOutpostMeteredHarness.ps1'
      if (Test-Path -LiteralPath $corePath -PathType Leaf) {
        . $corePath
      }
    }

    # Per-client shape of the non-interactive invocation. HarnessFlag is the first element of the
    # child vector; MeteringClaim is the honest, per-client statement returned to the caller.
    $clientSettings = @{
      ClaudeCode = @{
        ClientId      = 'claude-code'
        Executable    = 'claude'
        HarnessFlag   = @('-p')
        MeteringClaim = 'Claude Code receives the proven invocation-scoped Node CA settings automatically. Claude tool shells inherit the harness block, so child-tool isolation is not claimed and their traffic may also route through the listener (15.190.f section 4).'
      }
      Codex      = @{
        ClientId      = 'codex'
        Executable    = 'codex'
        HarnessFlag   = @('exec')
        MeteringClaim = 'Harness traffic only: codex.exe tool shells are not metered, because shell_environment_policy inherit = "core" strips every proxy and CA variable (15.190.f section 2.5).'
      }
    }
    $clientSetting = $clientSettings[$Client]

    # Codex API-key mode. Opt-in only: the default stays the subscription so existing callers are
    # unchanged, and every way of asking for an ambiguous mix is refused rather than guessed.
    $apiKeyProfileName = 'apikey'
    if ($AuthMode -eq 'ApiKey') {
      if ($Client -ne 'Codex') {
        throw "AuthMode ApiKey is supported only for the Codex client, not '$Client'."
      }
      # Refuse every form that could pick another profile or provider and so move billing off the
      # API key: -p X, -pX, --profile X, --profile=X, and config overrides (-c/--config, separate,
      # attached or with '=') whose value sets profile, model_provider or model_providers.*.
      $overrideKeyPattern = '^\s*(profile|model_provider|model_providers)\b'
      $conflictingProfileArgument = $null
      $callerArguments = @($ArgumentList)
      for ($index = 0; $index -lt $callerArguments.Count -and $null -eq $conflictingProfileArgument; $index++) {
        $argument = [string]$callerArguments[$index]
        if ($argument -ceq '-p' -or $argument -cmatch '^-p.' -or $argument -ieq '--profile' -or $argument -like '--profile=*') {
          $conflictingProfileArgument = $argument
          continue
        }
        $overrideValue = $null
        if ($argument -ceq '-c' -or $argument -ieq '--config') {
          if ($index + 1 -lt $callerArguments.Count) { $overrideValue = [string]$callerArguments[$index + 1] }
        } elseif ($argument -cmatch '^-c(.+)$') {
          $overrideValue = $Matches[1]
        } elseif ($argument -imatch '^--config=(.*)$') {
          $overrideValue = $Matches[1]
        }
        if ($null -ne $overrideValue -and $overrideValue -imatch $overrideKeyPattern) {
          $conflictingProfileArgument = "$argument $overrideValue".Trim()
        }
      }
      if ($null -ne $conflictingProfileArgument) {
        throw "AuthMode ApiKey selects the '$apiKeyProfileName' Codex profile itself; remove '$conflictingProfileArgument' from ArgumentList."
      }
    } elseif ($PSBoundParameters.ContainsKey('ProviderApiKeySecretName')) {
      throw 'ProviderApiKeySecretName applies only with -AuthMode ApiKey.'
    }

    $invocationMarkerName = 'ACEOUTPOST_METERED_INVOCATION'
    $parentMarkerName = 'ACEOUTPOST_METERED_PARENT_INVOCATION'
    $harnessProcessNames = @('claude', 'codex')
    $ancestryDepthLimit = 32
  }

  process {
    $invocationId = [guid]::NewGuid().ToString('D')
    $startedAt = [DateTimeOffset]::UtcNow

    # Nested-invocation evidence 1 of 2: the environment marker in OUR OWN block. Reading our own
    # process block is a read of our own state, never a write. Absent until the core extension
    # described in NOTES exists, and absent inside Codex tool shells regardless (15.190.f 2.5).
    $parentInvocationId = [Environment]::GetEnvironmentVariable($invocationMarkerName, 'Process')
    if ([string]::IsNullOrWhiteSpace($parentInvocationId)) { $parentInvocationId = $null }

    # Nested-invocation evidence 2 of 2: process ancestry. ParentProcessId is public for every
    # process, so this works for a foreign harness ancestor even though its environment block does
    # not (15.190.b section 5.2). Bounded, and tolerant of an ancestor that has already exited.
    $ancestorHarnessProcessId = $null
    $ancestorHarnessName = $null
    $ancestry = [System.Collections.Generic.List[string]]::new()
    try {
      $cursor = Get-Process -Id $PID -ErrorAction Stop
      for ($depth = 0; $depth -lt $ancestryDepthLimit -and $null -ne $cursor; $depth++) {
        $parent = $cursor.Parent
        if ($null -eq $parent) { break }
        $ancestry.Add(('{0}:{1}' -f $parent.Id, $parent.ProcessName))
        if ($null -eq $ancestorHarnessProcessId -and $parent.ProcessName -in $harnessProcessNames) {
          $ancestorHarnessProcessId = $parent.Id
          $ancestorHarnessName = $parent.ProcessName
        }
        $cursor = $parent
      }
    } catch {
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message "Process ancestry walk stopped early: $($_.Exception.Message)"
    }

    # Environment selection (2026-11-28): unless the caller pins ProxyPort or StateDirectory, the
    # AceOutpost environment chooses the port and the interception-root PEM. It is resolved here so
    # Claude's settings name the same PEM the core preflights; the core resolves it again.
    $resolvedEnvironment = $null
    if (-not $PSBoundParameters.ContainsKey('ProxyPort') -and -not $PSBoundParameters.ContainsKey('StateDirectory')) {
      if (-not (Get-Command -Name Resolve-AceOutpostInterceptionEnvironment -ErrorAction SilentlyContinue)) {
        . (Join-Path $PSScriptRoot 'Resolve-AceOutpostInterceptionEnvironment.ps1')
      }
      $resolveParameters = @{}
      if ($PSBoundParameters.ContainsKey('Environment')) { $resolveParameters.Environment = $Environment }
      if ($PSBoundParameters.ContainsKey('EnvironmentMapPath')) { $resolveParameters.MapPath = $EnvironmentMapPath }
      $resolvedEnvironment = Resolve-AceOutpostInterceptionEnvironment @resolveParameters
    }

    $nestingEvidence = @()
    if ($null -ne $parentInvocationId) { $nestingEvidence += 'EnvironmentMarker' }
    if ($null -ne $ancestorHarnessProcessId) { $nestingEvidence += 'ProcessAncestry' }
    $isNested = $nestingEvidence.Count -gt 0

    # Compose the child vector as DISCRETE items. Claude's --settings value is generated from the
    # same public PEM path the core preflights. A caller-supplied settings option is rejected so
    # option ordering cannot silently replace or weaken the required trust contract.
    $automaticClientArguments = [System.Collections.Generic.List[string]]::new()
    if ($Client -eq 'ClaudeCode') {
      $conflictingSettingsArgument = $ArgumentList | Where-Object {
        $_ -ieq '--settings' -or $_ -like '--settings=*'
      } | Select-Object -First 1
      if ($null -ne $conflictingSettingsArgument) {
        throw 'ClaudeCode ArgumentList must not contain --settings or --settings=; the metered adapter reserves that option for its invocation-scoped CA trust document.'
      }

      $rootPem = if ($null -ne $resolvedEnvironment) { $resolvedEnvironment.RootPemPath } else { Join-Path -Path $StateDirectory -ChildPath 'AceOutpost-Interception-Root.pem' }
      $claudeTrustSettings = [ordered]@{
        env = [ordered]@{
          NODE_EXTRA_CA_CERTS          = $rootPem
          NODE_USE_SYSTEM_CA           = '1'
          NODE_TLS_REJECT_UNAUTHORIZED = '1'
        }
      } | ConvertTo-Json -Depth 3 -Compress
      $automaticClientArguments.Add('--settings')
      $automaticClientArguments.Add($claudeTrustSettings)
    }

    # Order: harness flag(s), caller arguments, automatic client arguments, end-of-options marker,
    # prompt. Nothing is joined or re-quoted; only the reserved Claude settings option is inspected.
    $childArguments = [System.Collections.Generic.List[string]]::new()
    foreach ($flag in $clientSetting.HarnessFlag) { $childArguments.Add($flag) }
    if ($AuthMode -eq 'ApiKey') {
      $childArguments.Add('--profile')
      $childArguments.Add($apiKeyProfileName)
    }
    foreach ($argument in $ArgumentList) { $childArguments.Add($argument) }
    foreach ($argument in $automaticClientArguments) { $childArguments.Add($argument) }
    if (-not $OmitEndOfOptionsMarker) { $childArguments.Add('--') }
    $childArguments.Add($Prompt)

    # Pass-through to the core: only what the caller bound, so the core's own defaults govern.
    $coreParameters = @{
      Client         = $Client
      LaunchMode     = 'Wait'
      ArgumentList   = $childArguments.ToArray()
      Confirm        = $false
    }
    if ($null -ne $resolvedEnvironment) {
      $coreParameters['Environment'] = $resolvedEnvironment.Environment
      if ($PSBoundParameters.ContainsKey('EnvironmentMapPath')) { $coreParameters['EnvironmentMapPath'] = $EnvironmentMapPath }
    } else {
      $coreParameters['StateDirectory'] = $StateDirectory
    }
    foreach ($name in @('ProxyPort', 'NoProxy', 'ExcludeCurrentHostFromNoProxy', 'CredentialSecretName', 'WorkingDirectory', 'HarnessPath')) {
      if ($PSBoundParameters.ContainsKey($name)) { $coreParameters[$name] = $PSBoundParameters[$name] }
    }

    # Forward-compatible with the specified core extension: pass the ids only when the core
    # actually declares the parameters. Today it does not, and ChildMarkerDelivered stays false.
    $childMarkerDelivered = $false
    $coreCommand = Get-Command -Name 'Start-AceOutpostMeteredHarness' -ErrorAction Stop
    if ($coreCommand.Parameters.ContainsKey('InvocationId')) {
      $coreParameters['InvocationId'] = $invocationId
      if ($null -ne $parentInvocationId -and $coreCommand.Parameters.ContainsKey('ParentInvocationId')) {
        $coreParameters['ParentInvocationId'] = $parentInvocationId
      }
      $childMarkerDelivered = $true
    }

    # Credential bridge (0.2.18 core): the harness and its tool shells get a credential-free proxy
    # URL; the core's private bridge injects the credential for this process tree only. Requested
    # whenever the core supports it, so an older core still runs (with the credential in its block).
    $credentialBridgeUsed = $false
    if ($coreCommand.Parameters.ContainsKey('CredentialBridge')) {
      $coreParameters['CredentialBridge'] = $true
      $credentialBridgeUsed = $true
    }

    # API-key mode needs a core that can place the key in the child's block. An older core would
    # start Codex with the apikey profile and no key, so refuse instead of failing inside Codex.
    if ($AuthMode -eq 'ApiKey') {
      if (-not $coreCommand.Parameters.ContainsKey('ProviderApiKeySecretName')) {
        throw 'AuthMode ApiKey requires Start-AceOutpostMeteredHarness with ProviderApiKeySecretName (ATAP.Utilities.PowerShell 0.2.22 or later).'
      }
      $coreParameters['ProviderApiKeySecretName'] = $ProviderApiKeySecretName
    }

    if ($Client -eq 'ClaudeCode') {
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message "Invocation $invocationId targets ClaudeCode with the adapter-owned invocation-scoped CA settings."
    }
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message "Invocation $invocationId ($Client) parent=$(if ($null -ne $parentInvocationId) { $parentInvocationId } else { '<none>' }) ancestorHarness=$(if ($null -ne $ancestorHarnessProcessId) { "$ancestorHarnessName/$ancestorHarnessProcessId" } else { '<none>' }) caller=$PID argumentCount=$($childArguments.Count)."

    $launch = $null
    $started = $false
    if ($PSCmdlet.ShouldProcess("$Client non-interactive prompt (invocation $invocationId)", 'Run through the AceOutpost metered launch core')) {
      # No try/catch. A refusal from the core - dead listener, missing root, unresolvable
      # credential - propagates unchanged. Softening it here is exactly the failure this adapter
      # exists to prevent: a skill that believes it ran metered when it did not.
      $launch = Start-AceOutpostMeteredHarness @coreParameters
      $started = [bool]$launch.Started
    }
    $endedAt = [DateTimeOffset]::UtcNow

    # The claim says no more than was seen. One relayed connection, from the harness or a program it
    # started, does not prove that all traffic was metered; none at all means nothing was.
    $meteredTrafficObserved = if ($started) { $launch.MeteredTrafficObserved } else { $null }
    if (-not $started) {
      $meteringClaim = 'No metering claim: the harness was not started.'
    } elseif ($meteredTrafficObserved -eq $true) {
      $meteringClaim = "Traffic was seen on the proxy; this does not prove that all of it was metered. $($clientSetting.MeteringClaim)"
    } elseif ($null -eq $meteredTrafficObserved) {
      $meteringClaim = 'Not confirmed: the launch core did not report whether traffic went through the AceOutpost proxy. Do not report this run as metered.'
    } else {
      $meteringClaim = 'Not metered: the harness made no connection through the AceOutpost proxy bridge. Do not report this run as metered.'
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "Invocation $invocationId ($Client) made no connection through the proxy bridge and must not be reported as metered."
    }

    $result = [PSCustomObject]@{
      InvocationId             = $invocationId
      ParentInvocationId       = $parentInvocationId
      IsNested                 = $isNested
      NestingEvidence          = @($nestingEvidence)
      AncestorHarnessProcessId = $ancestorHarnessProcessId
      AncestorHarnessName      = $ancestorHarnessName
      ProcessAncestry          = @($ancestry)
      CallerProcessId          = $PID
      ChildMarkerDelivered     = $childMarkerDelivered
      CredentialBridgeUsed     = $credentialBridgeUsed
      ClaudeRoutePinned        = [bool]($null -ne $launch -and $launch.ClaudeRoutePinned)
      ClaudeRemovedVariableNames = @($launch.ClaudeRemovedVariableNames | Where-Object { $_ })
      InvocationMarkerName     = $invocationMarkerName
      ParentMarkerName         = $parentMarkerName
      Client                   = $Client
      ClientId                 = $clientSetting.ClientId
      MeteringClaim            = $meteringClaim
      MeteredTrafficObserved   = $meteredTrafficObserved
      HarnessFlag              = @($clientSetting.HarnessFlag)
      EndOfOptionsMarker       = -not $OmitEndOfOptionsMarker
      ArgumentCount            = $childArguments.Count
      Started                  = $started
      HarnessPath              = if ($null -ne $launch) { $launch.HarnessPath } else { $null }
      HarnessProcessId         = if ($null -ne $launch) { $launch.ProcessId } else { $null }
      WorkingDirectory         = if ($null -ne $launch) { $launch.WorkingDirectory } else { $null }
      ProxyPort                = if ($PSBoundParameters.ContainsKey('ProxyPort')) { $ProxyPort } elseif ($null -ne $launch) { [int]([uri]$launch.ProxyEndpoint).Port } else { $null }
      ProxyEndpoint            = if ($null -ne $launch) { $launch.ProxyEndpoint } else { $null }
      TrustVariable            = if ($null -ne $launch) { $launch.TrustVariable } else { $null }
      CredentialSecretName     = if ($null -ne $launch) { $launch.CredentialSecretName } else { $null }
      AuthMode                 = $AuthMode
      ProviderApiKeySecretName = if ($AuthMode -eq 'ApiKey') { $ProviderApiKeySecretName } else { $null }
      StartedAt                = $startedAt
      EndedAt                  = $endedAt
      ExitCode                 = if ($null -ne $launch) { $launch.ExitCode } else { $null }
      StdOut                   = if ($null -ne $launch) { $launch.StandardOutput } else { $null }
      StdErr                   = if ($null -ne $launch) { $launch.StandardError } else { $null }
    }

    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "Invocation $invocationId ($Client) completed: started=$started exitCode=$(if ($null -ne $result.ExitCode) { $result.ExitCode } else { '<none>' }) harnessPid=$(if ($null -ne $result.HarnessProcessId) { $result.HarnessProcessId } else { '<none>' })."
    $result
  }

  end {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Function ended'
  }
}
