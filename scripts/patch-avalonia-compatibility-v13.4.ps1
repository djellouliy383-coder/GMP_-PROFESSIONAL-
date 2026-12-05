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

# GMP_NULLABILITY_WARNING_REPAIR_V13_4
$moneyWordsPath = Join-Path $SourceRoot 'GMP.Core/Financial/MoneyWords.cs'
$moneyWordsText = [IO.File]::ReadAllText($moneyWordsPath).Replace('ToDzdWords(centimes, language)', 'ToDzdWords(centimes, lang)')
if (-not $moneyWordsText.Contains('ToDzdWords(centimes, lang)')) { throw 'MoneyWords normalized language repair failed.' }
Set-TextFile $moneyWordsPath $moneyWordsText

$workspacePath = Join-Path $SourceRoot 'GMP.Data/Services/WorkspaceServices.cs'
$workspaceText = [IO.File]::ReadAllText($workspacePath)
if (-not $workspaceText.Contains('var extractedValue = extracted ?? string.Empty;')) {
    $workspaceAnchor = 'extracted = await _extractor.ExtractAsync(destination, ct);'
    if (-not $workspaceText.Contains($workspaceAnchor)) { throw 'Workspace extractor assignment anchor not found.' }
    $workspaceText = $workspaceText.Replace($workspaceAnchor, $workspaceAnchor + [Environment]::NewLine + '            var extractedValue = extracted ?? string.Empty;')
}
$workspaceText = $workspaceText.Replace('!string.IsNullOrWhiteSpace(extracted)', '!string.IsNullOrWhiteSpace(extractedValue)')
$workspaceText = $workspaceText.Replace('extracted.Contains(', 'extractedValue.Contains(')
Set-TextFile $workspacePath $workspaceText

$generalStoragePath = Join-Path $SourceRoot 'GMP.Data/Services/GeneralDocumentStorageService.cs'
$generalStorageText = [IO.File]::ReadAllText($generalStoragePath)
if (-not $generalStorageText.Contains('var extractedValue = extractedText ?? string.Empty;')) {
    $storageAnchor = 'extractedText = await _extractor.ExtractAsync(target, ct);'
    if (-not $generalStorageText.Contains($storageAnchor)) { throw 'General document extractor assignment anchor not found.' }
    $generalStorageText = $generalStorageText.Replace($storageAnchor, $storageAnchor + [Environment]::NewLine + '                var extractedValue = extractedText ?? string.Empty;')
}
$generalStorageText = $generalStorageText.Replace('!string.IsNullOrWhiteSpace(extractedText)', '!string.IsNullOrWhiteSpace(extractedValue)')
$generalStorageText = $generalStorageText.Replace('extractedText.Contains(', 'extractedValue.Contains(')
Set-TextFile $generalStoragePath $generalStorageText

$semanticPath = Join-Path $SourceRoot 'GMP.Data/Services/DocumentTemplateSemanticMappingService.cs'
$semanticText = [IO.File]::ReadAllText($semanticPath)
$semanticStart = $semanticText.IndexOf('        foreach (var mapping in manifest.Mappings)')
$semanticEnd = $semanticText.IndexOf('        return manifest;', $semanticStart)
if ($semanticStart -lt 0 -or $semanticEnd -lt 0) { throw 'Semantic mapping validation block boundaries not found.' }
$semanticLoop = @'
        foreach (var mapping in manifest.Mappings)
        {
            cancellationToken.ThrowIfCancellationRequested();
            if (mapping is null)
                throw new InvalidDataException("اقتراح فارغ في خريطة القالب.");

            var candidateId = mapping.CandidateId ?? "";
            var partName = mapping.PartName ?? "";
            var location = mapping.Location ?? "";
            var fieldName = mapping.FieldName ?? "";
            var label = mapping.Label ?? "";
            if (!Regex.IsMatch(candidateId, "^[a-f0-9]{20}$", RegexOptions.CultureInvariant))
                throw new InvalidDataException("معرف اقتراح غير صالح في خريطة القالب.");
            if (!AllowedFields.Contains(fieldName))
                throw new InvalidDataException("تحتوي خريطة القالب على حقل غير مسموح.");
            if (!candidateIds.Add(candidateId))
                throw new InvalidDataException("معرف اقتراح مكرر في خريطة القالب.");
            if (!locations.Add(partName + "|" + location))
                throw new InvalidDataException("موقع مكرر في خريطة القالب.");
            var allowedPart = IsSupportedWordPart(partName);
            var paragraphLocation = Regex.IsMatch(location, @"^paragraph:[0-9]+$", RegexOptions.CultureInvariant);
            var bodyTableLocation = partName == "word/document.xml" &&
                Regex.IsMatch(location, @"^table:[0-9]+:row:[0-9]+:cell:[0-9]+$", RegexOptions.CultureInvariant);
            if (!allowedPart || (!paragraphLocation && !bodyTableLocation) ||
                string.IsNullOrWhiteSpace(label) || label.Length > 160)
                throw new InvalidDataException("موقع أو وسم غير صالح في خريطة القالب.");

            if (paragraphLocation)
            {
                var paragraphMatch = Regex.Match(location, @"^paragraph:(?<index>[0-9]+)$", RegexOptions.CultureInvariant);
                _ = ParseLocatorIndex(paragraphMatch.Groups["index"].Value);
            }
            else if (bodyTableLocation)
            {
                var cellMatch = Regex.Match(location, @"^table:(?<table>[0-9]+):row:(?<row>[0-9]+):cell:(?<cell>[0-9]+)$", RegexOptions.CultureInvariant);
                _ = ParseLocatorIndex(cellMatch.Groups["table"].Value);
                _ = ParseLocatorIndex(cellMatch.Groups["row"].Value);
                _ = ParseLocatorIndex(cellMatch.Groups["cell"].Value);
            }

            var normalizedLabel = NormalizeLabel(label);
            if (!Aliases.TryGetValue(normalizedLabel, out var suggestedFields) ||
                !suggestedFields.Contains(fieldName, StringComparer.Ordinal))
                throw new InvalidDataException("الحقل المعتمد لا يطابق الاقتراحات الدلالية للوسم؛ أعد تحليل القالب واعتماد الخريطة.");
            var expectedCandidateId = CreateCandidateId(partName, location, normalizedLabel);
            if (!string.Equals(candidateId, expectedCandidateId, StringComparison.Ordinal))
                throw new InvalidDataException("معرف الاقتراح لا يطابق الوسم وموقعه؛ ملف اعتماد الخريطة قد يكون معدلاً.");
        }
