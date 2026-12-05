[CmdletBinding()]
param([Parameter(Mandatory = $true)][string]$SourceRoot)
$ErrorActionPreference = 'Stop'
$scriptPath = Join-Path $SourceRoot 'scripts/prepare-offline-runtime.ps1'
if (-not (Test-Path -LiteralPath $scriptPath -PathType Leaf)) { throw "Offline runtime script not found: $scriptPath" }
$text = Get-Content -LiteralPath $scriptPath -Raw
$oldRevision = '2026-12-03-qwen-chat-model-integrity-and-crash-diagnostics-v9.2'
$previousRevision = '2026-12-03-crispembed-openai-embedding-smoke-v9.3'
$intermediateRevision = '2026-12-03-crispembed-and-qwen-startup-diagnostics-v9.4'
$previousLatestRevision = '2026-12-03-qwen-memory-fit-disabled-diagnostics-v9.5'
$werRevision = '2026-12-03-qwen-wer-crash-diagnostics-v9.6'
$newRevision = '2026-12-05-runtime-manifest-contract-preservation-v12.1'
$knownRevision = $text.Contains($oldRevision) -or $text.Contains($previousRevision) -or $text.Contains($intermediateRevision) -or $text.Contains($previousLatestRevision) -or $text.Contains($werRevision) -or $text.Contains('2026-12-03-qwen-procdump-crash-capture-v9.7') -or $text.Contains('2026-12-04-qwen-procdump-pid-attach-v9.8') -or $text.Contains('2026-12-04-qwen-procdump-launch-under-debugger-v9.9') -or $text.Contains('2026-12-04-qwen-shared-crt-file-handle-fix-v11.0') -or $text.Contains('2026-12-04-qwen-shared-crt-file-handle-fix-v11.1') -or $text.Contains('2026-12-04-qwen-no-think-chat-response-fix-v12.0') -or $text.Contains($newRevision)
if (-not $knownRevision) { throw 'Unexpected source ZIP revision. Refusing to patch an unknown script.' }
$needsCrispPatch = -not $text.Contains($previousRevision) -and -not $text.Contains($previousLatestRevision) -and -not $text.Contains($werRevision) -and -not $text.Contains('2026-12-03-qwen-procdump-crash-capture-v9.7') -and -not $text.Contains('2026-12-04-qwen-procdump-pid-attach-v9.8') -and -not $text.Contains('2026-12-04-qwen-procdump-launch-under-debugger-v9.9') -and -not $text.Contains('2026-12-04-qwen-shared-crt-file-handle-fix-v11.0') -and -not $text.Contains('2026-12-04-qwen-no-think-chat-response-fix-v12.0') -and -not $text.Contains($newRevision)
if ($needsCrispPatch) {
$start = $text.IndexOf('        $ready = $false')
if ($start -lt 0) { throw 'Could not locate CrispEmbed smoke-test block start.' }
$finallyAt = $text.IndexOf('    finally { if ($server', $start)
if ($finallyAt -lt 0) { throw 'Could not locate CrispEmbed server cleanup block.' }
$end = $text.LastIndexOf('    }', $finallyAt)
if ($end -lt $start) { throw 'Could not locate end of CrispEmbed smoke-test try block.' }
}
if ($needsCrispPatch) {
$newBlock = @'
        $ready = $false
        for ($i = 0; $i -lt 180; $i++) {
            if ($server.HasExited) {
                $server.WaitForExit(); $server.Refresh()
                foreach ($logPath in @($stderr, $stdout)) {
                    if (Test-Path -LiteralPath $logPath) {
                        Write-Host "===== Last 200 lines: $logPath ====="
                        Get-Content -LiteralPath $logPath -Tail 200 | ForEach-Object { Write-Host $_ }
                    }
                }
                throw "crispembed-server exited during E5 smoke test ($($server.ExitCode)). Logs: $stderr and $stdout"
            }
            try {
                $health = Invoke-RestMethod -Uri 'http://127.0.0.1:18767/health/ready' -TimeoutSec 3
                $ready = $true
                break
            } catch {
                Start-Sleep -Seconds 1
            }
        }
        if (-not $ready) {
            foreach ($logPath in @($stderr, $stdout)) {
                if (Test-Path -LiteralPath $logPath) {
                    Write-Host "===== Last 200 lines: $logPath ====="
                    Get-Content -LiteralPath $logPath -Tail 200 | ForEach-Object { Write-Host $_ }
                }
            }
            throw 'CrispEmbed /health/ready did not become available within 180 seconds; inspect the server logs above.'
        }
        # CrispEmbed OpenAI-compatible embeddings API accepts input directly.
        # This embedding server does not require GET /v1/models.
        $body = @{ input = @('query: اختبار استرجاع قانوني باللغة العربية') } | ConvertTo-Json -Depth 5
        $response = Invoke-RestMethod -Method Post -Uri 'http://127.0.0.1:18767/v1/embeddings' -ContentType 'application/json' -Body $body -TimeoutSec 60
        if (-not $response.data -or $response.data.Count -lt 1) { throw 'CrispEmbed /v1/embeddings returned no embedding data.' }
        $vector = @($response.data[0].embedding)
        if ($vector.Count -ne 384) { throw "Embedding dimension mismatch. Expected 384, got $($vector.Count)." }
        if (@($vector | Where-Object { $null -eq $_ -or [double]::IsNaN([double]$_) -or [double]::IsInfinity([double]$_) }).Count -gt 0) {
            throw 'Embedding smoke test returned null or non-finite values.'
        }
        Write-Host 'CrispEmbed multilingual E5 smoke test passed: 384-dimensional Arabic query embedding.' -ForegroundColor Green
'@
}
if ($needsCrispPatch) { $text = $text.Substring(0, $start) + $newBlock + $text.Substring($end) }
$text = $text.Replace($oldRevision, $newRevision).Replace($previousRevision, $newRevision).Replace($intermediateRevision, $newRevision).Replace($previousLatestRevision, $newRevision).Replace($werRevision, $newRevision).Replace('2026-12-03-qwen-procdump-crash-capture-v9.7', $newRevision).Replace('2026-12-04-qwen-procdump-pid-attach-v9.8', $newRevision).Replace('2026-12-04-qwen-procdump-launch-under-debugger-v9.9', $newRevision).Replace('2026-12-04-qwen-fastfail-dump-symbols-v10.0', $newRevision).Replace('2026-12-04-qwen-shared-crt-file-handle-fix-v11.0', $newRevision).Replace('2026-12-04-qwen-shared-crt-file-handle-fix-v11.1', $newRevision).Replace('2026-12-04-qwen-no-think-chat-response-fix-v12.0', $newRevision)
if ($text -match '127\.0\.0\.1:18767/v1/models') { throw 'Unsupported CrispEmbed /v1/models call remains after patch.' }
if (-not $text.Contains('/health/ready') -or -not $text.Contains('/v1/embeddings')) { throw 'Required CrispEmbed API endpoints are missing.' }
# Disable llama.cpp automatic device-memory fitting for the local CPU-only
# server. The Windows build crashed inside common_params_fit_impl while
# querying device memory; upstream diagnostics explicitly recommend -fit off.
# Keep verbose logs enabled to confirm the model-loading stage.
# Normalize the local-chat argument array by editing its actual declaration.
# The v9.2 source ZIP does not contain -lv or -fit yet; add both instead of
# requiring tokens that are not present in the input archive.
$chatArgsPattern = '(?m)^(?<indent>[ \t]*)\$chatArgs[ \t]*=[ \t]*@\((?<args>[^\r\n]*)\)(?<tail>[ \t]*)$'
$chatArgsMatches = [regex]::Matches($text, $chatArgsPattern)
if ($chatArgsMatches.Count -ne 1) {
    throw "Expected exactly one single-line local-chat $chatArgs array declaration; found $($chatArgsMatches.Count)."
}
$chatArgsMatch = $chatArgsMatches[0]
$chatArgsText = $chatArgsMatch.Groups['args'].Value
if ($chatArgsText -match "(?i)'-lv'\s*,\s*'[^']*'") {
    $chatArgsText = [regex]::Replace($chatArgsText, "(?i)'-lv'\s*,\s*'[^']*'", "'-lv', '5'", 1)
} else {
    $chatArgsText = $chatArgsText.TrimEnd() + ", '-lv', '5'"
}
if ($chatArgsText -match "(?i)'-fit'\s*,\s*'[^']*'") {
    $chatArgsText = [regex]::Replace($chatArgsText, "(?i)'-fit'\s*,\s*'[^']*'", "'-fit', 'off'", 1)
} else {
    $chatArgsText = $chatArgsText.TrimEnd() + ", '-fit', 'off'"
}
# Keep the startup smoke test deterministic on CPU-only Windows runners:
# one server slot avoids auto-parallel KV setup; load-mode none avoids mmap.
if ($chatArgsText -match "(?i)'--parallel'\s*,\s*'[^']*'") {
    $chatArgsText = [regex]::Replace($chatArgsText, "(?i)'--parallel'\s*,\s*'[^']*'", "'--parallel', '1'", 1)
} elseif ($chatArgsText -match "(?i)'-np'\s*,\s*'[^']*'") {
    $chatArgsText = [regex]::Replace($chatArgsText, "(?i)'-np'\s*,\s*'[^']*'", "'-np', '1'", 1)
} else {
    $chatArgsText = $chatArgsText.TrimEnd() + ", '--parallel', '1'"
}
if ($chatArgsText -match "(?i)'--load-mode'\s*,\s*'[^']*'") {
    $chatArgsText = [regex]::Replace($chatArgsText, "(?i)'--load-mode'\s*,\s*'[^']*'", "'--load-mode', 'none'", 1)
} else {
    $chatArgsText = $chatArgsText.TrimEnd() + ", '--load-mode', 'none'"
}
$replacementLine = $chatArgsMatch.Groups['indent'].Value + '$chatArgs = @(' + $chatArgsText + ')' + $chatArgsMatch.Groups['tail'].Value
$text = $text.Substring(0, $chatArgsMatch.Index) + $replacementLine + $text.Substring($chatArgsMatch.Index + $chatArgsMatch.Length)
$chatArgsVerify = [regex]::Match($text, $chatArgsPattern)
if (-not $chatArgsVerify.Success -or
    $chatArgsVerify.Groups['args'].Value -notmatch "(?i)'-lv'\s*,\s*'5'" -or
    $chatArgsVerify.Groups['args'].Value -notmatch "(?i)'-fit'\s*,\s*'off'" -or
    $chatArgsVerify.Groups['args'].Value -notmatch "(?i)'--parallel'\s*,\s*'1'" -or
    $chatArgsVerify.Groups['args'].Value -notmatch "(?i)'--load-mode'\s*,\s*'none'") {
    throw 'Local-chat argument normalization failed: expected -lv 5, -fit off, --parallel 1, and --load-mode none in the actual Start-Process argument array.'
}
$diagOld = '        "Server: $chatServerPath",'
$diagNew = '        "Server: $chatServerPath",' + "`r`n" + '        "Server version: $($chatVersionOutput.Trim())",'
if ($text.Contains($diagOld) -and -not $text.Contains('Server version: $($chatVersionOutput.Trim())')) { $text = $text.Replace($diagOld, $diagNew) }
if (-not $text.Contains('Server version: $($chatVersionOutput.Trim())') -or $text -notmatch "(?i)'-lv'\s*,\s*'5'" -or $text -notmatch "(?i)'-fit'\s*,\s*'off'" -or $text -notmatch "(?i)'--parallel'\s*,\s*'1'" -or $text -notmatch "(?i)'--load-mode'\s*,\s*'none'") { throw 'Local-chat CPU startup mitigation and verbose diagnostics patch verification failed.' }

# GMP_WER_DIAGNOSTICS_V1: capture a Windows Error Reporting minidump and fault metadata.
if (-not $text.Contains('# GMP_WER_DIAGNOSTICS_V1')) {
    $werSetupBlock = @'
# GMP_WER_DIAGNOSTICS_V1
$chatWerDumpDirectory = Join-Path $WorkDirectory 'wer-dumps'
New-Item -ItemType Directory -Force -Path $chatWerDumpDirectory | Out-Null
$chatWerSetupLog = Join-Path $WorkDirectory 'local-chat-wer-setup.log'
try {
    $werRegistryPath = 'HKLM:\SOFTWARE\Microsoft\Windows\Windows Error Reporting\LocalDumps\llama-server.exe'
    New-Item -Path $werRegistryPath -Force | Out-Null
    New-ItemProperty -Path $werRegistryPath -Name DumpFolder -Value $chatWerDumpDirectory -PropertyType ExpandString -Force | Out-Null
    New-ItemProperty -Path $werRegistryPath -Name DumpType -Value 1 -PropertyType DWord -Force | Out-Null
    New-ItemProperty -Path $werRegistryPath -Name DumpCount -Value 2 -PropertyType DWord -Force | Out-Null
    'WER per-process minidump capture configured.' | Set-Content -LiteralPath $chatWerSetupLog -Encoding UTF8
} catch {
    "WER minidump configuration failed: $($_.Exception.Message)" | Set-Content -LiteralPath $chatWerSetupLog -Encoding UTF8
    Write-Warning "Could not configure WER LocalDumps: $($_.Exception.Message)"
}
'@
    $chatServerAnchor = '$chatServer = $null'
    $chatServerAnchorIndex = $text.IndexOf($chatServerAnchor)
    if ($chatServerAnchorIndex -lt 0) { throw 'Could not locate local chat server initialization for WER setup.' }
    $text = $text.Substring(0, $chatServerAnchorIndex) + $werSetupBlock + "`r`n" + $text.Substring($chatServerAnchorIndex)
}


# GMP_PROCDUMP_DIAGNOSTICS_V1: capture native fast-fail outside WER.
if (-not $text.Contains('# GMP_PROCDUMP_DIAGNOSTICS_V1')) {
    $procdumpBlock = @'
# GMP_PROCDUMP_DIAGNOSTICS_V1
$chatProcDumpDirectory = Join-Path $WorkDirectory 'procdump-tool'
New-Item -ItemType Directory -Force -Path $chatProcDumpDirectory | Out-Null
$chatProcDumpSetupLog = Join-Path $WorkDirectory 'local-chat-procdump-setup.log'
$chatProcDumpStdout = Join-Path $WorkDirectory 'local-chat-procdump.stdout.log'
$chatProcDumpStderr = Join-Path $WorkDirectory 'local-chat-procdump.stderr.log'
$chatProcDumpWatcher = $null
$chatProcDumpExe = $null
try {
    $procDumpZip = Join-Path $chatProcDumpDirectory 'procdump.zip'
    $procDumpExtract = Join-Path $chatProcDumpDirectory 'bin'
    Invoke-WebRequest -Uri 'https://download.sysinternals.com/files/Procdump.zip' -OutFile $procDumpZip -UseBasicParsing
    Expand-Archive -LiteralPath $procDumpZip -DestinationPath $procDumpExtract -Force
    $procDumpCandidate = Get-ChildItem -LiteralPath $procDumpExtract -File |
        Where-Object { $_.Name -in @('procdump64.exe', 'procdump.exe') } |
        Sort-Object @{ Expression = { if ($_.Name -eq 'procdump64.exe') { 0 } else { 1 } } } |
        Select-Object -First 1
    if (-not $procDumpCandidate) { throw 'Official Sysinternals archive did not contain procdump64.exe or procdump.exe.' }
    $procDumpSignature = Get-AuthenticodeSignature -FilePath $procDumpCandidate.FullName
    if ($procDumpSignature.Status -ne 'Valid' -or $procDumpSignature.SignerCertificate.Subject -notmatch 'Microsoft') {
        throw "ProcDump Authenticode signature is not a valid Microsoft signature. Status=$($procDumpSignature.Status); Subject=$($procDumpSignature.SignerCertificate.Subject)"
    }
    $chatProcDumpExe = $procDumpCandidate.FullName
    "Verified Microsoft-signed ProcDump: $chatProcDumpExe" | Set-Content -LiteralPath $chatProcDumpSetupLog -Encoding UTF8
} catch {
    "ProcDump setup failed: $($_.Exception.Message)" | Set-Content -LiteralPath $chatProcDumpSetupLog -Encoding UTF8
    Write-Warning "ProcDump crash capture is unavailable; continuing with WER diagnostics: $($_.Exception.Message)"
}
'@
    $chatServerAnchor = '$chatServer = $null'
    $chatServerAnchorIndex = $text.IndexOf($chatServerAnchor)
    if ($chatServerAnchorIndex -lt 0) { throw 'Could not locate local chat server initialization for ProcDump setup.' }
    $text = $text.Substring(0, $chatServerAnchorIndex) + $procdumpBlock + [Environment]::NewLine + $text.Substring($chatServerAnchorIndex)
}
# GMP_PROCDUMP_LAUNCH_V1
# PID attachment was denied by the hosted Windows runner. Start llama-server under
# ProcDump so the debugger owns the process before model loading begins.
$legacyAttachStart = $text.IndexOf('# GMP_PROCDUMP_PID_ATTACH_V1')
if ($legacyAttachStart -ge 0) {
    $diagnosticsFunctionStart = $text.IndexOf('function Get-ChatStartupDiagnostics', $legacyAttachStart)
    if ($diagnosticsFunctionStart -lt 0) { throw 'Could not locate diagnostics function after legacy PID attachment block.' }
    $text = $text.Substring(0, $legacyAttachStart) + $text.Substring($diagnosticsFunctionStart)
}
$legacyWatcherStart = $text.IndexOf('# GMP_PROCDUMP_WATCHER_START_V1')
$serverLaunchAnchor = '$chatServer = Start-Process -FilePath $chatServerPath'
$serverLaunchIndex = $text.IndexOf($serverLaunchAnchor)
if ($legacyWatcherStart -ge 0 -and $serverLaunchIndex -gt $legacyWatcherStart) {
    $text = $text.Substring(0, $legacyWatcherStart) + $text.Substring($serverLaunchIndex)
}
$chatServerStartLine = [regex]::Match($text, '(?m)^\$chatServer\s*=\s*Start-Process\s+-FilePath\s+\$chatServerPath.*$')
if (-not $chatServerStartLine.Success) { throw 'Could not locate llama-server launch line for ProcDump debugger-launch mode.' }
$launchBlock = @'
# GMP_PROCDUMP_LAUNCH_V1
$chatProcDumpLaunchMode = $false
if ($chatProcDumpExe -and (Test-Path -LiteralPath $chatProcDumpExe -PathType Leaf)) {
    $procDumpArgs = @('-accepteula', '-ma', '-e', '1', '-f', 'C0000409', '-n', '1', '-x', $chatWerDumpDirectory, $chatServerPath) + $chatArgs
    $chatProcDumpWatcher = Start-Process -FilePath $chatProcDumpExe -ArgumentList $procDumpArgs -WorkingDirectory $chatProcDumpDirectory -PassThru -WindowStyle Hidden -RedirectStandardOutput $chatProcDumpStdout -RedirectStandardError $chatProcDumpStderr
    $chatProcDumpLaunchMode = $true
    Write-Host "ProcDump launched llama-server under debugger; waiting for Qwen model-load result (ProcDump PID=$($chatProcDumpWatcher.Id))." -ForegroundColor Cyan
    for ($processWait = 0; $processWait -lt 100; $processWait++) {
        $serverCandidate = Get-Process -Name 'llama-server' -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($serverCandidate) { $chatServer = $serverCandidate; break }
        $chatProcDumpWatcher.Refresh()
        if ($chatProcDumpWatcher.HasExited) { break }
        Start-Sleep -Milliseconds 100
    }
    if (-not $chatServer) {
        $procDumpEarlyOutput = @()
        foreach ($procDumpLog in @($chatProcDumpStdout, $chatProcDumpStderr)) {
            if (Test-Path -LiteralPath $procDumpLog -PathType Leaf) { $procDumpEarlyOutput += (Get-Content -LiteralPath $procDumpLog -Tail 80 | Out-String) }
        }
        $procDumpEarlyText = $procDumpEarlyOutput -join [Environment]::NewLine
        throw "ProcDump launched under debugger but llama-server process was not observable. ProcDump exit=$($chatProcDumpWatcher.ExitCode). $procDumpEarlyText"
    }
} else {
    $chatServer = Start-Process -FilePath $chatServerPath -ArgumentList $chatArgs -WorkingDirectory (Split-Path $chatServerPath -Parent) -PassThru -WindowStyle Hidden -RedirectStandardOutput $chatStdout -RedirectStandardError $chatStderr
}
'@
$text = $text.Substring(0, $chatServerStartLine.Index) + $launchBlock + [Environment]::NewLine + $text.Substring($chatServerStartLine.Index + $chatServerStartLine.Length)
if (-not $text.Contains('GMP_PROCDUMP_REPORT_V1')) {
    $reportAnchor = '    return ($diagnosticParts -join "' + [char]96 + 'n")'
    $reportBlock = @'
    # GMP_PROCDUMP_REPORT_V1
    if ($chatProcDumpWatcher) {
        try { [void]$chatProcDumpWatcher.WaitForExit(10000) } catch { }
    }
    foreach ($procDumpLog in @($chatProcDumpSetupLog, $chatProcDumpStdout, $chatProcDumpStderr)) {
        if ($procDumpLog -and (Test-Path -LiteralPath $procDumpLog -PathType Leaf)) {
            $diagnosticParts += "--- $([IO.Path]::GetFileName($procDumpLog)) ---"
            $diagnosticParts += (Get-Content -LiteralPath $procDumpLog -Tail 100 | Out-String)
        }
    }
    if (Test-Path -LiteralPath $chatWerDumpDirectory -PathType Container) {
        $procDumpFiles = @(Get-ChildItem -LiteralPath $chatWerDumpDirectory -Filter '*.dmp' -File -ErrorAction SilentlyContinue)
        foreach ($procDumpFile in $procDumpFiles) {
            $diagnosticParts += "Captured process dump: $($procDumpFile.FullName) ($($procDumpFile.Length) bytes)"
        }
    }
'@
    if (-not $text.Contains($reportAnchor)) { throw 'Could not locate startup diagnostics return point for ProcDump report.' }
    $text = $text.Replace($reportAnchor, $reportBlock + [Environment]::NewLine + $reportAnchor)
}

# GMP_WER_EVENT_DIAGNOSTICS_V1: collect Event IDs 1000/1001 after native failure.
if (-not $text.Contains('# GMP_WER_EVENT_DIAGNOSTICS_V1')) {
    $diagnosticsReturn = '    return ($diagnosticParts -join "`n")'
    $eventDiagnostics = @'
    # GMP_WER_EVENT_DIAGNOSTICS_V1
    $crashEvents = @()
    try {
        $crashEvents = @(Get-WinEvent -FilterHashtable @{ LogName = 'Application'; Id = @(1000, 1001); StartTime = (Get-Date).AddMinutes(-10) } -ErrorAction SilentlyContinue |
            Where-Object { $_.Message -match 'llama-server\.exe' } |
            Select-Object -First 6)
    } catch { }
    if ($crashEvents.Count -gt 0) {
        $eventLines = foreach ($eventRecord in $crashEvents) {
            "Event ID: $($eventRecord.Id) Time: $($eventRecord.TimeCreated.ToString('o'))"
            $eventRecord.Message
            '---'
        }
        $eventText = $eventLines -join "`n"
        $diagnosticParts += '--- Windows crash event details ---'
        $diagnosticParts += $eventText
        $eventText | Set-Content -LiteralPath (Join-Path $WorkDirectory 'local-chat-crash-events.txt') -Encoding UTF8
    } else {
        $diagnosticParts += 'No matching Windows Application Error / WER event was found in the last 10 minutes.'
    }
    if (Test-Path -LiteralPath $chatWerDumpDirectory -PathType Container) {
        $dumpFiles = @(Get-ChildItem -LiteralPath $chatWerDumpDirectory -Filter '*.dmp' -File -ErrorAction SilentlyContinue)
        foreach ($dumpFile in $dumpFiles) {
            $diagnosticParts += "WER minidump: $($dumpFile.FullName) ($($dumpFile.Length) bytes)"
        }
    }
    if (Test-Path -LiteralPath $chatWerSetupLog -PathType Leaf) {
        $diagnosticParts += (Get-Content -LiteralPath $chatWerSetupLog -Raw)
    }
'@
    if (-not $text.Contains($diagnosticsReturn)) { throw 'Could not locate local chat diagnostics return point for WER event details.' }
    $text = $text.Replace($diagnosticsReturn, $eventDiagnostics + "`r`n" + $diagnosticsReturn)
}
if (-not $text.Contains('GMP_WER_DIAGNOSTICS_V1') -or -not $text.Contains('GMP_WER_EVENT_DIAGNOSTICS_V1')) {
    throw 'Windows crash-diagnostics patch was not applied completely.'
}

