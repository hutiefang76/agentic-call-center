param(
    [switch]$Lite,
    [switch]$LiteWeb,
    [int]$BackendPort,
    [int]$FrontendPort
)

& (Join-Path $PSScriptRoot 'scripts\windows\start.ps1') @PSBoundParameters