'@
$semanticText = $semanticText.Substring(0, $semanticStart) + $semanticLoop + [Environment]::NewLine + $semanticText.Substring($semanticEnd)
Set-TextFile $semanticPath $semanticText

$docxIntegrityPath = Join-Path $SourceRoot 'GMP.Data/Services/DocxOutputIntegrityValidator.cs'
$docxIntegrityText = [IO.File]::ReadAllText($docxIntegrityPath)
$docxIntegrityText = [regex]::Replace($docxIntegrityText, '(\.Select\(element => \(string\?\)element\.Attribute\(WordprocessingNamespace \+ "val"\)\)\s+\.Where\(value => !string\.IsNullOrWhiteSpace\(value\)\))', '$1.Select(value => value!)')
if (-not $docxIntegrityText.Contains('Select(value => value!)')) { throw 'DOCX style reference nullability repair failed.' }
Set-TextFile $docxIntegrityPath $docxIntegrityText

$assistantContextPath = Join-Path $SourceRoot 'GMP.Data/Services/LocalAssistantContextService.cs'
$assistantContextText = [IO.File]::ReadAllText($assistantContextPath)
$assistantContextText = $assistantContextText.Replace('.Select(NormalizeForSearch).ToArray();', '.Select(value => NormalizeForSearch(value ?? string.Empty)).ToArray();')
if (-not $assistantContextText.Contains('.Select(value => NormalizeForSearch(value ?? string.Empty)).ToArray();')) { throw 'Local assistant nullable field normalization repair failed.' }
Set-TextFile $assistantContextPath $assistantContextText

$smartSpecificationPath = Join-Path $SourceRoot 'GMP.Data/Services/SmartSpecificationService.cs'
$smartSpecificationText = [IO.File]::ReadAllText($smartSpecificationPath).Replace('MoneyWords.ToDzdWords(centimes, language)', 'MoneyWords.ToDzdWords(centimes, lang)')

# Update source-archive regression tests to assert the null-safe implementation and current workflow action majors.
$sourceWorkflowPath = Join-Path $SourceRoot '.github/workflows/build.yml'
if (Test-Path -LiteralPath $sourceWorkflowPath -PathType Leaf) {
    $sourceWorkflowText = [IO.File]::ReadAllText($sourceWorkflowPath)
    $sourceWorkflowText = $sourceWorkflowText.Replace('actions/cache/restore@v4', 'actions/cache/restore@v5')
    $sourceWorkflowText = $sourceWorkflowText.Replace('actions/cache/save@v4', 'actions/cache/save@v5')
    $sourceWorkflowText = $sourceWorkflowText.Replace('actions/upload-artifact@v4', 'actions/upload-artifact@v6')
    Set-TextFile $sourceWorkflowPath $sourceWorkflowText
}

function Update-TestAssertion([string]$FileName, [string]$Old, [string]$New) {
    $testPath = Join-Path $SourceRoot $FileName
    if (-not (Test-Path -LiteralPath $testPath -PathType Leaf)) { throw "Regression test file not found: $FileName" }
    $testText = [IO.File]::ReadAllText($testPath)
    if ($testText.Contains($New)) { return }
    if (-not $testText.Contains($Old)) { throw "Expected regression assertion was not found in $FileName : $Old" }
    $testText = $testText.Replace($Old, $New)
    Set-TextFile $testPath $testText
    if (-not $testText.Contains($New)) { throw "Regression assertion update failed in $FileName" }
}

