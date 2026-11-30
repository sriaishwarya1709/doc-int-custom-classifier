[CmdletBinding()]
param([string]$OutputDirectory = (Join-Path $PSScriptRoot 'demo'))
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'MortgageDemo.ps1')
[void][IO.Directory]::CreateDirectory($OutputDirectory)
$classes = [ordered]@{
    w2 = 1
    bank_statement = 4
    pay_stub = 2
    tax_return = 5
    loan_application = 4
    insurance = 2
}
$training = [Collections.Generic.List[object]]::new()
foreach ($type in $classes.Keys) {
    $directory = Join-Path (Join-Path $OutputDirectory 'training') $type
    [void][IO.Directory]::CreateDirectory($directory)
    for ($sample = 1; $sample -le 5; $sample++) {
        $pages = @(New-MortgagePages -DocType $type -Seed (100 + $sample) -PageCount $classes[$type])
        $path = Join-Path $directory ("sample-{0:D2}.pdf" -f $sample)
        Write-DemoPdf -Path $path -Pages $pages
        $training.Add([pscustomobject]@{ docType = $type; file = "$type/sample-$('{0:D2}' -f $sample).pdf"; pageCount = $pages.Count })
    }
}
$specs = @(
    @{ id = 'w2-original'; docType = 'w2'; seed = 901; revision = 1 },
    @{ id = 'bank-original'; docType = 'bank_statement'; seed = 902; revision = 1 },
    @{ id = 'bank-revised'; docType = 'bank_statement'; seed = 902; revision = 2 },
    @{ id = 'paystub-earlier'; docType = 'pay_stub'; seed = 901; revision = 1 },
    @{ id = 'tax-return'; docType = 'tax_return'; seed = 901; revision = 1 },
    @{ id = 'loan-application'; docType = 'loan_application'; seed = 901; revision = 1 },
    @{ id = 'insurance-policy'; docType = 'insurance'; seed = 901; revision = 1 },
    @{ id = 'paystub-later'; docType = 'pay_stub'; seed = 901; revision = 2 },
    @{ id = 'w2-exact-duplicate'; docType = 'w2'; seed = 901; revision = 1 }
)
$packagePages = [Collections.Generic.List[object]]::new()
$truth = [Collections.Generic.List[object]]::new()
foreach ($spec in $specs) {
    $start = $packagePages.Count + 1
    $pages = @(New-MortgagePages -DocType $spec.docType -Seed $spec.seed -PageCount $classes[$spec.docType] -Revision $spec.revision)
    foreach ($page in $pages) { $packagePages.Add($page) }
    $truth.Add([pscustomobject]@{
        id = $spec.id; docType = $spec.docType; startPage = $start; endPage = $packagePages.Count
    })
}
Write-DemoPdf -Path (Join-Path $OutputDirectory 'mortgage-package.pdf') -Pages $packagePages.ToArray()
$manifest = [ordered]@{
    evidence = 'Ground truth only - not classifier predictions'
    pageCount = $packagePages.Count
    documents = $truth.ToArray()
}
$manifest | ConvertTo-Json -Depth 10 | Set-Content (Join-Path $OutputDirectory 'ground-truth.json') -Encoding UTF8
$packagePages.ToArray() | ConvertTo-Json -Depth 10 | Set-Content (Join-Path $OutputDirectory 'page-content.json') -Encoding UTF8
$training.ToArray() | ConvertTo-Json -Depth 10 | Set-Content (Join-Path $OutputDirectory 'training-manifest.json') -Encoding UTF8
$truth.ToArray() | Export-Csv (Join-Path $OutputDirectory 'expected-documents.csv') -NoTypeInformation
Write-Output "Created $($packagePages.Count)-page package, $($truth.Count) documents, $($training.Count) separate training PDFs."
Write-Output 'Expected ranges below are ground truth, NOT model results.'
$truth.ToArray() | Format-Table id, docType, startPage, endPage
