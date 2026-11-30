[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$ResponsePath,
    [string]$DemoDirectory = (Join-Path $PSScriptRoot 'demo'),
    [string]$OutputDirectory = (Join-Path $PSScriptRoot 'demo\evaluation'),
    [ValidateRange(0, 1)][double]$ReviewThreshold = 0.8
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'MortgageDemo.ps1')
$response = Get-Content $ResponsePath -Raw | ConvertFrom-Json
if ($response.status -ne 'succeeded') { throw 'Only a succeeded Azure operation can be evaluated.' }
$truth = Get-Content (Join-Path $DemoDirectory 'ground-truth.json') -Raw | ConvertFrom-Json
$evaluation = Get-DemoEvaluation -GroundTruth $truth -AnalyzeResult $response.analyzeResult -ReviewThreshold $ReviewThreshold
[void][IO.Directory]::CreateDirectory($OutputDirectory)
$evaluation | ConvertTo-Json -Depth 20 | Set-Content (Join-Path $OutputDirectory 'metrics.json') -Encoding UTF8
$evaluation.segments | Export-Csv (Join-Path $OutputDirectory 'predicted-documents.csv') -NoTypeInformation
if (-not $evaluation.safePageCoverage) {
    throw 'Missing or overlapping pages detected. Metrics saved; no split PDFs produced.'
}
$pages = @((Get-Content (Join-Path $DemoDirectory 'page-content.json') -Raw | ConvertFrom-Json))
if ($pages.Count -ne $truth.pageCount) { throw 'Demo page content does not match the ground-truth page count.' }
$splitDirectory = Join-Path $OutputDirectory ('split-' + [Guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($splitDirectory)
$index = 0
foreach ($segment in $evaluation.segments) {
    $index++
    $label = $segment.docType -replace '[^a-zA-Z0-9_-]', '_'
    $review = ''
    if ($segment.needsReview) { $review = '-REVIEW' }
    $name = '{0:D2}-{1}-pages-{2}-{3}{4}.pdf' -f $index, $label, $segment.startPage, $segment.endPage, $review
    $selected = @($segment.startPage..$segment.endPage | ForEach-Object { $pages[$_ - 1] })
    Write-DemoPdf -Path (Join-Path $splitDirectory $name) -Pages $selected
}
$evaluation | Select-Object pageCount, predictedDocumentCount, pageLabelAccuracy, exactDocumentPrecision,
    exactDocumentRecall, boundaryPrecision, boundaryRecall, safePageCoverage | Format-List
$evaluation.segments | Format-Table docType, startPage, endPage, confidence, needsReview
Write-Output "Saved metrics and predicted ranges to $OutputDirectory"
Write-Output "Synthetic page subsets rendered to $splitDirectory (not a general-purpose PDF splitter)."
