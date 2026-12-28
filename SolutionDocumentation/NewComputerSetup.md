# Setup a New Development Computer

> **Canonical.** The companion [NewComputerSetupUsingAnsible.md](NewComputerSetupUsingAnsible.md)
> is retained only for its deeper BIOS / OS-install / Ansible-bootstrap notes; where the two
> overlap, THIS document wins (cross-link added 2026-07-06, Task 12.45.e).

## Purpose

This document bootstraps a new Windows 11 developer workstation so it can participate in
ATAP development, sprint worktrees, local SQL Server work, ProGet package hosting,
BuildMaster promotion workflows, and offline development.

The end state is:

1. The machine has the expected stable and sprint worktrees under `C:\Dropbox\whertzing\GitHub`,
   and the active overview assigns each developer to every approved host rather than
   deduplicating by username.
2. PowerShell 7 profiles are rendered from the canonical ATAP.IAC templates into the
   profile paths PowerShell actually loads; profiled remoting passes a bounded identity probe.
3. Third-party software is installed and configured:
   - SQL Server with the base instances `Production`, `QA`, and `Integration`
   - ProGet using the `Production` SQL instance — full step-by-step procedure: see [ProGet-Install-Runbook.md](ProGet-Install-Runbook.md)
   - BuildMaster using the `Production` SQL instance — full step-by-step procedure: see [BuildMaster-Install-Runbook.md](BuildMaster-Install-Runbook.md)
4. Service accounts have managed profiles, while only the explicitly approved identities
   receive Bitwarden Secrets Manager (`bws`) access. Interactive Password Manager
   (`bw`/`BW_SESSION`) use remains a separate user-only path.
5. Classified, verified SQL backups exist outside Git and Dropbox; independent Inedo
   databases are never copied or merged between hosts.
6. Stable-branch builds and tests complete successfully, and Class A/off-LAN plus bounded
   return certification is recorded with metadata-only evidence.

## Important Conventions

- **Parity journal required:** Before a step in this runbook changes state on
  `utat022` or `utat01`, append a secret-safe declaration with
  `Add-ParityChangeEntry` on the host being changed. Include the category,
  item, old/new state, peer host, and a peer action; do not include any secret
  value. After the peer applies its corresponding action, acknowledge it from
  that peer with `Confirm-ParityChangeApplied`.
- **Certificate installation and removal defaults to non-interactive automation:** Use an
  approved PowerShell/API or elevation-broker method whenever the host must operate
  unattended. An explicitly authorized, operator-attended developer-host procedure may use
  the Windows certificate wizard only when the broker has no registered certificate
  installer and the procedure pins the exact store, thumbprint, and full DER SHA-256 digest.
  Never generalize that exception to an unattended service workflow. Verify state before and
  after every operation and fail closed when the required elevation path is unavailable.
- Use PowerShell 7 (`pwsh`) for all commands in this document.
- The historical phrase `SQL Server Community Edition` appears in older notes, but for a
  developer workstation that needs SQL Server Agent you should install SQL Server 2022
  Developer media. SQL Server Express does not include SQL Server Agent.
- Keep SQL Server instance names under 16 characters. The base instances are
  `Production`, `QA`, and `Integration`. Sprint and feature-branch instances use a short
  tier prefix such as `Dev` or `Exp` plus a shortened branch or user token.
- Prefer the newest `Overview.code-workspace` and `Overview.Sprint.NNNN.code-workspace`
  files at `C:\Dropbox\whertzing\GitHub` as the current branch/worktree matrix when
  they are present.

### Current architecture and deferred gates

Apply the guide in this dependency order. A later gate does not excuse a failed earlier one.

1. Settle Dropbox, inventory mutable application state, and prove exact repository integrity
   before changing Git or worktree state. Never grant Git trust to the whole GitHub parent.
2. Join an existing sprint with the machine-local boundary retarget procedure, not a second
   SprintStart. Only `.vscode` is a designed junction; AI adapter surfaces are concrete renders.
3. Resolve the active `(developer, host)` assignment and the profile paths PowerShell actually
   loads. Profile templates come from ATAP.IAC, not a retired ATAP.Utilities profile target.
4. Keep personal `bw`/`BW_SESSION` use distinct from project-scoped `bws` automation.
   Provision no new BWS identity until the Tasks 13.40–13.43 senior decision and release gates.
5. Declare one package manager as owner for every executable. The Java vendor/version/update
   decision remains deferred to `SC-0286`; measured Java 21/Flyway success is not that decision.
6. Verify the five SQL roles, classified backup boundaries, ProGet on port `50000`, and
   BuildMaster on port `50017` before package or application readiness claims.
7. Finish with mobile-host security, Class A off-LAN proof, and a bounded return drill.

The profiled-remoting source/runtime-state fix (Task 13.20.e), the BWS identity
decision (Tasks 13.40–13.43), the Java decision (`SC-0286`), the production-data policy
(Task 13.60), and the BuildMaster helper release (Task 13.20.j) remain explicit gates. Do not
turn a successful operator workaround into a claim that these product changes are deployed.

## OS Image Sources

Before beginning, decide which OS image you are starting from:

**Option A — Direct from Microsoft (OEM image)**
The PC ships with a manufacturer-specific Windows image that includes OEM additions
(drivers, utilities, bloatware). This is the most common starting point for a new machine.
OOBE runs from this image. Bloatware should be removed during or after setup.

**Option B — Custom organization image**
A pre-configured Windows image built and maintained in the `ATAP.IAC` repository. It skips
or automates much of the manual setup described in this document.

> **See:** `ATAP.IAC` for details on the custom image pipeline. A dedicated explainer —
> _Creating a Custom Windows 11 Organization Image_ — is **not yet written**. When
> available it will be linked here.

The steps below assume **Option A** (OEM image). Where a custom image eliminates a step, a
note says so.

## Phase 1: Windows and Developer Baseline

## Step 0: Validate Memory Before Building (MemTest86)

Run this before installing Windows on a new machine, and on any existing host that
shows unexplained bugchecks. Memory faults corrupt builds, databases, and Dropbox
state silently; validating first avoids attributing hardware failures to software.

> **Why this is Step 0.** MemTest86 boots from USB and does not need an OS. On a new
> build it costs one overnight run before any time is invested in the image. On an
> existing host it is the cheapest way to separate a hardware fault from a driver fault.

### 0.1 When to run

- Every new workstation, before Step 1.
- After any RAM change (added, replaced, or reseated DIMMs).
- After enabling or changing an EXPO/XMP memory profile.
- Whenever a host records more than one bugcheck in a week, **especially with
  differing bugcheck codes**. A single repeated code usually indicates a driver; a
  spread of unrelated codes (`0x1A`, `0x3B`, `0x50`, `0xBE`, `0x124`) indicates
  memory or another hardware fault.

Check a host's bugcheck history before deciding:

```powershell
# Bugcheck codes recorded in the last 30 days
Get-WinEvent -FilterHashtable @{
  LogName      = 'System'
  ProviderName = 'Microsoft-Windows-WER-SystemErrorReporting'
  Id           = 1001
  StartTime    = (Get-Date).AddDays(-30)
} -ErrorAction SilentlyContinue |
  Sort-Object TimeCreated |
  ForEach-Object {
    $code = if ($_.Message -match 'bugcheck was:\s*(0x[0-9a-fA-F]+)') { $Matches[1] } else { '?' }
    '{0}  {1}' -f $_.TimeCreated.ToString('MM-dd HH:mm:ss'), $code
  }

# WHEA entries are hardware-reported and cannot be caused by software
Get-WinEvent -FilterHashtable @{
  LogName      = 'System'
  ProviderName = 'Microsoft-Windows-WHEA-Logger'
  StartTime    = (Get-Date).AddDays(-30)
} -ErrorAction SilentlyContinue |
  Select-Object TimeCreated, Id, LevelDisplayName
```

### 0.2 Build the bootable USB

MemTest86 (PassMark) Free Edition is sufficient; the paid editions add reporting
features this runbook does not require. Do **not** substitute the built-in Windows
Memory Diagnostic — it is far weaker and misses marginal faults.

1. Download the **MemTest86 Free Edition — Image for creating bootable USB Drive**
   from `https://www.memtest86.com/download.htm` on a _known-good_ machine.
2. Extract the ZIP. It contains `imageUSB.exe` and the `memtest86-usb.img` image.
3. Insert a USB stick of 1 GB or larger. **Its contents are destroyed.**
4. Run `imageUSB.exe` elevated, select the USB drive, choose
   **Write image to USB drive**, and confirm.

```powershell
# Identify the USB stick before writing, so the correct disk is selected in imageUSB
Get-Disk | Where-Object BusType -eq 'USB' |
  Select-Object Number, FriendlyName, @{ n = 'GB'; e = { [math]::Round($_.Size / 1GB, 1) } }
```

> **Keep the stick.** Label it and store it with the build media. It is reused for
> every host, so this step is only performed once per site.

### 0.3 Boot the target machine from the USB

1. Insert the stick and power on, opening the firmware boot menu (commonly `F12`,
   `F11`, `F8`, or `Esc` — vendor-specific).
2. Select the USB device, preferring the **UEFI** entry when both are listed.
3. If the stick will not boot, disable **Secure Boot** in firmware, run the test,
   then re-enable it afterward.

### 0.4 Run the test

Accept the default test suite and let it complete **at least four full passes**.
Expect roughly 30–60 minutes per pass for 32 GB, so schedule an overnight run.

- MemTest86 starts automatically after a short countdown.
- Errors are reported in red and counted per test; the run need not be stopped, but
  any error at all is a failure.
- At the end, choose to save the report. It is written to the USB stick as
  `MemTest86.log` and an HTML report.

**Pass criteria: zero errors across four or more consecutive passes.** One error is
a failure. Memory faults are frequently intermittent, so a single clean pass proves
nothing.

### 0.5 Test at the memory profile you intend to run

An enabled EXPO/XMP profile is a factory overclock, not a JEDEC-guaranteed speed. It
is a common source of exactly the mixed-bugcheck pattern described in 0.1. Test in
the order below and record which configuration passed:

| Order | Firmware setting                              | Interpretation of a failure                                  |
| ----- | --------------------------------------------- | ------------------------------------------------------------ |
| 1     | EXPO/XMP **enabled** (rated speed)            | The profile is unstable on this silicon; continue to test 2. |
| 2     | EXPO/XMP **disabled** (JEDEC, e.g. DDR5-4800) | The DIMMs themselves are faulty; RMA them.                   |

If the host passes at JEDEC but fails at the rated profile, either run it at JEDEC
permanently or step the profile down (for example 6000 → 5600) and re-validate with a
full four-pass run before trusting the machine.

Record the memory configuration under test:

```powershell
Get-CimInstance Win32_PhysicalMemory |
  Select-Object DeviceLocator, Manufacturer, PartNumber,
                @{ n = 'GB';    e = { [math]::Round($_.Capacity / 1GB) } },
                @{ n = 'Speed'; e = { $_.Speed } }
```

### 0.6 If the test fails

1. Re-run with a **single DIMM installed**, repeating for each DIMM, to identify the
   failing module. Use the same slot each time so a faulty slot is not mistaken for a
   faulty DIMM.
2. If every DIMM fails individually in the same slot, test a known-good DIMM in a
   different slot to implicate the slot or the memory controller.
3. RMA the failing module. Do not continue with the build; a host that fails
   MemTest86 must not be used for ATAP development, database, or Dropbox work.

### 0.7 Record the result in the parity journal

Per the parity-journal convention in **Important Conventions**, declare the outcome
on the host that was tested so the peer host can be scheduled for the same
validation:

```powershell
Import-Module ATAP.Utilities.SystemParityMonitor.PowerShell

Add-ParityChangeEntry `
  -Category      OS `
  -Item          'MemTest86 memory validation' `
  -OldValue      'not validated' `
  -NewValue      'PASS - 4 passes, EXPO disabled (JEDEC DDR5-4800)' `
  -PeerHostName  'utat01' `
  -PeerActionKind Document `
  -PeerAction    'Run MemTest86 per NewComputerSetup.md Step 0; record pass/fail and the memory profile tested.' `
  -Reason        'Baseline hardware validation gate for all ATAP hosts.'
```

Adjust `-NewValue` to the configuration actually tested. After the peer host runs its
own validation, acknowledge the entry there with `Confirm-ParityChangeApplied`.

## Step 1: Install Windows and Record Machine Identity

1. Install Windows 11.
2. Assign and record the final computer name.
3. Set the timezone.
4. Join the network as a private network and enable discovery and file sharing.

Verify the final machine name:

```powershell
$env:COMPUTERNAME
```

### 1.1 First login — create a local user account

This setup uses a **local account** rather than a Microsoft account because:

- These machines are domain-less workstations on a private LAN.
- Services (SQL Server, ProGet, BuildMaster, Cobian) run under local service accounts.
- A Microsoft account ties the local profile to cloud sync in ways that can interfere with
  predictable configuration management.

> **TBD:** Whether to document a Microsoft Live account as the primary user (for Windows
> Hello, OneDrive, or AAD/Intune policy) is still under consideration. This document covers
> the local-account path only until that decision is made.

**Windows 11 Pro path (local account during OOBE):**

1. Power on the PC and complete the **Language**, **Region**, and **Keyboard layout** screens.
2. On the **"Let's connect you to a network"** screen, click **"I don't have internet"**
   (bottom-left) → **"Continue with limited setup"**. If that option is not visible, use the
   workaround below.

**Fallback workaround (Home, or if the option is not visible on Pro):**

1. On the network screen, press **Shift + F10** to open a command prompt.
2. Run:

   ```cmd
   oobe\bypassnro
   ```

3. The PC reboots and re-enters OOBE. **"I don't have internet"** now appears — click it →
   **"Continue with limited setup"**.

> **Note:** `oobe\bypassnro` is an official Microsoft-supported bypass. It sets a registry
> flag that skips the network requirement for the current OOBE session.

After choosing limited/offline setup, enter the account details:

1. **Who's going to use this PC?** — Enter the local username. Use the same username as on
   other machines in the environment (e.g., `whertzing`) to keep paths, profile directories,
   and scripts consistent.
2. **Create a super memorable password** — Enter a strong password. Store it in Bitwarden
   under the entry for this machine (Bitwarden is installed in Step 2 / Step 5). Until then,
   record it securely offline.
3. **Security questions** — Windows 11 requires three for local accounts. Use memorably
   wrong answers and store them in Bitwarden alongside the password.

> Turn off all optional telemetry and advertising features on the privacy/diagnostics
> consent screens.

### 1.2 Verify the account is an Administrator

When OOBE creates the **first** local account, Windows automatically adds it to the local
**Administrators** group. Verify after the desktop appears:

```powershell
# Confirm current user's group membership
whoami /groups | Select-String Administrators

# Or list the Administrators group members explicitly
net localgroup Administrators
```

If the account lacks Administrator privileges — or you are adding a second admin account —
run (as Administrator):

```powershell
# Replace 'whertzing' with the actual username
Add-LocalGroupMember -Group 'Administrators' -Member 'whertzing'
Get-LocalGroupMember -Group 'Administrators'
```

### 1.3 (Optional) Enable the built-in Administrator account

The built-in `Administrator` account is **disabled** by default. For emergency console
access (recovery when the main account is locked out) it can be enabled:

```powershell
Enable-LocalUser -Name 'Administrator'
# Leave blank for console-only access (the default when the account has no password)
Set-LocalUser -Name 'Administrator' -Password ([System.Security.SecureString]::new())
```

> **Security note:** If this machine is reachable from a network, set a strong password on
> the built-in `Administrator` account and store it in Bitwarden.

### 1.4 Windows Update

Run Windows Update immediately after first login to reach the current patch level **before**
installing any software. This may require several reboot cycles. Ensure the machine reaches
Windows 11 24H2 build 26200 or later before proceeding to Step 2.

## Step 2: Install Core Tools

Install and verify these tools before continuing:

1. PowerShell 7
2. Git
3. Visual Studio Code
4. Dropbox
5. Bitwarden desktop and the `bw` Password-Manager CLI (the Secrets Manager CLI `bws`
   is installed machine-wide separately in Step 4.6)
6. .NET SDKs required by the repos
7. Python if the workstation will run Manim or Copilot code execution
8. Sysinternals Suite at `C:\Program Files\SysinternalsSuite`

Useful checks:

```powershell
pwsh --version
git --version
code --version
dotnet --list-sdks
bw --version
```

### 2.0.a Enable long paths for Windows and for Git (required)

Some ref names in the shared Dropbox-hosted repositories exceed 260 characters (for
example `refs/codex/turn-diffs/checkpoints/<sha256>/<sha256>/<ms>/<guid>`). Without long-path
support `git fsck` reports them as `Filename too long` / `invalid sha1 pointer 0000…`, and
NBGV history reads can fail. utat01 hit this on 2026-09-16 (Task 15.187); utat022 already had
both settings. Run in an elevated PowerShell 7 console:

```powershell
# Windows: allow Win32 paths longer than MAX_PATH for manifest-aware processes.
New-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem' `
  -Name LongPathsEnabled -PropertyType DWord -Value 1 -Force

# Git: every repository, every user on this machine.
git config --system core.longpaths true

# Verify
(Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem').LongPathsEnabled   # 1
git config --system --get core.longpaths                                                    # true
```

### 2.0 Register the PowerShell 7 remoting endpoint before any remote connection

After PowerShell 7 is installed, use an elevated **local console** PowerShell 7
session to register its WinRM endpoint before attempting any ATAP remote action.
This is a prerequisite for bounded identity probes, credential rotation, and
all other approved remoting: every normal remote connection must name
`-ConfigurationName 'PowerShell.7'`.

```powershell
Enable-PSRemoting -Force
$winRm = Get-Service -Name 'WinRM' -ErrorAction Stop
Set-Service -Name 'WinRM' -StartupType Automatic
if ($winRm.Status -ne 'Running') {
  Start-Service -Name 'WinRM'
}
$winRm.WaitForStatus('Running', [TimeSpan]::FromSeconds(30))
Test-WSMan -ComputerName 'localhost' -ErrorAction Stop | Out-Null
Get-PSSessionConfiguration -Name 'PowerShell.7' -ErrorAction Stop |
  Select-Object Name, PSVersion, Enabled
```

`Enable-PSRemoting` can reconfigure WinRM and interrupt an in-flight bootstrap
connection. Treat the local service-health check above as a required completion
barrier: WinRM must be `Running`, configured for automatic startup, and answer
`Test-WSMan localhost` before an operator considers the endpoint registered.
If it does not reach that state within 30 seconds, stop and repair the local
WinRM service; do not infer success from a disconnected remote bootstrap call.

Verify from an approved peer only after that local service-health and endpoint
verification succeeds. The probe must return metadata only and must not fall
back to the unnamed Windows PowerShell endpoint:

```powershell
Invoke-Command -ComputerName '<host>' -ConfigurationName 'PowerShell.7' -ScriptBlock {
  [PSCustomobject]@{
    ComputerName = $env:COMPUTERNAME
    UserName = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
    PSVersion = $PSVersionTable.PSVersion.ToString()
  }
}
```

If the endpoint is absent, repair it through the local console or a separately
approved recovery operation. Do not silently use the default endpoint as a
substitute for ordinary administration.

Install **Dropbox first and manually** (download from
[dropbox.com/install](https://www.dropbox.com/install)). Chocolatey is not yet available at
this stage, and organization scripts, PowerShell modules, and the Chocolatey package
manifest all live under `C:\Dropbox\whertzing\` once Dropbox syncs (Step 3). The remaining
tools are installed with Chocolatey below.

### 2.0.b Reserve the ATAP fixed-port range 50000-50059 (required)

ATAP reserves TCP and UDP ports 50000-50059 for its fixed services (AceOutpost,
AceCommander and the other fixed ATAP services) through an *administered* port
exclusion. Create it on every new host before any ATAP service is installed.

**What it is.** 50000-50059 is an administered port exclusion. An operator created
it deliberately, at Bill's direction, with `netsh`, and saved it permanently
(`store=persistent`). `netsh int ipv4 show excludedportrange protocol=tcp` marks it
with `*`. Windows reapplies it at every boot from its own persistent store; no ATAP
script or scheduled task does.

**What it does.** Windows' dynamic allocator (Hyper-V, WinNAT, WSL and similar) never
reserves ports inside it, and ATAP applications can still bind those ports explicitly.
In Sprint 0015 all 60 ports were bind-tested on IPv4 and IPv6 loopback. ProGet 50000,
BuildMaster 50017, the SQL instances 50020/50025/50030/50035/50040 and the AceOutpost
proxy 50055 listen there today.

**Why it matters.** On this host family the dynamic TCP range starts at 1024
(`netsh int ipv4 show dynamicport tcp` reports start port 1024, 64511 ports). Windows
can therefore reserve blocks almost anywhere outside the administered range, for
example 50060-50159 or 50360-50459, and a fixed port there fails with socket error
10013. Fixed ATAP ports belong inside 50000-50059.

**Create it on a new computer.** Use an elevated PowerShell 7 shell, before any ATAP
service is installed:

```powershell
netsh int ipv4 add excludedportrange protocol=tcp startport=50000 numberofports=60 store=persistent
netsh int ipv6 add excludedportrange protocol=tcp startport=50000 numberofports=60 store=persistent
netsh int ipv4 add excludedportrange protocol=udp startport=50000 numberofports=60 store=persistent
netsh int ipv6 add excludedportrange protocol=udp startport=50000 numberofports=60 store=persistent
```

The add fails if Windows already holds a dynamic reservation that overlaps the block.
In that case, stop `winnat` first, add the exclusion, then start `winnat` again:

```powershell
net stop winnat
# run the four netsh add commands above
net start winnat
```

**Verify.** Run each table and look for the `*` on 50000-50059:

```powershell
netsh int ipv4 show excludedportrange protocol=tcp
netsh int ipv6 show excludedportrange protocol=tcp
netsh int ipv4 show excludedportrange protocol=udp
netsh int ipv6 show excludedportrange protocol=udp
netsh int ipv4 show dynamicport tcp
```

On UTAT022 on 2026-12-09 all four tables showed `50000  50059  *`, and the dynamic
TCP range was start 1024, 64511 ports.

**Where the per-port allocation lives.** See `_Planning`
`InformationForTheFuture/DAB-Ports-And-Windows-Dynamic-Port-Reservations.md` and the
AceCommander port allocation in AceCommander `Deployment/INDEX.md`. The AIProxy
per-tier ports are: Production 50055, Experimental 50056, Development 50057,
Integration 50058 and QA 50059. Production keeps its port; the moves of the four
non-production tiers into the range are Bill's 2026-12-09 decision (A21), and the code
change is done in commit 164195788.

**Do not remove or narrow the range.** Removing a port from it lets Windows reserve
that port dynamically.

### 2.1 Install Chocolatey

Chocolatey is the organization's standard Windows package manager and a prerequisite for
installing most tools in the approved package list.

> **Custom image note:** If the machine was provisioned from the `ATAP.IAC` custom image,
> Chocolatey may already be installed. Run `choco --version` to check before proceeding.

Open PowerShell 7 (or Windows PowerShell) **as Administrator** and run:

```powershell
Set-ExecutionPolicy Bypass -Scope Process -Force
[System.Net.ServicePointManager]::SecurityProtocol = [System.Net.ServicePointManager]::SecurityProtocol -bor 3072
Invoke-Expression ((New-Object System.Net.WebClient).DownloadString('https://community.chocolatey.org/install.ps1'))

# Verify
choco --version            # Expected: 2.x or later

# Enable confirmation bypass for non-interactive installs and list sources
choco feature enable -n allowGlobalConfirmation
choco source list
```

> If the organization runs a local Chocolatey feed through ProGet (Step 9), add it as a
> source once ProGet is up:
>
> ```powershell
> choco source add --name='proget-choco' --source='http://<proget-host>/nuget/chocolatey/'
> ```

### 2.2 Approved Chocolatey packages

The authoritative list of approved packages is maintained in the `ATAP.IAC` repository under
the Infrastructure-as-Code data for this machine class.

> **See:** `ATAP.IAC` → organization IAC data → Chocolatey package manifest for
> `utat022`-class workstations. _(Exact file path TBD — link here once the IAC data is
> formalized.)_

The following categories are expected; exact package names and versions are in `ATAP.IAC`:

| Category            | Key Packages                                                            |
| ------------------- | ----------------------------------------------------------------------- |
| Shell & terminal    | `pwsh` (PowerShell 7), `git`, `git-credential-manager`                  |
| Editor & IDE        | `vscode`                                                                |
| Compression         | `7zip`                                                                  |
| File sync           | `dropbox` (installed manually above; Chocolatey manages future updates) |
| Password management | `bitwarden`                                                             |
| Package management  | `nuget.commandline`                                                     |
| Diff / merge        | `winmerge` or similar                                                   |
| Database tools      | `ssms` (SQL Server Management Studio)                                   |
| Runtimes            | `dotnet-sdk` (.NET 8+), `nodejs` (if needed)                            |

Once the approved list exists as a `packages.config` file in `ATAP.IAC`:

```powershell
choco install .\packages.config --yes
```

Or install individually as needed during setup. After installing VS Code, open a new
terminal so the `code` command is on `PATH`, then verify with `code --version`. (The `nbgv`
.NET global tool is installed machine-wide separately in Step 4.4.)

#### 2.2.1 Register AI desktop apps for UTAT022-class workstations

Record these apps separately from the Chocolatey package list. Use the vendor's
Windows package for the workstation architecture when that product is selected
for installation.

| Desktop app | Vendor package or installation route | UTAT022 verification on 2026-11-07 |
| --- | --- | --- |
| GitHub Copilot app | GitHub publishes Windows x64 and ARM64 installers. The verified x64 reference is `GitHub-Copilot-windows-x64.msi` from v1.1.35. [GitHub release assets](https://github.com/github/app/releases/expanded_assets/v1.1.35) | No desktop registration found in the inspected uninstall, Appx and Start inventories. GitHub Copilot CLI and Microsoft Copilot are separate products. |
| Google Antigravity App | Select **Antigravity App** for Windows from Google's download page. [Google Antigravity downloads](https://antigravity.google/download) | Version 2.29.0 was observed installed per user and running. The operator reported downloading it directly from Google. Authenticode reported the installed executable as `NotSigned`. Antigravity IDE and Antigravity CLI are separate products. |

After installation, record the product name, version, publisher, installation
scope, and installer source. Check Windows Installed Apps and confirm the desktop
executable or package identity. If a query cannot establish the version or scope,
record it as unknown. Confirm installed-version parity separately using the
isolated parity workflow before rolling out to UTAT01.

### 2.3 Install Sysinternals Suite

Install the pinned Sysinternals Suite release with WinGet. The suite is part of the
UTAT workstation parity baseline: it was installed on `utat01` on 2026-07-28 and must
be installed to the same location on `utat022` during the return procedure.

Run from an elevated PowerShell session:

```powershell
winget install -e --id Microsoft.Sysinternals.Suite --version 2026-07-09
```

Record the installed version and resolved executable path in the parity journal. On
`utat01`, the existing direct-download installation is at
`C:\Program Files\SysinternalsSuite`; verify the WinGet installation on `utat022`
resolves to the same path before closing the return action.

### 2.3.1 Configure Avast HTTPS inspection for browsers only

Avast Web Guard (formerly Web Shield) installs a local trusted root and transparently
intercepts TLS through its network-filter drivers. This is not a WinHTTP, WinINet, or
environment-variable proxy: those proxy surfaces can all report direct access while a
non-browser process still receives an Avast-issued certificate instead of the certificate
presented by the destination service. That breaks PKI evidence and can disrupt PowerShell,
`bws`, NuGet, ProGet, BuildMaster, and other development automation.

Keep HTTPS inspection enabled for browsers, but restrict Web Guard to browser processes on
developer and infrastructure hosts:

1. Open Avast and select **Menu > Settings**.
2. Select **Search**, enter `geek:area`, and open **Avast Geek**.
3. Search for `well-known browser`.
4. Enable **Scan traffic from well-known browser processes only**.
5. Leave **Enable HTTPS scanning** enabled.

Avast documents this control in
[Using the Avast Geek settings area](https://support.avast.com/en-us/article/Use-Antivirus-Geek-settings).
Do not replace this configuration with broad URL exceptions: an exception for an internal
host also bypasses inspection when a browser visits that host. Do not treat `-NoProxy` as a
permanent fix; it does not configure Avast and only happened to avoid one intercepted client
path during diagnosis.

Record the change with `Add-ParityChangeEntry` before applying it. The peer action is to
enable the same browser-process-only setting on the other UTAT host and then acknowledge the
journal entry.

After applying the setting, verify all of the following:

```powershell
# Conventional proxy surfaces remain disabled.
netsh winhttp show proxy
Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' |
  Select-Object ProxyEnable, ProxyServer, AutoConfigURL
Get-ChildItem Env: | Where-Object Name -Match '^(HTTP|HTTPS|ALL|NO)_PROXY$'

# Development traffic succeeds without a bypass switch.
(Invoke-WebRequest 'https://utat022:50000/' -UseBasicParsing -TimeoutSec 20).StatusCode
(Invoke-WebRequest 'https://utat022:50017/' -UseBasicParsing -TimeoutSec 20).StatusCode

# Resolve a known metadata-safe test secret without printing its value.
$null = Get-SecretATAP -SecretName '<approved-test-SecretName>' -ErrorAction Stop
```

In a browser, confirm Avast inspection remains active. From PowerShell, confirm the TLS leaf
subject, issuer, and thumbprint are the direct ATAP Foundation values recorded in
`ATAP.IAC\Windows\AnsibleHostInventory\All\PKI-TLS-ATAP-Foundation.example.yml`, not an
`Avast Web/Mail Shield` certificate. A successful HTTP status alone is insufficient PKI
evidence because an intercepting certificate can still produce HTTP 200.

#### Known limitation: AI desktop app child processes are still intercepted (SC-0541)

The browser-processes-only setting does not cover processes launched by Claude Desktop
(`Claude.exe`) or Codex Desktop. Both are desktop AI applications; the likely cause, not
yet confirmed, is that Avast classifies these Electron/Chromium-based apps as browsers
and applies that to their child processes. On utat022 (2026-11-07/08), with the setting
enabled:

- From an operator terminal, ProGet (`utat022:50000`), BuildMaster (`utat022:50017`), and
  `web.whatsapp.com` presented their real certificates (ATAP Foundation Root CA 2026 and
  DigiCert).
- From `pwsh.exe` and `node.exe` launched by Claude Desktop, including the shells that
  Claude Code sessions use and local MCP servers, all three endpoints presented an
  `Avast Web/Mail Shield Root` certificate.
- A Codex Desktop session saw the same `Avast Web/Mail Shield Root` issuer on all three
  endpoints.
- Restarting Claude Desktop did not change the result. Avast **Exceptions** entries for
  `Claude.exe` and `node.exe` did not change it either; they appear to stop file scanning
  only, not Web Guard HTTPS inspection.
- Disabling Web Guard made every check pass, and re-enabling it made every check fail
  again, which isolates Web Guard as the cause.
- Avast **Exceptions > Website / Domain** rejects single-label host names and ports
  (`utat022`, `https://utat022`, `https://utat022:50000`, `https://utat022/*`) and
  accepts an IP address such as `192.168.1.22`. The exception matches by IP: a
  connection to `192.168.1.22` then received the real ATAP Foundation certificate.
- That IP exception does not fix a host's connections to its own services by name.
  Windows answers its own computer name with all local interface addresses and bypasses
  the hosts file for it, so on utat022 the name `utat022` connects first to an IPv6
  link-local address (`fe80::…`) that Avast still intercepts. The hosts-file name
  `utat022-wired` resolves only to `192.168.1.22` but fails certificate validation,
  because the certificate SAN is `DNS:utat022` only. Excepting every local address is
  fragile: the Hyper-V/WSL switch address (`172.21.192.1` here) usually changes on
  restart, and Avast may not accept IPv6 addresses. Keep the LAN IP exception for
  peer-host traffic (utat01 to utat022), but do not rely on exceptions for same-host
  traffic.

The failure is loud only for Node.js. Avast installs its root in the Windows certificate
store, so PowerShell and .NET trust the Avast chain and return TLS-trusted HTTP 200
responses while talking to Avast. Node.js uses its own CA bundle and rejects the same
certificate (`UNABLE_TO_VERIFY_LEAF_SIGNATURE` / `unable to verify the first certificate`).

Effects:

- Node-based local MCP servers that these apps launch fail to connect, for example the
  WhatsApp MCP server and the `npx` memory and github servers.
- PowerShell automation run from these apps succeeds silently against an Avast leaf
  instead of the ATAP Foundation PKI. A trusted chain or an HTTP 200 is therefore not
  evidence that interception is off.

Verify from inside both a Claude Desktop session and a Codex Desktop session, not only
from a terminal, with a read-only leaf check that reports the issuer, such as
`D:\ATAPArtifacts\Sprint0017\WhatsAppMcp\Test-TlsLeafIssuer.ps1`. Pass only when the
issuer is ATAP Foundation Root CA 2026 for `utat022:50000` and `utat022:50017`, and a
public CA for external sites.
A durable fix is tracked as SC-0541. Until it lands, `NODE_OPTIONS=--use-system-ca` on a
specific Node MCP server is an approved-only, per-server workaround: it makes Node trust
the Avast root, so the traffic is still intercepted.

### 2.3.2 Install the deterministic C# package build toolchain

Production C# packages require a stable NuGet implementation that honors
deterministic pack. Install the **stable** Visual Studio Build Tools 2026 channel
with these components:

- `Microsoft.VisualStudio.Workload.MSBuildTools`
- `Microsoft.VisualStudio.Component.NuGet.BuildTools`
- `Microsoft.NetCore.Component.SDK` (the .NET SDK resolver for full MSBuild)

The minimum supported baseline is Visual Studio Build Tools/MSBuild 18.8 and
NuGet Pack 7.8. The verified UTAT022 baseline on 2026-08-11 is Visual Studio
Build Tools 18.9.0 RTW, MSBuild 18.9.1.35102, .NET SDK 10.0.400, and NuGet Pack
7.9.0.38015.

Run from an elevated PowerShell 7 session. Some non-interactive shells omit
`WINDIR`; this process-only assignment prevents Visual Studio Installer WPF
initialization failure without changing the machine environment.

```powershell
$env:WINDIR = $env:SystemRoot
$installer = Join-Path $env:TEMP 'vs_buildtools.exe'
Invoke-WebRequest 'https://aka.ms/vs/18/stable/vs_buildtools.exe' -OutFile $installer
$signature = Get-AuthenticodeSignature -LiteralPath $installer
if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Subject -notmatch 'Microsoft Corporation') {
  throw 'The Visual Studio Build Tools bootstrapper signature is not valid.'
}

& $installer `
  --installPath 'C:\Program Files (x86)\Microsoft Visual Studio\18\BuildTools' `
  --add Microsoft.VisualStudio.Workload.MSBuildTools `
  --add Microsoft.VisualStudio.Component.NuGet.BuildTools `
  --add Microsoft.NetCore.Component.SDK `
  --quiet --wait --norestart
if ($LASTEXITCODE -notin 0, 3010) {
  throw "Visual Studio Build Tools installation failed with exit code $LASTEXITCODE."
}
```

Verify the stable installation and the exact pack task that MSBuild will load.
Do not add the `vSWhere -prerelease` switch.

```powershell
$vSWhere = 'C:\Program Files (x86)\Microsoft Visual Studio\Installer\vSWhere.exe'
$installPath = & $vSWhere -latest `
  -products Microsoft.VisualStudio.Product.BuildTools `
  -requires Microsoft.VisualStudio.Workload.MSBuildTools `
  -requires Microsoft.VisualStudio.Component.NuGet.BuildTools `
  -requires Microsoft.NetCore.Component.SDK `
  -property installationPath
if (-not $installPath) { throw 'The stable deterministic package toolchain is incomplete.' }

$msbuild = Join-Path $installPath 'MSBuild\Current\Bin\MSBuild.exe'
& $msbuild -version
$sdkVersion = (& dotnet --version).Trim() # Must match repository global.json.
$dotnetRoot = Split-Path -Parent (Get-Command dotnet -ErrorAction Stop).Source
$packTask = Join-Path $dotnetRoot "sdk\$sdkVersion\Sdks\Microsoft.NET.Sdk\tools\net472\NuGet.Build.Tasks.Pack.dll"
[Reflection.AssemblyName]::GetAssemblyName($packTask).Version
```

The repositories pin a stable SDK (the version in `global.json`, currently **10.0.404**) with `allowPrerelease=false` (both Ace and
ATAP.Utilities `global.json`; raised from 10.0.400 to 10.0.401 on 2026-09-17 (historical) so that both hosts run the
same SDK). **The exact pinned SDK must be installed even when a newer patch is present.**
`global.json` says `rollForward: latestPatch`, so `dotnet` itself would compile with any
later patch, but each repository's `Build/Test-ToolchainBaseline.ps1` (run from
`Directory.Build.targets` on every publish) requires the pinned version to appear in
`dotnet --list-sdks` and fails the build with `ATAPTOOLCHAIN003: Pinned SDK not installed`
otherwise — that gate is what makes the build deterministic across hosts. UTAT01 had
10.0.401 (historical) only while the pin still said 10.0.400 and failed the first BuildMaster-driven
AceOutpost build this way (Task 15.196.q defect D11, 2026-09-17); the pin was moved
rather than a second SDK installed. When a host lacks the pinned SDK, install it
machine-wide from an elevated PowerShell 7 session and verify it is listed:

