Set-StrictMode -Version Latest

function Write-DemoPdf {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][object[]]$Pages)
    if ($Pages.Count -eq 0) { throw 'A PDF must contain at least one page.' }
    $ascii = [Text.Encoding]::ASCII
    $objects = [Collections.Generic.List[string]]::new()
    $objects.Add('<< /Type /Catalog /Pages 2 0 R >>')
    $kids = (0..($Pages.Count - 1) | ForEach-Object { "$($_ * 2 + 5) 0 R" }) -join ' '
    $objects.Add("<< /Type /Pages /Count $($Pages.Count) /Kids [$kids] >>")
    $objects.Add('<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>')
    $objects.Add('<< /Type /Font /Subtype /Type1 /BaseFont /Courier >>')
    foreach ($page in $Pages) {
        $contentId = $objects.Count + 2
        $objects.Add("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 3 0 R /F2 4 0 R >> >> /Contents $contentId 0 R >>")
        $commands = [Collections.Generic.List[string]]::new()
        $commands.Add("BT /$($page.font) 10 Tf")
        $y = 745
        foreach ($line in $page.lines) {
            if ($line -match '[^\x20-\x7E]') { throw 'Demo PDF text must be printable ASCII.' }
            $escaped = $line.Replace('\', '\\').Replace('(', '\(').Replace(')', '\)')
            $commands.Add("1 0 0 1 $($page.x) $y Tm ($escaped) Tj")
            $y -= 17
        }
        if ($y -lt 65) { throw 'Too many text lines for a demo page.' }
        $commands.Add('1 0 0 1 48 30 Tm (SYNTHETIC TEST DATA - NOT A VALID FINANCIAL OR TAX DOCUMENT) Tj')
        $commands.Add('ET')
        $stream = ($commands -join "`n") + "`n"
        $objects.Add("<< /Length $($ascii.GetByteCount($stream)) >>`nstream`n${stream}endstream")
    }
    $pdf = [Text.StringBuilder]::new("%PDF-1.4`n")
    $offsets = [Collections.Generic.List[int]]::new()
    for ($i = 0; $i -lt $objects.Count; $i++) {
        $offsets.Add($ascii.GetByteCount($pdf.ToString()))
        [void]$pdf.Append("$($i + 1) 0 obj`n$($objects[$i])`nendobj`n")
    }
    $xref = $ascii.GetByteCount($pdf.ToString())
    [void]$pdf.Append("xref`n0 $($objects.Count + 1)`n0000000000 65535 f `n")
    foreach ($offset in $offsets) {
        [void]$pdf.Append(('{0:D10} 00000 n ' -f $offset) + "`n")
    }
    [void]$pdf.Append("trailer`n<< /Size $($objects.Count + 1) /Root 1 0 R >>`nstartxref`n$xref`n%%EOF`n")
    [IO.File]::WriteAllBytes($Path, $ascii.GetBytes($pdf.ToString()))
}

