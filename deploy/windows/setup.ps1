param([switch]$BackendOnly)

$ErrorActionPreference = 'Stop'
$projectRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..')).Path
$runtimePath = Join-Path $projectRoot '.run'
$venvPath = Join-Path $projectRoot '.venv'
$pythonPath = Join-Path $venvPath 'Scripts\python.exe'
$requirementsLock = Join-Path $projectRoot 'requirements\base.lock'
$frontendPath = Join-Path $projectRoot 'frontend'

$pythonProbe = @'
import importlib
import sys
from importlib.metadata import PackageNotFoundError, version
from pathlib import Path

if sys.version_info[:2] != (3, 12):
    raise SystemExit(13)

try:
    from packaging.requirements import Requirement
except ImportError:
    raise SystemExit(12)

for line in Path(sys.argv[1]).read_text(encoding="utf-8").splitlines():
    line = line.strip()
    if not line or line.startswith("#"):
        continue
    requirement = Requirement(line)
    if requirement.marker and not requirement.marker.evaluate():
        continue
    try:
        if not requirement.specifier.contains(version(requirement.name)):
            raise SystemExit(11)
    except PackageNotFoundError:
        raise SystemExit(11)

try:
    for module in (
        "aiosqlite", "alembic", "bcrypt", "fastapi", "jieba", "jwt",
        "langchain_openai", "langgraph.graph", "pandas", "pydantic_settings",
        "pytest", "pytest_asyncio", "rank_bm25", "sqlalchemy.ext.asyncio",
        "sse_starlette", "uvicorn",
    ):
        importlib.import_module(module)
except Exception:
    raise SystemExit(12)
'@

$nodeProbe = @'
const fs = require('node:fs');
const path = require('node:path');
const root = process.argv[2];
const readJson = (file) => JSON.parse(fs.readFileSync(path.join(root, file), 'utf8'));
try {
    const manifest = readJson('package.json');
    const packages = readJson('package-lock.json').packages;
    for (const group of ['dependencies', 'devDependencies', 'optionalDependencies']) {
        const requested = manifest[group] ?? {};
        const locked = packages[''][group] ?? {};
        if (Object.keys(requested).length !== Object.keys(locked).length ||
            Object.keys(requested).some((name) => requested[name] !== locked[name])) process.exit(1);
    }
    for (const [location, entry] of Object.entries(packages)) {
        if (!location) continue;
        const file = path.join(location, 'package.json');
        if (entry.optional && !fs.existsSync(path.join(root, file))) continue;
        if (readJson(file).version !== entry.version) process.exit(1);
    }
} catch {
    process.exit(1);
}
'@

function Invoke-CheckedCommand([string]$Executable, [string[]]$CommandArgs, [string]$Action) {
    # Windows PowerShell 5.1 native tools may write successful status messages to stderr.
    $ErrorActionPreference = 'Continue'
    & $Executable @CommandArgs
    if ($LASTEXITCODE -ne 0) {
        throw "$Action failed (exit code $LASTEXITCODE)."
    }
}

function Assert-LocalDirectory([string]$Path) {
    if (Test-Path -LiteralPath $Path) {
        $item = Get-Item -LiteralPath $Path -Force
        if (-not $item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw "Expected a regular project directory at $Path."
        }
    }
}

function Get-BackendState {
    if (-not (Test-Path -LiteralPath $pythonPath -PathType Leaf)) {
        return 10
    }
    $ErrorActionPreference = 'Continue'
    $pythonProbe | & $pythonPath -I - $requirementsLock 2>$null | Out-Null
    return $LASTEXITCODE
}

