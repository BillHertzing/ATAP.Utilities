function Start-AceOutpostMeteredHarness {
  <#
  .SYNOPSIS
    Starts one AI harness child process with a private AceOutpost proxy environment block.
  .DESCRIPTION
    Composes the documented AceOutpost forward-proxy environment (HTTP_PROXY, HTTPS_PROXY,
    NO_PROXY, and the client's interception-root trust variable) and applies it to exactly one
    child process at process creation. The block is a copy of the current process's environment
    plus those entries; it is handed to the child by CreateProcess and is never written to the
    calling process, to another process, or to the User or Machine environment scopes.

    This is the shared launch core ratified by Task 15.190.a. It exists because
    Set-AceOutpostProxyEnvironment can only make the proxy credential durable by persisting it
    at User or Machine scope, where every process on the host inherits it. The credential is
    resolved from the approved secret store, interpolated into the child's block, and scrubbed
    from local variables; it is never returned, logged, or persisted.

    The function fails closed. Three preconditions are all checked before CreateProcess, so a
    failure never leaves a partially proxied harness running: the interception root must exist,
    the loopback proxy listener must answer, and the proxy credential must resolve to a valid
    username:secret pair. There is no degraded, unproxied fallback mode, and the function never
    sets NODE_TLS_REJECT_UNAUTHORIZED at any value under any failure condition.
  .PARAMETER Client
    The AceOutpost client identity: ClaudeCode or Codex. Mapped internally to the service's
    clientId, matching Set-AceOutpostProxyEnvironment.
  .PARAMETER LaunchMode
    Wait runs the child to completion, drains its redirected output, and returns its exit code.
    Detach starts the child and returns immediately without waiting. Interactive runs the child
    in this console without redirecting anything and returns its exit code when it exits; use it
    for interactive CLI harnesses started from a taskbar launcher.
  .PARAMETER CredentialBridge
    Keeps the proxy credential out of the child process. The child's HTTP_PROXY and HTTPS_PROXY
    name a process-private loopback bridge (http://127.0.0.1:<port>, no userinfo); the bridge
    accepts connections only from the launched process and its descendants and adds the
    credential, resolved here by SecretName, on the hop to the AceOutpost listener. Nothing the
    harness or its tool shells can read contains the credential. Requires LaunchMode Wait or
    Interactive, because the bridge lives exactly as long as the harness. Not for packaged
    desktop apps, which use ChromiumProxyBridge.

    ClaudeCode requires this switch. Claude Code lets a user or
    project settings file replace inherited proxy variables, so the core repeats the bridge address,
    the NO_PROXY entry, an empty ANTHROPIC_BASE_URL and empty provider switches in the --settings
    document, which takes precedence over those files. Without the bridge, that document would put the
    proxy credential on a command line.

    Some inherited names, such as ANTHROPIC_UNIX_SOCKET and CLAUDE_CODE_PROVIDER_MANAGED_BY_HOST,
    make Claude Code ignore that document. Inherited CLAUDE_ and ANTHROPIC_ names therefore reach it
    only when they are on a known list (Remove-AceOutpostClaudeInheritedName); the result lists the
    others in ClaudeRemovedVariableNames. To use another setting, put it in a Claude settings file.
    The launch is refused when managed Claude settings set a route name or use a policy helper,
    because managed settings take precedence over --settings.
  .PARAMETER ProxyPort
    AceOutpost's loopback proxy listener port. The documented default is 50055.
  .PARAMETER NoProxy
    Base value for the child's NO_PROXY entry. Its entries are kept exactly as supplied. The
    current host name is appended unless ExcludeCurrentHostFromNoProxy is set.
  .PARAMETER ExcludeCurrentHostFromNoProxy
    Leaves the current host name out of the child's NO_PROXY entry, so the entry is exactly the
    NoProxy value. By default the lowercase short host name is appended, unless NoProxy already
    lists it in any casing, so a child's intranet calls to this host do not go through the
    metered proxy. A fully qualified name is not added.
  .PARAMETER CredentialSecretName
    SecretName resolved through Get-SecretATAP. Defaults to the documented per-client name.
    Only a name is accepted; there is deliberately no credential, password, or proxy-URL
    parameter, so the sole credential path is the approved secret store.
  .PARAMETER ProviderApiKeySecretName
    Refused for every client. It put the OpenAI API key in the environment of Codex, where the
    programs that Codex starts could read it. API credits return with the private Codex API
    gateway (Sprint 0017 Task 17.84). Any inherited OPENAI_API_KEY and CODEX_API_KEY are removed
    from a Codex child's block.
  .PARAMETER ApiCredits
    Pays for this Codex session with OpenAI API credits instead of the ChatGPT subscription. Codex
    sends its model requests to a private gateway in this process, which adds the key; Codex never
    receives it. Requires Codex, CredentialBridge, an AceOutpost environment, PowerShell 7.6 and the
    protected binding file with the project, key and monthly limit. Without that file nothing starts.
    There is no fallback to the subscription. The result has an extra CodexApi property.
  .PARAMETER CodexApiBindingPath
    Overrides the path of the binding file. Only with ApiCredits.
  .PARAMETER StateDirectory
    Legacy explicit location of AceOutpost-Interception-Root.pem. When neither StateDirectory nor
    ProxyPort is supplied, both come from the selected AceOutpost environment instead (see
    Environment). Supplying either keeps the explicit, pre-environment behaviour.
  .PARAMETER Environment
    AceOutpost environment whose proxy port and interception root to use: Production, QA,
    Integration, Dev<User> or Exp<User>. Defaults to ATAP_ACEOUTPOST_ENVIRONMENT. With
    neither, and without explicit ProxyPort/StateDirectory, the launch is refused.
  .PARAMETER EnvironmentMapPath
    Overrides the protected environment map path. Cannot be combined with legacy explicit port or state.
  .PARAMETER ExpectedEnvironmentMapSha256
    Exact public map digest returned by the initial tier selection. Requires explicit Environment and
    EnvironmentMapPath. Refuses a changed map or wrong listener owner before launch.
  .PARAMETER RequireCredentialFreeDesktop
    Requires the explicit tier/map/digest, ChromiumProxyBridge, and Wait mode. An ordinary
    environment-capable executable or packaged private bootstrap is required. An activation that
    cannot pass a private environment to the backend is refused.
  .PARAMETER WorkingDirectory
    Working directory for the child process. Defaults to the caller's current directory.
  .PARAMETER HarnessPath
    Full path to the harness executable. When omitted the client's CLI is resolved from PATH.
  .PARAMETER ChromiumProxyBridge
    Starts a process-private loopback proxy bridge and supplies Chromium command-line proxy
    switches to the child. Not for ClaudeCode. Use this for packaged desktop applications that ignore HTTP_PROXY
    and HTTPS_PROXY. The bridge accepts only the launched process and its descendants, injects
    the AceOutpost proxy credential upstream, disables QUIC, and requires LaunchMode Wait so the
    bridge lifetime exactly matches the desktop process lifetime.
  .PARAMETER InvocationId
    Identifier of this metered call, written into the child's block as
    ACEOUTPOST_METERED_INVOCATION. When supplied it is assigned unconditionally, so any value the
    calling process inherited is overwritten rather than preserved. When omitted, neither marker
    name is touched and the child inherits whatever the calling process carries, exactly as it
    did before this parameter existed. The value is an opaque identifier, never a secret; the
    adapter Invoke-AceOutpostMeteredPrompt supplies a fresh GUID per call.
  .PARAMETER ParentInvocationId
    Identifier of the enclosing metered call, written into the child's block as
    ACEOUTPOST_METERED_PARENT_INVOCATION. Honoured only when InvocationId is also supplied. When
    InvocationId is supplied and this is omitted, empty, or whitespace, the parent marker is
    REMOVED from the child's block so a stale inherited parent id cannot flow through.
  .PARAMETER ArgumentList
    Arguments passed to the child verbatim. Collected from the remaining arguments and never
    parsed, re-quoted, or interpreted by this function, with one exception: for ClaudeCode with
    CredentialBridge, the route is added to the --settings document, or a document is added when
    there is none. That document must be one inline JSON object without its own route entries.
  .OUTPUTS
    PSCustomObject with redacted launch metadata. The proxy endpoint it reports carries no
    userinfo. MeteredTrafficObserved is false when a finished bridge launch relayed no connection;
    such a run must not be reported as metered. True does not prove that all traffic was metered.
    It is null without a bridge or when nothing was started.
  .EXAMPLE
    Start-AceOutpostMeteredHarness -Client Codex -LaunchMode Wait exec -- 'Summarize this repo'

    Runs a metered Codex prompt to completion and returns its exit code and drained output. The
    end-of-options marker precedes the prompt because in the Codex CLI '-p' is --profile, not a
    prompt flag; this function passes the vector through without interpreting any of it.
  .EXAMPLE
    Start-AceOutpostMeteredHarness -Client Codex -LaunchMode Detach

    Starts a metered interactive Codex session and returns without waiting.
  .EXAMPLE
    Start-AceOutpostMeteredHarness -Client ClaudeDesktop -LaunchMode Wait `
      -HarnessPath 'C:\Program Files\Claude\Claude.exe' -ChromiumProxyBridge

    Starts packaged Claude Desktop through a process-private authenticated proxy bridge and
    waits for the desktop process to exit.
  .NOTES
    Ratified design: Task15.190.a-SharedLaunchCoreDecisionPacket.md, sections 2, 2.1, 3, and 6.

    Two implementation notes that differ from a literal reading of that packet, both recorded
    as coverage findings for Task 15.190.c:

    1. Packet section 2.1 proposes setting lowercase twins (http_proxy, https_proxy) alongside
       the uppercase names. On Windows that is not expressible:
       ProcessStartInfo.Environment is an ordinal-case-insensitive dictionary, so assigning a
       second casing overwrites the first entry rather than adding one. The intent is satisfied
       regardless, because the Windows environment block is itself case-insensitive and a child
       reading the lowercase spelling resolves the uppercase entry. Only canonical uppercase
       names are set.
    2. NODE_TLS_REJECT_UNAUTHORIZED is removed from the child's block when it is inherited from
       the parent. The packet forbids ever setting it; allowing an ambient certificate-
       verification bypass to flow into the metered child would defeat the same guarantee by a
       different route. Removal is never a substitute for trust material.
    3. The invocation markers (Task 15.190.e contract section 5.3) are OVERWRITTEN, not set when
       absent. The child's block starts as a copy of this process's block, so a marker this
       process inherited from its own metered launch would otherwise flow unchanged into the
       child: a harness started from a nested call would be stamped with its grandparent's id,
       silently mis-attributing the exchange. That stale inheritance was observed in the
       adapter's nested test before this extension existed. Both markers are therefore assigned
       or removed at composition whenever -InvocationId is bound, and left exactly as inherited
       when it is not, so callers that do not opt in see no change in behaviour.

    Packaged Chromium clients do not consistently honor proxy environment variables. The
    ChromiumProxyBridge path therefore supplies explicit Chromium routing switches while
    preserving certificate verification and the same child-only environment contract.
  .LINK
    AceOutpost.Windows/Documentation/AceOutpostService-ProxyEnablement.md
  #>
  [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium')]
  [OutputType([PSCustomObject])]
  param(
    [Parameter(Mandatory)]
    [ValidateSet('ClaudeCode', 'ClaudeDesktop', 'Codex')]
    [string]$Client,

    [ValidateSet('Wait', 'Detach', 'Interactive')]
    [string]$LaunchMode = 'Wait',

    [ValidateRange(50000, 50099)]
    [int]$ProxyPort = 50055,

    [ValidateNotNullOrEmpty()]
    [string]$NoProxy = 'localhost,127.0.0.1,::1',

    [switch]$ExcludeCurrentHostFromNoProxy,

    [ValidateNotNullOrEmpty()]
    [string]$CredentialSecretName,

    [ValidateNotNullOrEmpty()]
    [string]$ProviderApiKeySecretName,

    [switch]$ApiCredits,

    [ValidateNotNullOrEmpty()]
    [string]$CodexApiBindingPath,

    [ValidateNotNullOrEmpty()]
    [string]$StateDirectory = 'C:\ProgramData\ATAP\AceOutpostService\state',

    [ValidatePattern('^(Production|QA|Integration|(Dev|Exp)[A-Za-z][A-Za-z0-9]{0,31})$')]
    [string]$Environment,

    [ValidateNotNullOrEmpty()]
    [string]$EnvironmentMapPath,

    [ValidatePattern('^[0-9A-Fa-f]{64}$')]
    [string]$ExpectedEnvironmentMapSha256,

    [ValidateScript({ Test-Path -LiteralPath $_ -PathType Container })]
    [string]$WorkingDirectory = $PWD.ProviderPath,

    [string]$HarnessPath,

    [switch]$ChromiumProxyBridge,

    [switch]$RequireCredentialFreeDesktop,

    # Keeps the proxy credential out of the child entirely: the child's HTTP_PROXY/HTTPS_PROXY name
    # a process-private loopback bridge with no userinfo, and the bridge adds the credential on the
    # hop to the AceOutpost listener for connections from the launched process tree only.
    [switch]$CredentialBridge,

    [ValidateNotNullOrEmpty()]
    [string]$InvocationId,

    [string]$ParentInvocationId,

    # MSIX/packaged desktop apps (the Claude and Codex desktops are MSIX packages) cannot be
    # started by CreateProcess on their WindowsApps path from a non-elevated token: the folder
    # ACL denies it ("Access is denied"). utat022 only ever worked because it runs with UAC
    # disabled. When this AppUserModelId (PackageFamilyName!ApplicationId, for example
    # 'Claude_pzs8sxrjxfjjc!Claude') is supplied, the app is started through
    # IApplicationActivationManager instead - the supported launch path for packaged apps -
    # which still returns the process id the desktop proxy bridge binds to. Activation cannot
    # carry an environment block. Codex Desktop's app-server needs the proxy environment, so
    # PackagedAppBootstrapExecutablePath selects the private package-token launch below.
    [ValidatePattern('^[A-Za-z0-9.\-]+_[a-z0-9]{13}![A-Za-z0-9.\-]+$')]
    [string]$PackagedAppUserModelId,

    # Codex Desktop's packaged activation does not receive ProcessStartInfo.Environment.
    # A suspended alias from the same package supplies its token for a private environment
    # launch; the bridge is bound to the suspended desktop PID before it resumes.
    [string]$PackagedAppBootstrapExecutablePath,

    # Claude's MSIX package declares no appExecutionAlias, so it has no package-owned alias to
    # supply a token and cannot use PackagedAppBootstrapExecutablePath. Its metered instance is
    # therefore an ordinary activation, and a later Start-menu or self-restart activation creates
    # a second process outside the metered tree. The bridge correctly rejects that orphan, which
    # the desktop surfaces as "Couldn't connect to Claude". This switch registers the supplied
    # AppUserModelId with a guard that terminates any same-package process outside the tree and
    # foregrounds the metered window, so the activation is routed back into the meter.
    [switch]$GuardPackagedAppReactivation,

    # The alias keeps -a from being ambiguous with ApiCredits.
    [Parameter(ValueFromRemainingArguments)]
    [Alias('a')]
    [string[]]$ArgumentList = @()
  )

  begin {
    $fn = 'Start-AceOutpostMeteredHarness'
    $mn = 'ATAP.Utilities.PowerShell'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Function started'

    # Refused before anything else, so that no environment, secret or process is touched.
    if ($PSBoundParameters.ContainsKey('ProviderApiKeySecretName')) {
      throw 'ProviderApiKeySecretName is turned off: it would put the OpenAI API key in the environment of Codex, where the programs that Codex starts could read it. Leave it out to use the ChatGPT subscription. API credits return with the private Codex API gateway (Sprint 0017 Task 17.84).'
    }

    # ClaudeDesktop is a separate client from ClaudeCode even though both are Claude and both
    # trust the root through NODE_EXTRA_CA_CERTS. They are distinct ClientIds so the proxy
    # authenticates, and therefore meters, the packaged desktop separately from the CLI. Before
    # this entry existed the desktop adapter passed -Client ClaudeCode and every desktop
    # exchange was attributed to the CLI's credential.
    $clientSettings = @{
      ClaudeCode    = @{ ClientId = 'claude-code'; TrustVariable = 'NODE_EXTRA_CA_CERTS'; Executable = 'claude' }
      ClaudeDesktop = @{ ClientId = 'claude-desktop'; TrustVariable = 'NODE_EXTRA_CA_CERTS'; Executable = 'claude' }
      Codex         = @{ ClientId = 'codex'; TrustVariable = 'SSL_CERT_FILE'; Executable = 'codex' }
    }
    $clientSetting = $clientSettings[$Client]
    $legacyRoute = $PSBoundParameters.ContainsKey('ProxyPort') -or $PSBoundParameters.ContainsKey('StateDirectory')
    $explicitTier = $PSBoundParameters.ContainsKey('Environment')
    $explicitMap = $PSBoundParameters.ContainsKey('EnvironmentMapPath')
    $expectedMap = $PSBoundParameters.ContainsKey('ExpectedEnvironmentMapSha256')
    if ($legacyRoute -and ($explicitTier -or $explicitMap -or $expectedMap)) {
      throw 'Environment and EnvironmentMapPath cannot be combined with legacy ProxyPort or StateDirectory.'
    }
    if ($expectedMap -and (-not $explicitTier -or -not $explicitMap)) {
      throw 'ExpectedEnvironmentMapSha256 requires explicit Environment and EnvironmentMapPath.'
    }
    if ($expectedMap -and $NoProxy -ne 'localhost,127.0.0.1,::1') {
      throw 'A digest-bound launcher cannot override the approved loopback NO_PROXY entries.'
    }
    if ($PSBoundParameters.ContainsKey('CodexApiBindingPath') -and -not $ApiCredits) {
      throw 'CodexApiBindingPath requires ApiCredits.'
    }
    # Checked before the environment, a secret or a process is touched, so that a session cannot
    # cost anything until the binding file with the monthly limit exists.
    $codexApiBinding = $null
    if ($ApiCredits) {
      if ($Client -ne 'Codex' -or -not $CredentialBridge -or $legacyRoute) {
        throw 'ApiCredits requires Codex, CredentialBridge and an AceOutpost environment instead of ProxyPort or StateDirectory.'
      }
      if ($NoProxy -ne 'localhost,127.0.0.1,::1') {
        throw 'ApiCredits cannot override the loopback NO_PROXY entries, because Codex must reach the gateway directly.'
      }
      foreach ($helperName in 'Resolve-AceOutpostCodexApiBinding', 'Resolve-AceOutpostCodexApiSettings', 'Get-AceOutpostCodexApiArguments', 'Import-AceOutpostCodexApiGatewayType') {
        if (-not (Get-Command -Name $helperName -ErrorAction SilentlyContinue)) {
          . (Join-Path $PSScriptRoot "..\private\$helperName.ps1")
        }
      }
      $codexApiBindingParameters = @{}
      if ($PSBoundParameters.ContainsKey('CodexApiBindingPath')) { $codexApiBindingParameters.Path = $CodexApiBindingPath }
      $codexApiBinding = Resolve-AceOutpostCodexApiBinding @codexApiBindingParameters
      Import-AceOutpostCodexApiGatewayType
      $codexApiKeySecretName = 'OpenAI.Codex.API.Key'
      # Model requests must use the gateway, and the sign-in for the subscription is not needed.
      # Bill allows chatgpt.com itself for now, but not the names below it (2026-12-22).
      $codexApiRefusedHosts = [string[]]@('.chatgpt.com', 'api.openai.com', '.api.openai.com', 'auth.openai.com', 'api.github.com', 'raw.githubusercontent.com')
    }
    if ($RequireCredentialFreeDesktop) {
      if (-not $expectedMap -or -not $ChromiumProxyBridge -or $LaunchMode -ne 'Wait') {
        throw 'RequireCredentialFreeDesktop requires explicit Environment, EnvironmentMapPath, ExpectedEnvironmentMapSha256, ChromiumProxyBridge and LaunchMode Wait.'
      }
      if ($Client -notin 'Codex', 'ClaudeDesktop') {
        throw 'RequireCredentialFreeDesktop is supported only for Codex and Claude Desktop.'
      }
      if ($GuardPackagedAppReactivation) {
        throw 'RequireCredentialFreeDesktop cannot use the legacy guard that terminates same-package processes outside the launched tree.'
      }
      if (-not [string]::IsNullOrWhiteSpace($PackagedAppUserModelId) -and
          [string]::IsNullOrWhiteSpace($PackagedAppBootstrapExecutablePath)) {
        throw 'Packaged activation without a private environment bootstrap cannot establish a credential-free Desktop backend route.'
      }
    }

    function Get-SelectedListenerOwner([string]$Tier, [int]$Port) {
      $listeners = @(Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction Stop)
      $owners = @($listeners.OwningProcess | Sort-Object -Unique)
      if ($owners.Count -ne 1 -or $owners[0] -le 0) {
        throw "The selected AceOutpost tier '$Tier' does not have one listener owner on port $Port."
      }
      $services = @(Get-CimInstance Win32_Service -Filter "ProcessId=$($owners[0])" -Property Name, State, ProcessId -ErrorAction Stop |
        Where-Object { $_.State -eq 'Running' -and $_.ProcessId -eq $owners[0] })
      # The canonical Experimental/Development tiers retain the per-developer Windows service names.
      $expectedName = switch ($Tier) {
        'Production'   { '^AceOutpostService$' }
        'Experimental' { '^AceOutpostService(?:Experimental|Exp[A-Za-z][A-Za-z0-9]{0,31})$' }
        'Development'  { '^AceOutpostService(?:Development|Dev[A-Za-z][A-Za-z0-9]{0,31})$' }
        default        { '^' + [regex]::Escape("AceOutpostService$Tier") + '$' }
      }
      $tierServices = @($services | Where-Object { $_.Name -match $expectedName })
      if ($services.Count -ne 1 -or $tierServices.Count -ne 1) {
        throw "The selected AceOutpost tier '$Tier' does not own listener port $Port."
      }
      [pscustomobject]@{ ProcessId = [int]$owners[0]; ServiceName = [string]$tierServices[0].Name }
    }
    # Environment selection (2026-11-28): unless the caller pins the port or the state directory,
    # the AceOutpost environment (parameter, else ATAP_ACEOUTPOST_ENVIRONMENT) chooses both the
    # listener port and the interception-root PEM from the protected environment map. There is no
    # default environment; an unselected environment refuses the launch.
    $resolvedEnvironment = $null
    if (-not $legacyRoute) {
      if (-not (Get-Command -Name Resolve-AceOutpostInterceptionEnvironment -ErrorAction SilentlyContinue)) {
        . (Join-Path $PSScriptRoot 'Resolve-AceOutpostInterceptionEnvironment.ps1')
      }
      $resolveParameters = @{}
      if ($PSBoundParameters.ContainsKey('Environment')) { $resolveParameters.Environment = $Environment }
      if ($PSBoundParameters.ContainsKey('EnvironmentMapPath')) { $resolveParameters.MapPath = $EnvironmentMapPath }
      $resolvedEnvironment = Resolve-AceOutpostInterceptionEnvironment @resolveParameters
      if ($expectedMap -and $resolvedEnvironment.EnvironmentMapSha256 -ne $ExpectedEnvironmentMapSha256) {
        throw 'The selected AceOutpost environment map changed after selection.'
      }
      $ProxyPort = $resolvedEnvironment.ProxyPort
      $rootPem = $resolvedEnvironment.RootPemPath
    } else {
      $rootPem = Join-Path -Path $StateDirectory -ChildPath 'AceOutpost-Interception-Root.pem'
    }
    if (-not $PSBoundParameters.ContainsKey('CredentialSecretName')) {
      $CredentialSecretName = "proxyCredential.Ace.AceOutpost.$($clientSetting.ClientId)"
    }
    $preflightTimeoutMilliseconds = 2000

    if ($ChromiumProxyBridge -and $LaunchMode -ne 'Wait') {
      throw 'ChromiumProxyBridge requires LaunchMode Wait so the private bridge remains available for the desktop process lifetime.'
    }
    if ($CredentialBridge) {
      if ($ChromiumProxyBridge -or -not [string]::IsNullOrWhiteSpace($PackagedAppUserModelId)) {
        throw 'CredentialBridge is for console harnesses; packaged desktop apps use ChromiumProxyBridge, which already keeps the credential in the bridge.'
      }
      if ($LaunchMode -eq 'Detach') {
        throw 'CredentialBridge requires LaunchMode Wait or Interactive so the private bridge lives exactly as long as the harness.'
      }
      if (-not ('ATAP.Utilities.PowerShell.AceOutpostDesktopProxyBridge' -as [type])) {
        $credentialBridgeTypePath = Join-Path $PSScriptRoot '..\lib\AceOutpostDesktopProxyBridge.types.ps1'
        if (-not (Test-Path -LiteralPath $credentialBridgeTypePath -PathType Leaf)) {
          throw "The required proxy credential bridge implementation was not found at '$credentialBridgeTypePath'."
        }
        . $credentialBridgeTypePath
      }
      if (-not ('ATAP.Utilities.PowerShell.AceOutpostDesktopProxyBridge' -as [type])) {
        throw 'The required proxy credential bridge type could not be loaded.'
      }
      # An older version of this module may have loaded its own type into this process first.
      if ($ApiCredits -and -not [ATAP.Utilities.PowerShell.AceOutpostDesktopProxyBridge].GetProperty('RefusedHostCounts')) {
        throw 'This PowerShell process already uses an older proxy credential bridge. Start the API-credit session in a new PowerShell process.'
      }
    }
    if ($expectedMap -and -not ($CredentialBridge -or $ChromiumProxyBridge)) {
      throw 'A digest-bound launch requires CredentialBridge or ChromiumProxyBridge.'
    }
    if ($Client -eq 'ClaudeCode' -and -not $CredentialBridge) {
      throw 'ClaudeCode requires CredentialBridge. Without it a Claude settings file could send traffic around the proxy, and pinning the route would put the proxy credential on the command line.'
    }
    $pinClaudeRoute = $Client -eq 'ClaudeCode' -and $CredentialBridge
    if ($pinClaudeRoute) {
      foreach ($helperName in 'Get-AceOutpostClaudeRouteName', 'Add-AceOutpostClaudeRouteSettings', 'Assert-AceOutpostClaudeManagedRoute', 'Remove-AceOutpostClaudeInheritedName') {
        if (-not (Get-Command -Name $helperName -ErrorAction SilentlyContinue)) {
          . (Join-Path $PSScriptRoot "..\private\$helperName.ps1")
        }
      }
    }
    if (-not (Get-Command -Name Test-AceOutpostProxyListener -ErrorAction SilentlyContinue)) {
      . (Join-Path $PSScriptRoot '..\private\Test-AceOutpostProxyListener.ps1')
    }
    if (($CredentialBridge -or $ChromiumProxyBridge) -and
        -not (Get-Command -Name Set-AceOutpostCredentialFreeProxyEnvironment -ErrorAction SilentlyContinue)) {
      . (Join-Path $PSScriptRoot '..\private\Set-AceOutpostCredentialFreeProxyEnvironment.ps1')
    }
    if ($Client -eq 'Codex' -and -not (Get-Command -Name Set-AceOutpostCodexProviderEnvironment -ErrorAction SilentlyContinue)) {
      . (Join-Path $PSScriptRoot '..\private\Set-AceOutpostCodexProviderEnvironment.ps1')
    }
    if ($GuardPackagedAppReactivation) {
      if ([string]::IsNullOrWhiteSpace($PackagedAppUserModelId) -or -not $ChromiumProxyBridge) {
        throw 'GuardPackagedAppReactivation requires PackagedAppUserModelId and ChromiumProxyBridge.'
      }
      if (-not ('ATAP.Utilities.PowerShell.PackagedAppReactivationGuard' -as [type])) {
        $reactivationGuardTypePath = Join-Path $PSScriptRoot '..\lib\AceOutpostPackagedAppReactivationGuard.types.ps1'
        if (-not (Test-Path -LiteralPath $reactivationGuardTypePath -PathType Leaf)) {
          throw "The packaged-app re-activation guard was not found at '$reactivationGuardTypePath'."
        }
        . $reactivationGuardTypePath
      }
      if (-not ('ATAP.Utilities.PowerShell.PackagedAppReactivationGuard' -as [type])) {
        throw 'The packaged-app re-activation guard type could not be loaded.'
      }
    }
    if ($PSBoundParameters.ContainsKey('PackagedAppBootstrapExecutablePath')) {
      if ($Client -ne 'Codex' -or -not $ChromiumProxyBridge -or
          [string]::IsNullOrWhiteSpace($PackagedAppUserModelId)) {
        throw 'A private packaged-app bootstrap requires Codex, ChromiumProxyBridge, and PackagedAppUserModelId.'
      }
      if (-not (Test-Path -LiteralPath $PackagedAppBootstrapExecutablePath -PathType Leaf)) {
        throw "The packaged-app bootstrap alias was not found at '$PackagedAppBootstrapExecutablePath'."
      }
      if (-not ('ATAP.Utilities.PowerShell.PackagedAppPrivateLauncher' -as [type])) {
        $privateLauncherTypePath = Join-Path $PSScriptRoot '..\lib\PackagedAppPrivateLauncher.types.ps1'
        if (-not (Test-Path -LiteralPath $privateLauncherTypePath -PathType Leaf)) {
          throw "The private packaged-app launcher was not found at '$privateLauncherTypePath'."
        }
        . $privateLauncherTypePath
      }
    }
    if ($ChromiumProxyBridge) {
      if (-not ('ATAP.Utilities.PowerShell.AceOutpostDesktopProxyBridge' -as [type])) {
        $bridgeTypePath = Join-Path $PSScriptRoot '..\lib\AceOutpostDesktopProxyBridge.types.ps1'
        if (-not (Test-Path -LiteralPath $bridgeTypePath -PathType Leaf)) {
          throw "The required desktop proxy bridge implementation was not found at '$bridgeTypePath'."
        }
        . $bridgeTypePath
      }
      if (-not ('ATAP.Utilities.PowerShell.AceOutpostDesktopProxyBridge' -as [type])) {
        throw 'The required desktop proxy bridge type could not be loaded.'
      }
      if (-not (Get-Command -Name Test-AceOutpostCurrentUserRootTrust -ErrorAction SilentlyContinue)) {
        $rootTrustTestPath = Join-Path $PSScriptRoot '..\private\Test-AceOutpostCurrentUserRootTrust.ps1'
        if (-not (Test-Path -LiteralPath $rootTrustTestPath -PathType Leaf)) {
          throw "The required desktop root-trust test was not found at '$rootTrustTestPath'."
        }
        . $rootTrustTestPath
      }

      $reservedChromiumProxyArguments = @(
        '^--proxy-server(?:=|$)',
        '^--proxy-bypass-list(?:=|$)',
        '^--no-proxy-server(?:=|$)',
        '^--disable-quic(?:=|$)',
        '^--ignore-certificate-errors(?:=|$)',
        '^--ignore-certificate-errors-spki-list(?:=|$)'
      )
      foreach ($argument in $ArgumentList) {
        if ($reservedChromiumProxyArguments.Where({ $argument -match $_ }, 'First').Count -gt 0) {
          throw "ArgumentList contains the reserved Chromium proxy argument '$argument'. The bridge owns all proxy-routing switches."
        }
      }
    }
  }

  process {
    $credential = $username = $secret = $proxyUrl = $null
    $process = $bridge = $reactivationGuard = $null
    $codexApiGateway = $codexApiKey = $codexApi = $null
    $rootCertificate = $rootChain = $null

    try {
      $listenerOwner = $null
      if ($expectedMap) {
        $listenerOwner = Get-SelectedListenerOwner -Tier $resolvedEnvironment.Environment -Port $ProxyPort
      }
      if ($pinClaudeRoute) {
        # Checked before the credential is resolved. The endpoint here is a placeholder; the real
        # one exists only once the bridge listens.
        Assert-AceOutpostClaudeManagedRoute
        $null = Add-AceOutpostClaudeRouteSettings -ArgumentList $ArgumentList -BridgeEndpoint 'http://127.0.0.1:1' -NoProxy $NoProxy
      }
      # Precondition 1 of 3 - CA trust material must be present (packet section 6.3).
      if (-not (Test-Path -LiteralPath $rootPem -PathType Leaf)) {
        throw "AceOutpost interception root was not found at '$rootPem'. Start AceOutpostService and confirm its proxy bootstrap completed before starting a metered harness."
      }
      if ($ChromiumProxyBridge) {
        try {
          $rootCertificatePem = Get-Content -LiteralPath $rootPem -Raw -ErrorAction Stop
          $rootCertificate = [System.Security.Cryptography.X509Certificates.X509Certificate2]::CreateFromPem($rootCertificatePem)
          $basicConstraints = $rootCertificate.Extensions |
            Where-Object { $_.Oid.Value -eq '2.5.29.19' } |
            Select-Object -First 1
          if ($null -eq $basicConstraints -or -not $basicConstraints.CertificateAuthority) {
            throw 'The interception root is not marked as a certificate authority.'
          }
          $rootChain = [System.Security.Cryptography.X509Certificates.X509Chain]::new()
          $rootChain.ChainPolicy.TrustMode = [System.Security.Cryptography.X509Certificates.X509ChainTrustMode]::CustomRootTrust
          $null = $rootChain.ChainPolicy.CustomTrustStore.Add($rootCertificate)
          $rootChain.ChainPolicy.RevocationMode = [System.Security.Cryptography.X509Certificates.X509RevocationMode]::NoCheck
          $rootChain.ChainPolicy.DisableCertificateDownloads = $true
          if ($rootCertificate.Subject -ne $rootCertificate.Issuer -or -not $rootChain.Build($rootCertificate)) {
            throw 'The interception root is not a currently valid, cryptographically self-signed certificate.'
          }
          $rootCertificateSha256 = [Convert]::ToHexString(
            [System.Security.Cryptography.SHA256]::HashData($rootCertificate.RawData))
          $rootCertificateThumbprint = $rootCertificate.Thumbprint
          if (-not (Test-AceOutpostCurrentUserRootTrust `
                -Thumbprint $rootCertificateThumbprint `
                -CertificateSha256 $rootCertificateSha256)) {
            throw "The exact AceOutpost interception root is not trusted in Cert:\CurrentUser\Root. Run the authorized metered-shortcut installer before launching a desktop client."
          }
        } catch {
          throw "AceOutpost interception root at '$rootPem' could not supply Chromium trust: $($_.Exception.Message)"
        } finally {
          if ($null -ne $rootChain) { $rootChain.Dispose() }
          if ($null -ne $rootCertificate) { $rootCertificate.Dispose() }
          $rootCertificatePem = $null
        }
      }

      # Precondition 2 of 3 - the loopback listener must already be up (packet section 6.1).
      # This closes a gap in both existing tools, neither of which checks the listener at all.
      # It is deliberately only a pre-flight: mid-session listener loss is the deployed
      # listener's contract, not this function's.
      if (-not (Test-AceOutpostProxyListener -Port $ProxyPort -TimeoutMilliseconds $preflightTimeoutMilliseconds)) {
        throw "No AceOutpost proxy listener answered at 127.0.0.1:$ProxyPort within $preflightTimeoutMilliseconds ms. Refusing to start an unmetered $Client harness."
      }

      # Resolve the harness executable before touching the credential, so a PATH failure
      # never causes a secret to be resolved needlessly.
      $resolvedHarnessPath = $HarnessPath
      if ([string]::IsNullOrWhiteSpace($resolvedHarnessPath)) {
        $harnessCommand = Get-Command -Name $clientSetting.Executable -CommandType Application -ErrorAction SilentlyContinue |
          Select-Object -First 1
        if ($null -eq $harnessCommand) {
          throw "The $Client harness executable '$($clientSetting.Executable)' was not found on PATH. Pass -HarnessPath explicitly."
        }
        $resolvedHarnessPath = $harnessCommand.Source
      }
      if (-not (Test-Path -LiteralPath $resolvedHarnessPath -PathType Leaf)) {
        throw "The $Client harness executable was not found at '$resolvedHarnessPath'."
      }
      if ($ApiCredits) {
        # Checked before a secret is read. The port is a placeholder until the gateway listens.
        $codexApiSettings = Resolve-AceOutpostCodexApiSettings -HarnessPath $resolvedHarnessPath -WorkingDirectory $WorkingDirectory
        $null = Get-AceOutpostCodexApiArguments -GatewayPort 1 -ContextWindow $codexApiSettings.ContextWindow -Model $codexApiBinding.AllowedModels[0] -ArgumentList $ArgumentList
      }

      # Precondition 3 of 3 - the credential must resolve to a valid pair (packet section 6.2).
      # Resolved last so the secret's lifetime in this process is as short as possible.
      # No part of a resolved value, including its length, may appear in an error message.
      if (-not (Get-Command -Name Get-SecretATAP -ErrorAction SilentlyContinue)) {
        throw 'Get-SecretATAP is required to resolve the AceOutpost proxy credential but is unavailable.'
      }

      try {
        $credential = Get-SecretATAP -SecretName $CredentialSecretName -ErrorAction Stop
      } catch {
        throw "The AceOutpost proxy credential SecretName '$CredentialSecretName' could not be resolved."
      }
      if ($credential -is [securestring]) {
        $credential = [System.Net.NetworkCredential]::new('', $credential).Password
      }
      $separator = ([string]$credential).IndexOf(':')
      if ($separator -le 0 -or $separator -eq ([string]$credential).Length - 1) {
        throw "The proxy credential resolved from '$CredentialSecretName' is not a valid username:secret pair."
      }

      if ($CredentialBridge -or $ChromiumProxyBridge) {
        # The child never receives userinfo. The real endpoint is set once the bridge listens.
        $proxyUrl = $null
      } else {
        $username = [Uri]::EscapeDataString(([string]$credential).Substring(0, $separator))
        $secret = [Uri]::EscapeDataString(([string]$credential).Substring($separator + 1))
        $proxyUrl = "http://${username}:${secret}@127.0.0.1:$ProxyPort"
      }

      # Compose the child's block. ProcessStartInfo.Environment is pre-populated with a copy of
      # this process's environment; mutating it affects only the block handed to CreateProcess.
      # Nothing here writes to the calling process or to any durable scope.
      $startInfo = [System.Diagnostics.ProcessStartInfo]::new()
      $startInfo.FileName = $resolvedHarnessPath
      $startInfo.WorkingDirectory = $WorkingDirectory
      $startInfo.UseShellExecute = $false
      foreach ($argument in $ArgumentList) {
        # Added as discrete items so the runtime performs the quoting. The vector is never
        # joined into a command-line string here, which is what keeps arguments containing
        # spaces, quotes, and newlines lossless.
        $null = $startInfo.ArgumentList.Add($argument)
      }

      # Lowercase because URL parsers lowercase the host, so the entry also matches in a client
      # that compares NO_PROXY case-sensitively. -notcontains is case-insensitive, so a caller's
      # own spelling of this host is kept rather than duplicated.
      $effectiveNoProxy = $NoProxy
      if (-not $ExcludeCurrentHostFromNoProxy) {
        $currentHostName = [Environment]::MachineName.ToLowerInvariant()
        if (@($NoProxy -split ',' | ForEach-Object { $_.Trim() }) -notcontains $currentHostName) {
          $effectiveNoProxy = "$NoProxy,$currentHostName"
          Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message "Appended current host '$currentHostName' to the child's NO_PROXY entry."
        }
      }

      $composed = [ordered]@{
        HTTP_PROXY  = $proxyUrl
        HTTPS_PROXY = $proxyUrl
        NO_PROXY    = $effectiveNoProxy
      }
      $composed[$clientSetting.TrustVariable] = $rootPem
      if ($Client -eq 'ClaudeCode') {
        # Claude Code's documented aggregate switch disables updater, telemetry, feedback,
        # and error-reporting traffic. It does not suppress the essential /api/hello startup
        # probe, which is separately authorized by the listener's exact closed route.
        $composed['CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC'] = '1'
      }
      if ($Client -eq 'Codex') {
        # Codex Desktop opens its long-lived cloud connection from a Node.js process, which uses
        # HTTPS_PROXY only when this is 1. Without it that connection goes around AceOutpost.
        $composed['NODE_USE_ENV_PROXY'] = '1'
      }
      foreach ($name in $composed.Keys) {
        if ($null -ne $composed[$name]) { $startInfo.Environment[$name] = $composed[$name] }
      }
      if ($startInfo.Environment.ContainsKey('NODE_TLS_REJECT_UNAUTHORIZED')) {
        $null = $startInfo.Environment.Remove('NODE_TLS_REJECT_UNAUTHORIZED')
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message 'Removed inherited NODE_TLS_REJECT_UNAUTHORIZED from the child environment block.'
      }

      # A key in the calling process can never turn a subscription launch into a paid one.
      if ($Client -eq 'Codex') {
        $codexRemovedNames = @(Set-AceOutpostCodexProviderEnvironment -StartInfo $startInfo -ApiCredits:$ApiCredits)
      }
      if ($RequireCredentialFreeDesktop -and $Client -eq 'ClaudeDesktop') {
        # The strict Desktop route uses native sign-in, with no ambient provider API credentials.
        foreach ($name in @($startInfo.Environment.Keys)) {
          if ($name -in 'ANTHROPIC_API_KEY', 'ANTHROPIC_AUTH_TOKEN', 'OPENAI_API_KEY', 'CODEX_API_KEY') {
            $null = $startInfo.Environment.Remove($name)
          }
        }
      }

      # Invocation markers (Task 15.190.e contract section 5.3). Assigned UNCONDITIONALLY when
      # -InvocationId is bound, so a marker inherited from this process's own metered launch is
      # overwritten rather than passed through to the child as a stale grandparent id. The
      # parent marker is set or removed by the same rule. When -InvocationId is not bound both
      # names are left exactly as inherited. Same shape as the NODE_TLS_REJECT_UNAUTHORIZED
      # handling above: the child's block is shaped at composition, the parent's never.
      if ($PSBoundParameters.ContainsKey('InvocationId')) {
        $startInfo.Environment['ACEOUTPOST_METERED_INVOCATION'] = $InvocationId
        if (-not [string]::IsNullOrWhiteSpace($ParentInvocationId)) {
          $startInfo.Environment['ACEOUTPOST_METERED_PARENT_INVOCATION'] = $ParentInvocationId
          Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message 'Set ACEOUTPOST_METERED_INVOCATION and ACEOUTPOST_METERED_PARENT_INVOCATION in the child environment block.'
        } else {
          $null = $startInfo.Environment.Remove('ACEOUTPOST_METERED_PARENT_INVOCATION')
          Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message 'Set ACEOUTPOST_METERED_INVOCATION and removed any inherited ACEOUTPOST_METERED_PARENT_INVOCATION from the child environment block.'
        }
      }

      # Names only. The composed values include the credential-bearing proxy URL and are
      # never logged, returned, or surfaced in an error.
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message "Composed child environment variables: $(@($composed.Keys) -join ', ')."

      $standardOutput = $null
      $standardError = $null
      $exitCode = $null
      $processId = $null
      $started = $false
      $bridgeEndpoint = $null
      $bridgeAcceptedConnectionCount = $null
      $bridgeRejectedConnectionCount = $null
      $bridgeBoundToDesktop = $false
      $claudeRoutePinned = $false
      $claudeRemovedNames = @()
      $reactivationGuardTerminatedCount = $null

      if ($PSCmdlet.ShouldProcess("$Client harness '$resolvedHarnessPath' ($LaunchMode)", 'Start with a private AceOutpost proxy environment block')) {
        if ($null -ne $resolvedEnvironment) {
          # Bind the selected name/path rather than consulting an ambient selector again.
          $currentBinding = Resolve-AceOutpostInterceptionEnvironment -Environment $resolvedEnvironment.Environment -MapPath $resolvedEnvironment.MapPath
          if ($currentBinding.Environment -ne $resolvedEnvironment.Environment -or
              $currentBinding.ProxyPort -ne $ProxyPort -or $currentBinding.RootPemPath -ne $rootPem -or
              $currentBinding.RootCertificateSha256 -ne $resolvedEnvironment.RootCertificateSha256 -or
              $currentBinding.EnvironmentMapSha256 -ne $resolvedEnvironment.EnvironmentMapSha256 -or
              $currentBinding.RootPemSha256 -ne $resolvedEnvironment.RootPemSha256) {
            throw 'The AceOutpost environment binding changed before process creation.'
          }
          if ($expectedMap) {
            $currentOwner = Get-SelectedListenerOwner -Tier $resolvedEnvironment.Environment -Port $ProxyPort
            if ($currentOwner.ProcessId -ne $listenerOwner.ProcessId -or $currentOwner.ServiceName -ne $listenerOwner.ServiceName) {
              throw 'The selected AceOutpost listener owner changed before process creation.'
            }
          }
        }
        if ($ChromiumProxyBridge) {
          $bridge = [ATAP.Utilities.PowerShell.AceOutpostDesktopProxyBridge]::new($ProxyPort, [string]$credential)
          $bridge.Start()
          $bridgeEndpoint = "http://127.0.0.1:$($bridge.LocalPort)"
          $null = $startInfo.ArgumentList.Add("--proxy-server=$bridgeEndpoint")
          $null = $startInfo.ArgumentList.Add('--proxy-bypass-list=<-loopback>')
          $null = $startInfo.ArgumentList.Add('--disable-quic')
          Set-AceOutpostCredentialFreeProxyEnvironment -StartInfo $startInfo -BridgeEndpoint $bridgeEndpoint
          $credential = $null
        }
        if ($ApiCredits) {
          if ((Resolve-AceOutpostCodexApiBinding -Path $codexApiBinding.Path).BindingSha256 -ne $codexApiBinding.BindingSha256) {
            throw 'The Codex API binding changed before process creation.'
          }
          try {
            $codexApiKey = Get-SecretATAP -SecretName $codexApiKeySecretName -ErrorAction Stop
          } catch {
            throw "The OpenAI key SecretName '$codexApiKeySecretName' could not be resolved."
          }
          if ($codexApiKey -is [securestring]) {
            $codexApiKey = [System.Net.NetworkCredential]::new('', $codexApiKey).Password
          }
          # The gateway refuses a key that is not the one the binding file names.
          $codexApiGateway = [ATAP.Utilities.PowerShell.AceOutpostCodexApiGateway]::new(
            $ProxyPort, [string]$credential, $rootPem, $resolvedEnvironment.RootCertificateSha256,
            [string]$codexApiKey, $codexApiBinding.KeySha256,
            $codexApiBinding.OrganizationId, $codexApiBinding.ProjectId, $codexApiBinding.OrganizationHeader,
            $codexApiBinding.AllowedModels, $codexApiBinding.AllowedServiceTiers, $codexApiBinding.AllowedHostedTools)
          $codexApiKey = $null
          $codexApiGateway.Start()
          $startInfo.ArgumentList.Clear()
          foreach ($argument in Get-AceOutpostCodexApiArguments -GatewayPort $codexApiGateway.LocalPort -ContextWindow $codexApiSettings.ContextWindow -Model $codexApiBinding.AllowedModels[0] -ArgumentList $ArgumentList) {
            $startInfo.ArgumentList.Add($argument)
          }
        }
        if ($CredentialBridge) {
          $bridge = if ($ApiCredits) {
            [ATAP.Utilities.PowerShell.AceOutpostDesktopProxyBridge]::new($ProxyPort, [string]$credential, $codexApiRefusedHosts)
          } else {
            [ATAP.Utilities.PowerShell.AceOutpostDesktopProxyBridge]::new($ProxyPort, [string]$credential)
          }
          $bridge.Start()
          $bridgeEndpoint = "http://127.0.0.1:$($bridge.LocalPort)"
          Set-AceOutpostCredentialFreeProxyEnvironment -StartInfo $startInfo -BridgeEndpoint $bridgeEndpoint
          $credential = $null
          if ($pinClaudeRoute) {
            $pinnedArguments = Add-AceOutpostClaudeRouteSettings -ArgumentList $ArgumentList -BridgeEndpoint $bridgeEndpoint -NoProxy $effectiveNoProxy
            $startInfo.ArgumentList.Clear()
            foreach ($argument in $pinnedArguments) { $startInfo.ArgumentList.Add($argument) }
            $claudeRemovedNames = @(Remove-AceOutpostClaudeInheritedName -StartInfo $startInfo)
            $claudeRoutePinned = $true
            if ($claudeRemovedNames.Count -gt 0) {
              Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message "Did not pass on inherited names that are not on the known list: $($claudeRemovedNames -join ', ')."
            }
            Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message 'Pinned the proxy route, API address and provider in the Claude Code --settings document.'
          }
        }

        if ($LaunchMode -eq 'Wait' -and -not $ChromiumProxyBridge) {
          $startInfo.RedirectStandardOutput = $true
          $startInfo.RedirectStandardError = $true
        }

        if (-not [string]::IsNullOrWhiteSpace($PackagedAppUserModelId)) {
          if ($LaunchMode -eq 'Wait' -and -not $ChromiumProxyBridge) {
            throw 'A packaged desktop app cannot redirect standard streams; use -ChromiumProxyBridge (desktop) or LaunchMode Detach.'
          }
          # Packaged-app activation. The argument vector is joined with quoting equivalent to
          # ProcessStartInfo.ArgumentList; the desktop bridge switches are already in it.
          $activationArguments = ($startInfo.ArgumentList | ForEach-Object {
              if ($_ -match '[\s"]') { '"' + ($_ -replace '"', '\"') + '"' } else { $_ }
            }) -join ' '
          if ($PSBoundParameters.ContainsKey('PackagedAppBootstrapExecutablePath')) {
            # The bridge adds the proxy credential after checking the desktop process tree.
            # No credential-bearing proxy URL enters the packaged app or an ambient scope.
            $privateLaunch = $null
            try {
              $privateLaunch = [ATAP.Utilities.PowerShell.PackagedAppPrivateLauncher]::Prepare(
                $PackagedAppUserModelId, $PackagedAppBootstrapExecutablePath,
                $resolvedHarnessPath, $activationArguments, $WorkingDirectory,
                $startInfo.Environment)
              $bridge.SetAllowedRootProcess($privateLaunch.ProcessId)
              $bridgeBoundToDesktop = $true
              $process = $privateLaunch.Resume()
              $processId = $process.Id
              $started = $true
              Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message "Started private-environment packaged app '$PackagedAppUserModelId' as process $processId."
            } finally {
              if ($null -ne $privateLaunch) { $privateLaunch.Dispose() }
            }
          } else {
            $processId = [ATAP.Utilities.PowerShell.PackagedAppActivator]::Activate($PackagedAppUserModelId, $activationArguments)
            $process = [System.Diagnostics.Process]::GetProcessById($processId)
            $started = $true
            Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message "Activated packaged app '$PackagedAppUserModelId' as process $processId."
          }
        } else {
          $process = [System.Diagnostics.Process]::new()
          $process.StartInfo = $startInfo
          $null = $process.Start()
          $started = $true
          $processId = $process.Id
        }

        if ($ChromiumProxyBridge) {
          try {
            if (-not $bridgeBoundToDesktop) { $bridge.SetAllowedRootProcess($processId) }
          } catch {
            try { $process.Kill($true) } catch { }
            throw "The desktop proxy bridge could not bind authorization to the launched process. The desktop process was terminated: $($_.Exception.Message)"
          }
          # The guard starts only after the bridge is bound, so the metered root is already a
          # known tree member and can never be mistaken for an orphan and terminated.
          if ($GuardPackagedAppReactivation) {
            $reactivationGuard = [ATAP.Utilities.PowerShell.PackagedAppReactivationGuard]::new(
              $PackagedAppUserModelId, $resolvedHarnessPath, $processId)
            $reactivationGuard.Start()
            Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message "Re-activation guard registered for '$PackagedAppUserModelId' around metered root $processId."
          }
          $process.WaitForExit()
          $exitCode = $process.ExitCode
          $bridgeAcceptedConnectionCount = $bridge.AcceptedConnectionCount
          $bridgeRejectedConnectionCount = $bridge.RejectedConnectionCount
          if ($null -ne $reactivationGuard) {
            $reactivationGuardTerminatedCount = $reactivationGuard.TerminatedProcessCount
          }
        } elseif ($CredentialBridge) {
          try {
            $bridge.SetAllowedRootProcess($processId)
          } catch {
            try { $process.Kill($true) } catch { }
            throw "The proxy credential bridge could not bind authorization to the launched process. The harness was terminated: $($_.Exception.Message)"
          }
          if ($ApiCredits) {
            try {
              $codexApiGateway.BindToProcess($processId)
            } catch {
              try { $process.Kill($true) } catch { }
              throw "The Codex API gateway could not be bound to the launched process. Codex was terminated: $($_.Exception.Message)"
            }
          }
          if ($LaunchMode -eq 'Wait') {
            $outputTask = $process.StandardOutput.ReadToEndAsync()
            $errorTask = $process.StandardError.ReadToEndAsync()
            $process.WaitForExit()
            $standardOutput = $outputTask.GetAwaiter().GetResult()
            $standardError = $errorTask.GetAwaiter().GetResult()
          } else {
            $process.WaitForExit()
          }
          $exitCode = $process.ExitCode
          $bridgeAcceptedConnectionCount = $bridge.AcceptedConnectionCount
          $bridgeRejectedConnectionCount = $bridge.RejectedConnectionCount
          if ($ApiCredits) {
            # Closed first: it ends or waits for requests that are still running, so the counts are final.
            $codexApiGateway.Dispose()
            # Names and counts only: no key, header value or request text.
            $codexApi = [PSCustomObject]@{
              Status                 = if ($codexApiGateway.CloseReason -eq 'OrganizationMismatch') { 'Failed' }
              elseif ($codexApiGateway.ForwardedRequestCount -eq 0) { 'RouteNotExercised' }
              elseif ($codexApiGateway.AnsweredRequestCount -eq 0) { 'NotAnswered' }
              else { 'RouteExercised' }
              BillingProof           = 'NotEvaluated'
              ProviderKeySecretName  = $codexApiKeySecretName
              KeyId                  = $codexApiBinding.KeyId
              OrganizationId         = $codexApiBinding.OrganizationId
              ProjectId              = $codexApiBinding.ProjectId
              MonthlyLimitUsd        = $codexApiBinding.MonthlyLimitUsd
              BindingSha256          = $codexApiBinding.BindingSha256
              HarnessSha256          = $codexApiSettings.HarnessSha256
              ContextWindow          = $codexApiSettings.ContextWindow
              GatewayEndpoint        = "http://127.0.0.1:$($codexApiGateway.LocalPort)/v1"
              ForwardedRequestCount  = $codexApiGateway.ForwardedRequestCount
              AnsweredRequestCount   = $codexApiGateway.AnsweredRequestCount
              RefusedRequestCount    = $codexApiGateway.RefusedRequestCount
              RefusedConnectionCount = $codexApiGateway.RefusedConnectionCount
              Refusals               = $codexApiGateway.Refusals
              FirstRequestId         = $codexApiGateway.FirstRequestId
              LastRequestId          = $codexApiGateway.LastRequestId
              ObservedOrganization   = $codexApiGateway.ObservedOrganization
              CloseReason            = $codexApiGateway.CloseReason
              ServiceTiers           = $codexApiGateway.ServiceTiers
              ToolTypes              = $codexApiGateway.ToolTypes
              RefusedValues          = $codexApiGateway.RefusedValues
              DroppedHeaders         = $codexApiGateway.DroppedHeaders
              RefusedHosts           = $bridge.RefusedHostCounts
              RemovedVariableNames   = $codexRemovedNames
            }
          }
        } elseif ($LaunchMode -eq 'Interactive') {
          # The child shares this console; nothing is redirected.
          $process.WaitForExit()
          $exitCode = $process.ExitCode
        } elseif ($LaunchMode -eq 'Wait') {
          # R-34. Both redirected streams begin draining here, BEFORE the wait below. Waiting
          # on the process while either redirected buffer can still fill is a deadlock, and a
          # harness returning a large -p response is exactly the case that fills them.
          $outputTask = $process.StandardOutput.ReadToEndAsync()
          $errorTask = $process.StandardError.ReadToEndAsync()
          $process.WaitForExit()
          $standardOutput = $outputTask.GetAwaiter().GetResult()
          $standardError = $errorTask.GetAwaiter().GetResult()
          $exitCode = $process.ExitCode
        }
      }

      $result = [PSCustomObject]@{
        Client                  = $Client
        ClientId                = $clientSetting.ClientId
        LaunchMode              = $LaunchMode
        Started                 = $started
        ProcessId               = $processId
        ExitCode                = $exitCode
        HarnessPath             = $resolvedHarnessPath
        WorkingDirectory        = $WorkingDirectory
        ProxyEndpoint           = "http://127.0.0.1:$ProxyPort"
        AceOutpostEnvironment   = if ($null -ne $resolvedEnvironment) { $resolvedEnvironment.Environment } else { $null }
        EnvironmentMapSha256    = if ($null -ne $resolvedEnvironment) { $resolvedEnvironment.EnvironmentMapSha256 } else { $null }
        InterceptionRootPath    = $rootPem
        ChromiumProxyBridgeEnabled = [bool]$ChromiumProxyBridge
        ChromiumProxyEndpoint   = if ($ChromiumProxyBridge) { $bridgeEndpoint } else { $null }
        CredentialBridgeEnabled = [bool]$CredentialBridge
        CredentialBridgeEndpoint = if ($CredentialBridge) { $bridgeEndpoint } else { $null }
        ClaudeRoutePinned       = $claudeRoutePinned
        ClaudeRemovedVariableNames = $claudeRemovedNames
        MeteredTrafficObserved  = if ($null -ne $bridgeAcceptedConnectionCount) { $bridgeAcceptedConnectionCount -gt 0 } else { $null }
        BridgeAcceptedConnectionCount = $bridgeAcceptedConnectionCount
        BridgeRejectedConnectionCount = $bridgeRejectedConnectionCount
        ReactivationGuardEnabled = [bool]$GuardPackagedAppReactivation
        ReactivationGuardTerminatedCount = $reactivationGuardTerminatedCount
        TrustVariable           = $clientSetting.TrustVariable
        CredentialSecretName    = $CredentialSecretName
        ProviderApiKeySecretName = $null
        ProviderApiKeyInjected  = $false
        ComposedVariableNames   = @($composed.Keys)
        ArgumentCount           = @($ArgumentList).Count
        StandardOutput          = $standardOutput
        StandardError           = $standardError
      }
      if ($ApiCredits) {
        # Traffic through the proxy bridge does not show that the paid route was used.
        if ($null -ne $codexApi) { $result.MeteredTrafficObserved = $codexApi.ForwardedRequestCount -gt 0 }
        $result | Add-Member -NotePropertyName CodexApi -NotePropertyValue $codexApi
      }
      $result
    } catch {
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message "AceOutpost metered harness launch failed: $($_.Exception.Message)"
      if ($ApiCredits) {
        if ($null -ne $codexApiGateway) { try { $codexApiGateway.Dispose() } catch { Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message 'The Codex API gateway could not be closed cleanly.' } }
        # For the caller's receipt: a session that failed may already have paid requests.
        $_.Exception.Data['CodexApiCounts'] = [pscustomobject]@{
          ForwardedRequestCount = if ($null -ne $codexApiGateway) { $codexApiGateway.ForwardedRequestCount } else { 0 }
          AnsweredRequestCount  = if ($null -ne $codexApiGateway) { $codexApiGateway.AnsweredRequestCount } else { 0 }
          FirstRequestId        = if ($null -ne $codexApiGateway) { $codexApiGateway.FirstRequestId } else { $null }
          LastRequestId         = if ($null -ne $codexApiGateway) { $codexApiGateway.LastRequestId } else { $null }
        }
      }
      throw
    } finally {
      # Scrub the credential and every derivative from this process. The composed values live
      # on in the child's block only, which is the entire point of the design.
      $credential = $username = $secret = $proxyUrl = $codexApiKey = $null
      $rootCertificateSha256 = $rootCertificateThumbprint = $null
      $composed = $null
      $startInfo = $null
      # The guard stops before the bridge so no orphan can be terminated once the metered root
      # it was protecting is already gone.
      if ($null -ne $reactivationGuard) { $reactivationGuard.Dispose() }
      if ($null -ne $bridge) { $bridge.Dispose() }
      if ($null -ne $codexApiGateway) {
        # Written here so that a failed session also leaves a record of what may have been charged.
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "Codex API gateway closed: $($codexApiGateway.ForwardedRequestCount) requests forwarded, $($codexApiGateway.AnsweredRequestCount) answered, last request ID $($codexApiGateway.LastRequestId)."
        $codexApiGateway.Dispose()
      }
      if ($null -ne $process -and $LaunchMode -in 'Wait', 'Interactive') { $process.Dispose() }
    }
  }

  end {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "AceOutpost metered harness launch requested for $Client in $LaunchMode mode."
  }
}
