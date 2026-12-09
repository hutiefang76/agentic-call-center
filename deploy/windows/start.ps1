param(
    [switch]$Lite,
    [switch]$LiteWeb,
    [ValidateSet('Auto', 'Mirror', 'Proxy', 'Official')][string]$DownloadRoute,
    [ValidateRange(1, 65535)][int]$BackendPort = 8000,
    [ValidateRange(1, 65535)][int]$FrontendPort = 5173
)

$ErrorActionPreference = 'Stop'
$projectRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..')).Path
$sourcePath = Join-Path $projectRoot 'src'
$toolsPath = Join-Path $projectRoot 'tools'
$frontendPath = Join-Path $projectRoot 'frontend'
$pythonPath = Join-Path $projectRoot '.venv\Scripts\python.exe'
$runPath = Join-Path $projectRoot '.run'
$setupPath = Join-Path $PSScriptRoot 'setup.ps1'
$setupArgs = @{}
if ($DownloadRoute) { $setupArgs['DownloadRoute'] = $DownloadRoute }

function Invoke-BackendCommand {
    & $pythonPath @args
    if ($LASTEXITCODE -ne 0) {
        throw "Python command failed (exit code $LASTEXITCODE)."
    }
}

function Assert-PortAvailable([int]$Port) {
    $listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, $Port)
    try {
        $listener.Start()
    } catch {
        throw "Local port $Port is in use. Stop the existing service or choose a different port."
    } finally {
        $listener.Stop()
    }
}

function Start-WebProcess([string]$Name, [string]$Executable, [string]$Directory, [string[]]$CommandArgs) {
    $process = Start-Process -FilePath $Executable -WorkingDirectory $Directory -ArgumentList $CommandArgs `
        -WindowStyle Hidden -PassThru -RedirectStandardOutput (Join-Path $runPath "$Name.out.log") `
        -RedirectStandardError (Join-Path $runPath "$Name.err.log")
    @{
        id = $process.Id
        startTime = $process.StartTime.ToUniversalTime().ToFileTimeUtc().ToString()
    } | ConvertTo-Json -Compress | Set-Content -LiteralPath (Join-Path $runPath "$Name.json") -Encoding Ascii
    return $process
}

function Wait-WebProcess($Process, [string]$Name, [string]$Url, [int]$TimeoutSeconds, [switch]$Html) {
    $deadline = [DateTime]::UtcNow.AddSeconds($TimeoutSeconds)
    do {
        if ($Process.HasExited) {
            throw "$Name exited. See .run/$Name.err.log and .run/$Name.out.log."
        }
        try {
            $probe = Invoke-RestMethod -Uri $Url -TimeoutSec 2
            if ($Html) {
                if ($probe -is [string] -and $probe.Contains('<div id="app">')) { return }
            } elseif ($probe.status -eq 'ok') { return }
        } catch {
            # The listener may still be starting.
        }
        Start-Sleep -Milliseconds 400
    } while ([DateTime]::UtcNow -lt $deadline)
    throw "$Name did not become ready. See .run/$Name.err.log and .run/$Name.out.log."
}

if ($Lite -and $LiteWeb) { throw 'Choose either -Lite or -LiteWeb.' }
if ($Lite) {
    & $setupPath @setupArgs -BackendOnly
    Invoke-BackendCommand -X utf8 (Join-Path $toolsPath 'demo.py')
    return
}

if (-not $LiteWeb -and
    -not (Test-Path -LiteralPath (Join-Path $PSScriptRoot '.env') -PathType Leaf) -and
    -not (Test-Path -LiteralPath (Join-Path $projectRoot 'deploy\env\.env') -PathType Leaf) -and
    -not (Test-Path -LiteralPath (Join-Path $projectRoot 'config\env\.env') -PathType Leaf) -and
    -not (Test-Path -LiteralPath (Join-Path $projectRoot '.env') -PathType Leaf)) {
    throw 'Create deploy/windows/.env from deploy/windows/.env.example for the full stack, or use -LiteWeb.'
}
if ($BackendPort -eq $FrontendPort) { throw 'Backend and frontend ports must be different.' }
New-Item -ItemType Directory -Force -Path $runPath | Out-Null

$healthPath = '/api/v1/health'
$backendUrl = "http://127.0.0.1:$BackendPort"
$frontendUrl = "http://127.0.0.1:$FrontendPort"
$launchEnvironment = @{
    AGENTIC_CALL_CENTER_API_ORIGIN = $backendUrl
    PYTHONUTF8 = '1'
}

