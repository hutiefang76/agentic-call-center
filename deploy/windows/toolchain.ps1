# Project-local bootstrap artifacts. The UV wheels use the official PyPI hashes;
# Node ZIP hashes are from the signed checksums in the Node.js 24.21.0 release.
function Get-ToolchainArtifact([string]$Name) {
    $architecture = [System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture.ToString()
    if ($architecture -notin 'X64', 'Arm64') {
        throw "This project provides Windows toolchain downloads for x64 and ARM64 (detected $architecture)."
    }

    if ($Name -eq 'uv') {
        $release = if ($architecture -eq 'Arm64') {
            @{
                Package = 'd1/c1/6c34f305d24ad902bf4307b00d1002205dbd08f59fc04dbe82ddd705b229/uv-0.13.13-py3-none-win_arm64.whl'
                Sha256 = '126fb0b32079248bd3973834a04600d1c36e9c4dc7b8f8234922f604bb602caa'
            }
        } else {
            @{
                Package = '59/e9/646732e4df8bf1bae092fc6ec6ba7342e761765e21be7abc9407d55d7212/uv-0.13.13-py3-none-win_amd64.whl'
                Sha256 = '1ea07f3b99c765389a9373b132d221da89fe592571a10c561a7f0571c5a2292f'
            }
        }
        return @{
            Version = '0.13.13'
            Official = "https://files.pythonhosted.org/packages/$($release.Package)"
            Mirror = "https://mirrors.nju.edu.cn/pypi/web/packages/$($release.Package)"
            Payload = 'uv-0.13.13.data\scripts'
            Sha256 = $release.Sha256
        }
    }

    $payload = 'node-v24.21.0-win-' + $architecture.ToLowerInvariant()
    return @{
        Version = '24.21.0'
        Official = "https://nodejs.org/dist/v24.21.0/$payload.zip"
        Mirror = "https://mirrors.nju.edu.cn/nodejs-release/v24.21.0/$payload.zip"
        Payload = $payload
        Sha256 = if ($architecture -eq 'Arm64') {
            '8779b1bde1d39f8d420e3b57aa657b39891af434d3de44a919044cec06785921'
        } else {
            '158f7685b44de51f6c0df1d153526cbcd3e1bc739a8dfc607721cef75de9e541'
        }
    }
}

function Assert-ToolchainDirectory([string]$Path) {
    for ($directory = [IO.DirectoryInfo]::new($Path); $directory; $directory = $directory.Parent) {
        $item = Get-Item -LiteralPath $directory.FullName -Force -ErrorAction SilentlyContinue
        if ($item -and (-not $item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint))) {
            throw "Expected a regular project directory at $($directory.FullName)."
        }
    }
}

function Get-ToolchainExecutable([string]$Name, [string]$Directory) {
    Assert-ToolchainDirectory $Directory
    $executable = Join-Path $Directory "$Name.exe"
    $required = @($executable)
    if ($Name -eq 'node') {
        $required += Join-Path $Directory 'npm.cmd'
        $required += Join-Path $Directory 'node_modules\npm\bin\npm-cli.js'
    }
    foreach ($path in $required) {
        Assert-ToolchainDirectory ([IO.Path]::GetDirectoryName($path))
        $file = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
        if (-not $file -or $file.PSIsContainer -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $file.Length -le 0) {
            return $null
        }
    }
    return $executable
}

function Get-LocalBootstrapTool {
    param(
        [Parameter(Mandatory)][ValidateSet('uv', 'node')][string]$Name,
        [Parameter(Mandatory)][string]$RuntimePath
    )
    $name = $Name.ToLowerInvariant()
    $directory = Join-Path ([IO.Path]::GetFullPath($RuntimePath)) "toolchain\$name"
    return Get-ToolchainExecutable $name $directory
}