# GMP_QWEN_DUMP_SYMBOLS_V10: generate private PDBs and decode minidump exception metadata.
if (-not $text.Contains('# GMP_QWEN_DUMP_SUMMARY_V1')) {
    $cmakeTail = "'-DCMAKE_BUILD_TYPE=Release')"
    $cmakeTailWithSymbols = "'-DCMAKE_BUILD_TYPE=Release', '-DCMAKE_C_FLAGS_RELEASE=/O2 /Zi', '-DCMAKE_CXX_FLAGS_RELEASE=/O2 /Zi', '-DCMAKE_EXE_LINKER_FLAGS_RELEASE=/DEBUG', '-DCMAKE_SHARED_LINKER_FLAGS_RELEASE=/DEBUG')"
    if ($text.Contains($cmakeTail)) {
        $text = $text.Replace($cmakeTail, $cmakeTailWithSymbols)
    } elseif ($text -notmatch 'CMAKE_CXX_FLAGS_RELEASE=/O2 /Zi') {
        throw 'Could not locate llama.cpp CMake Release flags for private PDB generation.'
    }
    $text = $text.Replace('msvc-x64-cpu-release-server-staticcrt-ui-off-known-good-v2', 'msvc-x64-cpu-release-pdb-server-staticcrt-ui-off-v3')
    $pdbAnchor = 'Get-ChildItem -Path $serverExe.Directory.FullName -Filter ''*.dll'' -File | Copy-Item -Destination $embedding -Force'
    $pdbBlock = @'
Get-ChildItem -Path $serverExe.Directory.FullName -Filter '*.dll' -File | Copy-Item -Destination $embedding -Force
$symbolDirectory = Join-Path $runtime 'llm/symbols'
New-Item -ItemType Directory -Force -Path $symbolDirectory | Out-Null
$llamaPdbFiles = @(Get-ChildItem -Path $llamaBuild -Filter '*.pdb' -File -Recurse -ErrorAction SilentlyContinue)
if ($llamaPdbFiles.Count -lt 1) { throw 'llama.cpp PDB generation was requested but no private symbols were produced.' }
foreach ($pdbFile in $llamaPdbFiles) { Copy-Item -LiteralPath $pdbFile.FullName -Destination $symbolDirectory -Force }
Write-Host "Staged $($llamaPdbFiles.Count) llama.cpp private PDB symbol file(s)." -ForegroundColor Green
'@
    if ($text.Contains($pdbAnchor)) {
        $text = $text.Replace($pdbAnchor, $pdbBlock.TrimEnd())
    } elseif ($text -notmatch 'llamaPdbFiles') {
        throw 'Could not locate llama.cpp DLL staging point for PDB symbol files.'
    }
    $dumpFunction = @'
# GMP_QWEN_DUMP_SUMMARY_V1
function Get-ChatDumpSummary {
    $summary = @()
    $dumpDirectory = Join-Path $WorkDirectory 'wer-dumps'
    if (-not (Test-Path -LiteralPath $dumpDirectory -PathType Container)) { return $summary }
    $dumpFiles = @(Get-ChildItem -LiteralPath $dumpDirectory -Filter '*.dmp' -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)
    foreach ($dumpFile in $dumpFiles) {
        $stream = $null
        $reader = $null
        try {
            $stream = [IO.File]::Open($dumpFile.FullName, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
            $reader = [IO.BinaryReader]::new($stream)
            if ($reader.ReadUInt32() -ne 0x504D444D) { throw 'Minidump signature is invalid.' }
            $stream.Position = 8
            $streamCount = $reader.ReadUInt32()
            $directoryRva = $reader.ReadUInt32()
            $exceptionRva = [long]0
            $moduleRva = [long]0
            for ($index = 0; $index -lt $streamCount; $index++) {
                $stream.Position = $directoryRva + ($index * 12)
                $streamType = $reader.ReadUInt32()
                [void]$reader.ReadUInt32()
                $streamRva = $reader.ReadUInt32()
                if ($streamType -eq 6) { $exceptionRva = $streamRva }
                if ($streamType -eq 4) { $moduleRva = $streamRva }
            }
            if ($exceptionRva -le 0) { throw 'Minidump has no exception stream.' }
            $stream.Position = $exceptionRva + 8
            $exceptionCode = $reader.ReadUInt32()
            [void]$reader.ReadUInt32()
            [void]$reader.ReadUInt64()
            $faultAddress = $reader.ReadUInt64()
            $parameterCount = $reader.ReadUInt32()
            [void]$reader.ReadUInt32()
            $parameter0 = if ($parameterCount -gt 0) { $reader.ReadUInt64() } else { [UInt64]0 }
            $faultModule = 'unknown-module'
            $faultOffset = [UInt64]0
            if ($moduleRva -gt 0) {
                $stream.Position = $moduleRva
                $moduleCount = $reader.ReadUInt32()
                for ($moduleIndex = 0; $moduleIndex -lt $moduleCount; $moduleIndex++) {
                    $entry = $moduleRva + 4 + ($moduleIndex * 108)
                    $stream.Position = $entry
                    $moduleBase = $reader.ReadUInt64()
                    $moduleSize = $reader.ReadUInt32()
                    $stream.Position = $entry + 20
                    $nameRva = $reader.ReadUInt32()
                    if ($faultAddress -ge $moduleBase -and $faultAddress -lt ($moduleBase + $moduleSize)) {
                        $stream.Position = $nameRva
                        $nameBytes = $reader.ReadUInt32()
                        $faultModule = [Text.Encoding]::Unicode.GetString($reader.ReadBytes([int]$nameBytes))
                        $faultOffset = $faultAddress - $moduleBase
                        break
                    }
                }
            }
            $exceptionText = '0x{0:X8}' -f $exceptionCode
            $parameterText = [string]$parameter0
            if ($exceptionCode -eq 0xC0000409 -and $parameter0 -eq 5) { $parameterText = '5 (FAST_FAIL_INVALID_ARG)' }
            $summary += "Minidump $($dumpFile.Name): Exception=$exceptionText; Parameter0=$parameterText; Fault=$faultModule+0x$($faultOffset.ToString('X')); Address=0x$($faultAddress.ToString('X'))"
        } catch {
            $summary += "Minidump $($dumpFile.Name): summary parser failed: $($_.Exception.Message)"
        } finally {
            if ($reader) { $reader.Dispose() } elseif ($stream) { $stream.Dispose() }
        }
    }
    return $summary
}
'@
    $diagnosticsAnchor = 'function Get-ChatStartupDiagnostics {'
    $diagnosticsIndex = $text.IndexOf($diagnosticsAnchor)
    if ($diagnosticsIndex -lt 0) { throw 'Could not locate local chat diagnostics function for minidump parser insertion.' }
    $text = $text.Insert($diagnosticsIndex, $dumpFunction + [Environment]::NewLine)
    $argumentsLine = '        "Arguments: $($chatArgs -join '' '')"'
    $argumentsReplacement = $argumentsLine + [Environment]::NewLine + '    )' + [Environment]::NewLine + '    $dumpSummary = @(Get-ChatDumpSummary)' + [Environment]::NewLine + '    if ($dumpSummary.Count -gt 0) { $diagnosticParts += $dumpSummary }' + [Environment]::NewLine + '    $diagnosticParts += @('
    if ($text.Contains($argumentsLine) -and -not $text.Contains('$dumpSummary = @(Get-ChatDumpSummary)')) {
        $text = $text.Replace($argumentsLine, $argumentsReplacement)
    }
}
if ($text -notmatch 'GMP_QWEN_DUMP_SUMMARY_V1' -or $text -notmatch 'FAST_FAIL_INVALID_ARG' -or $text -notmatch 'CMAKE_CXX_FLAGS_RELEASE=/O2 /Zi' -or $text -notmatch 'llamaPdbFiles') {
    throw 'v10.0 native crash dump decoding / private-symbol generation patch verification failed.'
}
$exitCheckPattern = '(?m)^            throw "Local chat server exited during startup \(exit=.*$'
$exitCheckNew = @(
    '            $chatServer.WaitForExit(0) | Out-Null',
    '            $chatServer.Refresh()',
    '            $chatExitText = ''unavailable from process wrapper''',
    '            try {',
    '                $chatExitCandidate = $chatServer.ExitCode',
    '                if ($null -ne $chatExitCandidate -and -not [string]::IsNullOrWhiteSpace([string]$chatExitCandidate)) { $chatExitText = [string]$chatExitCandidate }',
    '            } catch { }',
    '            throw ("Local chat server exited during startup (exit=" + $chatExitText + ")." + [Environment]::NewLine + (Get-ChatStartupDiagnostics))'
) -join [Environment]::NewLine
if ($text -match $exitCheckPattern) {
    $exitEvaluator = [System.Text.RegularExpressions.MatchEvaluator]{ param($m) $exitCheckNew }
    $text = [regex]::Replace($text, $exitCheckPattern, $exitEvaluator, 1)
}

# Keep the source ZIP's regression test aligned with the Qwen-only startup flags.
# The E5 embedding server must remain free of llama.cpp chat-server options.
$testPath = Join-Path $SourceRoot 'tests_build_pipeline.py'
if (-not (Test-Path -LiteralPath $testPath -PathType Leaf)) {
    throw "Build-pipeline regression test file is missing from source ZIP: $testPath"
}
$testText = Get-Content -LiteralPath $testPath -Raw
$singleQuote = [string][char]39
$oldTestAssertion = '        self.assertNotIn("' + $singleQuote + '--load-mode' + $singleQuote + ', ' + $singleQuote + 'none' + $singleQuote + '", prepare)'
$expectedChatAssertion = 'self.assertIn("' + $singleQuote + '--load-mode' + $singleQuote + ', ' + $singleQuote + 'none' + $singleQuote + '", chat_args)'
$expectedEmbeddingAssertion = 'self.assertNotIn("' + $singleQuote + '--load-mode' + $singleQuote + ', ' + $singleQuote + 'none' + $singleQuote + '", embedding_smoke)'
if ($testText.Contains($oldTestAssertion)) {
    $newTestAssertions = @'
        self.assertNotIn("'--load-mode', 'none'", embedding_smoke)
        chat_args = prepare[prepare.index("$chatArgs = @("):prepare.index("$chatServer = $null")]
        self.assertIn("'--load-mode', 'none'", chat_args)
        self.assertIn("'--parallel', '1'", chat_args)
        self.assertIn("'-fit', 'off'", chat_args)
        self.assertIn("'-lv', '5'", chat_args)
'@
    $testText = $testText.Replace($oldTestAssertion, $newTestAssertions.TrimEnd())
    Set-Content -LiteralPath $testPath -Value $testText -Encoding utf8
}
$testText = Get-Content -LiteralPath $testPath -Raw
$oldWerTestAnchor = '        self.assertIn("Get-ChatStartupDiagnostics", workflow)'
$werTestAssertions = @'
        self.assertIn("Get-ChatStartupDiagnostics", workflow)
        self.assertIn("GMP_WER_DIAGNOSTICS_V1", prepare)
        self.assertIn("GMP_WER_EVENT_DIAGNOSTICS_V1", prepare)
        self.assertIn("GMP_PROCDUMP_DIAGNOSTICS_V1", prepare)
        self.assertIn("GMP_PROCDUMP_LAUNCH_V1", prepare)
        self.assertIn("GMP_PROCDUMP_REPORT_V1", prepare)
        self.assertIn("download.sysinternals.com/files/Procdump.zip", prepare)
        self.assertIn("'-e', '1', '-f', 'C0000409'", prepare)
        self.assertIn("GMP_PROCDUMP_LAUNCH_V1", prepare)
        self.assertIn("'-x'", prepare)
        self.assertIn("$chatServerPath", prepare)
        self.assertIn("$chatProcDumpWatcher", prepare)
        self.assertIn("Get-AuthenticodeSignature", prepare)
        self.assertIn("Get-WinEvent", prepare)
        self.assertIn("DumpType", prepare)
        self.assertIn("local-chat-crash-events.txt", prepare)
        self.assertIn("wer-dumps/*.dmp", workflow)
        self.assertIn("local-chat-crash-events.txt", workflow)
        self.assertIn("2026-12-04-qwen-procdump-launch-under-debugger-v9.9", workflow)
'@
if ($testText.Contains($oldWerTestAnchor) -and -not $testText.Contains('GMP_WER_EVENT_DIAGNOSTICS_V1')) {
    $testText = $testText.Replace($oldWerTestAnchor, $werTestAssertions.TrimEnd())
    Set-Content -LiteralPath $testPath -Value $testText -Encoding utf8
}
$testText = Get-Content -LiteralPath $testPath -Raw
$launchTestAssertions = @'
        self.assertIn("GMP_PROCDUMP_LAUNCH_V1", prepare)
        self.assertIn("'-x'", prepare)
        self.assertIn("$chatServerPath", prepare)
        self.assertIn("$chatProcDumpWatcher", prepare)
'@
$testText = $testText.Replace('        self.assertIn("[string]$chatServer.Id", prepare)', $launchTestAssertions.TrimEnd())
$testText = $testText.Replace('2026-12-03-qwen-wer-crash-diagnostics-v9.6', $newRevision).Replace('2026-12-03-qwen-procdump-crash-capture-v9.7', $newRevision).Replace('2026-12-04-qwen-procdump-pid-attach-v9.8', $newRevision).Replace('2026-12-04-qwen-procdump-launch-under-debugger-v9.9', $newRevision).Replace('GMP_PROCDUMP_WATCHER_START_V1', 'GMP_PROCDUMP_LAUNCH_V1').Replace('GMP_PROCDUMP_PID_ATTACH_V1', 'GMP_PROCDUMP_LAUNCH_V1').Replace("'-w', 'llama-server'", "'-x'").Replace('[string]$chatServer.Id', "'-x'")
if (-not $testText.Contains('GMP_PROCDUMP_DIAGNOSTICS_V1')) {
    $procdumpTestAnchor = '        self.assertIn("GMP_WER_EVENT_DIAGNOSTICS_V1", prepare)'
    $procdumpTestAssertions = @'
        self.assertIn("GMP_PROCDUMP_DIAGNOSTICS_V1", prepare)
        self.assertIn("GMP_PROCDUMP_WATCHER_START_V1", prepare)
        self.assertIn("GMP_PROCDUMP_REPORT_V1", prepare)
        self.assertIn("download.sysinternals.com/files/Procdump.zip", prepare)
        self.assertIn("Get-AuthenticodeSignature", prepare)
'@
    if (-not $testText.Contains($procdumpTestAnchor)) { throw 'Could not locate WER test assertions to extend with ProcDump coverage.' }
    $testText = $testText.Replace($procdumpTestAnchor, $procdumpTestAnchor + [Environment]::NewLine + $procdumpTestAssertions.TrimEnd())
    Set-Content -LiteralPath $testPath -Value $testText -Encoding UTF8
    $testText = Get-Content -LiteralPath $testPath -Raw
}

if (-not $testText.Contains('GMP_QWEN_DUMP_SUMMARY_V1')) {
    $launchAssertion = '        self.assertIn("GMP_PROCDUMP_LAUNCH_V1", prepare)'
    $extraAssertions = @'
        self.assertIn("GMP_QWEN_DUMP_SUMMARY_V1", prepare)
        self.assertIn("FAST_FAIL_INVALID_ARG", prepare)
        self.assertIn("CMAKE_CXX_FLAGS_RELEASE=/O2 /Zi", prepare)
        self.assertIn("llamaPdbFiles", prepare)
        self.assertIn("unavailable from process wrapper", prepare)
'@
    $assertionIndex = $testText.IndexOf($launchAssertion)
    if ($assertionIndex -lt 0) { throw 'Could not locate ProcDump launch assertions for v10.0 dump/symbol regression coverage.' }
    $insertAt = $assertionIndex + $launchAssertion.Length
    $testText = $testText.Insert($insertAt, [Environment]::NewLine + $extraAssertions.TrimEnd())
    Set-Content -LiteralPath $testPath -Value $testText -Encoding utf8
    $testText = Get-Content -LiteralPath $testPath -Raw
}

if (-not $testText.Contains($newRevision) -or -not $testText.Contains('GMP_PROCDUMP_LAUNCH_V1') -or -not $testText.Contains("'-e', '1', '-f', 'C0000409'") -or -not $testText.Contains("'-x'")) {
    throw 'Source ZIP regression tests were not advanced to v9.9 ProcDump debugger-launch capture.'
}
if (-not $testText.Contains($expectedChatAssertion) -or -not $testText.Contains($expectedEmbeddingAssertion) -or
    -not $testText.Contains('GMP_WER_DIAGNOSTICS_V1') -or -not $testText.Contains('GMP_WER_EVENT_DIAGNOSTICS_V1')) {
    throw 'Build-pipeline regression tests do not verify Qwen/E5 argument separation and Windows crash diagnostics.'
}

# Keep the regenerated source archive self-contained and aligned with the live workflow.
$repoRoot = Split-Path -Parent $PSScriptRoot
$workflowSource = Join-Path $repoRoot '.github/workflows/build.yml'
$workflowTarget = Join-Path $SourceRoot '.github/workflows/build.yml'
if (Test-Path -LiteralPath $workflowSource -PathType Leaf) {
    $workflowTargetDirectory = Split-Path -Parent $workflowTarget
    New-Item -ItemType Directory -Force -Path $workflowTargetDirectory | Out-Null
    Copy-Item -LiteralPath $workflowSource -Destination $workflowTarget -Force
} else {
    throw "Live workflow file is missing: $workflowSource"
}
# GMP_RUNTIME_MANIFEST_CONTRACT_V1: preserve the offline-AI contract when Stage All writes provenance.
$prepareRuntimePath = Join-Path $SourceRoot 'scripts/prepare-offline-runtime.ps1'
$prepareRuntimeText = Get-Content -LiteralPath $prepareRuntimePath -Raw
if (-not $prepareRuntimeText.Contains('GMP_RUNTIME_MANIFEST_CONTRACT_V1')) {
    $manifestAnchor = '$manifest = [ordered]@{'
    if (-not $prepareRuntimeText.Contains($manifestAnchor)) { throw 'Could not locate runtime provenance manifest construction.' }
    $contractLoad = @'
# GMP_RUNTIME_MANIFEST_CONTRACT_V1
$contractManifestPath = Join-Path $runtime 'runtime-assets.json'
if (-not (Test-Path -LiteralPath $contractManifestPath -PathType Leaf)) { throw 'Offline AI runtime contract template is missing before provenance generation.' }
$contractManifest = Get-Content -LiteralPath $contractManifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
foreach ($requiredContractProperty in @('runtimeProfile','networkPolicy','components','fallbacks','releaseGate','chatStartup','embeddingRuntime')) {
    if ($null -eq $contractManifest.PSObject.Properties[$requiredContractProperty]) { throw "Offline AI runtime contract is missing required property: $requiredContractProperty" }
}
'@
    $prepareRuntimeText = $prepareRuntimeText.Replace($manifestAnchor, $contractLoad + [Environment]::NewLine + $manifestAnchor)
    $schemaAnchor = '    schemaVersion = 1'
    $schemaReplacement = @'
    schemaVersion = 1
    runtimeProfile = $contractManifest.runtimeProfile
    networkPolicy = $contractManifest.networkPolicy
    components = $contractManifest.components
    fallbacks = $contractManifest.fallbacks
    releaseGate = $contractManifest.releaseGate
    chatStartup = $contractManifest.chatStartup
'@
    if (-not $prepareRuntimeText.Contains($schemaAnchor)) { throw 'Could not locate schemaVersion in runtime provenance manifest.' }
    $prepareRuntimeText = $prepareRuntimeText.Replace($schemaAnchor, $schemaReplacement.TrimEnd())
    # embeddingRuntime can already exist in the source hashtable; update it in place.
    $manifestStart = $prepareRuntimeText.IndexOf('$manifest = [ordered]@{')
    if ($manifestStart -lt 0) { throw 'Runtime provenance manifest start disappeared during patch.' }
    $manifestTail = $prepareRuntimeText.Substring($manifestStart)
    $manifestCloseMatch = [regex]::Match($manifestTail, "(?m)^[ ]{0,4}[}][ ]*$")
    if (-not $manifestCloseMatch.Success) { throw 'Runtime provenance manifest closing brace was not found at the hashtable indentation.' }
    $manifestClose = $manifestStart + $manifestCloseMatch.Index
    $manifestBody = $prepareRuntimeText.Substring($manifestStart, $manifestClose - $manifestStart)
    $embeddingKeyPattern = '(?m)^(?<indent>[ \t]*)embeddingRuntime[ \t]*=[ \t]*[^\r\n]+$'
    $embeddingKeyMatches = [regex]::Matches($manifestBody, $embeddingKeyPattern)
    if ($embeddingKeyMatches.Count -gt 1) { throw "Runtime manifest has $($embeddingKeyMatches.Count) embeddingRuntime keys before preservation; expected at most one." }
    if ($embeddingKeyMatches.Count -eq 1) {
        $manifestBody = [regex]::Replace($manifestBody, $embeddingKeyPattern, { param($m) $m.Groups['indent'].Value + 'embeddingRuntime = $contractManifest.embeddingRuntime' }, 1)
    } else {
        $manifestBody = $manifestBody.TrimEnd() + [Environment]::NewLine + '    embeddingRuntime = $contractManifest.embeddingRuntime'
    }
    $prepareRuntimeText = $prepareRuntimeText.Substring(0, $manifestStart) + $manifestBody + $prepareRuntimeText.Substring($manifestClose)
    Set-Content -LiteralPath $prepareRuntimePath -Value $prepareRuntimeText -Encoding utf8
}
$prepareRuntimeText = Get-Content -LiteralPath $prepareRuntimePath -Raw
foreach ($requiredManifestField in @('GMP_RUNTIME_MANIFEST_CONTRACT_V1','networkPolicy = $contractManifest.networkPolicy','components = $contractManifest.components','chatStartup = $contractManifest.chatStartup','embeddingRuntime = $contractManifest.embeddingRuntime')) {
    if (-not $prepareRuntimeText.Contains($requiredManifestField)) { throw "Runtime manifest contract preservation patch is incomplete: $requiredManifestField" }
}

$patchTarget = Join-Path $SourceRoot 'scripts/patch-crispembed-smoke.ps1'
if ([IO.Path]::GetFullPath($PSCommandPath) -ne [IO.Path]::GetFullPath($patchTarget)) {
    Copy-Item -LiteralPath $PSCommandPath -Destination $patchTarget -Force
}
Write-Host 'Applied Qwen no-think and runtime-manifest contract preservation v12.1; synchronized embedded workflow.' -ForegroundColor Green

$exitCheckNew = @'
            $chatServer.WaitForExit(0) | Out-Null
            $chatServer.Refresh()
            $chatExitText = 'unavailable from process wrapper'
            try {
                $chatExitCandidate = $chatServer.ExitCode
                if ($null -ne $chatExitCandidate -and -not [string]::IsNullOrWhiteSpace([string]$chatExitCandidate)) { $chatExitText = [string]$chatExitCandidate }
            } catch { }
            throw ("Local chat server exited during startup (exit=" + $chatExitText + ")." + [Environment]::NewLine + (Get-ChatStartupDiagnostics))
'@
if ($text -match $exitCheckPattern) { $text = [regex]::Replace($text, $exitCheckPattern, [System.Text.RegularExpressions.MatchEvaluator]{ param($m) $exitCheckNew.TrimEnd() }, 1) }

Set-Content -LiteralPath $scriptPath -Value $text -Encoding utf8

# Keep the source ZIP's regression test aligned with the Qwen-only startup flags.
# The E5 embedding server must remain free of llama.cpp chat-server options.
$testPath = Join-Path $SourceRoot 'tests_build_pipeline.py'
if (-not (Test-Path -LiteralPath $testPath -PathType Leaf)) {
    throw "Build-pipeline regression test file is missing from source ZIP: $testPath"
}
$testText = Get-Content -LiteralPath $testPath -Raw
$singleQuote = [string][char]39
$oldTestAssertion = '        self.assertNotIn("' + $singleQuote + '--load-mode' + $singleQuote + ', ' + $singleQuote + 'none' + $singleQuote + '", prepare)'
$expectedChatAssertion = 'self.assertIn("' + $singleQuote + '--load-mode' + $singleQuote + ', ' + $singleQuote + 'none' + $singleQuote + '", chat_args)'
$expectedEmbeddingAssertion = 'self.assertNotIn("' + $singleQuote + '--load-mode' + $singleQuote + ', ' + $singleQuote + 'none' + $singleQuote + '", embedding_smoke)'
if ($testText.Contains($oldTestAssertion)) {
    $newTestAssertions = @'
        self.assertNotIn("'--load-mode', 'none'", embedding_smoke)
        chat_args = prepare[prepare.index("$chatArgs = @("):prepare.index("$chatServer = $null")]
        self.assertIn("'--load-mode', 'none'", chat_args)
        self.assertIn("'--parallel', '1'", chat_args)
        self.assertIn("'-fit', 'off'", chat_args)
        self.assertIn("'-lv', '5'", chat_args)
'@
    $testText = $testText.Replace($oldTestAssertion, $newTestAssertions.TrimEnd())
    Set-Content -LiteralPath $testPath -Value $testText -Encoding utf8
}
$testText = Get-Content -LiteralPath $testPath -Raw
$oldWerTestAnchor = '        self.assertIn("Get-ChatStartupDiagnostics", workflow)'
$werTestAssertions = @'
        self.assertIn("Get-ChatStartupDiagnostics", workflow)
        self.assertIn("GMP_WER_DIAGNOSTICS_V1", prepare)
        self.assertIn("GMP_WER_EVENT_DIAGNOSTICS_V1", prepare)
        self.assertIn("GMP_PROCDUMP_DIAGNOSTICS_V1", prepare)
        self.assertIn("GMP_PROCDUMP_LAUNCH_V1", prepare)
        self.assertIn("GMP_PROCDUMP_REPORT_V1", prepare)
        self.assertIn("download.sysinternals.com/files/Procdump.zip", prepare)
        self.assertIn("'-e', '1', '-f', 'C0000409'", prepare)
        self.assertIn("GMP_PROCDUMP_LAUNCH_V1", prepare)
        self.assertIn("'-x'", prepare)
        self.assertIn("$chatServerPath", prepare)
        self.assertIn("$chatProcDumpWatcher", prepare)
        self.assertIn("Get-AuthenticodeSignature", prepare)
        self.assertIn("Get-WinEvent", prepare)
        self.assertIn("DumpType", prepare)
        self.assertIn("local-chat-crash-events.txt", prepare)
        self.assertIn("wer-dumps/*.dmp", workflow)
        self.assertIn("local-chat-crash-events.txt", workflow)
        self.assertIn("2026-12-04-qwen-procdump-launch-under-debugger-v9.9", workflow)
'@
if ($testText.Contains($oldWerTestAnchor) -and -not $testText.Contains('GMP_WER_EVENT_DIAGNOSTICS_V1')) {
    $testText = $testText.Replace($oldWerTestAnchor, $werTestAssertions.TrimEnd())
    Set-Content -LiteralPath $testPath -Value $testText -Encoding utf8
}
$testText = Get-Content -LiteralPath $testPath -Raw
$launchTestAssertions = @'
        self.assertIn("GMP_PROCDUMP_LAUNCH_V1", prepare)
        self.assertIn("'-x'", prepare)
        self.assertIn("$chatServerPath", prepare)
        self.assertIn("$chatProcDumpWatcher", prepare)
'@
$testText = $testText.Replace('        self.assertIn("[string]$chatServer.Id", prepare)', $launchTestAssertions.TrimEnd())
$testText = $testText.Replace('2026-12-03-qwen-wer-crash-diagnostics-v9.6', $newRevision).Replace('2026-12-03-qwen-procdump-crash-capture-v9.7', $newRevision).Replace('2026-12-04-qwen-procdump-pid-attach-v9.8', $newRevision).Replace('GMP_PROCDUMP_WATCHER_START_V1', 'GMP_PROCDUMP_LAUNCH_V1').Replace('GMP_PROCDUMP_PID_ATTACH_V1', 'GMP_PROCDUMP_LAUNCH_V1').Replace("'-w', 'llama-server'", "'-x'").Replace('[string]$chatServer.Id', "'-x'")
if (-not $testText.Contains('GMP_PROCDUMP_DIAGNOSTICS_V1')) {
    $procdumpTestAnchor = '        self.assertIn("GMP_WER_EVENT_DIAGNOSTICS_V1", prepare)'
    $procdumpTestAssertions = @'
        self.assertIn("GMP_PROCDUMP_DIAGNOSTICS_V1", prepare)
        self.assertIn("GMP_PROCDUMP_WATCHER_START_V1", prepare)
        self.assertIn("GMP_PROCDUMP_REPORT_V1", prepare)
        self.assertIn("download.sysinternals.com/files/Procdump.zip", prepare)
        self.assertIn("Get-AuthenticodeSignature", prepare)
'@
    if (-not $testText.Contains($procdumpTestAnchor)) { throw 'Could not locate WER test assertions to extend with ProcDump coverage.' }
    $testText = $testText.Replace($procdumpTestAnchor, $procdumpTestAnchor + [Environment]::NewLine + $procdumpTestAssertions.TrimEnd())
    Set-Content -LiteralPath $testPath -Value $testText -Encoding UTF8
    $testText = Get-Content -LiteralPath $testPath -Raw
}
if (-not $testText.Contains($newRevision) -or -not $testText.Contains('GMP_PROCDUMP_LAUNCH_V1') -or -not $testText.Contains("'-e', '1', '-f', 'C0000409'") -or -not $testText.Contains("'-x'")) {
    throw 'Source ZIP regression tests were not advanced to v9.9 ProcDump debugger-launch capture.'
}
if (-not $testText.Contains($expectedChatAssertion) -or -not $testText.Contains($expectedEmbeddingAssertion) -or
    -not $testText.Contains('GMP_WER_DIAGNOSTICS_V1') -or -not $testText.Contains('GMP_WER_EVENT_DIAGNOSTICS_V1')) {
    throw 'Build-pipeline regression tests do not verify Qwen/E5 argument separation and Windows crash diagnostics.'
}

# Keep the regenerated source archive self-contained and aligned with the live workflow.
$repoRoot = Split-Path -Parent $PSScriptRoot
$workflowSource = Join-Path $repoRoot '.github/workflows/build.yml'
$workflowTarget = Join-Path $SourceRoot '.github/workflows/build.yml'
if (Test-Path -LiteralPath $workflowSource -PathType Leaf) {
    $workflowTargetDirectory = Split-Path -Parent $workflowTarget
    New-Item -ItemType Directory -Force -Path $workflowTargetDirectory | Out-Null
    Copy-Item -LiteralPath $workflowSource -Destination $workflowTarget -Force
} else {
    throw "Live workflow file is missing: $workflowSource"
}
$patchTarget = Join-Path $SourceRoot 'scripts/patch-crispembed-smoke.ps1'
if ([IO.Path]::GetFullPath($PSCommandPath) -ne [IO.Path]::GetFullPath($patchTarget)) {
    Copy-Item -LiteralPath $PSCommandPath -Destination $patchTarget -Force
}
Write-Host 'Applied CrispEmbed API, Qwen dump diagnostics, and verified shared-CRT fix v11.1; synchronized embedded workflow.' -ForegroundColor Green

$exitCheckNew = @'
            $chatServer.WaitForExit(0) | Out-Null
            $chatServer.Refresh()
            $chatExitText = 'unavailable from process wrapper'
            try {
                $chatExitCandidate = $chatServer.ExitCode
                if ($null -ne $chatExitCandidate -and -not [string]::IsNullOrWhiteSpace([string]$chatExitCandidate)) { $chatExitText = [string]$chatExitCandidate }
            } catch { }
            throw ("Local chat server exited during startup (exit=" + $chatExitText + ")." + [Environment]::NewLine + (Get-ChatStartupDiagnostics))
'@
if ($text -match $exitCheckPattern) {
    $text = [regex]::Replace($text, $exitCheckPattern, [System.Text.RegularExpressions.MatchEvaluator]{ param($m) $exitCheckNew.TrimEnd() }, 1)
}

# Keep the source ZIP's regression test aligned with the Qwen-only startup flags.
# The E5 embedding server must remain free of llama.cpp chat-server options.
$testPath = Join-Path $SourceRoot 'tests_build_pipeline.py'
if (-not (Test-Path -LiteralPath $testPath -PathType Leaf)) {
    throw "Build-pipeline regression test file is missing from source ZIP: $testPath"
}
$testText = Get-Content -LiteralPath $testPath -Raw
$singleQuote = [string][char]39
$oldTestAssertion = '        self.assertNotIn("' + $singleQuote + '--load-mode' + $singleQuote + ', ' + $singleQuote + 'none' + $singleQuote + '", prepare)'
$expectedChatAssertion = 'self.assertIn("' + $singleQuote + '--load-mode' + $singleQuote + ', ' + $singleQuote + 'none' + $singleQuote + '", chat_args)'
$expectedEmbeddingAssertion = 'self.assertNotIn("' + $singleQuote + '--load-mode' + $singleQuote + ', ' + $singleQuote + 'none' + $singleQuote + '", embedding_smoke)'
if ($testText.Contains($oldTestAssertion)) {
    $newTestAssertions = @'
        self.assertNotIn("'--load-mode', 'none'", embedding_smoke)
        chat_args = prepare[prepare.index("$chatArgs = @("):prepare.index("$chatServer = $null")]
        self.assertIn("'--load-mode', 'none'", chat_args)
        self.assertIn("'--parallel', '1'", chat_args)
        self.assertIn("'-fit', 'off'", chat_args)
        self.assertIn("'-lv', '5'", chat_args)
'@
    $testText = $testText.Replace($oldTestAssertion, $newTestAssertions.TrimEnd())
    Set-Content -LiteralPath $testPath -Value $testText -Encoding utf8
}
$testText = Get-Content -LiteralPath $testPath -Raw
$oldWerTestAnchor = '        self.assertIn("Get-ChatStartupDiagnostics", workflow)'
$werTestAssertions = @'
        self.assertIn("Get-ChatStartupDiagnostics", workflow)
        self.assertIn("GMP_WER_DIAGNOSTICS_V1", prepare)
        self.assertIn("GMP_WER_EVENT_DIAGNOSTICS_V1", prepare)
        self.assertIn("GMP_PROCDUMP_DIAGNOSTICS_V1", prepare)
        self.assertIn("GMP_PROCDUMP_LAUNCH_V1", prepare)
        self.assertIn("GMP_PROCDUMP_REPORT_V1", prepare)
        self.assertIn("download.sysinternals.com/files/Procdump.zip", prepare)
        self.assertIn("'-e', '1', '-f', 'C0000409'", prepare)
        self.assertIn("GMP_PROCDUMP_LAUNCH_V1", prepare)
        self.assertIn("'-x'", prepare)
        self.assertIn("$chatServerPath", prepare)
        self.assertIn("$chatProcDumpWatcher", prepare)
        self.assertIn("Get-AuthenticodeSignature", prepare)
        self.assertIn("Get-WinEvent", prepare)
        self.assertIn("DumpType", prepare)
        self.assertIn("local-chat-crash-events.txt", prepare)
        self.assertIn("wer-dumps/*.dmp", workflow)
        self.assertIn("local-chat-crash-events.txt", workflow)
        self.assertIn("2026-12-04-qwen-procdump-launch-under-debugger-v9.9", workflow)
'@
if ($testText.Contains($oldWerTestAnchor) -and -not $testText.Contains('GMP_WER_EVENT_DIAGNOSTICS_V1')) {
    $testText = $testText.Replace($oldWerTestAnchor, $werTestAssertions.TrimEnd())
    Set-Content -LiteralPath $testPath -Value $testText -Encoding utf8
}
$testText = Get-Content -LiteralPath $testPath -Raw
$launchTestAssertions = @'
        self.assertIn("GMP_PROCDUMP_LAUNCH_V1", prepare)
        self.assertIn("'-x'", prepare)
        self.assertIn("$chatServerPath", prepare)
        self.assertIn("$chatProcDumpWatcher", prepare)
'@
$testText = $testText.Replace('        self.assertIn("[string]$chatServer.Id", prepare)', $launchTestAssertions.TrimEnd())
$testText = $testText.Replace('2026-12-03-qwen-wer-crash-diagnostics-v9.6', $newRevision).Replace('2026-12-03-qwen-procdump-crash-capture-v9.7', $newRevision).Replace('2026-12-04-qwen-procdump-pid-attach-v9.8', $newRevision).Replace('2026-12-04-qwen-procdump-launch-under-debugger-v9.9', $newRevision).Replace('GMP_PROCDUMP_WATCHER_START_V1', 'GMP_PROCDUMP_LAUNCH_V1').Replace('GMP_PROCDUMP_PID_ATTACH_V1', 'GMP_PROCDUMP_LAUNCH_V1').Replace("'-w', 'llama-server'", "'-x'").Replace('[string]$chatServer.Id', "'-x'")
if (-not $testText.Contains('GMP_PROCDUMP_DIAGNOSTICS_V1')) {
    $procdumpTestAnchor = '        self.assertIn("GMP_WER_EVENT_DIAGNOSTICS_V1", prepare)'
    $procdumpTestAssertions = @'
        self.assertIn("GMP_PROCDUMP_DIAGNOSTICS_V1", prepare)
        self.assertIn("GMP_PROCDUMP_WATCHER_START_V1", prepare)
        self.assertIn("GMP_PROCDUMP_REPORT_V1", prepare)
        self.assertIn("download.sysinternals.com/files/Procdump.zip", prepare)
        self.assertIn("Get-AuthenticodeSignature", prepare)
'@
    if (-not $testText.Contains($procdumpTestAnchor)) { throw 'Could not locate WER test assertions to extend with ProcDump coverage.' }
    $testText = $testText.Replace($procdumpTestAnchor, $procdumpTestAnchor + [Environment]::NewLine + $procdumpTestAssertions.TrimEnd())
    Set-Content -LiteralPath $testPath -Value $testText -Encoding UTF8
    $testText = Get-Content -LiteralPath $testPath -Raw
}

if (-not $testText.Contains('GMP_QWEN_DUMP_SUMMARY_V1')) {
    $launchAssertion = '        self.assertIn("GMP_PROCDUMP_LAUNCH_V1", prepare)'
    $extraAssertions = @'
        self.assertIn("GMP_QWEN_DUMP_SUMMARY_V1", prepare)
        self.assertIn("FAST_FAIL_INVALID_ARG", prepare)
        self.assertIn("CMAKE_CXX_FLAGS_RELEASE=/O2 /Zi", prepare)
        self.assertIn("llamaPdbFiles", prepare)
        self.assertIn("unavailable from process wrapper", prepare)
'@
    $assertionIndex = $testText.IndexOf($launchAssertion)
    if ($assertionIndex -lt 0) { throw 'Could not locate ProcDump launch assertions for v10.0 dump/symbol regression coverage.' }
    $insertAt = $assertionIndex + $launchAssertion.Length
    $testText = $testText.Insert($insertAt, [Environment]::NewLine + $extraAssertions.TrimEnd())
    Set-Content -LiteralPath $testPath -Value $testText -Encoding utf8
    $testText = Get-Content -LiteralPath $testPath -Raw
}

if (-not $testText.Contains($newRevision) -or -not $testText.Contains('GMP_PROCDUMP_LAUNCH_V1') -or -not $testText.Contains("'-e', '1', '-f', 'C0000409'") -or -not $testText.Contains("'-x'")) {
    throw 'Source ZIP regression tests were not advanced to v9.9 ProcDump debugger-launch capture.'
}
if (-not $testText.Contains($expectedChatAssertion) -or -not $testText.Contains($expectedEmbeddingAssertion) -or
    -not $testText.Contains('GMP_WER_DIAGNOSTICS_V1') -or -not $testText.Contains('GMP_WER_EVENT_DIAGNOSTICS_V1')) {
    throw 'Build-pipeline regression tests do not verify Qwen/E5 argument separation and Windows crash diagnostics.'
}

# Keep the regenerated source archive self-contained and aligned with the live workflow.
$repoRoot = Split-Path -Parent $PSScriptRoot
$workflowSource = Join-Path $repoRoot '.github/workflows/build.yml'
$workflowTarget = Join-Path $SourceRoot '.github/workflows/build.yml'
if (Test-Path -LiteralPath $workflowSource -PathType Leaf) {
    $workflowTargetDirectory = Split-Path -Parent $workflowTarget
    New-Item -ItemType Directory -Force -Path $workflowTargetDirectory | Out-Null
    Copy-Item -LiteralPath $workflowSource -Destination $workflowTarget -Force
} else {
    throw "Live workflow file is missing: $workflowSource"
}
$patchTarget = Join-Path $SourceRoot 'scripts/patch-crispembed-smoke.ps1'
if ([IO.Path]::GetFullPath($PSCommandPath) -ne [IO.Path]::GetFullPath($patchTarget)) {
    Copy-Item -LiteralPath $PSCommandPath -Destination $patchTarget -Force
}
Write-Host 'Applied CrispEmbed API, Qwen dump diagnostics, and verified shared-CRT fix v11.1; synchronized embedded workflow.' -ForegroundColor Green

$exitCheckNew = @'
            $chatServer.WaitForExit(0) | Out-Null
            $chatServer.Refresh()
            $chatExitText = 'unavailable from process wrapper'
            try {
                $chatExitCandidate = $chatServer.ExitCode
                if ($null -ne $chatExitCandidate -and -not [string]::IsNullOrWhiteSpace([string]$chatExitCandidate)) { $chatExitText = [string]$chatExitCandidate }
            } catch { }
            throw ("Local chat server exited during startup (exit=" + $chatExitText + ")." + [Environment]::NewLine + (Get-ChatStartupDiagnostics))
'@
if ($text -match $exitCheckPattern) { $text = [regex]::Replace($text, $exitCheckPattern, [System.Text.RegularExpressions.MatchEvaluator]{ param($m) $exitCheckNew.TrimEnd() }, 1) }

Set-Content -LiteralPath $scriptPath -Value $text -Encoding utf8
# GMP_QWEN_CRT_ABI_FIX_V11: use one shared MSVC dynamic CRT across llama.cpp DLLs.
# FAST_FAIL_INVALID_ARG (Parameter0=5) is consistent with an invalid CRT file descriptor
# when FILE* crosses ggml/llama DLL boundaries.
if (-not $text.Contains('# GMP_QWEN_CRT_ABI_FIX_V11')) {
    $text = '# GMP_QWEN_CRT_ABI_FIX_V11' + [Environment]::NewLine + $text
}
$staticCrtToken = "'-DCMAKE_MSVC_RUNTIME_LIBRARY=MultiThreaded'"
$dynamicCrtToken = "'-DCMAKE_MSVC_RUNTIME_LIBRARY:STRING=MultiThreadedDLL'"
if ($text.Contains($staticCrtToken)) {
    $text = $text.Replace($staticCrtToken, $dynamicCrtToken)
} elseif (-not $text.Contains($dynamicCrtToken)) {
    throw 'Could not find the llama.cpp MSVC runtime CMake argument; refusing an unverified CRT patch.'
}
$text = $text.Replace("'-DCMAKE_BUILD_TYPE=Release', '-DCMAKE_C_FLAGS_RELEASE=/O2 /Zi'",
    "'-DCMAKE_BUILD_TYPE=Release', '-DCMAKE_EXPORT_COMPILE_COMMANDS=ON', '-DCMAKE_C_FLAGS_RELEASE=/O2 /Zi /MD'")
$text = $text.Replace("'-DCMAKE_CXX_FLAGS_RELEASE=/O2 /Zi'", "'-DCMAKE_CXX_FLAGS_RELEASE=/O2 /Zi /MD'")
$text = $text.Replace('msvc-x64-cpu-release-pdb-server-staticcrt-ui-off-v3', 'msvc-x64-cpu-release-pdb-server-dynamiccrt-ui-off-v5')
$cmakeBuildAnchor = "    Invoke-Native 'cmake' @('--build', `$llamaBuild, '--config', 'Release', '--target', 'llama-server', '--parallel', '1', '--verbose')"
if (-not $text.Contains($cmakeBuildAnchor)) { throw 'Could not locate llama.cpp build command for CRT verification.' }
$crtVerifyLines = @(
'    # GMP_QWEN_CRT_RUNTIME_VERIFY_V11',
'    $cmakeCacheText = Get-Content -LiteralPath (Join-Path $llamaBuild ''CMakeCache.txt'') -Raw',
'    if (-not $cmakeCacheText.Contains(''CMAKE_MSVC_RUNTIME_LIBRARY:STRING=MultiThreadedDLL'')) {',
'        throw ''CMake cache does not contain the explicitly typed MultiThreadedDLL runtime setting.''',
'    }',
'    $compileCommandsPath = Join-Path $llamaBuild ''compile_commands.json''',
'    if (-not (Test-Path -LiteralPath $compileCommandsPath -PathType Leaf)) { throw ''compile_commands.json is missing; cannot verify compiler CRT flags.'' }',
'    $compileCommandsText = Get-Content -LiteralPath $compileCommandsPath -Raw',
'    if ($compileCommandsText -notmatch ''(?i)(^|[\s"])/MD([\s"]|$)'' -or $compileCommandsText -match ''(?i)(^|[\s"])/MTd?([\s"]|$)'') {',
'        throw ''MSVC compile commands do not consistently use /MD; refusing a mixed-CRT llama runtime.''',
'    }',
'    Write-Host ''Verified typed CMake CRT cache and /MD compiler flags.'' -ForegroundColor Green'
)
$crtVerify = $crtVerifyLines -join [Environment]::NewLine
if (-not $text.Contains('# GMP_QWEN_CRT_RUNTIME_VERIFY_V11')) {
    $text = $text.Replace($cmakeBuildAnchor, $crtVerify + [Environment]::NewLine + $cmakeBuildAnchor)
}
if (-not $text.Contains('CMAKE_MSVC_RUNTIME_LIBRARY:STRING=MultiThreadedDLL') -or -not $text.Contains('CMAKE_CXX_FLAGS_RELEASE=/O2 /Zi /MD') -or -not $text.Contains('CMAKE_C_FLAGS_RELEASE=/O2 /Zi /MD') -or -not $text.Contains('dynamiccrt-ui-off-v5')) {
    throw 'Shared-CRT patch did not update the embedded runtime script and cache signature.'
}
if (-not $text.Contains('# GMP_QWEN_NO_THINK_V12')) {
    $text = $text.Replace("@{ role = 'user'; content = 'اكتب كلمة اختبار.' }", "@{ role = 'user'; content = 'اكتب كلمة اختبار. /no_think' }")
    if (-not $text.Contains('/no_think')) { throw 'Qwen3 smoke prompt was not switched to non-thinking response mode.' }
    $text = $text.Replace('max_tokens = 32', 'max_tokens = 96')
    $text = $text.Replace('    $chatBody = @{', '    # GMP_QWEN_NO_THINK_V12' + [Environment]::NewLine + '    $chatBody = @{')
}
if (-not $text.Contains('/no_think') -or -not $text.Contains('max_tokens = 96')) { throw 'Qwen3 non-thinking smoke prompt or generation budget is missing.' }
Set-Content -LiteralPath $scriptPath -Value $text -Encoding utf8


# Keep the source ZIP's regression test aligned with the Qwen-only startup flags.
# The E5 embedding server must remain free of llama.cpp chat-server options.
$testPath = Join-Path $SourceRoot 'tests_build_pipeline.py'
if (-not (Test-Path -LiteralPath $testPath -PathType Leaf)) {
    throw "Build-pipeline regression test file is missing from source ZIP: $testPath"
}
$testText = Get-Content -LiteralPath $testPath -Raw
$singleQuote = [string][char]39
$oldTestAssertion = '        self.assertNotIn("' + $singleQuote + '--load-mode' + $singleQuote + ', ' + $singleQuote + 'none' + $singleQuote + '", prepare)'
$expectedChatAssertion = 'self.assertIn("' + $singleQuote + '--load-mode' + $singleQuote + ', ' + $singleQuote + 'none' + $singleQuote + '", chat_args)'
$expectedEmbeddingAssertion = 'self.assertNotIn("' + $singleQuote + '--load-mode' + $singleQuote + ', ' + $singleQuote + 'none' + $singleQuote + '", embedding_smoke)'
if ($testText.Contains($oldTestAssertion)) {
    $newTestAssertions = @'
        self.assertNotIn("'--load-mode', 'none'", embedding_smoke)
        chat_args = prepare[prepare.index("$chatArgs = @("):prepare.index("$chatServer = $null")]
        self.assertIn("'--load-mode', 'none'", chat_args)
        self.assertIn("'--parallel', '1'", chat_args)
        self.assertIn("'-fit', 'off'", chat_args)
        self.assertIn("'-lv', '5'", chat_args)
'@
    $testText = $testText.Replace($oldTestAssertion, $newTestAssertions.TrimEnd())
    Set-Content -LiteralPath $testPath -Value $testText -Encoding utf8
}
$testText = Get-Content -LiteralPath $testPath -Raw
$oldWerTestAnchor = '        self.assertIn("Get-ChatStartupDiagnostics", workflow)'
$werTestAssertions = @'
        self.assertIn("Get-ChatStartupDiagnostics", workflow)
        self.assertIn("GMP_WER_DIAGNOSTICS_V1", prepare)
        self.assertIn("GMP_WER_EVENT_DIAGNOSTICS_V1", prepare)
        self.assertIn("GMP_PROCDUMP_DIAGNOSTICS_V1", prepare)
        self.assertIn("GMP_PROCDUMP_LAUNCH_V1", prepare)
        self.assertIn("GMP_PROCDUMP_REPORT_V1", prepare)
        self.assertIn("download.sysinternals.com/files/Procdump.zip", prepare)
        self.assertIn("'-e', '1', '-f', 'C0000409'", prepare)
        self.assertIn("GMP_PROCDUMP_LAUNCH_V1", prepare)
        self.assertIn("'-x'", prepare)
        self.assertIn("$chatServerPath", prepare)
        self.assertIn("$chatProcDumpWatcher", prepare)
        self.assertIn("Get-AuthenticodeSignature", prepare)
        self.assertIn("Get-WinEvent", prepare)
        self.assertIn("DumpType", prepare)
        self.assertIn("local-chat-crash-events.txt", prepare)
        self.assertIn("wer-dumps/*.dmp", workflow)
        self.assertIn("local-chat-crash-events.txt", workflow)
        self.assertIn("2026-12-04-qwen-procdump-launch-under-debugger-v9.9", workflow)
'@
if ($testText.Contains($oldWerTestAnchor) -and -not $testText.Contains('GMP_WER_EVENT_DIAGNOSTICS_V1')) {
    $testText = $testText.Replace($oldWerTestAnchor, $werTestAssertions.TrimEnd())
    Set-Content -LiteralPath $testPath -Value $testText -Encoding utf8
}
$testText = Get-Content -LiteralPath $testPath -Raw
$launchTestAssertions = @'
        self.assertIn("GMP_PROCDUMP_LAUNCH_V1", prepare)
        self.assertIn("'-x'", prepare)
        self.assertIn("$chatServerPath", prepare)
        self.assertIn("$chatProcDumpWatcher", prepare)
'@
$testText = $testText.Replace('        self.assertIn("[string]$chatServer.Id", prepare)', $launchTestAssertions.TrimEnd())
$testText = $testText.Replace('2026-12-03-qwen-wer-crash-diagnostics-v9.6', $newRevision).Replace('2026-12-03-qwen-procdump-crash-capture-v9.7', $newRevision).Replace('2026-12-04-qwen-procdump-pid-attach-v9.8', $newRevision).Replace('GMP_PROCDUMP_WATCHER_START_V1', 'GMP_PROCDUMP_LAUNCH_V1').Replace('GMP_PROCDUMP_PID_ATTACH_V1', 'GMP_PROCDUMP_LAUNCH_V1').Replace("'-w', 'llama-server'", "'-x'").Replace('[string]$chatServer.Id', "'-x'")
if (-not $testText.Contains('GMP_PROCDUMP_DIAGNOSTICS_V1')) {
    $procdumpTestAnchor = '        self.assertIn("GMP_WER_EVENT_DIAGNOSTICS_V1", prepare)'
    $procdumpTestAssertions = @'
        self.assertIn("GMP_PROCDUMP_DIAGNOSTICS_V1", prepare)
        self.assertIn("GMP_PROCDUMP_WATCHER_START_V1", prepare)
        self.assertIn("GMP_PROCDUMP_REPORT_V1", prepare)
        self.assertIn("download.sysinternals.com/files/Procdump.zip", prepare)
        self.assertIn("Get-AuthenticodeSignature", prepare)
'@
    if (-not $testText.Contains($procdumpTestAnchor)) { throw 'Could not locate WER test assertions to extend with ProcDump coverage.' }
    $testText = $testText.Replace($procdumpTestAnchor, $procdumpTestAnchor + [Environment]::NewLine + $procdumpTestAssertions.TrimEnd())
    Set-Content -LiteralPath $testPath -Value $testText -Encoding UTF8
    $testText = Get-Content -LiteralPath $testPath -Raw
}
if (-not $testText.Contains($newRevision) -or -not $testText.Contains('GMP_PROCDUMP_LAUNCH_V1') -or -not $testText.Contains("'-e', '1', '-f', 'C0000409'") -or -not $testText.Contains("'-x'")) {
    throw 'Source ZIP regression tests were not advanced to v9.9 ProcDump debugger-launch capture.'
}
if (-not $testText.Contains($expectedChatAssertion) -or -not $testText.Contains($expectedEmbeddingAssertion) -or
    -not $testText.Contains('GMP_WER_DIAGNOSTICS_V1') -or -not $testText.Contains('GMP_WER_EVENT_DIAGNOSTICS_V1')) {
    throw 'Build-pipeline regression tests do not verify Qwen/E5 argument separation and Windows crash diagnostics.'
}


if (-not $testText.Contains($newRevision)) {
    $testText = $testText.Replace('2026-12-04-qwen-fastfail-dump-symbols-v10.0', $newRevision).Replace('2026-12-04-qwen-shared-crt-file-handle-fix-v11.0', $newRevision)
}
if (-not $testText.Contains('GMP_QWEN_CRT_ABI_FIX_V11')) {
    $crtRegressionAssertions = @(
        '        self.assertIn("GMP_QWEN_CRT_ABI_FIX_V11", prepare)',
        '        self.assertIn("-DCMAKE_MSVC_RUNTIME_LIBRARY:STRING=MultiThreadedDLL", prepare)',
        '        self.assertIn("CMAKE_EXPORT_COMPILE_COMMANDS=ON", prepare)',
        '        self.assertIn("CMAKE_CXX_FLAGS_RELEASE=/O2 /Zi /MD", prepare)',
        '        self.assertIn("CMAKE_C_FLAGS_RELEASE=/O2 /Zi /MD", prepare)',
        '        self.assertIn("CMAKE_MSVC_RUNTIME_LIBRARY:STRING=MultiThreadedDLL", prepare)
        self.assertIn("cmakeCacheText.Contains", prepare)',
        '        self.assertIn("GMP_QWEN_CRT_RUNTIME_VERIFY_V11", prepare)',
        '        self.assertIn("compile_commands.json", prepare)',
        '        self.assertIn("dynamiccrt-ui-off-v5", prepare)'
    )
    $crtTestAnchor = '        self.assertIn("GMP_QWEN_DUMP_SUMMARY_V1", prepare)'
    if (-not $testText.Contains($crtTestAnchor)) { throw 'Could not locate Qwen dump assertions for CRT regression tests.' }
    $testText = $testText.Replace($crtTestAnchor, $crtTestAnchor + [Environment]::NewLine + ($crtRegressionAssertions -join [Environment]::NewLine))
    Set-Content -LiteralPath $testPath -Value $testText -Encoding UTF8
    $testText = Get-Content -LiteralPath $testPath -Raw
}
if (-not $testText.Contains($newRevision) -or -not $testText.Contains('GMP_QWEN_CRT_ABI_FIX_V11')) { throw 'Source ZIP regression tests do not contain the v11.1 shared-CRT assertions.' }

# Keep the regenerated source archive self-contained and aligned with the live workflow.
$repoRoot = Split-Path -Parent $PSScriptRoot
$workflowSource = Join-Path $repoRoot '.github/workflows/build.yml'
$workflowTarget = Join-Path $SourceRoot '.github/workflows/build.yml'
if (Test-Path -LiteralPath $workflowSource -PathType Leaf) {
    $workflowTargetDirectory = Split-Path -Parent $workflowTarget
    New-Item -ItemType Directory -Force -Path $workflowTargetDirectory | Out-Null
    Copy-Item -LiteralPath $workflowSource -Destination $workflowTarget -Force
} else {
    throw "Live workflow file is missing: $workflowSource"
}
# GMP_QWEN_NO_THINK_V12: Qwen3 must return user-facing text in message.content.
$smartServicePath = Join-Path $SourceRoot 'GMP.Data/Services/SmartSpecificationService.cs'
if (-not (Test-Path -LiteralPath $smartServicePath -PathType Leaf)) { throw "Smart specification service is missing: $smartServicePath" }
$smartServiceText = Get-Content -LiteralPath $smartServicePath -Raw
$smartUserOld = 'var user = $"نوع الصفقة: {dealType}\nالإجراء: {procedureType}\nعنوان المادة: {heading}\nالنص الحالي:\n{currentText}\nالتعديل المطلوب:\n{requestedChange}\nمقتطفات قانونية موثقة متاحة:\n{trustedContext}";'
$smartUserNew = 'var user = $"نوع الصفقة: {dealType}\nالإجراء: {procedureType}\nعنوان المادة: {heading}\nالنص الحالي:\n{currentText}\nالتعديل المطلوب:\n{requestedChange}\nمقتطفات قانونية موثقة متاحة:\n{trustedContext}\n/no_think";'
if ($smartServiceText.Contains($smartUserOld)) { $smartServiceText = $smartServiceText.Replace($smartUserOld, $smartUserNew) }
if (-not $smartServiceText.Contains('/no_think')) { throw 'Smart specification prompt does not disable Qwen3 thinking mode.' }
Set-Content -LiteralPath $smartServicePath -Value $smartServiceText -Encoding utf8

$smartTestsPath = Join-Path $SourceRoot 'tests_smart_specification_engine.py'
if (-not (Test-Path -LiteralPath $smartTestsPath -PathType Leaf)) { throw "Smart specification tests are missing: $smartTestsPath" }
$smartTestsText = Get-Content -LiteralPath $smartTestsPath -Raw
if (-not $smartTestsText.Contains('/no_think')) {
    $smartTestsText = $smartTestsText.Replace("        self.assertIn('parsed.IsLoopback', self.service)", "        self.assertIn('parsed.IsLoopback', self.service)" + [Environment]::NewLine + "        self.assertIn('/no_think', self.service)")
    Set-Content -LiteralPath $smartTestsPath -Value $smartTestsText -Encoding utf8
}
$chatTestsPath = Join-Path $SourceRoot 'tests_chat_runtime_packaging.py'
if (-not (Test-Path -LiteralPath $chatTestsPath -PathType Leaf)) { throw "Chat runtime tests are missing: $chatTestsPath" }
$chatTestsText = Get-Content -LiteralPath $chatTestsPath -Raw
if (-not $chatTestsText.Contains('/no_think')) {
    $chatTestsText = $chatTestsText.Replace('            "choices[0].message.content",', '            "choices[0].message.content",' + [Environment]::NewLine + '            "/no_think",')
    Set-Content -LiteralPath $chatTestsPath -Value $chatTestsText -Encoding utf8
}
$testText = Get-Content -LiteralPath $testPath -Raw
if (-not $testText.Contains('GMP_QWEN_NO_THINK_V12')) {
    $noThinkAssertions = @'
        self.assertIn("GMP_QWEN_NO_THINK_V12", prepare)
        self.assertIn("/no_think", prepare)
        smart_service = (ROOT / "GMP.Data" / "Services" / "SmartSpecificationService.cs").read_text(encoding="utf-8-sig")
        self.assertIn("/no_think", smart_service)
'@
    $noThinkAnchor = '        self.assertIn("dynamiccrt-ui-off-v5", prepare)'
    if (-not $testText.Contains($noThinkAnchor)) { throw 'Could not locate shared-CRT source assertions for Qwen no-think regression tests.' }
    $testText = $testText.Replace($noThinkAnchor, $noThinkAnchor + [Environment]::NewLine + $noThinkAssertions.TrimEnd())
    Set-Content -LiteralPath $testPath -Value $testText -Encoding utf8
}

$patchTarget = Join-Path $SourceRoot 'scripts/patch-crispembed-smoke.ps1'
if ([IO.Path]::GetFullPath($PSCommandPath) -ne [IO.Path]::GetFullPath($patchTarget)) {
    Copy-Item -LiteralPath $PSCommandPath -Destination $patchTarget -Force
}
Write-Host 'Applied CrispEmbed API, Qwen dump diagnostics, and verified shared-CRT fix v11.1; synchronized embedded workflow.' -ForegroundColor Green

$exitCheckNew = @'
            $chatServer.WaitForExit(0) | Out-Null
            $chatServer.Refresh()
            $chatExitText = 'unavailable from process wrapper'
            try {
                $chatExitCandidate = $chatServer.ExitCode
                if ($null -ne $chatExitCandidate -and -not [string]::IsNullOrWhiteSpace([string]$chatExitCandidate)) { $chatExitText = [string]$chatExitCandidate }
            } catch { }
            throw ("Local chat server exited during startup (exit=" + $chatExitText + ")." + [Environment]::NewLine + (Get-ChatStartupDiagnostics))
'@
if ($text -match $exitCheckPattern) { $text = [regex]::Replace($text, $exitCheckPattern, [System.Text.RegularExpressions.MatchEvaluator]{ param($m) $exitCheckNew.TrimEnd() }, 1) }

Set-Content -LiteralPath $scriptPath -Value $text -Encoding utf8

# Keep the source ZIP's regression test aligned with the Qwen-only startup flags.
# The E5 embedding server must remain free of llama.cpp chat-server options.
$testPath = Join-Path $SourceRoot 'tests_build_pipeline.py'
if (-not (Test-Path -LiteralPath $testPath -PathType Leaf)) {
    throw "Build-pipeline regression test file is missing from source ZIP: $testPath"
}
$testText = Get-Content -LiteralPath $testPath -Raw
$singleQuote = [string][char]39
$oldTestAssertion = '        self.assertNotIn("' + $singleQuote + '--load-mode' + $singleQuote + ', ' + $singleQuote + 'none' + $singleQuote + '", prepare)'
$expectedChatAssertion = 'self.assertIn("' + $singleQuote + '--load-mode' + $singleQuote + ', ' + $singleQuote + 'none' + $singleQuote + '", chat_args)'
$expectedEmbeddingAssertion = 'self.assertNotIn("' + $singleQuote + '--load-mode' + $singleQuote + ', ' + $singleQuote + 'none' + $singleQuote + '", embedding_smoke)'
if ($testText.Contains($oldTestAssertion)) {
    $newTestAssertions = @'
        self.assertNotIn("'--load-mode', 'none'", embedding_smoke)
        chat_args = prepare[prepare.index("$chatArgs = @("):prepare.index("$chatServer = $null")]
        self.assertIn("'--load-mode', 'none'", chat_args)
        self.assertIn("'--parallel', '1'", chat_args)
        self.assertIn("'-fit', 'off'", chat_args)
        self.assertIn("'-lv', '5'", chat_args)
'@
    $testText = $testText.Replace($oldTestAssertion, $newTestAssertions.TrimEnd())
    Set-Content -LiteralPath $testPath -Value $testText -Encoding utf8
}
$testText = Get-Content -LiteralPath $testPath -Raw
$oldWerTestAnchor = '        self.assertIn("Get-ChatStartupDiagnostics", workflow)'
$werTestAssertions = @'
        self.assertIn("Get-ChatStartupDiagnostics", workflow)
        self.assertIn("GMP_WER_DIAGNOSTICS_V1", prepare)
        self.assertIn("GMP_WER_EVENT_DIAGNOSTICS_V1", prepare)
        self.assertIn("GMP_PROCDUMP_DIAGNOSTICS_V1", prepare)
        self.assertIn("GMP_PROCDUMP_LAUNCH_V1", prepare)
        self.assertIn("GMP_PROCDUMP_REPORT_V1", prepare)
        self.assertIn("download.sysinternals.com/files/Procdump.zip", prepare)
        self.assertIn("'-e', '1', '-f', 'C0000409'", prepare)
        self.assertIn("GMP_PROCDUMP_LAUNCH_V1", prepare)
        self.assertIn("'-x'", prepare)
        self.assertIn("$chatServerPath", prepare)
        self.assertIn("$chatProcDumpWatcher", prepare)
        self.assertIn("Get-AuthenticodeSignature", prepare)
        self.assertIn("Get-WinEvent", prepare)
        self.assertIn("DumpType", prepare)
        self.assertIn("local-chat-crash-events.txt", prepare)
        self.assertIn("wer-dumps/*.dmp", workflow)
        self.assertIn("local-chat-crash-events.txt", workflow)
        self.assertIn("2026-12-04-qwen-procdump-launch-under-debugger-v9.9", workflow)
'@
if ($testText.Contains($oldWerTestAnchor) -and -not $testText.Contains('GMP_WER_EVENT_DIAGNOSTICS_V1')) {
    $testText = $testText.Replace($oldWerTestAnchor, $werTestAssertions.TrimEnd())
    Set-Content -LiteralPath $testPath -Value $testText -Encoding utf8
}
$testText = Get-Content -LiteralPath $testPath -Raw
$launchTestAssertions = @'
        self.assertIn("GMP_PROCDUMP_LAUNCH_V1", prepare)
        self.assertIn("'-x'", prepare)
        self.assertIn("$chatServerPath", prepare)
        self.assertIn("$chatProcDumpWatcher", prepare)
'@
$testText = $testText.Replace('        self.assertIn("[string]$chatServer.Id", prepare)', $launchTestAssertions.TrimEnd())
$testText = $testText.Replace('2026-12-03-qwen-wer-crash-diagnostics-v9.6', $newRevision).Replace('2026-12-03-qwen-procdump-crash-capture-v9.7', $newRevision).Replace('2026-12-04-qwen-procdump-pid-attach-v9.8', $newRevision).Replace('GMP_PROCDUMP_WATCHER_START_V1', 'GMP_PROCDUMP_LAUNCH_V1').Replace('GMP_PROCDUMP_PID_ATTACH_V1', 'GMP_PROCDUMP_LAUNCH_V1').Replace("'-w', 'llama-server'", "'-x'").Replace('[string]$chatServer.Id', "'-x'")
if (-not $testText.Contains('GMP_PROCDUMP_DIAGNOSTICS_V1')) {
    $procdumpTestAnchor = '        self.assertIn("GMP_WER_EVENT_DIAGNOSTICS_V1", prepare)'
    $procdumpTestAssertions = @'
        self.assertIn("GMP_PROCDUMP_DIAGNOSTICS_V1", prepare)
        self.assertIn("GMP_PROCDUMP_WATCHER_START_V1", prepare)
        self.assertIn("GMP_PROCDUMP_REPORT_V1", prepare)
        self.assertIn("download.sysinternals.com/files/Procdump.zip", prepare)
        self.assertIn("Get-AuthenticodeSignature", prepare)
'@
    if (-not $testText.Contains($procdumpTestAnchor)) { throw 'Could not locate WER test assertions to extend with ProcDump coverage.' }
    $testText = $testText.Replace($procdumpTestAnchor, $procdumpTestAnchor + [Environment]::NewLine + $procdumpTestAssertions.TrimEnd())
    Set-Content -LiteralPath $testPath -Value $testText -Encoding UTF8
    $testText = Get-Content -LiteralPath $testPath -Raw
}
if (-not $testText.Contains($newRevision) -or -not $testText.Contains('GMP_PROCDUMP_LAUNCH_V1') -or -not $testText.Contains("'-e', '1', '-f', 'C0000409'") -or -not $testText.Contains("'-x'")) {
    throw 'Source ZIP regression tests were not advanced to v9.9 ProcDump debugger-launch capture.'
}
if (-not $testText.Contains($expectedChatAssertion) -or -not $testText.Contains($expectedEmbeddingAssertion) -or
    -not $testText.Contains('GMP_WER_DIAGNOSTICS_V1') -or -not $testText.Contains('GMP_WER_EVENT_DIAGNOSTICS_V1')) {
    throw 'Build-pipeline regression tests do not verify Qwen/E5 argument separation and Windows crash diagnostics.'
}

# Keep the regenerated source archive self-contained and aligned with the live workflow.
$repoRoot = Split-Path -Parent $PSScriptRoot
$workflowSource = Join-Path $repoRoot '.github/workflows/build.yml'
$workflowTarget = Join-Path $SourceRoot '.github/workflows/build.yml'
if (Test-Path -LiteralPath $workflowSource -PathType Leaf) {
    $workflowTargetDirectory = Split-Path -Parent $workflowTarget
    New-Item -ItemType Directory -Force -Path $workflowTargetDirectory | Out-Null
    Copy-Item -LiteralPath $workflowSource -Destination $workflowTarget -Force
} else {
    throw "Live workflow file is missing: $workflowSource"
}
$patchTarget = Join-Path $SourceRoot 'scripts/patch-crispembed-smoke.ps1'
if ([IO.Path]::GetFullPath($PSCommandPath) -ne [IO.Path]::GetFullPath($patchTarget)) {
    Copy-Item -LiteralPath $PSCommandPath -Destination $patchTarget -Force
}
Write-Host 'Applied CrispEmbed API, Qwen dump diagnostics, and verified shared-CRT fix v11.1; synchronized embedded workflow.' -ForegroundColor Green

$exitCheckNew = @'
            $chatServer.WaitForExit(0) | Out-Null
            $chatServer.Refresh()
            $chatExitText = 'unavailable from process wrapper'
            try {
                $chatExitCandidate = $chatServer.ExitCode
                if ($null -ne $chatExitCandidate -and -not [string]::IsNullOrWhiteSpace([string]$chatExitCandidate)) { $chatExitText = [string]$chatExitCandidate }
            } catch { }
            throw ("Local chat server exited during startup (exit=" + $chatExitText + ")." + [Environment]::NewLine + (Get-ChatStartupDiagnostics))
'@
if ($text -match $exitCheckPattern) {
    $text = [regex]::Replace($text, $exitCheckPattern, [System.Text.RegularExpressions.MatchEvaluator]{ param($m) $exitCheckNew.TrimEnd() }, 1)
}

# Keep the source ZIP's regression test aligned with the Qwen-only startup flags.
# The E5 embedding server must remain free of llama.cpp chat-server options.
$testPath = Join-Path $SourceRoot 'tests_build_pipeline.py'
if (-not (Test-Path -LiteralPath $testPath -PathType Leaf)) {
    throw "Build-pipeline regression test file is missing from source ZIP: $testPath"
}
$testText = Get-Content -LiteralPath $testPath -Raw
$singleQuote = [string][char]39
$oldTestAssertion = '        self.assertNotIn("' + $singleQuote + '--load-mode' + $singleQuote + ', ' + $singleQuote + 'none' + $singleQuote + '", prepare)'
$expectedChatAssertion = 'self.assertIn("' + $singleQuote + '--load-mode' + $singleQuote + ', ' + $singleQuote + 'none' + $singleQuote + '", chat_args)'
$expectedEmbeddingAssertion = 'self.assertNotIn("' + $singleQuote + '--load-mode' + $singleQuote + ', ' + $singleQuote + 'none' + $singleQuote + '", embedding_smoke)'
if ($testText.Contains($oldTestAssertion)) {
    $newTestAssertions = @'
        self.assertNotIn("'--load-mode', 'none'", embedding_smoke)
        chat_args = prepare[prepare.index("$chatArgs = @("):prepare.index("$chatServer = $null")]
        self.assertIn("'--load-mode', 'none'", chat_args)
        self.assertIn("'--parallel', '1'", chat_args)
        self.assertIn("'-fit', 'off'", chat_args)
        self.assertIn("'-lv', '5'", chat_args)
'@
    $testText = $testText.Replace($oldTestAssertion, $newTestAssertions.TrimEnd())
    Set-Content -LiteralPath $testPath -Value $testText -Encoding utf8
}
$testText = Get-Content -LiteralPath $testPath -Raw
$oldWerTestAnchor = '        self.assertIn("Get-ChatStartupDiagnostics", workflow)'
$werTestAssertions = @'
        self.assertIn("Get-ChatStartupDiagnostics", workflow)
        self.assertIn("GMP_WER_DIAGNOSTICS_V1", prepare)
        self.assertIn("GMP_WER_EVENT_DIAGNOSTICS_V1", prepare)
        self.assertIn("GMP_PROCDUMP_DIAGNOSTICS_V1", prepare)
        self.assertIn("GMP_PROCDUMP_LAUNCH_V1", prepare)
        self.assertIn("GMP_PROCDUMP_REPORT_V1", prepare)
        self.assertIn("download.sysinternals.com/files/Procdump.zip", prepare)
        self.assertIn("'-e', '1', '-f', 'C0000409'", prepare)
        self.assertIn("GMP_PROCDUMP_LAUNCH_V1", prepare)
        self.assertIn("'-x'", prepare)
        self.assertIn("$chatServerPath", prepare)
        self.assertIn("$chatProcDumpWatcher", prepare)
        self.assertIn("Get-AuthenticodeSignature", prepare)
        self.assertIn("Get-WinEvent", prepare)
        self.assertIn("DumpType", prepare)
        self.assertIn("local-chat-crash-events.txt", prepare)
        self.assertIn("wer-dumps/*.dmp", workflow)
        self.assertIn("local-chat-crash-events.txt", workflow)
        self.assertIn("2026-12-04-qwen-procdump-launch-under-debugger-v9.9", workflow)
'@
if ($testText.Contains($oldWerTestAnchor) -and -not $testText.Contains('GMP_WER_EVENT_DIAGNOSTICS_V1')) {
    $testText = $testText.Replace($oldWerTestAnchor, $werTestAssertions.TrimEnd())
    Set-Content -LiteralPath $testPath -Value $testText -Encoding utf8
}
$testText = Get-Content -LiteralPath $testPath -Raw
$launchTestAssertions = @'
        self.assertIn("GMP_PROCDUMP_LAUNCH_V1", prepare)
        self.assertIn("'-x'", prepare)
        self.assertIn("$chatServerPath", prepare)
        self.assertIn("$chatProcDumpWatcher", prepare)
'@
$testText = $testText.Replace('        self.assertIn("[string]$chatServer.Id", prepare)', $launchTestAssertions.TrimEnd())
$testText = $testText.Replace('2026-12-03-qwen-wer-crash-diagnostics-v9.6', $newRevision).Replace('2026-12-03-qwen-procdump-crash-capture-v9.7', $newRevision).Replace('2026-12-04-qwen-procdump-pid-attach-v9.8', $newRevision).Replace('2026-12-04-qwen-procdump-launch-under-debugger-v9.9', $newRevision).Replace('GMP_PROCDUMP_WATCHER_START_V1', 'GMP_PROCDUMP_LAUNCH_V1').Replace('GMP_PROCDUMP_PID_ATTACH_V1', 'GMP_PROCDUMP_LAUNCH_V1').Replace("'-w', 'llama-server'", "'-x'").Replace('[string]$chatServer.Id', "'-x'")
if (-not $testText.Contains('GMP_PROCDUMP_DIAGNOSTICS_V1')) {
    $procdumpTestAnchor = '        self.assertIn("GMP_WER_EVENT_DIAGNOSTICS_V1", prepare)'
    $procdumpTestAssertions = @'
        self.assertIn("GMP_PROCDUMP_DIAGNOSTICS_V1", prepare)
        self.assertIn("GMP_PROCDUMP_WATCHER_START_V1", prepare)
        self.assertIn("GMP_PROCDUMP_REPORT_V1", prepare)
        self.assertIn("download.sysinternals.com/files/Procdump.zip", prepare)
        self.assertIn("Get-AuthenticodeSignature", prepare)
'@
    if (-not $testText.Contains($procdumpTestAnchor)) { throw 'Could not locate WER test assertions to extend with ProcDump coverage.' }
    $testText = $testText.Replace($procdumpTestAnchor, $procdumpTestAnchor + [Environment]::NewLine + $procdumpTestAssertions.TrimEnd())
    Set-Content -LiteralPath $testPath -Value $testText -Encoding UTF8
    $testText = Get-Content -LiteralPath $testPath -Raw
}

if (-not $testText.Contains('GMP_QWEN_DUMP_SUMMARY_V1')) {
    $launchAssertion = '        self.assertIn("GMP_PROCDUMP_LAUNCH_V1", prepare)'
    $extraAssertions = @'
        self.assertIn("GMP_QWEN_DUMP_SUMMARY_V1", prepare)
        self.assertIn("FAST_FAIL_INVALID_ARG", prepare)
        self.assertIn("CMAKE_CXX_FLAGS_RELEASE=/O2 /Zi", prepare)
        self.assertIn("llamaPdbFiles", prepare)
        self.assertIn("unavailable from process wrapper", prepare)
'@
    $assertionIndex = $testText.IndexOf($launchAssertion)
    if ($assertionIndex -lt 0) { throw 'Could not locate ProcDump launch assertions for v10.0 dump/symbol regression coverage.' }
    $insertAt = $assertionIndex + $launchAssertion.Length
    $testText = $testText.Insert($insertAt, [Environment]::NewLine + $extraAssertions.TrimEnd())
    Set-Content -LiteralPath $testPath -Value $testText -Encoding utf8
    $testText = Get-Content -LiteralPath $testPath -Raw
}

if (-not $testText.Contains($newRevision) -or -not $testText.Contains('GMP_PROCDUMP_LAUNCH_V1') -or -not $testText.Contains("'-e', '1', '-f', 'C0000409'") -or -not $testText.Contains("'-x'")) {
    throw 'Source ZIP regression tests were not advanced to v9.9 ProcDump debugger-launch capture.'
}
if (-not $testText.Contains($expectedChatAssertion) -or -not $testText.Contains($expectedEmbeddingAssertion) -or
    -not $testText.Contains('GMP_WER_DIAGNOSTICS_V1') -or -not $testText.Contains('GMP_WER_EVENT_DIAGNOSTICS_V1')) {
    throw 'Build-pipeline regression tests do not verify Qwen/E5 argument separation and Windows crash diagnostics.'
}

# Keep the regenerated source archive self-contained and aligned with the live workflow.
$repoRoot = Split-Path -Parent $PSScriptRoot
$workflowSource = Join-Path $repoRoot '.github/workflows/build.yml'
$workflowTarget = Join-Path $SourceRoot '.github/workflows/build.yml'
if (Test-Path -LiteralPath $workflowSource -PathType Leaf) {
    $workflowTargetDirectory = Split-Path -Parent $workflowTarget
    New-Item -ItemType Directory -Force -Path $workflowTargetDirectory | Out-Null
    Copy-Item -LiteralPath $workflowSource -Destination $workflowTarget -Force
} else {
    throw "Live workflow file is missing: $workflowSource"
}
$patchTarget = Join-Path $SourceRoot 'scripts/patch-crispembed-smoke.ps1'
if ([IO.Path]::GetFullPath($PSCommandPath) -ne [IO.Path]::GetFullPath($patchTarget)) {
    Copy-Item -LiteralPath $PSCommandPath -Destination $patchTarget -Force
}
Write-Host 'Applied CrispEmbed API, Qwen dump diagnostics, and verified shared-CRT fix v11.1; synchronized embedded workflow.' -ForegroundColor Green

$exitCheckNew = @'
            $chatServer.WaitForExit(0) | Out-Null
            $chatServer.Refresh()
            $chatExitText = 'unavailable from process wrapper'
            try {
                $chatExitCandidate = $chatServer.ExitCode
                if ($null -ne $chatExitCandidate -and -not [string]::IsNullOrWhiteSpace([string]$chatExitCandidate)) { $chatExitText = [string]$chatExitCandidate }
            } catch { }
            throw ("Local chat server exited during startup (exit=" + $chatExitText + ")." + [Environment]::NewLine + (Get-ChatStartupDiagnostics))
'@
if ($text -match $exitCheckPattern) { $text = [regex]::Replace($text, $exitCheckPattern, [System.Text.RegularExpressions.MatchEvaluator]{ param($m) $exitCheckNew.TrimEnd() }, 1) }

Set-Content -LiteralPath $scriptPath -Value $text -Encoding utf8
# GMP_QWEN_CRT_ABI_FIX_V11: use one shared MSVC dynamic CRT across llama.cpp DLLs.
# FAST_FAIL_INVALID_ARG (Parameter0=5) is consistent with an invalid CRT file descriptor
# when FILE* crosses ggml/llama DLL boundaries.
if (-not $text.Contains('# GMP_QWEN_CRT_ABI_FIX_V11')) {
    $text = '# GMP_QWEN_CRT_ABI_FIX_V11' + [Environment]::NewLine + $text
}
$staticCrtToken = "'-DCMAKE_MSVC_RUNTIME_LIBRARY=MultiThreaded'"
$dynamicCrtToken = "'-DCMAKE_MSVC_RUNTIME_LIBRARY:STRING=MultiThreadedDLL'"
if ($text.Contains($staticCrtToken)) {
    $text = $text.Replace($staticCrtToken, $dynamicCrtToken)
} elseif (-not $text.Contains($dynamicCrtToken)) {
    throw 'Could not find the llama.cpp MSVC runtime CMake argument; refusing an unverified CRT patch.'
}
$text = $text.Replace("'-DCMAKE_BUILD_TYPE=Release', '-DCMAKE_C_FLAGS_RELEASE=/O2 /Zi'",
    "'-DCMAKE_BUILD_TYPE=Release', '-DCMAKE_EXPORT_COMPILE_COMMANDS=ON', '-DCMAKE_C_FLAGS_RELEASE=/O2 /Zi /MD'")
$text = $text.Replace("'-DCMAKE_CXX_FLAGS_RELEASE=/O2 /Zi'", "'-DCMAKE_CXX_FLAGS_RELEASE=/O2 /Zi /MD'")
$text = $text.Replace('msvc-x64-cpu-release-pdb-server-staticcrt-ui-off-v3', 'msvc-x64-cpu-release-pdb-server-dynamiccrt-ui-off-v5')
$cmakeBuildAnchor = "    Invoke-Native 'cmake' @('--build', `$llamaBuild, '--config', 'Release', '--target', 'llama-server', '--parallel', '1', '--verbose')"
if (-not $text.Contains($cmakeBuildAnchor)) { throw 'Could not locate llama.cpp build command for CRT verification.' }
$crtVerifyLines = @(
'    # GMP_QWEN_CRT_RUNTIME_VERIFY_V11',
'    $cmakeCacheText = Get-Content -LiteralPath (Join-Path $llamaBuild ''CMakeCache.txt'') -Raw',
'    if (-not $cmakeCacheText.Contains(''CMAKE_MSVC_RUNTIME_LIBRARY:STRING=MultiThreadedDLL'')) {',
'        throw ''CMake cache does not contain the explicitly typed MultiThreadedDLL runtime setting.''',
'    }',
'    $compileCommandsPath = Join-Path $llamaBuild ''compile_commands.json''',
'    if (-not (Test-Path -LiteralPath $compileCommandsPath -PathType Leaf)) { throw ''compile_commands.json is missing; cannot verify compiler CRT flags.'' }',
'    $compileCommandsText = Get-Content -LiteralPath $compileCommandsPath -Raw',
'    if ($compileCommandsText -notmatch ''(?i)(^|[\s"])/MD([\s"]|$)'' -or $compileCommandsText -match ''(?i)(^|[\s"])/MTd?([\s"]|$)'') {',
'        throw ''MSVC compile commands do not consistently use /MD; refusing a mixed-CRT llama runtime.''',
'    }',
'    Write-Host ''Verified typed CMake CRT cache and /MD compiler flags.'' -ForegroundColor Green'
)
$crtVerify = $crtVerifyLines -join [Environment]::NewLine
if (-not $text.Contains('# GMP_QWEN_CRT_RUNTIME_VERIFY_V11')) {
    $text = $text.Replace($cmakeBuildAnchor, $crtVerify + [Environment]::NewLine + $cmakeBuildAnchor)
}
if (-not $text.Contains('CMAKE_MSVC_RUNTIME_LIBRARY:STRING=MultiThreadedDLL') -or -not $text.Contains('CMAKE_CXX_FLAGS_RELEASE=/O2 /Zi /MD') -or -not $text.Contains('CMAKE_C_FLAGS_RELEASE=/O2 /Zi /MD') -or -not $text.Contains('dynamiccrt-ui-off-v5')) {
    throw 'Shared-CRT patch did not update the embedded runtime script and cache signature.'
}
if (-not $text.Contains('# GMP_QWEN_NO_THINK_V12')) {
    $text = $text.Replace("@{ role = 'user'; content = 'اكتب كلمة اختبار.' }", "@{ role = 'user'; content = 'اكتب كلمة اختبار. /no_think' }")
    if (-not $text.Contains('/no_think')) { throw 'Qwen3 smoke prompt was not switched to non-thinking response mode.' }
    $text = $text.Replace('max_tokens = 32', 'max_tokens = 96')
    $text = $text.Replace('    $chatBody = @{', '    # GMP_QWEN_NO_THINK_V12' + [Environment]::NewLine + '    $chatBody = @{')
}
if (-not $text.Contains('/no_think') -or -not $text.Contains('max_tokens = 96')) { throw 'Qwen3 non-thinking smoke prompt or generation budget is missing.' }
Set-Content -LiteralPath $scriptPath -Value $text -Encoding utf8


# Keep the source ZIP's regression test aligned with the Qwen-only startup flags.
# The E5 embedding server must remain free of llama.cpp chat-server options.
$testPath = Join-Path $SourceRoot 'tests_build_pipeline.py'
if (-not (Test-Path -LiteralPath $testPath -PathType Leaf)) {
    throw "Build-pipeline regression test file is missing from source ZIP: $testPath"
}
$testText = Get-Content -LiteralPath $testPath -Raw
$singleQuote = [string][char]39
$oldTestAssertion = '        self.assertNotIn("' + $singleQuote + '--load-mode' + $singleQuote + ', ' + $singleQuote + 'none' + $singleQuote + '", prepare)'
$expectedChatAssertion = 'self.assertIn("' + $singleQuote + '--load-mode' + $singleQuote + ', ' + $singleQuote + 'none' + $singleQuote + '", chat_args)'
$expectedEmbeddingAssertion = 'self.assertNotIn("' + $singleQuote + '--load-mode' + $singleQuote + ', ' + $singleQuote + 'none' + $singleQuote + '", embedding_smoke)'
if ($testText.Contains($oldTestAssertion)) {
    $newTestAssertions = @'
        self.assertNotIn("'--load-mode', 'none'", embedding_smoke)
        chat_args = prepare[prepare.index("$chatArgs = @("):prepare.index("$chatServer = $null")]
        self.assertIn("'--load-mode', 'none'", chat_args)
        self.assertIn("'--parallel', '1'", chat_args)
        self.assertIn("'-fit', 'off'", chat_args)
        self.assertIn("'-lv', '5'", chat_args)
'@
    $testText = $testText.Replace($oldTestAssertion, $newTestAssertions.TrimEnd())
    Set-Content -LiteralPath $testPath -Value $testText -Encoding utf8
}
$testText = Get-Content -LiteralPath $testPath -Raw
$oldWerTestAnchor = '        self.assertIn("Get-ChatStartupDiagnostics", workflow)'
$werTestAssertions = @'
        self.assertIn("Get-ChatStartupDiagnostics", workflow)
        self.assertIn("GMP_WER_DIAGNOSTICS_V1", prepare)
        self.assertIn("GMP_WER_EVENT_DIAGNOSTICS_V1", prepare)
        self.assertIn("GMP_PROCDUMP_DIAGNOSTICS_V1", prepare)
        self.assertIn("GMP_PROCDUMP_LAUNCH_V1", prepare)
        self.assertIn("GMP_PROCDUMP_REPORT_V1", prepare)
        self.assertIn("download.sysinternals.com/files/Procdump.zip", prepare)
        self.assertIn("'-e', '1', '-f', 'C0000409'", prepare)
        self.assertIn("GMP_PROCDUMP_LAUNCH_V1", prepare)
        self.assertIn("'-x'", prepare)
        self.assertIn("$chatServerPath", prepare)
        self.assertIn("$chatProcDumpWatcher", prepare)
        self.assertIn("Get-AuthenticodeSignature", prepare)
        self.assertIn("Get-WinEvent", prepare)
        self.assertIn("DumpType", prepare)
        self.assertIn("local-chat-crash-events.txt", prepare)
        self.assertIn("wer-dumps/*.dmp", workflow)
        self.assertIn("local-chat-crash-events.txt", workflow)
        self.assertIn("2026-12-04-qwen-procdump-launch-under-debugger-v9.9", workflow)
'@
if ($testText.Contains($oldWerTestAnchor) -and -not $testText.Contains('GMP_WER_EVENT_DIAGNOSTICS_V1')) {
    $testText = $testText.Replace($oldWerTestAnchor, $werTestAssertions.TrimEnd())
    Set-Content -LiteralPath $testPath -Value $testText -Encoding utf8
}
$testText = Get-Content -LiteralPath $testPath -Raw
$launchTestAssertions = @'
        self.assertIn("GMP_PROCDUMP_LAUNCH_V1", prepare)
        self.assertIn("'-x'", prepare)
        self.assertIn("$chatServerPath", prepare)
        self.assertIn("$chatProcDumpWatcher", prepare)
'@
$testText = $testText.Replace('        self.assertIn("[string]$chatServer.Id", prepare)', $launchTestAssertions.TrimEnd())
$testText = $testText.Replace('2026-12-03-qwen-wer-crash-diagnostics-v9.6', $newRevision).Replace('2026-12-03-qwen-procdump-crash-capture-v9.7', $newRevision).Replace('2026-12-04-qwen-procdump-pid-attach-v9.8', $newRevision).Replace('GMP_PROCDUMP_WATCHER_START_V1', 'GMP_PROCDUMP_LAUNCH_V1').Replace('GMP_PROCDUMP_PID_ATTACH_V1', 'GMP_PROCDUMP_LAUNCH_V1').Replace("'-w', 'llama-server'", "'-x'").Replace('[string]$chatServer.Id', "'-x'")
if (-not $testText.Contains('GMP_PROCDUMP_DIAGNOSTICS_V1')) {
    $procdumpTestAnchor = '        self.assertIn("GMP_WER_EVENT_DIAGNOSTICS_V1", prepare)'
    $procdumpTestAssertions = @'
        self.assertIn("GMP_PROCDUMP_DIAGNOSTICS_V1", prepare)
        self.assertIn("GMP_PROCDUMP_WATCHER_START_V1", prepare)
        self.assertIn("GMP_PROCDUMP_REPORT_V1", prepare)
        self.assertIn("download.sysinternals.com/files/Procdump.zip", prepare)
        self.assertIn("Get-AuthenticodeSignature", prepare)
'@
    if (-not $testText.Contains($procdumpTestAnchor)) { throw 'Could not locate WER test assertions to extend with ProcDump coverage.' }
    $testText = $testText.Replace($procdumpTestAnchor, $procdumpTestAnchor + [Environment]::NewLine + $procdumpTestAssertions.TrimEnd())
    Set-Content -LiteralPath $testPath -Value $testText -Encoding UTF8
    $testText = Get-Content -LiteralPath $testPath -Raw
}
if (-not $testText.Contains($newRevision) -or -not $testText.Contains('GMP_PROCDUMP_LAUNCH_V1') -or -not $testText.Contains("'-e', '1', '-f', 'C0000409'") -or -not $testText.Contains("'-x'")) {
    throw 'Source ZIP regression tests were not advanced to v9.9 ProcDump debugger-launch capture.'
}
if (-not $testText.Contains($expectedChatAssertion) -or -not $testText.Contains($expectedEmbeddingAssertion) -or
    -not $testText.Contains('GMP_WER_DIAGNOSTICS_V1') -or -not $testText.Contains('GMP_WER_EVENT_DIAGNOSTICS_V1')) {
    throw 'Build-pipeline regression tests do not verify Qwen/E5 argument separation and Windows crash diagnostics.'
}


if (-not $testText.Contains($newRevision)) {
    $testText = $testText.Replace('2026-12-04-qwen-fastfail-dump-symbols-v10.0', $newRevision).Replace('2026-12-04-qwen-shared-crt-file-handle-fix-v11.0', $newRevision)
}
if (-not $testText.Contains('GMP_QWEN_CRT_ABI_FIX_V11')) {
    $crtRegressionAssertions = @(
        '        self.assertIn("GMP_QWEN_CRT_ABI_FIX_V11", prepare)',
        '        self.assertIn("-DCMAKE_MSVC_RUNTIME_LIBRARY:STRING=MultiThreadedDLL", prepare)',
        '        self.assertIn("CMAKE_EXPORT_COMPILE_COMMANDS=ON", prepare)',
        '        self.assertIn("CMAKE_CXX_FLAGS_RELEASE=/O2 /Zi /MD", prepare)',
        '        self.assertIn("CMAKE_C_FLAGS_RELEASE=/O2 /Zi /MD", prepare)',
        '        self.assertIn("CMAKE_MSVC_RUNTIME_LIBRARY:STRING=MultiThreadedDLL", prepare)
        self.assertIn("cmakeCacheText.Contains", prepare)',
        '        self.assertIn("GMP_QWEN_CRT_RUNTIME_VERIFY_V11", prepare)',
        '        self.assertIn("compile_commands.json", prepare)',
        '        self.assertIn("dynamiccrt-ui-off-v5", prepare)'
    )
    $crtTestAnchor = '        self.assertIn("GMP_QWEN_DUMP_SUMMARY_V1", prepare)'
    if (-not $testText.Contains($crtTestAnchor)) { throw 'Could not locate Qwen dump assertions for CRT regression tests.' }
    $testText = $testText.Replace($crtTestAnchor, $crtTestAnchor + [Environment]::NewLine + ($crtRegressionAssertions -join [Environment]::NewLine))
    Set-Content -LiteralPath $testPath -Value $testText -Encoding UTF8
    $testText = Get-Content -LiteralPath $testPath -Raw
}
if (-not $testText.Contains($newRevision) -or -not $testText.Contains('GMP_QWEN_CRT_ABI_FIX_V11')) { throw 'Source ZIP regression tests do not contain the v11.1 shared-CRT assertions.' }

# Keep the regenerated source archive self-contained and aligned with the live workflow.
$repoRoot = Split-Path -Parent $PSScriptRoot
$workflowSource = Join-Path $repoRoot '.github/workflows/build.yml'
$workflowTarget = Join-Path $SourceRoot '.github/workflows/build.yml'
if (Test-Path -LiteralPath $workflowSource -PathType Leaf) {
    $workflowTargetDirectory = Split-Path -Parent $workflowTarget
    New-Item -ItemType Directory -Force -Path $workflowTargetDirectory | Out-Null
    Copy-Item -LiteralPath $workflowSource -Destination $workflowTarget -Force
} else {
    throw "Live workflow file is missing: $workflowSource"
}
# GMP_QWEN_NO_THINK_V12: Qwen3 must return user-facing text in message.content.
$smartServicePath = Join-Path $SourceRoot 'GMP.Data/Services/SmartSpecificationService.cs'
if (-not (Test-Path -LiteralPath $smartServicePath -PathType Leaf)) { throw "Smart specification service is missing: $smartServicePath" }
$smartServiceText = Get-Content -LiteralPath $smartServicePath -Raw
$smartUserOld = 'var user = $"نوع الصفقة: {dealType}\nالإجراء: {procedureType}\nعنوان المادة: {heading}\nالنص الحالي:\n{currentText}\nالتعديل المطلوب:\n{requestedChange}\nمقتطفات قانونية موثقة متاحة:\n{trustedContext}";'
$smartUserNew = 'var user = $"نوع الصفقة: {dealType}\nالإجراء: {procedureType}\nعنوان المادة: {heading}\nالنص الحالي:\n{currentText}\nالتعديل المطلوب:\n{requestedChange}\nمقتطفات قانونية موثقة متاحة:\n{trustedContext}\n/no_think";'
if ($smartServiceText.Contains($smartUserOld)) { $smartServiceText = $smartServiceText.Replace($smartUserOld, $smartUserNew) }
if (-not $smartServiceText.Contains('/no_think')) { throw 'Smart specification prompt does not disable Qwen3 thinking mode.' }
Set-Content -LiteralPath $smartServicePath -Value $smartServiceText -Encoding utf8

$smartTestsPath = Join-Path $SourceRoot 'tests_smart_specification_engine.py'
if (-not (Test-Path -LiteralPath $smartTestsPath -PathType Leaf)) { throw "Smart specification tests are missing: $smartTestsPath" }
$smartTestsText = Get-Content -LiteralPath $smartTestsPath -Raw
if (-not $smartTestsText.Contains('/no_think')) {
    $smartTestsText = $smartTestsText.Replace("        self.assertIn('parsed.IsLoopback', self.service)", "        self.assertIn('parsed.IsLoopback', self.service)" + [Environment]::NewLine + "        self.assertIn('/no_think', self.service)")
    Set-Content -LiteralPath $smartTestsPath -Value $smartTestsText -Encoding utf8
}
$chatTestsPath = Join-Path $SourceRoot 'tests_chat_runtime_packaging.py'
if (-not (Test-Path -LiteralPath $chatTestsPath -PathType Leaf)) { throw "Chat runtime tests are missing: $chatTestsPath" }
$chatTestsText = Get-Content -LiteralPath $chatTestsPath -Raw
if (-not $chatTestsText.Contains('/no_think')) {
    $chatTestsText = $chatTestsText.Replace('            "choices[0].message.content",', '            "choices[0].message.content",' + [Environment]::NewLine + '            "/no_think",')
    Set-Content -LiteralPath $chatTestsPath -Value $chatTestsText -Encoding utf8
}
$testText = Get-Content -LiteralPath $testPath -Raw
if (-not $testText.Contains('GMP_QWEN_NO_THINK_V12')) {
    $noThinkAssertions = @'
        self.assertIn("GMP_QWEN_NO_THINK_V12", prepare)
        self.assertIn("/no_think", prepare)
        smart_service = (ROOT / "GMP.Data" / "Services" / "SmartSpecificationService.cs").read_text(encoding="utf-8-sig")
        self.assertIn("/no_think", smart_service)
'@
    $noThinkAnchor = '        self.assertIn("dynamiccrt-ui-off-v5", prepare)'
    if (-not $testText.Contains($noThinkAnchor)) { throw 'Could not locate shared-CRT source assertions for Qwen no-think regression tests.' }
    $testText = $testText.Replace($noThinkAnchor, $noThinkAnchor + [Environment]::NewLine + $noThinkAssertions.TrimEnd())
    Set-Content -LiteralPath $testPath -Value $testText -Encoding utf8
}

$patchTarget = Join-Path $SourceRoot 'scripts/patch-crispembed-smoke.ps1'
if ([IO.Path]::GetFullPath($PSCommandPath) -ne [IO.Path]::GetFullPath($patchTarget)) {
    Copy-Item -LiteralPath $PSCommandPath -Destination $patchTarget -Force
}
Write-Host 'Applied CrispEmbed API, Qwen dump diagnostics, and verified shared-CRT fix v11.1; synchronized embedded workflow.' -ForegroundColor Green
)
    if (-not $manifestCloseMatch.Success) { throw 'Runtime provenance manifest closing brace was not found at the hashtable indentation.' }
    $manifestClose = $manifestStart + $manifestCloseMatch.Index
    $manifestBody = $prepareRuntimeText.Substring($manifestStart, $manifestClose - $manifestStart)
    $embeddingKeyPattern = '(?m)^(?<indent>[ \t]*)embeddingRuntime[ \t]*=[ \t]*[^\r\n]+$'
    $embeddingKeyMatches = [regex]::Matches($manifestBody, $embeddingKeyPattern)
    if ($embeddingKeyMatches.Count -gt 1) { throw "Runtime manifest has $($embeddingKeyMatches.Count) embeddingRuntime keys before preservation; expected at most one." }
    if ($embeddingKeyMatches.Count -eq 1) {
        $manifestBody = [regex]::Replace($manifestBody, $embeddingKeyPattern, { param($m) $m.Groups['indent'].Value + 'embeddingRuntime = $contractManifest.embeddingRuntime' }, 1)
    } else {
        $manifestBody = $manifestBody.TrimEnd() + [Environment]::NewLine + '    embeddingRuntime = $contractManifest.embeddingRuntime'
    }
    $prepareRuntimeText = $prepareRuntimeText.Substring(0, $manifestStart) + $manifestBody + $prepareRuntimeText.Substring($manifestClose)
    Set-Content -LiteralPath $prepareRuntimePath -Value $prepareRuntimeText -Encoding utf8
}
$prepareRuntimeText = Get-Content -LiteralPath $prepareRuntimePath -Raw
foreach ($requiredManifestField in @('GMP_RUNTIME_MANIFEST_CONTRACT_V1','networkPolicy = $contractManifest.networkPolicy','components = $contractManifest.components','chatStartup = $contractManifest.chatStartup','embeddingRuntime = $contractManifest.embeddingRuntime')) {
    if (-not $prepareRuntimeText.Contains($requiredManifestField)) { throw "Runtime manifest contract preservation patch is incomplete: $requiredManifestField" }
}