function New-MortgagePages {
    param(
        [ValidateSet('w2', 'bank_statement', 'pay_stub', 'tax_return', 'loan_application', 'insurance')]
        [string]$DocType,
        [int]$Seed,
        [int]$PageCount,
        [int]$Revision = 1
    )
    for ($p = 1; $p -le $PageCount; $p++) {
        $lines = [Collections.Generic.List[string]]::new()
        $borrower = "Sample Borrower $Seed"
        switch ($DocType) {
            'w2' {
                $lines.Add('Wage and Tax Statement - Form W-2')
                $lines.Add('Tax year: 2025                  Copy B - Employee record')
                $lines.Add("Employer: Example Manufacturing $Seed")
                $lines.Add("Employee: $borrower             SSN: XXX-XX-0000")
                $lines.Add("1 Wages, tips, other compensation: $($Seed * 100 + 62000).00")
                $lines.Add('2 Federal income tax withheld: 8200.00')
                $lines.Add('3 Social security wages: 82000.00')
                $lines.Add('4 Social security tax withheld: 5084.00')
                $lines.Add('5 Medicare wages and tips: 82000.00')
                $lines.Add('6 Medicare tax withheld: 1189.00')
                $lines.Add('12a Code D - Retirement plan contribution: 4100.00')
                $lines.Add('15 State: ZZ       16 State wages: 82000.00')
            }
            'bank_statement' {
                $lines.Add(@('Example Community Bank - Account Statement', 'Account transaction activity', 'Checking account activity continued', 'Statement account summary')[$p - 1])
                $lines.Add("Account holder: $borrower       Account: TEST-$Seed")
                $lines.Add('Statement period: October 01 - October 31, 2025')
                $lines.Add("Statement issued: November 0$Revision, 2025")
                $lines.Add("Beginning balance: $($Seed + 12000).00")
                $lines.Add("Ending balance: $($Seed + 15400 + 75 * $Revision).00")
                $lines.Add('')
                $lines.Add('Date       Description                 Debit       Credit')
                for ($r = 1; $r -le 16; $r++) {
                    $day = (($r + $p * 3) % 28) + 1
                    $lines.Add(('10/{0:D2}      {1,-27} {2,8}.00   {3,8}.00' -f $day,
                        @('Payroll deposit', 'Grocery purchase', 'Utility payment', 'Transfer')[$r % 4],
                        (25 + $r * 3), (100 + $r * $Revision)))
                }
                $lines.Add('Please review your transactions and report any discrepancies.')
            }
            'pay_stub' {
                $lines.Add(@('Example Payroll Services - Earnings Statement', 'Payroll earnings detail')[$p - 1])
                $lines.Add("Employee: $borrower        Employee reference: DEMO-$Seed")
                $lines.Add("Pay period: October 0$Revision - October 15, 2025")
                $lines.Add('Employer: Example Manufacturing')
                $lines.Add('Earnings                 Current               Year to date')
                $lines.Add('Regular hours: 80.00     3200.00               64000.00')
                $lines.Add('Overtime hours: 4.00      240.00                2200.00')
                $lines.Add('Gross earnings:          3440.00               66200.00')
                $lines.Add('Federal withholding:      410.00                8200.00')
                $lines.Add('Social security:          213.28                4104.40')
                $lines.Add('Medicare:                  49.88                 959.90')
                $lines.Add('Retirement deduction:     172.00                3310.00')
                $lines.Add("Net pay: $($Seed + 2594).84")
                $lines.Add('Direct deposit: TEST CHECKING ACCOUNT')
            }
            'tax_return' {
                $lines.Add(@('Form 1040 - Individual Income Tax Return', 'Form 1040 - Tax and credits',
                    'Schedule 1 - Additional Income', 'Schedule A - Itemized Deductions',
                    'Schedule B - Interest and Ordinary Dividends')[$p - 1])
                $lines.Add('Tax year: 2025')
                $lines.Add("Taxpayer: $borrower                SSN: XXX-XX-0000")
                $lines.Add('Filing status: Married filing jointly')
                $lines.Add('Address: 100 Example Lane, Sample City, ZZ 00000')
                $lines.Add('Wages, salaries and tips: 82000.00')
                $lines.Add('Taxable interest: 340.00')
                $lines.Add('Ordinary dividends: 120.00')
                $lines.Add('Adjusted gross income: 82460.00')
                $lines.Add('Standard deduction: 30000.00')
                $lines.Add('Taxable income: 52460.00')
                $lines.Add('Federal income tax withheld: 8200.00')
                $lines.Add('Estimated tax payments: 0.00')
                $lines.Add('Refund amount: 2184.00')
                $lines.Add('Paid preparer: Example Tax Preparation')
                $lines.Add('Illustrative figures only; not an official IRS form.')
            }
            'loan_application' {
                $lines.Add(@('Uniform Residential Loan Application', 'Borrower assets and liabilities',
                    'Property and loan information', 'Declarations and acknowledgments')[$p - 1])
                $lines.Add("Borrower: $borrower       Application: DEMO-$Seed")
                $lines.Add('Section 1: Borrower information')
                $lines.Add('Current address: 100 Example Lane, Sample City, ZZ 00000')
                $lines.Add('Employment: Example Manufacturing - Salaried')
                $lines.Add('Monthly income: 6833.33')
                $lines.Add('Section 2: Financial information')
                $lines.Add('Checking account: 15400.00     Savings account: 32000.00')
                $lines.Add('Vehicle installment: 420.00 monthly')
                $lines.Add('Section 3: Property and loan')
                $lines.Add('Property: 200 Sample Avenue, Sample City, ZZ 00000')
                $lines.Add('Loan purpose: Purchase        Occupancy: Primary residence')
                $lines.Add('Requested loan amount: 320000.00')
                $lines.Add('Purchase price: 400000.00      Term: 360 months')
                $lines.Add('Borrower acknowledgment: Unsigned synthetic sample')
            }
            'insurance' {
                $lines.Add(@('Example Home Insurance - Declarations', 'Homeowners policy coverage schedule')[$p - 1])
                $lines.Add("Named insured: $borrower        Policy: DEMO-HO-$Seed")
                $lines.Add('Policy period: November 01, 2025 - November 01, 2026')
                $lines.Add('Insured property: 200 Sample Avenue, Sample City, ZZ 00000')
                $lines.Add('Coverage A - Dwelling: 400000.00')
                $lines.Add('Coverage B - Other structures: 40000.00')
                $lines.Add('Coverage C - Personal property: 200000.00')
                $lines.Add('Coverage D - Loss of use: 80000.00')
                $lines.Add('Personal liability: 300000.00')
                $lines.Add('Deductible: 2500.00            Annual premium: 1840.00')
                $lines.Add('Mortgagee: Example Lending Corporation')
                $lines.Add('Endorsements: Replacement cost, water backup')
            }
        }
        [pscustomobject]@{
            lines = @($lines.ToArray())
            font = @('F1', 'F2')[$Seed % 2]
            x = @(48, 58, 68)[$Seed % 3]
        }
    }
}

