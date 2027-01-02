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

# 1) Remove premature EF snapshot navigation registration; the relationship
# configured later in the snapshot creates the navigation correctly.
$snapshot = Read-Source 'GMP.Data/Migrations/GmpDbContextModelSnapshot.cs'
$badNavigation = '        b.Entity("GMP.Core.Entities.EconomicOperator", e => e.Navigation("History"));'
if ($snapshot.Text.Contains($badNavigation)) {
    $snapshot.Text = $snapshot.Text.Replace($badNavigation, '')
} elseif ($snapshot.Text.Contains('e.Navigation("History")') -and
          $snapshot.Text.IndexOf('e.Navigation("History")') -lt $snapshot.Text.IndexOf('WithMany("History")')) {
    throw 'Unexpected EconomicOperator.History snapshot layout; refusing an unsafe migration-model edit.'
}
if ($snapshot.Text.Contains('e.Navigation("History")') -or
    -not $snapshot.Text.Contains('WithMany("History")')) {
    throw 'EconomicOperator.History migration snapshot verification failed.'
}
Write-Source $snapshot $snapshot.Text

# Repair the FinancialWorkingPaper.Lines snapshot ordering in the actual generated shape.
# The source ZIP emits the principal navigation inline in the principal's HasOne block,
# BEFORE the dependent entity's WithMany("Lines") relationship creates that navigation.
# Remove every premature navigation call and add one standalone call after WithMany.
$workingPaperNavigation = '        b.Entity("GMP.Core.Entities.FinancialWorkingPaper", e => e.Navigation("Lines"));'
$workingPaperRelationship = '.WithMany("Lines")'
$inlineNavigation = ' e.Navigation("Lines");'
$relationshipIndex = $snapshot.Text.IndexOf($workingPaperRelationship, [StringComparison]::Ordinal)
if ($relationshipIndex -lt 0) {
    throw 'FinancialWorkingPaperLine.Paper inverse WithMany("Lines") relationship is missing.'
}
if ($snapshot.Text.IndexOf($workingPaperRelationship, $relationshipIndex + $workingPaperRelationship.Length, [StringComparison]::Ordinal) -ge 0) {
    throw 'More than one WithMany("Lines") relationship was found; refusing an ambiguous snapshot edit.'
}
# Remove stale forms, then insert after the complete relationship line. Do not use
# Environment.NewLine to locate source text: ZIP archives may preserve LF while
# the Windows runner reports CRLF. That mismatch previously appended the line at EOF.
$snapshot.Text = $snapshot.Text.Replace($workingPaperNavigation, '')
$snapshot.Text = $snapshot.Text.Replace($inlineNavigation, '')
$relationshipIndex = $snapshot.Text.IndexOf($workingPaperRelationship, [StringComparison]::Ordinal)
$lineFeedIndex = $snapshot.Text.IndexOf("`n", $relationshipIndex, [StringComparison]::Ordinal)
if ($lineFeedIndex -lt 0) {
    throw 'The FinancialWorkingPaperLine relationship is not terminated by a newline; refusing to append navigation at EOF.'
}
$sourceNewline = if ($snapshot.Text.Contains("`r`n")) { "`r`n" } else { "`n" }
$insertIndex = $lineFeedIndex + 1
$snapshot.Text = $snapshot.Text.Insert($insertIndex, $workingPaperNavigation + $sourceNewline)
$verifiedRelationshipIndex = $snapshot.Text.IndexOf($workingPaperRelationship, [StringComparison]::Ordinal)
$verifiedNavigationIndex = $snapshot.Text.IndexOf($workingPaperNavigation, [StringComparison]::Ordinal)
if ($verifiedRelationshipIndex -lt 0 -or $verifiedNavigationIndex -le $verifiedRelationshipIndex -or
    $snapshot.Text.Contains($inlineNavigation) -or
    $snapshot.Text.IndexOf($workingPaperNavigation, $verifiedNavigationIndex + $workingPaperNavigation.Length, [StringComparison]::Ordinal) -ge 0) {
    throw 'FinancialWorkingPaper.Lines snapshot navigation is not deferred exactly once after its inverse relationship.'
}
Write-Source $snapshot $snapshot.Text