$patchTarget = Join-Path $SourceRoot 'scripts/patch-crispembed-smoke.ps1'
if ([IO.Path]::GetFullPath($PSCommandPath) -ne [IO.Path]::GetFullPath($patchTarget)) {
    Copy-Item -LiteralPath $PSCommandPath -Destination $patchTarget -Force
}
Write-Host 'Applied Qwen no-think and runtime-manifest contract preservation v12.1; synchronized embedded workflow.' -ForegroundColor Green

$exitCheckNew = @'
            $chatServer.WaitForExit(0) | Out-Null
            $chatServer.Refresh()
            $chatExitText = 'unavailable from process wrapper'
            try {
                $chatExitCandidate = $chatServer.ExitCode
                if ($null -ne $chatExitCandidate -and -not [string]::IsNullOrWhiteSpace([string]$chatExitCandidate)) { $chatExitText = [string]$chatExitCandidate }
            } catch { }
            throw ("Local chat server exited during startup (exit=" + $chatExitText + ")." + [Environment]::NewLine + (Get-ChatStartupDiagnostics))
'@
if ($text -match $exitCheckPattern) { $text = [regex]::Replace($text, $exitCheckPattern, [System.Text.RegularExpressions.MatchEvaluator]{ param($m) $exitCheckNew.TrimEnd() }, 1) }

