function ConvertTo-DependencyProxy([string]$Address) {
    if ([string]::IsNullOrWhiteSpace($Address)) { return }
    $address = $Address.Trim()
    if ($address -notmatch '^[a-z][a-z0-9+.-]*://') { $address = "http://$address" }
    [uri]$candidate = $null
    if ([uri]::TryCreate($address, [UriKind]::Absolute, [ref]$candidate) -and
        $candidate.Scheme -in @('http', 'https') -and $candidate.Host -and
        $candidate.AbsolutePath -eq '/' -and -not $candidate.Query -and -not $candidate.Fragment -and
        $candidate.Port -gt 0) {
        return $candidate
    }
}

function Test-DependencyProxyPort([uri]$Proxy, [int]$TimeoutMs) {
    $family = if ($Proxy.HostNameType -eq [UriHostNameType]::IPv6) {
        [Net.Sockets.AddressFamily]::InterNetworkV6
    } else {
        [Net.Sockets.AddressFamily]::InterNetwork
    }
    $client = [Net.Sockets.TcpClient]::new($family)
    try {
        $connection = $client.ConnectAsync($Proxy.DnsSafeHost, $Proxy.Port)
        return $connection.Wait($TimeoutMs) -and $client.Connected
    } catch {
        return $false
    } finally {
        $client.Dispose()
    }
}

function Get-DependencySystemProxy {
    $settings = Get-ItemProperty -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -ErrorAction SilentlyContinue
    if ($settings.ProxyEnable -ne 1 -or -not $settings.ProxyServer) { return }
    $entries = ([string]$settings.ProxyServer).Split(';')
    foreach ($scheme in @('https', 'http')) {
        foreach ($entry in $entries) {
            if ($entry -match "^\s*${scheme}\s*=\s*(.+)$") { $Matches[1] }
        }
    }
    foreach ($entry in $entries) {
        if ($entry -notlike '*=*') { $entry }
    }
}

function Get-DependencyClashProxy {
    $processes = @(Get-Process -Name @(
        'clash', 'clash-meta', 'clash-win64', 'mihomo', 'verge-mihomo', 'clash-verge', 'clash-nyanpasu'
    ) -ErrorAction SilentlyContinue)
    if (-not $processes -or -not (Get-Command Get-NetTCPConnection -ErrorAction SilentlyContinue)) { return }
    foreach ($listener in (Get-NetTCPConnection -State Listen -LocalPort 7897,7890 -ErrorAction SilentlyContinue)) {
        if ($listener.OwningProcess -notin $processes.Id) { continue }
        if ($listener.LocalAddress -in @('127.0.0.1', '0.0.0.0')) {
            "http://127.0.0.1:$($listener.LocalPort)"
        } elseif ($listener.LocalAddress -in @('::1', '::')) {
            "http://[::1]:$($listener.LocalPort)"
        }
    }
}

function Find-DependencyProxy {
    $addresses = @($env:HTTPS_PROXY, $env:ALL_PROXY, $env:HTTP_PROXY)
    $addresses += @(Get-DependencySystemProxy)
    $addresses += @(Get-DependencyClashProxy)
    foreach ($address in ($addresses | Select-Object -Unique)) {
        $proxy = ConvertTo-DependencyProxy $address
        if ($proxy -and (-not $proxy.IsLoopback -or (Test-DependencyProxyPort $proxy 300))) {
            return $proxy
        }
    }
}

function Test-DependencyPromptAvailable {
    try {
        return [Environment]::UserInteractive -and $Host.Name -eq 'ConsoleHost' -and
            -not [Console]::IsInputRedirected -and $env:CI -notmatch '^(1|true|yes)$' -and
            -not ([Environment]::GetCommandLineArgs() -match '^-(?:NonI|NonInteractive)$')
    } catch {
        return $false
    }
}