if ($LiteWeb) {
    $dataPath = Join-Path $projectRoot 'data\runtime'
    New-Item -ItemType Directory -Force -Path $dataPath | Out-Null
    $databasePath = Join-Path $dataPath 'lite-web.db'
    $seedReceipt = Join-Path $runPath 'lite-web.seeded'
    $launchEnvironment += @{
        DATABASE_URL = 'sqlite+aiosqlite:///' + $databasePath.Replace('\','/')
        APP_ENV = 'dev'
        AGENTIC_CALL_CENTER_IGNORE_DOTENV = '1'
        RETRIEVAL_MODE = 'bm25'
        EMBEDDING_PROVIDER = 'none'
        RERANK_PROVIDER = 'none'
        MOCK_LLM = 'true'
        LLM_MODEL = 'mock'
        LANGSMITH_TRACING = 'false'
        LANGCHAIN_TRACING_V2 = 'false'
        AGENT_ALLOW_WRITE_TOOLS = 'false'
    }
}

$originalEnvironment = @{}
$startedWeb = $false
$startupLockPath = Join-Path $runPath 'startup.lock'
try {
    $startupLock = [IO.File]::Open($startupLockPath, 'OpenOrCreate', 'ReadWrite', 'None')
} catch [IO.IOException] {
    throw 'Another startup is already in progress.'
}
Push-Location -LiteralPath $projectRoot
try {
    foreach ($name in 'backend', 'frontend') {
        $receiptPath = Join-Path $runPath "$name.json"
        if (Test-Path -LiteralPath $receiptPath) {
            $receipt = Get-Content -Raw -LiteralPath $receiptPath | ConvertFrom-Json
            $process = Get-Process -Id $receipt.id -ErrorAction SilentlyContinue
            if ($process -and $process.StartTime.ToUniversalTime().ToFileTimeUtc().ToString() -eq $receipt.startTime) {
                throw 'The project is already running. Run .\stop.ps1 first.'
            }
            Remove-Item -LiteralPath $receiptPath
        }
    }
    Assert-PortAvailable $BackendPort
    Assert-PortAvailable $FrontendPort
    $bootstrap = & $setupPath @setupArgs -PassThru
    $nodePath = $bootstrap.NodePath
    if (-not $nodePath -or -not (Test-Path -LiteralPath $nodePath -PathType Leaf)) {
        throw 'Dependency setup did not provide a usable Node.js executable.'
    }
    $launchEnvironment['Path'] = (Split-Path $nodePath -Parent) + ';' + $env:Path
    $needsSeed = $LiteWeb -and (
        -not (Test-Path -LiteralPath $databasePath) -or -not (Test-Path -LiteralPath $seedReceipt)
    )
    foreach ($item in $launchEnvironment.GetEnumerator()) {
        $originalEnvironment[$item.Key] = [Environment]::GetEnvironmentVariable($item.Key)
        [Environment]::SetEnvironmentVariable($item.Key, $item.Value)
    }
    Invoke-BackendCommand -m alembic -c (Join-Path $projectRoot 'migrations\alembic.ini') upgrade head
    if ($LiteWeb -and $needsSeed) {
        Invoke-BackendCommand (Join-Path $toolsPath 'seed_demo.py') --missing-only
        New-Item -ItemType File -Force -Path $seedReceipt | Out-Null
    }
    $startedWeb = $true
    $backendProcess = Start-WebProcess 'backend' $pythonPath $sourcePath @(
        '-m', 'uvicorn', 'agentic_call_center.main:app', '--host', '127.0.0.1', '--port', "$BackendPort"
    )
    $frontendProcess = Start-WebProcess 'frontend' $nodePath $frontendPath @(
        'node_modules/vite/bin/vite.js', '--config', 'config/vite.config.js',
        '--host', '127.0.0.1', '--port', "$FrontendPort", '--strictPort'
    )
    Wait-WebProcess $backendProcess 'backend' "$backendUrl$healthPath" 90
    Wait-WebProcess $frontendProcess 'frontend' "$frontendUrl$healthPath" 30
    Wait-WebProcess $frontendProcess 'frontend' $frontendUrl 10 -Html
    Write-Host "Frontend: $frontendUrl"
    Write-Host "Backend health: $backendUrl$healthPath"
    Write-Host "API docs: $backendUrl/docs"
    if ($LiteWeb) {
        Write-Host 'First login: see .run/local/agentic-call-center-admin.txt.'
    } else {
        Write-Host 'First login: see .run/agentic-call-center-admin.txt if no password was configured.'
    }
    Write-Host 'Stop: .\stop.ps1'
} catch {
    if ($startedWeb) { & (Join-Path $PSScriptRoot 'stop.ps1') }
    throw
} finally {
    foreach ($item in $originalEnvironment.GetEnumerator()) {
        [Environment]::SetEnvironmentVariable($item.Key, $item.Value)
    }
    Pop-Location
    $startupLock.Dispose()
}