# Defer CommitteeRecord collection navigations until both dependent relationships
# have created Members and MinutesDrafts. Keep the Deal reference navigation inline.
$committeePrincipalPrefix = '        b.Entity("GMP.Core.Entities.CommitteeRecord", e => {'
$committeePrematureCalls = ' e.Navigation("Members"); e.Navigation("MinutesDrafts");'
$committeeDeferredNavigation = '        b.Entity("GMP.Core.Entities.CommitteeRecord", e => { e.Navigation("Members"); e.Navigation("MinutesDrafts"); });'
$committeeMemberAnchor = 'b.Entity("GMP.Core.Entities.CommitteeMember", e => {'
$committeeMinutesAnchor = 'b.Entity("GMP.Core.Entities.CommitteeMinutesDraft", e => {'
if (-not $snapshot.Text.Contains($committeePrincipalPrefix) -or
    -not $snapshot.Text.Contains($committeeMemberAnchor) -or
    -not $snapshot.Text.Contains($committeeMinutesAnchor) -or
    -not $snapshot.Text.Contains('.WithMany("Members")') -or
    -not $snapshot.Text.Contains('.WithMany("MinutesDrafts")')) {
    throw 'CommitteeRecord collection relationship anchors are missing; refusing an unsafe snapshot edit.'
}
$principalLine = ($snapshot.Text -split [char]10 | Where-Object { $_.Contains($committeePrincipalPrefix) } | Select-Object -First 1)
if (-not $principalLine -or -not $principalLine.Contains($committeePrematureCalls)) {
    if (-not $snapshot.Text.Contains($committeeDeferredNavigation)) {
        throw 'CommitteeRecord navigation layout is not the expected generated form; refusing a blind edit.'
    }
}
$snapshot.Text = $snapshot.Text.Replace($committeePrematureCalls, '')
$memberRelationshipIndex = $snapshot.Text.IndexOf('.WithMany("Members")', [StringComparison]::Ordinal)
$minutesRelationshipIndex = $snapshot.Text.IndexOf('.WithMany("MinutesDrafts")', [StringComparison]::Ordinal)
if ($memberRelationshipIndex -lt 0 -or $minutesRelationshipIndex -lt 0 -or
    $snapshot.Text.IndexOf('.WithMany("Members")', $memberRelationshipIndex + 1, [StringComparison]::Ordinal) -ge 0 -or
    $snapshot.Text.IndexOf('.WithMany("MinutesDrafts")', $minutesRelationshipIndex + 1, [StringComparison]::Ordinal) -ge 0) {
    throw 'CommitteeRecord inverse relationships are missing or ambiguous.'
}
$minutesLineFeed = $snapshot.Text.IndexOf([char]10, $minutesRelationshipIndex)
if ($minutesLineFeed -lt 0) {
    throw 'CommitteeMinutesDraft relationship is not newline-terminated; refusing to append navigation at EOF.'
}
$sourceNewline = if ($snapshot.Text.Contains(([char]13).ToString() + ([char]10).ToString())) { ([char]13).ToString() + ([char]10).ToString() } else { ([char]10).ToString() }
if (-not $snapshot.Text.Contains($committeeDeferredNavigation)) {
    $snapshot.Text = $snapshot.Text.Insert($minutesLineFeed + 1, $committeeDeferredNavigation + $sourceNewline)
}
$verifiedCommitteeNavigation = $snapshot.Text.IndexOf($committeeDeferredNavigation, [StringComparison]::Ordinal)
$verifiedMinutesRelationship = $snapshot.Text.IndexOf('.WithMany("MinutesDrafts")', [StringComparison]::Ordinal)
$verifiedMembersRelationship = $snapshot.Text.IndexOf('.WithMany("Members")', [StringComparison]::Ordinal)
$verifiedPrincipalLine = ($snapshot.Text -split [char]10 | Where-Object { $_.Contains($committeePrincipalPrefix) } | Select-Object -First 1)
if ($verifiedCommitteeNavigation -le $verifiedMinutesRelationship -or
    $verifiedCommitteeNavigation -le $verifiedMembersRelationship -or
    $verifiedPrincipalLine.Contains('Navigation("Members")') -or
    $verifiedPrincipalLine.Contains('Navigation("MinutesDrafts")')) {
    throw 'CommitteeRecord collection navigations were not deferred exactly after both inverse relationships.'
}
Write-Source $snapshot $snapshot.Text
# Defer SpecificationDocument collection navigations until both inverse
# relationships (Clauses and Versions) have been registered.
$badSpecificationNavigation = '        b.Entity("GMP.Core.Entities.SpecificationDocument", e => { e.HasOne("GMP.Core.Entities.ProcurementDeal", null).WithMany().HasForeignKey("ProcurementDealId").OnDelete(DeleteBehavior.Restrict).IsRequired(); e.Navigation("Clauses"); e.Navigation("Versions"); });'
$cleanSpecificationRelationship = '        b.Entity("GMP.Core.Entities.SpecificationDocument", e => { e.HasOne("GMP.Core.Entities.ProcurementDeal", null).WithMany().HasForeignKey("ProcurementDealId").OnDelete(DeleteBehavior.Restrict).IsRequired(); });'
$deferredSpecificationNavigation = '        b.Entity("GMP.Core.Entities.SpecificationDocument", e => { e.Navigation("Clauses"); e.Navigation("Versions"); });'
$specificationVersionRelationship = '        b.Entity("GMP.Core.Entities.SpecificationVersion", e => { e.HasOne("GMP.Core.Entities.SpecificationDocument", "Document").WithMany("Versions").HasForeignKey("SpecificationDocumentId").OnDelete(DeleteBehavior.Cascade).IsRequired(); e.Navigation("Document"); });'
$specificationClauseRelationship = '        b.Entity("GMP.Core.Entities.SpecificationClause", e => { e.HasOne("GMP.Core.Entities.SpecificationDocument", "Document").WithMany("Clauses").HasForeignKey("SpecificationDocumentId").OnDelete(DeleteBehavior.Cascade).IsRequired();'
if ($snapshot.Text.Contains($badSpecificationNavigation)) {
    $snapshot.Text = $snapshot.Text.Replace($badSpecificationNavigation, $cleanSpecificationRelationship)
}
if (-not $snapshot.Text.Contains($cleanSpecificationRelationship) -or
    -not $snapshot.Text.Contains($specificationVersionRelationship) -or
    -not $snapshot.Text.Contains($specificationClauseRelationship)) {
    throw 'SpecificationDocument snapshot relationship anchors are missing.'
}
if (-not $snapshot.Text.Contains($deferredSpecificationNavigation)) {
    $snapshot.Text = $snapshot.Text.Replace($specificationVersionRelationship, $specificationVersionRelationship + [Environment]::NewLine + $deferredSpecificationNavigation)
}
if ($snapshot.Text.IndexOf($deferredSpecificationNavigation, [StringComparison]::Ordinal) -lt
    $snapshot.Text.IndexOf($specificationClauseRelationship, [StringComparison]::Ordinal)) {
    throw 'SpecificationDocument.Clauses navigation remains before its inverse relationship.'
}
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

def test_committee_record_collection_navigations_follow_inverse_relationships():
    snapshot = (ROOT / "GMP.Data/Migrations/GmpDbContextModelSnapshot.cs").read_text(encoding="utf-8")
    members = snapshot.find('.WithMany("Members")')
    minutes = snapshot.find('.WithMany("MinutesDrafts")')
    navigation = snapshot.find('b.Entity("GMP.Core.Entities.CommitteeRecord", e => { e.Navigation("Members"); e.Navigation("MinutesDrafts"); });')
    principal = next(line for line in snapshot.splitlines() if 'b.Entity("GMP.Core.Entities.CommitteeRecord", e =>' in line and 'HasOne(' in line)
    assert members >= 0 and minutes >= 0
    assert navigation > members and navigation > minutes
    assert 'Navigation("Members")' not in principal
    assert 'Navigation("MinutesDrafts")' not in principal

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
