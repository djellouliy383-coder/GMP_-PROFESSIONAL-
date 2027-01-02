[CmdletBinding()]
param([Parameter(Mandatory)][string]$SourceRoot)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$SourceRoot = (Resolve-Path -LiteralPath $SourceRoot).Path

function Read-Source([string]$RelativePath) {
    $path = Join-Path $SourceRoot $RelativePath
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "Required source file is missing: $RelativePath" }
    return [pscustomobject]@{ Path = $path; Text = [IO.File]::ReadAllText($path) }
}
function Write-Source($File, [string]$Text) {
    [IO.File]::WriteAllText($File.Path, $Text, [Text.UTF8Encoding]::new($false))
}

# 1) Reconcile collection-navigation declarations with their exact inverse relationship.
# EF's generated snapshot may emit the principal Navigation() call before the
# dependent HasOne(...).WithMany(...) block. Move each declaration immediately
# after its own dependent relationship. Scope matching by BOTH entity types and
# navigation name; never count a navigation name globally (e.g. several entities
# legitimately have a collection named Members).
$snapshot = Read-Source 'GMP.Data/Migrations/GmpDbContextModelSnapshot.cs'
$crlf = ([char]13).ToString() + ([char]10).ToString()
$lf = ([char]10).ToString()
$sourceNewline = if ($snapshot.Text.Contains($crlf)) { $crlf } else { $lf }

function Move-SnapshotNavigationAfterRelationship(
    [string]$PrincipalEntity,
    [string]$DependentEntity,
    [string]$NavigationName
) {
    $principalPrefix = 'b.Entity("' + $PrincipalEntity + '"'
    $dependentPrefix = 'b.Entity("' + $DependentEntity + '"'
    $expectedHasOne = 'HasOne("' + $PrincipalEntity + '"'
    $expectedWithMany = '.WithMany("' + $NavigationName + '")'
    $navigationExpression = 'e.Navigation("' + $NavigationName + '")'
    $navigationCall = $navigationExpression + ';'
    $deferredNavigation = '        b.Entity("' + $PrincipalEntity + '", e => ' + $navigationExpression + ');'

    # First verify the exact dependent-side relationship. A same-named
    # collection on a different entity (for example OfficeCommitteeRecord.Members)
    # must never satisfy this check.
    $relationshipIndexes = [System.Collections.Generic.List[int]]::new()
    for ($lineIndex = 0; $lineIndex -lt $script:SnapshotLines.Count; $lineIndex++) {
        $line = $script:SnapshotLines[$lineIndex]
        if ($line.Contains($dependentPrefix) -and
            $line.Contains($expectedHasOne) -and
            $line.Contains($expectedWithMany)) {
            $relationshipIndexes.Add($lineIndex)
        }
    }
    if ($relationshipIndexes.Count -ne 1) {
        throw "$PrincipalEntity.$NavigationName expected exactly one $DependentEntity inverse relationship; found $($relationshipIndexes.Count)."
    }

    # Make the transformation idempotent: if the exact deferred declaration
    # already exists after its relationship, leave it in place.
    $existingDeferredIndexes = [System.Collections.Generic.List[int]]::new()
    for ($lineIndex = 0; $lineIndex -lt $script:SnapshotLines.Count; $lineIndex++) {
        if ($script:SnapshotLines[$lineIndex] -eq $deferredNavigation) {
            $existingDeferredIndexes.Add($lineIndex)
        }
    }
    if ($existingDeferredIndexes.Count -gt 1) {
        throw "$PrincipalEntity.$NavigationName has duplicate deferred declarations."
    }
    if ($existingDeferredIndexes.Count -eq 1 -and
        $existingDeferredIndexes[0] -gt $relationshipIndexes[0]) {
        Write-Host "EF snapshot navigation already has valid order: $PrincipalEntity.$NavigationName." -ForegroundColor Green
        return
    }
    if ($existingDeferredIndexes.Count -eq 1) {
        $script:SnapshotLines.RemoveAt($existingDeferredIndexes[0])
    }

    # Find the navigation call only on this principal entity's own generated
    # b.Entity line. Other entities with the same navigation name are untouched.
    $navigationLineIndexes = [System.Collections.Generic.List[int]]::new()
    for ($lineIndex = 0; $lineIndex -lt $script:SnapshotLines.Count; $lineIndex++) {
        $line = $script:SnapshotLines[$lineIndex]
        if ($line.Contains($principalPrefix) -and $line.Contains($navigationExpression)) {
            $navigationLineIndexes.Add($lineIndex)
        }
    }
    if ($navigationLineIndexes.Count -ne 1) {
        throw "$PrincipalEntity.$NavigationName expected exactly one principal navigation declaration; found $($navigationLineIndexes.Count)."
    }

    $navigationLineIndex = $navigationLineIndexes[0]
    $navigationLine = $script:SnapshotLines[$navigationLineIndex]
    if ([regex]::Matches($navigationLine, [regex]::Escape($navigationExpression)).Count -ne 1) {
        throw "$PrincipalEntity.$NavigationName navigation declaration is duplicated or malformed."
    }

    # EconomicOperator.History is expression-bodied; the other declarations
    # are action-bodied statements. Remove only the targeted call/line.
    if ($navigationLine -match 'e\s*=>\s*e\.Navigation\("' + [regex]::Escape($NavigationName) + '"\)\s*\);\s*$') {
        $script:SnapshotLines.RemoveAt($navigationLineIndex)
    } else {
        $cleanLine = $navigationLine.Replace($navigationCall, '')
        if ($cleanLine -match 'b\.Entity\("[^"]+",\s*e\s*=>\s*\{\s*\}\);\s*$') {
            $script:SnapshotLines.RemoveAt($navigationLineIndex)
        } else {
            $script:SnapshotLines[$navigationLineIndex] = $cleanLine
        }
    }

    # Recalculate the relationship position after removing the principal call,
    # then put the declaration immediately after its own inverse relationship.
    $relationshipIndexes.Clear()
    for ($lineIndex = 0; $lineIndex -lt $script:SnapshotLines.Count; $lineIndex++) {
        $line = $script:SnapshotLines[$lineIndex]
        if ($line.Contains($dependentPrefix) -and
            $line.Contains($expectedHasOne) -and
            $line.Contains($expectedWithMany)) {
            $relationshipIndexes.Add($lineIndex)
        }
    }
    if ($relationshipIndexes.Count -ne 1) {
        throw "$PrincipalEntity.$NavigationName relationship changed during the scoped snapshot rewrite."
    }
    $script:SnapshotLines.Insert($relationshipIndexes[0] + 1, $deferredNavigation)

    # Regression assertions: exactly one declaration, and strictly after the
    # matching relationship. These assertions are scoped to this exact pair.
    $verifiedRelationshipIndexes = [System.Collections.Generic.List[int]]::new()
    $verifiedNavigationIndexes = [System.Collections.Generic.List[int]]::new()
    for ($lineIndex = 0; $lineIndex -lt $script:SnapshotLines.Count; $lineIndex++) {
        $line = $script:SnapshotLines[$lineIndex]
        if ($line.Contains($dependentPrefix) -and
            $line.Contains($expectedHasOne) -and
            $line.Contains($expectedWithMany)) {
            $verifiedRelationshipIndexes.Add($lineIndex)
        }
        if ($line -eq $deferredNavigation) {
            $verifiedNavigationIndexes.Add($lineIndex)
        }
    }
    if ($verifiedRelationshipIndexes.Count -ne 1 -or
        $verifiedNavigationIndexes.Count -ne 1 -or
        $verifiedNavigationIndexes[0] -le $verifiedRelationshipIndexes[0]) {
        throw "$PrincipalEntity.$NavigationName was not deferred exactly once after its matching inverse relationship."
    }
    Write-Host "Verified EF snapshot navigation order: $PrincipalEntity.$NavigationName after $DependentEntity." -ForegroundColor Green
}

$script:SnapshotLines = [System.Collections.Generic.List[string]]::new()
foreach ($line in [regex]::Split($snapshot.Text, [regex]::Escape($sourceNewline))) {
    $script:SnapshotLines.Add($line)
}

# These pairs are read from the actual GMP.Data/GmpDbContext.cs model and the
# matching dependent entities in the source archive.
Move-SnapshotNavigationAfterRelationship 'GMP.Core.Entities.EconomicOperator' 'GMP.Core.Entities.EconomicOperatorHistory' 'History'
Move-SnapshotNavigationAfterRelationship 'GMP.Core.Entities.FinancialWorkingPaper' 'GMP.Core.Entities.FinancialWorkingPaperLine' 'Lines'
Move-SnapshotNavigationAfterRelationship 'GMP.Core.Entities.SpecificationDocument' 'GMP.Core.Entities.SpecificationClause' 'Clauses'
Move-SnapshotNavigationAfterRelationship 'GMP.Core.Entities.SpecificationDocument' 'GMP.Core.Entities.SpecificationVersion' 'Versions'
Move-SnapshotNavigationAfterRelationship 'GMP.Core.Entities.CommitteeRecord' 'GMP.Core.Entities.CommitteeMember' 'Members'
Move-SnapshotNavigationAfterRelationship 'GMP.Core.Entities.CommitteeRecord' 'GMP.Core.Entities.CommitteeMinutesDraft' 'MinutesDrafts'

$snapshot.Text = [string]::Join($sourceNewline, $script:SnapshotLines.ToArray())
Write-Source $snapshot $snapshot.Text