Set-Content -LiteralPath $scriptPath -Value $text -Encoding utf8

# Keep the source ZIP's regression test aligned with the Qwen-only startup flags.
# The E5 embedding server must remain free of llama.cpp chat-server options.
$testPath = Join-Path $SourceRoot 'tests_build_pipeline.py'
if (-not (Test-Path -LiteralPath $testPath -PathType Leaf)) {
    throw "Build-pipeline regression test file is missing from source ZIP: $testPath"
}
$testText = Get-Content -LiteralPath $testPath -Raw
$singleQuote = [string][char]39
$oldTestAssertion = '        self.assertNotIn("' + $singleQuote + '--load-mode' + $singleQuote + ', ' + $singleQuote + 'none' + $singleQuote + '", prepare)'
$expectedChatAssertion = 'self.assertIn("' + $singleQuote + '--load-mode' + $singleQuote + ', ' + $singleQuote + 'none' + $singleQuote + '", chat_args)'
$expectedEmbeddingAssertion = 'self.assertNotIn("' + $singleQuote + '--load-mode' + $singleQuote + ', ' + $singleQuote + 'none' + $singleQuote + '", embedding_smoke)'
if ($testText.Contains($oldTestAssertion)) {
    $newTestAssertions = @'
        self.assertNotIn("'--load-mode', 'none'", embedding_smoke)
        chat_args = prepare[prepare.index("$chatArgs = @("):prepare.index("$chatServer = $null")]
        self.assertIn("'--load-mode', 'none'", chat_args)
        self.assertIn("'--parallel', '1'", chat_args)
        self.assertIn("'-fit', 'off'", chat_args)
        self.assertIn("'-lv', '5'", chat_args)
'@
    $testText = $testText.Replace($oldTestAssertion, $newTestAssertions.TrimEnd())
    Set-Content -LiteralPath $testPath -Value $testText -Encoding utf8
}
$testText = Get-Content -LiteralPath $testPath -Raw
$oldWerTestAnchor = '        self.assertIn("Get-ChatStartupDiagnostics", workflow)'
$werTestAssertions = @'
        self.assertIn("Get-ChatStartupDiagnostics", workflow)
        self.assertIn("GMP_WER_DIAGNOSTICS_V1", prepare)
        self.assertIn("GMP_WER_EVENT_DIAGNOSTICS_V1", prepare)
        self.assertIn("GMP_PROCDUMP_DIAGNOSTICS_V1", prepare)
        self.assertIn("GMP_PROCDUMP_LAUNCH_V1", prepare)
        self.assertIn("GMP_PROCDUMP_REPORT_V1", prepare)
        self.assertIn("download.sysinternals.com/files/Procdump.zip", prepare)
        self.assertIn("'-e', '1', '-f', 'C0000409'", prepare)
        self.assertIn("GMP_PROCDUMP_LAUNCH_V1", prepare)
        self.assertIn("'-x'", prepare)
        self.assertIn("$chatServerPath", prepare)
        self.assertIn("$chatProcDumpWatcher", prepare)
        self.assertIn("Get-AuthenticodeSignature", prepare)
        self.assertIn("Get-WinEvent", prepare)
        self.assertIn("DumpType", prepare)
        self.assertIn("local-chat-crash-events.txt", prepare)
        self.assertIn("wer-dumps/*.dmp", workflow)
        self.assertIn("local-chat-crash-events.txt", workflow)
        self.assertIn("2026-12-04-qwen-procdump-launch-under-debugger-v9.9", workflow)
