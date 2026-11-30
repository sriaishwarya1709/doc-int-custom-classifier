$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'MortgageDemo.ps1')
function Assert-Demo {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw $Message }
}
function New-TestDocument {
    param([string]$Type, [int[]]$Pages, [double]$Confidence = 0.99)
    [pscustomobject]@{
        docType = $Type; confidence = $Confidence
        boundingRegions = @($Pages | ForEach-Object { [pscustomobject]@{ pageNumber = $_ } })
    }
}
$truth = [pscustomobject]@{
    pageCount = 6
    documents = @(
        [pscustomobject]@{ docType = 'bank_statement'; startPage = 1; endPage = 2 },
        [pscustomobject]@{ docType = 'bank_statement'; startPage = 3; endPage = 4 },
        [pscustomobject]@{ docType = 'w2'; startPage = 5; endPage = 6 }
    )
}
$perfect = [pscustomobject]@{ documents = @(
    (New-TestDocument 'bank_statement' @(1, 2)),
    (New-TestDocument 'bank_statement' @(3, 4)),
    (New-TestDocument 'w2' @(5, 6) 0.5)
) }
$score = Get-DemoEvaluation $truth $perfect
Assert-Demo ($score.exactDocumentRecall -eq 1 -and $score.boundaryRecall -eq 1) 'Exact segmentation failed.'
Assert-Demo ($score.segments[2].needsReview) 'Low-confidence document not flagged.'
$merged = [pscustomobject]@{ documents = @(
    (New-TestDocument 'bank_statement' @(1, 2, 3, 4)),
    (New-TestDocument 'w2' @(5, 6))
) }
$score = Get-DemoEvaluation $truth $merged
Assert-Demo ($score.pageLabelAccuracy -eq 1 -and $score.boundaryRecall -eq 0.5 -and $score.exactDocumentRecall -lt 1) 'Same-class merge must fail boundary scoring despite perfect page labels.'
$badCoverage = [pscustomobject]@{ documents = @(
    (New-TestDocument 'bank_statement' @(1, 2, 3)),
    (New-TestDocument 'bank_statement' @(3, 4))
) }
$score = Get-DemoEvaluation $truth $badCoverage
Assert-Demo (-not $score.safePageCoverage -and $score.overlappingPages[0] -eq 3 -and $score.missingPages.Count -eq 2) 'Coverage errors not detected.'
$wrongClass = [pscustomobject]@{ documents = @(
    (New-TestDocument 'insurance' @(1, 2)),
    (New-TestDocument 'bank_statement' @(3, 4)),
    (New-TestDocument 'w2' @(5, 6))
) }
$score = Get-DemoEvaluation $truth $wrongClass
Assert-Demo ($score.pageLabelAccuracy -lt 1 -and $score.segments[0].needsReview) 'Wrong or unknown class not detected.'
foreach ($invalid in @(@(1, 3), @(0), @(7))) {
    $threw = $false
    try { $null = Get-DemoEvaluation $truth ([pscustomobject]@{ documents = @((New-TestDocument 'w2' $invalid)) }) }
    catch { $threw = $true }
    Assert-Demo $threw 'Invalid/non-contiguous pages must be rejected.'
}
$demo = Join-Path $PSScriptRoot 'demo'
$manifest = Get-Content (Join-Path $demo 'ground-truth.json') -Raw | ConvertFrom-Json
Assert-Demo ($manifest.pageCount -eq 25 -and $manifest.documents.Count -eq 9) 'Unexpected package size.'
$training = @((Get-Content (Join-Path $demo 'training-manifest.json') -Raw | ConvertFrom-Json))
Assert-Demo ($training.Count -eq 30) 'Expected 30 training documents.'
foreach ($group in ($training | Group-Object docType)) { Assert-Demo ($group.Count -ge 5) 'Too few training samples.' }
$pages = @((Get-Content (Join-Path $demo 'page-content.json') -Raw | ConvertFrom-Json))
Assert-Demo (($pages[0] | ConvertTo-Json -Depth 10 -Compress) -eq ($pages[24] | ConvertTo-Json -Depth 10 -Compress)) 'W-2 duplicate must be exact.'
Assert-Demo (($pages[1] | ConvertTo-Json -Depth 10 -Compress) -ne ($pages[5] | ConvertTo-Json -Depth 10 -Compress)) 'Bank revision must differ.'
$pdfPaths = @((Join-Path $demo 'mortgage-package.pdf')) +
    @(Get-ChildItem (Join-Path $demo 'training') -Filter '*.pdf' -Recurse | Select-Object -ExpandProperty FullName)
