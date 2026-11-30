[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$SubscriptionId,
    [Parameter(Mandatory)][string]$ResourceGroupName,
    [string]$Location = 'swedencentral',
    [ValidatePattern('^[a-z][a-z0-9-]{2,23}$')][string]$NamePrefix = 'mortgage-demo',
    [ValidateRange(1, 24)][int]$SasLifetimeHours = 2,
    [switch]$AllowResourceCreation,
    [switch]$Preview
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
if (-not (Get-Command az -ErrorAction SilentlyContinue)) {
    throw 'Azure CLI is required. Install it, run az login, and rerun this script.'
}
if (-not $AllowResourceCreation -and -not $Preview) {
    throw 'Specify -AllowResourceCreation to authorize creating/updating billable Azure resources, or -Preview.'
}

function Invoke-AzureJson {
    param([string[]]$Arguments)
    $text = & az @Arguments --only-show-errors --output json
    if ($LASTEXITCODE -ne 0) { throw "Azure CLI failed for $($Arguments[0]) $($Arguments[1]); no success assumed." }
    if (-not $text) { throw 'Azure CLI returned no JSON output.' }
    return (($text -join "`n") | ConvertFrom-Json)
}

# Every command is subscription-scoped; do not change the caller's active subscription.
$account = Invoke-AzureJson @('account', 'show', '--subscription', $SubscriptionId)
if ($account.environmentName -ne 'AzureCloud') { throw 'This demo supports public Azure only.' }
$operator = Invoke-AzureJson @('rest', '--method', 'get', '--url', 'https://graph.microsoft.com/v1.0/me?$select=id',
    '--subscription', $SubscriptionId)
$principalId = [string]$operator.id
if ($principalId -notmatch '^[0-9a-fA-F-]{36}$') { throw 'Unable to resolve the signed-in operator object ID.' }
$template = Join-Path $PSScriptRoot 'infra\main.bicep'
$parameters = @("location=$Location", "namePrefix=$NamePrefix", "operatorPrincipalId=$principalId")
$groupExists = & az group exists --name $ResourceGroupName --subscription $SubscriptionId --only-show-errors --output tsv
if ($LASTEXITCODE -ne 0) { throw 'Unable to check the target resource group.' }
if ($Preview) {
    if (($groupExists -join '').Trim() -ne 'true') {
        throw 'Preview requires an existing resource group; no resources were created.'
    }
    & az deployment group what-if --resource-group $ResourceGroupName --subscription $SubscriptionId `
        --template-file $template --parameters @parameters --only-show-errors
    if ($LASTEXITCODE -ne 0) { throw 'Infrastructure preview failed.' }
    return
}
if (($groupExists -join '').Trim() -ne 'true') {
    $null = Invoke-AzureJson @('group', 'create', '--name', $ResourceGroupName, '--location', $Location, '--subscription', $SubscriptionId)
}
$deploymentName = 'mortgage-demo-' + [DateTime]::UtcNow.ToString('yyyyMMddHHmmss')
$deployment = Invoke-AzureJson (@('deployment', 'group', 'create', '--resource-group', $ResourceGroupName,
    '--subscription', $SubscriptionId, '--name', $deploymentName, '--template-file', $template, '--parameters') + $parameters)
$outputs = $deployment.properties.outputs
$diName = [string]$outputs.documentIntelligenceName.value
$storageName = [string]$outputs.storageAccountName.value
$containerName = [string]$outputs.trainingContainerName.value
Write-Output "Deployed Document Intelligence S0: $diName"
Write-Output "Private training container: $storageName/$containerName"
$storage = Invoke-AzureJson @('storage', 'account', 'show', '--name', $storageName,
    '--resource-group', $ResourceGroupName, '--subscription', $SubscriptionId)
if ($storage.publicNetworkAccess -eq 'Disabled') {
    throw 'Infrastructure deployed, but storage public network access is disabled. Run from an approved private-network path with service-access configuration, or obtain an administrator-approved network exception. No training was submitted; subscription controls were not changed.'
}
$expiry = [DateTime]::UtcNow.AddHours($SasLifetimeHours).ToString('yyyy-MM-ddTHH:mmZ')
$sas = $null
for ($attempt = 1; $attempt -le 10; $attempt++) {
    $sas = & az storage container generate-sas --account-name $storageName --name $containerName `
        --permissions racwl --expiry $expiry --https-only --auth-mode login --as-user --subscription $SubscriptionId `
        --only-show-errors --output tsv
    if ($LASTEXITCODE -eq 0 -and $sas) { break }
    if ($attempt -eq 10) { throw 'Unable to generate user-delegation SAS after waiting for RBAC propagation.' }
    Write-Warning 'User-delegation SAS is not available yet; retrying after 30 seconds for RBAC propagation.'
    Start-Sleep -Seconds 30
}
$token = Invoke-AzureJson @('account', 'get-access-token', '--resource', 'https://cognitiveservices.azure.com',
    '--subscription', $SubscriptionId)
if (-not $token.accessToken) { throw 'No Entra access token was returned.' }
$env:DI_ENDPOINT = [string]$outputs.documentIntelligenceEndpoint.value
$env:DI_ACCESS_TOKEN = [string]$token.accessToken
$env:DI_KEY = $null
$env:DI_TRAINING_CONTAINER_SAS = [string]$outputs.trainingContainerUrl.value + '?' + ($sas -join '').Trim()
Write-Output "DI_ENDPOINT, DI_ACCESS_TOKEN, and DI_TRAINING_CONTAINER_SAS configured for this PowerShell process; user-delegation SAS expires $expiry UTC."
Write-Output 'No tokens were written to disk or account keys requested. Azure resources persist until explicitly removed.'