'@
if ($testText.Contains($oldWerTestAnchor) -and -not $testText.Contains('GMP_WER_EVENT_DIAGNOSTICS_V1')) {
    $testText = $testText.Replace($oldWerTestAnchor, $werTestAssertions.TrimEnd())
    Set-Content -LiteralPath $testPath -Value $testText -Encoding utf8
}
$testText = Get-Content -LiteralPath $testPath -Raw
$launchTestAssertions = @'
        self.assertIn("GMP_PROCDUMP_LAUNCH_V1", prepare)
        self.assertIn("'-x'", prepare)
        self.assertIn("$chatServerPath", prepare)
        self.assertIn("$chatProcDumpWatcher", prepare)
'@
$testText = $testText.Replace('        self.assertIn("[string]$chatServer.Id", prepare)', $launchTestAssertions.TrimEnd())
$testText = $testText.Replace('2026-12-03-qwen-wer-crash-diagnostics-v9.6', $newRevision).Replace('2026-12-03-qwen-procdump-crash-capture-v9.7', $newRevision).Replace('2026-12-04-qwen-procdump-pid-attach-v9.8', $newRevision).Replace('GMP_PROCDUMP_WATCHER_START_V1', 'GMP_PROCDUMP_LAUNCH_V1').Replace('GMP_PROCDUMP_PID_ATTACH_V1', 'GMP_PROCDUMP_LAUNCH_V1').Replace("'-w', 'llama-server'", "'-x'").Replace('[string]$chatServer.Id', "'-x'")
if (-not $testText.Contains('GMP_PROCDUMP_DIAGNOSTICS_V1')) {
    $procdumpTestAnchor = '        self.assertIn("GMP_WER_EVENT_DIAGNOSTICS_V1", prepare)'
    $procdumpTestAssertions = @'
        self.assertIn("GMP_PROCDUMP_DIAGNOSTICS_V1", prepare)
        self.assertIn("GMP_PROCDUMP_WATCHER_START_V1", prepare)
        self.assertIn("GMP_PROCDUMP_REPORT_V1", prepare)
        self.assertIn("download.sysinternals.com/files/Procdump.zip", prepare)
        self.assertIn("Get-AuthenticodeSignature", prepare)
'@
    if (-not $testText.Contains($procdumpTestAnchor)) { throw 'Could not locate WER test assertions to extend with ProcDump coverage.' }
    $testText = $testText.Replace($procdumpTestAnchor, $procdumpTestAnchor + [Environment]::NewLine + $procdumpTestAssertions.TrimEnd())
    Set-Content -LiteralPath $testPath -Value $testText -Encoding UTF8
    $testText = Get-Content -LiteralPath $testPath -Raw
}
if (-not $testText.Contains($newRevision) -or -not $testText.Contains('GMP_PROCDUMP_LAUNCH_V1') -or -not $testText.Contains("'-e', '1', '-f', 'C0000409'") -or -not $testText.Contains("'-x'")) {
    throw 'Source ZIP regression tests were not advanced to v9.9 ProcDump debugger-launch capture.'
}
if (-not $testText.Contains($expectedChatAssertion) -or -not $testText.Contains($expectedEmbeddingAssertion) -or
    -not $testText.Contains('GMP_WER_DIAGNOSTICS_V1') -or -not $testText.Contains('GMP_WER_EVENT_DIAGNOSTICS_V1')) {
    throw 'Build-pipeline regression tests do not verify Qwen/E5 argument separation and Windows crash diagnostics.'
}

