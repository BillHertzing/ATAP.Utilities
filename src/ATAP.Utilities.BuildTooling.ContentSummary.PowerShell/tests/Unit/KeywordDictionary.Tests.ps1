BeforeAll {
  $script:moduleRoot = Split-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -Parent
  $script:moduleName = 'ATAP.Utilities.BuildTooling.ContentSummary.PowerShell'
  Import-Module -Name 'PSFramework' -MinimumVersion '1.14.457' -Force
  Remove-Module -Name $script:moduleName -Force -ErrorAction SilentlyContinue
  Import-Module -Name (Join-Path $script:moduleRoot "$($script:moduleName).psd1") -Force -ErrorAction Stop

  $script:utf8 = [Text.UTF8Encoding]::new($false)
  function script:Write-TestFile([string] $Path, [string] $Text) {
    [void](New-Item -ItemType Directory -Path (Split-Path $Path -Parent) -Force)
    [IO.File]::WriteAllText($Path, $Text, $script:utf8)
  }

  # A small vocabulary: two facets, three keywords.
  $script:keywordsPath = Join-Path $TestDrive 'vocab\Keywords.json'
  Write-TestFile $script:keywordsPath @'
{
  "schemaVersion": "1.0",
  "facets": ["Database", "BuildTools"],
  "keywords": [
    {"id": "Migration", "facet": "Database", "patterns": ["\\bmigrations?\\b", "\\bFlyway\\b"], "source": "test"},
    {"id": "Tags", "facet": "Database", "patterns": ["\\btags?\\b"], "source": "test"},
    {"id": "BuildMaster", "facet": "BuildTools", "patterns": ["\\bBuildMaster\\b"], "source": "test"}
  ]
}
'@

  # Two tiny repositories to index.
  $script:repoA = Join-Path $TestDrive 'repos\RepoA'
  $script:repoB = Join-Path $TestDrive 'repos\RepoB'
  Write-TestFile (Join-Path $script:repoA 'docs\Design.md') "# Design`n`nIntro text.`n`n## Database`n`nA Flyway migration adds the tag table.`n`n``````text`n# not a heading inside a fence`n``````"
  Write-TestFile (Join-Path $script:repoA 'notes.txt') "Release notes`nBuildMaster runs the migrations."
  Write-TestFile (Join-Path $script:repoA '_generated\out.md') '# Generated BuildMaster report'
  Write-TestFile (Join-Path $script:repoA '.claude\rules\x.md') '# Mirror BuildMaster'
  Write-TestFile (Join-Path $script:repoA 'bin\skip.md') '# bin BuildMaster'
  Write-TestFile (Join-Path $script:repoB 'ReadMe.md') "# Repo B`n`nNothing relevant here."
  $script:repos = [ordered]@{ 'RepoA' = $script:repoA; 'RepoB' = $script:repoB }

  # Build once; the lookup tests read this output.
  $script:dictionaryPath = Join-Path $TestDrive 'dictionary'
  [void](New-Item -ItemType Directory -Path $script:dictionaryPath -Force)
  $script:buildResult = Invoke-KeywordDictionaryBuild -DictionaryPath $script:dictionaryPath -KeywordsPath $script:keywordsPath -RepositoryRoot $script:repos -Confirm:$false
}

AfterAll {
  Remove-Module -Name $script:moduleName -Force -ErrorAction SilentlyContinue
}

