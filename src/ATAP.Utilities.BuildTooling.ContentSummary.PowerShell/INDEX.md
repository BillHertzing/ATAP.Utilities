# ContentSummary module index

- `public/Get-ContentSummary.ps1` — loopback-only HTTPS client for the versioned AceOutpost
  gather-content REST endpoint with ambient Windows authentication, complete response
  validation, safe error/correlation mapping, and no-fabrication behavior.
- `public/Invoke-ContentSummaryHarvest.ps1` — deterministic source observation,
  classification/redaction, summary generation, and canonical repository submission.
- `private/*.ps1` — ContentSummary hashing, source normalization, redaction, safe error,
  and canonical harvest-envelope helpers.
- `tests/Unit/Get-ContentSummary.Tests.ps1` — isolated contract tests with mocked REST and
  recorder boundaries, including real, empty, error, cancellation, and invalid-response cases.
- `tests/Unit/Invoke-ContentSummaryHarvest.Tests.ps1` — isolated harvester contract,
  security, replay, and failure tests.
- `public/Get-KeywordDictionaryEntry.ps1` — keyword lookup: facet, patterns, source, document
  count, and optionally documents and per-section hits.
- `public/Find-KeywordDictionaryKeyword.ps1` — finds the vocabulary keywords that occur in text.
- `public/Get-KeywordDictionaryFacet.ps1` — lists facets and their keywords.
- `public/Invoke-KeywordDictionaryBuild.ps1` — rebuilds `KeywordDictionary.json`,
  `InvertedIndex.csv`, `CandidateKeywords.csv` and `Facets.md` (replaces the KWD-01
  `Build-KeywordDictionary.ps1`).
- `private/*KeywordDictionary*.ps1` — location resolution through `Get-PVal`, vocabulary,
  inverted-index and document readers, and the build's scan and writer helpers.
- `Resources/KeywordDictionary/Keywords.json` — the shipped keyword vocabulary.
- `tests/Unit/KeywordDictionary.Tests.ps1` — build, lookup, validation, settings-resolution and
  module-rule tests against a small vocabulary and two temporary repositories.
- `tests/Package/ContentSummaryPackageOnly.Tests.ps1` — builds and expands the immutable
  package outside Dropbox, then verifies its flattened function surface, runtime inventory path,
  and a keyword dictionary build and lookup using only the packaged vocabulary.
- `README.md` — configuration, security boundary, keyword dictionary, and usage notes.
- `ReleaseNotes.md` and `version.json` — version history and package version source.