# Add a real SQLite migration smoke test to the executable integration suite.
$testProgram = Read-Source 'GMP.Tests/Program.cs'
$migrationSmoke = @'
await Check("Fresh SQLite migration builds EF snapshot and preserves existing records", async () =>
{
    var root = Path.Combine(Path.GetTempPath(), "gmp-migration-smoke-" + Guid.NewGuid().ToString("N"));
    Directory.CreateDirectory(root);
    var databasePath = Path.Combine(root, "migration-smoke.db");
    try
    {
        var options = new DbContextOptionsBuilder<GmpDbContext>()
            .UseSqlite("Data Source=" + databasePath + ";Foreign Keys=True")
            .Options;
        await using (var db = new GmpDbContext(options))
        {
            await db.Database.MigrateAsync();
            db.Programs.Add(new ProgramRecord { ProgramNumber = "MIGRATION-SMOKE-01", Title = "Migration smoke record", AmountCentimes = 0 });
            await db.SaveChangesAsync();
        }
        await GmpDatabaseInitializer.InitializeAsync(databasePath);
        await using var verify = new GmpDbContext(options);
        var tables = await verify.Database.SqlQueryRaw<string>("SELECT name AS Value FROM sqlite_master WHERE type='table'").ToListAsync();
        Assert(tables.Contains("programs"), "The programs table was not created.");
        Assert(tables.Contains("general_documents"), "The general_documents table was not created.");
        Assert(tables.Contains("specification_documents") && tables.Contains("specification_clauses"), "Specification tables were not created.");
        Assert(await verify.Programs.AnyAsync(x => x.ProgramNumber == "MIGRATION-SMOKE-01"), "Existing program data was lost during pending migrations.");
        Assert(!(await verify.Database.GetPendingMigrationsAsync()).Any(), "Pending migrations remain after initialization.");
    }
    finally { if (Directory.Exists(root)) Directory.Delete(root, true); }
});
'@
if (-not $testProgram.Text.Contains('Fresh SQLite migration builds EF snapshot and preserves existing records')) {
    $summaryAnchor = 'Console.WriteLine($"RESULT: {passed} passed, {failed.Count} failed");'
    $summaryIndex = $testProgram.Text.LastIndexOf($summaryAnchor, [StringComparison]::Ordinal)
    if ($summaryIndex -ge 0) {
        $testProgram.Text = $testProgram.Text.Insert($summaryIndex, $migrationSmoke + [Environment]::NewLine)
    } else {
        # Source ZIP revisions may change the summary wording. Insert before the
        # final top-level Console.WriteLine instead of silently doing nothing.
        $summaryMatch = [regex]::Match($testProgram.Text, '(?m)^\s*Console\.WriteLine\(')
        $lastSummaryIndex = -1
        foreach ($match in [regex]::Matches($testProgram.Text, '(?m)^\s*Console\.WriteLine\(')) {
            $lastSummaryIndex = $match.Index
        }
        if ($lastSummaryIndex -lt 0) {
            throw 'Could not locate a stable top-level test-runner output anchor; SQLite smoke test was not inserted.'
        }
        $testProgram.Text = $testProgram.Text.Insert($lastSummaryIndex, $migrationSmoke + [Environment]::NewLine)
    }
}
if (-not $testProgram.Text.Contains('Fresh SQLite migration builds EF snapshot and preserves existing records') -or
    -not $testProgram.Text.Contains('await using var verify = new GmpDbContext(options);')) {
    throw 'SQLite migration smoke-test insertion verification failed; refusing to continue with an incomplete test suite.'
}

# GMP_SQLITE_MIGRATION_DISCOVERY_FIX_V13_14
# Apply all registered migrations in order. Do not target a migration ID:
# source archives may carry a different migration history.
$testSourceRoot = Join-Path $SourceRoot 'GMP.Tests'
$testSourceFiles = Get-ChildItem -LiteralPath $testSourceRoot -Filter '*.cs' -File -Recurse
if (-not $testSourceFiles) { throw 'No GMP.Tests C# source files were found for migration-target verification.' }
$literalTargetPattern = '(?<context>\b[A-Za-z_][A-Za-z0-9_]*)\.Database\.MigrateAsync\s*\(\s*"[^"]+"\s*\)'
$updatedFiles = 0
foreach ($sourceFile in $testSourceFiles) {
    $sourceText = [IO.File]::ReadAllText($sourceFile.FullName)
    $updatedText = [regex]::Replace($sourceText, $literalTargetPattern, '${context}.Database.MigrateAsync()')
    if ($updatedText -ne $sourceText) {
        [IO.File]::WriteAllText($sourceFile.FullName, $updatedText, [Text.UTF8Encoding]::new($false))
        $updatedFiles++
    }
}
$remainingLiteralTargets = @()
foreach ($sourceFile in $testSourceFiles) {
    $sourceText = [IO.File]::ReadAllText($sourceFile.FullName)
    if ($sourceText -match 'MigrateAsync\s*\(\s*"[^"]+"') {
        $remainingLiteralTargets += $sourceFile.FullName
    }
}
if ($remainingLiteralTargets.Count -gt 0) {
    throw "Hard-coded EF migration targets remain in test sources: $($remainingLiteralTargets -join ', ')"
}
$smokeSource = $testProgram.Text
if ($smokeSource -notmatch 'await\s+db\.Database\.MigrateAsync\s*\(\s*\)') {
    throw 'SQLite smoke test does not apply the registered migration chain using MigrateAsync().'
}
Write-Host "SQLite migration discovery v13.14 passed: updated $updatedFiles test source file(s); verified migration-chain application." -ForegroundColor Green
# Persist the staged smoke-test buffer before the downstream workflow step reads GMP.Tests/Program.cs.
# Without this write, the in-memory check passes but the disposal overlay sees the old file.
Write-Source $testProgram $testProgram.Text

# 2) Give the navigation column an independent vertical scroll viewport.
$main = Read-Source 'GMP.App/Views/MainWindow.cs'
$oldNav = '        Grid.SetColumn(_navigationPanel, 0); Grid.SetRow(_navigationPanel, 1); _shellGrid.Children.Add(_navigationPanel);'
$newNav = @'
        var navigationScrollViewer = new ScrollViewer
        {
            Content = _navigationPanel,
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled
        };
        Grid.SetColumn(navigationScrollViewer, 0);
        Grid.SetRow(navigationScrollViewer, 1);
        _shellGrid.Children.Add(navigationScrollViewer);
'@.TrimEnd()
if ($main.Text.Contains($oldNav)) {
    $main.Text = $main.Text.Replace($oldNav, $newNav)
} elseif (-not $main.Text.Contains('Content = _navigationPanel') -or
          -not $main.Text.Contains('VerticalScrollBarVisibility = ScrollBarVisibility.Auto')) {
    throw 'Navigation panel layout did not match the expected source; refusing a blind sidebar patch.'
}
if (-not $main.Text.Contains('VerticalScrollBarVisibility = ScrollBarVisibility.Auto')) {
    throw 'Sidebar ScrollViewer verification failed.'
}
Write-Source $main $main.Text

# 3) Stage OpenSSL 3 runtime DLLs beside both local llama-server executables.
$runtimeScript = Read-Source 'scripts/prepare-offline-runtime.ps1'
$revisionMarker = '$script:GmpOfflineRuntimeRevision = ''2026-12-05-efcore-modelbuilder-migration-namespace-fix-v12.5'''
$overlayMarker = '$script:GmpOfflineRuntimeOverlayRevision = ''2026-12-27-llama-openssl-runtime-deps-v13.8'''
if (-not $runtimeScript.Text.Contains($revisionMarker)) {
    throw 'Offline runtime base revision marker did not match; refusing to patch an unknown runtime script.'
}
if (-not $runtimeScript.Text.Contains($overlayMarker)) {
    $runtimeScript.Text = $runtimeScript.Text.Replace($revisionMarker, $revisionMarker + [Environment]::NewLine + $overlayMarker)
}

$copyAnchor = 'Get-ChildItem -Path $chatBuildServer.Directory.FullName -Filter ''*.dll'' -File | Copy-Item -Destination $chatRuntime -Force'
$dependencyBlock = @'

# GMP_LLAMA_OPENSSL_RUNTIME_DEPENDENCIES_V13_8
# The build runner PATH is not available on an offline target computer.
$opensslDllNames = @('libssl-3-x64.dll', 'libcrypto-3-x64.dll')
$opensslSearchDirectories = @()
if (-not [string]::IsNullOrWhiteSpace($env:PATH)) {
    $opensslSearchDirectories += $env:PATH -split [IO.Path]::PathSeparator
}
foreach ($root in @(
    $env:OPENSSL_ROOT_DIR,
    $env:OPENSSL_DIR,
    (Join-Path $env:ProgramFiles 'OpenSSL-Win64'),
    (Join-Path $env:ProgramFiles 'OpenSSL')
)) {
    if (-not [string]::IsNullOrWhiteSpace([string]$root)) {
        $opensslSearchDirectories += $root
        $opensslSearchDirectories += (Join-Path $root 'bin')
    }
}
$opensslSearchDirectories = @($opensslSearchDirectories | Where-Object {
    -not [string]::IsNullOrWhiteSpace([string]$_) -and (Test-Path -LiteralPath $_ -PathType Container)
} | Select-Object -Unique)

foreach ($dllName in $opensslDllNames) {
    $stagedDll = Join-Path $chatRuntime $dllName
    if (-not (Test-Path -LiteralPath $stagedDll -PathType Leaf)) {
        $sourceDll = $null
        foreach ($directory in $opensslSearchDirectories) {
            $candidate = Join-Path $directory $dllName
            if (Test-Path -LiteralPath $candidate -PathType Leaf) {
                $sourceDll = $candidate
                break
            }
        }
        if (-not $sourceDll) {
            $buildCandidate = Get-ChildItem -Path $llamaBuild -Filter $dllName -File -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($buildCandidate) { $sourceDll = $buildCandidate.FullName }
        }
        if (-not $sourceDll) {
            throw "Required llama-server runtime dependency $dllName was not found. Refusing to package a server that only works on the build runner."
        }
        Copy-Item -LiteralPath $sourceDll -Destination $stagedDll -Force
    }
    Copy-Item -LiteralPath $stagedDll -Destination $embedding -Force
}
foreach ($dllName in $opensslDllNames) {
    if (-not (Test-Path -LiteralPath (Join-Path $chatRuntime $dllName) -PathType Leaf) -or
        -not (Test-Path -LiteralPath (Join-Path $embedding $dllName) -PathType Leaf)) {
        throw "OpenSSL runtime dependency staging verification failed: $dllName"
    }
}
'@
if ($runtimeScript.Text.Contains($copyAnchor)) {
    if (-not $runtimeScript.Text.Contains('GMP_LLAMA_OPENSSL_RUNTIME_DEPENDENCIES_V13_8')) {
        $runtimeScript.Text = $runtimeScript.Text.Replace($copyAnchor, $copyAnchor + $dependencyBlock)
    }
} elseif (-not $runtimeScript.Text.Contains('GMP_LLAMA_OPENSSL_RUNTIME_DEPENDENCIES_V13_8')) {
    throw 'llama-server staging anchor was not found; refusing to patch an unknown runtime script.'
}
Write-Source $runtimeScript $runtimeScript.Text

