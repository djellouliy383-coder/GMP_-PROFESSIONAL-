param(
    [Parameter(Mandatory = $true)]
    [string]$SourceRoot
)

$ErrorActionPreference = 'Stop'
$SourceRoot = [IO.Path]::GetFullPath($SourceRoot)
$appRoot = Join-Path $SourceRoot 'GMP.App'
if (-not (Test-Path -LiteralPath (Join-Path $appRoot 'GMP.App.csproj') -PathType Leaf)) {
    throw "GMP.App.csproj was not found under '$appRoot'."
}

function Set-TextFile([string]$Path, [string]$Text) {
    [IO.File]::WriteAllText($Path, $Text, [Text.UTF8Encoding]::new($false))
}

function Replace-Required([string]$Path, [string]$Old, [string]$New, [string]$Description) {
    $text = [IO.File]::ReadAllText($Path) -replace "`r`n", "`n"
    $oldNormalized = $Old -replace "`r`n", "`n"
    $newNormalized = $New -replace "`r`n", "`n"
    if ($text.Contains($newNormalized)) { return }
    if (-not $text.Contains($oldNormalized)) { throw "Required source anchor not found: $Description ($Path)" }
    $text = $text.Replace($oldNormalized, $newNormalized)
    Set-TextFile $Path $text
}

# GMP_AVALONIA_CSHARP_COMPATIBILITY_REPAIR_V13_3
$globalUsingsPath = Join-Path $appRoot 'GlobalUsings.cs'
$globalUsings = @'
global using Avalonia;
global using Avalonia.Controls;
global using Avalonia.Controls.Primitives;
global using Avalonia.Layout;
global using Avalonia.Media;
global using Avalonia.Platform.Storage;
global using GMP.Data;
global using GMP.Data.Services;
global using GMP.App.Views.Dialogs;
global using Microsoft.EntityFrameworkCore;
global using System.Diagnostics;
global using System.Globalization;
global using System.Text;
global using System.Text.Json;
'@
if (Test-Path -LiteralPath $globalUsingsPath -PathType Leaf) {
    $existing = [IO.File]::ReadAllText($globalUsingsPath)
    foreach ($required in @('global using GMP.Data;', 'global using GMP.Data.Services;', 'global using GMP.App.Views.Dialogs;', 'global using Avalonia.Media;', 'global using Avalonia.Controls.Primitives;')) {
        if (-not $existing.Contains($required)) { throw "Existing GlobalUsings.cs is missing required import: $required" }
    }
} else {
    Set-TextFile $globalUsingsPath $globalUsings
}

$factoryPath = Join-Path $SourceRoot 'GMP.Data/LocalDbContextFactory.cs'
$factoryOld = '    public GmpDbContext CreateDbContext() => new(options);'
$factoryNew = @'
    public GmpDbContext CreateDbContext() => new(options);

    public Task<GmpDbContext> CreateDbContextAsync(CancellationToken cancellationToken = default)
    {
        cancellationToken.ThrowIfCancellationRequested();
        return Task.FromResult(CreateDbContext());
    }
'@
$factoryNew = $factoryNew.TrimEnd()
Replace-Required $factoryPath $factoryOld $factoryNew 'LocalDbContextFactory async creation method'

Get-ChildItem -LiteralPath $appRoot -Filter '*.cs' -File -Recurse | ForEach-Object {
    $path = $_.FullName
    $text = [IO.File]::ReadAllText($path)
    $patched = [regex]::Replace($text, '(?<![A-Za-z0-9_.])FlowDirection\.(RightToLeft|LeftToRight)', 'Avalonia.Media.FlowDirection.$1')
    $patched = [regex]::Replace($patched, '(?<![A-Za-z0-9_.])FontWeight\.SemiBold', 'Avalonia.Media.FontWeight.SemiBold')
    if ($patched -ne $text) { Set-TextFile $path $patched }
}

$recordDialogPath = Join-Path $appRoot 'Views/Dialogs/RecordDialog.cs'
Replace-Required $recordDialogPath '_fields.Select(field => field.Text ?? "")' '_fields.Select(textBox => textBox.Text ?? "")' 'RecordDialog lambda identifier'

$committeePath = Join-Path $appRoot 'Views/Dialogs/CommitteeWorkflowDialogs.cs'
$committeeText = [IO.File]::ReadAllText($committeePath).Replace(', VerticalScrollBarVisibility = ScrollBarVisibility.Auto', '')
Set-TextFile $committeePath $committeeText

