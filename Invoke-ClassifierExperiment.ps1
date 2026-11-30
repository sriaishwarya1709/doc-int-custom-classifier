[CmdletBinding()]
param(
    [string]$Endpoint = $env:DI_ENDPOINT,
    [string]$ClassifierId = ('mortgage-demo-' + [DateTime]::UtcNow.ToString('yyyyMMddHHmmss') + '-' + [Guid]::NewGuid().ToString('N').Substring(0, 6)),
    [string]$DemoDirectory = (Join-Path $PSScriptRoot 'demo'),
    [switch]$UseExistingClassifier,
    [switch]$AllowBillableCalls,
    [ValidateRange(1, 120)][int]$TimeoutMinutes = 30,
    [ValidateRange(0, 1)][double]$ReviewThreshold = 0.8
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'MortgageDemo.ps1')
if (-not $AllowBillableCalls) { throw 'Specify -AllowBillableCalls to authorize Azure requests.' }
if (-not $Endpoint -or (-not $env:DI_ACCESS_TOKEN -and -not $env:DI_KEY)) {
    throw 'Configure DI_ENDPOINT and DI_ACCESS_TOKEN (or DI_KEY for an existing key-enabled resource) locally before running.'
}
$endpointUri = [uri]$Endpoint
if ($endpointUri.Scheme -ne 'https' -or $endpointUri.Query -or $endpointUri.UserInfo -or
    $endpointUri.AbsolutePath -ne '/' -or
    $endpointUri.Host -notmatch '^[a-zA-Z0-9-]+\.(cognitiveservices\.azure\.com|api\.cognitive\.microsoft\.com)$') {
    throw 'Use the HTTPS root endpoint of your public Azure Document Intelligence resource.'
}
if ($ClassifierId -notmatch '^[a-zA-Z0-9][a-zA-Z0-9._~-]{1,63}$') { throw 'Invalid classifier ID.' }
$Endpoint = $Endpoint.TrimEnd('/')
$headers = @{}
if ($env:DI_ACCESS_TOKEN) { $headers.Authorization = "Bearer $($env:DI_ACCESS_TOKEN)" }
else { $headers['Ocp-Apim-Subscription-Key'] = $env:DI_KEY }
$apiVersion = '2024-11-30'
$packagePath = Join-Path $DemoDirectory 'mortgage-package.pdf'
if (-not (Test-Path $packagePath)) { throw 'Run New-MockPackage.ps1 first.' }
$runDirectory = Join-Path (Join-Path $DemoDirectory 'runs') ([Guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($runDirectory)

function Protect-DiErrorText {
    param([string]$Text)
    if ($env:DI_KEY) { $Text = $Text.Replace($env:DI_KEY, '[redacted key]') }
    if ($env:DI_ACCESS_TOKEN) { $Text = $Text.Replace($env:DI_ACCESS_TOKEN, '[redacted token]') }
    if ($env:DI_TRAINING_CONTAINER_SAS) {
        $Text = $Text.Replace($env:DI_TRAINING_CONTAINER_SAS, '[redacted training URL]')
        $sasQuery = ([uri]$env:DI_TRAINING_CONTAINER_SAS).Query.TrimStart('?')
        if ($sasQuery) { $Text = $Text.Replace($sasQuery, '[redacted SAS]') }
    }
    return $Text
}

function Wait-DiOperation {
    param([string]$OperationUrl)
    $uri = [uri]$OperationUrl
    if ($uri.Scheme -ne 'https' -or $uri.Authority -ne $endpointUri.Authority -or $uri.UserInfo) {
        throw 'Refusing to send credentials to an operation URL outside the selected resource.'
    }
    $deadline = [DateTime]::UtcNow.AddMinutes($TimeoutMinutes)
    do {
        $response = Invoke-WebRequest -UseBasicParsing -Uri $OperationUrl -Headers $headers -TimeoutSec 120
        $operation = $response.Content | ConvertFrom-Json
        switch ($operation.status) {
            'succeeded' { return $operation }
            'failed' {
                $details = Protect-DiErrorText ($operation.error | ConvertTo-Json -Depth 10 -Compress)
                throw "Azure operation failed: $details"
            }
            'canceled' { throw 'Azure operation was canceled.' }
            'cancelled' { throw 'Azure operation was cancelled.' }
            'running' {}
            'notStarted' {}
            default { throw "Unexpected Azure operation status: $($operation.status)" }
        }
        if ([DateTime]::UtcNow -ge $deadline) { throw 'Azure polling timed out; the service operation may still be running.' }
        $delay = 3
        $retryHeader = [string]$response.Headers['Retry-After']
        $retrySeconds = 0
        if ([int]::TryParse($retryHeader, [ref]$retrySeconds)) { $delay = [Math]::Min(60, [Math]::Max(1, $retrySeconds)) }
        Start-Sleep -Seconds $delay
    } while ($true)
}

if (-not $UseExistingClassifier) {
    if (-not $env:DI_TRAINING_CONTAINER_SAS) { throw 'Configure DI_TRAINING_CONTAINER_SAS locally for training.' }
    $container = [uri]$env:DI_TRAINING_CONTAINER_SAS
    if ($container.Scheme -ne 'https' -or $container.Host -notmatch '^[a-z0-9]+\.blob\.core\.windows\.net$' -or
        $container.AbsolutePath -notmatch '^/[^/]+/?$' -or -not $container.Query -or $container.UserInfo) {
        throw 'Training URL must be an existing public-Azure HTTPS blob container with a SAS query.'
    }
    $prefix = "$ClassifierId/"
    $manifest = @((Get-Content (Join-Path $DemoDirectory 'training-manifest.json') -Raw | ConvertFrom-Json))
    $docTypes = @{}
    foreach ($group in ($manifest | Group-Object docType)) {
        if ($group.Count -lt 5) { throw "At least five samples required for $($group.Name)." }
        $docTypes[$group.Name] = @{
            azureBlobSource = @{ containerUrl = $env:DI_TRAINING_CONTAINER_SAS; prefix = "$prefix$($group.Name)/" }
        }
    }
    foreach ($sample in $manifest) {
        $localPath = Join-Path (Join-Path $DemoDirectory 'training') $sample.file.Replace('/', '\')
        $blobPath = (($prefix + $sample.file).Split('/') | ForEach-Object { [uri]::EscapeDataString($_) }) -join '/'
        $uploadUrl = $container.GetLeftPart([UriPartial]::Path).TrimEnd('/') + '/' + $blobPath + $container.Query
        try {
            $null = Invoke-WebRequest -UseBasicParsing -Uri $uploadUrl -Method Put -InFile $localPath `
                -ContentType 'application/pdf' -Headers @{
                    'x-ms-blob-type' = 'BlockBlob'; 'x-ms-version' = '2023-11-03'; 'If-None-Match' = '*'
                } -TimeoutSec 120
        }
        catch {
            # Do not echo a request URI containing the storage SAS.
            throw "Training upload failed for $($sample.file). Check the container SAS, permissions, and connectivity; no classifier was submitted."
        }
        # Classifier training consumes Layout REST results, not PDFs alone.
        Write-Output "Preparing Layout training data for $($sample.file)."
        $layoutBody = @{
            base64Source = [Convert]::ToBase64String([IO.File]::ReadAllBytes($localPath))
        } | ConvertTo-Json -Compress
        $layoutResponse = Invoke-WebRequest -UseBasicParsing -Method Post `
            -Uri "$Endpoint/documentintelligence/documentModels/prebuilt-layout:analyze?api-version=$apiVersion" `
            -Headers $headers -ContentType 'application/json' -Body $layoutBody -TimeoutSec 120
        $layoutOperationUrl = [string]$layoutResponse.Headers['Operation-Location']
        if (-not $layoutOperationUrl) { throw 'Layout response did not include Operation-Location.' }
        $layoutResult = Wait-DiOperation $layoutOperationUrl
        $layoutJson = $layoutResult | ConvertTo-Json -Depth 100
        $ocrUploadUrl = $container.GetLeftPart([UriPartial]::Path).TrimEnd('/') + '/' + $blobPath + '.ocr.json' + $container.Query
        try {
            $null = Invoke-WebRequest -UseBasicParsing -Uri $ocrUploadUrl -Method Put `
                -Body ([Text.Encoding]::UTF8.GetBytes($layoutJson)) -ContentType 'application/json' -Headers @{
                    'x-ms-blob-type' = 'BlockBlob'; 'x-ms-version' = '2023-11-03'; 'If-None-Match' = '*'
                } -TimeoutSec 120
        }
        catch {
            throw "Layout training-result upload failed for $($sample.file). Check storage permissions and connectivity; no classifier was submitted."
        }
    }
    $body = @{
        classifierId = $ClassifierId
        description = 'Synthetic mortgage classification and document-boundary experiment'
        docTypes = $docTypes
    } | ConvertTo-Json -Depth 10
    Write-Output "Building classifier $ClassifierId from $($manifest.Count) synthetic documents."
    try {
        $response = Invoke-WebRequest -UseBasicParsing -Method Post `
            -Uri "$Endpoint/documentintelligence/documentClassifiers:build?api-version=$apiVersion" `
            -Headers $headers -ContentType 'application/json' -Body $body -TimeoutSec 120
    }
    catch {
        $details = $_.Exception.Message
        if ($_.ErrorDetails) { $details = $_.ErrorDetails.Message }
        throw "Classifier build request failed: $(Protect-DiErrorText $details)"
    }
    $operationUrl = [string]$response.Headers['Operation-Location']
    if (-not $operationUrl) { throw 'Build response did not include Operation-Location.' }
    $null = Wait-DiOperation $operationUrl
    # Build responses may echo training source URLs; persist only non-secret metadata.
    @{ status = 'succeeded'; classifierId = $ClassifierId; trainingDocumentCount = $manifest.Count;
        completedUtc = [DateTime]::UtcNow.ToString('o') } |
        ConvertTo-Json | Set-Content (Join-Path $runDirectory 'build-result.json') -Encoding UTF8
}

# REST calls use split=auto; splitMode is the SDK option name.
$analyzeUrl = "$Endpoint/documentintelligence/documentClassifiers/${ClassifierId}:analyze?api-version=$apiVersion&split=auto"
$body = @{ base64Source = [Convert]::ToBase64String([IO.File]::ReadAllBytes($packagePath)) } | ConvertTo-Json -Compress
Write-Output 'Classifying the entire package in one request with automatic document splitting.'
$response = Invoke-WebRequest -UseBasicParsing -Method Post -Uri $analyzeUrl -Headers $headers `
    -ContentType 'application/json' -Body $body -TimeoutSec 120
$operationUrl = [string]$response.Headers['Operation-Location']
if (-not $operationUrl) { throw 'Classification response did not include Operation-Location.' }
$result = Wait-DiOperation $operationUrl
$result | ConvertTo-Json -Depth 100 | Set-Content (Join-Path $runDirectory 'azure-response.json') -Encoding UTF8
@{ endpoint = $Endpoint; classifierId = $ClassifierId; split = 'auto'; apiVersion = $apiVersion; completedUtc = [DateTime]::UtcNow.ToString('o') } |
    ConvertTo-Json | Set-Content (Join-Path $runDirectory 'run-info.json') -Encoding UTF8
& (Join-Path $PSScriptRoot 'Measure-ClassifierResult.ps1') -ResponsePath (Join-Path $runDirectory 'azure-response.json') `
    -DemoDirectory $DemoDirectory -OutputDirectory $runDirectory -ReviewThreshold $ReviewThreshold