$testPath = Join-Path $SourceRoot 'tests_runtime_db_sidebar_v13_8.py'
$testText = @'
from pathlib import Path

ROOT = Path(__file__).resolve().parent

def test_economic_operator_history_snapshot_declares_navigation_after_relationship():
    snapshot = (ROOT / "GMP.Data/Migrations/GmpDbContextModelSnapshot.cs").read_text(encoding="utf-8")
    assert 'e.Navigation("History")' not in snapshot
    assert 'WithMany("History")' in snapshot

def test_financial_working_paper_lines_navigation_follows_inverse_relationship():
    snapshot = (ROOT / "GMP.Data/Migrations/GmpDbContextModelSnapshot.cs").read_text(encoding="utf-8")
    relationship = snapshot.find('.WithMany("Lines")')
    navigation = snapshot.find('b.Entity("GMP.Core.Entities.FinancialWorkingPaper", e => e.Navigation("Lines"));')
    assert relationship >= 0
    assert navigation > relationship
    assert ' e.Navigation("Lines");' not in snapshot

def test_financial_working_paper_principal_snapshot_does_not_configure_lines_prematurely():
    snapshot = (ROOT / "GMP.Data/Migrations/GmpDbContextModelSnapshot.cs").read_text(encoding="utf-8")
    principal = next(line for line in snapshot.splitlines() if 'b.Entity("GMP.Core.Entities.FinancialWorkingPaper", e =>' in line and 'HasOne(' in line)
    assert 'Navigation("Lines")' not in principal

def test_committee_record_collection_navigations_match_existing_inverse_relationships():
    snapshot = (ROOT / "GMP.Data/Migrations/GmpDbContextModelSnapshot.cs").read_text(encoding="utf-8")
    for name in ("Members", "MinutesDrafts"):
        relationship = f'.WithMany("{name}")'
        navigation = f'e.Navigation("{name}");'
        if relationship not in snapshot:
            assert navigation not in snapshot, f"orphan CommitteeRecord navigation: {name}"
        else:
            relationship_at = snapshot.index(relationship)
            deferred = f'b.Entity("GMP.Core.Entities.CommitteeRecord", e => e.Navigation("{name}"));'
            assert deferred in snapshot
            assert snapshot.index(deferred) > relationship_at

def test_workspace_migration_creates_general_documents_table():
    migration = (ROOT / "GMP.Data/Migrations/202611100004_WorkspaceCompletion.cs").read_text(encoding="utf-8")
    assert "CREATE TABLE IF NOT EXISTS general_documents" in migration

def test_sidebar_has_an_independent_vertical_scroll_viewport():
    main = (ROOT / "GMP.App/Views/MainWindow.cs").read_text(encoding="utf-8")
    assert "Content = _navigationPanel" in main
    assert "VerticalScrollBarVisibility = ScrollBarVisibility.Auto" in main
    assert "_shellGrid.Children.Add(navigationScrollViewer)" in main

def test_offline_llama_package_stages_openssl_runtime_dependencies():
    runtime = (ROOT / "scripts/prepare-offline-runtime.ps1").read_text(encoding="utf-8")
    assert "GMP_LLAMA_OPENSSL_RUNTIME_DEPENDENCIES_V13_8" in runtime
    assert "libssl-3-x64.dll" in runtime
    assert "libcrypto-3-x64.dll" in runtime
    assert "Copy-Item -LiteralPath $stagedDll -Destination $embedding -Force" in runtime
'@
[IO.File]::WriteAllText($testPath, $testText, [Text.UTF8Encoding]::new($false))

Write-Host 'v13.8 runtime/database/sidebar source overlays applied and verified.' -ForegroundColor Green

    $navigationLineMatches = [regex]::Matches($snapshot.Text, $navigationLinePattern)
    if ($navigationLineMatches.Count -ne 1) {
        throw "$PrincipalEntity.$NavigationName expected exactly one principal navigation declaration; found $($navigationLineMatches.Count)."
    }

    $navigationLine = $navigationLineMatches[0].Groups['line'].Value
    if ([regex]::Matches($navigationLine, 'e\.Navigation\("' + $navigationEscaped + '"\)').Count -ne 1) {
        throw "$PrincipalEntity.$NavigationName navigation declaration is duplicated or malformed."
    }

    # EconomicOperator.History is an expression-bodied standalone entity line;
    # the other collection navigations are statements inside action-bodied lines.
    if ($navigationLine -match 'e\s*=>\s*e\.Navigation\("' + $navigationEscaped + '"\)\s*\);\s*
    $snapshot.Text = $snapshot.Text.Remove(
        $navigationLineMatches[0].Groups['line'].Index,
        $navigationLineMatches[0].Groups['line'].Length
    ).Insert(
        $navigationLineMatches[0].Groups['line'].Index,
        $cleanLine
    )

    # Re-find the dependent relationship after the scoped line replacement,
    # then insert the declaration after its complete source line. Preserve the
    # ZIP's LF/CRLF convention; do not use Environment.NewLine as a search key.
    $relationshipMatches = [regex]::Matches($snapshot.Text, $relationshipPattern)
    if ($relationshipMatches.Count -ne 1) {
        throw "$PrincipalEntity.$NavigationName relationship changed during the scoped snapshot rewrite."
    }
    $relationshipEnd = $relationshipMatches[0].Index + $relationshipMatches[0].Length
    $lineFeedIndex = $snapshot.Text.IndexOf([char]10, $relationshipEnd)
    if ($lineFeedIndex -lt 0) {
        throw "$PrincipalEntity.$NavigationName relationship has no terminating newline; refusing an EOF append."
    }

    $deferredNavigation = '        b.Entity("' + $PrincipalEntity + '", e => e.Navigation("' + $NavigationName + '"));'
    if ([regex]::Matches($snapshot.Text, [regex]::Escape($deferredNavigation)).Count -ne 0) {
        throw "$PrincipalEntity.$NavigationName deferred declaration already exists unexpectedly."
    }
    $snapshot.Text = $snapshot.Text.Insert($lineFeedIndex + 1, $deferredNavigation + $sourceNewline)

    $verifiedRelationship = [regex]::Matches($snapshot.Text, $relationshipPattern)
    $verifiedNavigationCount = [regex]::Matches($snapshot.Text, [regex]::Escape($deferredNavigation)).Count
    $verifiedNavigationIndex = $snapshot.Text.IndexOf($deferredNavigation, [StringComparison]::Ordinal)
    if ($verifiedRelationship.Count -ne 1 -or
        $verifiedNavigationCount -ne 1 -or
        $verifiedNavigationIndex -le $verifiedRelationship[0].Index) {
        throw "$PrincipalEntity.$NavigationName was not deferred exactly once after its matching inverse relationship."
    }
    Write-Host "Verified EF snapshot navigation order: $PrincipalEntity.$NavigationName after $DependentEntity." -ForegroundColor Green
}

# These pairs are read from the actual GMP.Data/GmpDbContext.cs model and the
# matching dependent entities in the source archive.
Move-SnapshotNavigationAfterRelationship 'GMP.Core.Entities.EconomicOperator' 'GMP.Core.Entities.EconomicOperatorHistory' 'History'
Move-SnapshotNavigationAfterRelationship 'GMP.Core.Entities.FinancialWorkingPaper' 'GMP.Core.Entities.FinancialWorkingPaperLine' 'Lines'
Move-SnapshotNavigationAfterRelationship 'GMP.Core.Entities.SpecificationDocument' 'GMP.Core.Entities.SpecificationClause' 'Clauses'
Move-SnapshotNavigationAfterRelationship 'GMP.Core.Entities.SpecificationDocument' 'GMP.Core.Entities.SpecificationVersion' 'Versions'
Move-SnapshotNavigationAfterRelationship 'GMP.Core.Entities.CommitteeRecord' 'GMP.Core.Entities.CommitteeMember' 'Members'
Move-SnapshotNavigationAfterRelationship 'GMP.Core.Entities.CommitteeRecord' 'GMP.Core.Entities.CommitteeMinutesDraft' 'MinutesDrafts'

Write-Source $snapshot $snapshot.Text