Describe 'Invoke-KeywordDictionaryBuild' -Tag 'Unit', 'KeywordDictionary' {
  It 'Build_TwoRepositories_IndexesOnlyUnprunedDocuments' {
    $script:buildResult.Documents | Should -Be 3
    $script:buildResult.Keywords | Should -Be 3
    $script:buildResult.Skipped | Should -Be 0
    $json = Get-Content -LiteralPath (Join-Path $script:dictionaryPath 'KeywordDictionary.json') -Raw | ConvertFrom-Json
    @($json.documents.path) | Should -Be @('docs/Design.md', 'notes.txt', 'ReadMe.md')
  }

  It 'Build_WritesAllFourFiles' {
    foreach ($name in 'KeywordDictionary.json', 'InvertedIndex.csv', 'CandidateKeywords.csv', 'Facets.md') {
      Join-Path $script:dictionaryPath $name | Should -Exist
    }
  }

  It 'Build_SectionsIgnoreHeadingsInsideFences' {
    $json = Get-Content -LiteralPath (Join-Path $script:dictionaryPath 'KeywordDictionary.json') -Raw | ConvertFrom-Json
    $design = $json.documents | Where-Object path -EQ 'docs/Design.md'
    $design.title | Should -Be 'Design'
    $migration = $design.keywords | Where-Object id -EQ 'Migration'
    $migration.hits | Should -Be 2
    @($migration.sections.heading) | Should -Be @('Database')
    $migration.sections[0].line | Should -Be 5
  }

  It 'Build_TextFileTitleIsFirstLine' {
    $json = Get-Content -LiteralPath (Join-Path $script:dictionaryPath 'KeywordDictionary.json') -Raw | ConvertFrom-Json
    ($json.documents | Where-Object path -EQ 'notes.txt').title | Should -Be 'Release notes'
  }

  It 'Build_IncludeGenerated_IndexesGeneratedFolder' {
    $out = Join-Path $TestDrive 'dictionary-generated'
    [void](New-Item -ItemType Directory -Path $out -Force)
    $result = Invoke-KeywordDictionaryBuild -DictionaryPath $out -KeywordsPath $script:keywordsPath -RepositoryRoot $script:repos -IncludeGenerated -Confirm:$false
    $result.Documents | Should -Be 4
  }

  It 'Build_OverSizeLimit_SkipsAndReports' {
    $out = Join-Path $TestDrive 'dictionary-small'
    [void](New-Item -ItemType Directory -Path $out -Force)
    $result = Invoke-KeywordDictionaryBuild -DictionaryPath $out -KeywordsPath $script:keywordsPath -RepositoryRoot $script:repos -MaxFileBytes 1024 -Confirm:$false
    $result.Skipped | Should -Be 0
    Write-TestFile (Join-Path $script:repoB 'big.md') ('x' * 2048)
    try {
      $result = Invoke-KeywordDictionaryBuild -DictionaryPath $out -KeywordsPath $script:keywordsPath -RepositoryRoot $script:repos -MaxFileBytes 1024 -Confirm:$false
      $result.Skipped | Should -Be 1
      (Get-Content -LiteralPath (Join-Path $out 'KeywordDictionary.json') -Raw | ConvertFrom-Json).skippedFiles[0].reason | Should -Be 'OverSizeLimit'
    }
    finally { Remove-Item -LiteralPath (Join-Path $script:repoB 'big.md') -Force }
  }

  It 'Build_DictionaryInsideRepository_DoesNotIndexItsOwnOutput' {
    $inside = Join-Path $script:repoB 'kwd'
    [void](New-Item -ItemType Directory -Path $inside -Force)
    try {
      Invoke-KeywordDictionaryBuild -DictionaryPath $inside -KeywordsPath $script:keywordsPath -RepositoryRoot $script:repos -Confirm:$false | Out-Null
      $result = Invoke-KeywordDictionaryBuild -DictionaryPath $inside -KeywordsPath $script:keywordsPath -RepositoryRoot $script:repos -Confirm:$false
      $result.Documents | Should -Be 3
    }
    finally { Remove-Item -LiteralPath $inside -Recurse -Force }
  }

  It 'Build_IsDeterministic_ForUnchangedInputs' {
    $second = Join-Path $TestDrive 'dictionary-second'
    [void](New-Item -ItemType Directory -Path $second -Force)
    Invoke-KeywordDictionaryBuild -DictionaryPath $second -KeywordsPath $script:keywordsPath -RepositoryRoot $script:repos -Confirm:$false | Out-Null
    foreach ($name in 'KeywordDictionary.json', 'InvertedIndex.csv', 'CandidateKeywords.csv') {
      (Get-FileHash (Join-Path $second $name)).Hash | Should -Be (Get-FileHash (Join-Path $script:dictionaryPath $name)).Hash
    }
  }

  It 'Build_WhatIf_WritesNothing' {
    $out = Join-Path $TestDrive 'dictionary-whatif'
    [void](New-Item -ItemType Directory -Path $out -Force)
    Invoke-KeywordDictionaryBuild -DictionaryPath $out -KeywordsPath $script:keywordsPath -RepositoryRoot $script:repos -WhatIf | Should -BeNullOrEmpty
    @(Get-ChildItem -LiteralPath $out).Count | Should -Be 0
  }

  It 'Build_MissingDictionaryFolder_FailsClosed' {
    { Invoke-KeywordDictionaryBuild -DictionaryPath (Join-Path $TestDrive 'nope') -KeywordsPath $script:keywordsPath -RepositoryRoot $script:repos -Confirm:$false } |
      Should -Throw -ExpectedMessage '*KWD-CONFIG-001*does not exist*'
  }

  It 'Build_MissingRepositoryRoot_FailsClosed' {
    { Invoke-KeywordDictionaryBuild -DictionaryPath $script:dictionaryPath -KeywordsPath $script:keywordsPath -RepositoryRoot ([ordered]@{ 'Gone' = (Join-Path $TestDrive 'gone') }) -Confirm:$false } |
      Should -Throw -ExpectedMessage '*KWD-CONFIG-001*Gone*does not exist*'
  }

  It 'Build_RelativePath_FailsClosed' {
    { Invoke-KeywordDictionaryBuild -DictionaryPath 'relative\folder' -KeywordsPath $script:keywordsPath -RepositoryRoot $script:repos -Confirm:$false } |
      Should -Throw -ExpectedMessage '*KWD-CONFIG-001*fully qualified*'
  }

  It 'Build_UnorderedRepositoryMap_IsSortedByName' {
    $out = Join-Path $TestDrive 'dictionary-unordered'
    [void](New-Item -ItemType Directory -Path $out -Force)
    Invoke-KeywordDictionaryBuild -DictionaryPath $out -KeywordsPath $script:keywordsPath -RepositoryRoot @{ 'RepoB' = $script:repoB; 'RepoA' = $script:repoA } -Confirm:$false | Out-Null
    $json = Get-Content -LiteralPath (Join-Path $out 'KeywordDictionary.json') -Raw | ConvertFrom-Json
    $json.documents[0].repo | Should -Be 'RepoA'
  }
}

