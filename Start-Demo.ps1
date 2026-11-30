[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$SubscriptionId,
    [Parameter(Mandatory)][string]$ResourceGroupName,
    [string]$Location = 'swedencentral',
    [ValidatePattern('^[a-z][a-z0-9-]{2,23}$')][string]$NamePrefix = 'mortgage-demo',
    [switch]$AllowResourceCreation,
    [switch]$AllowBillableCalls
)
$ErrorActionPreference = 'Stop'
if (-not $AllowResourceCreation -or -not $AllowBillableCalls) {
    throw 'Specify both -AllowResourceCreation and -AllowBillableCalls to authorize the end-to-end Azure demo.'
}
& (Join-Path $PSScriptRoot 'New-MockPackage.ps1')
& (Join-Path $PSScriptRoot 'Test-Demo.ps1')
& (Join-Path $PSScriptRoot 'Deploy-Infrastructure.ps1') -SubscriptionId $SubscriptionId `
    -ResourceGroupName $ResourceGroupName -Location $Location -NamePrefix $NamePrefix -AllowResourceCreation
& (Join-Path $PSScriptRoot 'Invoke-ClassifierExperiment.ps1') -AllowBillableCalls