# Add a real SQLite migration smoke test to the executable integration suite.
$testProgram = Read-Source 'GMP.Tests/Program.cs'
$migrationSmoke = @'
await Check("Fresh SQLite migration builds EF snapshot and preserves existing records", async () =>
{
    var root = Path.Combine(Path.GetTempPath(), "gmp-migration-smoke-" + Guid.NewGuid().ToString("N"));
    Directory.CreateDirectory(root);
    var databasePath = Path.Combine(root, "migration-smoke.db");
    try
    {
        var options = new DbContextOptionsBuilder<GmpDbContext>()
            .UseSqlite("Data Source=" + databasePath + ";Foreign Keys=True")
            .Options;
        await using (var db = new GmpDbContext(options))
        {
            await db.Database.MigrateAsync();
            db.Programs.Add(new ProgramRecord { ProgramNumber = "MIGRATION-SMOKE-01", Title = "Migration smoke record", AmountCentimes = 0 });
            await db.SaveChangesAsync();
        }
        await GmpDatabaseInitializer.InitializeAsync(databasePath);
        await using var verify = new GmpDbContext(options);
        var tables = await verify.Database.SqlQueryRaw<string>("SELECT name AS Value FROM sqlite_master WHERE type='table'").ToListAsync();
        Assert(tables.Contains("programs"), "The programs table was not created.");
        Assert(tables.Contains("general_documents"), "The general_documents table was not created.");
        Assert(tables.Contains("specification_documents") && tables.Contains("specification_clauses"), "Specification tables were not created.");
        Assert(await verify.Programs.AnyAsync(x => x.ProgramNumber == "MIGRATION-SMOKE-01"), "Existing program data was lost during pending migrations.");
        Assert(!(await verify.Database.GetPendingMigrationsAsync()).Any(), "Pending migrations remain after initialization.");
    }
    finally { if (Directory.Exists(root)) Directory.Delete(root, true); }
});
'@
if (-not $testProgram.Text.Contains('Fresh SQLite migration builds EF snapshot and preserves existing records')) {
    $summaryAnchor = 'Console.WriteLine($"RESULT: {passed} passed, {failed.Count} failed");'
    $summaryIndex = $testProgram.Text.LastIndexOf($summaryAnchor, [StringComparison]::Ordinal)
    if ($summaryIndex -ge 0) {
        $testProgram.Text = $testProgram.Text.Insert($summaryIndex, $migrationSmoke + [Environment]::NewLine)
    } else {
        # Source ZIP revisions may change the summary wording. Insert before the
        # final top-level Console.WriteLine instead of silently doing nothing.
        $summaryMatch = [regex]::Match($testProgram.Text, '(?m)^\s*Console\.WriteLine\(')
        $lastSummaryIndex = -1
        foreach ($match in [regex]::Matches($testProgram.Text, '(?m)^\s*Console\.WriteLine\(')) {
            $lastSummaryIndex = $match.Index
        }
        if ($lastSummaryIndex -lt 0) {
            throw 'Could not locate a stable top-level test-runner output anchor; SQLite smoke test was not inserted.'
        }
        $testProgram.Text = $testProgram.Text.Insert($lastSummaryIndex, $migrationSmoke + [Environment]::NewLine)
    }
}
if (-not $testProgram.Text.Contains('Fresh SQLite migration builds EF snapshot and preserves existing records') -or
    -not $testProgram.Text.Contains('await using var verify = new GmpDbContext(options);')) {
    throw 'SQLite migration smoke-test insertion verification failed; refusing to continue with an incomplete test suite.'
}

# GMP_SQLITE_MIGRATION_DISCOVERY_FIX_V13_14
# Apply all registered migrations in order. Do not target a migration ID:
# source archives may carry a different migration history.
$testSourceRoot = Join-Path $SourceRoot 'GMP.Tests'
$testSourceFiles = Get-ChildItem -LiteralPath $testSourceRoot -Filter '*.cs' -File -Recurse
if (-not $testSourceFiles) { throw 'No GMP.Tests C# source files were found for migration-target verification.' }
$literalTargetPattern = '(?<context>\b[A-Za-z_][A-Za-z0-9_]*)\.Database\.MigrateAsync\s*\(\s*"[^"]+"\s*\)'
$updatedFiles = 0
foreach ($sourceFile in $testSourceFiles) {
    $sourceText = [IO.File]::ReadAllText($sourceFile.FullName)
    $updatedText = [regex]::Replace($sourceText, $literalTargetPattern, '${context}.Database.MigrateAsync()')
    if ($updatedText -ne $sourceText) {
        [IO.File]::WriteAllText($sourceFile.FullName, $updatedText, [Text.UTF8Encoding]::new($false))
        $updatedFiles++
    }
}
$remainingLiteralTargets = @()
foreach ($sourceFile in $testSourceFiles) {
    $sourceText = [IO.File]::ReadAllText($sourceFile.FullName)
    if ($sourceText -match 'MigrateAsync\s*\(\s*"[^"]+"') {
        $remainingLiteralTargets += $sourceFile.FullName
    }
}
if ($remainingLiteralTargets.Count -gt 0) {
    throw "Hard-coded EF migration targets remain in test sources: $($remainingLiteralTargets -join ', ')"
}
$smokeSource = $testProgram.Text
if ($smokeSource -notmatch 'await\s+db\.Database\.MigrateAsync\s*\(\s*\)') {
    throw 'SQLite smoke test does not apply the registered migration chain using MigrateAsync().'
}
Write-Host "SQLite migration discovery v13.14 passed: updated $updatedFiles test source file(s); verified migration-chain application." -ForegroundColor Green
# Persist the staged smoke-test buffer before the downstream workflow step reads GMP.Tests/Program.cs.
# Without this write, the in-memory check passes but the disposal overlay sees the old file.
Write-Source $testProgram $testProgram.Text

# 2) Give the navigation column an independent vertical scroll viewport.
$main = Read-Source 'GMP.App/Views/MainWindow.cs'
$oldNav = '        Grid.SetColumn(_navigationPanel, 0); Grid.SetRow(_navigationPanel, 1); _shellGrid.Children.Add(_navigationPanel);'
$newNav = @'
        var navigationScrollViewer = new ScrollViewer
        {
            Content = _navigationPanel,
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled
        };
        Grid.SetColumn(navigationScrollViewer, 0);
        Grid.SetRow(navigationScrollViewer, 1);
        _shellGrid.Children.Add(navigationScrollViewer);
'@.TrimEnd()
if ($main.Text.Contains($oldNav)) {
    $main.Text = $main.Text.Replace($oldNav, $newNav)
} elseif (-not $main.Text.Contains('Content = _navigationPanel') -or
          -not $main.Text.Contains('VerticalScrollBarVisibility = ScrollBarVisibility.Auto')) {
    throw 'Navigation panel layout did not match the expected source; refusing a blind sidebar patch.'
}
if (-not $main.Text.Contains('VerticalScrollBarVisibility = ScrollBarVisibility.Auto')) {
    throw 'Sidebar ScrollViewer verification failed.'
}
Write-Source $main $main.Text

# 3) Stage OpenSSL 3 runtime DLLs beside both local llama-server executables.
$runtimeScript = Read-Source 'scripts/prepare-offline-runtime.ps1'
$revisionMarker = '$script:GmpOfflineRuntimeRevision = ''2026-12-05-efcore-modelbuilder-migration-namespace-fix-v12.5'''
$overlayMarker = '$script:GmpOfflineRuntimeOverlayRevision = ''2026-12-27-llama-openssl-runtime-deps-v13.8'''
if (-not $runtimeScript.Text.Contains($revisionMarker)) {
    throw 'Offline runtime base revision marker did not match; refusing to patch an unknown runtime script.'
}
if (-not $runtimeScript.Text.Contains($overlayMarker)) {
    $runtimeScript.Text = $runtimeScript.Text.Replace($revisionMarker, $revisionMarker + [Environment]::NewLine + $overlayMarker)
}

$copyAnchor = 'Get-ChildItem -Path $chatBuildServer.Directory.FullName -Filter ''*.dll'' -File | Copy-Item -Destination $chatRuntime -Force'
$dependencyBlock = @'

# GMP_LLAMA_OPENSSL_RUNTIME_DEPENDENCIES_V13_8
# The build runner PATH is not available on an offline target computer.
$opensslDllNames = @('libssl-3-x64.dll', 'libcrypto-3-x64.dll')
$opensslSearchDirectories = @()
if (-not [string]::IsNullOrWhiteSpace($env:PATH)) {
    $opensslSearchDirectories += $env:PATH -split [IO.Path]::PathSeparator
}
foreach ($root in @(
    $env:OPENSSL_ROOT_DIR,
    $env:OPENSSL_DIR,
    (Join-Path $env:ProgramFiles 'OpenSSL-Win64'),
    (Join-Path $env:ProgramFiles 'OpenSSL')
)) {
    if (-not [string]::IsNullOrWhiteSpace([string]$root)) {
        $opensslSearchDirectories += $root
        $opensslSearchDirectories += (Join-Path $root 'bin')
    }
}
$opensslSearchDirectories = @($opensslSearchDirectories | Where-Object {
    -not [string]::IsNullOrWhiteSpace([string]$_) -and (Test-Path -LiteralPath $_ -PathType Container)
} | Select-Object -Unique)

foreach ($dllName in $opensslDllNames) {
    $stagedDll = Join-Path $chatRuntime $dllName
    if (-not (Test-Path -LiteralPath $stagedDll -PathType Leaf)) {
        $sourceDll = $null
        foreach ($directory in $opensslSearchDirectories) {
            $candidate = Join-Path $directory $dllName
            if (Test-Path -LiteralPath $candidate -PathType Leaf) {
                $sourceDll = $candidate
                break
            }
        }
        if (-not $sourceDll) {
            $buildCandidate = Get-ChildItem -Path $llamaBuild -Filter $dllName -File -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($buildCandidate) { $sourceDll = $buildCandidate.FullName }
        }
        if (-not $sourceDll) {
            throw "Required llama-server runtime dependency $dllName was not found. Refusing to package a server that only works on the build runner."
        }
        Copy-Item -LiteralPath $sourceDll -Destination $stagedDll -Force
    }
    Copy-Item -LiteralPath $stagedDll -Destination $embedding -Force
}
foreach ($dllName in $opensslDllNames) {
    if (-not (Test-Path -LiteralPath (Join-Path $chatRuntime $dllName) -PathType Leaf) -or
        -not (Test-Path -LiteralPath (Join-Path $embedding $dllName) -PathType Leaf)) {
        throw "OpenSSL runtime dependency staging verification failed: $dllName"
    }
}
'@
if ($runtimeScript.Text.Contains($copyAnchor)) {
    if (-not $runtimeScript.Text.Contains('GMP_LLAMA_OPENSSL_RUNTIME_DEPENDENCIES_V13_8')) {
        $runtimeScript.Text = $runtimeScript.Text.Replace($copyAnchor, $copyAnchor + $dependencyBlock)
    }
} elseif (-not $runtimeScript.Text.Contains('GMP_LLAMA_OPENSSL_RUNTIME_DEPENDENCIES_V13_8')) {
    throw 'llama-server staging anchor was not found; refusing to patch an unknown runtime script.'
}
Write-Source $runtimeScript $runtimeScript.Text

$testPath = Join-Path $SourceRoot 'tests_runtime_db_sidebar_v13_8.py'
$testText = @'
from pathlib import Path

ROOT = Path(__file__).resolve().parent

def test_economic_operator_history_snapshot_declares_navigation_after_relationship():
    snapshot = (ROOT / "GMP.Data/Migrations/GmpDbContextModelSnapshot.cs").read_text(encoding="utf-8")
    assert 'e.Navigation("History")' not in snapshot
    assert 'WithMany("History")' in snapshot