function Install-Backend {
    $state = Get-BackendState
    if ($state -eq 0) { return }
    if ($state -eq 13) {
        throw 'The existing .venv uses the wrong Python version. Move it aside to preserve its packages, then rerun setup to create a Python 3.12 environment.'
    }

    Assert-LocalDirectory $venvPath
    $uv = Get-Command uv.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $uv) {
        throw 'uv is required to prepare the Python environment. Install Astral uv and put uv.exe on PATH, then rerun setup.'
    }
    $uvCache = Join-Path $runtimePath 'uv-cache'
    Assert-LocalDirectory $uvCache
    $uvArgs = @('--cache-dir', $uvCache)
    if ($state -notin 11, 12) {
        $ErrorActionPreference = 'Continue'
        & $uv.Source @uvArgs python find --system --no-python-downloads 3.12 2>$null | Out-Null
        $pythonFound = $LASTEXITCODE -eq 0
        $ErrorActionPreference = 'Stop'
        $previousInstallDir = $env:UV_PYTHON_INSTALL_DIR
        try {
            $venvArgs = @('venv', '--allow-existing', '--relocatable', '--python', '3.12', $venvPath)
            if ($pythonFound) {
                $venvArgs += '--no-python-downloads'
            } else {
                $managedPythonPath = Join-Path $runtimePath 'python'
                Assert-LocalDirectory $managedPythonPath
                $env:UV_PYTHON_INSTALL_DIR = $managedPythonPath
            }
            Write-Host 'Preparing the project Python 3.12 environment.'
            Invoke-CheckedCommand $uv.Source ($uvArgs + $venvArgs) 'Python environment creation'
        } finally {
            $env:UV_PYTHON_INSTALL_DIR = $previousInstallDir
        }
    }

    Write-Host 'Installing the locked Python dependencies.'
    $installArgs = $uvArgs + @('pip', 'install', '--python', $pythonPath, '-r', $requirementsLock)
    if ($state -eq 12) {
        $installArgs += '--reinstall'
    }
    Invoke-CheckedCommand $uv.Source $installArgs 'Backend dependency installation'
    $state = Get-BackendState
    if ($state -ne 0) {
        throw "Backend dependencies could not be verified (check code $state)."
    }
}

function Get-SupportedNodePath {
    $node = Get-Command node.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $node) {
        throw 'Install Node.js 20.19+ in the 20.x series, or Node.js 22.12+, and put node.exe on PATH to prepare the frontend.'
    }
    $reportedVersion = & $node.Source --version
    [version]$nodeVersion = $null
    if ($LASTEXITCODE -ne 0 -or
        -not [version]::TryParse(([string]$reportedVersion).TrimStart('v'), [ref]$nodeVersion) -or
        ($nodeVersion -lt [version]'20.19.0') -or
        ($nodeVersion.Major -ge 21 -and $nodeVersion -lt [version]'22.12.0')) {
        throw 'This project requires Node.js 20.19+ in the 20.x series, or Node.js 22.12+.'
    }
    return $node.Source
}

function Test-FrontendDependencies([string]$NodePath, [string]$VitePath) {
    if (-not (Test-Path -LiteralPath $VitePath -PathType Leaf)) { return $false }
    $ErrorActionPreference = 'Continue'
    $nodeProbe | & $NodePath - $frontendPath 2>$null | Out-Null
    if ($LASTEXITCODE -ne 0) { return $false }
    & $NodePath $VitePath --version 2>$null | Out-Null
    return $LASTEXITCODE -eq 0
}

function Install-Frontend([string]$NodePath) {
    $vitePath = Join-Path $frontendPath 'node_modules\vite\bin\vite.js'
    if (Test-FrontendDependencies $NodePath $vitePath) { return }

    Assert-LocalDirectory (Join-Path $frontendPath 'node_modules')
    $npm = Get-Command npm.cmd -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $npm) {
        throw 'npm.cmd is required to install the frontend dependencies. Confirm that npm is installed with Node.js and on PATH.'
    }
    Write-Host 'Installing the locked frontend dependencies.'
    $npmCache = Join-Path $runtimePath 'npm-cache'
    Assert-LocalDirectory $npmCache
    $previousNpmCache = $env:npm_config_cache
    Push-Location -LiteralPath $frontendPath
    try {
        $env:npm_config_cache = $npmCache
        Invoke-CheckedCommand $npm.Source @(
            'ci', '--include=dev', '--include=optional', '--no-audit', '--no-fund'
        ) 'Frontend dependency installation'
    } finally {
        $env:npm_config_cache = $previousNpmCache
        Pop-Location
    }
    if (-not (Test-FrontendDependencies $NodePath $vitePath)) {
        throw 'Frontend dependencies could not be verified after npm ci.'
    }
}

if (-not (Test-Path -LiteralPath $requirementsLock -PathType Leaf)) {
    throw "Required backend lockfile is missing at $requirementsLock."
}
if (-not $BackendOnly -and -not (Test-Path -LiteralPath (Join-Path $frontendPath 'package-lock.json') -PathType Leaf)) {
    throw "Required frontend lockfile is missing in $frontendPath."
}
Assert-LocalDirectory $runtimePath
[IO.Directory]::CreateDirectory($runtimePath) | Out-Null
try {
    $setupLock = [IO.File]::Open((Join-Path $runtimePath 'setup.lock'), 'OpenOrCreate', 'ReadWrite', 'None')
} catch [IO.IOException] {
    throw 'Another dependency setup is already running for this project. Retry setup after it finishes.'
}
try {
    if (-not $BackendOnly) { $nodePath = Get-SupportedNodePath }
    Install-Backend
    if (-not $BackendOnly) { Install-Frontend $nodePath }
} finally {
    $setupLock.Dispose()
}