Describe 'Get-KeywordDictionaryEntry' -Tag 'Unit', 'KeywordDictionary' {
  It 'Entry_KnownKeywords_ReturnFacetAndCount' {
    $entries = Get-KeywordDictionaryEntry -Keyword 'Migration', 'BuildMaster' -DictionaryPath $script:dictionaryPath -KeywordsPath $script:keywordsPath
    $entries.Count | Should -Be 2
    $migration = $entries | Where-Object Keyword -EQ 'Migration'
    $migration.Facet | Should -Be 'Database'
    $migration.DocumentCount | Should -Be 2
    $migration.Patterns | Should -Contain '\bFlyway\b'
    $migration.Documents | Should -BeNullOrEmpty
    $migration.PSObject.TypeNames | Should -Contain 'ATAP.KeywordDictionaryEntry'
  }

  It 'Entry_MatchingIgnoresCase_AndReturnsCanonicalId' {
    (Get-KeywordDictionaryEntry -Keyword 'buildmaster' -DictionaryPath $script:dictionaryPath -KeywordsPath $script:keywordsPath).Keyword | Should -BeExactly 'BuildMaster'
  }

  It 'Entry_Pipeline_DuplicatesReturnedOnce' {
    $entries = 'Tags', 'tags', 'Migration' | Get-KeywordDictionaryEntry -DictionaryPath $script:dictionaryPath -KeywordsPath $script:keywordsPath
    @($entries.Keyword) | Should -Be @('Tags', 'Migration')
  }

  It 'Entry_PipelineByPropertyName_AcceptsIdProperty' {
    $entries = [pscustomobject]@{ Id = 'Tags' } | Get-KeywordDictionaryEntry -DictionaryPath $script:dictionaryPath -KeywordsPath $script:keywordsPath
    $entries.Keyword | Should -Be 'Tags'
  }

  It 'Entry_UnknownKeyword_WritesNonTerminatingErrorAndContinues' {
    $entries = Get-KeywordDictionaryEntry -Keyword 'NoSuchKeyword', 'Tags' -DictionaryPath $script:dictionaryPath -KeywordsPath $script:keywordsPath -ErrorVariable errs -ErrorAction SilentlyContinue
    @($entries.Keyword) | Should -Be @('Tags')
    $errs.Count | Should -Be 1
    $errs[0].FullyQualifiedErrorId | Should -BeLike 'KeywordDictionaryKeywordNotFound*'
  }

  It 'Entry_RegexLookingKeyword_IsTreatedLiterally' {
    $entries = Get-KeywordDictionaryEntry -Keyword '.*' -DictionaryPath $script:dictionaryPath -KeywordsPath $script:keywordsPath -ErrorAction SilentlyContinue
    $entries | Should -BeNullOrEmpty
  }

  It 'Entry_FacetFilter_ExcludesOtherFacets' {
    $entries = Get-KeywordDictionaryEntry -Keyword 'Migration', 'BuildMaster' -Facet 'BuildTools' -DictionaryPath $script:dictionaryPath -KeywordsPath $script:keywordsPath
    @($entries.Keyword) | Should -Be @('BuildMaster')
  }

  It 'Entry_UnknownFacet_Throws' {
    { Get-KeywordDictionaryEntry -Keyword 'Tags' -Facet 'Nope' -DictionaryPath $script:dictionaryPath -KeywordsPath $script:keywordsPath } |
      Should -Throw -ExpectedMessage '*KWD-ARG-001*'
  }

  It 'Entry_IncludeDocuments_ListsRepositoryPaths' {
    $entry = Get-KeywordDictionaryEntry -Keyword 'Migration' -IncludeDocuments -DictionaryPath $script:dictionaryPath -KeywordsPath $script:keywordsPath
    @($entry.Documents) | Should -Be @('RepoA:docs/Design.md', 'RepoA:notes.txt')
  }

  It 'Entry_IncludeSections_ReturnsSectionHits' {
    $entry = Get-KeywordDictionaryEntry -Keyword 'Migration' -IncludeSections -DictionaryPath $script:dictionaryPath -KeywordsPath $script:keywordsPath
    $design = $entry.Documents | Where-Object Path -EQ 'docs/Design.md'
    $design.Repository | Should -Be 'RepoA'
    $design.Title | Should -Be 'Design'
    $design.Hits | Should -Be 2
    $design.Sections[0].Heading | Should -Be 'Database'
    $design.Sections[0].Line | Should -Be 5
  }

  It 'Entry_KeywordWithNoDocuments_ReturnsZero' {
    $vocab = Join-Path $TestDrive 'vocab-extra\Keywords.json'
    $json = Get-Content -LiteralPath $script:keywordsPath -Raw | ConvertFrom-Json
    $json.keywords += [pscustomobject]@{ id = 'Docker'; facet = 'BuildTools'; patterns = @('\bDocker\b') }
    Write-TestFile $vocab ($json | ConvertTo-Json -Depth 5)
    $entry = Get-KeywordDictionaryEntry -Keyword 'Docker' -IncludeDocuments -DictionaryPath $script:dictionaryPath -KeywordsPath $vocab
    $entry.DocumentCount | Should -Be 0
    @($entry.Documents).Count | Should -Be 0
    $entry.Source | Should -BeNullOrEmpty
  }

  It 'Entry_MissingInvertedIndex_FailsClosed' {
    $empty = Join-Path $TestDrive 'empty-dictionary'
    [void](New-Item -ItemType Directory -Path $empty -Force)
    { Get-KeywordDictionaryEntry -Keyword 'Tags' -DictionaryPath $empty -KeywordsPath $script:keywordsPath } |
      Should -Throw -ExpectedMessage '*KWD-INDEX-001*'
  }

  It 'Entry_CorruptInvertedIndexCount_FailsClosed' {
    $bad = Join-Path $TestDrive 'bad-index'
    Write-TestFile (Join-Path $bad 'InvertedIndex.csv') ("`"keyword`",`"facet`",`"documentCount`",`"documentPaths`"`n`"Tags`",`"Database`",`"5`",`"RepoA:a.md`"")
    { Get-KeywordDictionaryEntry -Keyword 'Tags' -DictionaryPath $bad -KeywordsPath $script:keywordsPath } |
      Should -Throw -ExpectedMessage '*KWD-INDEX-001*declares 5*'
  }

  It 'Entry_MalformedDocumentJson_FailsClosed' {
    $bad = Join-Path $TestDrive 'bad-json'
    Copy-Item -LiteralPath (Join-Path $script:dictionaryPath 'InvertedIndex.csv') -Destination (New-Item -ItemType Directory -Path $bad -Force)
    Write-TestFile (Join-Path $bad 'KeywordDictionary.json') '{ "documents": [ '
    { Get-KeywordDictionaryEntry -Keyword 'Tags' -IncludeSections -DictionaryPath $bad -KeywordsPath $script:keywordsPath } |
      Should -Throw -ExpectedMessage '*KWD-DOCS-001*'
  }

  It 'Entry_DocumentJson_<Case>_FailsClosed' -TestCases @(
    @{ Case = 'NoDocumentsProperty'; Text = '{ "documentCount": 0 }'; Expected = '*missing a required*' }
    @{ Case = 'DocumentsNotArray'; Text = '{ "documents": {} }'; Expected = '*no documents array*' }
    @{ Case = 'DocumentWithoutKeywords'; Text = '{ "documents": [ { "repo": "R", "path": "p.md" } ] }'; Expected = '*missing a required*' }
  ) {
    param($Case, $Text, $Expected)
    $bad = Join-Path $TestDrive "bad-json-$Case"
    Copy-Item -LiteralPath (Join-Path $script:dictionaryPath 'InvertedIndex.csv') -Destination (New-Item -ItemType Directory -Path $bad -Force)
    Write-TestFile (Join-Path $bad 'KeywordDictionary.json') $Text
    { Get-KeywordDictionaryEntry -Keyword 'Tags' -IncludeSections -DictionaryPath $bad -KeywordsPath $script:keywordsPath } |
      Should -Throw -ExpectedMessage "*KWD-DOCS-001*$Expected"
  }
}