def test_financial_working_paper_lines_navigation_follows_inverse_relationship():
    snapshot = (ROOT / "GMP.Data/Migrations/GmpDbContextModelSnapshot.cs").read_text(encoding="utf-8")
    relationship = snapshot.find('.WithMany("Lines")')
    navigation = snapshot.find('b.Entity("GMP.Core.Entities.FinancialWorkingPaper", e => e.Navigation("Lines"));')
    assert relationship >= 0
    assert navigation > relationship
    assert ' e.Navigation("Lines");' not in snapshot

def test_financial_working_paper_principal_snapshot_does_not_configure_lines_prematurely():
    snapshot = (ROOT / "GMP.Data/Migrations/GmpDbContextModelSnapshot.cs").read_text(encoding="utf-8")
    principal = next(line for line in snapshot.splitlines() if 'b.Entity("GMP.Core.Entities.FinancialWorkingPaper", e =>' in line and 'HasOne(' in line)
    assert 'Navigation("Lines")' not in principal

def test_committee_record_collection_navigations_match_existing_inverse_relationships():
    snapshot = (ROOT / "GMP.Data/Migrations/GmpDbContextModelSnapshot.cs").read_text(encoding="utf-8")
    for name in ("Members", "MinutesDrafts"):
        relationship = f'.WithMany("{name}")'
        navigation = f'e.Navigation("{name}");'
        if relationship not in snapshot:
            assert navigation not in snapshot, f"orphan CommitteeRecord navigation: {name}"
        else:
            relationship_at = snapshot.index(relationship)
            deferred = f'b.Entity("GMP.Core.Entities.CommitteeRecord", e => e.Navigation("{name}"));'
            assert deferred in snapshot
            assert snapshot.index(deferred) > relationship_at

def test_workspace_migration_creates_general_documents_table():
    migration = (ROOT / "GMP.Data/Migrations/202611100004_WorkspaceCompletion.cs").read_text(encoding="utf-8")
    assert "CREATE TABLE IF NOT EXISTS general_documents" in migration

def test_sidebar_has_an_independent_vertical_scroll_viewport():
    main = (ROOT / "GMP.App/Views/MainWindow.cs").read_text(encoding="utf-8")
    assert "Content = _navigationPanel" in main
    assert "VerticalScrollBarVisibility = ScrollBarVisibility.Auto" in main
    assert "_shellGrid.Children.Add(navigationScrollViewer)" in main

def test_offline_llama_package_stages_openssl_runtime_dependencies():
    runtime = (ROOT / "scripts/prepare-offline-runtime.ps1").read_text(encoding="utf-8")
    assert "GMP_LLAMA_OPENSSL_RUNTIME_DEPENDENCIES_V13_8" in runtime
    assert "libssl-3-x64.dll" in runtime
    assert "libcrypto-3-x64.dll" in runtime
    assert "Copy-Item -LiteralPath $stagedDll -Destination $embedding -Force" in runtime
'@
[IO.File]::WriteAllText($testPath, $testText, [Text.UTF8Encoding]::new($false))

