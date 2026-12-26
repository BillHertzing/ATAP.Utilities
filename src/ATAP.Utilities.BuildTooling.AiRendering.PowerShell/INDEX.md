# AiRendering module index

## Public commands

- `Build-AgentSpecificPerRepository`
- `Build-AGENTSPerRepository` — sole writer of repo `AGENTS.md`; composes AI-LOCAL,
  AI-CORE, and (Task 13.76.b) AI-AGENT-CODEX. See ReadMe "AGENTS.md composition".
- `Build-AIInstructionsPerRepository`
- `Build-CLAUDEPerRepository`
- `Build-DocumentationOverview` — read-only catalog, unresolved-link report, summary and
  statistics for tracked documentation across repository roots.
- `Convert-DiagramsToImages`
- `Get-NumberOfFailingTestsFromTRX`
- `Invoke-FailureAcknowledgedGate`
- `Reset-DownstreamToSharedVSCodeMain`
- `Set-ClaudeSettingsSymlink`
- `Test-FailureAcknowledgedGate`
- `Test-PairedAgentTextSuite`

## Private helpers

- `Get-AICoreInstructionBody` — composes the shared core body from the canonical source.
- `Get-SprintOverviewWorkspaceFile` — finds the Overview workspace of the highest sprint
  for the four instruction builders (SC-0278).

## Assets

- `Resources/FailureAcknowledged.schema.json`
- `tests/Unit/InstructionDistributorContract.Sprint0016.Tests.ps1` — current
  no-base manifest, error propagation and repeat-run stability; see ReadMe
  "Instruction distributor contract" for the canonical renderer input.

## Boundary

SC-0246 still owns the future relocation of the ten SharedVSCode `.ai/tools`
PowerShell files. This module contains only BuildTooling workflow support and does
not claim those files.