Describe 'Vocabulary validation' -Tag 'Unit', 'KeywordDictionary' {
  It 'Vocabulary_<Case>_FailsClosed' -TestCases @(
    @{ Case = 'NotJson'; Text = '{ nope' ; Expected = '*not well-formed*' }
    @{ Case = 'DuplicateIdIgnoringCase'; Text = '{"facets":["F"],"keywords":[{"id":"Abc","facet":"F","patterns":["a"]},{"id":"abc","facet":"F","patterns":["b"]}]}'; Expected = '*duplicated*' }
    @{ Case = 'UnknownFacet'; Text = '{"facets":["F"],"keywords":[{"id":"Abc","facet":"G","patterns":["a"]}]}'; Expected = '*not in facets*' }
    @{ Case = 'NoPatterns'; Text = '{"facets":["F"],"keywords":[{"id":"Abc","facet":"F","patterns":[]}]}'; Expected = '*no patterns*' }
    @{ Case = 'InvalidRegex'; Text = '{"facets":["F"],"keywords":[{"id":"Abc","facet":"F","patterns":["(unclosed"]}]}'; Expected = '*invalid pattern*' }
    @{ Case = 'BadId'; Text = '{"facets":["F"],"keywords":[{"id":"has space","facet":"F","patterns":["a"]}]}'; Expected = '*PascalCase*' }
    @{ Case = 'NoKeywordsProperty'; Text = '{"facets":["F"]}'; Expected = '*facets and keywords*' }
  ) {
    param($Case, $Text, $Expected)
    $path = Join-Path $TestDrive "vocab-$Case.json"
    Write-TestFile $path $Text
    { Get-KeywordDictionaryFacet -KeywordsPath $path } | Should -Throw -ExpectedMessage "*KWD-VOCAB-001*$Expected"
  }

  It 'Vocabulary_ShippedFile_LoadsAndHasExpectedShape' {
    $shipped = Join-Path $script:moduleRoot 'Resources\KeywordDictionary\Keywords.json'
    $facets = Get-KeywordDictionaryFacet -KeywordsPath $shipped
    $facets.Count | Should -Be 9
    ($facets | Measure-Object -Property KeywordCount -Sum).Sum | Should -BeGreaterOrEqual 80
  }
}

