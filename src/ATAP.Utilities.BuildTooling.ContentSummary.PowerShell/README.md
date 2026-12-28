# ATAP.Utilities.BuildTooling.ContentSummary.PowerShell

Version 0.1.11 adds the documentation keyword dictionary (see [Keyword dictionary](#keyword-dictionary)). Since 0.1.10 the module is packaged as a self-contained flattened `.psm1`. All public and
private function definitions used by inventory validation, capture acknowledgement, SQL
adapters, and deterministic generation are embedded in that file; an installed package
does not dot-source the repository's `public` or `private` directories. Returned SQL adapter closures bind their private module commands before leaving
the module session, so callers can invoke those closures from an installed package. Capture
SHA-256 fields cross the SqlClient boundary as exact 32-byte `System.Byte[]` values; an
allowed null binary value remains null until parameter execution converts it to `DBNull`. For summarized
rows, exactly one of `SafeSummaryText` and `SafeLocator` remains non-null through the final
SQL parameter boundary; the unused payload is sent as `DBNull`.

This module supplies production retrieval and harvesting commands:

- `Get-ContentSummary`, the narrow compatibility client used by the
  `gather-content-summary` agent.
- `Invoke-ContentSummaryHarvest`, the deterministic ingestion boundary that observes,
  normalizes, classifies, redacts, summarizes, and submits one source artifact through
  injected generator and repository operations.
- `New-ContentSummarySqlAdapterSet`, which binds harvesting only to controlled
  V00100/V00120 procedures through an already-open Microsoft.Data.SqlClient connection.
- `Read-ContentSummaryRepositoryInventory` and `Invoke-ContentSummaryRepositoryInventory`,
  which hash-verify caller-authored identities and provision them with `WhatIf` support.
- `New-ContentSummaryDeterministicSafeSummaryGenerator`, which derives a bounded prefix
  only from safe input and never invents identifiers or fallback content.

`Get-ContentSummary` sends only `tags`, `depth`, `width`, and `instance` to AceOutpost.
It uses ambient Windows Integrated Authentication with the current identity. SQL access
and explicit credential or secret resolution are outside the client.

The endpoint is resolved through ATAP configuration keys
`AceOutpost:Ingestion:Scheme`, `AceOutpost:Ingestion:Host`,
`AceOutpost:Ingestion:Port`, and `AceOutpost:Ingestion:Path`. Explicit cmdlet parameters have
highest priority. Scheme defaults to `https`, host to `localhost`, and path to
`/api/v1/gather-content`. No port is embedded as a fallback; use the active deployed binding through ATAP configuration or the explicit parameter (currently `50010` on UTAT022).

Only `https` and the loopback names/addresses `localhost`, `127.0.0.1`, and `::1` are accepted.
Certificate validation is never bypassed. Redirects and proxies are disabled. Connection
timeouts are 30 seconds; PowerShell versions exposing a separate operation timeout also
use 30 seconds for that timeout. Every actual invocation is recorded through
`Write-GatherCallRecord`; the full returned `items` collection is not written to that record.
Each logical invocation sends a fresh UUID in the `Idempotency-Key` HTTP header. The key is
not added to the JSON body, persisted by this module, or reused for a separate invocation.

The client returns exactly `agent`, `status`, `query`, `items`, `truncated`, and
`error`. AceOutpost `Success` is normalized to `status=ok` only after the echoed query
and every item pass structural and type validation. An authorized empty response remains
`ok` with no items, no truncation, and no error. Malformed, mismatched, or
secret-canary-bearing responses return no items and a stable safe error. Server error
codes, correlation IDs, and observed HTTP status are retained when their envelope is valid.
A legacy `NotImplemented` response remains distinguishable through marker and blocker data
inside `error` and the mandatory gather-call record; no fallback content is fabricated.

`Invoke-ContentSummaryHarvest` performs no source discovery, model invocation, or durable
write implicitly. Callers inject each operation. Source text is classified and redacted
locally before generator egress, and the repository operation receives only the canonical
safe envelope.

Production inventory JSON is byte-bound by a required lowercase SHA-256. It carries
lowercase D-format durable UUIDs, an existing canonical Git worktree root, a
credential-free HTTPS origin URI with matching observation evidence, and any
database-principal authorizations. The module never creates UUIDs, tags, principals, or
repository content. Tags are assigned after capture through
`AssignContentSummaryVersionTag`, using an existing effective `TagId`, caller-supplied
`TagAssignmentId`, and the captured `ContentSummaryVersionId`.

```powershell
Get-ContentSummary -Tags @('schema', 'migration') -Port 50010
```

## Keyword dictionary

The keyword dictionary indexes every `.md` and `.txt` document in the ATAP worktrees against
a controlled vocabulary of keywords, each in one facet (Database, CodeFiles, BuildTools,
DevProcess, Assets, GitHubSite, AIAgents, Infrastructure, CapabilityHorizon). This module owns
the vocabulary, the build, and the lookup functions. It replaces the standalone
`Build-KeywordDictionary.ps1` (task KWD-01) that lived in `_Planning`.

| Function | Purpose |
| --- | --- |
| `Get-KeywordDictionaryEntry` | Returns the facet, patterns, source and document count of each given keyword; optionally the documents (`-IncludeDocuments`) and per-section hits (`-IncludeSections`) |
| `Find-KeywordDictionaryKeyword` | Returns the keywords whose patterns occur in the given text, for example tag codes or a document |
| `Get-KeywordDictionaryFacet` | Lists the facets and the keywords in each |
| `Invoke-KeywordDictionaryBuild` | Rebuilds the dictionary files from the configured repositories (about two minutes) |

### Files

- The vocabulary ships with the module as `Resources\KeywordDictionary\Keywords.json`. Each
  keyword has an `id`, a `facet`, case-insensitive .NET regex `patterns`, and a `source`.
  To add a keyword, edit this file, release the module, and rebuild the dictionary.
- The build writes four files to the dictionary folder: `KeywordDictionary.json` (each document,
  its hits per keyword and section, and its top TF-IDF terms), `InvertedIndex.csv` (keyword to
  documents), `CandidateKeywords.csv` (frequent terms the vocabulary does not cover), and
  `Facets.md` (a summary). The first three are deterministic for unchanged inputs.

### Configuration

Every location resolves through `Get-PVal`. An explicitly bound parameter wins, then the ATAP
settings, then the module default. The settings live in one nested hashtable under the key
named by `KeywordDictionaryConfigRootKey` (ATAP.Utilities.ConfigRootKeys.PowerShell 0.1.21+),
set by the ATAP.IAC fragment `HostSettings.IAC.Fragment.ContentSummary.ps1`:

| Setting | Parameter | Default |
| --- | --- | --- |
| `KeywordDictionary.Path` | `-DictionaryPath` | none; required for lookups and the build |
| `KeywordDictionary.KeywordsPath` | `-KeywordsPath` | the vocabulary shipped with the module |
| `KeywordDictionary.RepositoryRoots` | `-RepositoryRoot` | none; required for the build |

During a sprint, `Path` and `RepositoryRoots` name the sprint worktrees; outside a sprint they
name the stable worktrees. The sprint boundary retargets them. Every path must be fully
qualified, and a missing or nonexistent required location fails closed with `KWD-CONFIG-001`.

### Errors

| Code | Meaning |
| --- | --- |
| `KWD-CONFIG-001` | A location is not configured, not fully qualified, or does not exist |
| `KWD-VOCAB-001` | The vocabulary is not valid JSON, or an id, facet or pattern is invalid |
| `KWD-INDEX-001` | `InvertedIndex.csv` is missing, has the wrong header, or its counts disagree |
| `KWD-DOCS-001` | `KeywordDictionary.json` is missing or malformed |
| `KWD-ARG-001` | A `-Facet` value is not in the vocabulary |

An unknown keyword passed to `Get-KeywordDictionaryEntry` is not fatal: it writes a
non-terminating error with ErrorId `KeywordDictionaryKeywordNotFound`, and the other
keywords are still returned.

### Examples

```powershell
# Facet, patterns and document count for some keywords
Get-KeywordDictionaryEntry -Keyword 'Migration', 'BuildMaster'

# Which documents mention a keyword, and in which sections
Get-KeywordDictionaryEntry -Keyword 'Plugin' -IncludeSections |
  Select-Object -ExpandProperty Documents |
  Select-Object Repository, Path, Hits, @{ n = 'Headings'; e = { $_.Sections.Heading -join '; ' } }

# Map tag codes or free text onto existing keywords
'Flyway migration', 'BuildMaster plan' | Find-KeywordDictionaryKeyword

# All keywords of one facet
(Get-KeywordDictionaryFacet -Facet CodeFiles).Keywords | Get-KeywordDictionaryEntry

# Rebuild the configured dictionary
Invoke-KeywordDictionaryBuild
```