foreach ($path in $pdfPaths) {
    $pdf = [Text.Encoding]::ASCII.GetString([IO.File]::ReadAllBytes($path))
    Assert-Demo ($pdf.StartsWith('%PDF-1.4') -and $pdf.EndsWith("%%EOF`n")) "Invalid PDF framing: $path"
    Assert-Demo ($pdf -notmatch '/Outlines|/Annots|/EmbeddedFiles') 'Package must not contain boundary annotations.'
    $xref = [regex]::Match($pdf, 'startxref\n(\d+)\n').Groups[1].Value
    Assert-Demo ($pdf.Substring([int]$xref, 4) -eq 'xref') 'PDF xref offset is incorrect.'
    $entries = [regex]::Matches($pdf, '(?m)^(\d{10}) 00000 n ')
    for ($i = 0; $i -lt $entries.Count; $i++) {
        $offset = [int]$entries[$i].Groups[1].Value
        Assert-Demo ($pdf.Substring($offset).StartsWith("$($i + 1) 0 obj`n")) 'Invalid PDF object offset.'
    }
    foreach ($stream in [regex]::Matches($pdf, '/Length (\d+) >>\nstream\n(.*?)endstream', 'Singleline')) {
        Assert-Demo ([int]$stream.Groups[1].Value -eq [Text.Encoding]::ASCII.GetByteCount($stream.Groups[2].Value)) 'Invalid PDF stream length.'
    }
}
$pdfText = [Text.Encoding]::ASCII.GetString([IO.File]::ReadAllBytes((Join-Path $demo 'mortgage-package.pdf')))
Assert-Demo ([regex]::Matches($pdfText, '/Type /Page\b').Count -eq 25) 'PDF must have 25 page objects.'