# Keep the regenerated source archive self-contained and aligned with the live workflow.
$repoRoot = Split-Path -Parent $PSScriptRoot
$workflowSource = Join-Path $repoRoot '.github/workflows/build.yml'
$workflowTarget = Join-Path $SourceRoot '.github/workflows/build.yml'
if (Test-Path -LiteralPath $workflowSource -PathType Leaf) {
    $workflowTargetDirectory = Split-Path -Parent $workflowTarget
    New-Item -ItemType Directory -Force -Path $workflowTargetDirectory | Out-Null
    Copy-Item -LiteralPath $workflowSource -Destination $workflowTarget -Force
} else {
    throw "Live workflow file is missing: $workflowSource"
}
$patchTarget = Join-Path $SourceRoot 'scripts/patch-crispembed-smoke.ps1'
if ([IO.Path]::GetFullPath($PSCommandPath) -ne [IO.Path]::GetFullPath($patchTarget)) {
    Copy-Item -LiteralPath $PSCommandPath -Destination $patchTarget -Force
}
Write-Host 'Applied CrispEmbed API, Qwen dump diagnostics, and verified shared-CRT fix v11.1; synchronized embedded workflow.' -ForegroundColor Green

$exitCheckNew = @'
            $chatServer.WaitForExit(0) | Out-Null
            $chatServer.Refresh()
            $chatExitText = 'unavailable from process wrapper'
            try {
                $chatExitCandidate = $chatServer.ExitCode
                if ($null -ne $chatExitCandidate -and -not [string]::IsNullOrWhiteSpace([string]$chatExitCandidate)) { $chatExitText = [string]$chatExitCandidate }
            } catch { }
            throw ("Local chat server exited during startup (exit=" + $chatExitText + ")." + [Environment]::NewLine + (Get-ChatStartupDiagnostics))
'@
if ($text -match $exitCheckPattern) {
    $text = [regex]::Replace($text, $exitCheckPattern, [System.Text.RegularExpressions.MatchEvaluator]{ param($m) $exitCheckNew.TrimEnd() }, 1)
}

# Keep the source ZIP's regression test aligned with the Qwen-only startup flags.
# The E5 embedding server must remain free of llama.cpp chat-server options.
$testPath = Join-Path $SourceRoot 'tests_build_pipeline.py'
if (-not (Test-Path -LiteralPath $testPath -PathType Leaf)) {
    throw "Build-pipeline regression test file is missing from source ZIP: $testPath"
}
$testText = Get-Content -LiteralPath $testPath -Raw
$singleQuote = [string][char]39
$oldTestAssertion = '        self.assertNotIn("' + $singleQuote + '--load-mode' + $singleQuote + ', ' + $singleQuote + 'none' + $singleQuote + '", prepare)'
$expectedChatAssertion = 'self.assertIn("' + $singleQuote + '--load-mode' + $singleQuote + ', ' + $singleQuote + 'none' + $singleQuote + '", chat_args)'
$expectedEmbeddingAssertion = 'self.assertNotIn("' + $singleQuote + '--load-mode' + $singleQuote + ', ' + $singleQuote + 'none' + $singleQuote + '", embedding_smoke)'
if ($testText.Contains($oldTestAssertion)) {
    $newTestAssertions = @'
        self.assertNotIn("'--load-mode', 'none'", embedding_smoke)
        chat_args = prepare[prepare.index("$chatArgs = @("):prepare.index("$chatServer = $null")]
        self.assertIn("'--load-mode', 'none'", chat_args)
        self.assertIn("'--parallel', '1'", chat_args)
        self.assertIn("'-fit', 'off'", chat_args)
        self.assertIn("'-lv', '5'", chat_args)
'@
    $testText = $testText.Replace($oldTestAssertion, $newTestAssertions.TrimEnd())
    Set-Content -LiteralPath $testPath -Value $testText -Encoding utf8
}
$testText = Get-Content -LiteralPath $testPath -Raw
$oldWerTestAnchor = '        self.assertIn("Get-ChatStartupDiagnostics", workflow)'
$werTestAssertions = @'
        self.assertIn("Get-ChatStartupDiagnostics", workflow)
        self.assertIn("GMP_WER_DIAGNOSTICS_V1", prepare)
        self.assertIn("GMP_WER_EVENT_DIAGNOSTICS_V1", prepare)
        self.assertIn("GMP_PROCDUMP_DIAGNOSTICS_V1", prepare)
        self.assertIn("GMP_PROCDUMP_LAUNCH_V1", prepare)
        self.assertIn("GMP_PROCDUMP_REPORT_V1", prepare)
        self.assertIn("download.sysinternals.com/files/Procdump.zip", prepare)
        self.assertIn("'-e', '1', '-f', 'C0000409'", prepare)
        self.assertIn("GMP_PROCDUMP_LAUNCH_V1", prepare)
        self.assertIn("'-x'", prepare)
        self.assertIn("$chatServerPath", prepare)
        self.assertIn("$chatProcDumpWatcher", prepare)
        self.assertIn("Get-AuthenticodeSignature", prepare)
        self.assertIn("Get-WinEvent", prepare)
        self.assertIn("DumpType", prepare)
        self.assertIn("local-chat-crash-events.txt", prepare)
        self.assertIn("wer-dumps/*.dmp", workflow)
        self.assertIn("local-chat-crash-events.txt", workflow)
        self.assertIn("2026-12-04-qwen-procdump-launch-under-debugger-v9.9", workflow)
'@
if ($testText.Contains($oldWerTestAnchor) -and -not $testText.Contains('GMP_WER_EVENT_DIAGNOSTICS_V1')) {
    $testText = $testText.Replace($oldWerTestAnchor, $werTestAssertions.TrimEnd())
    Set-Content -LiteralPath $testPath -Value $testText -Encoding utf8
}
$testText = Get-Content -LiteralPath $testPath -Raw
$launchTestAssertions = @'
        self.assertIn("GMP_PROCDUMP_LAUNCH_V1", prepare)
        self.assertIn("'-x'", prepare)
        self.assertIn("$chatServerPath", prepare)
        self.assertIn("$chatProcDumpWatcher", prepare)
'@
$testText = $testText.Replace('        self.assertIn("[string]$chatServer.Id", prepare)', $launchTestAssertions.TrimEnd())
$testText = $testText.Replace('2026-12-03-qwen-wer-crash-diagnostics-v9.6', $newRevision).Replace('2026-12-03-qwen-procdump-crash-capture-v9.7', $newRevision).Replace('2026-12-04-qwen-procdump-pid-attach-v9.8', $newRevision).Replace('2026-12-04-qwen-procdump-launch-under-debugger-v9.9', $newRevision).Replace('GMP_PROCDUMP_WATCHER_START_V1', 'GMP_PROCDUMP_LAUNCH_V1').Replace('GMP_PROCDUMP_PID_ATTACH_V1', 'GMP_PROCDUMP_LAUNCH_V1').Replace("'-w', 'llama-server'", "'-x'").Replace('[string]$chatServer.Id', "'-x'")
if (-not $testText.Contains('GMP_PROCDUMP_DIAGNOSTICS_V1')) {
    $procdumpTestAnchor = '        self.assertIn("GMP_WER_EVENT_DIAGNOSTICS_V1", prepare)'
    $procdumpTestAssertions = @'
        self.assertIn("GMP_PROCDUMP_DIAGNOSTICS_V1", prepare)
        self.assertIn("GMP_PROCDUMP_WATCHER_START_V1", prepare)
        self.assertIn("GMP_PROCDUMP_REPORT_V1", prepare)
        self.assertIn("download.sysinternals.com/files/Procdump.zip", prepare)
        self.assertIn("Get-AuthenticodeSignature", prepare)
'@
    if (-not $testText.Contains($procdumpTestAnchor)) { throw 'Could not locate WER test assertions to extend with ProcDump coverage.' }
    $testText = $testText.Replace($procdumpTestAnchor, $procdumpTestAnchor + [Environment]::NewLine + $procdumpTestAssertions.TrimEnd())
    Set-Content -LiteralPath $testPath -Value $testText -Encoding UTF8
    $testText = Get-Content -LiteralPath $testPath -Raw
}

if (-not $testText.Contains('GMP_QWEN_DUMP_SUMMARY_V1')) {
    $launchAssertion = '        self.assertIn("GMP_PROCDUMP_LAUNCH_V1", prepare)'
    $extraAssertions = @'
        self.assertIn("GMP_QWEN_DUMP_SUMMARY_V1", prepare)
        self.assertIn("FAST_FAIL_INVALID_ARG", prepare)
        self.assertIn("CMAKE_CXX_FLAGS_RELEASE=/O2 /Zi", prepare)
        self.assertIn("llamaPdbFiles", prepare)
        self.assertIn("unavailable from process wrapper", prepare)
'@
    $assertionIndex = $testText.IndexOf($launchAssertion)
    if ($assertionIndex -lt 0) { throw 'Could not locate ProcDump launch assertions for v10.0 dump/symbol regression coverage.' }
    $insertAt = $assertionIndex + $launchAssertion.Length
    $testText = $testText.Insert($insertAt, [Environment]::NewLine + $extraAssertions.TrimEnd())
    Set-Content -LiteralPath $testPath -Value $testText -Encoding utf8
    $testText = Get-Content -LiteralPath $testPath -Raw
}

if (-not $testText.Contains($newRevision) -or -not $testText.Contains('GMP_PROCDUMP_LAUNCH_V1') -or -not $testText.Contains("'-e', '1', '-f', 'C0000409'") -or -not $testText.Contains("'-x'")) {
    throw 'Source ZIP regression tests were not advanced to v9.9 ProcDump debugger-launch capture.'
}
if (-not $testText.Contains($expectedChatAssertion) -or -not $testText.Contains($expectedEmbeddingAssertion) -or
    -not $testText.Contains('GMP_WER_DIAGNOSTICS_V1') -or -not $testText.Contains('GMP_WER_EVENT_DIAGNOSTICS_V1')) {
    throw 'Build-pipeline regression tests do not verify Qwen/E5 argument separation and Windows crash diagnostics.'
}

# Keep the regenerated source archive self-contained and aligned with the live workflow.
$repoRoot = Split-Path -Parent $PSScriptRoot
$workflowSource = Join-Path $repoRoot '.github/workflows/build.yml'
$workflowTarget = Join-Path $SourceRoot '.github/workflows/build.yml'
if (Test-Path -LiteralPath $workflowSource -PathType Leaf) {
    $workflowTargetDirectory = Split-Path -Parent $workflowTarget
    New-Item -ItemType Directory -Force -Path $workflowTargetDirectory | Out-Null
    Copy-Item -LiteralPath $workflowSource -Destination $workflowTarget -Force
} else {
    throw "Live workflow file is missing: $workflowSource"
}
$patchTarget = Join-Path $SourceRoot 'scripts/patch-crispembed-smoke.ps1'
if ([IO.Path]::GetFullPath($PSCommandPath) -ne [IO.Path]::GetFullPath($patchTarget)) {
    Copy-Item -LiteralPath $PSCommandPath -Destination $patchTarget -Force
}
Write-Host 'Applied CrispEmbed API, Qwen dump diagnostics, and verified shared-CRT fix v11.1; synchronized embedded workflow.' -ForegroundColor Green

$exitCheckNew = @'
            $chatServer.WaitForExit(0) | Out-Null
            $chatServer.Refresh()
            $chatExitText = 'unavailable from process wrapper'
            try {
                $chatExitCandidate = $chatServer.ExitCode
                if ($null -ne $chatExitCandidate -and -not [string]::IsNullOrWhiteSpace([string]$chatExitCandidate)) { $chatExitText = [string]$chatExitCandidate }
            } catch { }
            throw ("Local chat server exited during startup (exit=" + $chatExitText + ")." + [Environment]::NewLine + (Get-ChatStartupDiagnostics))
'@
if ($text -match $exitCheckPattern) { $text = [regex]::Replace($text, $exitCheckPattern, [System.Text.RegularExpressions.MatchEvaluator]{ param($m) $exitCheckNew.TrimEnd() }, 1) }

Set-Content -LiteralPath $scriptPath -Value $text -Encoding utf8
# GMP_QWEN_CRT_ABI_FIX_V11: use one shared MSVC dynamic CRT across llama.cpp DLLs.
# FAST_FAIL_INVALID_ARG (Parameter0=5) is consistent with an invalid CRT file descriptor
# when FILE* crosses ggml/llama DLL boundaries.
if (-not $text.Contains('# GMP_QWEN_CRT_ABI_FIX_V11')) {
    $text = '# GMP_QWEN_CRT_ABI_FIX_V11' + [Environment]::NewLine + $text
}
$staticCrtToken = "'-DCMAKE_MSVC_RUNTIME_LIBRARY=MultiThreaded'"
$dynamicCrtToken = "'-DCMAKE_MSVC_RUNTIME_LIBRARY:STRING=MultiThreadedDLL'"
if ($text.Contains($staticCrtToken)) {
    $text = $text.Replace($staticCrtToken, $dynamicCrtToken)
} elseif (-not $text.Contains($dynamicCrtToken)) {
    throw 'Could not find the llama.cpp MSVC runtime CMake argument; refusing an unverified CRT patch.'
}
$text = $text.Replace("'-DCMAKE_BUILD_TYPE=Release', '-DCMAKE_C_FLAGS_RELEASE=/O2 /Zi'",
    "'-DCMAKE_BUILD_TYPE=Release', '-DCMAKE_EXPORT_COMPILE_COMMANDS=ON', '-DCMAKE_C_FLAGS_RELEASE=/O2 /Zi /MD'")
$text = $text.Replace("'-DCMAKE_CXX_FLAGS_RELEASE=/O2 /Zi'", "'-DCMAKE_CXX_FLAGS_RELEASE=/O2 /Zi /MD'")
$text = $text.Replace('msvc-x64-cpu-release-pdb-server-staticcrt-ui-off-v3', 'msvc-x64-cpu-release-pdb-server-dynamiccrt-ui-off-v5')
$cmakeBuildAnchor = "    Invoke-Native 'cmake' @('--build', `$llamaBuild, '--config', 'Release', '--target', 'llama-server', '--parallel', '1', '--verbose')"
if (-not $text.Contains($cmakeBuildAnchor)) { throw 'Could not locate llama.cpp build command for CRT verification.' }
$crtVerifyLines = @(
'    # GMP_QWEN_CRT_RUNTIME_VERIFY_V11',
'    $cmakeCacheText = Get-Content -LiteralPath (Join-Path $llamaBuild ''CMakeCache.txt'') -Raw',
'    if (-not $cmakeCacheText.Contains(''CMAKE_MSVC_RUNTIME_LIBRARY:STRING=MultiThreadedDLL'')) {',
'        throw ''CMake cache does not contain the explicitly typed MultiThreadedDLL runtime setting.''',
'    }',
'    $compileCommandsPath = Join-Path $llamaBuild ''compile_commands.json''',
'    if (-not (Test-Path -LiteralPath $compileCommandsPath -PathType Leaf)) { throw ''compile_commands.json is missing; cannot verify compiler CRT flags.'' }',
'    $compileCommandsText = Get-Content -LiteralPath $compileCommandsPath -Raw',
'    if ($compileCommandsText -notmatch ''(?i)(^|[\s"])/MD([\s"]|$)'' -or $compileCommandsText -match ''(?i)(^|[\s"])/MTd?([\s"]|$)'') {',
'        throw ''MSVC compile commands do not consistently use /MD; refusing a mixed-CRT llama runtime.''',
'    }',
'    Write-Host ''Verified typed CMake CRT cache and /MD compiler flags.'' -ForegroundColor Green'
)
$crtVerify = $crtVerifyLines -join [Environment]::NewLine
if (-not $text.Contains('# GMP_QWEN_CRT_RUNTIME_VERIFY_V11')) {
    $text = $text.Replace($cmakeBuildAnchor, $crtVerify + [Environment]::NewLine + $cmakeBuildAnchor)
}
if (-not $text.Contains('CMAKE_MSVC_RUNTIME_LIBRARY:STRING=MultiThreadedDLL') -or -not $text.Contains('CMAKE_CXX_FLAGS_RELEASE=/O2 /Zi /MD') -or -not $text.Contains('CMAKE_C_FLAGS_RELEASE=/O2 /Zi /MD') -or -not $text.Contains('dynamiccrt-ui-off-v5')) {
    throw 'Shared-CRT patch did not update the embedded runtime script and cache signature.'
}
if (-not $text.Contains('# GMP_QWEN_NO_THINK_V12')) {
    $text = $text.Replace("@{ role = 'user'; content = 'اكتب كلمة اختبار.' }", "@{ role = 'user'; content = 'اكتب كلمة اختبار. /no_think' }")
    if (-not $text.Contains('/no_think')) { throw 'Qwen3 smoke prompt was not switched to non-thinking response mode.' }
    $text = $text.Replace('max_tokens = 32', 'max_tokens = 96')
    $text = $text.Replace('    $chatBody = @{', '    # GMP_QWEN_NO_THINK_V12' + [Environment]::NewLine + '    $chatBody = @{')
}
if (-not $text.Contains('/no_think') -or -not $text.Contains('max_tokens = 96')) { throw 'Qwen3 non-thinking smoke prompt or generation budget is missing.' }
Set-Content -LiteralPath $scriptPath -Value $text -Encoding utf8