function Receive-ToolchainArchive([string]$Name, [hashtable]$Artifact, [object]$Plan, [string]$Archive) {
    $curl = Get-Command curl.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $curl) { throw 'Windows curl.exe is required to download the project toolchain.' }

    $argsForCurl = @(
        '--disable', '--fail', '--silent', '--location', '--proto', '=https', '--proto-redir', '=https',
        '--connect-timeout', '15', '--max-time', '480', '--retry', '1', '--output', $Archive
    )
    $url = $Artifact.Official
    $proxyConfig = $null
    switch ($Plan.Route) {
        'Mirror' {
            $url = $Artifact.Mirror
            $argsForCurl += @('--noproxy', '*')
        }
        'Official' { $argsForCurl += @('--noproxy', '*') }
        'Proxy' {
            [uri]$proxy = $null
            if (-not [uri]::TryCreate([string]$Plan.Proxy, [UriKind]::Absolute, [ref]$proxy) -or
                $proxy.Scheme -notin 'http', 'https', 'socks5', 'socks5h' -or -not $proxy.Host) {
                throw 'The approved download route did not provide a supported proxy address.'
            }
            # Override NO_PROXY without passing an empty native argument through PowerShell 5.1.
            $argsForCurl += @('--noproxy', '.invalid')
            if ($proxy.UserInfo) {
                # Keep authenticated proxy URLs off the process command line.
                $proxyConfig = 'proxy = "' + $proxy.AbsoluteUri.Replace('\', '\\').Replace('"', '\"') + '"'
                $argsForCurl += @('--config', '-')
            } else {
                $argsForCurl += @('--proxy', $proxy.AbsoluteUri)
            }
        }
        default { throw 'Expected a Mirror, Official or approved Proxy download route.' }
    }

    Write-Host "Downloading $Name $($Artifact.Version) for this project ($($Plan.Route))."
    $argsForCurl += $url
    $ErrorActionPreference = 'Continue'
    if ($proxyConfig) {
        $proxyConfig | & $curl.Source @argsForCurl 2>$null | Out-Null
    } else {
        & $curl.Source @argsForCurl 2>$null | Out-Null
    }
    if ($LASTEXITCODE -ne 0) {
        throw "Download of $Name failed on the $($Plan.Route) route (curl exit code $LASTEXITCODE)."
    }
}

function Remove-ToolchainStaging([string]$ToolchainPath, [string]$Name) {
    $stage = Join-Path $ToolchainPath ".$Name-install"
    Assert-ToolchainDirectory $stage
    if (-not (Test-Path -LiteralPath $stage)) { return }

    $resolved = (Resolve-Path -LiteralPath $stage).Path
    if ($resolved -ine $stage) { throw "Unexpected toolchain staging path at $stage." }
    if (Get-ChildItem -LiteralPath $resolved -Force -Recurse -Attributes ReparsePoint | Select-Object -First 1) {
        throw "Toolchain staging contains a reparse point at $stage."
    }
    Remove-Item -LiteralPath $resolved -Recurse -Force
}

function Install-ProjectTool {
    param(
        [Parameter(Mandatory)][ValidateSet('uv', 'node')][string]$Name,
        [Parameter(Mandatory)][string]$RuntimePath,
        [Parameter(Mandatory)][object]$Plan
    )
    $ErrorActionPreference = 'Stop'
    $name = $Name.ToLowerInvariant()
    $toolchainPath = Join-Path ([IO.Path]::GetFullPath($RuntimePath)) 'toolchain'
    $target = Join-Path $toolchainPath $name
    $existing = Get-ToolchainExecutable $name $target
    if ($existing) { return $existing }

    $artifact = Get-ToolchainArtifact $name
    [void][IO.Directory]::CreateDirectory($toolchainPath)
    $lockPath = Join-Path $toolchainPath ".$name.lock"
    $lockItem = Get-Item -LiteralPath $lockPath -Force -ErrorAction SilentlyContinue
    if ($lockItem -and ($lockItem.PSIsContainer -or ($lockItem.Attributes -band [IO.FileAttributes]::ReparsePoint))) {
        throw "Expected a regular toolchain lock file at $lockPath."
    }
    try {
        $lock = [IO.File]::Open($lockPath, 'OpenOrCreate', 'ReadWrite', 'None')
    } catch [IO.IOException] {
        throw "Could not acquire the project installation lock for $name. Check for another setup running."
    }
    try {
        $existing = Get-ToolchainExecutable $name $target
        if ($existing) { return $existing }
        if (Test-Path -LiteralPath $target) {
            throw "The existing $name directory is incomplete. Move it aside before retrying: $target"
        }

        Remove-ToolchainStaging $toolchainPath $name
        $stage = Join-Path $toolchainPath ".$name-install"
        [void][IO.Directory]::CreateDirectory($stage)
        try {
            $archive = Join-Path $stage 'download.zip'
            Receive-ToolchainArchive $name $artifact $Plan $archive
            if ((Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash -ine $artifact.Sha256) {
                throw "The $name download failed SHA-256 verification."
            }

            Add-Type -AssemblyName System.IO.Compression.FileSystem
            $unpacked = Join-Path $stage 'unpacked'
            [IO.Compression.ZipFile]::ExtractToDirectory($archive, $unpacked)
            $payload = Join-Path $unpacked $artifact.Payload
            if (-not (Get-ToolchainExecutable $name $payload)) {
                throw "The verified $name archive is missing required tool files."
            }
            if ($name -eq 'uv') {
                $metadataName = "uv-$($artifact.Version).dist-info"
                [IO.Directory]::Move((Join-Path $unpacked $metadataName), (Join-Path $payload $metadataName))
            }
            # Same-volume move publishes the complete and verified installation at once.
            [IO.Directory]::Move($payload, $target)
        } finally {
            Remove-ToolchainStaging $toolchainPath $name
        }
        return Get-ToolchainExecutable $name $target
    } finally {
        $lock.Dispose()
    }
}