Write-Host 'v13.8 runtime/database/sidebar source overlays applied and verified.' -ForegroundColor Green
) {
        $cleanLine = ''
    } else {
        $cleanLine = [regex]::Replace($navigationLine, 'e\.Navigation\("' + $navigationEscaped + '"\);', '', 1)
        # An empty generated entity block is unnecessary; remove only this
        # principal line, not any other entity line or same-named navigation.
        if ($cleanLine -match 'b\.Entity\("[^"]+",\s*e\s*=>\s*\{\s*\}\);\s*
    $snapshot.Text = $snapshot.Text.Remove(
        $navigationLineMatches[0].Groups['line'].Index,
        $navigationLineMatches[0].Groups['line'].Length
    ).Insert(
        $navigationLineMatches[0].Groups['line'].Index,
        $cleanLine
    )

    # Re-find the dependent relationship after the scoped line replacement,
    # then insert the declaration after its complete source line. Preserve the
    # ZIP's LF/CRLF convention; do not use Environment.NewLine as a search key.
    $relationshipMatches = [regex]::Matches($snapshot.Text, $relationshipPattern)
    if ($relationshipMatches.Count -ne 1) {
        throw "$PrincipalEntity.$NavigationName relationship changed during the scoped snapshot rewrite."
    }
    $relationshipEnd = $relationshipMatches[0].Index + $relationshipMatches[0].Length
    $lineFeedIndex = $snapshot.Text.IndexOf([char]10, $relationshipEnd)
    if ($lineFeedIndex -lt 0) {
        throw "$PrincipalEntity.$NavigationName relationship has no terminating newline; refusing an EOF append."
    }

    $deferredNavigation = '        b.Entity("' + $PrincipalEntity + '", e => e.Navigation("' + $NavigationName + '"));'
    if ([regex]::Matches($snapshot.Text, [regex]::Escape($deferredNavigation)).Count -ne 0) {
        throw "$PrincipalEntity.$NavigationName deferred declaration already exists unexpectedly."
    }
    $snapshot.Text = $snapshot.Text.Insert($lineFeedIndex + 1, $deferredNavigation + $sourceNewline)

    $verifiedRelationship = [regex]::Matches($snapshot.Text, $relationshipPattern)
    $verifiedNavigationCount = [regex]::Matches($snapshot.Text, [regex]::Escape($deferredNavigation)).Count
    $verifiedNavigationIndex = $snapshot.Text.IndexOf($deferredNavigation, [StringComparison]::Ordinal)
    if ($verifiedRelationship.Count -ne 1 -or
        $verifiedNavigationCount -ne 1 -or
        $verifiedNavigationIndex -le $verifiedRelationship[0].Index) {
        throw "$PrincipalEntity.$NavigationName was not deferred exactly once after its matching inverse relationship."
    }
    Write-Host "Verified EF snapshot navigation order: $PrincipalEntity.$NavigationName after $DependentEntity." -ForegroundColor Green
}

# These pairs are read from the actual GMP.Data/GmpDbContext.cs model and the
# matching dependent entities in the source archive.
Move-SnapshotNavigationAfterRelationship 'GMP.Core.Entities.EconomicOperator' 'GMP.Core.Entities.EconomicOperatorHistory' 'History'
Move-SnapshotNavigationAfterRelationship 'GMP.Core.Entities.FinancialWorkingPaper' 'GMP.Core.Entities.FinancialWorkingPaperLine' 'Lines'
Move-SnapshotNavigationAfterRelationship 'GMP.Core.Entities.SpecificationDocument' 'GMP.Core.Entities.SpecificationClause' 'Clauses'
Move-SnapshotNavigationAfterRelationship 'GMP.Core.Entities.SpecificationDocument' 'GMP.Core.Entities.SpecificationVersion' 'Versions'
Move-SnapshotNavigationAfterRelationship 'GMP.Core.Entities.CommitteeRecord' 'GMP.Core.Entities.CommitteeMember' 'Members'
Move-SnapshotNavigationAfterRelationship 'GMP.Core.Entities.CommitteeRecord' 'GMP.Core.Entities.CommitteeMinutesDraft' 'MinutesDrafts'

Write-Source $snapshot $snapshot.Text

# Add a real SQLite migration smoke test to the executable integration suite.
$testProgram = Read-Source 'GMP.Tests/Program.cs'
$migrationSmoke = @'
await Check("Fresh SQLite migration builds EF snapshot and preserves existing records", async () =>
{
    var root = Path.Combine(Path.GetTempPath(), "gmp-migration-smoke-" + Guid.NewGuid().ToString("N"));
    Directory.CreateDirectory(root);
    var databasePath = Path.Combine(root, "migration-smoke.db");
    try
    {
        var options = new DbContextOptionsBuilder<GmpDbContext>()
            .UseSqlite("Data Source=" + databasePath + ";Foreign Keys=True")
            .Options;
        await using (var db = new GmpDbContext(options))
        {
            await db.Database.MigrateAsync();
            db.Programs.Add(new ProgramRecord { ProgramNumber = "MIGRATION-SMOKE-01", Title = "Migration smoke record", AmountCentimes = 0 });
            await db.SaveChangesAsync();
        }
        await GmpDatabaseInitializer.InitializeAsync(databasePath);
        await using var verify = new GmpDbContext(options);
        var tables = await verify.Database.SqlQueryRaw<string>("SELECT name AS Value FROM sqlite_master WHERE type='table'").ToListAsync();
        Assert(tables.Contains("programs"), "The programs table was not created.");
        Assert(tables.Contains("general_documents"), "The general_documents table was not created.");
        Assert(tables.Contains("specification_documents") && tables.Contains("specification_clauses"), "Specification tables were not created.");
        Assert(await verify.Programs.AnyAsync(x => x.ProgramNumber == "MIGRATION-SMOKE-01"), "Existing program data was lost during pending migrations.");
        Assert(!(await verify.Database.GetPendingMigrationsAsync()).Any(), "Pending migrations remain after initialization.");
    }
    finally { if (Directory.Exists(root)) Directory.Delete(root, true); }
});
'@
if (-not $testProgram.Text.Contains('Fresh SQLite migration builds EF snapshot and preserves existing records')) {
    $summaryAnchor = 'Console.WriteLine($"RESULT: {passed} passed, {failed.Count} failed");'
    $summaryIndex = $testProgram.Text.LastIndexOf($summaryAnchor, [StringComparison]::Ordinal)
    if ($summaryIndex -ge 0) {
        $testProgram.Text = $testProgram.Text.Insert($summaryIndex, $migrationSmoke + [Environment]::NewLine)
    } else {
        # Source ZIP revisions may change the summary wording. Insert before the
        # final top-level Console.WriteLine instead of silently doing nothing.
        $summaryMatch = [regex]::Match($testProgram.Text, '(?m)^\s*Console\.WriteLine\(')
        $lastSummaryIndex = -1
        foreach ($match in [regex]::Matches($testProgram.Text, '(?m)^\s*Console\.WriteLine\(')) {
            $lastSummaryIndex = $match.Index
        }
        if ($lastSummaryIndex -lt 0) {
            throw 'Could not locate a stable top-level test-runner output anchor; SQLite smoke test was not inserted.'
        }
        $testProgram.Text = $testProgram.Text.Insert($lastSummaryIndex, $migrationSmoke + [Environment]::NewLine)
    }
}
if (-not $testProgram.Text.Contains('Fresh SQLite migration builds EF snapshot and preserves existing records') -or
    -not $testProgram.Text.Contains('await using var verify = new GmpDbContext(options);')) {
    throw 'SQLite migration smoke-test insertion verification failed; refusing to continue with an incomplete test suite.'
}

# GMP_SQLITE_MIGRATION_DISCOVERY_FIX_V13_14
# Apply all registered migrations in order. Do not target a migration ID:
# source archives may carry a different migration history.
$testSourceRoot = Join-Path $SourceRoot 'GMP.Tests'
$testSourceFiles = Get-ChildItem -LiteralPath $testSourceRoot -Filter '*.cs' -File -Recurse
if (-not $testSourceFiles) { throw 'No GMP.Tests C# source files were found for migration-target verification.' }
$literalTargetPattern = '(?<context>\b[A-Za-z_][A-Za-z0-9_]*)\.Database\.MigrateAsync\s*\(\s*"[^"]+"\s*\)'
$updatedFiles = 0
foreach ($sourceFile in $testSourceFiles) {
    $sourceText = [IO.File]::ReadAllText($sourceFile.FullName)
    $updatedText = [regex]::Replace($sourceText, $literalTargetPattern, '${context}.Database.MigrateAsync()')
    if ($updatedText -ne $sourceText) {
        [IO.File]::WriteAllText($sourceFile.FullName, $updatedText, [Text.UTF8Encoding]::new($false))
        $updatedFiles++
    }
}
$remainingLiteralTargets = @()
foreach ($sourceFile in $testSourceFiles) {
    $sourceText = [IO.File]::ReadAllText($sourceFile.FullName)
    if ($sourceText -match 'MigrateAsync\s*\(\s*"[^"]+"') {
        $remainingLiteralTargets += $sourceFile.FullName
    }
}
if ($remainingLiteralTargets.Count -gt 0) {
    throw "Hard-coded EF migration targets remain in test sources: $($remainingLiteralTargets -join ', ')"
}
$smokeSource = $testProgram.Text
if ($smokeSource -notmatch 'await\s+db\.Database\.MigrateAsync\s*\(\s*\)') {
    throw 'SQLite smoke test does not apply the registered migration chain using MigrateAsync().'
}
Write-Host "SQLite migration discovery v13.14 passed: updated $updatedFiles test source file(s); verified migration-chain application." -ForegroundColor Green
# Persist the staged smoke-test buffer before the downstream workflow step reads GMP.Tests/Program.cs.
# Without this write, the in-memory check passes but the disposal overlay sees the old file.
Write-Source $testProgram $testProgram.Text

# 2) Give the navigation column an independent vertical scroll viewport.
$main = Read-Source 'GMP.App/Views/MainWindow.cs'
$oldNav = '        Grid.SetColumn(_navigationPanel, 0); Grid.SetRow(_navigationPanel, 1); _shellGrid.Children.Add(_navigationPanel);'
$newNav = @'
        var navigationScrollViewer = new ScrollViewer
        {
            Content = _navigationPanel,
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled
        };
        Grid.SetColumn(navigationScrollViewer, 0);
        Grid.SetRow(navigationScrollViewer, 1);
        _shellGrid.Children.Add(navigationScrollViewer);
'@.TrimEnd()
if ($main.Text.Contains($oldNav)) {
    $main.Text = $main.Text.Replace($oldNav, $newNav)
} elseif (-not $main.Text.Contains('Content = _navigationPanel') -or
          -not $main.Text.Contains('VerticalScrollBarVisibility = ScrollBarVisibility.Auto')) {
    throw 'Navigation panel layout did not match the expected source; refusing a blind sidebar patch.'
}
if (-not $main.Text.Contains('VerticalScrollBarVisibility = ScrollBarVisibility.Auto')) {
    throw 'Sidebar ScrollViewer verification failed.'
}
Write-Source $main $main.Text

# 3) Stage OpenSSL 3 runtime DLLs beside both local llama-server executables.
$runtimeScript = Read-Source 'scripts/prepare-offline-runtime.ps1'
$revisionMarker = '$script:GmpOfflineRuntimeRevision = ''2026-12-05-efcore-modelbuilder-migration-namespace-fix-v12.5'''
$overlayMarker = '$script:GmpOfflineRuntimeOverlayRevision = ''2026-12-27-llama-openssl-runtime-deps-v13.8'''
if (-not $runtimeScript.Text.Contains($revisionMarker)) {
    throw 'Offline runtime base revision marker did not match; refusing to patch an unknown runtime script.'
}
if (-not $runtimeScript.Text.Contains($overlayMarker)) {
    $runtimeScript.Text = $runtimeScript.Text.Replace($revisionMarker, $revisionMarker + [Environment]::NewLine + $overlayMarker)
}

$copyAnchor = 'Get-ChildItem -Path $chatBuildServer.Directory.FullName -Filter ''*.dll'' -File | Copy-Item -Destination $chatRuntime -Force'
$dependencyBlock = @'

# GMP_LLAMA_OPENSSL_RUNTIME_DEPENDENCIES_V13_8
# The build runner PATH is not available on an offline target computer.
$opensslDllNames = @('libssl-3-x64.dll', 'libcrypto-3-x64.dll')
$opensslSearchDirectories = @()
if (-not [string]::IsNullOrWhiteSpace($env:PATH)) {
    $opensslSearchDirectories += $env:PATH -split [IO.Path]::PathSeparator
}
foreach ($root in @(
    $env:OPENSSL_ROOT_DIR,
    $env:OPENSSL_DIR,
    (Join-Path $env:ProgramFiles 'OpenSSL-Win64'),
    (Join-Path $env:ProgramFiles 'OpenSSL')
)) {
    if (-not [string]::IsNullOrWhiteSpace([string]$root)) {
        $opensslSearchDirectories += $root
        $opensslSearchDirectories += (Join-Path $root 'bin')
    }
}
$opensslSearchDirectories = @($opensslSearchDirectories | Where-Object {
    -not [string]::IsNullOrWhiteSpace([string]$_) -and (Test-Path -LiteralPath $_ -PathType Container)
} | Select-Object -Unique)

foreach ($dllName in $opensslDllNames) {
    $stagedDll = Join-Path $chatRuntime $dllName
    if (-not (Test-Path -LiteralPath $stagedDll -PathType Leaf)) {
        $sourceDll = $null
        foreach ($directory in $opensslSearchDirectories) {
            $candidate = Join-Path $directory $dllName
            if (Test-Path -LiteralPath $candidate -PathType Leaf) {
                $sourceDll = $candidate
                break
            }
        }
        if (-not $sourceDll) {
            $buildCandidate = Get-ChildItem -Path $llamaBuild -Filter $dllName -File -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($buildCandidate) { $sourceDll = $buildCandidate.FullName }
        }
        if (-not $sourceDll) {
            throw "Required llama-server runtime dependency $dllName was not found. Refusing to package a server that only works on the build runner."
        }
        Copy-Item -LiteralPath $sourceDll -Destination $stagedDll -Force
    }
    Copy-Item -LiteralPath $stagedDll -Destination $embedding -Force
}
foreach ($dllName in $opensslDllNames) {
    if (-not (Test-Path -LiteralPath (Join-Path $chatRuntime $dllName) -PathType Leaf) -or
        -not (Test-Path -LiteralPath (Join-Path $embedding $dllName) -PathType Leaf)) {
        throw "OpenSSL runtime dependency staging verification failed: $dllName"
    }
}
'@
if ($runtimeScript.Text.Contains($copyAnchor)) {
    if (-not $runtimeScript.Text.Contains('GMP_LLAMA_OPENSSL_RUNTIME_DEPENDENCIES_V13_8')) {
        $runtimeScript.Text = $runtimeScript.Text.Replace($copyAnchor, $copyAnchor + $dependencyBlock)
    }
} elseif (-not $runtimeScript.Text.Contains('GMP_LLAMA_OPENSSL_RUNTIME_DEPENDENCIES_V13_8')) {
    throw 'llama-server staging anchor was not found; refusing to patch an unknown runtime script.'
}
Write-Source $runtimeScript $runtimeScript.Text

$testPath = Join-Path $SourceRoot 'tests_runtime_db_sidebar_v13_8.py'
$testText = @'
from pathlib import Path

ROOT = Path(__file__).resolve().parent

def test_economic_operator_history_snapshot_declares_navigation_after_relationship():
    snapshot = (ROOT / "GMP.Data/Migrations/GmpDbContextModelSnapshot.cs").read_text(encoding="utf-8")
    assert 'e.Navigation("History")' not in snapshot
    assert 'WithMany("History")' in snapshot

def test_financial_working_paper_lines_navigation_follows_inverse_relationship():
    snapshot = (ROOT / "GMP.Data/Migrations/GmpDbContextModelSnapshot.cs").read_text(encoding="utf-8")
    relationship = snapshot.find('.WithMany("Lines")')
    navigation = snapshot.find('b.Entity("GMP.Core.Entities.FinancialWorkingPaper", e => e.Navigation("Lines"));')
    assert relationship >= 0
    assert navigation > relationship
    assert ' e.Navigation("Lines");' not in snapshot

def test_financial_working_paper_principal_snapshot_does_not_configure_lines_prematurely():
    snapshot = (ROOT / "GMP.Data/Migrations/GmpDbContextModelSnapshot.cs").read_text(encoding="utf-8")
    principal = next(line for line in snapshot.splitlines() if 'b.Entity("GMP.Core.Entities.FinancialWorkingPaper", e =>' in line and 'HasOne(' in line)
    assert 'Navigation("Lines")' not in principal

def test_committee_record_collection_navigations_match_existing_inverse_relationships():
    snapshot = (ROOT / "GMP.Data/Migrations/GmpDbContextModelSnapshot.cs").read_text(encoding="utf-8")
    for name in ("Members", "MinutesDrafts"):
        relationship = f'.WithMany("{name}")'
        navigation = f'e.Navigation("{name}");'
        if relationship not in snapshot:
            assert navigation not in snapshot, f"orphan CommitteeRecord navigation: {name}"
        else:
            relationship_at = snapshot.index(relationship)
            deferred = f'b.Entity("GMP.Core.Entities.CommitteeRecord", e => e.Navigation("{name}"));'
            assert deferred in snapshot
            assert snapshot.index(deferred) > relationship_at

def test_workspace_migration_creates_general_documents_table():
    migration = (ROOT / "GMP.Data/Migrations/202611100004_WorkspaceCompletion.cs").read_text(encoding="utf-8")
    assert "CREATE TABLE IF NOT EXISTS general_documents" in migration

def test_sidebar_has_an_independent_vertical_scroll_viewport():
    main = (ROOT / "GMP.App/Views/MainWindow.cs").read_text(encoding="utf-8")
    assert "Content = _navigationPanel" in main
    assert "VerticalScrollBarVisibility = ScrollBarVisibility.Auto" in main
    assert "_shellGrid.Children.Add(navigationScrollViewer)" in main

def test_offline_llama_package_stages_openssl_runtime_dependencies():
    runtime = (ROOT / "scripts/prepare-offline-runtime.ps1").read_text(encoding="utf-8")
    assert "GMP_LLAMA_OPENSSL_RUNTIME_DEPENDENCIES_V13_8" in runtime
    assert "libssl-3-x64.dll" in runtime
    assert "libcrypto-3-x64.dll" in runtime
    assert "Copy-Item -LiteralPath $stagedDll -Destination $embedding -Force" in runtime
'@
[IO.File]::WriteAllText($testPath, $testText, [Text.UTF8Encoding]::new($false))

Write-Host 'v13.8 runtime/database/sidebar source overlays applied and verified.' -ForegroundColor Green
) {
            $cleanLine = ''
        }
    }
    $snapshot.Text = $snapshot.Text.Remove(
        $navigationLineMatches[0].Groups['line'].Index,
        $navigationLineMatches[0].Groups['line'].Length
    ).Insert(
        $navigationLineMatches[0].Groups['line'].Index,
        $cleanLine
    )

    # Re-find the dependent relationship after the scoped line replacement,
    # then insert the declaration after its complete source line. Preserve the
    # ZIP's LF/CRLF convention; do not use Environment.NewLine as a search key.
    $relationshipMatches = [regex]::Matches($snapshot.Text, $relationshipPattern)
    if ($relationshipMatches.Count -ne 1) {
        throw "$PrincipalEntity.$NavigationName relationship changed during the scoped snapshot rewrite."
    }
    $relationshipEnd = $relationshipMatches[0].Index + $relationshipMatches[0].Length
    $lineFeedIndex = $snapshot.Text.IndexOf([char]10, $relationshipEnd)
    if ($lineFeedIndex -lt 0) {
        throw "$PrincipalEntity.$NavigationName relationship has no terminating newline; refusing an EOF append."
    }

    $deferredNavigation = '        b.Entity("' + $PrincipalEntity + '", e => e.Navigation("' + $NavigationName + '"));'
    if ([regex]::Matches($snapshot.Text, [regex]::Escape($deferredNavigation)).Count -ne 0) {
        throw "$PrincipalEntity.$NavigationName deferred declaration already exists unexpectedly."
    }
    $snapshot.Text = $snapshot.Text.Insert($lineFeedIndex + 1, $deferredNavigation + $sourceNewline)

    $verifiedRelationship = [regex]::Matches($snapshot.Text, $relationshipPattern)
    $verifiedNavigationCount = [regex]::Matches($snapshot.Text, [regex]::Escape($deferredNavigation)).Count
    $verifiedNavigationIndex = $snapshot.Text.IndexOf($deferredNavigation, [StringComparison]::Ordinal)
    if ($verifiedRelationship.Count -ne 1 -or
        $verifiedNavigationCount -ne 1 -or
        $verifiedNavigationIndex -le $verifiedRelationship[0].Index) {
        throw "$PrincipalEntity.$NavigationName was not deferred exactly once after its matching inverse relationship."
    }
    Write-Host "Verified EF snapshot navigation order: $PrincipalEntity.$NavigationName after $DependentEntity." -ForegroundColor Green
}