# Keep the source ZIP's regression test aligned with the Qwen-only startup flags.
# The E5 embedding server must remain free of llama.cpp chat-server options.
$testPath = Join-Path $SourceRoot 'tests_build_pipeline.py'
if (-not (Test-Path -LiteralPath $testPath -PathType Leaf)) {
    throw "Build-pipeline regression test file is missing from source ZIP: $testPath"
}
$testText = Get-Content -LiteralPath $testPath -Raw
$singleQuote = [string][char]39
$oldTestAssertion = '        self.assertNotIn("' + $singleQuote + '--load-mode' + $singleQuote + ', ' + $singleQuote + 'none' + $singleQuote + '", prepare)'
$expectedChatAssertion = 'self.assertIn("' + $singleQuote + '--load-mode' + $singleQuote + ', ' + $singleQuote + 'none' + $singleQuote + '", chat_args)'
$expectedEmbeddingAssertion = 'self.assertNotIn("' + $singleQuote + '--load-mode' + $singleQuote + ', ' + $singleQuote + 'none' + $singleQuote + '", embedding_smoke)'
if ($testText.Contains($oldTestAssertion)) {
    $newTestAssertions = @'
        self.assertNotIn("'--load-mode', 'none'", embedding_smoke)
        chat_args = prepare[prepare.index("$chatArgs = @("):prepare.index("$chatServer = $null")]
        self.assertIn("'--load-mode', 'none'", chat_args)
        self.assertIn("'--parallel', '1'", chat_args)
        self.assertIn("'-fit', 'off'", chat_args)
        self.assertIn("'-lv', '5'", chat_args)
'@
    $testText = $testText.Replace($oldTestAssertion, $newTestAssertions.TrimEnd())
    Set-Content -LiteralPath $testPath -Value $testText -Encoding utf8
}
$testText = Get-Content -LiteralPath $testPath -Raw
$oldWerTestAnchor = '        self.assertIn("Get-ChatStartupDiagnostics", workflow)'
$werTestAssertions = @'
        self.assertIn("Get-ChatStartupDiagnostics", workflow)
        self.assertIn("GMP_WER_DIAGNOSTICS_V1", prepare)
        self.assertIn("GMP_WER_EVENT_DIAGNOSTICS_V1", prepare)
        self.assertIn("GMP_PROCDUMP_DIAGNOSTICS_V1", prepare)
        self.assertIn("GMP_PROCDUMP_LAUNCH_V1", prepare)
        self.assertIn("GMP_PROCDUMP_REPORT_V1", prepare)
        self.assertIn("download.sysinternals.com/files/Procdump.zip", prepare)
        self.assertIn("'-e', '1', '-f', 'C0000409'", prepare)
        self.assertIn("GMP_PROCDUMP_LAUNCH_V1", prepare)
        self.assertIn("'-x'", prepare)
        self.assertIn("$chatServerPath", prepare)
        self.assertIn("$chatProcDumpWatcher", prepare)
        self.assertIn("Get-AuthenticodeSignature", prepare)
        self.assertIn("Get-WinEvent", prepare)
        self.assertIn("DumpType", prepare)
        self.assertIn("local-chat-crash-events.txt", prepare)
        self.assertIn("wer-dumps/*.dmp", workflow)
        self.assertIn("local-chat-crash-events.txt", workflow)
        self.assertIn("2026-12-04-qwen-procdump-launch-under-debugger-v9.9", workflow)
'@
if ($testText.Contains($oldWerTestAnchor) -and -not $testText.Contains('GMP_WER_EVENT_DIAGNOSTICS_V1')) {
    $testText = $testText.Replace($oldWerTestAnchor, $werTestAssertions.TrimEnd())
    Set-Content -LiteralPath $testPath -Value $testText -Encoding utf8
}
$testText = Get-Content -LiteralPath $testPath -Raw
$launchTestAssertions = @'
        self.assertIn("GMP_PROCDUMP_LAUNCH_V1", prepare)
        self.assertIn("'-x'", prepare)
        self.assertIn("$chatServerPath", prepare)
        self.assertIn("$chatProcDumpWatcher", prepare)
'@
$testText = $testText.Replace('        self.assertIn("[string]$chatServer.Id", prepare)', $launchTestAssertions.TrimEnd())
$testText = $testText.Replace('2026-12-03-qwen-wer-crash-diagnostics-v9.6', $newRevision).Replace('2026-12-03-qwen-procdump-crash-capture-v9.7', $newRevision).Replace('2026-12-04-qwen-procdump-pid-attach-v9.8', $newRevision).Replace('GMP_PROCDUMP_WATCHER_START_V1', 'GMP_PROCDUMP_LAUNCH_V1').Replace('GMP_PROCDUMP_PID_ATTACH_V1', 'GMP_PROCDUMP_LAUNCH_V1').Replace("'-w', 'llama-server'", "'-x'").Replace('[string]$chatServer.Id', "'-x'")
if (-not $testText.Contains('GMP_PROCDUMP_DIAGNOSTICS_V1')) {
    $procdumpTestAnchor = '        self.assertIn("GMP_WER_EVENT_DIAGNOSTICS_V1", prepare)'
    $procdumpTestAssertions = @'
        self.assertIn("GMP_PROCDUMP_DIAGNOSTICS_V1", prepare)
        self.assertIn("GMP_PROCDUMP_WATCHER_START_V1", prepare)
        self.assertIn("GMP_PROCDUMP_REPORT_V1", prepare)
        self.assertIn("download.sysinternals.com/files/Procdump.zip", prepare)
        self.assertIn("Get-AuthenticodeSignature", prepare)
'@
    if (-not $testText.Contains($procdumpTestAnchor)) { throw 'Could not locate WER test assertions to extend with ProcDump coverage.' }
    $testText = $testText.Replace($procdumpTestAnchor, $procdumpTestAnchor + [Environment]::NewLine + $procdumpTestAssertions.TrimEnd())
    Set-Content -LiteralPath $testPath -Value $testText -Encoding UTF8
    $testText = Get-Content -LiteralPath $testPath -Raw
}
if (-not $testText.Contains($newRevision) -or -not $testText.Contains('GMP_PROCDUMP_LAUNCH_V1') -or -not $testText.Contains("'-e', '1', '-f', 'C0000409'") -or -not $testText.Contains("'-x'")) {
    throw 'Source ZIP regression tests were not advanced to v9.9 ProcDump debugger-launch capture.'
}
if (-not $testText.Contains($expectedChatAssertion) -or -not $testText.Contains($expectedEmbeddingAssertion) -or
    -not $testText.Contains('GMP_WER_DIAGNOSTICS_V1') -or -not $testText.Contains('GMP_WER_EVENT_DIAGNOSTICS_V1')) {
    throw 'Build-pipeline regression tests do not verify Qwen/E5 argument separation and Windows crash diagnostics.'
}


if (-not $testText.Contains($newRevision)) {
    $testText = $testText.Replace('2026-12-04-qwen-fastfail-dump-symbols-v10.0', $newRevision).Replace('2026-12-04-qwen-shared-crt-file-handle-fix-v11.0', $newRevision)
}
if (-not $testText.Contains('GMP_QWEN_CRT_ABI_FIX_V11')) {
    $crtRegressionAssertions = @(
        '        self.assertIn("GMP_QWEN_CRT_ABI_FIX_V11", prepare)',
        '        self.assertIn("-DCMAKE_MSVC_RUNTIME_LIBRARY:STRING=MultiThreadedDLL", prepare)',
        '        self.assertIn("CMAKE_EXPORT_COMPILE_COMMANDS=ON", prepare)',
        '        self.assertIn("CMAKE_CXX_FLAGS_RELEASE=/O2 /Zi /MD", prepare)',
        '        self.assertIn("CMAKE_C_FLAGS_RELEASE=/O2 /Zi /MD", prepare)',
        '        self.assertIn("CMAKE_MSVC_RUNTIME_LIBRARY:STRING=MultiThreadedDLL", prepare)
        self.assertIn("cmakeCacheText.Contains", prepare)',
        '        self.assertIn("GMP_QWEN_CRT_RUNTIME_VERIFY_V11", prepare)',
        '        self.assertIn("compile_commands.json", prepare)',
        '        self.assertIn("dynamiccrt-ui-off-v5", prepare)'
    )
    $crtTestAnchor = '        self.assertIn("GMP_QWEN_DUMP_SUMMARY_V1", prepare)'
    if (-not $testText.Contains($crtTestAnchor)) { throw 'Could not locate Qwen dump assertions for CRT regression tests.' }
    $testText = $testText.Replace($crtTestAnchor, $crtTestAnchor + [Environment]::NewLine + ($crtRegressionAssertions -join [Environment]::NewLine))
    Set-Content -LiteralPath $testPath -Value $testText -Encoding UTF8
    $testText = Get-Content -LiteralPath $testPath -Raw
}
if (-not $testText.Contains($newRevision) -or -not $testText.Contains('GMP_QWEN_CRT_ABI_FIX_V11')) { throw 'Source ZIP regression tests do not contain the v11.1 shared-CRT assertions.' }

# Keep the regenerated source archive self-contained and aligned with the live workflow.
$repoRoot = Split-Path -Parent $PSScriptRoot
$workflowSource = Join-Path $repoRoot '.github/workflows/build.yml'
$workflowTarget = Join-Path $SourceRoot '.github/workflows/build.yml'
if (Test-Path -LiteralPath $workflowSource -PathType Leaf) {
    $workflowTargetDirectory = Split-Path -Parent $workflowTarget
    New-Item -ItemType Directory -Force -Path $workflowTargetDirectory | Out-Null
    Copy-Item -LiteralPath $workflowSource -Destination $workflowTarget -Force
} else {
    throw "Live workflow file is missing: $workflowSource"
}
# GMP_QWEN_NO_THINK_V12: Qwen3 must return user-facing text in message.content.
$smartServicePath = Join-Path $SourceRoot 'GMP.Data/Services/SmartSpecificationService.cs'
if (-not (Test-Path -LiteralPath $smartServicePath -PathType Leaf)) { throw "Smart specification service is missing: $smartServicePath" }
$smartServiceText = Get-Content -LiteralPath $smartServicePath -Raw
$smartUserOld = 'var user = $"نوع الصفقة: {dealType}\nالإجراء: {procedureType}\nعنوان المادة: {heading}\nالنص الحالي:\n{currentText}\nالتعديل المطلوب:\n{requestedChange}\nمقتطفات قانونية موثقة متاحة:\n{trustedContext}";'
$smartUserNew = 'var user = $"نوع الصفقة: {dealType}\nالإجراء: {procedureType}\nعنوان المادة: {heading}\nالنص الحالي:\n{currentText}\nالتعديل المطلوب:\n{requestedChange}\nمقتطفات قانونية موثقة متاحة:\n{trustedContext}\n/no_think";'
if ($smartServiceText.Contains($smartUserOld)) { $smartServiceText = $smartServiceText.Replace($smartUserOld, $smartUserNew) }
if (-not $smartServiceText.Contains('/no_think')) { throw 'Smart specification prompt does not disable Qwen3 thinking mode.' }
Set-Content -LiteralPath $smartServicePath -Value $smartServiceText -Encoding utf8

$smartTestsPath = Join-Path $SourceRoot 'tests_smart_specification_engine.py'
if (-not (Test-Path -LiteralPath $smartTestsPath -PathType Leaf)) { throw "Smart specification tests are missing: $smartTestsPath" }
$smartTestsText = Get-Content -LiteralPath $smartTestsPath -Raw
if (-not $smartTestsText.Contains('/no_think')) {
    $smartTestsText = $smartTestsText.Replace("        self.assertIn('parsed.IsLoopback', self.service)", "        self.assertIn('parsed.IsLoopback', self.service)" + [Environment]::NewLine + "        self.assertIn('/no_think', self.service)")
    Set-Content -LiteralPath $smartTestsPath -Value $smartTestsText -Encoding utf8
}
$chatTestsPath = Join-Path $SourceRoot 'tests_chat_runtime_packaging.py'
if (-not (Test-Path -LiteralPath $chatTestsPath -PathType Leaf)) { throw "Chat runtime tests are missing: $chatTestsPath" }
$chatTestsText = Get-Content -LiteralPath $chatTestsPath -Raw
if (-not $chatTestsText.Contains('/no_think')) {
    $chatTestsText = $chatTestsText.Replace('            "choices[0].message.content",', '            "choices[0].message.content",' + [Environment]::NewLine + '            "/no_think",')
    Set-Content -LiteralPath $chatTestsPath -Value $chatTestsText -Encoding utf8
}
$testText = Get-Content -LiteralPath $testPath -Raw
if (-not $testText.Contains('GMP_QWEN_NO_THINK_V12')) {
    $noThinkAssertions = @'
        self.assertIn("GMP_QWEN_NO_THINK_V12", prepare)
        self.assertIn("/no_think", prepare)
        smart_service = (ROOT / "GMP.Data" / "Services" / "SmartSpecificationService.cs").read_text(encoding="utf-8-sig")
        self.assertIn("/no_think", smart_service)
'@
    $noThinkAnchor = '        self.assertIn("dynamiccrt-ui-off-v5", prepare)'
    if (-not $testText.Contains($noThinkAnchor)) { throw 'Could not locate shared-CRT source assertions for Qwen no-think regression tests.' }
    $testText = $testText.Replace($noThinkAnchor, $noThinkAnchor + [Environment]::NewLine + $noThinkAssertions.TrimEnd())
    Set-Content -LiteralPath $testPath -Value $testText -Encoding utf8
}

$patchTarget = Join-Path $SourceRoot 'scripts/patch-crispembed-smoke.ps1'
if ([IO.Path]::GetFullPath($PSCommandPath) -ne [IO.Path]::GetFullPath($patchTarget)) {
    Copy-Item -LiteralPath $PSCommandPath -Destination $patchTarget -Force
}
Write-Host 'Applied CrispEmbed API, Qwen dump diagnostics, and verified shared-CRT fix v11.1; synchronized embedded workflow.' -ForegroundColor Green

$exitCheckNew = @'
            $chatServer.WaitForExit(0) | Out-Null
            $chatServer.Refresh()
            $chatExitText = 'unavailable from process wrapper'
            try {
                $chatExitCandidate = $chatServer.ExitCode
                if ($null -ne $chatExitCandidate -and -not [string]::IsNullOrWhiteSpace([string]$chatExitCandidate)) { $chatExitText = [string]$chatExitCandidate }
            } catch { }
            throw ("Local chat server exited during startup (exit=" + $chatExitText + ")." + [Environment]::NewLine + (Get-ChatStartupDiagnostics))
'@
if ($text -match $exitCheckPattern) { $text = [regex]::Replace($text, $exitCheckPattern, [System.Text.RegularExpressions.MatchEvaluator]{ param($m) $exitCheckNew.TrimEnd() }, 1) }

Set-Content -LiteralPath $scriptPath -Value $text -Encoding utf8

# Keep the source ZIP's regression test aligned with the Qwen-only startup flags.
# The E5 embedding server must remain free of llama.cpp chat-server options.
$testPath = Join-Path $SourceRoot 'tests_build_pipeline.py'
if (-not (Test-Path -LiteralPath $testPath -PathType Leaf)) {
    throw "Build-pipeline regression test file is missing from source ZIP: $testPath"
}
$testText = Get-Content -LiteralPath $testPath -Raw
$singleQuote = [string][char]39
$oldTestAssertion = '        self.assertNotIn("' + $singleQuote + '--load-mode' + $singleQuote + ', ' + $singleQuote + 'none' + $singleQuote + '", prepare)'
$expectedChatAssertion = 'self.assertIn("' + $singleQuote + '--load-mode' + $singleQuote + ', ' + $singleQuote + 'none' + $singleQuote + '", chat_args)'
$expectedEmbeddingAssertion = 'self.assertNotIn("' + $singleQuote + '--load-mode' + $singleQuote + ', ' + $singleQuote + 'none' + $singleQuote + '", embedding_smoke)'
if ($testText.Contains($oldTestAssertion)) {
    $newTestAssertions = @'
        self.assertNotIn("'--load-mode', 'none'", embedding_smoke)
        chat_args = prepare[prepare.index("$chatArgs = @("):prepare.index("$chatServer = $null")]
        self.assertIn("'--load-mode', 'none'", chat_args)
        self.assertIn("'--parallel', '1'", chat_args)
        self.assertIn("'-fit', 'off'", chat_args)
        self.assertIn("'-lv', '5'", chat_args)
'@
    $testText = $testText.Replace($oldTestAssertion, $newTestAssertions.TrimEnd())
    Set-Content -LiteralPath $testPath -Value $testText -Encoding utf8
}
$testText = Get-Content -LiteralPath $testPath -Raw
$oldWerTestAnchor = '        self.assertIn("Get-ChatStartupDiagnostics", workflow)'
$werTestAssertions = @'
        self.assertIn("Get-ChatStartupDiagnostics", workflow)
        self.assertIn("GMP_WER_DIAGNOSTICS_V1", prepare)
        self.assertIn("GMP_WER_EVENT_DIAGNOSTICS_V1", prepare)
        self.assertIn("GMP_PROCDUMP_DIAGNOSTICS_V1", prepare)
        self.assertIn("GMP_PROCDUMP_LAUNCH_V1", prepare)
        self.assertIn("GMP_PROCDUMP_REPORT_V1", prepare)
        self.assertIn("download.sysinternals.com/files/Procdump.zip", prepare)
        self.assertIn("'-e', '1', '-f', 'C0000409'", prepare)
        self.assertIn("GMP_PROCDUMP_LAUNCH_V1", prepare)
        self.assertIn("'-x'", prepare)
        self.assertIn("$chatServerPath", prepare)
        self.assertIn("$chatProcDumpWatcher", prepare)
        self.assertIn("Get-AuthenticodeSignature", prepare)
        self.assertIn("Get-WinEvent", prepare)
        self.assertIn("DumpType", prepare)
        self.assertIn("local-chat-crash-events.txt", prepare)
        self.assertIn("wer-dumps/*.dmp", workflow)
        self.assertIn("local-chat-crash-events.txt", workflow)
        self.assertIn("2026-12-04-qwen-procdump-launch-under-debugger-v9.9", workflow)
'@
if ($testText.Contains($oldWerTestAnchor) -and -not $testText.Contains('GMP_WER_EVENT_DIAGNOSTICS_V1')) {
    $testText = $testText.Replace($oldWerTestAnchor, $werTestAssertions.TrimEnd())
    Set-Content -LiteralPath $testPath -Value $testText -Encoding utf8
}
$testText = Get-Content -LiteralPath $testPath -Raw
$launchTestAssertions = @'
        self.assertIn("GMP_PROCDUMP_LAUNCH_V1", prepare)
        self.assertIn("'-x'", prepare)
        self.assertIn("$chatServerPath", prepare)
        self.assertIn("$chatProcDumpWatcher", prepare)
'@
$testText = $testText.Replace('        self.assertIn("[string]$chatServer.Id", prepare)', $launchTestAssertions.TrimEnd())
$testText = $testText.Replace('2026-12-03-qwen-wer-crash-diagnostics-v9.6', $newRevision).Replace('2026-12-03-qwen-procdump-crash-capture-v9.7', $newRevision).Replace('2026-12-04-qwen-procdump-pid-attach-v9.8', $newRevision).Replace('GMP_PROCDUMP_WATCHER_START_V1', 'GMP_PROCDUMP_LAUNCH_V1').Replace('GMP_PROCDUMP_PID_ATTACH_V1', 'GMP_PROCDUMP_LAUNCH_V1').Replace("'-w', 'llama-server'", "'-x'").Replace('[string]$chatServer.Id', "'-x'")
if (-not $testText.Contains('GMP_PROCDUMP_DIAGNOSTICS_V1')) {
    $procdumpTestAnchor = '        self.assertIn("GMP_WER_EVENT_DIAGNOSTICS_V1", prepare)'
    $procdumpTestAssertions = @'
        self.assertIn("GMP_PROCDUMP_DIAGNOSTICS_V1", prepare)
        self.assertIn("GMP_PROCDUMP_WATCHER_START_V1", prepare)
        self.assertIn("GMP_PROCDUMP_REPORT_V1", prepare)
        self.assertIn("download.sysinternals.com/files/Procdump.zip", prepare)
        self.assertIn("Get-AuthenticodeSignature", prepare)
'@
    if (-not $testText.Contains($procdumpTestAnchor)) { throw 'Could not locate WER test assertions to extend with ProcDump coverage.' }
    $testText = $testText.Replace($procdumpTestAnchor, $procdumpTestAnchor + [Environment]::NewLine + $procdumpTestAssertions.TrimEnd())
    Set-Content -LiteralPath $testPath -Value $testText -Encoding UTF8
    $testText = Get-Content -LiteralPath $testPath -Raw
}
if (-not $testText.Contains($newRevision) -or -not $testText.Contains('GMP_PROCDUMP_LAUNCH_V1') -or -not $testText.Contains("'-e', '1', '-f', 'C0000409'") -or -not $testText.Contains("'-x'")) {
    throw 'Source ZIP regression tests were not advanced to v9.9 ProcDump debugger-launch capture.'
}
if (-not $testText.Contains($expectedChatAssertion) -or -not $testText.Contains($expectedEmbeddingAssertion) -or
    -not $testText.Contains('GMP_WER_DIAGNOSTICS_V1') -or -not $testText.Contains('GMP_WER_EVENT_DIAGNOSTICS_V1')) {
    throw 'Build-pipeline regression tests do not verify Qwen/E5 argument separation and Windows crash diagnostics.'
}

# Keep the regenerated source archive self-contained and aligned with the live workflow.
$repoRoot = Split-Path -Parent $PSScriptRoot
$workflowSource = Join-Path $repoRoot '.github/workflows/build.yml'
$workflowTarget = Join-Path $SourceRoot '.github/workflows/build.yml'
if (Test-Path -LiteralPath $workflowSource -PathType Leaf) {
    $workflowTargetDirectory = Split-Path -Parent $workflowTarget
    New-Item -ItemType Directory -Force -Path $workflowTargetDirectory | Out-Null
    Copy-Item -LiteralPath $workflowSource -Destination $workflowTarget -Force
} else {
    throw "Live workflow file is missing: $workflowSource"
}
$patchTarget = Join-Path $SourceRoot 'scripts/patch-crispembed-smoke.ps1'
if ([IO.Path]::GetFullPath($PSCommandPath) -ne [IO.Path]::GetFullPath($patchTarget)) {
    Copy-Item -LiteralPath $PSCommandPath -Destination $patchTarget -Force
}
Write-Host 'Applied CrispEmbed API, Qwen dump diagnostics, and verified shared-CRT fix v11.1; synchronized embedded workflow.' -ForegroundColor Green

$exitCheckNew = @'
            $chatServer.WaitForExit(0) | Out-Null
            $chatServer.Refresh()
            $chatExitText = 'unavailable from process wrapper'
            try {
                $chatExitCandidate = $chatServer.ExitCode
                if ($null -ne $chatExitCandidate -and -not [string]::IsNullOrWhiteSpace([string]$chatExitCandidate)) { $chatExitText = [string]$chatExitCandidate }
            } catch { }
            throw ("Local chat server exited during startup (exit=" + $chatExitText + ")." + [Environment]::NewLine + (Get-ChatStartupDiagnostics))
'@
if ($text -match $exitCheckPattern) {
    $text = [regex]::Replace($text, $exitCheckPattern, [System.Text.RegularExpressions.MatchEvaluator]{ param($m) $exitCheckNew.TrimEnd() }, 1)
}

# Keep the source ZIP's regression test aligned with the Qwen-only startup flags.
# The E5 embedding server must remain free of llama.cpp chat-server options.
$testPath = Join-Path $SourceRoot 'tests_build_pipeline.py'
if (-not (Test-Path -LiteralPath $testPath -PathType Leaf)) {
    throw "Build-pipeline regression test file is missing from source ZIP: $testPath"
}
$testText = Get-Content -LiteralPath $testPath -Raw
$singleQuote = [string][char]39
$oldTestAssertion = '        self.assertNotIn("' + $singleQuote + '--load-mode' + $singleQuote + ', ' + $singleQuote + 'none' + $singleQuote + '", prepare)'
$expectedChatAssertion = 'self.assertIn("' + $singleQuote + '--load-mode' + $singleQuote + ', ' + $singleQuote + 'none' + $singleQuote + '", chat_args)'
$expectedEmbeddingAssertion = 'self.assertNotIn("' + $singleQuote + '--load-mode' + $singleQuote + ', ' + $singleQuote + 'none' + $singleQuote + '", embedding_smoke)'
if ($testText.Contains($oldTestAssertion)) {
    $newTestAssertions = @'
        self.assertNotIn("'--load-mode', 'none'", embedding_smoke)
        chat_args = prepare[prepare.index("$chatArgs = @("):prepare.index("$chatServer = $null")]
        self.assertIn("'--load-mode', 'none'", chat_args)
        self.assertIn("'--parallel', '1'", chat_args)
        self.assertIn("'-fit', 'off'", chat_args)
        self.assertIn("'-lv', '5'", chat_args)
'@
    $testText = $testText.Replace($oldTestAssertion, $newTestAssertions.TrimEnd())
    Set-Content -LiteralPath $testPath -Value $testText -Encoding utf8
}
$testText = Get-Content -LiteralPath $testPath -Raw
$oldWerTestAnchor = '        self.assertIn("Get-ChatStartupDiagnostics", workflow)'
$werTestAssertions = @'
        self.assertIn("Get-ChatStartupDiagnostics", workflow)
        self.assertIn("GMP_WER_DIAGNOSTICS_V1", prepare)
        self.assertIn("GMP_WER_EVENT_DIAGNOSTICS_V1", prepare)
        self.assertIn("GMP_PROCDUMP_DIAGNOSTICS_V1", prepare)
        self.assertIn("GMP_PROCDUMP_LAUNCH_V1", prepare)
        self.assertIn("GMP_PROCDUMP_REPORT_V1", prepare)
        self.assertIn("download.sysinternals.com/files/Procdump.zip", prepare)
        self.assertIn("'-e', '1', '-f', 'C0000409'", prepare)
        self.assertIn("GMP_PROCDUMP_LAUNCH_V1", prepare)
        self.assertIn("'-x'", prepare)
        self.assertIn("$chatServerPath", prepare)
        self.assertIn("$chatProcDumpWatcher", prepare)
        self.assertIn("Get-AuthenticodeSignature", prepare)
        self.assertIn("Get-WinEvent", prepare)
        self.assertIn("DumpType", prepare)
        self.assertIn("local-chat-crash-events.txt", prepare)
        self.assertIn("wer-dumps/*.dmp", workflow)
        self.assertIn("local-chat-crash-events.txt", workflow)
        self.assertIn("2026-12-04-qwen-procdump-launch-under-debugger-v9.9", workflow)