$documentsPath = Join-Path $appRoot 'Views/MainWindow.Documents.cs'
$documentsText = [IO.File]::ReadAllText($documentsPath).Replace(', VerticalScrollBarVisibility = ScrollBarVisibility.Auto', '')
Set-TextFile $documentsPath $documentsText

$aiDraftPath = Join-Path $appRoot 'Views/MainWindow.ProcurementAiDraft.cs'
$aiDraftText = [IO.File]::ReadAllText($aiDraftPath)
$aiDraftText = [regex]::Replace($aiDraftText, ',\s*(?:Vertical|Horizontal)ScrollBarVisibility\s*=\s*(?:Avalonia\.Controls\.Primitives\.)?ScrollBarVisibility\.Auto', '')
Set-TextFile $aiDraftPath $aiDraftText

$cataloguePath = Join-Path $appRoot 'Views/Dialogs/ProcurementCatalogueDialog.cs'
$catalogueOld = @'
        var query = (_search.Text ?? string.Empty).Trim();
        if (query.Length == 0) { _grid.ItemsSource = _allItems; return; }
        _grid.ItemsSource = _allItems.Where(item => new[] { item.FamilyAr, item.FamilyFr, item.ItemAr, item.ItemFr, item.Unit, item.SpecAr, item.SpecFr }
            .Any(value => value?.Contains(query, StringComparison.CurrentCultureIgnoreCase) == true)).ToArray();
        _status.Text = Text($"نتائج البحث: {_grid.Items.Count}", $"Résultats : {_grid.Items.Count}", $"Search results: {_grid.Items.Count}");
'@
$catalogueNew = @'
        var query = (_search.Text ?? string.Empty).Trim();
        var filtered = query.Length == 0
            ? _allItems
            : _allItems.Where(item => new[] { item.FamilyAr, item.FamilyFr, item.ItemAr, item.ItemFr, item.Unit, item.SpecAr, item.SpecFr }
                .Any(value => value?.Contains(query, StringComparison.CurrentCultureIgnoreCase) == true)).ToArray();
        _grid.ItemsSource = filtered;
        _status.Text = Text($"نتائج البحث: {filtered.Count}", $"Résultats : {filtered.Count}", $"Search results: {filtered.Count}");
'@
Replace-Required $cataloguePath $catalogueOld $catalogueNew 'Avalonia DataGrid filter count'

$adminDocsPath = Join-Path $appRoot 'Views/MainWindow.AdministrativeDocuments.cs'
$adminDocsText = [IO.File]::ReadAllText($adminDocsPath)
$adminDocsText = $adminDocsText.Replace('AdministrativeDocumentCategories.Select(AdministrativeCategoryLabel)', 'AdministrativeDocumentCategories.Select(x => AdministrativeCategoryLabel(x.Key))')
if ($adminDocsText -notmatch 'AdministrativeDocumentCategories\.Select\(x => AdministrativeCategoryLabel\(x\.Key\)\)') {
    throw 'Administrative document category projection repair failed.'
}
Set-TextFile $adminDocsPath $adminDocsText

# DataGrid has no Items collection; retain the typed rows that were assigned as ItemsSource.
$documentCenterPath = Join-Path $appRoot 'Views/MainWindow.Documents.cs'
$documentCenterText = [IO.File]::ReadAllText($documentCenterPath)
$oldDealRows = '_dealGrid.ItemsSource = deals.Select(x => new DealRow(x, _uiLanguage)).ToList();'
$newDealRows = 'var dealRows = deals.Select(x => new DealRow(x, _uiLanguage)).ToList();' + [Environment]::NewLine + '            _dealGrid.ItemsSource = dealRows;'
if (-not $documentCenterText.Contains($newDealRows)) {
    if (-not $documentCenterText.Contains($oldDealRows)) { throw 'Document center deal row assignment anchor not found.' }
    $documentCenterText = $documentCenterText.Replace($oldDealRows, $newDealRows)
}
$oldSelectedDeal = '_dealGrid.SelectedItem = _dealGrid.Items.Cast<DealRow>().FirstOrDefault(x => x.Id == match.Id);'
$newSelectedDeal = '_dealGrid.SelectedItem = dealRows.FirstOrDefault(x => x.Id == match.Id);'
if (-not $documentCenterText.Contains($newSelectedDeal)) {
    if (-not $documentCenterText.Contains($oldSelectedDeal)) { throw 'Document center selected row anchor not found.' }
    $documentCenterText = $documentCenterText.Replace($oldSelectedDeal, $newSelectedDeal)
}
Set-TextFile $documentCenterPath $documentCenterText