# These pairs are read from the actual GMP.Data/GmpDbContext.cs model and the
# matching dependent entities in the source archive.
Move-SnapshotNavigationAfterRelationship 'GMP.Core.Entities.EconomicOperator' 'GMP.Core.Entities.EconomicOperatorHistory' 'History'
Move-SnapshotNavigationAfterRelationship 'GMP.Core.Entities.FinancialWorkingPaper' 'GMP.Core.Entities.FinancialWorkingPaperLine' 'Lines'
Move-SnapshotNavigationAfterRelationship 'GMP.Core.Entities.SpecificationDocument' 'GMP.Core.Entities.SpecificationClause' 'Clauses'
Move-SnapshotNavigationAfterRelationship 'GMP.Core.Entities.SpecificationDocument' 'GMP.Core.Entities.SpecificationVersion' 'Versions'
Move-SnapshotNavigationAfterRelationship 'GMP.Core.Entities.CommitteeRecord' 'GMP.Core.Entities.CommitteeMember' 'Members'
Move-SnapshotNavigationAfterRelationship 'GMP.Core.Entities.CommitteeRecord' 'GMP.Core.Entities.CommitteeMinutesDraft' 'MinutesDrafts'

Write-Source $snapshot $snapshot.Text

# Add a real SQLite migration smoke test to the executable integration suite.
$testProgram = Read-Source 'GMP.Tests/Program.cs'
$migrationSmoke = @'
await Check("Fresh SQLite migration builds EF snapshot and preserves existing records", async () =>
{
    var root = Path.Combine(Path.GetTempPath(), "gmp-migration-smoke-" + Guid.NewGuid().ToString("N"));
    Directory.CreateDirectory(root);
    var databasePath = Path.Combine(root, "migration-smoke.db");
    try
    {
        var options = new DbContextOptionsBuilder<GmpDbContext>()
            .UseSqlite("Data Source=" + databasePath + ";Foreign Keys=True")
            .Options;
        await using (var db = new GmpDbContext(options))
        {
            await db.Database.MigrateAsync();
            db.Programs.Add(new ProgramRecord { ProgramNumber = "MIGRATION-SMOKE-01", Title = "Migration smoke record", AmountCentimes = 0 });
            await db.SaveChangesAsync();
        }
        await GmpDatabaseInitializer.InitializeAsync(databasePath);
        await using var verify = new GmpDbContext(options);
        var tables = await verify.Database.SqlQueryRaw<string>("SELECT name AS Value FROM sqlite_master WHERE type='table'").ToListAsync();
        Assert(tables.Contains("programs"), "The programs table was not created.");
        Assert(tables.Contains("general_documents"), "The general_documents table was not created.");
        Assert(tables.Contains("specification_documents") && tables.Contains("specification_clauses"), "Specification tables were not created.");
        Assert(await verify.Programs.AnyAsync(x => x.ProgramNumber == "MIGRATION-SMOKE-01"), "Existing program data was lost during pending migrations.");
        Assert(!(await verify.Database.GetPendingMigrationsAsync()).Any(), "Pending migrations remain after initialization.");
    }
    finally { if (Directory.Exists(root)) Directory.Delete(root, true); }
});
'@
if (-not $testProgram.Text.Contains('Fresh SQLite migration builds EF snapshot and preserves existing records')) {
    $summaryAnchor = 'Console.WriteLine($"RESULT: {passed} passed, {failed.Count} failed");'
    $summaryIndex = $testProgram.Text.LastIndexOf($summaryAnchor, [StringComparison]::Ordinal)
    if ($summaryIndex -ge 0) {
        $testProgram.Text = $testProgram.Text.Insert($summaryIndex, $migrationSmoke + [Environment]::NewLine)
    } else {
        # Source ZIP revisions may change the summary wording. Insert before the
        # final top-level Console.WriteLine instead of silently doing nothing.
        $summaryMatch = [regex]::Match($testProgram.Text, '(?m)^\s*Console\.WriteLine\(')
        $lastSummaryIndex = -1
        foreach ($match in [regex]::Matches($testProgram.Text, '(?m)^\s*Console\.WriteLine\(')) {
            $lastSummaryIndex = $match.Index
        }
        if ($lastSummaryIndex -lt 0) {
            throw 'Could not locate a stable top-level test-runner output anchor; SQLite smoke test was not inserted.'
        }
        $testProgram.Text = $testProgram.Text.Insert($lastSummaryIndex, $migrationSmoke + [Environment]::NewLine)
    }
}
if (-not $testProgram.Text.Contains('Fresh SQLite migration builds EF snapshot and preserves existing records') -or
    -not $testProgram.Text.Contains('await using var verify = new GmpDbContext(options);')) {
    throw 'SQLite migration smoke-test insertion verification failed; refusing to continue with an incomplete test suite.'
}

# GMP_SQLITE_MIGRATION_DISCOVERY_FIX_V13_14
# Apply all registered migrations in order. Do not target a migration ID:
# source archives may carry a different migration history.
$testSourceRoot = Join-Path $SourceRoot 'GMP.Tests'
$testSourceFiles = Get-ChildItem -LiteralPath $testSourceRoot -Filter '*.cs' -File -Recurse
if (-not $testSourceFiles) { throw 'No GMP.Tests C# source files were found for migration-target verification.' }
$literalTargetPattern = '(?<context>\b[A-Za-z_][A-Za-z0-9_]*)\.Database\.MigrateAsync\s*\(\s*"[^"]+"\s*\)'
$updatedFiles = 0
foreach ($sourceFile in $testSourceFiles) {
    $sourceText = [IO.File]::ReadAllText($sourceFile.FullName)
    $updatedText = [regex]::Replace($sourceText, $literalTargetPattern, '${context}.Database.MigrateAsync()')
    if ($updatedText -ne $sourceText) {
        [IO.File]::WriteAllText($sourceFile.FullName, $updatedText, [Text.UTF8Encoding]::new($false))
        $updatedFiles++
    }
}
$remainingLiteralTargets = @()
foreach ($sourceFile in $testSourceFiles) {
    $sourceText = [IO.File]::ReadAllText($sourceFile.FullName)
    if ($sourceText -match 'MigrateAsync\s*\(\s*"[^"]+"') {
        $remainingLiteralTargets += $sourceFile.FullName
    }
}
if ($remainingLiteralTargets.Count -gt 0) {
    throw "Hard-coded EF migration targets remain in test sources: $($remainingLiteralTargets -join ', ')"
}
$smokeSource = $testProgram.Text
if ($smokeSource -notmatch 'await\s+db\.Database\.MigrateAsync\s*\(\s*\)') {
    throw 'SQLite smoke test does not apply the registered migration chain using MigrateAsync().'
}
Write-Host "SQLite migration discovery v13.14 passed: updated $updatedFiles test source file(s); verified migration-chain application." -ForegroundColor Green
# Persist the staged smoke-test buffer before the downstream workflow step reads GMP.Tests/Program.cs.
# Without this write, the in-memory check passes but the disposal overlay sees the old file.
Write-Source $testProgram $testProgram.Text