function Get-DemoEvaluation {
    param(
        [Parameter(Mandatory)]$GroundTruth,
        [Parameter(Mandatory)]$AnalyzeResult,
        [ValidateRange(0, 1)][double]$ReviewThreshold = 0.8
    )
    $total = [int]$GroundTruth.pageCount
    $expectedLabels = @{}
    foreach ($doc in $GroundTruth.documents) {
        foreach ($p in $doc.startPage..$doc.endPage) { $expectedLabels[$p] = $doc.docType }
    }
    $owners = @{}
    $segments = [Collections.Generic.List[object]]::new()
    foreach ($doc in $AnalyzeResult.documents) {
        if (@($doc.boundingRegions).Count -eq 0) { throw 'Classifier document has no page regions.' }
        $pages = @($doc.boundingRegions | ForEach-Object {
            $number = [double]$_.pageNumber
            if ($number -ne [Math]::Floor($number) -or $number -lt 1 -or $number -gt $total) {
                throw "Classifier returned an invalid page number: $number"
            }
            [int]$number
        } | Sort-Object -Unique)
        if ($pages.Count -ne $pages[-1] - $pages[0] + 1) {
            throw 'Non-contiguous classifier document; refusing to invent a page range.'
        }
        $confidence = [double]$doc.confidence
        if ([double]::IsNaN($confidence) -or $confidence -lt 0 -or $confidence -gt 1) {
            throw 'Invalid classifier confidence.'
        }
        $segment = [pscustomobject]@{
            docType = [string]$doc.docType
            startPage = $pages[0]
            endPage = $pages[-1]
            confidence = $confidence
            needsReview = ($confidence -lt $ReviewThreshold -or
                [string]$doc.docType -notin @($GroundTruth.documents.docType))
        }
        $segments.Add($segment)
        foreach ($p in $pages) {
            if (-not $owners.ContainsKey($p)) { $owners[$p] = [Collections.Generic.List[string]]::new() }
            $owners[$p].Add($segment.docType)
        }
    }
    $missing = @(1..$total | Where-Object { -not $owners.ContainsKey($_) })
    $overlapping = @(1..$total | Where-Object { $owners.ContainsKey($_) -and $owners[$_].Count -gt 1 })
    $correct = @(1..$total | Where-Object {
        $owners.ContainsKey($_) -and $owners[$_].Count -eq 1 -and $owners[$_][0] -eq $expectedLabels[$_]
    }).Count
    $expectedKeys = @($GroundTruth.documents | ForEach-Object { "$($_.docType):$($_.startPage)-$($_.endPage)" })
    $predictedKeys = @($segments | ForEach-Object { "$($_.docType):$($_.startPage)-$($_.endPage)" })
    $matched = @($predictedKeys | Sort-Object -Unique | Where-Object { $_ -in $expectedKeys }).Count
    $expectedBoundaries = @($GroundTruth.documents | Where-Object { $_.endPage -lt $total } |
        ForEach-Object { [int]$_.endPage } | Sort-Object -Unique)
    $predictedBoundaries = @($segments | Where-Object { $_.endPage -lt $total } |
        ForEach-Object { [int]$_.endPage } | Sort-Object -Unique)
    $boundaryMatches = @($predictedBoundaries | Where-Object { $_ -in $expectedBoundaries }).Count
    $docPrecision = 0.0
    $boundaryPrecision = 0.0
    if ($segments.Count -gt 0) { $docPrecision = $matched / $segments.Count }
    if ($predictedBoundaries.Count -gt 0) { $boundaryPrecision = $boundaryMatches / $predictedBoundaries.Count }
    [pscustomobject]@{
        evidence = 'Azure response evaluated against held-out synthetic ground truth'
        pageCount = $total
        predictedDocumentCount = $segments.Count
        pageLabelAccuracy = $correct / $total
        exactDocumentPrecision = $docPrecision
        exactDocumentRecall = $matched / $expectedKeys.Count
        boundaryPrecision = $boundaryPrecision
        boundaryRecall = $boundaryMatches / $expectedBoundaries.Count
        reviewThreshold = $ReviewThreshold
        missingPages = $missing
        overlappingPages = $overlapping
        safePageCoverage = ($missing.Count -eq 0 -and $overlapping.Count -eq 0)
        segments = @($segments.ToArray() | Sort-Object startPage, endPage)
    }
}
