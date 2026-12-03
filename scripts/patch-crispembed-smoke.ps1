[CmdletBinding()]
param([Parameter(Mandatory = $true)][string]$SourceRoot)
$ErrorActionPreference = 'Stop'
$scriptPath = Join-Path $SourceRoot 'scripts/prepare-offline-runtime.ps1'
if (-not (Test-Path -LiteralPath $scriptPath -PathType Leaf)) { throw "Offline runtime script not found: $scriptPath" }
$text = Get-Content -LiteralPath $scriptPath -Raw
$oldRevision = '2026-12-03-qwen-chat-model-integrity-and-crash-diagnostics-v9.2'
$newRevision = '2026-12-03-crispembed-openai-embedding-smoke-v9.3'
if ($text.Contains($newRevision)) { Write-Host 'CrispEmbed patch v9.3 already applied.' -ForegroundColor Green; exit 0 }
if (-not $text.Contains($oldRevision)) { throw 'Unexpected source ZIP revision. Refusing to patch an unknown script.' }
$start = $text.IndexOf('        $ready = $false')
if ($start -lt 0) { throw 'Could not locate CrispEmbed smoke-test block start.' }
$finallyAt = $text.IndexOf('    finally { if ($server', $start)
if ($finallyAt -lt 0) { throw 'Could not locate CrispEmbed server cleanup block.' }
$end = $text.LastIndexOf('    }', $finallyAt)
if ($end -lt $start) { throw 'Could not locate end of CrispEmbed smoke-test try block.' }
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
$text = $text.Substring(0, $start) + $newBlock + $text.Substring($end)
$text = $text.Replace($oldRevision, $newRevision)
if ($text -match '127\.0\.0\.1:18767/v1/models') { throw 'Unsupported CrispEmbed /v1/models call remains after patch.' }
if (-not $text.Contains('/health/ready') -or -not $text.Contains('/v1/embeddings')) { throw 'Required CrispEmbed API endpoints are missing.' }
Set-Content -LiteralPath $scriptPath -Value $text -Encoding utf8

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
Write-Host 'Applied CrispEmbed embedding API smoke-test patch v9.3 and synchronized embedded workflow.' -ForegroundColor Green