```powershell
$pinnedSdk = (Get-Content -LiteralPath 'C:\Dropbox\whertzing\GitHub\Ace\global.json' -Raw | ConvertFrom-Json).sdk.version
winget install --id Microsoft.DotNet.SDK.10 --version $pinnedSdk --exact --scope machine --accept-package-agreements --accept-source-agreements
if (-not ((dotnet --list-sdks) -match "^$([regex]::Escape($pinnedSdk)) ")) { throw "Pinned SDK $pinnedSdk is not installed." }
```

If winget does not carry that exact build, use the official install script with
`-Version $pinnedSdk -InstallDir 'C:\Program Files\dotnet'` so the SDK lands in the
machine root that the BuildMaster service identity resolves. Record the install in the
parity journal. BuildMaster
uses `dotnet build`, but production pack uses Visual Studio MSBuild `/t:Pack`
with `Deterministic=true` and `DeterministicTimestamp` derived from the Git
`HEAD` commit epoch. Do not substitute `dotnet pack`: an older SDK feature band
can silently load NuGet 7.6, where deterministic pack is disabled.

Before publishing to an immutable feed, pack twice from the same commit into
isolated roots and require identical `.nupkg` SHA-256 hashes. Record every
installation or upgrade in the local parity journal, including Visual Studio,
MSBuild, SDK, and NuGet Pack versions; require the peer host to install the same
stable components and repeat the two-pack gate. Never journal credentials.

### 2.3.3 Trust the exact AceOutpost interception root

AceOutpost runs before an interactive user logs on, and a developer host can serve more than
one authorized developer. Install the public interception root in
`Cert:\LocalMachine\Root`, not a developer's physical `CurrentUser\Root` store. The service
can start without this trust entry; the machine-wide root is required so each authorized
Codex or Claude client on the host can validate certificates issued by the local interception
CA. Install only the public certificate. The trusted-root copy must not contain a private key.

Prefer an exact certificate-install action registered in the elevation broker. The default
broker configuration historically registered module installation and parity-task actions but
no certificate action. Never submit an arbitrary script path or broaden the broker allowlist
from an unelevated request. If no reviewed certificate action is registered, an operator at
the developer host may use this explicit manual fallback after approving the Local Machine
scope.

1. Obtain the reviewed DER `.cer` copied from the active AceOutpost state. For the Task 15.190
   deployment it is
   `C:\Users\whertzing\AppData\Local\ATAP\AceOutpostMeteredHarness\AceOutpost-Interception-Root.cer`.
2. Open it with the Windows certificate viewer rather than relying on the `.cer` file
   association:

   ```powershell
   $certificatePath = 'C:\Users\whertzing\AppData\Local\ATAP\AceOutpostMeteredHarness\AceOutpost-Interception-Root.cer'
   Start-Process -FilePath "$env:SystemRoot\System32\rundll32.exe" `
     -ArgumentList @('cryptext.dll,CryptExtOpenCER', $certificatePath)
   ```

3. Select **Install Certificate**, **Local Machine**, **Place all certificates in the
   following store**, and **Trusted Root Certification Authorities**. Approve the UAC and
   protected-root security prompts only after checking the displayed certificate identity.
4. Verify the physical Local Machine store immediately. Do not infer a physical Current User
   installation from `Cert:\CurrentUser\Root`; Windows can surface a machine root through that
   logical view.

   ```powershell
   $expectedThumbprint = '1E9AB6112B86E61262D81FF0B14769130B0098E0'
   $expectedSha256 = 'E79600C08637741806154A7D0C52CB91187E8AF91DD0D7C6051ADC1146B591FB'
   $matches = @(Get-ChildItem -LiteralPath 'Cert:\LocalMachine\Root' |
       Where-Object Thumbprint -eq $expectedThumbprint)
   if ($matches.Count -ne 1) {
     throw "Expected exactly one Local Machine interception root; found $($matches.Count)."
   }
   $actualSha256 = [Convert]::ToHexString(
     [Security.Cryptography.SHA256]::HashData($matches[0].RawData))
   if ($actualSha256 -ne $expectedSha256 -or $matches[0].HasPrivateKey) {
     throw 'The installed interception root does not match the pinned public certificate.'
   }
   ```

   The values above identify the Task 15.190 root issued 2026-09-02 and expiring 2028-09-01.
   After a controlled CA rotation, replace them with the new deployment's separately reviewed
   thumbprint and DER SHA-256; never select a root by subject name alone.
5. When the metered-shortcut installer adopts a certificate installed by this attended
   procedure, use its explicit `-AdoptExistingTrustedRoot` switch. Without that switch, an
   already-present certificate remains classified as pre-existing and rollback must preserve
   it. The saved state must record `TrustedRootStorePath=Cert:\LocalMachine\Root`, the exact
   thumbprint and DER SHA-256, and `TrustedRootInstalledByInstaller=true` before rollback is
   considered working.

Rollback must remove only the certificate whose physical store, thumbprint, and full DER
SHA-256 all match the saved ownership record. A missing field or mismatched digest is a hard
stop. Local Machine removal requires an attended UAC approval until a reviewed broker action
for this exact operation is deployed.

### 2.3.4 Provision Microsoft-signed Windows SDK x64 SignTool (required on development hosts)

Every Windows host used for ATAP development must have the same approved
Microsoft-signed x64 `signtool.exe` builds at the same paths. Signing
certificates, private keys, and signing permissions are governed separately.

Each approved build lives in its own versioned folder. A `current` directory
junction selects the build that callers use:

```text
C:\Program Files\ATAP\Tools\SignTool\
  10.0.26100.9457\x64\signtool.exe
  10.0.28000.2957\x64\signtool.exe
  current  ->  10.0.28000.2957
```

Callers pass `C:\Program Files\ATAP\Tools\SignTool\current\x64\signtool.exe`
(for example BuildMaster `$SignToolPath` and `Stage-SignBoltOn.ps1 -SignToolPath`).
Every signing record must name the resolved file, its product version, and its
SHA-256, never only the `current` path. The F03 approval record and the
approved-build table in each signing script bind the hash and version, so
moving `current` to another build makes those routes fail closed until that
build is approved there. Use a directory junction, not a file symbolic link.
`C:\Program Files\ATAP` grants `Users` only read and execute, so placing a build
or moving `current` needs an elevated session.

The approved source is `Microsoft.Windows.SDK.BuildTools` from the official NuGet
feed. [Package versions](https://www.nuget.org/packages/Microsoft.Windows.SDK.BuildTools)
· [Microsoft SignTool](https://learn.microsoft.com/en-us/windows/win32/seccrypto/signtool)

| Pin | `10.0.26100.9457` | `10.0.28000.2957` (`current`) |
| --- | --- | --- |
| Package SHA-256 | `4C2E0D85F3490E7F7C065C35B4C47FE913B1BC9627E9711AE349B2CDC7EDC791` | `B7163FC6F636172726D0985963E4F7F11C41AFE1C7FDFE78F8051877360ED696` |
| Package SHA-512 (nuget.org catalog, Base64) | — | `PhfL6f1d9c2CXCD2fyQkwBBFR6/csgVxWDWDj/9uIY3PU5aUR3vtoAJn7HP1d/cMrHGQhuSH1FXHvaZIjOIajw==` |
| Archive member | `bin/10.0.26100.0/x64/signtool.exe` | `bin/10.0.28000.0/x64/signtool.exe` |
| Machine | x64 PE32+, `0x8664` | x64 PE32+, `0x8664` |
| Product version / file version | `10.0.26100.9457` / `4.00 (WinBuild.160101.0800)` | `10.0.28000.2957` / `4.00 (WinBuild.160101.0800)` |
| Executable bytes | 543,184 | 551,368 |
| Executable SHA-256 | `0D0189AF3356554A462C2A60D0D59F6006B68D743F5C0CC93C530B083706F075` | `C8AC2561B1E75031EE864CCA3FB2B4CD06630E3EEA42D86AB80A573BCF8B9472` |
| Authenticode | `Valid`, Microsoft Corporation | `Valid`, Microsoft Corporation |

Bill approved 2957 on 2026-11-29 for placement beside 9457. On the same day,
UTAT022's `current` moved from 9457 to 2957. 9457 stays installed so the switch
can be undone. A signing route uses a build only after that route approves it:

| Signing route | Builds it accepts | Where that is set |
| --- | --- | --- |
| `Ace\Deployment\BoltOnRelease\Stage-SignBoltOn.ps1` (BoltOn and Core releases) | 10.0.26100.9457 and 10.0.28000.2957 | The approved table in `Ace\Deployment\BoltOnRelease\Resolve-ApprovedSignTool.ps1`, the single shared check that Stage-SignBoltOn dot-sources (Ace-wt-49 `3976f7f`) |
| BuildMaster `ATAP.Utilities-CSharp` (`CSharpPackageAuthenticodeSigning.ps1`) | The single build named by the F03 record's `tool.signToolSha256` and `tool.productVersion` | The F03 record at `$AuthenticodeApprovalPath` |

1. Download the package from
   `https://api.nuget.org/v3-flatcontainer/microsoft.windows.sdk.buildtools/<version>/microsoft.windows.sdk.buildtools.<version>.nupkg`
   into an empty folder. Verify the package hash, then extract only the pinned x64
   archive member. If using an already staged copy, verify its executable hash
   instead. In an elevated session, create
   `C:\Program Files\ATAP\Tools\SignTool\<version>\x64`, copy the file there, and,
   on a new host, create the `current` junction:
   `New-Item -ItemType Junction -Path 'C:\Program Files\ATAP\Tools\SignTool\current' -Target 'C:\Program Files\ATAP\Tools\SignTool\10.0.28000.2957'`.
   UTAT022 was placed on 2026-11-29 (evidence:
   `D:\ATAPArtifacts\AgentWork\Sprint0017\SignToolDurableHome-20261129\Placement-Verification.json`),
   and its `current` was switched to 2957 the same day
   (`Switch-10.0.26100.9457-To-10.0.28000.2957-Record.json` in the same folder).
2. At each versioned path and through `current`, use `Get-Item -LiteralPath $signToolPath` to check size and
   `VersionInfo.ProductVersion` and `VersionInfo.FileVersion`. Require
   `Get-AuthenticodeSignature -LiteralPath $signToolPath` to report `Valid` with a
   Microsoft Corporation signer. Require
   `(Get-FileHash -LiteralPath $signToolPath -Algorithm SHA256).Hash` to match the
   executable pin, which also verifies the same x64 binary on each host.
   A missing file or mismatch leaves parity unverified.
3. Before an approved installation or upgrade, use `Add-ParityChangeEntry` with
   `-Category Files`, item `Windows SDK x64 SignTool (signtool.exe)`, and
   `-PeerActionKind Manual`. Record the actual old state, new full path, SDK and
   file versions, SHA-256, and applicable development peer. After that peer
   installs the same binary and verifies the path, version, signature, and hash,
   run `Confirm-ParityChangeApplied -PeerHostName $sourceHost -EntryId $entryId -Status Verified`
   from the peer. `Invoke-ParityAudit` currently has no direct-download SignTool
   collector, so the journal and verified peer acknowledgement record this check.
4. To move `current` to another installed build, use an elevated session. Only
   switch when no signing run is in progress: a switch between two signing calls
   of one release would sign its parts with different builds.
   - Verify the target build's hash against its pin.
   - Remove only the junction. `[IO.Directory]::Delete('C:\Program Files\ATAP\Tools\SignTool\current', $false)`
     deletes the link and leaves the target folder alone; never use a
     recursive delete here.
   - Recreate the junction with `New-Item -ItemType Junction` pointing at
     the new versioned folder.
   - Verify the version, signature and hash through `current`. During the
     moment when `current` does not exist, callers fail closed rather than
     sign.
   - Record a parity journal entry so the peer makes the same switch.
   - Confirm that every signing route in the table above accepts the new
     build. The BuildMaster route needs an F03 record naming it before its
     next signed Prepare.
   - To undo the switch, repeat the same steps with the previous build. Both
     builds stay installed.

### 2.3.5 Install DBeaver Community (Windows development hosts)