Describe 'Find-KeywordDictionaryKeyword' -Tag 'Unit', 'KeywordDictionary' {
  It 'Find_Text_ReturnsMatchingKeywordsWithDistinctValues' {
    $found = Find-KeywordDictionaryKeyword -Text 'Flyway migration and more Migrations; BuildMaster' -KeywordsPath $script:keywordsPath
    @($found.Keyword) | Should -Be @('Migration', 'BuildMaster')
    $migration = $found | Where-Object Keyword -EQ 'Migration'
    $migration.MatchCount | Should -Be 3
    @($migration.MatchedValues) | Should -Be @('Flyway', 'migration', 'Migrations')
  }

  It 'Find_NoMatch_ReturnsNothing' {
    Find-KeywordDictionaryKeyword -Text 'unrelated words only' -KeywordsPath $script:keywordsPath | Should -BeNullOrEmpty
  }

  It 'Find_Pipeline_KeepsInputIndex_AndSkipsEmpty' {
    $found = 'tag one', '', 'BuildMaster' | Find-KeywordDictionaryKeyword -KeywordsPath $script:keywordsPath
    @($found | ForEach-Object { "$($_.InputIndex):$($_.Keyword)" }) | Should -Be @('0:Tags', '2:BuildMaster')
  }

  It 'Find_FacetFilter_LimitsKeywords' {
    $found = Find-KeywordDictionaryKeyword -Text 'tag BuildMaster' -Facet 'Database' -KeywordsPath $script:keywordsPath
    @($found.Keyword) | Should -Be @('Tags')
  }

  It 'Find_LongInput_TruncatesEchoedText' {
    $found = Find-KeywordDictionaryKeyword -Text ('tag ' + ('x' * 500)) -KeywordsPath $script:keywordsPath
    $found.Text.Length | Should -Be 200
  }
}