# This controlled fixture verifies file output, not model quality.
$fixtureDirectory = Join-Path $demo ('harness-evaluation-' + [Guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($fixtureDirectory)
try {
    $fixture = @{
        status = 'succeeded'
        analyzeResult = @{
            documents = @($manifest.documents | ForEach-Object {
                New-TestDocument $_.docType @($_.startPage..$_.endPage)
            })
        }
    }
    $responsePath = Join-Path $fixtureDirectory 'fixture-response.json'
    $fixture | ConvertTo-Json -Depth 20 | Set-Content $responsePath -Encoding UTF8
    $null = & (Join-Path $PSScriptRoot 'Measure-ClassifierResult.ps1') -ResponsePath $responsePath `
        -DemoDirectory $demo -OutputDirectory $fixtureDirectory
    $metrics = Get-Content (Join-Path $fixtureDirectory 'metrics.json') -Raw | ConvertFrom-Json
    Assert-Demo ($metrics.exactDocumentRecall -eq 1 -and $metrics.predictedDocumentCount -eq 9) 'Evaluator file output is incorrect.'
    $splitPdfs = @(Get-ChildItem $fixtureDirectory -Recurse -Filter '*.pdf')
    Assert-Demo ($splitPdfs.Count -eq 9) 'Expected nine synthetic split PDFs.'
    $splitPageCount = 0
    foreach ($splitPdf in $splitPdfs) {
        $splitText = [Text.Encoding]::ASCII.GetString([IO.File]::ReadAllBytes($splitPdf.FullName))
        $splitPageCount += [regex]::Matches($splitText, '/Type /Page\b').Count
    }
    Assert-Demo ($splitPageCount -eq 25) 'Split output must preserve all 25 pages.'

    # Mock the live workflow to catch missing or incorrectly shaped OCR sidecars.
    foreach ($file in @('mortgage-package.pdf', 'ground-truth.json', 'page-content.json', 'training-manifest.json', 'training')) {
        Copy-Item -LiteralPath (Join-Path $demo $file) -Destination $fixtureDirectory -Recurse
    }
    $trainingCalls = @{ layout = 0; ocr = 0 }
    $savedTrainingEnvironment = @{}
    foreach ($name in @('DI_ENDPOINT', 'DI_ACCESS_TOKEN', 'DI_KEY', 'DI_TRAINING_CONTAINER_SAS')) {
        $savedTrainingEnvironment[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
    }
    function Invoke-WebRequest {
        param([switch]$UseBasicParsing, [string]$Uri, [string]$Method = 'Get', $Headers,
            [string]$InFile, $Body, [string]$ContentType, [int]$TimeoutSec)
        $operation = 'mock-build'
        $content = '{"status":"succeeded"}'
        if ($Method -eq 'Put' -and $Uri -like '*.ocr.json?*') {
            $ocr = [Text.Encoding]::UTF8.GetString($Body) | ConvertFrom-Json
            Assert-Demo ($ocr.status -eq 'succeeded' -and $ocr.analyzeResult.modelId -eq 'prebuilt-layout') 'OCR sidecar must contain the full Layout REST response.'
            $trainingCalls.ocr++
        }
        elseif ($Uri -like '*prebuilt-layout:analyze*') {
            $trainingCalls.layout++
            $operation = 'mock-layout'
        }
        elseif ($Uri -like '*/mock-layout') {
            $content = '{"status":"succeeded","analyzeResult":{"modelId":"prebuilt-layout","apiVersion":"2024-11-30","pages":[]}}'
        }
        elseif ($Uri -like '*documentClassifiers:build*') {
            Assert-Demo ($trainingCalls.ocr -eq 30) 'All Layout sidecars must exist before classifier training.'
        }
        elseif ($Uri -like '*documentClassifiers/*:analyze*') { $operation = 'mock-classify' }
        elseif ($Uri -like '*/mock-classify') { $content = $fixture | ConvertTo-Json -Depth 20 }
        [pscustomobject]@{
            Headers = @{ 'Operation-Location' = "https://mock-di.cognitiveservices.azure.com/$operation" }
            Content = $content
        }
    }
    try {
        $env:DI_ENDPOINT = 'https://mock-di.cognitiveservices.azure.com'
        $env:DI_ACCESS_TOKEN = 'mock-entra-token-not-a-secret'
        $env:DI_KEY = $null
        $env:DI_TRAINING_CONTAINER_SAS = 'https://mockstorage.blob.core.windows.net/training?sig=mock-not-a-secret'
        $null = & (Join-Path $PSScriptRoot 'Invoke-ClassifierExperiment.ps1') -DemoDirectory $fixtureDirectory `
            -ClassifierId 'mock-classifier' -AllowBillableCalls
        Assert-Demo ($trainingCalls.layout -eq 30 -and $trainingCalls.ocr -eq 30) 'Each training document needs one Layout result.'
    }
    finally {
        foreach ($name in $savedTrainingEnvironment.Keys) { [Environment]::SetEnvironmentVariable($name, $savedTrainingEnvironment[$name], 'Process') }
        Remove-Item Function:\Invoke-WebRequest
    }
}
finally {
    # Remove only the unique fixture directory created by this test.
    for ($attempt = 1; $attempt -le 5; $attempt++) {
        try {
            Remove-Item -LiteralPath $fixtureDirectory -Recurse -Force -ErrorAction Stop
            break
        }
        catch [System.IO.IOException] {
            if ($attempt -eq 5) { throw }
            Write-Warning 'A generated fixture is temporarily locked; retrying cleanup in one second.'
            Start-Sleep -Seconds 1
        }
    }
}

# Exercise deployment orchestration without contacting Azure or retaining credentials.
$savedEnvironment = @{}
foreach ($name in @('DI_ENDPOINT', 'DI_KEY', 'DI_ACCESS_TOKEN', 'DI_TRAINING_CONTAINER_SAS', 'AZURE_STORAGE_KEY')) {
    $savedEnvironment[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
}
$azureCommands = [Collections.Generic.List[object]]::new()
$mockStorageNetworkAccess = 'Enabled'
function az {
    $global:LASTEXITCODE = 0
    $azureCommands.Add(@($args))
    Assert-Demo ('--subscription' -in $args) 'Every Azure command must be subscription-scoped.'
    switch ("$($args[0]) $($args[1])") {
        'account show' { '{"environmentName":"AzureCloud"}' }
        'account get-access-token' { '{"accessToken":"mock-entra-token-not-a-secret"}' }
        'rest --method' { '{"id":"00000000-0000-0000-0000-000000000001"}' }
        'storage account' { @{ publicNetworkAccess = $mockStorageNetworkAccess } | ConvertTo-Json }
        'group exists' { 'true' }
        'deployment group' {
            if ($args[2] -eq 'what-if') { return }
            $index = [array]::IndexOf($args, '--parameters')
            Assert-Demo ($args[$index + 1] -eq 'location=swedencentral') 'Location parameter is malformed.'
            Assert-Demo ($args[$index + 2] -eq 'namePrefix=mortgage-demo') 'Prefix parameter is malformed.'
            Assert-Demo ($args[$index + 3] -eq 'operatorPrincipalId=00000000-0000-0000-0000-000000000001') 'Operator RBAC parameter is malformed.'
            @{
                properties = @{
                    outputs = @{
                        documentIntelligenceName = @{ value = 'mock-di' }
                        documentIntelligenceEndpoint = @{ value = 'https://mock-di.cognitiveservices.azure.com/' }
                        storageAccountName = @{ value = 'mockstorage' }
                        trainingContainerName = @{ value = 'training' }
                        trainingContainerUrl = @{ value = 'https://mockstorage.blob.core.windows.net/training' }
                    }
                }
            } | ConvertTo-Json -Depth 10
        }
        'storage container' {
            Assert-Demo ('--as-user' -in $args -and 'login' -in $args) 'Training SAS must use Entra user delegation.'
            Assert-Demo ('--account-key' -notin $args) 'Storage key must not appear in process arguments.'
            'sv=mock&sp=racwl&sig=mock-not-a-secret'
        }
        default { throw 'Unexpected mocked Azure CLI command.' }
    }
}
try {
    $null = & (Join-Path $PSScriptRoot 'Deploy-Infrastructure.ps1') -SubscriptionId 'mock-subscription' `
        -ResourceGroupName 'mock-group' -Preview
    Assert-Demo (@($azureCommands | Where-Object { $_[0] -eq 'deployment' -and $_[2] -eq 'create' }).Count -eq 0) 'Preview must not deploy.'
    $null = & (Join-Path $PSScriptRoot 'Deploy-Infrastructure.ps1') -SubscriptionId 'mock-subscription' `
        -ResourceGroupName 'mock-group' -AllowResourceCreation
    Assert-Demo ($env:DI_ACCESS_TOKEN -eq 'mock-entra-token-not-a-secret' -and -not $env:DI_KEY) 'Entra credentials not configured.'
    Assert-Demo ($env:DI_TRAINING_CONTAINER_SAS -eq 'https://mockstorage.blob.core.windows.net/training?sv=mock&sp=racwl&sig=mock-not-a-secret') 'Malformed training SAS URL.'
    Assert-Demo ([Environment]::GetEnvironmentVariable('AZURE_STORAGE_KEY', 'Process') -eq $savedEnvironment['AZURE_STORAGE_KEY']) 'Previous storage key not restored.'
    $sasRequestsBefore = @($azureCommands | Where-Object { $_[0] -eq 'storage' -and $_[1] -eq 'container' }).Count
    $mockStorageNetworkAccess = 'Disabled'
    $networkBlocked = $false
    try {
        $null = & (Join-Path $PSScriptRoot 'Deploy-Infrastructure.ps1') -SubscriptionId 'mock-subscription' `
            -ResourceGroupName 'mock-group' -AllowResourceCreation
    }
    catch { $networkBlocked = $_.Exception.Message -like '*storage public network access is disabled*' }
    Assert-Demo $networkBlocked 'Disabled storage networking must produce an explicit blocker.'
    Assert-Demo (@($azureCommands | Where-Object { $_[0] -eq 'storage' -and $_[1] -eq 'container' }).Count -eq $sasRequestsBefore) 'Do not retry SAS generation when public networking is disabled.'
}
finally {
    foreach ($name in $savedEnvironment.Keys) { [Environment]::SetEnvironmentVariable($name, $savedEnvironment[$name], 'Process') }
    Remove-Item Function:\az
}
Write-Output 'Passed: PDF structure, fixtures, boundary evaluation, Layout training preprocessing, and mocked deployment orchestration.'
Write-Output 'These are local harness checks, NOT Azure classifier results.'