function Get-DependencyDownloadPlan {
    param(
        [ValidateSet('Auto', 'Mirror', 'Proxy', 'Official')][string]$Route = 'Auto',
        [string[]]$Items = @()
    )

    Write-Host 'Dependency downloads may be smaller if files are already cached:'
    foreach ($item in $Items) { Write-Host "  - $item" }

    $proxy = $null
    $selected = 'Mirror'
    if ($Route -eq 'Official') {
        $selected = 'Official'
    } elseif ($Route -in @('Auto', 'Proxy')) {
        $proxy = Find-DependencyProxy
        if ($Route -eq 'Proxy' -and -not $proxy) {
            throw 'No usable HTTP or HTTPS proxy was found for dependency downloads.'
        }
        $approved = $Route -eq 'Proxy'
        if ($proxy -and $Route -eq 'Auto') {
            if (Test-DependencyPromptAvailable) {
                try {
                    $approved = (Read-Host 'Allow the existing proxy for this dependency download? [y/N]') -match '^(y|yes)$'
                } catch {
                    Write-Host 'Proxy confirmation was unavailable. Using domestic mirrors directly.'
                }
            } else {
                Write-Host 'A proxy was detected. Using domestic mirrors directly because interactive confirmation is unavailable.'
            }
        }
        if ($approved) {
            if ($proxy.IsLoopback -or (Test-DependencyProxyPort $proxy 1500)) {
                $selected = 'Proxy'
            } elseif ($Route -eq 'Proxy') {
                throw 'The configured proxy port is unreachable. Choose Mirror or restore the proxy before retrying.'
            } else {
                Write-Host 'The configured proxy port is unreachable. Using domestic mirrors directly.'
            }
        }
    }

    $plan = [pscustomobject]@{
        Route = $selected
        Proxy = $null
        PythonIndex = 'https://pypi.org/simple'
        NpmRegistry = 'https://registry.npmjs.org'
        PythonInstallMirror = 'https://github.com/astral-sh/python-build-standalone/releases/download'
    }
    switch ($selected) {
        'Mirror' {
            Write-Host 'Download route: domestic mirrors, direct.'
            $plan.PythonIndex = 'https://pypi.tuna.tsinghua.edu.cn/simple'
            $plan.NpmRegistry = 'https://registry.npmmirror.com'
            $plan.PythonInstallMirror = 'https://mirrors.nju.edu.cn/github-release/astral-sh/python-build-standalone'
        }
        'Proxy' {
            Write-Host 'Download route: official sources through the approved proxy.'
            $plan.Proxy = $proxy.AbsoluteUri.TrimEnd('/')
        }
        'Official' { Write-Host 'Download route: official sources, direct.' }
    }
    return $plan
}

function Invoke-DependencyDownload {
    param(
        [Parameter(Mandatory = $true)]$Plan,
        [Parameter(Mandatory = $true)][scriptblock]$Action
    )
    $bypass = if ($Plan.Proxy) { 'localhost,127.0.0.1,::1' } else { '*' }
    $settings = @{
        HTTP_PROXY = $Plan.Proxy
        HTTPS_PROXY = $Plan.Proxy
        ALL_PROXY = $Plan.Proxy
        NO_PROXY = $bypass
        UV_DEFAULT_INDEX = $Plan.PythonIndex
        UV_INDEX_URL = $null
        UV_INDEX = $null
        UV_EXTRA_INDEX_URL = $null
        UV_PYTHON_INSTALL_MIRROR = $Plan.PythonInstallMirror
        npm_config_registry = $Plan.NpmRegistry
        npm_config_replace_registry_host = 'npmjs'
        npm_config_proxy = $Plan.Proxy
        npm_config_https_proxy = $Plan.Proxy
        npm_config_noproxy = $bypass
    }
    $previous = @{}
    foreach ($name in $settings.Keys) {
        $previous[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
    }
    try {
        foreach ($name in $settings.Keys) {
            [Environment]::SetEnvironmentVariable($name, $settings[$name], 'Process')
        }
        & $Action
    } finally {
        foreach ($name in $previous.Keys) {
            [Environment]::SetEnvironmentVariable($name, $previous[$name], 'Process')
        }
    }
}