Describe 'Get-KeywordDictionaryFacet' -Tag 'Unit', 'KeywordDictionary' {
  It 'Facet_All_InVocabularyOrder' {
    $facets = Get-KeywordDictionaryFacet -KeywordsPath $script:keywordsPath
    @($facets.Facet) | Should -Be @('Database', 'BuildTools')
    @($facets[0].Keywords) | Should -Be @('Migration', 'Tags')
    $facets[1].KeywordCount | Should -Be 1
  }

  It 'Facet_Unknown_Throws' {
    { Get-KeywordDictionaryFacet -Facet 'Nope' -KeywordsPath $script:keywordsPath } | Should -Throw -ExpectedMessage '*KWD-ARG-001*'
  }
}

Describe 'Location resolution through settings' -Tag 'Unit', 'KeywordDictionary' {
  BeforeEach {
    $script:savedSettings = Get-Variable -Name settings -Scope Global -ValueOnly -ErrorAction SilentlyContinue
  }
  AfterEach {
    Set-Variable -Name settings -Scope Global -Value $script:savedSettings
  }

  It 'Settings_ProvideDictionaryAndKeywordsPath' {
    $global:settings = @{ KeywordDictionary = @{ Path = $script:dictionaryPath; KeywordsPath = $script:keywordsPath } }
    (Get-KeywordDictionaryEntry -Keyword 'Tags').DocumentCount | Should -Be 1
  }

  It 'Settings_BoundParameterWinsOverSettings' {
    $global:settings = @{ KeywordDictionary = @{ Path = (Join-Path $TestDrive 'not-there'); KeywordsPath = $script:keywordsPath } }
    (Get-KeywordDictionaryEntry -Keyword 'Tags' -DictionaryPath $script:dictionaryPath).DocumentCount | Should -Be 1
  }

  It 'Settings_NoKeywordsPath_FallsBackToShippedVocabulary' {
    $global:settings = @{ KeywordDictionary = @{ Path = $script:dictionaryPath } }
    (Get-KeywordDictionaryFacet).Count | Should -Be 9
  }

  It 'Settings_NoDictionaryPath_FailsClosed' {
    $global:settings = @{ Other = 1 }
    { Get-KeywordDictionaryEntry -Keyword 'Tags' -KeywordsPath $script:keywordsPath } | Should -Throw -ExpectedMessage '*KWD-CONFIG-001*not configured*'
  }

  It 'Settings_RepositoryRootsFromSettings_UsedByBuild' {
    $out = Join-Path $TestDrive 'dictionary-settings'
    [void](New-Item -ItemType Directory -Path $out -Force)
    $global:settings = @{ KeywordDictionary = @{ Path = $out; KeywordsPath = $script:keywordsPath; RepositoryRoots = $script:repos } }
    (Invoke-KeywordDictionaryBuild -Confirm:$false).Documents | Should -Be 3
  }

  It 'Settings_NoRepositoryRoots_FailsClosed' {
    $global:settings = @{ KeywordDictionary = @{ Path = $script:dictionaryPath; KeywordsPath = $script:keywordsPath } }
    { Invoke-KeywordDictionaryBuild -Confirm:$false } | Should -Throw -ExpectedMessage '*KWD-CONFIG-001*repositories to index*'
  }
}

