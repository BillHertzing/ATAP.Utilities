# Release notes

## 0.1.7

- `Resolve-PlanningWorktreeRoot`, called outside a sprint folder, takes the Overview
  workspace file of the highest sprint number (SC-0278). It no longer prefers the old
  spelling `Overview.Sprint.NNNN` over `Overview.SprintNNNN`, nor the newest file.
- An unreadable, contradictory or conflicting file of the highest sprint is reported. The
  command never uses an older sprint instead. As before, it returns the stable worktree
  (`IsSprint` is false) when that file names no `_Planning` worktree with an inbox.
- Inside a sprint folder the sprint of that folder still decides. Workspace files that name
  different `_Planning` worktrees for it are reported instead of taking the newest file.

## 0.1.6

- Fixed `Invoke-GitCommit` dropping the source deletion of a staged `git mv`.
  Path discovery now uses `git diff --name-only --no-renames`, so both sides of a
  rename are listed (Ace commits 893eab7 and 8c2e954 lost their deletions).
- A rename is kept in one commit. An explicit group that names only one side
  stops and names both paths, because Git also pairs unrelated files that look
  alike; `-AcceptRenamePartner` adds the other side. Automatic grouping files the
  source under the destination's scope.
- Git's warnings, such as the line-ending warning, no longer enter the parsed
  path lists. Git's error text is still shown when a command fails.
- A group path that names a changed file or folder is taken literally, and paths
  are staged literally, so `x[1].txt` no longer selects `x1.txt`.
- `-WhatIf` no longer unstages. Names with accented letters and a subfolder as
  `-RepoPath` work.
- Added three Pester cases for a `git mv`: within one scope, across scopes, and
  an explicit group naming only the destination. The unfixed function fails all three.
- Aligned the manifest `ModuleVersion` with `version.json`.

## 0.1.3

- Promoted `Resolve-PlanningWorktreeRoot` to a child-only public dependency
  contract for the PlanningSession extraction.
- The compatibility parent continues to hide this helper from its legacy
  export surface.
- Moved all nine resolver contexts into the GitWorktree-owned unit suite.

## 0.1.2

- Corrected the promoted-test import contract so the harness tests its supplied
  package manifest without loading a duplicate module.
- Released through all five tiers and installed AllUsers with fourteen exports.

## 0.1.1

- Split both public poller Git helpers into distinct command files so package
  generation preserves all fourteen exports.
- Burned after Development testing found six duplicate-module failures in the
  promoted-test fixture.

## 0.1.0

- Created the GitWorktree child scaffold and moved all frozen implementation batches.
- Preserved the parent `Start-LocalPowerShellModuleBuildMasterPoller` contract with one interim export pending the BuildMaster file split, for fourteen explicit child exports total.
- Burned after its Development artifact exposed only twelve commands.
- Declared Common 0.1.5 as the minimum child dependency.
- Added stable-release NBGV metadata and the Task 13.72.1 scaffold contract.