Update-TestAssertion 'tests_approved_docx_manifest_semantic_integrity_ref77.py' 'suggestedFields.Contains(mapping.FieldName, StringComparer.Ordinal)' 'suggestedFields.Contains(fieldName, StringComparer.Ordinal)'
Update-TestAssertion 'tests_approved_docx_manifest_semantic_integrity_ref77.py' 'CreateCandidateId(mapping.PartName, mapping.Location, normalizedLabel)' 'CreateCandidateId(partName, location, normalizedLabel)'
Update-TestAssertion 'tests_approved_docx_manifest_semantic_integrity_ref77.py' 'mapping.CandidateId, expectedCandidateId' 'candidateId, expectedCandidateId'
Update-TestAssertion 'tests_document_template_manifest_loading_batch69.py' 'AllowedFields.Contains(mapping.FieldName' 'AllowedFields.Contains(fieldName'
Update-TestAssertion 'tests_document_template_manifest_loading_batch69.py' 'candidateIds.Add(mapping.CandidateId)' 'candidateIds.Add(candidateId)'
Update-TestAssertion 'tests_build_pipeline.py' 'upload-artifact@v4' 'upload-artifact@v6'
Update-TestAssertion 'tests_document_text_extraction.py' 'extractedText.Contains("[EXTRACTION_TRUNCATED]"' 'extractedValue.Contains("[EXTRACTION_TRUNCATED]"'
Update-TestAssertion 'tests_money_currency_language_contract.py' 'MoneyWords.ToDzdWords(centimes, language)' 'MoneyWords.ToDzdWords(centimes, lang)'
Update-TestAssertion 'tests_specification_export_hierarchy.py' 'MoneyWords.ToDzdWords(centimes, language)' 'MoneyWords.ToDzdWords(centimes, lang)'
if (-not $smartSpecificationText.Contains('MoneyWords.ToDzdWords(centimes, lang)')) { throw 'Smart specification normalized language repair failed.' }
Set-TextFile $smartSpecificationPath $smartSpecificationText

$factoryVerify = [IO.File]::ReadAllText($factoryPath)
$recordVerify = [IO.File]::ReadAllText($recordDialogPath)
$catalogueVerify = [IO.File]::ReadAllText($cataloguePath)
$monitoringVerify = [IO.File]::ReadAllText($monitoringPath)
$documentCenterVerify = [IO.File]::ReadAllText($documentCenterPath)
$correspondenceAiVerify = [IO.File]::ReadAllText($correspondenceAiPath)
$aiDraftVerify = [IO.File]::ReadAllText($aiDraftPath)
$workspaceVerify = [IO.File]::ReadAllText($workspacePath)
$generalStorageVerify = [IO.File]::ReadAllText($generalStoragePath)
$semanticVerify = [IO.File]::ReadAllText($semanticPath)
$docxIntegrityVerify = [IO.File]::ReadAllText($docxIntegrityPath)
$assistantContextVerify = [IO.File]::ReadAllText($assistantContextPath)
$smartSpecificationVerify = [IO.File]::ReadAllText($smartSpecificationPath)
if ($factoryVerify -notmatch 'Task<GmpDbContext> CreateDbContextAsync' -or
    $recordVerify -notmatch 'Select\(textBox => textBox\.Text' -or
    $catalogueVerify -match '_grid\.Items\.Count|filtered\.Length' -or
    $monitoringVerify -match '\bU\(' -or
    $documentCenterVerify -match '_dealGrid\.Items\.' -or
    $correspondenceAiVerify -match 'originalDocument\.RelativePath' -or
    $aiDraftVerify -match 'VerticalScrollBarVisibility|HorizontalScrollBarVisibility' -or
    $workspaceVerify -match 'extracted\.Contains\(' -or
    $generalStorageVerify -match 'extractedText\.Contains\(' -or
    $semanticVerify -notmatch 'var location = mapping\.Location \?\? ""' -or
    $semanticVerify -notmatch 'Regex\.Match\(location' -or
    $semanticVerify -notmatch 'CreateCandidateId\(partName, location,' -or
    $docxIntegrityVerify -notmatch 'Select\(value => value!\)' -or
    $assistantContextVerify -match '\.Select\(NormalizeForSearch\)\.ToArray\(\)' -or
    $smartSpecificationVerify -match 'ToDzdWords\(centimes, language\)' -or
    ([IO.File]::ReadAllText((Join-Path $appRoot 'Views/MainWindow.cs'))) -match 'Avalonia\.Layout\.FlowDirection') {
    throw 'One or more C# / Avalonia compatibility invariants failed.'
}
$provenancePath = Join-Path $SourceRoot 'scripts/patch-avalonia-compatibility-v13.4.ps1'
$scriptPath = [IO.Path]::GetFullPath($PSCommandPath)
if ([IO.Path]::GetFullPath($provenancePath) -ne $scriptPath) {
    Copy-Item -LiteralPath $scriptPath -Destination $provenancePath -Force
}
Write-Host 'GMP Avalonia/C# compatibility repair v13.4 passed.' -ForegroundColor Green