Describe 'Module rules for the keyword dictionary files' -Tag 'Unit', 'KeywordDictionary' {
  It 'Rules_<Name>_DefinesOnlyItsEponymousFunction' -TestCases @(
    Get-ChildItem -LiteralPath (Join-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) 'public'), (Join-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) 'private') -Filter '*KeywordDictionary*.ps1' |
      ForEach-Object { @{ Name = $_.BaseName; Path = $_.FullName } }
  ) {
    param($Name, $Path)
    $tokens = $null; $errors = $null
    $ast = [Management.Automation.Language.Parser]::ParseFile($Path, [ref]$tokens, [ref]$errors)
    $errors | Should -BeNullOrEmpty
    @($ast.EndBlock.Statements).Count | Should -Be 1
    $ast.EndBlock.Statements[0] | Should -BeOfType ([Management.Automation.Language.FunctionDefinitionAst])
    $ast.EndBlock.Statements[0].Name | Should -BeExactly $Name
  }

  It 'Rules_VersionJsonMatchesManifest' {
    $version = (Get-Content -LiteralPath (Join-Path $script:moduleRoot 'version.json') -Raw | ConvertFrom-Json).version
    (Import-PowerShellDataFile -LiteralPath (Join-Path $script:moduleRoot "$($script:moduleName).psd1")).ModuleVersion | Should -Be $version
  }
}
