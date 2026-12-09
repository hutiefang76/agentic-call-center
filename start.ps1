param(
    [switch]$Lite,
    [switch]$LiteWeb,
    [int]$BackendPort,
    [int]$FrontendPort
)

& (Join-Path $PSScriptRoot 'deploy\windows\start.ps1') @PSBoundParameters