# 2) Give the navigation column an independent vertical scroll viewport.
$main = Read-Source 'GMP.App/Views/MainWindow.cs'
$oldNav = '        Grid.SetColumn(_navigationPanel, 0); Grid.SetRow(_navigationPanel, 1); _shellGrid.Children.Add(_navigationPanel);'
$newNav = @'
        var navigationScrollViewer = new ScrollViewer
        {
            Content = _navigationPanel,
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled
        };
        Grid.SetColumn(navigationScrollViewer, 0);
        Grid.SetRow(navigationScrollViewer, 1);
        _shellGrid.Children.Add(navigationScrollViewer);
'@.TrimEnd()
if ($main.Text.Contains($oldNav)) {
    $main.Text = $main.Text.Replace($oldNav, $newNav)
} elseif (-not $main.Text.Contains('Content = _navigationPanel') -or
          -not $main.Text.Contains('VerticalScrollBarVisibility = ScrollBarVisibility.Auto')) {
    throw 'Navigation panel layout did not match the expected source; refusing a blind sidebar patch.'
}
if (-not $main.Text.Contains('VerticalScrollBarVisibility = ScrollBarVisibility.Auto')) {
    throw 'Sidebar ScrollViewer verification failed.'
}
Write-Source $main $main.Text

# 3) Stage OpenSSL 3 runtime DLLs beside both local llama-server executables.
$runtimeScript = Read-Source 'scripts/prepare-offline-runtime.ps1'
$revisionMarker = '$script:GmpOfflineRuntimeRevision = ''2026-12-05-efcore-modelbuilder-migration-namespace-fix-v12.5'''
$overlayMarker = '$script:GmpOfflineRuntimeOverlayRevision = ''2026-12-27-llama-openssl-runtime-deps-v13.8'''
if (-not $runtimeScript.Text.Contains($revisionMarker)) {
    throw 'Offline runtime base revision marker did not match; refusing to patch an unknown runtime script.'
}
if (-not $runtimeScript.Text.Contains($overlayMarker)) {
    $runtimeScript.Text = $runtimeScript.Text.Replace($revisionMarker, $revisionMarker + [Environment]::NewLine + $overlayMarker)
}

$copyAnchor = 'Get-ChildItem -Path $chatBuildServer.Directory.FullName -Filter ''*.dll'' -File | Copy-Item -Destination $chatRuntime -Force'
$dependencyBlock = @'

# GMP_LLAMA_OPENSSL_RUNTIME_DEPENDENCIES_V13_8
# The build runner PATH is not available on an offline target computer.
$opensslDllNames = @('libssl-3-x64.dll', 'libcrypto-3-x64.dll')
$opensslSearchDirectories = @()
if (-not [string]::IsNullOrWhiteSpace($env:PATH)) {
    $opensslSearchDirectories += $env:PATH -split [IO.Path]::PathSeparator
}
foreach ($root in @(
    $env:OPENSSL_ROOT_DIR,
    $env:OPENSSL_DIR,
    (Join-Path $env:ProgramFiles 'OpenSSL-Win64'),
    (Join-Path $env:ProgramFiles 'OpenSSL')
)) {
    if (-not [string]::IsNullOrWhiteSpace([string]$root)) {
        $opensslSearchDirectories += $root
        $opensslSearchDirectories += (Join-Path $root 'bin')
    }
}
$opensslSearchDirectories = @($opensslSearchDirectories | Where-Object {
    -not [string]::IsNullOrWhiteSpace([string]$_) -and (Test-Path -LiteralPath $_ -PathType Container)
} | Select-Object -Unique)

foreach ($dllName in $opensslDllNames) {
    $stagedDll = Join-Path $chatRuntime $dllName
    if (-not (Test-Path -LiteralPath $stagedDll -PathType Leaf)) {
        $sourceDll = $null
        foreach ($directory in $opensslSearchDirectories) {
            $candidate = Join-Path $directory $dllName
            if (Test-Path -LiteralPath $candidate -PathType Leaf) {
                $sourceDll = $candidate
                break
            }
        }
        if (-not $sourceDll) {
            $buildCandidate = Get-ChildItem -Path $llamaBuild -Filter $dllName -File -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($buildCandidate) { $sourceDll = $buildCandidate.FullName }
        }
        if (-not $sourceDll) {
            throw "Required llama-server runtime dependency $dllName was not found. Refusing to package a server that only works on the build runner."
        }
        Copy-Item -LiteralPath $sourceDll -Destination $stagedDll -Force
    }
    Copy-Item -LiteralPath $stagedDll -Destination $embedding -Force
}
foreach ($dllName in $opensslDllNames) {
    if (-not (Test-Path -LiteralPath (Join-Path $chatRuntime $dllName) -PathType Leaf) -or
        -not (Test-Path -LiteralPath (Join-Path $embedding $dllName) -PathType Leaf)) {
        throw "OpenSSL runtime dependency staging verification failed: $dllName"
    }
}
'@
if ($runtimeScript.Text.Contains($copyAnchor)) {
    if (-not $runtimeScript.Text.Contains('GMP_LLAMA_OPENSSL_RUNTIME_DEPENDENCIES_V13_8')) {
        $runtimeScript.Text = $runtimeScript.Text.Replace($copyAnchor, $copyAnchor + $dependencyBlock)
    }
} elseif (-not $runtimeScript.Text.Contains('GMP_LLAMA_OPENSSL_RUNTIME_DEPENDENCIES_V13_8')) {
    throw 'llama-server staging anchor was not found; refusing to patch an unknown runtime script.'
}
Write-Source $runtimeScript $runtimeScript.Text

$testPath = Join-Path $SourceRoot 'tests_runtime_db_sidebar_v13_8.py'
$testText = @'
from pathlib import Path

ROOT = Path(__file__).resolve().parent

def test_economic_operator_history_snapshot_declares_navigation_after_relationship():
    snapshot = (ROOT / "GMP.Data/Migrations/GmpDbContextModelSnapshot.cs").read_text(encoding="utf-8")
    assert 'e.Navigation("History")' not in snapshot
    assert 'WithMany("History")' in snapshot

def test_financial_working_paper_lines_navigation_follows_inverse_relationship():
    snapshot = (ROOT / "GMP.Data/Migrations/GmpDbContextModelSnapshot.cs").read_text(encoding="utf-8")
    relationship = snapshot.find('.WithMany("Lines")')
    navigation = snapshot.find('b.Entity("GMP.Core.Entities.FinancialWorkingPaper", e => e.Navigation("Lines"));')
    assert relationship >= 0
    assert navigation > relationship
    assert ' e.Navigation("Lines");' not in snapshot

def test_financial_working_paper_principal_snapshot_does_not_configure_lines_prematurely():
    snapshot = (ROOT / "GMP.Data/Migrations/GmpDbContextModelSnapshot.cs").read_text(encoding="utf-8")
    principal = next(line for line in snapshot.splitlines() if 'b.Entity("GMP.Core.Entities.FinancialWorkingPaper", e =>' in line and 'HasOne(' in line)
    assert 'Navigation("Lines")' not in principal

def test_committee_record_collection_navigations_match_existing_inverse_relationships():
    snapshot = (ROOT / "GMP.Data/Migrations/GmpDbContextModelSnapshot.cs").read_text(encoding="utf-8")
    for name in ("Members", "MinutesDrafts"):
        relationship = f'.WithMany("{name}")'
        navigation = f'e.Navigation("{name}");'
        if relationship not in snapshot:
            assert navigation not in snapshot, f"orphan CommitteeRecord navigation: {name}"
        else:
            relationship_at = snapshot.index(relationship)
            deferred = f'b.Entity("GMP.Core.Entities.CommitteeRecord", e => e.Navigation("{name}"));'
            assert deferred in snapshot
            assert snapshot.index(deferred) > relationship_at

def test_workspace_migration_creates_general_documents_table():
    migration = (ROOT / "GMP.Data/Migrations/202611100004_WorkspaceCompletion.cs").read_text(encoding="utf-8")
    assert "CREATE TABLE IF NOT EXISTS general_documents" in migration

def test_sidebar_has_an_independent_vertical_scroll_viewport():
    main = (ROOT / "GMP.App/Views/MainWindow.cs").read_text(encoding="utf-8")
    assert "Content = _navigationPanel" in main
    assert "VerticalScrollBarVisibility = ScrollBarVisibility.Auto" in main
    assert "_shellGrid.Children.Add(navigationScrollViewer)" in main

def test_offline_llama_package_stages_openssl_runtime_dependencies():
    runtime = (ROOT / "scripts/prepare-offline-runtime.ps1").read_text(encoding="utf-8")
    assert "GMP_LLAMA_OPENSSL_RUNTIME_DEPENDENCIES_V13_8" in runtime
    assert "libssl-3-x64.dll" in runtime
    assert "libcrypto-3-x64.dll" in runtime
    assert "Copy-Item -LiteralPath $stagedDll -Destination $embedding -Force" in runtime
'@
[IO.File]::WriteAllText($testPath, $testText, [Text.UTF8Encoding]::new($false))

Write-Host 'v13.8 runtime/database/sidebar source overlays applied and verified.' -ForegroundColor Green