# DealDocument stores its relative path under StoredRelativePath.
$correspondenceAiPath = Join-Path $appRoot 'Views/MainWindow.ProjectCorrespondenceAi.cs'
$correspondenceAiText = [IO.File]::ReadAllText($correspondenceAiPath)
$correspondenceAiText = $correspondenceAiText.Replace('originalDocument.RelativePath', 'originalDocument.StoredRelativePath')
if ($correspondenceAiText -notmatch 'originalDocument\.StoredRelativePath') { throw 'Correspondence AI document path repair failed.' }
Set-TextFile $correspondenceAiPath $correspondenceAiText

$monitoringPath = Join-Path $appRoot 'Views/MainWindow.ProjectMonitoring.cs'
$monitoringText = [IO.File]::ReadAllText($monitoringPath).Replace('U("', 'Ui("')
if ($monitoringText -match '\bU\(') { throw 'Unknown U(...) helper remains in project monitoring source.' }
Set-TextFile $monitoringPath $monitoringText

$staffWorkflowPath = Join-Path $appRoot 'Views/MainWindow.AdministrativeStaffWorkflow.cs'
$staffText = [IO.File]::ReadAllText($staffWorkflowPath)
$staffText = [regex]::Replace($staffText, '(Binding = new Avalonia\.Data\.Binding\("[^"]+"\), Width = )(\d+)', '$1new DataGridLength($2)')
foreach ($bad in @('Width = 75', 'Width = 130', 'Width = 110', 'Width = 120', 'Width = 100')) {
    if ($staffText.Contains($bad)) { throw "Numeric DataGridColumn width remains: $bad" }
}
if ($staffText -match 'Width = new DataGridLength\((?:980|640|720)\)|MinWidth = new DataGridLength\((?:560|650)\)') {
    throw 'A Window or ComboBox dimension was incorrectly converted to DataGridLength.'
}
Set-TextFile $staffWorkflowPath $staffText

# Keep the source regression assertions aligned with the fully-qualified Avalonia enum names.
$pythonTests = Get-ChildItem -LiteralPath $SourceRoot -Filter 'tests_*.py' -File -Recurse
foreach ($testFile in $pythonTests) {
    $testText = [IO.File]::ReadAllText($testFile.FullName)
    $testPatched = $testText.Replace('FlowDirection.RightToLeft', 'Avalonia.Media.FlowDirection.RightToLeft')
    $testPatched = $testPatched.Replace('FlowDirection.LeftToRight', 'Avalonia.Media.FlowDirection.LeftToRight')
    if ($testPatched -ne $testText) { Set-TextFile $testFile.FullName $testPatched }
}

$factoryVerify = [IO.File]::ReadAllText($factoryPath)
$recordVerify = [IO.File]::ReadAllText($recordDialogPath)
$catalogueVerify = [IO.File]::ReadAllText($cataloguePath)
$monitoringVerify = [IO.File]::ReadAllText($monitoringPath)
$documentCenterVerify = [IO.File]::ReadAllText($documentCenterPath)
$correspondenceAiVerify = [IO.File]::ReadAllText($correspondenceAiPath)
$aiDraftVerify = [IO.File]::ReadAllText($aiDraftPath)
if ($factoryVerify -notmatch 'Task<GmpDbContext> CreateDbContextAsync' -or
    $recordVerify -notmatch 'Select\(textBox => textBox\.Text' -or
    $catalogueVerify -match '_grid\.Items\.Count|filtered\.Length' -or
    $monitoringVerify -match '\bU\(' -or
    $documentCenterVerify -match '_dealGrid\.Items\.' -or
    $correspondenceAiVerify -match 'originalDocument\.RelativePath' -or
    $aiDraftVerify -match 'VerticalScrollBarVisibility|HorizontalScrollBarVisibility' -or
    ([IO.File]::ReadAllText((Join-Path $appRoot 'Views/MainWindow.cs'))) -match 'Avalonia\.Layout\.FlowDirection') {
    throw 'One or more C# / Avalonia compatibility invariants failed.'
}
$provenancePath = Join-Path $SourceRoot 'scripts/patch-avalonia-compatibility-v13.3.ps1'
$scriptPath = [IO.Path]::GetFullPath($PSCommandPath)
if ([IO.Path]::GetFullPath($provenancePath) -ne $scriptPath) {
    Copy-Item -LiteralPath $scriptPath -Destination $provenancePath -Force
}
Write-Host 'GMP Avalonia/C# compatibility repair v13.3 passed.' -ForegroundColor Green