'@
if ($testText.Contains($oldWerTestAnchor) -and -not $testText.Contains('GMP_WER_EVENT_DIAGNOSTICS_V1')) {
    $testText = $testText.Replace($oldWerTestAnchor, $werTestAssertions.TrimEnd())
    Set-Content -LiteralPath $testPath -Value $testText -Encoding utf8
}
$testText = Get-Content -LiteralPath $testPath -Raw
$launchTestAssertions = @'
        self.assertIn("GMP_PROCDUMP_LAUNCH_V1", prepare)
        self.assertIn("'-x'", prepare)
        self.assertIn("$chatServerPath", prepare)
        self.assertIn("$chatProcDumpWatcher", prepare)
'@
$testText = $testText.Replace('        self.assertIn("[string]$chatServer.Id", prepare)', $launchTestAssertions.TrimEnd())
$testText = $testText.Replace('2026-12-03-qwen-wer-crash-diagnostics-v9.6', $newRevision).Replace('2026-12-03-qwen-procdump-crash-capture-v9.7', $newRevision).Replace('2026-12-04-qwen-procdump-pid-attach-v9.8', $newRevision).Replace('2026-12-04-qwen-procdump-launch-under-debugger-v9.9', $newRevision).Replace('GMP_PROCDUMP_WATCHER_START_V1', 'GMP_PROCDUMP_LAUNCH_V1').Replace('GMP_PROCDUMP_PID_ATTACH_V1', 'GMP_PROCDUMP_LAUNCH_V1').Replace("'-w', 'llama-server'", "'-x'").Replace('[string]$chatServer.Id', "'-x'")
if (-not $testText.Contains('GMP_PROCDUMP_DIAGNOSTICS_V1')) {
    $procdumpTestAnchor = '        self.assertIn("GMP_WER_EVENT_DIAGNOSTICS_V1", prepare)'
    $procdumpTestAssertions = @'
        self.assertIn("GMP_PROCDUMP_DIAGNOSTICS_V1", prepare)
        self.assertIn("GMP_PROCDUMP_WATCHER_START_V1", prepare)
        self.assertIn("GMP_PROCDUMP_REPORT_V1", prepare)
        self.assertIn("download.sysinternals.com/files/Procdump.zip", prepare)
        self.assertIn("Get-AuthenticodeSignature", prepare)
'@
    if (-not $testText.Contains($procdumpTestAnchor)) { throw 'Could not locate WER test assertions to extend with ProcDump coverage.' }
    $testText = $testText.Replace($procdumpTestAnchor, $procdumpTestAnchor + [Environment]::NewLine + $procdumpTestAssertions.TrimEnd())
    Set-Content -LiteralPath $testPath -Value $testText -Encoding UTF8
    $testText = Get-Content -LiteralPath $testPath -Raw
}

if (-not $testText.Contains('GMP_QWEN_DUMP_SUMMARY_V1')) {
    $launchAssertion = '        self.assertIn("GMP_PROCDUMP_LAUNCH_V1", prepare)'
    $extraAssertions = @'
        self.assertIn("GMP_QWEN_DUMP_SUMMARY_V1", prepare)
        self.assertIn("FAST_FAIL_INVALID_ARG", prepare)
        self.assertIn("CMAKE_CXX_FLAGS_RELEASE=/O2 /Zi", prepare)
        self.assertIn("llamaPdbFiles", prepare)
        self.assertIn("unavailable from process wrapper", prepare)
'@
    $assertionIndex = $testText.IndexOf($launchAssertion)
    if ($assertionIndex -lt 0) { throw 'Could not locate ProcDump launch assertions for v10.0 dump/symbol regression coverage.' }
    $insertAt = $assertionIndex + $launchAssertion.Length
    $testText = $testText.Insert($insertAt, [Environment]::NewLine + $extraAssertions.TrimEnd())
    Set-Content -LiteralPath $testPath -Value $testText -Encoding utf8
    $testText = Get-Content -LiteralPath $testPath -Raw
}

if (-not $testText.Contains($newRevision) -or -not $testText.Contains('GMP_PROCDUMP_LAUNCH_V1') -or -not $testText.Contains("'-e', '1', '-f', 'C0000409'") -or -not $testText.Contains("'-x'")) {
    throw 'Source ZIP regression tests were not advanced to v9.9 ProcDump debugger-launch capture.'
}
if (-not $testText.Contains($expectedChatAssertion) -or -not $testText.Contains($expectedEmbeddingAssertion) -or
    -not $testText.Contains('GMP_WER_DIAGNOSTICS_V1') -or -not $testText.Contains('GMP_WER_EVENT_DIAGNOSTICS_V1')) {
    throw 'Build-pipeline regression tests do not verify Qwen/E5 argument separation and Windows crash diagnostics.'
}

# Keep the regenerated source archive self-contained and aligned with the live workflow.
$repoRoot = Split-Path -Parent $PSScriptRoot
$workflowSource = Join-Path $repoRoot '.github/workflows/build.yml'
$workflowTarget = Join-Path $SourceRoot '.github/workflows/build.yml'
if (Test-Path -LiteralPath $workflowSource -PathType Leaf) {
    $workflowTargetDirectory = Split-Path -Parent $workflowTarget
    New-Item -ItemType Directory -Force -Path $workflowTargetDirectory | Out-Null
    Copy-Item -LiteralPath $workflowSource -Destination $workflowTarget -Force
} else {
    throw "Live workflow file is missing: $workflowSource"
}
$patchTarget = Join-Path $SourceRoot 'scripts/patch-crispembed-smoke.ps1'
if ([IO.Path]::GetFullPath($PSCommandPath) -ne [IO.Path]::GetFullPath($patchTarget)) {
    Copy-Item -LiteralPath $PSCommandPath -Destination $patchTarget -Force
}
Write-Host 'Applied CrispEmbed API, Qwen dump diagnostics, and verified shared-CRT fix v11.1; synchronized embedded workflow.' -ForegroundColor Green

$exitCheckNew = @'
            $chatServer.WaitForExit(0) | Out-Null
            $chatServer.Refresh()
            $chatExitText = 'unavailable from process wrapper'
            try {
                $chatExitCandidate = $chatServer.ExitCode
                if ($null -ne $chatExitCandidate -and -not [string]::IsNullOrWhiteSpace([string]$chatExitCandidate)) { $chatExitText = [string]$chatExitCandidate }
            } catch { }
            throw ("Local chat server exited during startup (exit=" + $chatExitText + ")." + [Environment]::NewLine + (Get-ChatStartupDiagnostics))
'@
if ($text -match $exitCheckPattern) { $text = [regex]::Replace($text, $exitCheckPattern, [System.Text.RegularExpressions.MatchEvaluator]{ param($m) $exitCheckNew.TrimEnd() }, 1) }

Set-Content -LiteralPath $scriptPath -Value $text -Encoding utf8
# GMP_QWEN_CRT_ABI_FIX_V11: use one shared MSVC dynamic CRT across llama.cpp DLLs.
# FAST_FAIL_INVALID_ARG (Parameter0=5) is consistent with an invalid CRT file descriptor
# when FILE* crosses ggml/llama DLL boundaries.
if (-not $text.Contains('# GMP_QWEN_CRT_ABI_FIX_V11')) {
    $text = '# GMP_QWEN_CRT_ABI_FIX_V11' + [Environment]::NewLine + $text
}
$staticCrtToken = "'-DCMAKE_MSVC_RUNTIME_LIBRARY=MultiThreaded'"
$dynamicCrtToken = "'-DCMAKE_MSVC_RUNTIME_LIBRARY:STRING=MultiThreadedDLL'"
if ($text.Contains($staticCrtToken)) {
    $text = $text.Replace($staticCrtToken, $dynamicCrtToken)
} elseif (-not $text.Contains($dynamicCrtToken)) {
    throw 'Could not find the llama.cpp MSVC runtime CMake argument; refusing an unverified CRT patch.'
}
$text = $text.Replace("'-DCMAKE_BUILD_TYPE=Release', '-DCMAKE_C_FLAGS_RELEASE=/O2 /Zi'",
    "'-DCMAKE_BUILD_TYPE=Release', '-DCMAKE_EXPORT_COMPILE_COMMANDS=ON', '-DCMAKE_C_FLAGS_RELEASE=/O2 /Zi /MD'")
$text = $text.Replace("'-DCMAKE_CXX_FLAGS_RELEASE=/O2 /Zi'", "'-DCMAKE_CXX_FLAGS_RELEASE=/O2 /Zi /MD'")
$text = $text.Replace('msvc-x64-cpu-release-pdb-server-staticcrt-ui-off-v3', 'msvc-x64-cpu-release-pdb-server-dynamiccrt-ui-off-v5')
$cmakeBuildAnchor = "    Invoke-Native 'cmake' @('--build', `$llamaBuild, '--config', 'Release', '--target', 'llama-server', '--parallel', '1', '--verbose')"
if (-not $text.Contains($cmakeBuildAnchor)) { throw 'Could not locate llama.cpp build command for CRT verification.' }
$crtVerifyLines = @(
'    # GMP_QWEN_CRT_RUNTIME_VERIFY_V11',
'    $cmakeCacheText = Get-Content -LiteralPath (Join-Path $llamaBuild ''CMakeCache.txt'') -Raw',
'    if (-not $cmakeCacheText.Contains(''CMAKE_MSVC_RUNTIME_LIBRARY:STRING=MultiThreadedDLL'')) {',
'        throw ''CMake cache does not contain the explicitly typed MultiThreadedDLL runtime setting.''',
'    }',
'    $compileCommandsPath = Join-Path $llamaBuild ''compile_commands.json''',
'    if (-not (Test-Path -LiteralPath $compileCommandsPath -PathType Leaf)) { throw ''compile_commands.json is missing; cannot verify compiler CRT flags.'' }',
'    $compileCommandsText = Get-Content -LiteralPath $compileCommandsPath -Raw',
'    if ($compileCommandsText -notmatch ''(?i)(^|[\s"])/MD([\s"]|$)'' -or $compileCommandsText -match ''(?i)(^|[\s"])/MTd?([\s"]|$)'') {',
'        throw ''MSVC compile commands do not consistently use /MD; refusing a mixed-CRT llama runtime.''',
'    }',
'    Write-Host ''Verified typed CMake CRT cache and /MD compiler flags.'' -ForegroundColor Green'
)
$crtVerify = $crtVerifyLines -join [Environment]::NewLine
if (-not $text.Contains('# GMP_QWEN_CRT_RUNTIME_VERIFY_V11')) {
    $text = $text.Replace($cmakeBuildAnchor, $crtVerify + [Environment]::NewLine + $cmakeBuildAnchor)
}
if (-not $text.Contains('CMAKE_MSVC_RUNTIME_LIBRARY:STRING=MultiThreadedDLL') -or -not $text.Contains('CMAKE_CXX_FLAGS_RELEASE=/O2 /Zi /MD') -or -not $text.Contains('CMAKE_C_FLAGS_RELEASE=/O2 /Zi /MD') -or -not $text.Contains('dynamiccrt-ui-off-v5')) {
    throw 'Shared-CRT patch did not update the embedded runtime script and cache signature.'
}
if (-not $text.Contains('# GMP_QWEN_NO_THINK_V12')) {
    $text = $text.Replace("@{ role = 'user'; content = 'اكتب كلمة اختبار.' }", "@{ role = 'user'; content = 'اكتب كلمة اختبار. /no_think' }")
    if (-not $text.Contains('/no_think')) { throw 'Qwen3 smoke prompt was not switched to non-thinking response mode.' }
    $text = $text.Replace('max_tokens = 32', 'max_tokens = 96')
    $text = $text.Replace('    $chatBody = @{', '    # GMP_QWEN_NO_THINK_V12' + [Environment]::NewLine + '    $chatBody = @{')
}
if (-not $text.Contains('/no_think') -or -not $text.Contains('max_tokens = 96')) { throw 'Qwen3 non-thinking smoke prompt or generation budget is missing.' }
Set-Content -LiteralPath $scriptPath -Value $text -Encoding utf8


# Keep the source ZIP's regression test aligned with the Qwen-only startup flags.
# The E5 embedding server must remain free of llama.cpp chat-server options.
$testPath = Join-Path $SourceRoot 'tests_build_pipeline.py'
if (-not (Test-Path -LiteralPath $testPath -PathType Leaf)) {
    throw "Build-pipeline regression test file is missing from source ZIP: $testPath"
}
$testText = Get-Content -LiteralPath $testPath -Raw
$singleQuote = [string][char]39
$oldTestAssertion = '        self.assertNotIn("' + $singleQuote + '--load-mode' + $singleQuote + ', ' + $singleQuote + 'none' + $singleQuote + '", prepare)'
$expectedChatAssertion = 'self.assertIn("' + $singleQuote + '--load-mode' + $singleQuote + ', ' + $singleQuote + 'none' + $singleQuote + '", chat_args)'
$expectedEmbeddingAssertion = 'self.assertNotIn("' + $singleQuote + '--load-mode' + $singleQuote + ', ' + $singleQuote + 'none' + $singleQuote + '", embedding_smoke)'
if ($testText.Contains($oldTestAssertion)) {
    $newTestAssertions = @'
        self.assertNotIn("'--load-mode', 'none'", embedding_smoke)
        chat_args = prepare[prepare.index("$chatArgs = @("):prepare.index("$chatServer = $null")]
        self.assertIn("'--load-mode', 'none'", chat_args)
        self.assertIn("'--parallel', '1'", chat_args)
        self.assertIn("'-fit', 'off'", chat_args)
        self.assertIn("'-lv', '5'", chat_args)
'@
    $testText = $testText.Replace($oldTestAssertion, $newTestAssertions.TrimEnd())
    Set-Content -LiteralPath $testPath -Value $testText -Encoding utf8
}
$testText = Get-Content -LiteralPath $testPath -Raw
$oldWerTestAnchor = '        self.assertIn("Get-ChatStartupDiagnostics", workflow)'
$werTestAssertions = @'
        self.assertIn("Get-ChatStartupDiagnostics", workflow)
        self.assertIn("GMP_WER_DIAGNOSTICS_V1", prepare)
        self.assertIn("GMP_WER_EVENT_DIAGNOSTICS_V1", prepare)
        self.assertIn("GMP_PROCDUMP_DIAGNOSTICS_V1", prepare)
        self.assertIn("GMP_PROCDUMP_LAUNCH_V1", prepare)
        self.assertIn("GMP_PROCDUMP_REPORT_V1", prepare)
        self.assertIn("download.sysinternals.com/files/Procdump.zip", prepare)
        self.assertIn("'-e', '1', '-f', 'C0000409'", prepare)
        self.assertIn("GMP_PROCDUMP_LAUNCH_V1", prepare)
        self.assertIn("'-x'", prepare)
        self.assertIn("$chatServerPath", prepare)
        self.assertIn("$chatProcDumpWatcher", prepare)
        self.assertIn("Get-AuthenticodeSignature", prepare)
        self.assertIn("Get-WinEvent", prepare)
        self.assertIn("DumpType", prepare)
        self.assertIn("local-chat-crash-events.txt", prepare)
        self.assertIn("wer-dumps/*.dmp", workflow)
        self.assertIn("local-chat-crash-events.txt", workflow)
        self.assertIn("2026-12-04-qwen-procdump-launch-under-debugger-v9.9", workflow)
'@
if ($testText.Contains($oldWerTestAnchor) -and -not $testText.Contains('GMP_WER_EVENT_DIAGNOSTICS_V1')) {
    $testText = $testText.Replace($oldWerTestAnchor, $werTestAssertions.TrimEnd())
    Set-Content -LiteralPath $testPath -Value $testText -Encoding utf8
}
$testText = Get-Content -LiteralPath $testPath -Raw
$launchTestAssertions = @'
        self.assertIn("GMP_PROCDUMP_LAUNCH_V1", prepare)
        self.assertIn("'-x'", prepare)
        self.assertIn("$chatServerPath", prepare)
        self.assertIn("$chatProcDumpWatcher", prepare)
'@
$testText = $testText.Replace('        self.assertIn("[string]$chatServer.Id", prepare)', $launchTestAssertions.TrimEnd())
$testText = $testText.Replace('2026-12-03-qwen-wer-crash-diagnostics-v9.6', $newRevision).Replace('2026-12-03-qwen-procdump-crash-capture-v9.7', $newRevision).Replace('2026-12-04-qwen-procdump-pid-attach-v9.8', $newRevision).Replace('GMP_PROCDUMP_WATCHER_START_V1', 'GMP_PROCDUMP_LAUNCH_V1').Replace('GMP_PROCDUMP_PID_ATTACH_V1', 'GMP_PROCDUMP_LAUNCH_V1').Replace("'-w', 'llama-server'", "'-x'").Replace('[string]$chatServer.Id', "'-x'")
if (-not $testText.Contains('GMP_PROCDUMP_DIAGNOSTICS_V1')) {
    $procdumpTestAnchor = '        self.assertIn("GMP_WER_EVENT_DIAGNOSTICS_V1", prepare)'
    $procdumpTestAssertions = @'
        self.assertIn("GMP_PROCDUMP_DIAGNOSTICS_V1", prepare)
        self.assertIn("GMP_PROCDUMP_WATCHER_START_V1", prepare)
        self.assertIn("GMP_PROCDUMP_REPORT_V1", prepare)
        self.assertIn("download.sysinternals.com/files/Procdump.zip", prepare)
        self.assertIn("Get-AuthenticodeSignature", prepare)
'@
    if (-not $testText.Contains($procdumpTestAnchor)) { throw 'Could not locate WER test assertions to extend with ProcDump coverage.' }
    $testText = $testText.Replace($procdumpTestAnchor, $procdumpTestAnchor + [Environment]::NewLine + $procdumpTestAssertions.TrimEnd())
    Set-Content -LiteralPath $testPath -Value $testText -Encoding UTF8
    $testText = Get-Content -LiteralPath $testPath -Raw
}
if (-not $testText.Contains($newRevision) -or -not $testText.Contains('GMP_PROCDUMP_LAUNCH_V1') -or -not $testText.Contains("'-e', '1', '-f', 'C0000409'") -or -not $testText.Contains("'-x'")) {
    throw 'Source ZIP regression tests were not advanced to v9.9 ProcDump debugger-launch capture.'
}
if (-not $testText.Contains($expectedChatAssertion) -or -not $testText.Contains($expectedEmbeddingAssertion) -or
    -not $testText.Contains('GMP_WER_DIAGNOSTICS_V1') -or -not $testText.Contains('GMP_WER_EVENT_DIAGNOSTICS_V1')) {
    throw 'Build-pipeline regression tests do not verify Qwen/E5 argument separation and Windows crash diagnostics.'
}


if (-not $testText.Contains($newRevision)) {
    $testText = $testText.Replace('2026-12-04-qwen-fastfail-dump-symbols-v10.0', $newRevision).Replace('2026-12-04-qwen-shared-crt-file-handle-fix-v11.0', $newRevision)
}
if (-not $testText.Contains('GMP_QWEN_CRT_ABI_FIX_V11')) {
    $crtRegressionAssertions = @(
        '        self.assertIn("GMP_QWEN_CRT_ABI_FIX_V11", prepare)',
        '        self.assertIn("-DCMAKE_MSVC_RUNTIME_LIBRARY:STRING=MultiThreadedDLL", prepare)',
        '        self.assertIn("CMAKE_EXPORT_COMPILE_COMMANDS=ON", prepare)',
        '        self.assertIn("CMAKE_CXX_FLAGS_RELEASE=/O2 /Zi /MD", prepare)',
        '        self.assertIn("CMAKE_C_FLAGS_RELEASE=/O2 /Zi /MD", prepare)',
        '        self.assertIn("CMAKE_MSVC_RUNTIME_LIBRARY:STRING=MultiThreadedDLL", prepare)
        self.assertIn("cmakeCacheText.Contains", prepare)',
        '        self.assertIn("GMP_QWEN_CRT_RUNTIME_VERIFY_V11", prepare)',
        '        self.assertIn("compile_commands.json", prepare)',
        '        self.assertIn("dynamiccrt-ui-off-v5", prepare)'
    )
    $crtTestAnchor = '        self.assertIn("GMP_QWEN_DUMP_SUMMARY_V1", prepare)'
    if (-not $testText.Contains($crtTestAnchor)) { throw 'Could not locate Qwen dump assertions for CRT regression tests.' }
    $testText = $testText.Replace($crtTestAnchor, $crtTestAnchor + [Environment]::NewLine + ($crtRegressionAssertions -join [Environment]::NewLine))
    Set-Content -LiteralPath $testPath -Value $testText -Encoding UTF8
    $testText = Get-Content -LiteralPath $testPath -Raw
}
if (-not $testText.Contains($newRevision) -or -not $testText.Contains('GMP_QWEN_CRT_ABI_FIX_V11')) { throw 'Source ZIP regression tests do not contain the v11.1 shared-CRT assertions.' }

# Keep the regenerated source archive self-contained and aligned with the live workflow.
$repoRoot = Split-Path -Parent $PSScriptRoot
$workflowSource = Join-Path $repoRoot '.github/workflows/build.yml'
$workflowTarget = Join-Path $SourceRoot '.github/workflows/build.yml'
if (Test-Path -LiteralPath $workflowSource -PathType Leaf) {
    $workflowTargetDirectory = Split-Path -Parent $workflowTarget
    New-Item -ItemType Directory -Force -Path $workflowTargetDirectory | Out-Null
    Copy-Item -LiteralPath $workflowSource -Destination $workflowTarget -Force
} else {
    throw "Live workflow file is missing: $workflowSource"
}
# GMP_QWEN_NO_THINK_V12: Qwen3 must return user-facing text in message.content.
$smartServicePath = Join-Path $SourceRoot 'GMP.Data/Services/SmartSpecificationService.cs'
if (-not (Test-Path -LiteralPath $smartServicePath -PathType Leaf)) { throw "Smart specification service is missing: $smartServicePath" }
$smartServiceText = Get-Content -LiteralPath $smartServicePath -Raw
$smartUserOld = 'var user = $"نوع الصفقة: {dealType}\nالإجراء: {procedureType}\nعنوان المادة: {heading}\nالنص الحالي:\n{currentText}\nالتعديل المطلوب:\n{requestedChange}\nمقتطفات قانونية موثقة متاحة:\n{trustedContext}";'
$smartUserNew = 'var user = $"نوع الصفقة: {dealType}\nالإجراء: {procedureType}\nعنوان المادة: {heading}\nالنص الحالي:\n{currentText}\nالتعديل المطلوب:\n{requestedChange}\nمقتطفات قانونية موثقة متاحة:\n{trustedContext}\n/no_think";'
if ($smartServiceText.Contains($smartUserOld)) { $smartServiceText = $smartServiceText.Replace($smartUserOld, $smartUserNew) }
if (-not $smartServiceText.Contains('/no_think')) { throw 'Smart specification prompt does not disable Qwen3 thinking mode.' }
Set-Content -LiteralPath $smartServicePath -Value $smartServiceText -Encoding utf8

$smartTestsPath = Join-Path $SourceRoot 'tests_smart_specification_engine.py'
if (-not (Test-Path -LiteralPath $smartTestsPath -PathType Leaf)) { throw "Smart specification tests are missing: $smartTestsPath" }
$smartTestsText = Get-Content -LiteralPath $smartTestsPath -Raw
if (-not $smartTestsText.Contains('/no_think')) {
    $smartTestsText = $smartTestsText.Replace("        self.assertIn('parsed.IsLoopback', self.service)", "        self.assertIn('parsed.IsLoopback', self.service)" + [Environment]::NewLine + "        self.assertIn('/no_think', self.service)")
    Set-Content -LiteralPath $smartTestsPath -Value $smartTestsText -Encoding utf8
}
$chatTestsPath = Join-Path $SourceRoot 'tests_chat_runtime_packaging.py'
if (-not (Test-Path -LiteralPath $chatTestsPath -PathType Leaf)) { throw "Chat runtime tests are missing: $chatTestsPath" }
$chatTestsText = Get-Content -LiteralPath $chatTestsPath -Raw
if (-not $chatTestsText.Contains('/no_think')) {
    $chatTestsText = $chatTestsText.Replace('            "choices[0].message.content",', '            "choices[0].message.content",' + [Environment]::NewLine + '            "/no_think",')
    Set-Content -LiteralPath $chatTestsPath -Value $chatTestsText -Encoding utf8
}
$testText = Get-Content -LiteralPath $testPath -Raw
if (-not $testText.Contains('GMP_QWEN_NO_THINK_V12')) {
    $noThinkAssertions = @'
        self.assertIn("GMP_QWEN_NO_THINK_V12", prepare)
        self.assertIn("/no_think", prepare)
        smart_service = (ROOT / "GMP.Data" / "Services" / "SmartSpecificationService.cs").read_text(encoding="utf-8-sig")
        self.assertIn("/no_think", smart_service)
'@
    $noThinkAnchor = '        self.assertIn("dynamiccrt-ui-off-v5", prepare)'
    if (-not $testText.Contains($noThinkAnchor)) { throw 'Could not locate shared-CRT source assertions for Qwen no-think regression tests.' }
    $testText = $testText.Replace($noThinkAnchor, $noThinkAnchor + [Environment]::NewLine + $noThinkAssertions.TrimEnd())
    Set-Content -LiteralPath $testPath -Value $testText -Encoding utf8
}

$patchTarget = Join-Path $SourceRoot 'scripts/patch-crispembed-smoke.ps1'
if ([IO.Path]::GetFullPath($PSCommandPath) -ne [IO.Path]::GetFullPath($patchTarget)) {
    Copy-Item -LiteralPath $PSCommandPath -Destination $patchTarget -Force
}
Write-Host 'Applied CrispEmbed API, Qwen dump diagnostics, and verified shared-CRT fix v11.1; synchronized embedded workflow.' -ForegroundColor Green
