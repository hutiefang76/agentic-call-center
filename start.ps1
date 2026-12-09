param(
    [switch]$Lite,
    [switch]$LiteWeb,
    [ValidateSet('Auto', 'Mirror', 'Proxy', 'Official')][string]$DownloadRoute,
    [int]$BackendPort,
    [int]$FrontendPort
)

& (Join-Path $PSScriptRoot 'deploy\windows\start.ps1') @PSBoundParameters