Use the **DBeaver Community** desktop installer, version `26.2.5`, from the
`winget` source. Use machine scope in an elevated PowerShell session so the
same installation is visible across user accounts. For an x64 host, the
package selects DBeaver Corp's `dbeaver-ce-26.2.5-windows-x86_64.exe`.
[DBeaver release](https://github.com/dbeaver/dbeaver/releases/tag/26.2.5) ·
[WinGet manifest](https://github.com/microsoft/winget-pkgs/tree/766b9b55bf3d45401cca55749e3c801c8d5c0434/manifests/d/DBeaver/DBeaver/Community/26.2.5)

```powershell
$dbeaverId = 'DBeaver.DBeaver.Community'
$dbeaverVersion = '26.2.5'
winget show --id $dbeaverId --exact --source winget --version $dbeaverVersion --architecture x64 --scope machine
winget list --id $dbeaverId --exact --source winget
winget list --id $dbeaverId --exact --source winget --scope machine
```

Require a successful catalog lookup. If both inventory checks report no
installed match, run the pinned install, then repeat the machine-scope check.
Skip the install when the machine-scope result already shows `26.2.5`.
Resolve a different installed version, a user-only installation, or a query
failure before continuing. Record the exact machine-scope ID and version on
each development host.

```powershell
winget install --id $dbeaverId --exact --source winget --version $dbeaverVersion --architecture x64 --scope machine --no-upgrade
```

DBeaver ships its own OpenJDK 25 runtime. Launch it as the intended developer,
create a **SQLite** connection to a new disposable, unencrypted file in the
assigned ATAP Artifacts directory, and accept the SQLite JDBC driver download
if prompted. Run `SELECT sqlite_version();` from the SQL editor to verify the
connection. Use an approved SQLite-aware snapshot for any separately authorized
inspection of protected Ace Outpost data.
[DBeaver system requirements](https://dbeaver.io/download/#system-requirements) ·
[DBeaver SQLite setup](https://dbeaver.com/docs/dbeaver/Database-driver-SQLite/)

For matching developer profiles, use the same theme, language and Product
Configuration feature choices. In **Database > Driver Manager**, verify that
the SQLite driver resolves to the same Xerial JDBC version on both hosts.
Keep connection definitions and secure storage on the owning host. To set
DBeaver as the default for `.sqlite`, select it in **Settings > Apps >
Default apps** from the intended Windows account.

### 2.4 Install Python (for Manim or Copilot code execution)

Install Python only if the workstation will run Manim (see the optional Manim section near
the end of this document) or Copilot code execution.

> **⚠ Python version constraint — use 3.11, not 3.14 (as of 2026-04-04)**
>
> Python 3.14 is too new for several Manim Community dependencies. Pre-built binary wheels
> for `pycairo`, `manimpango`, and `scipy` are not yet published for `cp314` on Windows, so
> `pip` falls back to building from source (requires a full C/C++ toolchain and often
> fails). This was observed during setup of `utat022`. Use **Python 3.11** until the Manim
> dependency ecosystem catches up.

```powershell
# Install Python 3.11 explicitly — adds python.exe and pip to PATH automatically
choco install python311 --yes
```

Chocolatey installs Python to `C:\Python311\` and adds both the install root and its
`Scripts\` subfolder to the **system** `PATH`. Verify:

```powershell
# Reload PATH in the current shell
$env:Path = [System.Environment]::GetEnvironmentVariable('Path','Machine') + ';' +
            [System.Environment]::GetEnvironmentVariable('Path','User')

python --version     # Expected: Python 3.11.x
pip --version        # Expected: pip 24.x from C:\Python311\...
```

> If multiple versions are installed, the `py.exe` launcher (`C:\Windows\py.exe`) lets you
> target one explicitly: `py -3.11`, `py -3.14`. Confirm which version the bare `python`
> command resolves to after the PATH reload and adjust if needed.

**Disable the Windows Store Python stub.** Windows 11 ships a `python.exe` stub in
`%LOCALAPPDATA%\Microsoft\WindowsApps\` that redirects to the Microsoft Store and can
silently shadow the real installation. Disable it via **Settings → Apps → Advanced app
settings → App execution aliases** (toggle off `python.exe` and `python3.exe`), or:

```powershell
$aliasPath = "$env:LOCALAPPDATA\Microsoft\WindowsApps"
Remove-Item "$aliasPath\python.exe"  -ErrorAction SilentlyContinue
Remove-Item "$aliasPath\python3.exe" -ErrorAction SilentlyContinue
```

**VS Code Python extensions:**

```powershell
choco install vscode-python --yes
choco install vscode-pylance --yes
```

| Chocolatey Package | Extension ID        | Purpose                                                        |
| ------------------ | ------------------- | -------------------------------------------------------------- |
| `vscode-python`    | `ms-python.python`  | Core Python language support: IntelliSense, linting, debugging |
| `vscode-pylance`   | `ms-python.pylance` | Fast type-checking language server                             |

After installing, choose `C:\Python311\python.exe` when VS Code prompts to select an
interpreter.

## Step 3: Sync the Repository Tree

Before allowing Dropbox to synchronize application state, inventory host-local mutable
directories such as databases, package stores, logs, caches, sessions, histories, captures,
and credential stores. Keep them out of Dropbox/Git unless a reviewed procedure explicitly
classifies a safe declarative subset. Wait for Dropbox to report `Up to date`, scan for
`*conflicted copy*` files and unexpected reparse points, then verify the stable repos exist:

```powershell
$gitHubRoot = 'C:\Dropbox\whertzing\GitHub'
$stableRepos = @('_Planning', 'Ace', 'AceCommander', 'ATAP.Utilities', 'ATAP.IAC', 'SharedVSCode')

foreach ($repo in $stableRepos) {
  $path = Join-Path $gitHubRoot $repo
  if (-not (Test-Path $path)) {
    throw "Missing repository: $path"
  }
}

'Stable repositories are present.'
```

If the current sprint already exists, verify the sprint worktrees are present as well:

```powershell
Get-ChildItem $gitHubRoot -Directory -Filter '*-wt-*-Sprint-*-work-items' |
  Select-Object FullName
```

Do not run SprintStart a second time merely because this host is joining an active sprint.
Run the current machine-local boundary retarget, then verify clean Git state and exact-path
ownership/trust for each repository and worktree. Trusting `C:\Dropbox\whertzing\GitHub` as a
single parent path is prohibited. Confirm `.vscode` is the intended junction and that `.agents`,
`.claude`, `.codex`, and `.gemini` are concrete rendered surfaces.

Also confirm the shell-folder mapping script is present on disk before running it below:

```text
C:\Dropbox\whertzing\GitHub\ATAP.Utilities\src\ATAP.Utilities.IAC.Ansible.Powershell\public\MapUserShellFoldersToDropBox.ps1
```

### 3.1 Map user shell folders to Dropbox

Once sync is complete, redirect the Windows shell folders (Documents, Downloads, Favorites,
Music, Photos, Videos) to Dropbox-backed locations so all user data is backed up and
consistent across machines. Run **as Administrator**:

```powershell
& 'C:\Dropbox\whertzing\GitHub\ATAP.Utilities\src\ATAP.Utilities.IAC.Ansible.Powershell\public\MapUserShellFoldersToDropBox.ps1'
```

The script sets the following registry paths under
`HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders`:

| Shell Folder | Registry Key                             | Target Path                      |
| ------------ | ---------------------------------------- | -------------------------------- |
| Documents    | `Personal`                               | `C:\Dropbox\whertzing\`          |
| Favorites    | `Favorites`                              | `C:\Dropbox\whertzing Favorites` |
| Music        | `My Music`                               | `C:\Dropbox\Music`               |
| Photos       | `My Pictures`                            | `C:\Dropbox\Photos`              |
| Videos       | `My Video`                               | `C:\Dropbox\Videos`              |
| Downloads    | `{374DE290-123F-4565-9164-39C4925E467B}` | `C:\Dropbox\Downloads`           |

The script first displays the current vs. desired value for each folder and only applies
changes where a difference is detected. After running it, **sign out and sign back in** (or
reboot) so Windows Explorer picks up the changed shell-folder locations.

## Step 4: Install PowerShell Profiles and the Login Script

The canonical developer and service-account templates come from ATAP.IAC. Deploy managed
copies through BuildTooling and HostSettings; do not create a profile symlink or revive the
retired ATAP.Utilities profile target. Discover the paths PowerShell actually loads from
`$PROFILE` in a fresh shell, including redirected known folders.

### 4.1 Verify the machine-wide PowerShell 7 profile source

Use the current ATAP.IAC profile template selected through HostSettings. In both a direct
fresh shell and `ATAP.PS7.Profiled`, record the loaded `$PROFILE` paths, source/target
existence, parser/import results, and current identity. The verified bounded workaround is
to register the endpoint with an explicit `WithProfiles.pssc` path. Default deployed-module
resolution and machine-state placement remain deferred to Task 13.20.e; do not present the
workaround as the installed fix.

### 4.2 Provision managed current-user profiles

Use `Set-UserScopeProfile` instead of copying or linking an individual profile.
The developer template dot-sources the canonical core profile; service-account
templates are deliberately minimal and never start Bitwarden/browser
authentication or resolve secrets. The command refuses to replace a profile
without the managed-header marker unless `-Force` is supplied. Each live change
adds an `Add-ParityChangeEntry` record for the peer machine.

```powershell
Import-Module ATAP.Utilities.BuildTooling.PowerShell

$iacRoot = Join-Path $gitHubRoot 'ATAP.IAC'
Set-UserScopeProfile -AccountName 'whertzing' -AccountClass Developer `
  -ATAPIACRoot $iacRoot -ATAPUtilitiesRoot $atapRoot -Confirm:$false

# Run this only after the local service account exists. Use an elevated shell
# because a different user's profile directory is being written.
Set-UserScopeProfile -AccountName 'SvcBuildMaster' -AccountClass ServiceAccount `
  -ATAPIACRoot $iacRoot -ATAPUtilitiesRoot $atapRoot -Confirm:$false
```

For the complete service-account and BWS-machine-token procedure, see
[Runbook-BitwardenServiceAccounts.md](Runbook-BitwardenServiceAccounts.md).

### 4.3 Install required PowerShell Gallery modules

Install the PowerShell Gallery dependencies before later steps import
`ATAP.Utilities.BuildTooling.PowerShell`. Use `-Scope AllUsers` (not
`CurrentUser`) so the BuildMaster service account (`SvcBuildMaster` on
`utat022`) and any other local service identity can resolve these modules.
A `CurrentUser` install only writes under the interactive developer profile
and is invisible to service accounts — BuildMaster packing will fail
validating the module manifest when it cannot resolve `powershell-yaml`.

This step must be run from an **elevated** PowerShell 7 session so the
machine-scoped `Program Files\PowerShell\Modules` write succeeds.

```powershell
$requiredModules = @('PSFramework', 'powershell-yaml')

foreach ($moduleName in $requiredModules) {
  if (-not (Get-Module -ListAvailable -Name $moduleName)) {
    Install-Module -Name $moduleName -Repository PSGallery -Scope AllUsers -Force
  }
}

Get-Module -ListAvailable PSFramework, powershell-yaml |
  Select-Object Name, Version, ModuleBase
```

The `ModuleBase` column should report a path under
`C:\Program Files\PowerShell\Modules\...`, not under
`$env:USERPROFILE\Documents\PowerShell\Modules`. If it reports a per-user
path, the install ran un-elevated or with the wrong scope — uninstall the
per-user copy and re-run elevated with `-Scope AllUsers`.

If `PSGallery` is not already trusted on the workstation, run this once first:

```powershell
Set-PSRepository -Name PSGallery -InstallationPolicy Trusted
```

### 4.4 Install NBGV (Nerdbank.GitVersioning) machine-wide

The approved shared NBGV baseline is **3.10.85** at
`C:\ProgramData\dotnet\tools\nbgv.exe` on both `utat022` and `utat01`.
The directory is local to each host and shared by its developer and CI identities.
BuildMaster consumes NBGV through `Get-BuildContext`; a developer-only installation
is not sufficient for that service account.

Follow the directory ownership, parity journal, isolated NuGet configuration and
real-identity verification gates in section 4.4.1 before installation. Once the
approved shared directory and source configuration exist:

```powershell
$machineToolPath = 'C:\ProgramData\dotnet\tools'
Get-Command Get-RepositoryRoot -ErrorAction Stop | Out-Null
$toolConfig = Join-Path (Get-RepositoryRoot) '_generated/Sprint0015/Task15.167/nuget.dotnet-trace.config'
if (-not (Test-Path -LiteralPath $toolConfig)) { throw 'Approved tool-source configuration is missing.' }
if (-not (Test-Path -LiteralPath $machineToolPath)) { throw 'Complete approved shared-directory provisioning first.' }
$env:DOTNET_GENERATE_ASPNET_CERTIFICATE = 'false'
dotnet tool install --tool-path $machineToolPath nbgv --version 3.10.85 --configfile $toolConfig
if ($LASTEXITCODE -ne 0) { throw 'Shared NBGV installation failed.' }
& (Join-Path $machineToolPath 'nbgv.exe') --version
if ($LASTEXITCODE -ne 0) { throw 'Shared NBGV verification failed.' }
```

For an existing installation, use `dotnet tool update --tool-path $machineToolPath
nbgv --version 3.10.85 --configfile $toolConfig` instead of the install command;
check the native exit code. Any later version needs its own approved pin.

The all-users PowerShell 7 profile adds the shared path when it exists. Verify
`Get-Command nbgv` in fresh developer and CI sessions, and compare `nbgv get-version
-f json` on a representative versioned project before and after migration.

Task 15.167's approved migration retains the old UTAT022 NBGV 3.9.50 package and
ACL evidence for rollback, installs shared 3.10.85, proves developer/BuildMaster
consumption, then uninstalls **only** NBGV from `C:\Program Files\dotnet-tools`.
Preserve that directory and unrelated packages/PATH entries. UTAT01 retains its
existing shared NBGV 3.10.85 while its directory ACL is corrected. Journal each
mutation before executing it; a matching version string alone does not prove
that CI resolved the intended executable.

### 4.4.1 Provision dotnet-trace for developers and CI

Use the administrator-managed `C:\ProgramData\dotnet\tools` location for
`dotnet-trace`. The approved Sprint 0015 pin is **10.0.731102**; installation or
upgrade requires named Task 15.167.c HITL approval for the host, exact version,
directory permissions, and affected identities. The operator approved the two-host rollout, including NBGV migration, on 2026-09-03. Approval alone is not evidence of installation. NuGet lists a .NET 8 target; verify a
compatible runtime and the selected package framework on each host before use.
See the [Microsoft package listing](https://www.nuget.org/packages/dotnet-trace)
and [.NET tool installation contract](https://learn.microsoft.com/en-us/dotnet/core/tools/dotnet-tool-install).

**Preflight and ownership.** Inventory both `utat022` and `utat01`, plus any newly
registered parity peer. Record the current Windows identity, architecture, SDKs,
runtimes, resolved executable, tool-store versions, directory owner/ACLs, and
Machine/User/Process PATH. Read `.store` package/version directories during a
strictly read-only audit: even `dotnet tool list` can initialize a previously
unused SDK and create a development HTTPS certificate. Do not inspect or copy
secret-bearing environment variables. Save evidence under the current repository's
`_generated/Sprint0015/Task15.167/` directory.

The pre-deployment 2026-09-03 inventory found no `dotnet-trace` on either host. UTAT022 lacks the
shared directory; its existing NBGV is under `C:\Program Files\dotnet-tools`.
UTAT01 already has the shared directory and NBGV, but its inherited Users ACL
permits creation/writes and needs an approved permissions correction. Preserve
NBGV, other tools, and unrelated PATH entries. Evidence: repository-root `_generated/Sprint0015/Task15.167/inventory.local.json` and `inventory.utat01.json`; these are inventory results, not CI execution proof.
A missing directory or correctable
ACL is not a technical reason to choose the per-user fallback.

**Shared path and profile contract.** Administrators and SYSTEM manage the shared
directory; approved developer/service consumers need read, execute, and traverse
access to the executable and its `.store` payload. Ordinary consumers must not be
able to replace binaries or create new shims there. Before changing an existing
ACL, retain its security descriptor, review explicit and inherited entries, and
approve the exact correction including its effect on existing tools. Secure a new
directory before installing. Do not merely copy the executable out of `.store`.

The canonical ATAP.IAC `Windows/ProfileTemplates/AllUsersAllHostsV7CoreProfile.ps1`
prepends this directory to process PATH **only when it exists**. Open a fresh,
profiled PowerShell 7 process after provisioning. A service process does not
necessarily load PowerShell profiles or inherit a newly changed Machine PATH:
CI should invoke the absolute executable path, or explicitly include the shared
path in its approved job environment. Restart/recycle a service only within an
approved maintenance window. A PATH entry alone does not prove executable access.
Microsoft describes [custom tool locations and invocation](https://learn.microsoft.com/en-us/dotnet/core/tools/global-tools).

**Journal before every host mutation.** In an elevated, profiled PowerShell 7
session on the approved target, require the deployed parity cmdlet and append an
entry before directory creation, ACL/PATH changes, installation, update, or
rollback. Set the actual old state and peer for each operation; the following
example declares a new UTAT022 installation only. Retain each returned entry ID.
Do not run this example during a read-only inventory.

```powershell
Get-Command Add-ParityChangeEntry -ErrorAction Stop | Out-Null
if ($env:COMPUTERNAME -ine 'UTAT022') { throw 'This declaration targets UTAT022 only.' }
$change = Add-ParityChangeEntry -Category Packages -Item 'dotnet-trace/shared' `
  -OldValue 'Absent' -NewValue '10.0.731102; C:\ProgramData\dotnet\tools' `
  -PeerHostName 'utat01' -PeerActionKind InstallPackage `
  -PeerAction 'After named approval, install the same pin in the shared path; verify each required identity; acknowledge this entry.' `
  -Reason 'Task 15.167.c approved diagnostic-tool provisioning'
```

**Pinned installation or update.** Use one reviewed NuGet configuration with only
the approved source. Save this credential-free example as
`_generated/Sprint0015/Task15.167/nuget.dotnet-trace.config` in the active repository.
It prevents the repository's package-source hierarchy from silently changing tool
provenance. If policy requires an approved proxy, replace the source only after
recording that disposition; never embed credentials.

```xml
<?xml version="1.0" encoding="utf-8"?>
<configuration>
  <packageSources>
    <clear />
    <add key="nuget.org" value="https://api.nuget.org/v3/index.json" />
  </packageSources>
</configuration>
```

Run exactly one operation after the journal and directory/ACL gates above. These
commands intentionally retain an exact version. For a later upgrade, obtain
approval for its new pin and capture the previous version before changing it.

```powershell
$machineToolPath = 'C:\ProgramData\dotnet\tools'
$traceVersion = '10.0.731102'
Get-Command Get-RepositoryRoot -ErrorAction Stop | Out-Null
$evidenceRoot = Join-Path (Get-RepositoryRoot) '_generated/Sprint0015/Task15.167'
$toolConfig = Join-Path $evidenceRoot 'nuget.dotnet-trace.config'
if (-not (Test-Path -LiteralPath $toolConfig)) { throw 'Approved tool-source configuration is missing.' }
if (-not (Test-Path -LiteralPath $machineToolPath)) { throw 'Complete approved directory provisioning first.' }
# Suppress SDK development-certificate generation in this provisioning process.
$env:DOTNET_GENERATE_ASPNET_CERTIFICATE = 'false'

# New installation only:
dotnet tool install --tool-path $machineToolPath dotnet-trace --version $traceVersion --configfile $toolConfig
if ($LASTEXITCODE -ne 0) { throw 'dotnet-trace installation failed.' }
```

For an existing installation, use this command instead of the install command:

```powershell
dotnet tool update --tool-path $machineToolPath dotnet-trace --version $traceVersion --configfile $toolConfig
if ($LASTEXITCODE -ne 0) { throw 'dotnet-trace update failed.' }
```

**Verify under the real consuming identities.** On both hosts include `whertzing`
and the actual `SvcBuildMaster` service principal. On UTAT01 also include
`JenkinsAgentSrvAacct` (the Jenkins service was stopped at inventory time; retain
an explicit pending disposition until it is verified or formally retired).
Include `SvcParityAudit` as the inventory reader. Discover additional CI principals
from current service/task configuration; do not assume a fixed roster covers
future hosts. Run the probe in the existing approved job/session for each identity,
not by relabeling an administrator's result. Do not create credential stores or
new privileged scheduled tasks to obtain a result. All remoting must select
`-ConfigurationName 'PowerShell.7'`.

```powershell
$expectedPath = 'C:\ProgramData\dotnet\tools\dotnet-trace.exe'
$expectedVersion = '10.0.731102'
[Security.Principal.WindowsIdentity]::GetCurrent().Name
$resolved = Get-Command dotnet-trace -ErrorAction Stop
if ($resolved.CommandType -ne 'Application' -or $resolved.Source -ine $expectedPath) {
  throw 'dotnet-trace is absent from PATH or shadowed by another command.'
}
$versionOutput = (& $expectedPath --version | Out-String).Trim()
if ($LASTEXITCODE -ne 0) { throw 'dotnet-trace cannot run under this identity.' }
if ($versionOutput -notmatch ('^' + [regex]::Escape($expectedVersion) + '(?:\s|\+|$)')) {
  throw "Unexpected dotnet-trace version: $versionOutput"
}
& $expectedPath --help
if ($LASTEXITCODE -ne 0) { throw 'dotnet-trace help failed.' }
Get-FileHash -LiteralPath $expectedPath -Algorithm SHA256
```

For a CI job using an explicit executable path, verify that path and record its
PATH disposition separately; a working explicit path must not hide a broken
profile/PATH acceptance check. Retain the identity, path, exact package version,
`--version` output, exit codes, executable/payload hashes, and timestamp. Tool
startup does not establish permission to attach to another account's process.
Any later trace collection needs a chosen target and an explicit `--output` under
`_generated/`; see the [dotnet-trace command reference](https://learn.microsoft.com/en-us/dotnet/core/diagnostics/dotnet-trace).

**Rollback or removal.** Stop new diagnostic jobs through the approved maintenance
procedure and declare a new parity entry before each rollback mutation. To undo a
first install, uninstall only this package; preserve the shared directory, `.store`
entries for other tools, and shared PATH used by NBGV. For an upgrade, reinstall the
previous exact approved version from its retained source after uninstalling the
new version. Validate access/version again for every consumer. Restore only the
specific ACL/PATH changes made by this operation, from pre-change evidence.

```powershell
dotnet tool uninstall --tool-path 'C:\ProgramData\dotnet\tools' dotnet-trace
if ($LASTEXITCODE -ne 0) { throw 'dotnet-trace removal failed.' }
# Upgrade rollback only: set this to the exact version recorded before the upgrade.
# $previousVersion must be populated from the retained pre-change evidence.
# dotnet tool install --tool-path $machineToolPath dotnet-trace --version $previousVersion --configfile $toolConfig
```

The [update](https://learn.microsoft.com/en-us/dotnet/core/tools/dotnet-tool-update)
and [uninstall](https://learn.microsoft.com/en-us/dotnet/core/tools/dotnet-tool-uninstall)
commands must use the original installation scope. Do not remove every .NET tool
or delete the shared directory as a shortcut.

**Fallback and parity closeout.** A `whertzing`-scoped fallback is permitted only
with a documented technical failure of the shared installation and explicit
approval. Under that user's own identity use
`dotnet tool install --global dotnet-trace --version 10.0.731102 --configfile $toolConfig`;
updates use `tool update --global` with the same pin and configuration, and removal
uses `tool uninstall --global dotnet-trace`. CI must receive a separate approved
installation/access disposition; pointing CI at a developer's home is not shared
provisioning. Mark CI unavailable until real-identity execution succeeds.

Task 15.100.i owns parity integration: retain existing per-user inventory and add
explicit shared-tool records for each host/identity. The current IAC
`PackageManagerProfiles[].NuGetToolPath` entries target only the developer's home;
a clean current comparison cannot prove shared-tool parity. Absent, inaccessible,
wrong-version, shadowed, and user-only states must remain actionable differences.
Use a narrowly scoped logical identity/allowlist entry, never an ignore rule that
suppresses missing tools or version skew. Each peer needs a rollout owner,
approval/scheduled window or explicit pending disposition, pre/post evidence, and
an acknowledgement through `Confirm-ParityChangeApplied -PeerHostName <source>
-EntryId <recorded-id> -Status Verified` only after its action actually passes.
Task 15.167.c remains open while required identity checks, peer dispositions, or
fresh parity evidence are missing.

### 4.5 Register the Bitwarden login script at startup

```powershell
Import-Module ATAP.Utilities.PowerShell

$loginScript = Join-Path $profileSource 'LoginScript.ps1'
$credential = Get-BitWardenCredential

Register-StartupScheduledTask `
  -TaskName 'ATAPLoginScript' `
  -ScriptPath $loginScript `
  -Description 'Unlock Bitwarden and populate user-scope environment variables at sign-in' `
  -Credential $credential
```

Open a fresh PowerShell 7 console and verify that the profile and login script are active:

```powershell
$PROFILE | Format-List *
[System.Environment]::GetEnvironmentVariable('BW_SESSION', 'User')
```

### 4.6 Install the Bitwarden Secrets Manager CLI (`bws`) machine-wide

`Get-SecretATAP` with the `BitwardenSecretsManager` provider shells out to the `bws`
CLI to read runtime secrets (Step 9.4.10). The Inedo products run as `SvcBuildMaster`
and `SvcProGet`, and those service / scheduled-task processes start with `-NoProfile`,
so `bws` must resolve from the **machine** `PATH` — not from a per-user `winget` install
under one developer's AppData, and not only from the ATAP profile's injected PATH (which
`-NoProfile` sessions and Windows services never load).

This is the same machine-wide-resolution requirement Step 4.4 documents for `nbgv`.
Install `bws.exe` into a shared `Program Files` location and add that folder to the
system `PATH` so every local account — `SvcBuildMaster`, `SvcProGet`, and every
interactive developer — resolves the same binary.

The `bws` CLI ships from the `bitwarden/sdk-sm` repository (it is **not** the same
package as the `bw` Password-Manager CLI, and there is no reliable machine-scope winget
package for it). Releases are tagged `bws-v<version>`.

Run from an **elevated** PowerShell 7 session.

```powershell
# Pin the bws release. Bump these lines to upgrade.
$bwsVersion = '2.1.0'
$bwsAsset   = "bws-x86_64-pc-windows-msvc-$bwsVersion.zip"
$bwsUrl     = "https://github.com/bitwarden/sdk-sm/releases/download/bws-v$bwsVersion/$bwsAsset"

$installDir = 'C:\Program Files\Bitwarden'
New-Item -ItemType Directory -Path $installDir -Force | Out-Null

$zipPath = Join-Path $env:TEMP $bwsAsset
Invoke-WebRequest -Uri $bwsUrl -OutFile $zipPath

# The zip contains bws.exe at its root; extract it into the machine-wide install dir.
Expand-Archive -LiteralPath $zipPath -DestinationPath $installDir -Force
Remove-Item $zipPath -ErrorAction SilentlyContinue

# Confirm the binary landed.
& (Join-Path $installDir 'bws.exe') --version
```

Add the install dir to the **Machine** `PATH` (idempotent — only appends if missing). A
machine-scope `PATH` entry is inherited by Windows services and by scheduled tasks
launched with `-NoProfile`, which is why it is used here instead of the profile PATH
injection used for `nbgv`:

```powershell
$installDir = 'C:\Program Files\Bitwarden'
$machinePath = [Environment]::GetEnvironmentVariable('Path', 'Machine')
$entries = $machinePath -split ';' | Where-Object { $_ }
if ($entries -notcontains $installDir) {
  $newPath = ($entries + $installDir) -join ';'
  [Environment]::SetEnvironmentVariable('Path', $newPath, 'Machine')
  Write-Host "Added $installDir to Machine PATH."
} else {
  Write-Host "$installDir already on Machine PATH."
}
```

> **Migrating from the older `C:\Program Files\Bitwarden\bws` layout.** Earlier revisions
> of this step installed into a `bws` subfolder. A machine provisioned against those
> revisions carries a stale `C:\Program Files\Bitwarden\bws` entry on the Machine `PATH`
> that points at a directory this step no longer creates, so `bws` resolves for nobody —
> including `SvcBuildMaster`, whose BuildMaster deployments then fail at
> `Get-SecretATAP` with "Bitwarden Secrets Manager CLI (bws) was not found on PATH".
> Run the install block above, then remove the stale entry from an **elevated** session:
>
> ```powershell
> $stale = 'C:\Program Files\Bitwarden\bws'
> $entries = [Environment]::GetEnvironmentVariable('Path', 'Machine') -split ';' |
>   Where-Object { $_ -and $_ -ne $stale }
> [Environment]::SetEnvironmentVariable('Path', ($entries -join ';'), 'Machine')
> ```
>
> Restart `INEDOBMSVC` and `INEDOPROGETSVC` afterwards so the services pick up the
> corrected `PATH`.

A Machine `PATH` change is composed into a process's environment only at process
creation, and a child process inherits its **parent's** in-memory environment block —
not a freshly rebuilt one. The elevated session you just ran the install in still holds
the old `PATH`, and any `pwsh` you launch _from it_ (including the verification lines
below) inherits that stale block and will report `bws` as missing. **Open a brand-new
`pwsh` window from the Start menu / Explorer** (not from the install session), then
verify that `bws` resolves both with and without a profile:

```powershell
pwsh -NoProfile -Command "(Get-Command bws -ErrorAction SilentlyContinue).Source"   # machine PATH only
pwsh -Command            "(Get-Command bws -ErrorAction SilentlyContinue).Source"   # machine PATH + profile
bws --version
```

If you must verify without opening a new window, refresh the current session's `PATH`
from the registry first (this is what a fresh window does automatically):

```powershell
$env:Path = [Environment]::GetEnvironmentVariable('Path','Machine') + ';' +
            [Environment]::GetEnvironmentVariable('Path','User')
(Get-Command bws).Source
```

Windows **services** and scheduled tasks likewise inherit the new `PATH` only after a
service restart (or a reboot).

Both must print a path under `C:\Program Files\Bitwarden` and the version. The
`-NoProfile` line is the important one: it proves the binary is visible to the
`-NoProfile` service-account contexts described in Step 9.4.10, independent of any
PowerShell profile.

A **Machine** `PATH` entry is account-independent, so the `-NoProfile` check above
already proves the binary is resolvable for every account that starts after the change —
including `SvcBuildMaster` and `SvcProGet` once their services are restarted. The
following is an **optional** belt-and-suspenders confirmation that opens a one-shot
`-NoProfile` shell _as_ the service account and prints the resolved path.

This check is only possible after the service accounts exist (Step 5); if you are
running Step 4.6 in document order, the accounts do not exist yet — skip this and rely
on the `-NoProfile` check above, or return here after Step 5.

Prompt for the service account's Windows password with `Get-Credential` rather than
fetching it through `Get-SecretATAP`. The verification's only goal is to prove `bws` is
on the service account's `PATH`; routing it through the Password-Manager `bw` CLI would
couple this check to an unrelated dependency (a live `BW_SESSION` and `bw`'s network/TLS
state) that can fail for reasons having nothing to do with `bws`.

```powershell
$svc = 'SvcBuildMaster'   # repeat with 'SvcProGet'
$cred = Get-Credential -UserName "$env:COMPUTERNAME\$svc" `
  -Message "Windows password for $svc (PATH check only)"

# Write the captured output somewhere the service account can also reach. Do NOT use
# your own $env:TEMP (under your profile) — the spawned service-account process cannot
# use another user's profile Temp as its working directory and emits a harmless
# "drive root ... does not exist" warning. C:\Windows\Temp is readable by all accounts.
$out = "C:\Windows\Temp\bws-pathcheck-$svc.txt"

# Keep the Start-Process call on one physical line. A backtick continuation here breaks
# when the block is pasted into an interactive console line-by-line (the -ArgumentList
# arguments end up on a separate, separately-evaluated line). -WorkingDirectory points the
# child at a path the service account can access.
$argList = @('-NoProfile', '-Command', '(Get-Command bws -ErrorAction SilentlyContinue).Source; bws --version')
Start-Process pwsh -Credential $cred -Wait -WorkingDirectory 'C:\Windows\Temp' -RedirectStandardOutput $out -ArgumentList $argList

Get-Content $out
Remove-Item $out -ErrorAction SilentlyContinue
```

Expected — the resolved path under `C:\Program Files\Bitwarden` and the `bws`
version, printed from the service account's own `-NoProfile` context.

> **Upgrading.** Bump `$bwsVersion` and re-run the download/extract block; the PATH and
> verification steps are idempotent and do not need to change. Overwriting `bws.exe` in
> place is safe because every account shares the one binary by path rather than copying
> it per profile.

> **Why not `winget install Bitwarden.SecretsManager`?** A `winget` per-user install
> places `bws` under the installing developer's profile, where service accounts cannot
> see it. If a verified machine-scope package becomes available you may use it, but you
> must still pass the `-NoProfile` and service-account resolution checks above.

### 4.7 Gate Java, Flyway, and package-manager ownership

Inventory Java from every package manager and every resolved path before installing or
removing a runtime. A successful UTAT01 repair removed Oracle Java 8 and proved Java 21 with
Flyway, but the canonical vendor, architecture, version, update owner, rollback, `JAVA_HOME`,
and PATH-order decision remains deferred to `SC-0286`. Do not generalize that measured repair
into an organization-wide Java selection.

Apply the same ownership gate to Chocolatey, pip, npm, NuGet/.NET tools, and manually
installed binaries. Every overlap needs one declared owner even when versions match. Record
only version, path, architecture, package owner, and test outcome. Flyway validation must run
with the exact Java executable selected by the gate.

## Phase 2: Third-Party Software

## Step 5: Create the Bitwarden Secrets and Local Service Accounts

Create these Bitwarden items in the `ComputerLogins` collection before installing any
third-party service. Each item must contain a username and password field.

| Bitwarden item name              | Local Windows account | Used by                                         |
| -------------------------------- | --------------------- | ----------------------------------------------- |
| `SvcSQLServer.<COMPUTERNAME>`    | `SvcSQLServer`        | SQL Server Database Engine and SQL Server Agent |
| `SvcProGet.<COMPUTERNAME>`       | `SvcProGet`           | ProGet service                                  |
| `SvcBuildMaster.<COMPUTERNAME>`  | `SvcBuildMaster`      | BuildMaster service                             |
| `SvcAnsibleAdmin.<COMPUTERNAME>` | `SvcAnsibleAdmin`     | Elevation broker, if it runs on this host       |

> **Corrected 2026-08-12 against the live vault.** These names previously carried a
> `.Login.` middle field. **No such field exists.** Enumerating all 66 Bitwarden Secrets
> Manager keys returned zero containing `.Login.`, so every `<Service>.Login.<host>` name
> fails to resolve with "No Bitwarden Secrets Manager secret found with key ... in the BWS
> token's granted projects." The form is `<ServiceAccount>.<hostname>` throughout.
>
> Existing keys are `utat01` and `utat022` only, for every service account except
> `SvcAnsibleAdmin`, which also has `ncat040`. A new host needs its full set created here.

If this workstation must be brought online **before** an Ansible controller exists,
use the manual bootstrap procedure in
[ServiceAccountsAndBitwarden.md](ServiceAccountsAndBitwarden.md) under
`Setting Up Credentials for Services without Ansible` after the local service accounts
are created and before installing services that need Bitwarden access.

Then provision the local accounts:

```powershell
Import-Module ATAP.Utilities.PowerShell

$serviceAccounts = @(
  @{
    SecretName  = "SvcSQLServer.$($env:COMPUTERNAME.ToLowerInvariant())"
    AccountName = 'SvcSQLServer'
    FullName    = 'SQL Server Service Identity'
    Description = 'Local service account for SQL Server Database Engine and Agent'
  },
  @{
    SecretName  = "SvcProGet.$($env:COMPUTERNAME.ToLowerInvariant())"
    AccountName = 'SvcProGet'
    FullName    = 'ProGet Service Identity'
    Description = 'Local service account for the Inedo ProGet service'
  },
  @{
    SecretName  = "SvcBuildMaster.$($env:COMPUTERNAME.ToLowerInvariant())"
    AccountName = 'SvcBuildMaster'
    FullName    = 'BuildMaster Service Identity'
    Description = 'Local service account for Inedo BuildMaster service'
  }
)

foreach ($entry in $serviceAccounts) {
  New-LocalServiceAccount `
    -AccountName $entry.AccountName `
    -FullName $entry.FullName `
    -Description $entry.Description `
    -SecretNameServiceAccountLoginCredentials $entry.SecretName `
    -GrantSeServiceLogonRight
}
```

### Dedicated Ace Outpost admission identity

Development-host setup requires a dedicated, non-administrator local Windows account
with the proposed name `SvcAceAdmission`. Use the established local-account provisioning
procedure. Follow the `ComputerLogins` convention for the planned host login item
`SvcAceAdmission.<hostname>`, using the lowercase hostname. Verify the actual local SID
and non-administrator status on each host. The current service-account provisioning
helpers and BWS allowlist do not yet include this account.

Using the account or its key for admission, granting private-key access, and registering
an admission task require an independently assigned admission-runner role for the host.
In the proposed ATAP Consulting Coordinator BoltOn workflow, BuildMaster requests an
on-demand admission action on the assigned host. The action starts on request and runs
under that host's `SvcAceAdmission` SID with the access needed for admission. This
workflow requires no continuously running Windows service.

Before enabling the approved runner:

1. Verify the action runs as the recorded local SID and has only the access needed
   for admission. The account must have no access to S-1C signing keys or publisher
   rights.
2. Bind a separately held private key and a certificate with a custom admission-only
   enhanced key usage (EKU). Require the approved EKU and exact public certificate
   pin before use. Exclude the standard code-signing EKU. Verify private-key access
   under the dedicated identity and verify that `SvcBuildMaster` cannot use the key.

Actual host credentials and SIDs, the production admission OID, certificate installation
and pin, and any task registration remain to be bound and verified. Use the
[dedicated admission provisioning gate](Runbook-NewComputerProvisioning.md#dedicated-admission-provisioning-gate)
for the setup sequence and runner approval.

## Step 6: Install SQL Server and Record the Setup Media Path

### 6.1 Preserve the setup media location

Keep the extracted SQL Server media on disk because `setup.exe` is required to add or
remove named instances later.

Recommended location:

```powershell
$sqlSetupRoot = 'D:\Temp\SQLExpr\extracted'
$sqlSetupExe = Join-Path $sqlSetupRoot 'Setup.exe'
```

If you do not remember where the media was extracted, try the helper that looks in the
registry and the standard staging folders:

```powershell
Import-Module ATAP.Utilities.BuildTooling.PowerShell
Find-SqlServerSetupExe
```

Record the returned path in the workstation notes or in the relevant `Overview` workspace
file for that sprint.

### 6.2 Install the base instances

Install or verify these permanent instances:

1. `Production`
2. `QA`
3. `Integration`

All SQL Server named instances use TCP with fixed, high-range ports; do not use
dynamic ports. This is the intended configuration on every host:

| Instance       | TCP port |
| -------------- | -------: |
| `Production`   |    50020 |
| `QA`           |    50025 |
| `Integration`  |    50030 |
| `DevWhertzing` |    50035 |
| `ExpWhertzing` |    50040 |

Use the database-management helper:

```powershell
Import-Module ATAP.Utilities.DatabaseManagement.Powershell

$setupExe = Find-SqlServerSetupExe
$setupRoot = Split-Path $setupExe -Parent

$hostName = $env:COMPUTERNAME.ToLowerInvariant()
$topology = $global:settings[$global:configRootKeys['SqlInstanceTopologyConfigRootKey']]
$hosts = $topology[$global:configRootKeys['SqlInstanceTopologyHostsConfigRootKey']]
$instances = $hosts[$hostName][$global:configRootKeys['SqlInstanceTopologyInstancesConfigRootKey']]
$instanceNameKey = $global:configRootKeys['SqlInstanceTopologyInstanceNameConfigRootKey']
$tcpPortKey = $global:configRootKeys['SqlInstanceTopologyTcpPortConfigRootKey']

foreach ($role in @('PRODUCTION', 'QA', 'INTEGRATION')) {
  $instance = $instances[$role]
  Install-SqlServerInstance `
    -DatabaseHost 'localhost' `
    -SqlInstance $instance[$instanceNameKey] `
    -ConnectionMethod 'tcp' `
    -Port $instance[$tcpPortKey] `
    -AuthenticationMode 'Windows' `
    -IntegratedSecurity `
    -Version '2022' `
    -SqlServerSetupPath $setupRoot
}
```

### 6.3 During the SQL Server setup UI

When the SQL installer prompts for service accounts:

1. Configure the Database Engine to run as `SvcSQLServer`.
2. Configure SQL Server Agent to run as `SvcSQLServer`.
3. Set both services to automatic startup.
4. Keep Windows authentication enabled.

### 6.4 Verify the instances and SQL Server Agent

```powershell
@('Production', 'QA', 'Integration') | ForEach-Object {
  Get-Service -Name "MSSQL`$$_", "SQLAgent`$$_" -ErrorAction SilentlyContinue |
    Select-Object Name, Status, StartType
}
```

### 6.5 Enable TCP/IP and set backup paths

For each named instance, configure TCP/IP with the fixed port in the preceding
table and clear its dynamic-port setting:

1. Open SQL Server Configuration Manager.
2. Enable TCP/IP for the instance.
3. Assign the intended static port.
4. Restart the instance.
5. Verify that the data, log, and backup directories match the current host's
   SQL topology row in `$global:settings`.

Display the authoritative values for the current host:

```powershell
$hostName = $env:COMPUTERNAME.ToLowerInvariant()
$topology = $global:settings[$global:configRootKeys['SqlInstanceTopologyConfigRootKey']]
$hosts = $topology[$global:configRootKeys['SqlInstanceTopologyHostsConfigRootKey']]
$instances = $hosts[$hostName][$global:configRootKeys['SqlInstanceTopologyInstancesConfigRootKey']]

$instances.Values | Select-Object InstanceName, DataPath, LogPath, BackupPath, TcpPort
```

Every instance follows this settings-backed convention:

- Data: `C:\LocalDBs\<INSTANCE_NAME>\Data\`
- Logs: `C:\LocalDBs\<INSTANCE_NAME>\Log\`
- Backups: `C:\LocalDBs\<INSTANCE_NAME>\Backup\`

`Install-SqlServerInstance` resolves these values from `$global:settings` and passes
them to dbatools. Do not reproduce the paths as independent literals in setup scripts.

Verify TCP connectivity:

```powershell
sqlcmd -S 'localhost\Production' -E -Q 'SELECT @@SERVERNAME, @@VERSION' -C
sqlcmd -S 'localhost\QA' -E -Q 'SELECT @@SERVERNAME' -C
sqlcmd -S 'localhost\Integration' -E -Q 'SELECT @@SERVERNAME' -C
```

### 6.5.1 Provision the database-package staging root (required on every host with Ace or ATAPUtilities databases)

The Flyway database-package pipeline (`Invoke-DatabasePackageBuildMasterStage`,
`New-DatabasePreMigrationSnapshot`, `Invoke-DatabasePackageRehearsal`) expands
packages, writes pre-migration snapshots, and performs clone-rehearsal
backup/restore under one shared staging root:

```text
C:\ProgramData\ATAP\DatabasePackageStaging
```

The stage runner fails closed when the directory is missing
(`BuildMaster database-package staging root is not provisioned`), so this step
is a hard prerequisite for Step 8 and Step 9 on any host whose SQL Server
instances hold `AceCommander` or `ATAPUtilities` databases. It was originally
provisioned by hand on UTAT022 only; its absence on UTAT01 surfaced as Task
15.196.p defect D6 (2026-09-17).

Three identities touch the directory: the BuildMaster service (`SvcBuildMaster`)
writes expanded packages and snapshot metadata; the SQL Server Database Engine
service (`SvcSQLServer`, every ATAP instance) writes and reads `.bak` files
during `BACKUP`/`RESTORE`; the interactive developer only needs read access to
hash backups independently. Run from an elevated PowerShell 7 shell:

```powershell
$stagingRoot = 'C:\ProgramData\ATAP\DatabasePackageStaging'
$hostName = $env:COMPUTERNAME
New-Item -ItemType Directory -Path $stagingRoot -Force | Out-Null
icacls $stagingRoot /inheritance:r /grant:r `
  'BUILTIN\Administrators:(OI)(CI)F' `
  'NT AUTHORITY\SYSTEM:(OI)(CI)F' `
  "$hostName\SvcBuildMaster:(OI)(CI)M" `
  "$hostName\SvcSQLServer:(OI)(CI)M" `
  "$hostName\$env:USERNAME:(OI)(CI)RX"

# Verify: the three grants are present and nothing is inherited.
(Get-Acl $stagingRoot).Access |
  Select-Object IdentityReference, FileSystemRights, IsInherited |
  Format-Table -AutoSize
```

No `INEDOBMSVC` restart is needed; the runner resolves the path per stage. Do not
override the location through `ATAP_DATABASE_PACKAGE_STAGING_ROOT` unless the
host's SQL topology row documents a different volume — both SQL Server and
BuildMaster must see the same physical path.

### 6.6 Cap `max server memory` on every instance

SQL Server ships with `max server memory (MB)` set to `2147483647`, which means
unlimited. A workstation runs several instances alongside builds, AI agent
processes, and Dropbox, so uncapped instances compete with each other and with the
OS until every instance raises error 701 at once. **Cap every instance immediately
after creating it.**

The standing allocation for a 32 GB host:

| Instance      | Cap (MB)  | Rationale                                                                                |
| ------------- | --------- | ---------------------------------------------------------------------------------------- |
| `Production`  | 7936      | Hosts the ProGet and BuildMaster databases; the only instance under sustained real load. |
| `QA`          | 1792      | Promotion target; intermittent load.                                                     |
| `Integration` | 1024      | Integration runs only.                                                                   |
| `Dev<user>`   | 768       | Per-developer scratch.                                                                   |
| `Exp<user>`   | 768       | Per-developer experimental.                                                              |
| **Total**     | **12288** | 12 GB of 32 GB, leaving headroom for the OS, builds, and agent processes.                |

Scale proportionally on hosts with different physical memory, keeping the total at
roughly one third of RAM and leaving `Production` the clear majority.

Apply the caps:

```powershell
$caps = [ordered]@{
  Production  = 7936
  QA          = 1792
  Integration = 1024
  "Dev$($env:USERNAME)" =  768
  "Exp$($env:USERNAME)" =  768
}

foreach ($instance in $caps.Keys) {
  $mb = $caps[$instance]
  $tsql = @"
EXEC sp_configure 'show advanced options', 1; RECONFIGURE;
EXEC sp_configure 'max server memory (MB)', $mb; RECONFIGURE;
"@
  sqlcmd -S "localhost\$instance" -E -C -Q $tsql
  Write-Output "  $instance capped at $mb MB"
}
```

> **No restart required.** `max server memory` is a dynamic setting
> (`sys.configurations.is_dynamic = 1`); it takes effect immediately.

Verify the applied values and the host-wide total:

```powershell
$rows = foreach ($instance in @('Production','QA','Integration',"Dev$($env:USERNAME)","Exp$($env:USERNAME)")) {
  $c = New-Object System.Data.SqlClient.SqlConnection "Server=localhost\$instance;Integrated Security=True;Connect Timeout=10;TrustServerCertificate=True"
  $c.Open()
  $cmd = $c.CreateCommand()
  $cmd.CommandText = @'
SELECT MaxMB  = (SELECT CONVERT(bigint, value_in_use) FROM sys.configurations WHERE name = 'max server memory (MB)'),
       UsedMB = (SELECT physical_memory_in_use_kb / 1024 FROM sys.dm_os_process_memory)
'@
  $r = $cmd.ExecuteReader()
  while ($r.Read()) { [PSCustomobject] @{ Instance = $instance; MaxMB = $r['MaxMB']; UsedMB = $r['UsedMB'] } }
  $c.Close()
}
$rows | Format-Table -AutoSize
'TOTAL capped: {0} MB' -f ($rows.MaxMB | Measure-Object -Sum).Sum
```

A value of `2147483647` in the `MaxMB` column means that instance was missed.

If `Production` later shows sustained memory pressure — error 701, or a page life
expectancy trending toward single digits — raise its cap before any other
instance's:

```powershell
$c = New-Object System.Data.SqlClient.SqlConnection 'Server=localhost\Production;Integrated Security=True;TrustServerCertificate=True'
$c.Open()
$cmd = $c.CreateCommand()
$cmd.CommandText = @'
SELECT counter_name, cntr_value FROM sys.dm_os_performance_counters
WHERE counter_name IN ('Page life expectancy', 'Total Server Memory (KB)', 'Target Server Memory (KB)')
'@
$r = $cmd.ExecuteReader()
while ($r.Read()) { '{0,-28} {1}' -f $r[0].Trim(), $r[1] }
$c.Close()
```

Declare the caps in the parity journal so the peer host receives the same
allocation:

```powershell
Import-Module ATAP.Utilities.SystemParityMonitor.PowerShell

Add-ParityChangeEntry `
  -Category      SQL `
  -Item          'max server memory (MB) - all local instances' `
  -OldValue      'uncapped (2147483647 MB default)' `
  -NewValue      'capped, 12288 MB total: Production 7936, QA 1792, Integration 1024, Dev 768, Exp 768' `
  -PeerHostName  'utat01' `
  -PeerActionKind ConfigureService `
  -PeerAction    'Apply the same max server memory caps to the corresponding local SQL instances. Setting is dynamic; no restart required.' `
  -Reason        'Uncapped instances compete for RAM and raise error 701 together under memory pressure.'
```

## Step 7: Create Sprint and Feature-Branch Developer Instances

The permanent instances are `Production`, `QA`, and `Integration`. Developer and
experimental instances are per-user or per-feature and are created separately.

> **Every new instance must be capped.** Instances created here arrive at the SQL
> default of unlimited. A single uncapped sprint instance can consume the headroom
> reserved for all the others. Apply the **1024 MB default cap** in 7.1 as part of
> creating the instance, not as a later cleanup step.

For the active developer:

```powershell
Import-Module ATAP.Utilities.BuildTooling.PowerShell

New-SprintSqlServerInstances `
  -InstanceNames @("Dev$($env:USERNAME)", "Exp$($env:USERNAME)") `
  -Databases @('ATAPUtilities', 'AceCommander') `
  -DatabaseHost 'localhost' `
  -ConnectionMethod 'tcp'
```

### 7.1 Apply the default memory cap to every new instance

**Default cap for any instance created in this step: `1024` MB.** Run this
immediately after `New-SprintSqlServerInstances` returns, and after creating any
ad-hoc sprint or feature-branch instance.

```powershell
# Default cap for newly created sprint / feature-branch instances
$DefaultInstanceCapMB = 1024

$newInstances = @("Dev$($env:USERNAME)", "Exp$($env:USERNAME)")   # add feature-branch instances here

foreach ($instance in $newInstances) {
  $tsql = @"
EXEC sp_configure 'show advanced options', 1; RECONFIGURE;
EXEC sp_configure 'max server memory (MB)', $DefaultInstanceCapMB; RECONFIGURE;
"@
  sqlcmd -S "localhost\$instance" -E -C -Q $tsql
  Write-Output "  $instance capped at $DefaultInstanceCapMB MB"
}
```

Sweep for any instance still at the unlimited default — this catches instances
created outside this runbook:

```powershell
Get-Service -Name 'MSSQL$*' |
  Where-Object Status -eq 'Running' |
  ForEach-Object {
    $instance = $_.Name -replace '^MSSQL\$', ''
    try {
      $c = New-Object System.Data.SqlClient.SqlConnection "Server=localhost\$instance;Integrated Security=True;Connect Timeout=10;TrustServerCertificate=True"
      $c.Open()
      $cmd = $c.CreateCommand()
      $cmd.CommandText = "SELECT CONVERT(bigint, value_in_use) FROM sys.configurations WHERE name = 'max server memory (MB)'"
      $maxMb = $cmd.ExecuteScalar()
      $c.Close()
      [PSCustomobject] @{
        Instance = $instance
        MaxMB    = $maxMb
        Status   = if ($maxMb -eq 2147483647) { 'UNCAPPED - fix' } else { 'ok' }
      }
    } catch {
      [PSCustomobject] @{ Instance = $instance; MaxMB = 'unreachable'; Status = $_.Exception.Message }
    }
  } | Format-Table -AutoSize
```

Raise a sprint instance above `1024` MB only when a specific workload requires it,
and subtract the increase from the host's remaining headroom rather than letting the
total climb past the budget in 6.6.

Notes:

1. `New-SprintSqlServerInstances` creates only the `Dev...` and `Exp...` instances. It
   does not create `Production`, `QA`, or `Integration`.
2. For long-lived multi-sprint feature branches, combine a short feature token with the
   tier prefix and keep the full instance name under 16 characters.
3. Use the current `Overview.code-workspace` and `Overview.Sprint.NNNN.code-workspace`
   files as the branch matrix when deciding which extra instances are still required.
4. Sprint instances are torn down at sprint end. Removing them returns their capped
   memory to the host budget; no cap adjustment is needed elsewhere when they go away.

## Step 8: Build the Databases on All Instances

Classify the five roles before running any database command:

- `Devwhertzing` and `Expwhertzing` are permanent developer instances managed by the sprint
  lifecycle and may be rebuilt from Flyway under that contract.
- `Integration` and `QA` are ecosystem tiers with their own verification and reset policy.
- `Production` is protected data. Do not rebuild, seed, copy, restore, or reset it merely
  because a developer instance was created. Task 13.60 owns the protection/seed policy.

Run the database rebuild script only for roles whose current policy explicitly authorizes a
rebuild:

```powershell
Push-Location 'C:\Dropbox\whertzing\GitHub\ATAP.Utilities'
.\Database\Powershell\public\Rebuild-All-AllInstances.ps1
Pop-Location
```

This script should be treated as a temporary bootstrap script until it is converted into a
module cmdlet. Review its resolved target list before execution. It is not authorization to
build or seed Production, and it must not collapse the five roles into "two instances total."

Rebuilding a database removes Cobian's permission to back it up. After any rebuild on a host
that has the jobs from Step 10.1, run the grant command in that step again.

## Step 9: Install and Configure ProGet and BuildMaster

Group all tooling setup under this section. ProGet and BuildMaster both use the local
`Production` SQL Server instance and Windows integrated security.

The two Inedo products are independent per host. ProGet is canonical on port `50000` and
BuildMaster on port `50017`; port `8600` is obsolete. Never copy or merge an Inedo database
between `utat01` and `utat022`. All service placement and derived URLs come from the single
`ServicePlacementMap`; do not edit derived endpoint keys individually.

ProGet readiness includes the per-host license state, `Storage.PackagesRootPath` readback as
`C:\ProgramData\ProGet\Packages`, `SvcProGet` ACLs, the canonical 15-feed inventory, explicit
connector-free mapping, and a harmless publish/download/restore proof. The approved local HTTP
NuGet source may set `allowInsecureConnections=true`; public sources remain HTTPS. Resolve the
host-specific administrative SecretName only at the authenticated-operation boundary and never
record the value.

BuildMaster readiness includes the host-specific administrative SecretName, the approved
`ATAP.Utilities-CSharp` and `ATAP.Utilities-PowerShell` application definitions, required
non-secret variables, default raft, and full `Assert-BuildMasterReady` outcome. The supported
server `ArtifactUsage` values are `FileSystem`, `AssetDirectory`, and `None`; do not send
`Default`. The direct API fallback is a verified workaround only. Optional/null-field handling,
response detail, idempotent create/update tests, release, and installation remain Task 13.20.j.

### 9.1 Install ProGet and BuildMaster from Inedo Hub

1. Download and run Inedo Hub.
2. Install ProGet first.
3. Install BuildMaster second.
4. For both products, use a connection string targeting `localhost\Production` with
   integrated security.

### 9.2 Grant the service accounts database rights

```powershell
Import-Module ATAP.Utilities.PowerShell

Initialize-SqlServiceLogin `
  -SqlInstance 'localhost\Production' `
  -DatabaseName 'ProGet' `
  -ServiceAccount "$env:COMPUTERNAME\SvcProGet" `
  -Encrypt Optional `
  -TrustServerCertificate

Initialize-SqlServiceLogin `
  -SqlInstance 'localhost\Production' `
  -DatabaseName 'BuildMaster' `
  -ServiceAccount "$env:COMPUTERNAME\SvcBuildMaster" `
  -Encrypt Optional `
  -TrustServerCertificate
```

### 9.2.1 Grant SvcBuildMaster database-package deployment rights

The preceding BuildMaster product-database grant is not sufficient for database
package deployment. The BuildMaster service identity performs Flyway DDL/DML in
each package target and pre-migration backup in permanent tiers. Grant the local
`SvcBuildMaster` identity `db_owner` only on databases explicitly admitted as
package targets. The initial allow-list contains `ATAPUtilities` and no other user
database. Rehearsal database create/restore/drop is a separate server-level
lifecycle and is not authorized by this grant.

The logical Experimental tier targets `Exp<DeveloperName>`. Never create or grant
against a generic permanent `Experimental` instance.

Run this idempotent procedure in an elevated, profile-loaded PowerShell session
after the five target databases exist and the host's named Task 15.185.i packet
has frozen its SID, inventory, `-WhatIf` output, recovery, and peer acknowledgement:

```powershell
Import-Module ATAP.Utilities.DatabaseManagement.Powershell

$developerName = $env:USERNAME
$hostName = $env:COMPUTERNAME.ToUpperInvariant()
$serviceAccount = "$hostName\SvcBuildMaster"
$expectedSid = (Get-LocalUser -Name 'SvcBuildMaster' -ErrorAction Stop).SID.Value
$databaseTierInstances = @(
  "Exp$developerName"
  "Dev$developerName"
  'Integration'
  'QA'
  'Production'
)

foreach ($instanceName in $databaseTierInstances) {
  $parameters = @{
    SqlInstance = "localhost\$instanceName"
    ExpectedHostName = $hostName
    ServiceAccount = $serviceAccount
    ExpectedAccountSid = $expectedSid
    AllowedInstanceName = $databaseTierInstances
    ApprovedDatabaseName = @('ATAPUtilities')
    Encrypt = 'Optional'
    TrustServerCertificate = $true
  }
  Set-SqlDatabasePackageDeploymentPrincipal @parameters -Ensure Present -WhatIf
  # After the named packet is explicitly authorized:
  Set-SqlDatabasePackageDeploymentPrincipal @parameters -Ensure Present -Confirm:$false
}
```

Run `-AuditOnly` after apply and persist only the secret-safe result. Every included
row must be compliant, and every other user database must report `NotApproved`:

```powershell
$grantAudit = foreach ($instanceName in $databaseTierInstances) {
  $parameters.SqlInstance = "localhost\$instanceName"
  Set-SqlDatabasePackageDeploymentPrincipal @parameters -AuditOnly
}
if (@($grantAudit | Where-Object Include | Where-Object { -not $_.IsCompliant }).Count -gt 0) {
  throw 'SvcBuildMaster package-target permission verification failed.'
}
```

Record this machine-state grant with `Add-ParityChangeEntry`. The peer action must
repeat the same idempotent procedure using the peer-local
`<PeerHost>\SvcBuildMaster` identity, then acknowledge the entry only after the
independent audit passes on all five explicitly admitted tier databases. Adding a
future database requires a reviewed allow-list change followed by reconciliation;
it never inherits this grant merely by existing. Do not copy or restore an
application or Inedo database to establish parity.

### 9.2.2 Grant SvcBuildMaster the server-level rehearsal roles (required on every BuildMaster + database host)

The §9.2.1 database-scoped grant lets the pipeline apply a package to an
admitted database. It does **not** cover the clone-rehearsal lifecycle that every
`DatabaseChangePackage-5Stage` stage runs first: restore a copy-only backup of the
current tier database as `<Database>-rehearsal-<BuildId>-<Stage>`, migrate it, and
drop it. That needs server-level rights on **each** tier instance. The approved SQL
contract (Task 14.74 SQL drift decisions, 2026-08-12) is, for the local
`SvcBuildMaster` login on every ATAP instance:

| Right | Why |
| --- | --- |
| `CONNECT SQL` | login (granted by §9.2.1) |
| `dbcreator` server role | `RESTORE DATABASE` as a new name, `DROP DATABASE` of the rehearsal clone |
| `bulkadmin` server role | `BULK INSERT` of seed CSVs during rehearsal and apply |
| `db_owner` on admitted databases only | Flyway DDL/DML in the real target (§9.2.1) |

Without `dbcreator` the Experimental stage publishes the package to ProGet and then
fails with `CREATE DATABASE permission denied in database 'master'` (UTAT01,
Task 15.196.p defect D8, BuildMaster execution 224). Run from a profile-loaded
PowerShell 7 session as a `sysadmin` principal, once per host, after §9.2.1:

```powershell
$login = "$($env:COMPUTERNAME.ToUpperInvariant())\SvcBuildMaster"
$developerName = $env:USERNAME
$secretNames = @(
  "dbConnectionString.ATAPUtilities.$($env:COMPUTERNAME.ToLowerInvariant()).Exp.$developerName"
  "dbConnectionString.ATAPUtilities.localhost.Dev.$developerName"
  'dbConnectionString.ATAPUtilities.localhost.Integration'
  'dbConnectionString.ATAPUtilities.localhost.QA'
  'dbConnectionString.ATAPUtilities.localhost.Production'
)
$grant = @"
IF NOT EXISTS (SELECT 1 FROM sys.server_principals WHERE name = N'$login') THROW 60700, N'SvcBuildMaster login missing - run 9.2.1 first', 1;
IF NOT EXISTS (SELECT 1 FROM sys.server_role_members m JOIN sys.server_principals r ON r.principal_id = m.role_principal_id JOIN sys.server_principals p ON p.principal_id = m.member_principal_id WHERE r.name = 'dbcreator' AND p.name = N'$login')
  ALTER SERVER ROLE [dbcreator] ADD MEMBER [$login];
IF NOT EXISTS (SELECT 1 FROM sys.server_role_members m JOIN sys.server_principals r ON r.principal_id = m.role_principal_id JOIN sys.server_principals p ON p.principal_id = m.member_principal_id WHERE r.name = 'bulkadmin' AND p.name = N'$login')
  ALTER SERVER ROLE [bulkadmin] ADD MEMBER [$login];
SELECT @@SERVERNAME AS Instance,
  STUFF((SELECT ',' + r.name FROM sys.server_role_members m JOIN sys.server_principals r ON r.principal_id = m.role_principal_id JOIN sys.server_principals p ON p.principal_id = m.member_principal_id WHERE p.name = N'$login' FOR XML PATH('')),1,1,'') AS ServerRoles;
"@
foreach ($secretName in $secretNames) {
  $cs = Get-SecretATAP -SecretName $secretName
  try { Invoke-Sqlcmd -ConnectionString $cs -Query $grant } finally { $cs = $null }
}
```

Every row must report `dbcreator,bulkadmin`. Do **not** add `sysadmin`,
`securityadmin`, or `serveradmin`; the rehearsal never needs them. Record the
change with `Add-ParityChangeEntry` and repeat on the peer host with its own
`<PeerHost>\SvcBuildMaster` login.

### 9.3 Reconfigure the Windows services to use the dedicated accounts

```powershell
Import-Module ATAP.Utilities.PowerShell

$proGetPassword = Get-SecretATAP -SecretName "SvcProGet.$($env:COMPUTERNAME.ToLowerInvariant())" -SecretField 'password'
$bmPassword = Get-SecretATAP -SecretName "SvcBuildMaster.$($env:COMPUTERNAME.ToLowerInvariant())" -SecretField 'password'

$proGetCredential = New-Object System.Management.Automation.PSCredential(
  "$env:COMPUTERNAME\SvcProGet",
  (ConvertTo-SecureString $proGetPassword -AsPlainText -Force)
)

$buildMasterCredential = New-Object System.Management.Automation.PSCredential(
  "$env:COMPUTERNAME\SvcBuildMaster",
  (ConvertTo-SecureString $bmPassword -AsPlainText -Force)
)

Set-ServiceLogonAccount -ServiceName 'INEDOPROGETSVC' -Credential $proGetCredential
Set-ServiceLogonAccount -ServiceName 'INEDOBMSVC' -Credential $buildMasterCredential
Set-InedoServicesDependency

Restart-Service INEDOPROGETSVC, INEDOBMSVC
Get-Service INEDOPROGETSVC, INEDOBMSVC | Select-Object Name, Status, StartType
```

Both services must depend on `MSSQL$PRODUCTION` so SQL Server is fully available before
either Inedo product starts.

### 9.3.1 Grant SvcProGet full control over the ProGet package store

When ProGet runs as the custom local service account `SvcProGet` (rather than the default
`NetworkService` identity), the Inedo Hub installer does **not** automatically grant that
account write access to `C:\ProgramData\ProGet\Packages\`. ProGet UI operations that delete
or write package files (e.g., bulk feed delete) then return HTTP 500 with:

```text
Access to the path 'C:\ProgramData\ProGet\Packages\...' is denied.
```

Grant `SvcProGet` Full Control (object-inherit + container-inherit) over the package
directory. **Run in an elevated shell:**

```powershell
icacls "C:\ProgramData\ProGet\Packages" /grant "SvcProGet:(OI)(CI)F" /T
```

> **Automation:** `Invoke-ProvisionInedoServiceAccounts.ps1` performs this step
> automatically after creating the `SvcProGet` account. Run it instead of the manual
> command when provisioning a new machine.

### 9.4 Provision approved Bitwarden Secrets Manager ReadOnly identities

This is the only supported non-interactive secret bootstrap. Password Manager
`bw`/`BW_SESSION` is interactive-user-only and must never be provisioned to or inherited by
a Windows service. The retired service-account Password Manager procedure is available in
Git history only and is non-executable.

The approved automation allowlist is exact: `SvcBuildMaster`, `SvcProGet`, and
`SvcSQLServer`, each scoped to project `CI-Shared` with purpose `ReadOnly`. `SvcSeq`,
`SvcParityAudit`, and `ansibleAdmin` receive no BWS token. ReadWrite is approved only for
`utat022\whertzing` and is not a fallback for any service account. Creating accounts,
certificates, Bitwarden grants, tokens, logon rights, or scheduled tasks is a separate HITL
operation under Tasks 13.40–13.43.

#### 9.4.1 Preconditions and dry run

1. Install BuildTooling 0.1.44 or later from `powershellget-stable` at AllUsers scope and
   verify a fresh shell imports that exact version from `C:\Program Files\PowerShell\Modules`.
2. Confirm the service account, its Password logon credential, its document-encryption
   certificate/private key, and its `CI-Shared` ReadOnly machine-account grant were created
   under explicit operator authority.
3. Resolve the current repository root and host at run time. Do not paste a sprint worktree
   path or a suffixless infrastructure SecretName into this procedure.
4. Run both cmdlets with `-WhatIf`. Require `ProjectName=CI-Shared`,
   `TokenPurpose=ReadOnly`, the intended account, and no state change.

```powershell
$repositoryRoot = git rev-parse --show-toplevel
Import-Module (Join-Path $repositoryRoot 'src\ATAP.Utilities.BuildTooling.PowerShell\ATAP.Utilities.BuildTooling.PowerShell.psd1') -Force

$accountName = '.\SvcProGet' # repeat separately for each approved account
$token = Read-Host 'CI-Shared ReadOnly BWS token' -AsSecureString
$envelope = Join-Path $env:TEMP 'ATAP-BWS-ReadOnly-bootstrap.cms'
$certificatePath = Join-Path $env:TEMP 'SvcProGet.cer'

New-BWSReadOnlyBootstrapEnvelope `
  -AccountName $accountName `
  -AccessToken $token `
  -RecipientCertificatePath $certificatePath `
  -OutputPath $envelope `
  -WhatIf
```

The public `.cer` must have document-encryption EKU and a simple name exactly matching the
approved account. The envelope contains no plaintext token and is bound to that account's
certificate. Never put a token in an argument, environment variable, transcript, log, or
evidence artifact.

#### 9.4.2 Execute the bounded bootstrap

After reviewing the dry run, create the CMS envelope and invoke the bounded one-shot
Password-logon scheduled task. The service logon credential identity must exactly match
`-AccountName`.

```powershell
$serviceLogonCredential = Get-Credential -UserName $accountName
$envelopeResult = New-BWSReadOnlyBootstrapEnvelope `
  -AccountName $accountName `
  -AccessToken $token `
  -RecipientCertificatePath $certificatePath `
  -OutputPath $envelope

$bootstrap = Invoke-BWSReadOnlyTokenBootstrap `
  -AccountName $accountName `
  -ServiceLogonCredential $serviceLogonCredential `
  -EnvelopePath $envelopeResult.EnvelopePath `
  -CertificateThumbprint $envelopeResult.CertificateThumbprint

Remove-Item -LiteralPath $envelopeResult.EnvelopePath -Force
$serviceLogonCredential = $null
$token = $null
```

The automation uses the fixed `\ATAP\` task path, waits for bounded completion, verifies the
canonical account-bound DPAPI ReadOnly file, and removes the temporary task. Re-running
without `-Force` returns the existing-state result without overwriting it; use `-Force` only
for an operator-reviewed repair. A failure stops and verifies task removal before deleting
the envelope; a cleanup failure is an operator gate, not permission to continue.

#### 9.4.3 Validate without exposing secret material

Run validation as the owning account in a fresh profile-enabled shell:

```powershell
$credential = Get-BWSAccessToken -TokenPurpose ReadOnly
if ($credential.UserName -ne 'BWS_ACCESS_TOKEN') {
  throw 'The canonical ReadOnly DPAPI slot did not return the expected credential shape.'
}
Get-SecretATAP -SecretName '<approved-CI-Shared-secret-name>' | Out-Null
```

Record only account, host, project, purpose, module version/path, operation ID, redacted
status, and the DPAPI file path/hash. Do not record the credential value, BWS output, CMS
contents, task XML, runtime environment, transcript, cache, or history. Repeat independently
for all three approved accounts and both hosts; DPAPI files and envelopes are never copied
between accounts or hosts.

### 9.5 Bootstrap exact Git trust for the BuildMaster service account

When a BuildMaster build agent runs as the BuildMaster service account
(`SvcBuildMaster` on `utat022`) against a worktree under
`C:\Dropbox\whertzing\GitHub\`, git refuses to operate on the directory
because it was created by a different user (the interactive developer
account that owns the Dropbox sync). Symptom:

```text
fatal: detected dubious ownership in repository at 'C:/Dropbox/whertzing/GitHub/...'
```

This breaks NBGV height computation, sourcelink commit-id resolution, and
every `Get-BuildContext` call that shells out to `git`. It typically
surfaces first during `dotnet restore` because of the
`<RestorePackagesWithLockFile>true</RestorePackagesWithLockFile>` block at
`Directory.Build.props:36`, which triggers an NBGV evaluation that needs
git.

Run as `SvcBuildMaster` itself, not as the interactive developer. Add only the resolved
repository and worktree paths that this identity is authorized to build. Task 13.5 owns the
idempotent ownership/trust automation; until that automation is deployed, review each exact
path before adding it.

```powershell
# Elevated pwsh running as SvcBuildMaster; repeat for each reviewed exact path.
$authorizedWorktree = 'C:/Dropbox/whertzing/GitHub/ATAP.Utilities'
git config --global --add safe.directory $authorizedWorktree
```

Verify:

```powershell
git config --global --get-all safe.directory
```

Critical notes:

1. **Run as `SvcBuildMaster`, not as your interactive login.** This entry
   lives in the running user's `~/.gitconfig`. Running it from your
   developer account writes to the wrong user's gitconfig and the dubious
   ownership error persists.
2. **Never trust the parent GitHub directory.** Parent-wide trust silently authorizes
   current and future repositories that were not reviewed.
3. **Wildcards are not supported or acceptable here.** Add each authorized repository or
   worktree as an exact canonical path, and remove obsolete entries during return cleanup.

A common way to obtain a `SvcBuildMaster` shell from an admin login:

```powershell
$bmPassword = Get-SecretATAP -SecretName "SvcBuildMaster.$($env:COMPUTERNAME.ToLowerInvariant())" -SecretField 'password'
$bmCred = New-Object System.Management.Automation.PSCredential(
  "$env:COMPUTERNAME\SvcBuildMaster",
  (ConvertTo-SecureString $bmPassword -AsPlainText -Force)
)
Start-Process pwsh -Credential $bmCred -ArgumentList '-NoExit', '-Command',
  'git config --global --add safe.directory C:/Dropbox/whertzing/GitHub/ATAP.Utilities; git config --global --get-all safe.directory'
```

Acceptance: the exact authorized paths appear in `safe.directory`, no parent-wide entry is
present, and a fresh BuildMaster build under `SvcBuildMaster` completes `dotnet restore` and
`Get-BuildContext` without a `dubious ownership` error.

### 9.6 Keep the config files under source control

Use the IAC repo copies of `ProGet.config` and `BuildMaster.config` and link them into
`C:\ProgramData\Inedo\SharedConfig` when that machine is the authoritative host.

### 9.7 Assign the Git raft to each BuildMaster application

When configuring each BuildMaster application to read plans/monitors/scripts from Git,
the raft is assigned in this UI location:

- **Application → Settings → Advanced → Artifact & Component Hosting**

In that dialog, choose the intended raft in the **Raft** dropdown and save the
application settings.

### 9.7.1 Issue the host's PowerShell code-signing certificate

BuildMaster signs PowerShell modules (`Set-PSModuleFileSignature`, selected by the application
variable `CodeSigningCertificateThumbprint`) with a **per-host, non-exportable** machine key. The
key never leaves the host, so a new host cannot receive a PFX from an existing one; it issues its
own leaf from the ATAP Foundation root CA. utat022 (2026-08-03, `3B5E16C0…`) and utat01
(2026-09-16, `D4C19B22…`) were both issued with exactly this command, documented in
`src/ATAP.Utilities.Security.PKI.PowerShell/Documentation/PKIForNewOrg.md`:

```powershell
# Elevated, on the host that will sign. Requires the synced PKI tree, OpenSSL, certreq, and the
# installed ATAP.Utilities.Security.PKI.PowerShell module. Resolves only the root passphrase SecretName.
$organizationName = 'ATAP Foundation'
$organizationToken = $organizationName -replace ' ', ''
$pkiRoot = Join-Path 'C:\Dropbox\Security\PKI' $organizationName

New-PkiWindowsCodeSigningCertificate `
  -OrganizationName $organizationName `
  -CARootPath (Join-Path $pkiRoot 'RootCA') `
  -CodeSigningRootPath (Join-Path $pkiRoot 'CodeSigning') `
  -CAPassphraseSecretName "PKI.RootCA.Passphrase.$organizationToken" `
  -PrivateKeyReader 'SvcBuildMaster' `
  -TrustedPublisherComputerName 'utat022', 'utat01'
```

What it does: RSA-3072 machine key (`Exportable=FALSE`, KeySpec Signature) via `certreq`, CA
signature (825 days), `certreq -accept` into `Cert:\LocalMachine\My`, read ACL on the key for
`PrivateKeyReader` only, canonical `CodeSigning\public\CodeSigning.crt` replaced with the prior one
archived under `CodeSigning\archive\<thumbprint>`, and the public certificate installed in
`LocalMachine\TrustedPublisher` on every listed host. Run it from the signing host, not over a
WinRM hop: the TrustedPublisher step remotes to the other hosts and a second hop has no credential.

Then, on this host's BuildMaster:

```powershell
Set-BuildMasterApplicationVariables -ApplicationName 'ATAP.Utilities-PowerShell' `
  -Variables @{ CodeSigningCertificateThumbprint = '<new SHA-1 thumbprint>' } `
  -BuildMasterBaseUrl 'https://<host>:50017' -BuildMasterAdminApiKeySecretName 'BuildMaster.Admin.API.Key.<host>'
```

Verify: sign a scratch module with `Set-PSModuleFileSignature -CertificateThumbprint <new>` and
confirm `Get-AuthenticodeSignature` reports `Valid` on **every** host (copy the file byte-exact;
re-encoding it produces `HashMismatch`).

Known failure on a Dropbox-synced PKI tree (seen 2026-09-16): OpenSSL can fail its final
`serial.new -> serial` rename with "Invalid argument" while Dropbox holds the file. The certificate
is already signed at that point (`RootCA\database\newcerts\<serial>.pem` and the issued
`CodeSigning\public\CodeSigning-windows-signature-<stamp>.crt` exist) and the key is pending in
`Cert:\LocalMachine\REQUEST`. Recover by finishing the three renames by copy (`index.txt`,
`serial`, `index.txt.attr`; keep `.old` copies), `certreq -accept <issued .crt>`, then rerun the
command with `-ResumeInstalledThumbprint <thumbprint>` to complete the ACL, canonical and
TrustedPublisher steps. Never run CA operations on two hosts at once.

Consumers that **pin** a signer thumbprint are approval boundaries, not configuration, and are not
updated by this step. A new host's signer must be admitted there by an explicit decision before that
host can produce release bundles:

- `Ace/AceOutpost.Windows/Deployment/Install-AceOutpostRelease.ps1` (`-ExpectedSignerThumbprint`
  ValidateSet, plus `-ExpectedRollbackSignerThumbprint` for a mixed-signer rollback),
  `New-AceOutpostReleaseBundle.ps1` (`Assert-AceOutpostBundlePolicy` release signer list) and
  `Ace/AceCommander/Deployment/Install-AceCommanderRelease.ps1` (owned-assembly signer list) — the
  utat022 (`3B5E…`) and utat01 (`D4C1…`) leaves were admitted 2026-09-16 (Ace `2861256`); each
  release is still bound to exactly one of them.
- `ATAP.Utilities/src/ATAP.Utilities.BuildTooling.BuildMaster/Plans/CSharpPackageAuthenticodeSigning.ps1`
  binds C# Authenticode private-key use to a **per-task approval record** (task id, source commit,
  package set, certificate, custodian, executor host). Signing C# packages from a new host needs a
  new approval task there, not a thumbprint edit.

### 9.8 Register the ProGet `powershellget-stable` feed and install ATAP modules

ProGet is now running with the `powershellget-stable` NuGetV2 feed provisioned. This
step registers that feed as a trusted PSRepository **before** PSGallery in the
repository priority list, then installs `ATAP.Utilities.PowerShell` and
`ATAP.Utilities.BuildTooling.PowerShell` globally (`-Scope AllUsers`).

> **Why ordering matters.** `Get-PSRepository` returns repositories in registration
> order and `Find-Module` (without `-Repository`) searches them in that order. If
> `PSGallery` appears before `powershellget-stable`, PowerShell will resolve the public
> registry first and may pick up a stale or wrong version. The step below ensures the
> internal feed is consulted first by re-registering PSGallery after `powershellget-stable`
> when necessary, or by always passing `-Repository powershellget-stable` explicitly.

Run from an **elevated** PowerShell 7 session. The script is already in the sprint
worktree.

```powershell
# Dot-source the function and invoke it
. 'C:\Dropbox\whertzing\GitHub\<active-ATAP.Utilities-worktree>\src\_AdminRequiresHoldingPen\ATAP.Utilities.PowerShell\public\Install-ATAPModulesFromProGet.ps1'

Install-ATAPModulesFromProGet
```

Expected output (module base paths confirm `-Scope AllUsers`):

```text
[HH:mm:ss][Install-ATAPModulesFromProGet] Feed URI: https://utat022:50000/nuget/powershellget-stable/
[HH:mm:ss][Install-ATAPModulesFromProGet] Feed 'powershellget-stable' is reachable at https://utat022:50000/nuget/powershellget-stable/
[HH:mm:ss][Install-ATAPModulesFromProGet] Installed 'ATAP.Utilities.PowerShell' v0.1.0 to 'C:\Program Files\PowerShell\Modules\ATAP.Utilities.Powershell\0.1.0'
[HH:mm:ss][Install-ATAPModulesFromProGet] Installed 'ATAP.Utilities.BuildTooling.PowerShell' v0.1.0 to 'C:\Program Files\PowerShell\Modules\ATAP.Utilities.BuildTooling.PowerShell\0.1.0'

ModuleName                             VersionInstalled InstallResult
----------                             ---------------- -------------
ATAP.Utilities.PowerShell              0.1.0            Installed
ATAP.Utilities.BuildTooling.PowerShell 0.1.0            Installed
```

Verify the `ModuleBase` column shows `C:\Program Files\PowerShell\Modules\...`, not a
per-user path. If it shows a per-user path, the shell was not elevated — uninstall the
per-user copy and re-run elevated.

If `powershellget-stable` appears after `PSGallery` in the repository list, the script
logs a warning but still succeeds because it passes `-Repository powershellget-stable`
explicitly. To fix the ordering permanently, unregister and re-register the repositories
so the internal feed is first:

```powershell
# Fix repository ordering: internal feed first, PSGallery second.
# Run elevated.
Unregister-PSRepository -Name PSGallery -ErrorAction SilentlyContinue
Unregister-PSRepository -Name powershellget-stable -ErrorAction SilentlyContinue

Register-PSRepository `
  -Name              'powershellget-stable' `
  -SourceLocation    'https://utat022:50000/nuget/powershellget-stable/' `
  -PublishLocation   'https://utat022:50000/nuget/powershellget-stable/' `
  -InstallationPolicy Trusted

Register-PSRepository `
  -Default `
  -InstallationPolicy Trusted

Get-PSRepository | Select-Object Name, SourceLocation, InstallationPolicy
```

After re-ordering, `Get-PSRepository` should list `powershellget-stable` first.

### 9.9 Register all ProGet PowerShell feeds for the current user

Step 9.8 registers only the `powershellget-stable` feed needed to install the ATAP modules.
Registering the **full** set of tiered feeds is a **one-time per Windows user profile per
machine** consumer setup step. Re-run it only when:

- setting up a new workstation or a new Windows user profile;
- changing the ProGet host, port, or feed names;
- repairing a profile where PowerShellGet/PSResourceGet repository state was reset.

.NET/NuGet feed sources are normally checked into repo-level `NuGet.Config` files, but
PowerShell module installation keeps repository registrations in the current user's
package-provider state. Register both PowerShell repository stores so either
`Install-Module` (PowerShellGet v2) or `Install-PSResource`
(Microsoft.PowerShell.PSResourceGet) can consume the same ProGet feeds.

Run in a normal PowerShell 7 session for the user who will install modules:

> **Protocol note.** ProGet serves **HTTPS only** on `utat022:50000`; a plain `http://`
> request fails rather than redirecting. The certificate's SAN covers only `utat022`, so
> `localhost` is not a usable host name over TLS. Prefer driving these URIs from host
> settings (`$settings['ProGetFeedPowerShellStableUri']` and siblings) rather than the
> literals below. See
> [Feed-Protocol-HTTP-to-HTTPS-Migration.md](Feed-Protocol-HTTP-to-HTTPS-Migration.md).

```powershell
$feeds = @(
  @{ Name = 'powershellget-experimental'; Uri = 'https://utat022:50000/nuget/powershellget-experimental/' },
  @{ Name = 'powershellget-development';  Uri = 'https://utat022:50000/nuget/powershellget-development/' },
  @{ Name = 'powershellget-integration';  Uri = 'https://utat022:50000/nuget/powershellget-integration/' },
  @{ Name = 'powershellget-qa';           Uri = 'https://utat022:50000/nuget/powershellget-qa/' },
  @{ Name = 'powershellget-stable';       Uri = 'https://utat022:50000/nuget/powershellget-stable/' }
)

foreach ($feed in $feeds) {
  $repo = Get-PSRepository -Name $feed.Name -ErrorAction SilentlyContinue
  if ($null -eq $repo) {
    Register-PSRepository `
      -Name $feed.Name `
      -SourceLocation $feed.Uri `
      -PublishLocation $feed.Uri `
      -InstallationPolicy Trusted
  }
  else {
    Set-PSRepository `
      -Name $feed.Name `
      -SourceLocation $feed.Uri `
      -PublishLocation $feed.Uri `
      -InstallationPolicy Trusted
  }

  $resourceUri = "$($feed.Uri.TrimEnd('/'))/v2"
  $resourceRepo = Get-PSResourceRepository -Name $feed.Name -ErrorAction SilentlyContinue
  if ($null -eq $resourceRepo) {
    Register-PSResourceRepository -Name $feed.Name -Uri $resourceUri -Trusted
  }
  else {
    Set-PSResourceRepository -Name $feed.Name -Uri $resourceUri -Trusted
  }
}
```

Verify:

```powershell
Get-PSRepository |
  Where-Object Name -like 'powershellget-*' |
  Sort-Object Name |
  Select-Object Name, SourceLocation, InstallationPolicy

Get-PSResourceRepository |
  Where-Object Name -like 'powershellget-*' |
  Sort-Object Name |
  Select-Object Name, Uri, Trusted
```

Expected PowerShell feeds: `powershellget-experimental`, `powershellget-development`,
`powershellget-integration`, `powershellget-qa`, `powershellget-stable`.

The matching NuGet package feeds for .NET restore (`nuget-experimental`,
`nuget-development`, `nuget-integration`, `nuget-qa`, `nuget-stable`) should already appear
in the repo `NuGet.Config` files. Confirm from a repo root with:

```powershell
dotnet nuget list source
```

Two further families are registered as dotnet sources: the universal `releasebundle-*`
feeds (top tier is `production`, not `stable`) and the `database-*` feeds used by the
database-package pipeline. All must be `https://utat022:50000`. Confirm nothing remains on
plain HTTP across all four registration surfaces:

```powershell
Get-PSRepository         | Where-Object SourceLocation -like 'http://*'
Get-PSResourceRepository | Where-Object Uri            -like 'http://*'
dotnet nuget list source | Select-String 'http://'
```

All three must return nothing. Note that `Get-PSRepository` (PowerShellGet v2) and
`Get-PSResourceRepository` (PSResourceGet) are **separate stores** — migrating one leaves
the other broken.

### 9.10 Configure SystemParityMonitor on Windows 10 and Windows 11

Parity monitoring is a host-pair service, not merely a module import. The complete
installation, registration, first-run, rollback, and troubleshooting procedure is
intended to ship with the module at:

```text
$moduleRoot\Documentation\InstallationAndTroubleshooting.md
```

Version `0.1.8` is the deployed token-free baseline. The canonical source copy under
`src\ATAP.Utilities.SystemParityMonitor.PowerShell\Documentation` also describes
approved next-release package-path, coverage, and alert behavior; do not mistake those
source-only sections for installed behavior.

An administrator must complete this checklist on each participating host:

1. Install the exact promoted `ATAP.Utilities.SystemParityMonitor.PowerShell` version
   for AllUsers. Resolve `$moduleRoot` below
   `C:\Program Files\PowerShell\Modules\ATAP.Utilities.SystemParityMonitor.PowerShell`.
2. Verify the installed package contains its `scripts\` and `Documentation\` folders.
   A package missing either folder is not deployment-complete. The live `0.1.1`
   installation required a temporary manual `scripts\` copy on both hosts; SC-0264
   owns the reproducible package fix, and source documentation remains authoritative
   until a corrected immutable version ships.
3. Create and enable the non-administrative `SvcParityAudit` account. Do not grant
   local Administrator membership to work around scheduled-task failures.
4. Create and ACL `C:\ProgramData\ATAP\ParityState`, its SMB share, journals,
   acknowledgements, snapshots, whitelist, and task-results folders as specified by
   the parity runbook.
5. Create the `\ATAP` Task Scheduler folder.
6. Grant the host-local `SvcAnsibleAdmin` account only `TASK_CHANGE` on the existing
   `\ATAP\ATAP-ParityAudit` task. This is a native Task Scheduler DACL allow ACE
   with access mask `0x2`; it is not an NTFS grant, a `\ATAP` folder grant, or a
   grant on any other task. It allows the constrained elevation broker to replace the
   approved task action, but does not grant task run, delete, security-descriptor, or
   owner-management rights. Preserve all existing task ACEs.
7. Grant `SvcParityAudit` `SeBatchLogonRight` while preserving every existing right
   holder. Confirm neither the account nor one of its governing policies assigns
   `SeDenyBatchLogonRight`. The guarded `secedit` pattern in §9.4.6.5 applies; add
   `SvcParityAudit` to the SID list.
8. Confirm `SvcParityAudit` has no BWS token, Bitwarden credential directory,
   `bws` dependency, or `BW_SESSION`. The deployed 0.1.8 wrapper records
   `SecretAccessRequired = false`.
9. Register `AuditAndCompare` on the primary host with Password logon when peer SMB
   access needs reusable credentials. Register `AuditOnly` on the peer with S4U and a
   limited run level. When the elevated administrator and S4U run-as identities differ,
   supply the run-as credential during registration; Task Scheduler uses it to
   authorize registration while preserving S4U/no stored password in the task.
10. Run the peer audit, primary audit, and primary comparison in that order; require
    successful task-result JSON, fresh snapshots, a drift report, and no secret values
    in evidence.
11. Do not start the clean-month clock until SQL and package collection is trustworthy
    on both hosts. Then run Daily for one verified clean month before re-registering as
    BiWeekly; the earlier blind period does not count.

The required but not-yet-granted least-privilege baseline is: Chocolatey machine-path
read/execute; SQL `VIEW ANY DEFINITION` and `VIEW SERVER STATE`; an `msdb` user in
`SQLAgentReaderRole`; NTFS read on `C:\LocalDBs` instance paths; and WMI/CIM read on
`root\cimv2`. It explicitly excludes Administrator, SQL `sysadmin`, write, `ALTER`,
job-control, WMI-method, and peer-share-write authority. Each grant is a separate
security-approved host change, not an action authorized by this checklist.

Next-release source accepts identity-explicit `PipPath`, `NpmPrefix`, and
`NuGetToolPath` values. Missing configuration remains visible as package-manager status;
the collector never substitutes the `SvcParityAudit` profile. Missing or thin SQL and
package categories create diagnostic coverage findings and fail the audit. Installed
ATAP PowerShell module versions remain outside parity scope; verify them separately.

Approved D-6 next-release source writes Windows Application event `12380`/`12381` on
the second consecutive audit/compare failure and warning `12382` immediately for stale
or missing/thin comparison coverage. Host event-source registration and SEQ forwarding
are not verified or deployed, so no human-notification claim is valid yet.

Windows 10 can require the inbox `ScheduledTasks` manifest to be imported by full path
from Windows PowerShell 5.1. The observed `utat01` endpoint omitted
`C:\Windows\System32\WindowsPowerShell\v1.0\Modules` from `PSModulePath`, which also
prevented normal autoload of `Microsoft.PowerShell.Utility` and `PowerShellGet`. Use
WinRM with `-ConfigurationName Microsoft.PowerShell` and absolute manifest paths for
the current recovery. SC-0266 tracks restoring a complete `PSModulePath` and adding a
PowerShell 7 (`pwsh`) endpoint; WinRM profile loading is separate work. Windows 11
normally exposes the cmdlets directly. The module runbook records the exact
compatibility checks and these live findings:

#### Add a new host to existing clients' TrustedHosts

For a workgroup host, add the new host name to the WinRM client `TrustedHosts` list on
every existing management host before using Negotiate authentication. Run the following
in an elevated PowerShell session on each existing host. It preserves all existing entries,
does not add duplicates, and intentionally does not use the insecure wildcard (`*`).

```powershell
$newHost = 'ncat040'
$trustedHostsPath = 'WSMan:\localhost\Client\TrustedHosts'
$oldValue = (Get-Item -Path $trustedHostsPath).Value
$trustedHosts = @(
  $oldValue -split ',' |
    ForEach-Object { $_.Trim() } |
    Where-Object { $_ }
)

if ($trustedHosts -notcontains $newHost) {
  $newValue = @($trustedHosts + $newHost) -join ','
  Set-Item -Path $trustedHostsPath -Value $newValue -Force
}

(Get-Item -Path $trustedHostsPath).Value
```

When this changes `utat022`, record the corresponding `utat01` work in the parity
journal. Do not record passwords or any other secret values.

```powershell
Add-ParityChangeEntry `
  -Category 'Other' `
  -Item 'WinRM Client TrustedHosts' `
  -OldValue '<previous TrustedHosts value>' `
  -NewValue '<updated TrustedHosts value>' `
  -PeerHostName 'utat01' `
  -PeerActionKind Command `
  -PeerAction "Add 'ncat040' to WSMan:\localhost\Client\TrustedHosts, preserving existing entries." `
  -Reason 'Enable authenticated WinRM management of the new ncat040 host.'
```

- the registration script must be dot-sourced before calling
  `Register-ParityScheduledTasks`; invoking the file with `&` intentionally performs no
  registration;
- `Get-Module -ListAvailable` in Windows PowerShell 5.1 may not enumerate a module
  whose manifest requires PowerShell 7, so discover `$moduleRoot` from the installed
  filesystem path;
- a PSFramework success message after `Register-ScheduledTask` reports an error is not
  proof; verify with `Get-ScheduledTask` and force registration errors to stop;
- version `0.1.1` fixed the historical Highest-run-level and false-success-log defects,
  but its S4U branch still omits the different run-as account's registration
  credential. `LOGON32_LOGON_BATCH` proved the account right is effective; COM and
  cmdlet registration without a credential returned `0x80070005`, while credential-
  backed COM registration succeeded and saved S4U (`2`) with Limited run level (`0`);
- do not infer that a batch right is absent merely because `secedit` exports the local
  account by name rather than literal SID; use an actual batch-logon test;
- `Find-Module` and `Install-Module` can resolve the stable NuGet v2 feed even when
  `Save-PSResource` returns 404 against its `FindPackagesById` request. Treat that as a
  promoted-test-runner/feed-protocol defect, not proof that the package is absent.

### 9.10a Verify Inedo service reachability by hostname (IPv4 and IPv6)

Run this on every host that runs or calls BuildMaster/ProGet, including `utat022`.

BuildMaster and ProGet already bind **all** IPv4 and IPv6 addresses — their
`Urls="http://*:PORT/"` configuration is correct and must not be changed. The failure this
step catches is a _host networking_ problem: if the machine advertises global IPv6
addresses that are not actually routable, clients resolving the hostname try those first
and hang, producing 30-second timeouts that look like a broken service.

```powershell
# 1. Confirm BOTH families are listening. -p tcp prints ONLY the IPv4 table, so a service
#    can look "IPv4-only" when it is not. Always check tcpv6 as well.
netstat -ano -p tcp   | Select-String ':50017|:50000'
netstat -ano -p tcpv6 | Select-String ':50017|:50000'   # expect [::]:50017 and [::]:50000

# 2. Connect to every address the hostname resolves to. Any TIMEOUT row is the defect.
$addrs = [System.Net.Dns]::GetHostAddresses($env:COMPUTERNAME)
foreach ($a in $addrs) {
  $ip = $a.IPAddressToString
  $c  = [System.Net.Sockets.TcpClient]::new()
  try {
    $ok = $c.ConnectAsync($ip, 50017).Wait(4000)
    '{0,-46} {1}' -f $ip, $(if ($ok) { 'CONNECT' } else { 'TIMEOUT' })
  } catch { '{0,-46} FAILED' -f $ip } finally { $c.Dispose() }
}

# 3. If a global IPv6 address timed out, test whether it works at all:
ping -6 -n 2 <that-address>        # "General failure" => the address is dead, not the port
```

If global IPv6 addresses are dead, fix the host networking — do **not** edit
`BuildMaster.config`, `ProGet.config`, or `ServicePlacementMap`:

- Preferred: fix router/ISP DHCPv6 so the advertised prefix is routable, then re-test.
- If IPv6 is not used on this network, disable IPv6 on the adapter, or prefer IPv4 in
  address selection (elevated):

  ```powershell
  netsh interface ipv6 set prefixpolicy ::ffff:0:0/96 60 4
  ```

- There is no `localhost` interim. ProGet and BuildMaster serve HTTPS only, and their
  certificates name the host, so `https://localhost` and `https://127.0.0.1` fail
  certificate validation and plain `http://` is refused. Until the IPv6 fix lands, use
  the IPv4-preference step above and keep calling `https://<host>:50017/`.

> **Do not change `ServicePlacementMap['BuildMaster']` to `localhost`.** The BuildMaster
> base URL is derived from it, and so is the host-suffixed admin SecretName
> (`BuildMaster.Admin.API.Key.<service-host>`). Repointing the map silently rewrites the
> SecretName to one that does not exist in Bitwarden, turning a slow timeout into a hard
> credential failure.

Record the outcome with `Add-ParityChangeEntry` so the peer host shows a declared change
rather than undeclared drift.

### 9.10b Deploy the organization hosts file (name resolution)

Every managed host resolves the organization's static host names (`utat022`, `utat01`,
`ncat040`, printers, IoT devices, and so on) from a shared `hosts` file rather than from
DNS. The canonical source is a single template that is deployed to each computer.

**Canonical sources — do not hand-invent host names or IPs:**

- **Host names and IP assignments** come from the organization's canonical compute
  inventory (the `ansibleInventory` compute-inventory model). The concept is documented in
  [NewOrganizationSetup.md](NewOrganizationSetup.md) Appendix A ("The organization's hosts
  file (IP connectivity) is part of the package"); the machine-readable data lives in
  `ATAP.IAC` (`ansible/inventory` and the host-settings fragments). Router DHCP reservations
  must agree with these assignments before a name is added.
- **The hosts-file contents** are the ATAP.IAC template
  `Windows/NetworkResources/Hosts IP addresess.txt`. Per `ATAP.IAC/ReadMe.md` and
  `IAC-Windows-Scripts-Migration.md`, this is the static hosts-file template for Ansible
  deployment. Edit host entries **there**, never directly in a workstation's live file as
  the primary change — the live file is a deployment target, not the source of truth.

**Deploy the template to this workstation** (elevated; the target is a protected system
file):

```powershell
# Source: the canonical ATAP.IAC template (adjust the repo root to the active worktree).
$src = Join-Path $env:USERPROFILE 'Dropbox\whertzing\GitHub\ATAP.IAC\Windows\NetworkResources\Hosts IP addresess.txt'
$dst = Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'

# Back up the current file first, then deploy the template verbatim.
Copy-Item -LiteralPath $dst -Destination "$dst.bak-$(Get-Date -Format yyyyMMddHHmmss)" -Force
Copy-Item -LiteralPath $src -Destination $dst -Force

# Flush the resolver cache so new entries take effect immediately.
Clear-DnsClientCache
```

Under the Ansible deployment model this copy is performed by the provisioning play rather
than by hand; the manual copy above is the fallback for a host not yet (or not currently)
driven by Ansible. Either way the template is the source, so a manual edit to a live
`hosts` file must be mirrored back into `Hosts IP addresess.txt` (and, ultimately, the
compute inventory) or it will be overwritten on the next deployment.

### 9.11 Junction AI agent memory to the Dropbox store

AI agent memory for the ATAP repositories is stored under Dropbox, outside every git
repository, so it survives sprint end and is available on every host:

```text
C:\Dropbox\whertzing\ATAP\AIAgentMemory\<RepoName>\
```

Claude Code does not read that path directly. It resolves memory under
`%USERPROFILE%\.claude\projects\<slug>\memory`, where `<slug>` is the repository path with
the drive letter lowercased and `:` `\` `_` `.` replaced by `-`. Each host therefore needs
**NTFS junctions** from the expected slug paths to the Dropbox store. Junctions are
host-local and do not sync, so this step is required on every new computer even though the
memory content arrives via Dropbox.

Two junctions are needed per repository, because Claude Code and the checkpoint tooling
resolve different slugs:

- **Main-repo slug** — Claude Code derives it from `git rev-parse --git-common-dir`, so for
  a worktree it resolves to the _main_ repository. This is where Claude Code reads and
  writes memory, which is why memory is shared across all worktrees of a repo.
- **Sprint-worktree slug** — `Save-SprintWorkSession` derives its path from the transcript
  slug, which _is_ the worktree. This is where `/checkpoint` looks for memory to archive.

```powershell
# Directory junctions do NOT require elevation.
$projects = Join-Path $env:USERPROFILE '.claude\projects'
$target   = 'C:\Dropbox\whertzing\ATAP\AIAgentMemory\ATAP.Utilities'
New-Item -ItemType Directory -Path $target -Force | Out-Null

# Repeat for each repo and active sprint worktree. Replace the symbolic
# worktree path with the current sprint path; never pin a sprint number here.
$repositoryPaths = @(
  'C:\Dropbox\whertzing\GitHub\ATAP.Utilities'
  'C:\Dropbox\whertzing\GitHub\<active-ATAP.Utilities-worktree>'
)
$slugs = $repositoryPaths | ForEach-Object {
  $_ -replace '[:\\_.]', '-'
}

foreach ($slug in $slugs) {
  $projDir = Join-Path $projects $slug
  New-Item -ItemType Directory -Path $projDir -Force | Out-Null
  $mem = Join-Path $projDir 'memory'
  if (Test-Path $mem) {
    if ((Get-Item $mem).LinkType) { Remove-Item -LiteralPath $mem -Force }
    else { throw "Refusing to clobber real directory: $mem" }
  }
  New-Item -ItemType Junction -Path $mem -Target $target | Out-Null
}

# Verify: both must report LinkType 'Junction' and the same target.
foreach ($slug in $slugs) {
  Get-Item (Join-Path $projects "$slug\memory") | Select-Object FullName, LinkType, Target
}
```

Verify end to end by running `/checkpoint` and confirming the roster entry reports
`MemorySnapshotCreated: true` with a non-zero `MemoryFileCount`.

Two things to know:

- **The worktree-slug junction is sprint-scoped**, but from SprintLifecycle `0.1.10`
  onward it is created automatically: `Set-SprintBoundaryContext -Boundary Start`
  provisions it for every worktree, and both `New-SprintStage1` and `New-SprintStage2`
  delegate to that function, so `_Planning` and every downstream repo are covered. The
  manual commands above are for **first-time host setup** and for repairing a worktree
  created before that version. If `DropboxBasePathConfigRootKey` is unresolvable the
  automatic step skips rather than guessing a path, and records the reason in the
  per-worktree result as `MemoryJunctionError`; a memory-junction failure never aborts
  sprint provisioning. Check `MemoryJunctionCreated` and `MemoryStorePath` on the
  `Set-SprintBoundaryContext` result to confirm.
- A missing junction fails silently — `Save-SprintWorkSession` reports
  `MemorySnapshotCreated: false` with reason "Memory directory not found" and still exits
  successfully, so checkpoints look healthy while archiving zero memory files.
- **Dropbox sync can produce conflicted copies** if two hosts write memory concurrently.
  An agent would read a `... (conflicted copy).md` file as an additional memory. This is
  accepted deliberately because the files are small and rarely written, but it is worth
  checking when memory content looks duplicated. Memory also propagates only as fast as
  Dropbox syncs, so a memory written on one host is not instantly visible on another.

These junctions are host-local configuration in scope for SystemParityMonitor; journal
their creation with `Add-ParityChangeEntry` so the peer host records a declared change
rather than undeclared drift.

## Step 9a: Provision the Elevated Install Broker

Agents and build tooling run unelevated, but an AllUsers module install writes under
`Program Files` and needs administrator rights. The elevated install broker performs those
installs on their behalf with no UAC interaction, so agents never issue a blind
`Start-Process -Verb RunAs` retry loop. Without it, `build-deploy-module` cannot complete
its final install step.

Prerequisites: the `SvcAnsibleAdmin` account and its Bitwarden secret from Step 5, and the
ProGet feeds from Step 9.

**Bootstrap order matters.** The broker is what installs modules AllUsers, so it must be
provisioned _before_ the module-install machinery works. Run the provisioning function from
the **git clone**, not from an installed module:

```powershell
# ELEVATED pwsh. Adjust the clone path to the worktree you synced in Step 3.
$proGetModule = 'C:\Dropbox\whertzing\GitHub\ATAP.Utilities\src\ATAP.Utilities.BuildTooling.ProGet.PowerShell'
Import-Module "$proGetModule\ATAP.Utilities.BuildTooling.ProGet.PowerShell.psd1" -Force -DisableNameChecking

Register-ElevationBrokerTask -Verbose
```

`Register-ElevationBrokerTask` is idempotent and does all of the following:

- creates `C:\ProgramData\ATAP\ElevationBroker` with its `bin`, `requests`, `results`,
  `transcripts`, and `work` subfolders;
- copies the broker payload and the config template out of the module's
  `Resources\ElevationBroker`, never overwriting an existing `config.json` unless
  `-ForcePayload` is passed, because that file is the broker's trust anchor;
- applies a restrictive, non-inherited ACL to `requests\`. The broker **refuses to run**
  when `Everyone`, `Authenticated Users`, or `Users` can write there, since that would let
  any local account reach an administrator context;
- exports any existing task registration before replacing it;
- registers the `\ATAP-Broker\ATAP-ElevatedInstallBroker` scheduled task to run as
  `SvcAnsibleAdmin` with highest privileges, reading the password through `Get-SecretATAP`.

Then grant the requester the right to start the task on demand. Corpus capture on UTAT022
uses the non-administrator service identity explicitly:

```powershell
Grant-ElevationBrokerStartRights `
  -Principal 'UTAT022\SvcAceOutpost' `
  -TaskPath '\ATAP-Broker\' `
  -Confirm:$false
```

This step is **required**, not optional. The task has no repeating timer: it is started on
demand the moment a request is staged. Without start rights every request returns
`broker-unreachable`. The grant confers read + execute only, so the grantee can ask the
broker to drain its queue but cannot alter what the task runs.

Verify the whole path end to end from a **normal, non-elevated** shell — an elevated shell
would succeed through the `Administrators` ACE and prove nothing:

```powershell
$s = New-Object -ComObject Schedule.Service
$s.Connect()
$t = $s.GetFolder('\ATAP-Broker').GetTask('ATAP-ElevatedInstallBroker')
$t.Run($null)
Start-Sleep -Seconds 5
"result=$($t.LastTaskResult) lastrun=$($t.LastRunTime)"
```

Expect `result=0` and a current timestamp. Access denied means the grant did not target the
account that actually runs the build tooling.

### Step 9a.0: Register this host's stable feed for the broker account

**Host-specific.** Do this on every host that runs the broker, once the broker task exists.
Each host registers its **own** stable feed: `https://<host>:50000/nuget/powershellget-stable/`.
For example, UTAT022 uses `https://utat022:50000/...` and UTAT01 uses `https://utat01:50000/...`.

PowerShellGet repository registrations belong to each user profile. The broker runs as
`SvcAnsibleAdmin`, so a `powershellget-stable` registration made by your own account is
invisible to it. Without this step, `Install-ATAPModuleAllUsers` finds no registered name.
It then registers and removes an `ATAP-Temp-Feed-Install-<guid>` repository on every
install. The download still comes from the request's `FeedUrl`. Registering the name once
removes that per-install side effect.

The registration writes only to the broker account's own `LOCALAPPDATA`, so it needs **no
elevation**. Run it from a normal shell, as the broker account, through secondary logon. The
password comes from `Get-SecretATAP` and is never printed:

```powershell
# NORMAL (non-elevated) pwsh, on the host being set up.
$h = $env:COMPUTERNAME.ToLower()
$feed = "https://$h`:50000/nuget/powershellget-stable/"
$pw = Get-SecretATAP -SecretName "SvcAnsibleAdmin.$h"
$cred = [pscredential]::new("$env:COMPUTERNAME\SvcAnsibleAdmin", (ConvertTo-SecureString $pw -AsPlainText -Force))
$pw = $null
$child = @"
# Fail closed unless this is the broker account's own environment (see -UseNewEnvironment below).
`$real = [Environment]::GetFolderPath('LocalApplicationData')
if (`$env:USERNAME -ne 'SvcAnsibleAdmin' -or `$env:LOCALAPPDATA -ne `$real) { throw "ENVIRONMENT MISMATCH: `$env:LOCALAPPDATA vs `$real" }
Import-Module PowerShellGet -MinimumVersion 2.2.5 -ErrorAction Stop
`$r = Get-PSRepository -Name powershellget-stable -ErrorAction SilentlyContinue
if (`$r -and `$r.SourceLocation.TrimEnd('/') -ne '$feed'.TrimEnd('/')) { throw "CONFLICT: `$(`$r.SourceLocation)" }
if (-not `$r) { Register-PSRepository -Name powershellget-stable -SourceLocation '$feed' -PublishLocation '$feed' -InstallationPolicy Trusted }
Get-PSRepository | Format-Table Name, SourceLocation, InstallationPolicy -AutoSize
'CHILD-COMPLETE'
"@
# Secondary logon caps the command line at 1024 characters, so -EncodedCommand is too long.
# Stage the child where the broker account can read it, run it with -File, then remove it.
# Staging happens inside the try, so the finally removes the folder on any error or Ctrl+C.
$stage = Join-Path $env:ProgramData ("ATAP-BrokerStableRepo-{0}" -f [guid]::NewGuid().ToString('N'))
$out = Join-Path $env:TEMP 'broker-stable-repo.out.txt'
try {
  New-Item -ItemType Directory -Path $stage | Out-Null
  Set-Content -LiteralPath "$stage\child.ps1" -Value $child -Encoding UTF8
  Start-Process pwsh.exe -Credential $cred -LoadUserProfile -UseNewEnvironment -WorkingDirectory $env:SystemRoot `
    -ArgumentList '-NoLogo', '-NonInteractive', '-File', "`"$stage\child.ps1`"" `
    -RedirectStandardOutput $out -RedirectStandardError "$out.err" -Wait
} finally { $cred = $null; Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue }
Get-Content $out, "$out.err"
# Success means the LAST stdout line is CHILD-COMPLETE.
if ((Get-Content $out | Select-Object -Last 1).Trim() -ne 'CHILD-COMPLETE') { throw 'Child did not complete; read the output above.' }
```

A command line that is too long fails with "The parameter is incorrect".

**Judge success by the `CHILD-COMPLETE` line, not by the exit code.** A non-elevated caller
usually cannot open a handle to a process owned by another account, so the child's
`ExitCode` reads as empty. This was seen on UTAT01 on 2026-11-18. The child prints
`CHILD-COMPLETE` last, and only when every step before it succeeded.

**Leftover staging folders.** If the shell window or process is killed outright, the
`finally` block never runs and a `C:\ProgramData\ATAP-BrokerStableRepo-*` folder is left
behind. It holds only `child.ps1`, with no secret in it, and can be deleted.

**`-UseNewEnvironment` is mandatory.** Without it, `Start-Process -Credential` passes the
caller's environment block to the child: `USERPROFILE`, `LOCALAPPDATA` and `USERNAME` still
name the calling user. PowerShellGet then reads and writes the **caller's**
`PSRepositories.xml` while running as `SvcAnsibleAdmin`. It reports the caller's
registrations as if they were the broker's, and a registration would land in the wrong
store. This was seen on UTAT022 on 2026-11-18. The guard at the top of the child refuses to
run in that state.

- **Idempotent:** it does nothing when the name is already registered with this host's URL.
- **Fails closed:** it changes nothing when the name points somewhere else.
- **Do not set `ScriptPublishLocation`.** The broker never publishes, and a cleartext `http` value has no place there.
- **Verify** with a read-back of `C:\Users\SvcAnsibleAdmin\AppData\Local\Microsoft\Windows\PowerShell\PowerShellGet\PSRepositories.xml`:
  - `powershellget-stable` must be present.
  - No `ATAP-Temp-Feed-Install-*` entries may remain.
  - A normal account may get Access denied on that file (seen on UTAT01). If it does, the child's own `Get-PSRepository` output is the proof. Do not rerun elevated just to read it.
- **Proof on the next real broker install:** the installer's JSON record under `C:\ProgramData\ATAP\ElevationBroker\_generated\deploy\` must show `TempRepositoryName: null`.
- **If secondary logon is refused** (for example, the account is denied local logon), run the same child command at the console from `runas /user:<HOST>\SvcAnsibleAdmin pwsh` instead.
- Do not add a broker installer entry for this.

### Step 9a.1: Activate hash-pinned corpus sealing

Do this only after ProGet module 0.1.22 and SprintLifecycle module 0.1.37 are installed at
AllUsers scope and verified under `C:\Program Files\PowerShell\Modules`. Use an approved
non-interactive administrative channel. Never depend on UAC, `Start-Process -Verb RunAs`,
certificate-store UI, or any console prompt; an operator may not be present. PowerShell
remoting must explicitly select `-ConfigurationName 'PowerShell.7'`.

Import the exact installed ProGet 0.1.22 manifest, then replace the admin-owned broker
payload/config and restore the service start grant in this order:

```powershell
$proGetManifest = 'C:\Program Files\PowerShell\Modules\ATAP.Utilities.BuildTooling.ProGet.PowerShell\0.1.22\ATAP.Utilities.BuildTooling.ProGet.PowerShell.psd1'
$sprintLifecycleManifest = 'C:\Program Files\PowerShell\Modules\ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell\0.1.37\ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell.psd1'

foreach ($manifest in $proGetManifest, $sprintLifecycleManifest) {
  if (-not (Test-Path -LiteralPath $manifest -PathType Leaf)) {
    throw "Required trusted module manifest is missing: $manifest"
  }
}

Import-Module -FullyQualifiedName $proGetManifest -Force -ErrorAction Stop
Register-ElevationBrokerTask `
  -RequesterPrincipal 'UTAT022\SvcAceOutpost' `
  -TaskPath '\ATAP-Broker\' `
  -ForcePayload `
  -Confirm:$false
Grant-ElevationBrokerStartRights `
  -Principal 'UTAT022\SvcAceOutpost' `
  -TaskPath '\ATAP-Broker\' `
  -Confirm:$false
```

Registration overwrites the trust anchor only because `-ForcePayload` is explicit, and it
also replaces the task DACL. Therefore the `SvcAceOutpost` start-rights grant must always
follow registration. The grant is task read/execute only; it does not make the service an
administrator or give it direct corpus ACL authority. Validate one request from the normal,
non-elevated service context and require both a `succeeded` result and its broker transcript
before enabling unattended capture.

Notes and gotchas:

- The task deliberately has **no repeating time trigger**. An earlier one-minute timer fired
  roughly 4,644 times to service 4 real requests and measurably contributed to CPU
  saturation. `BootTrigger` remains as the catch-up drain for requests staged while the
  broker could not run.
- `MultipleInstancesPolicy` must stay `Queue`. Under `-Once` the broker enumerates the
  requests folder exactly once, so `IgnoreNew` would silently strand a request staged while
  another instance was running.
- The client starts the task through the `Schedule.Service` COM API rather than
  `Start-ScheduledTask`, because the `ScheduledTasks` module is not present under
  PowerShell 7 on these hosts.

The broker is host-local configuration in scope for SystemParityMonitor; journal its
provisioning with `Add-ParityChangeEntry` so the peer host records a declared change rather
than undeclared drift. See `Runbook-ElevationBroker-PeerHost.md` for the peer-host steps.

## Step 9b: Prepare the Ace Outpost data folder and host file

**Release 1: UTAT022 only (R28).** Do this after `SvcAceOutpost` exists (Step 5) and before you start the Ace Outpost release that opens the host file. The full installer instructions are in the Ace repository, `AceOutpost.Windows\INSTALLER-README.md`.

All SQLite files of the service live under `C:\ProgramData\ATAP\AceOutpostService\data\` (decision R32):

| Folder | Holds | Release 1 |
| --- | --- | --- |
| `data\host\` | The core host file `AceOutpost.Host.sqlite` | Created by hand |
| `data\host\users\` | Per-user files | Not created |
| `data\BoltOns\<ProductCode>\` | A BoltOn's host file | Created with the BoltOn |
| `data\BoltOns\<ProductCode>\users\` | A BoltOn's per-user files | Not created |

**`SvcAceOutpost` needs modify on `data\`.** A new folder under the service root inherits only read and execute for the service account. With that alone the service can open the host file but cannot write it: not its `DeviceIdentity` row, and not SQLite's `-journal`, `-wal` and `-shm` sidecar files, which SQLite creates in the same folder as the database. Give `data\` the same explicit grant `state\`, `logs\` and `work\` already have. This was found and fixed on UTAT022 on 2026-11-18.

1. In an **elevated** PowerShell 7 window, create the folder and set the grant:

   ```powershell
   $data = 'C:\ProgramData\ATAP\AceOutpostService\data'
   New-Item -ItemType Directory -Path "$data\host" -Force | Out-Null
   icacls $data /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' "$env:COMPUTERNAME\SvcAceOutpost:(OI)(CI)M"
   ```

2. Read back. `data\` must show inheritance off and exactly three explicit allow rules: SYSTEM full control, Administrators full control and `SvcAceOutpost` modify. `data\host\` must show the same three, inherited, and nothing else:

   ```powershell
   foreach ($p in $data, "$data\host") {
     $a = Get-Acl -LiteralPath $p
     "$p protected=$($a.AreAccessRulesProtected)"
     $a.Access | ForEach-Object { "  $($_.IdentityReference) $($_.FileSystemRights) $($_.AccessControlType) inherited=$($_.IsInherited)" }
   }
   ```

3. Initialize the host file once, by hand (decision R37). The service never creates it. In the Ace sprint worktree, run `_generated\Sprint0017\AO9-HostFile\Initialize-AceOutpostHostFile.ps1`:
   - It refuses to run if the file or any sidecar already exists.
   - It requires the WinGet `sqlite3` 3.54.1 and checks both setup scripts against their reviewed hashes.
   - It runs `0001-HostFile-Tables.sql` and `0002-HostFile-Seed.sql` and reads the result back.
   - It writes a receipt.

   Never copy, open or edit the file by hand afterwards.

4. Journal the change with `Add-ParityChangeEntry`. The folder and its grant are host-local configuration, so the peer host should record a declared change rather than undeclared drift.

- Never put a SQLite file of the service in a Dropbox folder, a repository worktree or a network share.
- If the service account cannot write the folder, the service stops at start-up with log event `HostFileRejected` (id 15203). It names the file and the failure `AccessDenied`. This stops the proxy too (decision R36).

## Step 10: Create Cobian Backup Jobs for the Tooling Databases

Create separate Cobian jobs for `ProGet` and `BuildMaster`. Each Cobian job should call
the SQL backup cmdlet from `ATAP.Utilities.DatabaseManagement.Powershell` rather than
copying MDF or LDF files directly.

Recommended commands:

```powershell
pwsh -Command "& 'C:\Dropbox\whertzing\GitHub\ATAP.Utilities\src\ATAP.Utilities.DatabaseManagement.Powershell\public\Invoke-SqlServerBackup.ps1' -DatabaseName 'ProGet' -BackupType Full"

pwsh -Command "& 'C:\Dropbox\whertzing\GitHub\ATAP.Utilities\src\ATAP.Utilities.DatabaseManagement.Powershell\public\Invoke-SqlServerBackup.ps1' -DatabaseName 'BuildMaster' -BackupType Full"
```

Operational guidance:

1. Schedule a weekly full backup for each database.
2. Add nightly differential backups after the first full backup exists.
3. Before extended DPOM, write classified `COPY_ONLY` backups with `CHECKSUM` under
   `C:\LocalDBs\PRODUCTION\Backup` and run `RESTORE VERIFYONLY`.
4. Keep backup contents outside Git and Dropbox. Evidence contains metadata such as path
   identity, size, hash, timestamp, and verification outcome, never database contents.
5. Never merge or restore ProGet/BuildMaster databases across hosts as workstation state;
   reconstruct outcomes from Git, packages, and reviewed configuration.
6. Retention, recovery objectives, monitoring, and rehearsal remain gated by Task 13.60.

### 10.1 Back up the four lower tiers

Do this on the development host that has the `ATAPUtilities` database on the
`EXPWHERTZING`, `DEVWHERTZING`, `INTEGRATION` and `QA` instances (UTAT022). The instance
names are fixed in both scripts. These jobs never touch Production. Finish Step 8 first,
and use an elevated PowerShell 7 shell.

1. Create the folders and install the two scripts. Only SYSTEM and Administrators may change
   the scripts, because Cobian runs them as SYSTEM:

   ```powershell
   $source  = 'C:\Dropbox\whertzing\GitHub\ATAP.IAC\Windows\CobianBackups'
   $install = 'C:\Program Files\ATAP\CobianBackups'
   $backups = 'D:\ATAPBackups'
   $tiers   = 'Experimental', 'Development', 'Integration', 'QA'
   $folders = @($install, "$backups\NonProduction\Logs") + ($tiers | ForEach-Object { "$backups\NonProduction\$_" })
   New-Item -ItemType Directory -Path $folders -Force | Out-Null

   # Well-known SIDs: S-1-5-18 is SYSTEM, S-1-5-32-544 is Administrators.
   foreach ($folder in $install, $backups) {
       icacls $folder /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F'
   }
   # The SQL Server service account writes the backup files.
   foreach ($tier in $tiers) {
       icacls "$backups\NonProduction\$tier" /grant "${env:COMPUTERNAME}\SvcSQLServer:(OI)(CI)M"
   }
   Copy-Item "$source\Backup-NonProductionDatabase.ps1", "$source\Grant-SystemBackup.ps1" -Destination $install
   ```

2. Give SYSTEM permission to back up each tier. It gets `BACKUP DATABASE` and `CONNECT` on
   `ATAPUtilities`, and no role:

   ```powershell
   & 'C:\Program Files\ATAP\CobianBackups\Grant-SystemBackup.ps1' -Apply
   ```

   Every tier must report `Right` or `Granted`. If one reports `Refused`, find out why it has
   other access before you change anything.

3. In Cobian's window, turn on **Analyze exit codes for Execute and wait events**. Without it,
   Cobian shows a failed backup as a success. The setting applies to every job.

4. In Cobian's window, add four jobs of type **Dummy**. Do not edit Cobian's job list by hand.

   | Job | Daily at | `-Tier` |
   | --- | --- | --- |
   | SQL - ATAPUtilities Experimental - Full | 02:35 | `Experimental` |
   | SQL - ATAPUtilities Development - Full | 02:40 | `Development` |
   | SQL - ATAPUtilities Integration - Full | 02:45 | `Integration` |
   | SQL - ATAPUtilities QA - Full | 02:50 | `QA` |

   Give each job one pre-backup event, **Execute and wait**, and turn on **Cancel if
   pre-backup events fail**. Change only the tier in the parameters:

   ```text
   Program:    C:\Program Files\PowerShell\7\pwsh.exe
   Parameters: -NonInteractive -File "C:\Program Files\ATAP\CobianBackups\Backup-NonProductionDatabase.ps1" -Tier Experimental
   ```

5. Close Cobian's window and let each job run once from its schedule. With the window open,
   the jobs run as the signed-in user, which hides a missing SYSTEM permission. Each
   `D:\ATAPBackups\NonProduction\Logs\<Tier>.log` must end with an `exit 0` line. Check each
   new file with `RESTORE VERIFYONLY`.

**Run step 2 again after a tier's database is rebuilt,** or restored from a backup made before
the permission was granted. Sprint start rebuilds Development and Experimental, and its
instructions include this step.

- The files are not encrypted. Never put them in Dropbox. They have no cloud copy.
- Files are kept for 14 days, and always at least the newest seven.
- Nobody is told about a failed backup. It is one line in the tier's log and one in Cobian's log.
## Phase 3: Validate the Development Environment

## Step 11: Validate Stable-Branch Builds and Tests

Before calling the computer ready, run the stable branches through the same basic build
and test flow expected by the manual CI process.

### 11.1 ATAP.Utilities stable branch

```powershell
Push-Location 'C:\Dropbox\whertzing\GitHub\ATAP.Utilities'
dotnet restore .\ATAP.Utilities.sln
dotnet build .\ATAP.Utilities.sln -c Debug
dotnet test .\ATAP.Utilities.sln -c Debug --no-build
Pop-Location
```

Run the PowerShell module tests as well:

```powershell
pwsh -Command "Invoke-Pester -Path 'C:\Dropbox\whertzing\GitHub\ATAP.Utilities\src\ATAP.Utilities.BuildTooling.PowerShell\tests' -Output Detailed"
pwsh -Command "Invoke-Pester -Path 'C:\Dropbox\whertzing\GitHub\ATAP.Utilities\src\ATAP.Utilities.PowerShell\tests' -Output Detailed"
```

### 11.2 AceCommander stable branch

```powershell
Push-Location 'C:\Dropbox\whertzing\GitHub\AceCommander'
dotnet restore .\AceCommander.sln
dotnet build .\AceCommander.sln -c Debug
dotnet test .\AceCommander.sln -c Debug --no-build
Pop-Location
```

### 11.3 Packaging and feed validation

Validate that the stable machine can build packages and modules for the manual promotion
flow documented elsewhere in the repository.

Minimum checks:

1. NuGet package builds succeed.
2. PowerShell module builds succeed.
3. ProGet is reachable.
4. BuildMaster is reachable.

Let committed `version.json` metadata supply `PackageLifeCycleStage` consistently to split and
combined restore/build/test flows. Preserve the `ATAP5TIER001` guard: stable/empty lifecycle is
valid on `main`, `release/*`, and numbered Sprint worktree branches, while other branch kinds
must carry an explicit prerelease label.

Example reachability checks:

```powershell
Invoke-WebRequest "https://$($env:COMPUTERNAME.ToLower()):50000/" -UseBasicParsing | Select-Object StatusCode
Invoke-WebRequest "https://$($env:COMPUTERNAME.ToLower()):50017/" -UseBasicParsing | Select-Object StatusCode
```

Both services are HTTPS only. Use the host name, not `localhost`: the certificate names
the host, so `https://localhost` fails validation.

### 11.4 GitHub MCP access validation

Configure and test the GitHub MCP token before using Copilot or MCP-driven GitHub
automation from the new workstation.

```powershell
$toolRoot = 'C:\Dropbox\whertzing\GitHub\ATAP.Utilities\src\ATAP.Utilities.BuildTooling.PowerShell\tools'

& (Join-Path $toolRoot 'Setup-GitHubMCP.ps1') -Token '<GitHub PAT>' -Scope User
& (Join-Path $toolRoot 'Test-GitHubMCP.ps1')
```

`Setup-GitHubMCP.ps1` validates the token shape, stores it as `GITHUB_TOKEN`, and
checks that `mcp-server-github` is available on `PATH`. Use `-Scope Process` when
testing a token without persisting it.

`Test-GitHubMCP.ps1` verifies that `GITHUB_TOKEN` is visible, confirms the MCP
server command is installed, checks the repository `.vscode\settings.json` MCP
server entry, and performs a GitHub API identity/rate-limit check with the token.
Restart VS Code after setting the token at user scope.

### 11.5 Data API Builder SQL MCP servers

Install Data API Builder (DAB) as a user-global .NET tool and initialize separate
secret-free read-only (RO) and read-write (RW) configurations. The canonical AI adapter
starts DAB on demand in MCP stdio mode; it does not create a long-lived HTTP listener.

```powershell
Import-Module ATAP.Utilities.BuildTooling.DotnetBuild.PowerShell

Initialize-DabMcpServer -Version '2.0.9'
Initialize-DabMcpConfiguration -ConfigPath "$env:APPDATA\ATAP\DataApiBuilder\ATAPUtilities\dab-ro-config.json" -ExposureMode AllEntitiesReadOnly
Initialize-DabMcpConfiguration -ConfigPath "$env:APPDATA\ATAP\DataApiBuilder\ATAPUtilities\dab-rw-config.json" -ExposureMode AllEntitiesReadWrite
Test-DabInstallation
```

The DAB configurations are stored at
`$env:APPDATA\ATAP\DataApiBuilder\ATAPUtilities\dab-ro-config.json` and
`$env:APPDATA\ATAP\DataApiBuilder\ATAPUtilities\dab-rw-config.json`. They contain
only the `@env('DAB_ATAPUTILITIES_CONNECTION_STRING')` reference; they never contain a
connection string or a `.env` file. Both autoentity configurations include every
supported object in every schema of their database, with names formed as
`{schema}_{object}`. For multiple Exp databases, provision one RO/RW configuration and
one Bitwarden connection-string secret per database; DAB requires a separate data source
configuration for each database.

Codex and Claude Code receive six canonical, user-scope MCP registrations:
`dab-ataputilities-production`, `dab-ataputilities-qa`,
`dab-ataputilities-integration`, `dab-ataputilities-dev`,
`dab-RO-ataputilities-exp`, and `dab-RW-ataputilities-exp`. Each registration launches
an explicit tier and role, so a request cannot silently fall through to a different SQL
instance or privilege level.
The registrations invoke the dedicated `Mcp/Start-DabMcpServer.ps1` launcher rather
than importing the full DotnetBuild module: an MCP stdio process must reserve stdout
for JSON-RPC, while unrelated module-import warnings corrupt the protocol. DAB starts
Kestrel even in stdio mode, so the registrations also use separate loopback endpoints:
Dev `5101`, Exp RO `5102`, Integration `5103`, Production `5104`, QA `5105`, and Exp
RW `5106`. These ports must not be used by the normal DAB host or another MCP
registration.

At startup, the dedicated MCP launcher derives the local host's BWS SecretName with
`Get-DbConnectionStringSecretDescriptor`, resolves it through
`Get-SecretATAP -SecretStoreType BitwardenSecretsManager`, and assigns the result only
to the DAB child-process environment. The resolved value must not be displayed,
persisted, added to agent settings, or written to `.env`. The secret names follow this
shape:

```text
dbConnectionString.ATAPUtilities.<current-host>.Production
dbConnectionString.ATAPUtilities.<current-host>.QA
dbConnectionString.ATAPUtilities.<current-host>.Integration
dbConnectionString.ATAPUtilities.<current-host>.Dev.<current-user>
dbConnectionString.ATAPUtilities.<current-host>.Exp.<current-user>
```

After the shared MCP catalog is rendered and the agent application is restarted, open
the MCP status surface and confirm that all six DAB servers appear. Start with the RO
Exp server. Its autoentity configuration grants `mcp-reader:read` only. The RW Exp
configuration grants `mcp-writer:create,read,update,delete` and enables the corresponding
MCP DML tools. DAB 2.0.9 rejects `execute` in autoentity permissions, so stored-procedure
execution is deliberately not exposed by this server; it needs a separately designed,
allow-listed MCP capability. Both roles are DAB exposure controls, not SQL permissions:
until SC-0312 is delivered, the RW connection string uses Windows authentication with
full database access. DAB's stdio mode requires `runtime.mcp.enabled` and keeps protocol
messages on stdout; use `--LogLevel Error` as the canonical launcher does. See [DAB stdio transport](https://learn.microsoft.com/en-us/azure/data-api-builder/mcp/stdio-transport)
and [DAB environment substitution](https://learn.microsoft.com/en-us/azure/data-api-builder/concept/config/env-function).

### 11.6 Mobile-host and Class A certification

Before a mobile workstation is considered ready for extended DPOM, record metadata-only
proof for:

1. BitLocker fully encrypted with protection on; anti-malware current; time synchronized.
2. Sleep/hibernate, battery-sensitive scheduled tasks, Windows support/EOS, and public-network
   behavior reviewed.
3. NordVPN Internet Kill Switch and the trusted-network rule tested before cloud access.
4. Local SQL and Inedo health, one value-discarding SecretName resolution, representative
   restore/build/test, GitHub authentication, and Dropbox continuity.
5. A live off-LAN gate where peer services are unreachable and local Class A work still passes.
6. A bounded return drill that reconciles parity journals and path/hash-only AI intent,
   transfers immutable packages by hash, and reconstructs BuildMaster outcomes without copying
   Inedo databases.

Class B/full-offline secret use is separately limited and is not implied by a Class A pass.
If a parity-share read encounters Windows double hop, use the documented temporary
credentialed-PSDrive workaround with a credential resolved by SecretName. Do not weaken
remoting globally; hardened transport remains deferred to `SC-0242`.

## Ready State

The new computer is ready for a developer when all of the following are true:

1. Dropbox is settled; conflict/reparse and tracked-file integrity checks pass; every Git
   trust entry is an exact authorized path.
2. The multi-host overview, machine-local sprint retarget, `.vscode` junction, and concrete AI
   adapter renders match the current host assignment.
3. Developer and service-account profiles load from canonical ATAP.IAC templates in the paths
   PowerShell actually uses; direct and profiled-remoting identity probes pass or carry an
   explicit deferred exception.
4. The `SecretName/Get-SecretATAP/bws` automation boundary and separate personal `bw`/`BW_SESSION` boundary are respected. Host settings and
   callers contain SecretNames only; no raw API-key environment-variable readiness claim is
   permitted.
5. The declared Java/package owners and Flyway resolution pass, or the deferred Java decision
   is recorded without claiming canonicalization.
6. SQL Server `Devwhertzing`, `Expwhertzing`, `Integration`, `QA`, and `Production` are verified
   under their distinct data classifications. Required local backups pass checksum and restore
   verification outside Git/Dropbox.
7. ProGet answers on `50000` with its package-root, license, feed inventory, ACL, and package
   proof complete. BuildMaster answers on `50017` with supported application definitions and a
   full readiness assertion.
8. Stable-branch builds/tests pass; Sprint-branch flows pass with the lifecycle override.
9. Mobile security, Class A off-LAN, GitHub/Dropbox continuity, and bounded return evidence pass.
10. Every acceptance record distinguishes source, deploy, service, and operator state and
    contains metadata only. Unresolved HITL/deferred gates remain named rather than silently
    treated as complete.

At that point the workstation can serve as a fully functional developer machine.

## (Optional) Manim Community Animation Tooling

Manim Community is a Python animation engine used to create precise mathematical and
technical animations programmatically. Install it only on workstations that render Manim
scenes. It depends on Python (Step 2.3), ffmpeg, and optionally MiKTeX for LaTeX-rendered
equations.

### Install ffmpeg

```powershell
choco install ffmpeg --yes
ffmpeg -version            # Expected: ffmpeg version N-xxxxx ...
```

### Install MiKTeX (optional — for LaTeX equations)

MiKTeX provides the LaTeX distribution Manim uses for `MathTex`/`Tex` objects. Skip if you
do not need equation rendering.

```powershell
choco install miktex --yes
```

After installation, open the **MiKTeX Console** and run **Check for updates → Update now**.
Manim downloads additional LaTeX packages on first use.

### Create the project folder and virtual environment

The Manim work lives **inside the ATAP.Utilities repository** rather than in a separate repo,
keeping Python scene scripts, C# host code, and shared ATAP.Utilities libraries under one
version-control root.

```text
ATAP.Utilities/
├── ManimVideoGenerator/          ← Python project root (its own .gitignore)
│   ├── .gitignore                  ← excludes .venv/, __pycache__/ (NOT media/)
│   ├── .venv/                      ← Python virtual environment (gitignored)
│   ├── scenes/                     ← Manim scene .py scripts
│   ├── media/                      ← rendered MP4/GIF output (tracked in git)
│   └── requirements.txt            ← pinned Python dependencies
└── src/
    └── ATAP.Utilities.ManimVideoGenerator/         ← C# facade (.csproj)
        ├── ATAP.Utilities.ManimVideoGenerator.Interfaces/
        ├── ATAP.Utilities.ManimVideoGenerator.StringConstants/
        ├── ATAP.Utilities.ManimVideoGenerator.DefaultSettings/
        └── ATAP.Utilities.ManimVideoGenerator.Models/
```

Rendered output under `media/` is **tracked in git** so it merges into main when the sprint
PR lands and can be consumed by other projects over time.

```powershell
Set-Location C:\Dropbox\whertzing\GitHub\ATAP.Utilities
New-Item -ItemType Directory -Path ManimVideoGenerator
Set-Location ManimVideoGenerator
python -m venv .venv
.\.venv\Scripts\Activate
```

The shell prompt shows `(.venv)` when the environment is active. Create
`ManimVideoGenerator\.gitignore` with at minimum:

```gitignore
# Python virtual environment
.venv/

# Python caches
__pycache__/
*.pyc
*.pyo

# NOTE: media/ is intentionally NOT ignored — rendered output is tracked in git
#       so it can be merged into main and reused by other projects.
```

> **Virtual environment path for C# `Process.Start()`:**
> `C:\Dropbox\whertzing\GitHub\ATAP.Utilities\ManimVideoGenerator\.venv\Scripts\manim.exe`
> — passed as `ProcessStartInfo.FileName`, or read from a configuration value bound to
> `IOptions<ManimVideoGeneratorOptions>`.

You must **activate the virtual environment** each time you open a new terminal to work on
Manim scripts directly. VS Code activates it automatically (see the Manim Sideview
subsection below).

### Sprint worktree and venv lifecycle

Git worktrees give every sprint branch its own directory. There are two sprint types:

| Sprint type       | Examples                                                                 | Venv action needed?                         | `MANIM_EXE_PATH` changes?                        |
| ----------------- | ------------------------------------------------------------------------ | ------------------------------------------- | ------------------------------------------------ |
| **Scene-only**    | Write or edit `.py` scene files, add rendering output to `media/`        | None — reuse the main worktree venv         | **No** — keep pointing at the main worktree venv |
| **Manim-upgrade** | Install a new Manim version, change `requirements.txt`, modify C# facade | Create a new `.venv` in the sprint worktree | **Yes** — point at the sprint worktree venv      |

For the common scene-only case, the `.venv` in the main worktree is fully reusable; only the
sprint worktree's `scenes/` folder changes, tracked normally by git. Because `.venv/` is
gitignored, a newly-created sprint worktree contains no virtual environment — irrelevant for
scene-only sprints. Only Manim-upgrade sprints require a fresh venv in the sprint worktree.

| Context         | Root path                                                                  |
| --------------- | -------------------------------------------------------------------------- |
| Main worktree   | `C:\Dropbox\whertzing\GitHub\ATAP.Utilities\`                              |
| Sprint worktree | `C:\Dropbox\whertzing\GitHub\ATAP.Utilities-wt-{N}-Sprint-NNN-work-items\` |

**Items holding an absolute path to `manim.exe`/`python.exe`** that must track the active
worktree (updated when a Manim-affecting sprint starts, reverted when it ends):

| Item                                                       | Storage location                                              | Scene-only sprint                             | Manim-upgrade sprint                           |
| ---------------------------------------------------------- | ------------------------------------------------------------- | --------------------------------------------- | ---------------------------------------------- |
| `manim.exe` path in `IOptions<ManimVideoGeneratorOptions>` | `DefaultSettings` config override or `MANIM_EXE_PATH` env var | **No change** — reuse main worktree venv path | Update to sprint worktree venv path            |
| VS Code **Manim Sideview: Default Manim Path**             | VS Code user settings (or workspace override)                 | **No change**                                 | Update to sprint worktree venv path            |
| VS Code **Python: Select Interpreter**                     | Workspace settings or command palette selection               | **No change**                                 | Update to sprint worktree venv                 |
| `scenes/` content (`.py` files)                            | Tracked in git on the sprint branch                           | Normal git workflow                           | Normal git workflow                            |
| `requirements.txt`                                         | Tracked in git on the sprint branch                           | Normal git workflow                           | Update, then `pip install -r requirements.txt` |
| `media/` rendered output                                   | **Tracked in git** on the sprint branch                       | Committed and merged into main with the PR    | Committed and merged into main with the PR     |

**Recommended pattern — `MANIM_EXE_PATH` environment variable.** For scene-only sprints this
variable never changes. For Manim-upgrade sprints, storing the path in a **User-scope**
environment variable means only that one variable needs updating — no source files are
touched. The C# binding reads it at startup:

```csharp
options.ManimExecutablePath =
    configuration["ManimVideoGenerator:ManimExecutablePath"]
    ?? Environment.GetEnvironmentVariable("MANIM_EXE_PATH")
    ?? @"C:\Dropbox\whertzing\GitHub\ATAP.Utilities\ManimVideoGenerator\.venv\Scripts\manim.exe";
```

**Sprint-start agent steps (Manim-affecting sprints only):**

```powershell
$sprintWorktreeRoot = 'C:\Dropbox\whertzing\GitHub\ATAP.Utilities-wt-{N}-Sprint-NNN-work-items'
$venvManimExe = "$sprintWorktreeRoot\ManimVideoGenerator\.venv\Scripts\manim.exe"

New-Item -ItemType Directory -Path "$sprintWorktreeRoot\ManimVideoGenerator" -Force
Set-Location "$sprintWorktreeRoot\ManimVideoGenerator"
python -m venv .venv
.\.venv\Scripts\Activate
pip install manim

# Point MANIM_EXE_PATH at the sprint worktree venv (User scope — survives shell restart)
[System.Environment]::SetEnvironmentVariable('MANIM_EXE_PATH', $venvManimExe, 'User')

# Update the VS Code workspace Python interpreter as well (see UserSettings.jsonc below).
```

> **Symlink alternative:** the sprint-start agent can instead create an NTFS junction
> `ManimVideoGenerator-active` in a fixed location that always points to the active
> worktree's `ManimVideoGenerator\` folder; configuration then references the fixed junction
> path and only the junction target changes.

**Sprint-end agent steps (after PR merge):**

- **Scene-only sprint:** No venv action. Ensure `media/` rendered output is staged and
  committed before the PR merges — it then lands in main automatically.
- **Manim-upgrade sprint only:** revert `MANIM_EXE_PATH` to the main-branch venv; the sprint
  worktree's gitignored `.venv\` is deleted with the worktree (no git cleanup).

```powershell
[System.Environment]::SetEnvironmentVariable(
    'MANIM_EXE_PATH',
    'C:\Dropbox\whertzing\GitHub\ATAP.Utilities\ManimVideoGenerator\.venv\Scripts\manim.exe',
    'User')
```

### Install Manim

With the virtual environment active:

```powershell
pip install manim                  # 2–5 minutes on first install
manim --version                    # Expected: Manim Community v0.19.x
manim checkhealth                  # cairo / ffmpeg / latex / manimpango should PASS
```

If LaTeX reports FAIL and you did not install MiKTeX, that is expected and acceptable as
long as you do not use `MathTex` or `Tex` objects.

### VS Code extension — Manim Sideview

> **Note:** `Rickaym.manim-sideview` is not available as a Chocolatey package (confirmed
> 2026-04-04). Prefer installing from the Extensions panel (`Ctrl+Shift+X`) → search
> `Manim Sideview` → Install, because running `code --install-extension` while VS Code is
> open launches additional GUI windows. The CLI command is preserved for automation:

```powershell
code --install-extension Rickaym.manim-sideview
```

Then configure the extension and interpreter:

1. **Settings** (`Ctrl+,`) → search `manim sideview` → set **Manim Sideview: Default Manim
   Path** to
   `C:\Dropbox\whertzing\GitHub\ATAP.Utilities\ManimVideoGenerator\.venv\Scripts\manim.exe`.
2. Command Palette (`Ctrl+Shift+P`) → **Python: Select Interpreter** → **Enter interpreter
   path** →
   `C:\Dropbox\whertzing\GitHub\ATAP.Utilities\ManimVideoGenerator\.venv\Scripts\python.exe`.

**Sprint-branch adjustments for `UserSettings.jsonc`.** On a Manim-affecting sprint branch,
both keys must point to the **sprint worktree venv**. These settings live in
`SharedVSCode/UserSettings.jsonc` (the canonical source — there is no per-repo
`.vscode/settings.json`).

| Setting key                       | Purpose                                                |
| --------------------------------- | ------------------------------------------------------ |
| `manim-sideview.defaultManimPath` | Path to the `manim.exe` the Sideview extension invokes |
| `python.defaultInterpreterPath`   | Python interpreter VS Code uses for the workspace      |

Sprint-start — set to the sprint worktree venv (example sprint `<active-sprint-branch>`):

```jsonc
// In SharedVSCode/UserSettings.jsonc
"manim-sideview.defaultManimPath": "C:\\Dropbox\\whertzing\\GitHub\\<active-ATAP.Utilities-worktree>\\ManimVideoGenerator\\.venv\\Scripts\\manim.exe",
"python.defaultInterpreterPath": "C:\\Dropbox\\whertzing\\GitHub\\<active-ATAP.Utilities-worktree>\\ManimVideoGenerator\\.venv\\Scripts\\python.exe",
```

Sprint-end — revert to the main-branch venv after the PR merges and the worktree is removed:

```jsonc
// In SharedVSCode/UserSettings.jsonc
"manim-sideview.defaultManimPath": "C:\\Dropbox\\whertzing\\GitHub\\ATAP.Utilities\\ManimVideoGenerator\\.venv\\Scripts\\manim.exe",
"python.defaultInterpreterPath": "C:\\Dropbox\\whertzing\\GitHub\\ATAP.Utilities\\ManimVideoGenerator\\.venv\\Scripts\\python.exe",
```

> **Agent reminder:** these two keys must be in the sprint-start and sprint-end checklists
> for any sprint that creates or upgrades a Manim venv. Scene-only sprints that reuse the
> main-branch venv do **not** need these changes.

### Render a verification scene

```python
# test_manim.py
from manim import *

class HelloManim(Scene):
    def construct(self):
        text = Text("Hello, Manim!")
        self.play(Write(text))
        self.wait(1)
```

```powershell
manim -pql test_manim.py HelloManim
```

`-p` opens the video after rendering; `-q l` renders at low quality (fast). Output is saved
to `media\videos\test_manim\480p15\HelloManim.mp4` relative to the project folder. If MiKTeX
was installed, optionally verify equation rendering with a `MathTex(r"e^{i\pi} + 1 = 0")`
scene — MiKTeX downloads required LaTeX packages automatically on first run.

## (Optional) AceVideo avatar tooling: VTracer

VTracer converts flat raster images (PNG/JPG) to SVG. The AceVideo avatar pipeline uses it to
vectorize stylized portraits. See `_Planning` `InformationForTheFuture/Sprint0018/AceCommander/AceVideo/Avatars/`.

- **Direct download only.** As of 2026-11-10 there is no Chocolatey or winget package
  (based on a web search; re-check with `choco search vtracer` and `winget search vtracer`).
  The Windows release is a zip containing a single `vtracer.exe`.
- **Install location: `C:\Program Files\VTracer`, on the Machine `PATH`.** This follows the
  `bws` pattern in Step 4.6. The pipeline will eventually run under BuildMaster
  (`SvcBuildMaster`, which starts with `-NoProfile`), and only the Machine `PATH` reaches it.
  Do not copy `vtracer.exe` into a folder another tool owns, such as
  `C:\ProgramData\chocolatey\bin` or `System32`.
- **Pinned build (installed on UTAT022, 2026-11-10):**

  | Field | Value |
  | --- | --- |
  | `vtracer --version` | `vtracer 1.0.0-alpha.4` |
  | `vtracer.exe` size | 2,394,112 bytes |
  | `vtracer.exe` SHA-256 | `185C20424A5EED31F2ED0CAF9D72B6CC7AE86480BAB05199FD5CBDE55D4B40B1` |
  | Release | GitHub `visioncortex/vtracer`, tag `1.0.0-alpha.4` (published 2026-08-29) |
  | Zip asset | `vtracer-x86_64-pc-windows-msvc.zip`, 965,231 bytes (size from the GitHub releases API) |
  | Zip URL | `https://github.com/visioncortex/vtracer/releases/download/1.0.0-alpha.4/vtracer-x86_64-pc-windows-msvc.zip` |

  The same release also has `VTracer_1.0.0-alpha.4_x64-setup.exe` (about 21 MB), which appears
  to be the desktop GUI app's installer. This setup uses the zip, because the pinned hash is for
  the zip's command-line `vtracer.exe`.

Run from an **elevated** PowerShell 7 session:

```powershell
# Pin the build. Bump these lines to upgrade, and update the table above.
$vtracerUrl       = 'https://github.com/visioncortex/vtracer/releases/download/1.0.0-alpha.4/vtracer-x86_64-pc-windows-msvc.zip'
$vtracerExeSha256 = '185C20424A5EED31F2ED0CAF9D72B6CC7AE86480BAB05199FD5CBDE55D4B40B1'

$installDir = 'C:\Program Files\VTracer'
New-Item -ItemType Directory -Path $installDir -Force | Out-Null

$zipPath = Join-Path $env:TEMP 'vtracer-windows.zip'
Invoke-WebRequest -Uri $vtracerUrl -OutFile $zipPath
Expand-Archive -LiteralPath $zipPath -DestinationPath $installDir -Force
Remove-Item $zipPath -ErrorAction SilentlyContinue

# Fail closed if the executable is not the pinned build.
$exe = Join-Path $installDir 'vtracer.exe'
if ((Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash -ne $vtracerExeSha256) {
  throw "vtracer.exe hash does not match the pinned build; do not use it."
}

# Add to the Machine PATH (idempotent: appends only if missing).
$entries = [Environment]::GetEnvironmentVariable('Path', 'Machine') -split ';' | Where-Object { $_ }
if ($entries -notcontains $installDir) {
  [Environment]::SetEnvironmentVariable('Path', (($entries + $installDir) -join ';'), 'Machine')
}
```

Verify in a **new** PowerShell window:

```powershell
(Get-Command vtracer).Source      # Expected: C:\Program Files\VTracer\vtracer.exe
vtracer --version                 # Expected: vtracer 1.0.0-alpha.4
vtracer --help                    # Prints the option list
```

> **Flag names changed in 1.0.** This build uses hyphenated flags (`--filter-speckle`,
> `--color-precision`, `--gradient-step`), `--clustering` in place of `--colormode`, and new
> options (`--max-colors`, `--palette`, `--simplify`, `--optimize`). Examples written for
> VTracer 0.6 (`--filter_speckle`, `--colormode`) do not apply. Check `vtracer --help`.

Record the install in the parity journal on the host where it was installed, so the peer
host gets the same pinned build:

```powershell
Import-Module ATAP.Utilities.SystemParityMonitor.PowerShell

Add-ParityChangeEntry `
  -Category       Files `
  -Item           'VTracer (vtracer.exe) direct-download install' `
  -OldValue       'not installed' `
  -NewValue       'C:\Program Files\VTracer\vtracer.exe 1.0.0-alpha.4, SHA-256 185C20424A5EED31F2ED0CAF9D72B6CC7AE86480BAB05199FD5CBDE55D4B40B1; C:\Program Files\VTracer on Machine PATH' `
  -PeerHostName   'utat01' `
  -PeerActionKind Manual `
  -PeerAction     'Install VTracer per NewComputerSetup.md "(Optional) AceVideo avatar tooling: VTracer" with the same pinned build (verify the SHA-256), confirm (Get-Command vtracer).Source and vtracer --version in a new shell, then run Confirm-ParityChangeApplied.' `
  -Reason         'AceVideo avatar pipeline vectorize step; must resolve from the Machine PATH for BuildMaster.'
```

`Invoke-ParityAudit` does not yet inventory direct-download executables (only Chocolatey,
pip, npm and NuGet packages). Until it does, this journal entry is the only parity record
for VTracer.

## (Optional) AceVideo lip sync tooling: Rhubarb Lip Sync

Rhubarb Lip Sync turns narration audio into timed mouth-shape cues. The AceVideo training-video
pipeline uses those cues to animate the flat vector presenter avatar. See `_Planning`
`InformationForTheFuture/Sprint0018/AceCommander/AceVideo/ACE-001-Intro/`.

- **Installed and upgraded only from its GitHub releases page:**
  <https://github.com/DanielSWolf/rhubarb-lip-sync/releases>. There is no Chocolatey or winget
  package in use, so nothing updates it automatically. Every install and every upgrade is a manual
  download of the Windows zip from that page, followed by the steps below, a new pinned-build
  table, and a new parity journal entry.
- **Install location: `C:\Program Files\Rhubarb-Lip-Sync`, on the Machine `PATH`**, following the
  VTracer and `bws` pattern (BuildMaster's `SvcBuildMaster` starts with `-NoProfile`, so only the
  Machine `PATH` reaches it).
- **Keep the whole zip together.** `rhubarb.exe` loads its speech models from the `res` folder
  next to it (about 87 MB). Copying the exe on its own breaks it.
- **Pinned build (installed on UTAT022 by Bill, 2026-11-11):**

  | Field | Value |
  | --- | --- |
  | Release | GitHub `DanielSWolf/rhubarb-lip-sync`, tag `v1.14.0` (published 2025-04-03) |
  | Zip asset | `Rhubarb-Lip-Sync-1.14.0-Windows.zip`, 87,374,842 bytes (size from the GitHub releases API) |
  | Zip URL | `https://github.com/DanielSWolf/rhubarb-lip-sync/releases/download/v1.14.0/Rhubarb-Lip-Sync-1.14.0-Windows.zip` |
  | `rhubarb --version` | `Rhubarb Lip Sync version 1.14.0` |
  | `rhubarb.exe` size | 2,703,360 bytes |
  | `rhubarb.exe` SHA-256 | `9E289C6B5939EF6B306A61E8105EC721FD8D52B3CE950D08891EA3CC7DF5718D` |
  | Install folder | 49 files, 163,088,370 bytes; `res` has 12 files, 86,527,212 bytes |

Run from an **elevated** PowerShell 7 session:

```powershell
# Pin the build. To upgrade: take the new Windows zip URL from the GitHub releases page,
# install it on one host, record the new exe hash here, then bump these two lines.
$rhubarbUrl       = 'https://github.com/DanielSWolf/rhubarb-lip-sync/releases/download/v1.14.0/Rhubarb-Lip-Sync-1.14.0-Windows.zip'
$rhubarbExeSha256 = '9E289C6B5939EF6B306A61E8105EC721FD8D52B3CE950D08891EA3CC7DF5718D'

$installDir = 'C:\Program Files\Rhubarb-Lip-Sync'
$stage      = Join-Path $env:TEMP ('rhubarb-' + [guid]::NewGuid())
New-Item -ItemType Directory -Path $stage | Out-Null

$zipPath = Join-Path $stage 'rhubarb-windows.zip'
Invoke-WebRequest -Uri $rhubarbUrl -OutFile $zipPath
Expand-Archive -LiteralPath $zipPath -DestinationPath $stage

# Find the folder that holds rhubarb.exe. The zip's internal layout (one top-level folder or not)
# was not inspected on 2026-11-11, so don't assume it.
$exeFile = Get-ChildItem -LiteralPath $stage -Recurse -File -Filter 'rhubarb.exe' | Select-Object -First 1
if (-not $exeFile) { throw 'rhubarb.exe not found in the zip.' }
$top = $exeFile.Directory
if ($top.FullName -eq (Get-Item $stage).FullName) { Remove-Item -LiteralPath $zipPath }   # contents are at the zip root
$exe = $exeFile.FullName
if ((Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash -ne $rhubarbExeSha256) {
  throw 'rhubarb.exe hash does not match the pinned build; do not install it.'
}

# Upgrade: replace the folder as a whole, so no old res files are left behind.
if (Test-Path $installDir) { Remove-Item -LiteralPath $installDir -Recurse -Force }
Move-Item -LiteralPath $top.FullName -Destination $installDir
Remove-Item -LiteralPath $stage -Recurse -Force

# Add to the Machine PATH once.
$machinePath = [Environment]::GetEnvironmentVariable('Path', 'Machine')
if (($machinePath -split ';') -notcontains $installDir) {
  [Environment]::SetEnvironmentVariable('Path', ($machinePath.TrimEnd(';') + ';' + $installDir), 'Machine')
}
```

Verify in a **new** PowerShell window (an already-open shell keeps its old `PATH`):

```powershell
(Get-Command rhubarb).Source      # Expected: C:\Program Files\Rhubarb-Lip-Sync\rhubarb.exe
rhubarb --version                 # Expected: Rhubarb Lip Sync version 1.14.0

# Smoke test in both recognisers (English pocketSphinx, and phonetic for other languages)
$wav = Join-Path $env:TEMP 'rhubarb-smoke.wav'
ffmpeg -y -loglevel error -f lavfi -i 'sine=frequency=220:sample_rate=16000:duration=1.5' -ac 1 $wav
rhubarb -f json -o "$wav.json" --extendedShapes GHX $wav                        # exit 0, mouthCues present
rhubarb -f json -o "$wav.phonetic.json" --recognizer phonetic $wav              # exit 0
```

Record the install in the parity journal on the host where it was installed:

```powershell
Import-Module ATAP.Utilities.SystemParityMonitor.PowerShell

Add-ParityChangeEntry `
  -Category       Files `
  -Item           'Rhubarb Lip Sync (rhubarb.exe + res) direct-download install' `
  -OldValue       'not installed' `
  -NewValue       'C:\Program Files\Rhubarb-Lip-Sync 1.14.0, rhubarb.exe SHA-256 9E289C6B5939EF6B306A61E8105EC721FD8D52B3CE950D08891EA3CC7DF5718D; on Machine PATH' `
  -PeerHostName   'utat01' `
  -PeerActionKind Manual `
  -PeerAction     'Install Rhubarb Lip Sync per NewComputerSetup.md "(Optional) AceVideo lip sync tooling: Rhubarb Lip Sync" from its GitHub releases page with the same pinned build (verify the exe SHA-256), keep res next to the exe, confirm (Get-Command rhubarb).Source and rhubarb --version in a new shell, then run Confirm-ParityChangeApplied.' `
  -Reason         'AceVideo lip sync for the presenter avatar; installed and upgraded only from GitHub releases; must resolve from the Machine PATH for BuildMaster.'
```

As with VTracer, `Invoke-ParityAudit` does not yet inventory direct-download tools, so the journal
entry is the only parity record for Rhubarb Lip Sync.

## (Optional) AceVideo narration voices: Windows French and Spanish text-to-speech

The AceVideo pipeline narrates its training videos in English, French and Spanish with **local
Windows voices** through `System.Speech` (decision of 2026-11-11; Azure neural voices are a later
upgrade, SC-0551). Windows ships only the English (`en-US`) voices: Microsoft David, Zira and Mark.
**French (France) and Spanish (Mexico) must be added on every computer that renders videos.**

| Language | Windows capability | Voices it adds (confirmed on UTAT022, 2026-11-11) |
| --- | --- | --- |
| French (France) | `Language.TextToSpeech~~~fr-FR~0.0.1.0` | Microsoft Hortense, Julie, Paul, plus Hortense Desktop |
| Spanish (Mexico) | `Language.TextToSpeech~~~es-MX~0.0.1.0` | Microsoft Sabina, Raul, plus Sabina Desktop |

The pipeline uses **Microsoft Mark** (en-US), **Microsoft Paul** (fr-FR) and **Microsoft Raul** (es-MX).
No restart was needed on UTAT022. A script version of the install below, with a log and a JSON
result, is `Install-AceVideoVoices.ps1` (`_Planning` `_generated/Sprint0017/TrainingVideos/ACE-001-Intro/`).

**Install with PowerShell (preferred, repeatable).** From an **elevated** PowerShell 7 session:

```powershell
$voiceCapabilities = @(
  'Language.TextToSpeech~~~fr-FR~0.0.1.0'
  'Language.TextToSpeech~~~es-MX~0.0.1.0'
)
foreach ($name in $voiceCapabilities) {
  $cap = Get-WindowsCapability -Online -Name $name
  if ($cap.State -ne 'Installed') { Add-WindowsCapability -Online -Name $name }
}
Get-WindowsCapability -Online -Name 'Language.TextToSpeech*' | Where-Object State -eq 'Installed' |
  Select-Object Name, State
```

This downloads from Windows Update, so it needs internet access, and it can take several minutes.
A restart or sign-out may be needed before the voices appear.

**Or install through Settings:** Settings → Time & language → Speech → Manage voices → Add voices,
then add French (France) and Spanish (Mexico). On 2026-11-11 on UTAT022, adding voices this way did
not leave the French or Spanish capability installed, so always run the check below afterwards. The
Settings page can also offer Narrator "natural" voices; those are separate app packages that
`System.Speech` cannot use.

**Verify** in a new, unelevated PowerShell 7 window:

```powershell
Add-Type -AssemblyName System.Speech
$s = New-Object System.Speech.Synthesis.SpeechSynthesizer
$s.GetInstalledVoices() | ForEach-Object { '{0} | {1}' -f $_.VoiceInfo.Name, $_.VoiceInfo.Culture }
$s.Dispose()
# Expected: at least one fr-FR voice and one es-MX voice, as well as the en-US voices
```

Record the change in the parity journal on the host where the voices were installed:

```powershell
Import-Module ATAP.Utilities.SystemParityMonitor.PowerShell

Add-ParityChangeEntry `
  -Category       WindowsFeatures `
  -Item           'Windows text-to-speech voices fr-FR and es-MX (Language.TextToSpeech capabilities)' `
  -OldValue       'en-US voices only' `
  -NewValue       'Language.TextToSpeech~~~fr-FR~0.0.1.0 and Language.TextToSpeech~~~es-MX~0.0.1.0 Installed; voices visible to System.Speech: <list them>' `
  -PeerHostName   'utat01' `
  -PeerActionKind Command `
  -PeerAction     'Run the elevated install in NewComputerSetup.md "(Optional) AceVideo narration voices", then the System.Speech check in a new shell, then Confirm-ParityChangeApplied.' `
  -Reason         'AceVideo narration in French and Spanish with local Windows voices.'
```

## Google Antigravity setup on a new Windows 11 computer

Use the steps in this section to install Google Antigravity on a new workstation and connect it to the current sprint's local repositories.

Use the [AI desktop app registration](#221-register-ai-desktop-apps-for-utat022-class-workstations)
to select the standalone App. Add the active sprint's approved repository folders
through the App's project controls. The configuration-file and lifecycle automation
below describes a proposed integration that requires a verified interface for the
installed App. [Google Antigravity project setup](https://www.antigravity.google/docs/getting-started)

### Install prerequisites

1. Install Google Antigravity using the vendor-supported installer or package source used by the team.
2. Sign in with the account used for development work.
3. Verify Git is installed and available on `PATH`.
4. Verify Visual Studio Code is installed and available on `PATH`.
5. Verify PowerShell 7 is installed and available on `PATH`.

### Repo discovery model

Antigravity should not be configured with a hard-coded list of repository paths because the workspace file changes every sprint.

Instead, the local configuration should be generated from the current sprint's `.code-workspace` file, for example:

```text
C:\Dropbox\whertzing\GitHub\Overview.Sprint.0007.code-workspace
```

Each new sprint creates a new workspace file, so the authoritative source for the repo list is the active sprint workspace file, not a static Antigravity configuration checked in once.

### Recommended configuration approach

Configure Antigravity so its list of connected repositories is rebuilt from the current workspace file whenever `SprintStartAgent` creates a new sprint workspace and whenever `SprintEndAgent` closes out a sprint.

Recommended pattern:

1. Keep a small generated Antigravity config file outside the repo or in a machine-local ignored path.
2. Have `SprintStartAgent` determine the active workspace file for the new sprint.
3. Parse the `folders` collection in that `.code-workspace` file.
4. Resolve each folder path to an absolute local path.
5. Rewrite the Antigravity repo connection file or invoke the Antigravity CLI/API to register those repos.
6. Optionally remove repos no longer present in the active sprint workspace.
7. Have `SprintEndAgent` either clear the repo list or switch Antigravity to the next active workspace, depending on the sprint workflow.

### PowerShell implementation guidance

Add or maintain a PowerShell helper that accepts the current workspace path and emits the repo list in the format expected by Antigravity.

Suggested contract:

```powershell
Set-AntigravityWorkspaceRepos `
  -WorkspacePath 'C:\Dropbox\whertzing\GitHub\Overview.Sprint.0007.code-workspace' `
  -AntigravityConfigPath "$env:LOCALAPPDATA\Google\Antigravity\repos.json"
```

Suggested behavior:

- Read the workspace file as JSON.
- Expand every entry under `folders`.
- Normalize relative paths against the workspace file directory.
- Preserve only paths that currently exist.
- Write the resolved repo list to the Antigravity configuration store.
- Make the script idempotent so `SprintStartAgent` and `SprintEndAgent` can run it repeatedly without duplicating entries.

### Example PowerShell sketch

```powershell
function Set-AntigravityWorkspaceRepos {
  [CmdletBinding()]
  param(
    [Parameter(Mandatory)]
    [string] $WorkspacePath,

    [Parameter(Mandatory)]
    [string] $AntigravityConfigPath
  )

  $workspace = Get-Content -Raw -Path $WorkspacePath | ConvertFrom-Json
  $workspaceDirectory = Split-Path -Parent $WorkspacePath

  $repoPaths = foreach ($folder in $workspace.folders) {
    $candidate = if ($folder.path -match '^[A-Za-z]:\\') {
      $folder.path
    }
    else {
      [System.IO.Path]::GetFullPath((Join-Path $workspaceDirectory $folder.path))
    }

    if (Test-Path -LiteralPath $candidate) {
      $candidate
    }
  }

  $repoPaths = $repoPaths | Sort-Object -Unique

  $payload = [ordered]@{
    generatedFromWorkspace = $WorkspacePath
    generatedOn = (Get-Date).ToString('s')
    repositories = @($repoPaths | ForEach-Object {
      [ordered]@{ path = $_ }
    })
  }

  $parent = Split-Path -Parent $AntigravityConfigPath
  if (-not (Test-Path -LiteralPath $parent)) {
    New-Item -ItemType Directory -Path $parent -Force | Out-Null
  }

  $payload | ConvertTo-Json -Depth 5 | Set-Content -Path $AntigravityConfigPath -Encoding utf8
}
```

### Agent integration points

`SprintStartAgent` should:

- Create the new sprint workspace file.
- Call `Set-AntigravityWorkspaceRepos` with that workspace file.
- Launch or refresh Antigravity if needed so it reloads the updated repo list.

`SprintEndAgent` should:

- Determine whether the sprint is being archived, replaced, or rolled forward.
- Either clear Antigravity's repo list, or repoint it to the next workspace file.
- Call the same helper so there is only one code path for repo synchronization.

### Maintenance note

Document the Antigravity integration in terms of an active workspace file and a generated local config, rather than naming a specific sprint file such as `Overview.Sprint.0007.code-workspace`, because that filename changes every sprint.

## (Optional) Headroom — AI Agent Context Compression

Headroom (`headroom-ai`, Apache-2.0, [chopratejas/headroom](https://github.com/chopratejas/headroom))
is a context-optimization layer for LLM agents. It compresses large tool outputs, logs,
search results, and traces so coding agents (Claude Code, Codex, Copilot) consume fewer
context tokens. It is delivered three ways, all of which this section installs/enables:

1. **MCP server** — exposes on-demand tools `headroom_compress`, `headroom_retrieve`,
   `headroom_stats` to Claude Code and Codex. **This is the primary, recommended mode.**
2. **Proxy** — a local server on port `8787` that transparently compresses provider
   traffic when an agent is launched through it (`headroom wrap claude|codex`).
3. **Library** — the Python compress API the MCP server calls internally.

Install Headroom only on workstations doing heavy agentic development. It is independent of
the SQL/ProGet/BuildMaster pipeline and can be skipped without affecting builds.

> **Compression engine note.** Headroom's semantic compression loads two ML models on first
> use — an `answerdotai/ModernBERT-base` embedding model (via `torch` / `sentence-transformers`)
> and a quantized `kompress-int8.onnx` model (via `onnxruntime`). **On CPU the first
> compression incurs a multi-minute cold model-load**, and steady-state compress latency is
> CPU-bound. A machine with an NVIDIA GPU should follow **Path B** below to run these models
> on the GPU. Choose exactly one path in §H.3.

### H.0 Decision: which path?

|                           | **Path A — CPU-only**              | **Path B — GPU-accelerated**                                 |
| ------------------------- | ---------------------------------- | ------------------------------------------------------------ |
| **Requires**              | Any x64 CPU                        | NVIDIA GPU (e.g. RTX 3080) + recent driver (CUDA 12.x class) |
| **Packages**              | `torch` (cpu build), `onnxruntime` | CUDA `torch` (`+cuXXX`), `onnxruntime-gpu`                   |
| **First compress**        | Multi-minute cold model load       | Seconds (after one-time model download)                      |
| **Steady-state compress** | CPU-bound (slow on large payloads) | GPU-accelerated                                              |
| **Proxy wrap overhead**   | ~550ms+/request (observed on CPU)  | Lower                                                        |
| **Use when**              | No NVIDIA GPU present              | NVIDIA GPU present — **preferred**                           |

Verify GPU presence before choosing:

```powershell
# Path B is available only if this prints a GPU. Otherwise use Path A.
nvidia-smi --query-gpu=name,memory.total,driver_version --format=csv,noheader
```

### H.1 Prerequisites (both paths)

These were required to build `headroom-ai[all]` from source on Windows + Python 3.11 (the
package builds native wheels for itself and `hnswlib`):

1. **Python 3.11** — already installed in Step 2.3 at `C:\Python311\` (do **not** use 3.14).
2. **Rust toolchain** — Headroom's native extension bootstraps Rust if absent; install it
   explicitly first to avoid a mid-install cert failure:

   ```powershell
   winget install Rustlang.Rustup --source winget
   # New shell, then verify:
   rustup --version; rustc --version; cargo --version
   ```

3. **Visual Studio Build Tools 2022 with the C++ workload** — provides `link.exe` / `cl.exe`
   needed to compile native wheels:

   ```powershell
   winget install Microsoft.VisualStudio.2022.BuildTools `
     --override "--quiet --add Microsoft.VisualStudio.Workload.VCTools --includeRecommended"
   ```

### H.2 Create the dedicated virtual environment (both paths)

Headroom is cross-workflow tooling, so it gets its **own reusable venv** — not `pipx`, and
not a project-scoped venv (e.g. the ManimVideoGenerator venv is intentionally left alone).

```powershell
& 'C:\Python311\python.exe' -m venv 'C:\Users\whertzing\.venvs\headroom'
$venvPy = 'C:\Users\whertzing\.venvs\headroom\Scripts\python.exe'

# truststore lets pip use the Windows certificate store (required on this network)
& $venvPy -m pip install --upgrade --use-feature=truststore pip setuptools wheel
```

### H.3 Install Headroom — choose ONE path

The native build needs the Visual C++ environment loaded and two network workarounds. This
helper loads `VsDevCmd.bat`, puts Cargo on `PATH`, and sets the cert workarounds for the
current shell — run it **before** the pip install in either path:

```powershell
$vsdev = 'C:\Program Files (x86)\Microsoft Visual Studio\2022\BuildTools\Common7\Tools\VsDevCmd.bat'
cmd.exe /d /s /c "call `"$vsdev`" -arch=x64 -host_arch=x64 && set" | ForEach-Object {
  if ($_ -match '^(.*?)=(.*)$') { Set-Item -Path ('Env:' + $matches[1]) -Value $matches[2] }
}
$env:PATH = 'C:\Users\whertzing\.cargo\bin;' + $env:PATH
$env:CARGO_HTTP_CHECK_REVOKE = 'false'   # Cargo hits CRYPT_E_NO_REVOCATION_CHECK against crates.io without this
$venvPy = 'C:\Users\whertzing\.venvs\headroom\Scripts\python.exe'
```

#### Path A — CPU-only

```powershell
& $venvPy -m pip install --use-feature=truststore 'headroom-ai[all]'

# Verify
& 'C:\Users\whertzing\.venvs\headroom\Scripts\headroom.exe' --help
& $venvPy -c "import headroom; print('headroom', headroom.__version__)"
```

This installs CPU builds (`torch ...+cpu`, CPU `onnxruntime`). Compression works but is
CPU-bound — expect a multi-minute first-compress while models load.

#### Path B — GPU-accelerated (NVIDIA)

Install Headroom the same way, then **replace** the two CPU ML packages with CUDA builds.
The default `headroom-ai[all]` pulls `torch ...+cpu` and CPU-only `onnxruntime`; neither
touches the GPU until swapped.

```powershell
# 1. Base install (same as Path A)
& $venvPy -m pip install --use-feature=truststore 'headroom-ai[all]'

# 2. Replace CPU torch with a CUDA build (cu124 shown — match your driver's CUDA level).
#    This is a large (~2.5 GB) download.
& $venvPy -m pip uninstall -y torch
& $venvPy -m pip install --use-feature=truststore torch --index-url https://download.pytorch.org/whl/cu124

# 3. Replace CPU onnxruntime with the GPU build so the kompress ONNX model can use CUDA.
& $venvPy -m pip uninstall -y onnxruntime
& $venvPy -m pip install --use-feature=truststore onnxruntime-gpu

# 4. Verify both ML stacks see the GPU
& $venvPy -c "import torch; print('torch', torch.__version__, 'cuda_available', torch.cuda.is_available(), 'device', torch.cuda.get_device_name(0) if torch.cuda.is_available() else 'N/A')"
& $venvPy -c "import onnxruntime as ort; print('ORT', ort.__version__, 'providers', ort.get_available_providers())"
```

Path B is correct when:

- `torch.cuda.is_available()` prints **`True`** and names your GPU, **and**
- `onnxruntime.get_available_providers()` includes **`CUDAExecutionProvider`**.

If either still reports CPU-only, the CUDA `torch` wheel or `onnxruntime-gpu` did not match
the installed CUDA runtime — re-check the driver's CUDA level (`nvidia-smi`) and pick the
matching `cuXXX` wheel index. There is **no Headroom CLI switch for the GPU**; GPU use is
entirely determined by which `torch` / `onnxruntime` packages are installed.

### H.3.1 ⚠ REQUIRED: pin the onnxruntime DLL (both paths) — prevents a fatal hang

**Symptom if skipped:** any Headroom compression hangs indefinitely (observed: a single
compression ran **24.8 minutes without completing**). It looks like a CPU/GPU/model
problem but is not.

**Root cause:** Headroom's Rust extension `headroom._core.detect_content_type` (the magika
content-type detector that the compression pipeline calls _first_, before any model) uses
the Rust `ort` crate, which by default tries to **locate/download its own onnxruntime**.
On this environment that probe blocks forever — the process sits at 0% CPU, 1 thread, no
completed network connection. It hangs on **every** input, even an 11-character string.
(Diagnosed with Python `faulthandler`, which pinpointed `content_router.py` →
`_detect_content` → the Rust call.)

**Fix:** point the `ort` crate at the onnxruntime DLL already installed in the venv via the
`ORT_DYLIB_PATH` environment variable. Set it **User-scope** so every Headroom process
inherits it — the logon proxy task, the MCP servers Claude Code / Codex spawn, and
interactive shells:

```powershell
$ortDll = 'C:\Users\whertzing\.venvs\headroom\Lib\site-packages\onnxruntime\capi\onnxruntime.dll'
[Environment]::SetEnvironmentVariable('ORT_DYLIB_PATH', $ortDll, 'User')
$env:ORT_DYLIB_PATH = $ortDll   # current shell too

# Verify the Rust detector now returns instantly instead of hanging
& 'C:\Users\whertzing\.venvs\headroom\Scripts\python.exe' -c "import time; from headroom._core import detect_content_type as d; t=time.time(); r=d('hello world'); print(f'{time.time()-t:.2f}s', r.content_type)"
# Expected: ~0.1s text   (NOT a hang)
```

After this fix, a 4,162-token build log compresses in **~0.5s cold / ~0s warm** (≈86% token
reduction) with all critical evidence preserved — versus the 24.8-minute hang without it.

> The §H.5 proxy task and §H.6 profile also set `ORT_DYLIB_PATH` explicitly as
> belt-and-suspenders for `-NoProfile` / service contexts. Setting it User-scope here is
> what makes it apply everywhere.

### H.3.2 Disable Headroom telemetry at user scope

Disable Headroom telemetry once at **User** scope so the setting is inherited by normal
PowerShell sessions, `headroom wrap ...` launches, MCP server processes, Claude Code,
Codex, and VS Code sessions started after the setting is applied:

```powershell
[Environment]::SetEnvironmentVariable('HEADROOM_TELEMETRY', 'off', 'User')
$env:HEADROOM_TELEMETRY = 'off'   # current shell too
```

`headroom proxy --no-telemetry` still appears in the scheduled task below as a
belt-and-suspenders guard. The user-scope environment variable is the setting that prevents
`headroom wrap codex` / `headroom wrap claude` from reporting telemetry as enabled when the
wrapper is launched from a fresh shell.

### H.4 Configure the Headroom MCP server (both paths) — primary mode

Register the **absolute venv path** (not a bare `headroom`, which is PATH-dependent and
fails to connect) as a user-scope stdio MCP server in both agents:

```powershell
$hrExe = 'C:\Users\whertzing\.venvs\headroom\Scripts\headroom.exe'

# Claude Code (user scope = all projects)
claude mcp add headroom -s user -- $hrExe mcp serve
claude mcp get headroom      # expect: Status: Connected

# Codex (global config: C:\Users\whertzing\.codex\config.toml)
& 'C:\Users\whertzing\AppData\Local\OpenAI\Codex\bin\<build-id>\codex.exe' mcp add headroom -- $hrExe mcp serve
```

Restart any running Claude Code / Codex session so the new server is picked up, then run
`/mcp` in each to confirm `headroom_compress`, `headroom_retrieve`, `headroom_stats` appear.

### H.5 Proxy autostart at logon (both paths) — optional wrap mode

The proxy backs `headroom wrap claude|codex|copilot` and any editor/app that can be pointed
at an OpenAI-compatible or Anthropic-compatible base URL. Run it as a **hidden,
telemetry-disabled** logon scheduled task that logs to
`C:\Users\whertzing\.headroom\proxy.log`.

Headroom writes nothing to a log file on its own — a bare Scheduled Task would silently
discard its stdout/stderr — so the task must redirect output explicitly. A `cscript`/VBScript
wrapper launches it with **no visible console window** (a plain `cmd`/`pwsh` action flashes
and steals foreground focus). The VBScript writes a one-line batch that sets
`HEADROOM_TELEMETRY=off` and passes `--no-telemetry`:

```powershell
$headroomDir = 'C:\Users\whertzing\.headroom'
New-Item -ItemType Directory -Path $headroomDir -Force | Out-Null
$vbs = Join-Path $headroomDir 'Start-HeadroomProxy.vbs'

@'
Set objShell = CreateObject("WScript.Shell")
Set objFSO = CreateObject("Scripting.FileSystemObject")
batchPath = "C:\Users\whertzing\.headroom\headroom_proxy_run.bat"
Set objFile = objFSO.CreateTextFile(batchPath, True)
objFile.WriteLine("@echo off")
objFile.WriteLine("set HEADROOM_TELEMETRY=off")
objFile.WriteLine("C:\Users\whertzing\.venvs\headroom\Scripts\headroom.exe proxy --port 8787 --no-telemetry >> ""C:\Users\whertzing\.headroom\proxy.log"" 2>&1")
objFile.Close()
objShell.Run batchPath, 0, False   ' 0 = hidden window
'@ | Set-Content -LiteralPath $vbs -Encoding ASCII

$action  = New-ScheduledTaskAction -Execute 'cscript.exe' -Argument "`"$vbs`""
$trigger = New-ScheduledTaskTrigger -AtLogOn
$settings = New-ScheduledTaskSettingsSet `
  -ExecutionTimeLimit (New-TimeSpan -Hours 0) `
  -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1) -DontStopOnIdleEnd

# Replace any old task with the current hidden/telemetry-off definition.
Unregister-ScheduledTask -TaskName 'Headroom Proxy' -Confirm:$false -ErrorAction SilentlyContinue
Register-ScheduledTask -TaskName 'Headroom Proxy' -Action $action -Trigger $trigger `
  -Settings $settings -RunLevel Highest `
  -Description 'Headroom context compression proxy on port 8787 (hidden, telemetry off)'

# Start now and confirm
Start-ScheduledTask -TaskName 'Headroom Proxy'
Start-Sleep -Seconds 5
if (netstat -ano | Select-String ':8787.*LISTENING') { 'Proxy listening on 8787' }

# Confirm telemetry is disabled
(curl http://127.0.0.1:8787/stats | ConvertFrom-Json).telemetry.enabled   # expect: False
```

> **Why not a direct `headroom.exe proxy` task action?** The proxy runs in the foreground
> until killed; a Scheduled Task whose action is the proxy never reports "completed" and can
> trip the execution-time limit. The VBScript launches it detached and exits immediately, so
> the task completes while the proxy keeps running.
>
> **Scope-creep (SC-0171):** the inline VBScript + task registration above should be
> replaced by a reusable `Register-HeadroomProxyTask.ps1` function in
> `ATAP.Utilities.BuildTooling.PowerShell/public/`; this doc will then call that function.

### H.6 PowerShell profile additions (both paths)

`CurrentUserAllHostsV7CoreProfile.ps1` adds a `headroom` function (so the venv CLI resolves
from any shell) and a startup warning when the proxy is not listening:

```powershell
function headroom { & "C:\Users\whertzing\.venvs\headroom\Scripts\headroom.exe" @args }

if (-not (netstat -ano 2>$null | Select-String ":8787.*LISTENING")) {
  Write-Warning "Headroom proxy is NOT running on port 8787. Start with: headroom proxy --port 8787"
}
```

### H.7 Automatically use Headroom with agent CLIs, apps, and VS Code extensions

Headroom can fully auto-wrap **CLI processes** because the wrapper controls their launch
environment. Desktop apps and VS Code extensions are different: they usually run in their
own host process and often ignore `OPENAI_BASE_URL` / `ANTHROPIC_BASE_URL`. For those,
Headroom works only when the app/extension exposes a custom base URL, "Bring Your Own Key (BYOK)" provider, or
compatible local-proxy setting.

Recommended baseline:

```powershell
# Run once per user profile.
$codexBin = "$env:LOCALAPPDATA\OpenAI\Codex\bin"
$headroomBin = "$env:USERPROFILE\.venvs\headroom\Scripts"
$userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
$wanted = @($headroomBin, $codexBin)
$entries = @($userPath -split ';' | Where-Object { $_ })
foreach ($entry in $wanted) {
  if ($entries -notcontains $entry) { $userPath = "$entry;$userPath" }
}
[Environment]::SetEnvironmentVariable('Path', $userPath, 'User')

[Environment]::SetEnvironmentVariable('HEADROOM_TELEMETRY', 'off', 'User')
[Environment]::SetEnvironmentVariable('OPENAI_BASE_URL', 'http://127.0.0.1:8787/v1', 'User')
[Environment]::SetEnvironmentVariable('ANTHROPIC_BASE_URL', 'http://127.0.0.1:8787', 'User')
```

Open a new PowerShell after setting PATH/environment variables, then verify:

```powershell
Get-Command headroom
Get-Command codex
curl http://127.0.0.1:8787/stats
```

CLI launch commands:

```powershell
# Claude Code CLI
headroom wrap claude --no-serena --no-mcp --no-proxy

# Codex CLI
headroom wrap codex --no-serena --no-mcp --no-proxy

# GitHub Copilot CLI
headroom wrap copilot --no-proxy -- --model claude-sonnet-4-20250514
```

Use `--no-proxy` only when the `Headroom Proxy` scheduled task is already listening on
`127.0.0.1:8787`. Use `--no-mcp` for Claude Code / Codex after §H.4 has registered MCP with
the absolute venv path. Use `--no-serena` unless `uvx` has been installed and Serena MCP is
intentionally enabled.

Desktop app / VS Code extension handling:

| Client surface                         | Headroom approach                                                                                                                                                                                                                                                                                                                             |
| -------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Claude Code CLI                        | Fully auto-wrap with `headroom wrap claude ...`.                                                                                                                                                                                                                                                                                              |
| Codex CLI                              | Fully auto-wrap with `headroom wrap codex ...`; ensure `C:\Users\whertzing\AppData\Local\OpenAI\Codex\bin` is on `PATH`.                                                                                                                                                                                                                      |
| GitHub Copilot CLI                     | Fully auto-wrap with `headroom wrap copilot ...`; requires the `copilot` CLI on `PATH` and a model/provider supported by Copilot CLI BYOK mode.                                                                                                                                                                                               |
| Codex desktop app                      | Prefer MCP tools only. Do **not** keep a global Headroom provider/base URL override in `C:\Users\whertzing\.codex\config.toml`; it can make the app show only conversations created under `model_provider = headroom`. Use the wrapped Codex CLI for guaranteed proxy routing.                                                                |
| Claude desktop app                     | Only route through Headroom if the app exposes a custom Anthropic base URL or inherits `ANTHROPIC_BASE_URL`; otherwise use Claude Code CLI for guaranteed routing.                                                                                                                                                                            |
| VS Code launched from shell            | Launch from a shell that has `OPENAI_BASE_URL`, `ANTHROPIC_BASE_URL`, and `HEADROOM_TELEMETRY=off`: `code <workspace>`. This only helps extensions that actually inherit and honor those variables.                                                                                                                                           |
| GitHub Copilot VS Code extension       | Do **not** assume it is wrapped. The first-party extension may use GitHub-hosted Copilot endpoints and may ignore OpenAI/Anthropic base URL variables. Use Copilot CLI through `headroom wrap copilot` for guaranteed Headroom routing, or configure BYOK/custom-model base URL only if the installed extension version exposes that setting. |
| Cline VS Code extension                | Run `headroom wrap cline --no-proxy`, then configure Cline's API Base URL in VS Code settings to `http://127.0.0.1:8787/v1` for OpenAI-compatible mode or the matching Anthropic-compatible URL if using Anthropic mode.                                                                                                                      |
| Continue VS Code / JetBrains extension | Run `headroom wrap continue --no-proxy`, then set each model's `apiBase` in `.continue/config.json` / `.continue/config.yaml` to the Headroom proxy URL.                                                                                                                                                                                      |
| Cursor app                             | Run `headroom wrap cursor --no-proxy`, then set Cursor's OpenAI override base URL to `http://127.0.0.1:8787/v1`.                                                                                                                                                                                                                              |

For app/extension surfaces, the acceptance test is not "the app launched" - it is "the proxy
saw traffic":

```powershell
curl http://127.0.0.1:8787/stats
headroom perf --hours 1
```

If the request counters do not change while using a surface, that surface is not routed
through Headroom yet. Prefer the wrapped CLI for guaranteed savings.

#### H.7.1 Codex desktop conversation visibility incident

On 2026-06-03, after `headroom wrap codex` was made to work for the Codex CLI, the Codex
desktop app showed `No Chats` for projects that still had conversation history. The
conversations were not deleted. They were still present in
`C:\Users\whertzing\.codex\state_5.sqlite` under the normal `openai` provider. The new
desktop sessions were being created under `model_provider = headroom`, so the app sidebar
was effectively showing the wrong provider slice.

The risky config injected by the wrapper was at the top of
`C:\Users\whertzing\.codex\config.toml`:

```toml
# --- Headroom proxy (auto-injected by headroom wrap codex) ---
model_provider = "headroom"
openai_base_url = "http://127.0.0.1:8787/v1"
# --- end Headroom ---
```

The repair was:

1. Confirm the old conversations existed in `state_5.sqlite`, grouped mostly under
   `model_provider = openai`.
2. Back up `C:\Users\whertzing\.codex\config.toml`.
3. Remove only the global Headroom provider/base URL override shown above.
4. Keep `[mcp_servers.headroom]` intact so the MCP tools still load.
5. Fully quit and restart the Codex desktop app.

Do not use the Codex desktop app as the primary Headroom proxy surface until Codex exposes a
provider override that does not partition or hide existing conversation history. Use
`headroom wrap codex` for the CLI and MCP tools for the desktop app.

### H.8 Daily usage and verification

- **MCP (default):** in Claude Code / Codex, run `/mcp`, then ask the agent to compress a
  large log or search result; retrieve the original with `headroom_retrieve <hash>` when
  exact line-level evidence is needed. Compress for triage/summary; **retrieve originals
  before exact edits or claims** — do not compress source files you are about to edit.
- **Wrap (optional):** `headroom wrap claude` / `headroom wrap codex` /
  `headroom wrap copilot` routes supported CLI provider traffic through the proxy for
  automatic compression.
- **Metrics:** `headroom perf --hours 1`, or the proxy endpoints `GET /stats` and
  `GET /stats-history` on `http://127.0.0.1:8787`.

### H.9 Troubleshooting

| Symptom                                                    | Cause / Fix                                                                                                                                                                                                                                                                                                                                                                                                                                 |
| ---------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| MCP server shows "failed to connect"                       | Registered as bare `headroom` (PATH-dependent). Re-add with the absolute `...\.venvs\headroom\Scripts\headroom.exe` path.                                                                                                                                                                                                                                                                                                                   |
| Codex desktop shows `No Chats` after `headroom wrap codex` | Check `C:\Users\whertzing\.codex\config.toml` for a global `model_provider = "headroom"` / `openai_base_url = "http://127.0.0.1:8787/v1"` override. Back up the file, remove only that override, keep `[mcp_servers.headroom]`, then fully restart Codex. Confirm history still exists with Python's built-in `sqlite3` module by querying `C:\Users\whertzing\.codex\state_5.sqlite` and grouping `threads` by `model_provider` and `cwd`. |
| `headroom wrap codex` reports telemetry enabled            | Set `[Environment]::SetEnvironmentVariable('HEADROOM_TELEMETRY', 'off', 'User')`, open a fresh shell, and relaunch.                                                                                                                                                                                                                                                                                                                         |
| `headroom wrap codex` says `codex` not found               | Add `C:\Users\whertzing\AppData\Local\OpenAI\Codex\bin` to user `PATH`, open a fresh shell, and verify `Get-Command codex`.                                                                                                                                                                                                                                                                                                                 |
| App or VS Code extension shows no proxy traffic            | It is not inheriting or honoring the proxy base URL. Configure the extension's custom base URL/BYOK setting if available; otherwise use the wrapped CLI.                                                                                                                                                                                                                                                                                    |
| First compression hangs for minutes                        | CPU model cold-load (Path A). Expected once per process; switch to **Path B** for GPU.                                                                                                                                                                                                                                                                                                                                                      |
| `headroom_retrieve` returns nothing                        | Local/proxy retention window expired — reacquire the original content.                                                                                                                                                                                                                                                                                                                                                                      |
| `pip` cert errors during install                           | Add `--use-feature=truststore` (Windows cert store).                                                                                                                                                                                                                                                                                                                                                                                        |
| Cargo `CRYPT_E_NO_REVOCATION_CHECK`                        | Set `CARGO_HTTP_CHECK_REVOKE=false` before the install (see §H.3).                                                                                                                                                                                                                                                                                                                                                                          |
| `link.exe` / `cl.exe` not found                            | Load `VsDevCmd.bat` (§H.3) so the MSVC toolchain is on PATH.                                                                                                                                                                                                                                                                                                                                                                                |
| Path B still CPU-only                                      | CUDA `torch` / `onnxruntime-gpu` mismatch with driver CUDA level; reinstall the matching `cuXXX` wheel.                                                                                                                                                                                                                                                                                                                                     |
| Proxy window flashes / steals focus                        | Use the `cscript` VBScript wrapper (§H.5), not a `cmd`/`pwsh` task action.                                                                                                                                                                                                                                                                                                                                                                  |
