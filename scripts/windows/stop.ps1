$ErrorActionPreference = 'Stop'
$projectRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..')).Path
$runPath = Join-Path $projectRoot '.run'

foreach ($name in 'frontend', 'backend') {
    $receiptPath = Join-Path $runPath "$name.json"
    if (-not (Test-Path -LiteralPath $receiptPath)) { continue }

    $receipt = Get-Content -Raw -LiteralPath $receiptPath | ConvertFrom-Json
    $process = Get-Process -Id $receipt.id -ErrorAction SilentlyContinue
    if ($process -and $process.StartTime.ToUniversalTime().ToFileTimeUtc().ToString() -eq $receipt.startTime) {
        & taskkill.exe /PID $process.Id /T /F | Out-Null
        if ($LASTEXITCODE -ne 0 -and -not $process.HasExited) {
            Write-Warning "Failed to stop $name (PID $($process.Id))."
            continue
        }
        Write-Host "Stopped $name."
    }
    Remove-Item -LiteralPath $receiptPath
}
