"""Synthetic mortgage classification experiment using Document Intelligence REST."""

import argparse
import base64
import csv
import json
import math
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import time
from urllib.error import HTTPError, URLError
from urllib.parse import quote, urlsplit, urlunsplit
from urllib.request import HTTPRedirectHandler, Request, build_opener
from uuid import uuid4

from pypdf import PdfReader, PdfWriter

ROOT = Path(__file__).resolve().parent
API_VERSION = "2024-11-30"
CLASS_PAGES = {
    "w2": 1, "bank_statement": 4, "pay_stub": 2,
    "tax_return": 5, "loan_application": 4, "insurance": 2,
}
HEADINGS = {
    "w2": ["Wage and Tax Statement - Form W-2"],
    "bank_statement": [
        "Example Community Bank - Account Statement", "Account transaction activity",
        "Checking account activity continued", "Statement account summary",
    ],
    "pay_stub": ["Example Payroll Services - Earnings Statement", "Payroll earnings detail"],
    "tax_return": [
        "Form 1040 - Individual Income Tax Return", "Form 1040 - Tax and credits",
        "Schedule 1 - Additional Income", "Schedule A - Itemized Deductions",
        "Schedule B - Interest and Ordinary Dividends",
    ],
    "loan_application": [
        "Uniform Residential Loan Application", "Borrower assets and liabilities",
        "Property and loan information", "Declarations and acknowledgments",
    ],
    "insurance": ["Example Home Insurance - Declarations", "Homeowners policy coverage schedule"],
}
BODY = {
    "w2": [
        "Tax year: 2025                  Copy B - Employee record",
        "Employer: Example Manufacturing {seed}",
        "Employee: Sample Borrower {seed}             SSN: XXX-XX-0000",
        "1 Wages, tips, other compensation: {wages}.00",
        "2 Federal income tax withheld: 8200.00", "3 Social security wages: 82000.00",
        "4 Social security tax withheld: 5084.00", "5 Medicare wages and tips: 82000.00",
        "6 Medicare tax withheld: 1189.00",
        "12a Code D - Retirement plan contribution: 4100.00",
        "15 State: ZZ       16 State wages: 82000.00",
    ],
    "bank_statement": [
        "Account holder: Sample Borrower {seed}       Account: TEST-{seed}",
        "Statement period: October 01 - October 31, 2025",
        "Statement issued: November 0{revision}, 2025",
        "Beginning balance: {beginning}.00", "Ending balance: {ending}.00", "",
        "Date       Description                 Debit       Credit",
    ],
    "pay_stub": [
        "Employee: Sample Borrower {seed}        Employee reference: DEMO-{seed}",
        "Pay period: October 0{revision} - October 15, 2025",
        "Employer: Example Manufacturing",
        "Earnings                 Current               Year to date",
        "Regular hours: 80.00     3200.00               64000.00",
        "Overtime hours: 4.00      240.00                2200.00",
        "Gross earnings:          3440.00               66200.00",
        "Federal withholding:      410.00                8200.00",
        "Social security:          213.28                4104.40",
        "Medicare:                  49.88                 959.90",
        "Retirement deduction:     172.00                3310.00",
        "Net pay: {net}.84", "Direct deposit: TEST CHECKING ACCOUNT",
    ],
    "tax_return": [
        "Tax year: 2025", "Taxpayer: Sample Borrower {seed}                SSN: XXX-XX-0000",
        "Filing status: Married filing jointly",
        "Address: 100 Example Lane, Sample City, ZZ 00000",
        "Wages, salaries and tips: 82000.00", "Taxable interest: 340.00",
        "Ordinary dividends: 120.00", "Adjusted gross income: 82460.00",
        "Standard deduction: 30000.00", "Taxable income: 52460.00",
        "Federal income tax withheld: 8200.00", "Estimated tax payments: 0.00",
        "Refund amount: 2184.00", "Paid preparer: Example Tax Preparation",
        "Illustrative figures only; not an official IRS form.",
    ],
    "loan_application": [
        "Borrower: Sample Borrower {seed}       Application: DEMO-{seed}",
        "Section 1: Borrower information",
        "Current address: 100 Example Lane, Sample City, ZZ 00000",
        "Employment: Example Manufacturing - Salaried", "Monthly income: 6833.33",
        "Section 2: Financial information",
        "Checking account: 15400.00     Savings account: 32000.00",
        "Vehicle installment: 420.00 monthly", "Section 3: Property and loan",
        "Property: 200 Sample Avenue, Sample City, ZZ 00000",
        "Loan purpose: Purchase        Occupancy: Primary residence",
        "Requested loan amount: 320000.00",
        "Purchase price: 400000.00      Term: 360 months",
        "Borrower acknowledgment: Unsigned synthetic sample",
    ],
    "insurance": [
        "Named insured: Sample Borrower {seed}        Policy: DEMO-HO-{seed}",
        "Policy period: November 01, 2025 - November 01, 2026",
        "Insured property: 200 Sample Avenue, Sample City, ZZ 00000",
        "Coverage A - Dwelling: 400000.00", "Coverage B - Other structures: 40000.00",
        "Coverage C - Personal property: 200000.00", "Coverage D - Loss of use: 80000.00",
        "Personal liability: 300000.00",
        "Deductible: 2500.00            Annual premium: 1840.00",
        "Mortgagee: Example Lending Corporation", "Endorsements: Replacement cost, water backup",
    ],
}


def read_json(path):
    return json.loads(Path(path).read_text(encoding="utf-8-sig"))


def write_json(path, value):
    Path(path).write_text(json.dumps(value, indent=2) + "\n", encoding="utf-8")


def write_csv(path, rows, fields):
    with Path(path).open("w", encoding="utf-8", newline="") as output:
        writer = csv.DictWriter(output, fieldnames=fields)
        writer.writeheader()
        writer.writerows(rows)


def mortgage_pages(doc_type, seed, revision=1):
    values = dict(seed=seed, revision=revision, wages=seed * 100 + 62000,
                  beginning=seed + 12000, ending=seed + 15400 + 75 * revision,
                  net=seed + 2594)
    pages = []
    for index, heading in enumerate(HEADINGS[doc_type], start=1):
        lines = [heading] + [line.format(**values) for line in BODY[doc_type]]
        if doc_type == "bank_statement":
            descriptions = ["Payroll deposit", "Grocery purchase", "Utility payment", "Transfer"]
            for row in range(1, 17):
                day = (row + index * 3) % 28 + 1
                lines.append(
                    f"10/{day:02}      {descriptions[row % 4]:<27} "
                    f"{25 + row * 3:>8}.00   {100 + row * revision:>8}.00"
                )
            lines.append("Please review your transactions and report any discrepancies.")
        pages.append({"lines": lines, "font": ["F1", "F2"][seed % 2], "x": [48, 58, 68][seed % 3]})
    return pages


def write_demo_pdf(path, pages):
    """Write the same searchable, synthetic page layout as the PowerShell demo."""
    if not pages:
        raise ValueError("A PDF must have at least one page.")
    kids = " ".join(f"{index * 2 + 5} 0 R" for index in range(len(pages)))
    objects = [
        "<< /Type /Catalog /Pages 2 0 R >>",
        f"<< /Type /Pages /Count {len(pages)} /Kids [{kids}] >>",
        "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
        "<< /Type /Font /Subtype /Type1 /BaseFont /Courier >>",
    ]
    for page in pages:
        if len(page["lines"]) > 40:
            raise ValueError("Too many lines for a demo page.")
        content_id = len(objects) + 2
        objects.append(
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] "
            "/Resources << /Font << /F1 3 0 R /F2 4 0 R >> >> "
            f"/Contents {content_id} 0 R >>"
        )
        commands = [f'BT /{page["font"]} 10 Tf']
        for index, line in enumerate(page["lines"]):
            if any(ord(char) < 32 or ord(char) > 126 for char in line):
                raise ValueError("Demo PDF text must be printable ASCII.")
            escaped = line.replace("\\", "\\\\").replace("(", "\\(").replace(")", "\\)")
            commands.append(f'1 0 0 1 {page["x"]} {745 - index * 17} Tm ({escaped}) Tj')
        commands += [
            "1 0 0 1 48 30 Tm (SYNTHETIC TEST DATA - NOT A VALID FINANCIAL OR TAX DOCUMENT) Tj",
            "ET",
        ]
        stream = "\n".join(commands) + "\n"
        objects.append(f"<< /Length {len(stream.encode('ascii'))} >>\nstream\n{stream}endstream")
    pdf = bytearray(b"%PDF-1.4\n")
    offsets = []
    for index, obj in enumerate(objects, start=1):
        offsets.append(len(pdf))
        pdf.extend(f"{index} 0 obj\n{obj}\nendobj\n".encode("ascii"))
    xref = len(pdf)
    pdf.extend(f"xref\n0 {len(objects) + 1}\n0000000000 65535 f \n".encode("ascii"))
    for offset in offsets:
        pdf.extend(f"{offset:010} 00000 n \n".encode("ascii"))
    pdf.extend(
        f"trailer\n<< /Size {len(objects) + 1} /Root 1 0 R >>\n"
        f"startxref\n{xref}\n%%EOF\n".encode("ascii")
    )
    Path(path).write_bytes(pdf)


def generate(directory):
    directory.mkdir(parents=True, exist_ok=True)
    training = []
    for doc_type, count in CLASS_PAGES.items():
        folder = directory / "training" / doc_type
        folder.mkdir(parents=True, exist_ok=True)
        for sample in range(1, 6):
            filename = f"sample-{sample:02}.pdf"
            write_demo_pdf(folder / filename, mortgage_pages(doc_type, 100 + sample))
            training.append({"docType": doc_type, "file": f"{doc_type}/{filename}", "pageCount": count})
    specs = [
        ("w2-original", "w2", 901, 1),
        ("bank-original", "bank_statement", 902, 1),
        ("bank-revised", "bank_statement", 902, 2),
        ("paystub-earlier", "pay_stub", 901, 1),
        ("tax-return", "tax_return", 901, 1),
        ("loan-application", "loan_application", 901, 1),
        ("insurance-policy", "insurance", 901, 1),
        ("paystub-later", "pay_stub", 901, 2),
        ("w2-exact-duplicate", "w2", 901, 1),
    ]
    pages, documents = [], []
    for instance, doc_type, seed, revision in specs:
        start = len(pages) + 1
        pages.extend(mortgage_pages(doc_type, seed, revision))
        documents.append({"id": instance, "docType": doc_type, "startPage": start, "endPage": len(pages)})
    write_demo_pdf(directory / "mortgage-package.pdf", pages)
    write_json(directory / "ground-truth.json", {
        "evidence": "Ground truth only - not classifier predictions",
        "pageCount": len(pages), "documents": documents,
    })
    write_json(directory / "training-manifest.json", training)
    write_json(directory / "page-content.json", pages)
    write_csv(directory / "expected-documents.csv", documents, list(documents[0]))
    print("Generated 25-page package, nine instances, and 30 separate training PDFs.")


def az_json(*arguments):
    executable = shutil.which("az")
    if not executable:
        raise RuntimeError("Azure CLI is required; install it or add its wbin folder to PATH, then az login.")
    result = subprocess.run(
        [executable, *arguments, "--only-show-errors", "--output", "json"],
        capture_output=True, text=True, check=False,
    )
    if result.returncode:
        raise RuntimeError(f"Azure CLI failed: {result.stderr.strip()}")
    return json.loads(result.stdout)


def deploy(subscription, group, location="swedencentral"):
    account = az_json("account", "show", "--subscription", subscription)
    if account["environmentName"] != "AzureCloud":
        raise ValueError("Only public Azure is supported.")
    operator = az_json("rest", "--method", "get", "--url",
                       "https://graph.microsoft.com/v1.0/me?$select=id", "--subscription", subscription)
    if not az_json("group", "exists", "--name", group, "--subscription", subscription):
        az_json("group", "create", "--name", group, "--location", location, "--subscription", subscription)
    result = az_json(
        "deployment", "group", "create", "--name", f"mortgage-python-{uuid4().hex[:12]}",
        "--resource-group", group, "--subscription", subscription,
        "--template-file", str(ROOT / "infra" / "main.bicep"), "--parameters",
        f"location={location}", "namePrefix=mortgage-demo", f"operatorPrincipalId={operator['id']}",
    )
    outputs = {key: item["value"] for key, item in result["properties"]["outputs"].items()}
    storage = az_json("storage", "account", "show", "--name", outputs["storageAccountName"],
                      "--resource-group", group, "--subscription", subscription)
    if storage["publicNetworkAccess"] == "Disabled":
        raise RuntimeError("Infrastructure deployed, but storage networking is disabled. An approved network path or policy exception is required.")
    sas = training_sas(subscription, outputs["storageAccountName"], outputs["trainingContainerName"])
    print(f"Deployed in {location}; credentials remain in memory.")
    return outputs["documentIntelligenceEndpoint"], outputs["trainingContainerUrl"] + "?" + sas


def training_sas(subscription, account, container):
    from datetime import datetime, timedelta, timezone

    expiry = (datetime.now(timezone.utc) + timedelta(hours=2)).strftime("%Y-%m-%dT%H:%MZ")
    return az_json(
        "storage", "container", "generate-sas", "--account-name", account, "--name", container,
        "--permissions", "racwl", "--expiry", expiry, "--https-only", "--auth-mode", "login",
        "--as-user", "--subscription", subscription,
    )


def redact(text):
    for name in ("DI_KEY", "DI_ACCESS_TOKEN", "DI_TRAINING_CONTAINER_SAS"):
        secret = os.environ.get(name)
        if secret:
            text = text.replace(secret, "[redacted]")
    return re.sub(r'(https://[^\s"<>?]+)\?[^\s"<>]+', r"\1?[redacted]", text)


class NoRedirects(HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        raise RuntimeError("HTTP redirect refused; credentials must stay on the selected resource.")


class DocumentClient:
    def __init__(self, endpoint, subscription=None):
        parsed = urlsplit(endpoint)
        if (parsed.scheme != "https" or parsed.path not in ("", "/")
                or parsed.query or parsed.fragment or parsed.username or parsed.port
                or not re.fullmatch(
                    r"[a-zA-Z0-9-]+\.(cognitiveservices\.azure\.com|api\.cognitive\.microsoft\.com)",
                    parsed.hostname or "")):
            raise ValueError("Use a public Azure Document Intelligence HTTPS root endpoint.")
        self.endpoint = endpoint.rstrip("/")
        self.subscription = subscription
        self.token = os.environ.get("DI_ACCESS_TOKEN") if not subscription else None
        self.token_expiry = float("inf") if self.token else 0
        self.key = os.environ.get("DI_KEY")
        if not subscription and not self.token and not self.key:
            raise ValueError("Set DI_ACCESS_TOKEN or DI_KEY, or supply --subscription for Azure CLI authentication.")
        self.opener = build_opener(NoRedirects())

    def headers(self):
        if self.subscription and time.time() + 120 >= self.token_expiry:
            token = az_json("account", "get-access-token", "--resource",
                            "https://cognitiveservices.azure.com", "--subscription", self.subscription)
            self.token = token["accessToken"]
            self.token_expiry = float(token["expires_on"])
        return {"Authorization": f"Bearer {self.token}"} if self.token else {"Ocp-Apim-Subscription-Key": self.key}

    def request(self, url, method="GET", body=None, headers=None):
        request = Request(url, data=body, method=method, headers=headers or {})
        try:
            with self.opener.open(request, timeout=120) as response:
                content = response.read()
                return (json.loads(content) if content else None), response.headers
        except HTTPError as error:
            details = redact(error.read(4096).decode("utf-8", errors="replace"))
            raise RuntimeError(f"Azure HTTP {error.code}: {details}") from None
        except URLError as error:
            raise RuntimeError(f"Azure connection failed: {redact(str(error.reason))}") from None

    def wait(self, url, timeout=1800):
        parsed = urlsplit(url)
        if (parsed.scheme != "https" or parsed.netloc != urlsplit(self.endpoint).netloc
                or parsed.username or parsed.fragment):
            raise ValueError("Operation URL is outside the selected Azure resource.")
        deadline = time.monotonic() + timeout
        while True:
            result, headers = self.request(url, headers=self.headers())
            status = result["status"]
            if status == "succeeded":
                return result
            if status in ("failed", "canceled", "cancelled"):
                raise RuntimeError(f"Azure operation {status}: {redact(json.dumps(result.get('error')))}")
            if status not in ("running", "notStarted"):
                raise RuntimeError(f"Unexpected Azure operation status: {status}")
            if time.monotonic() >= deadline:
                raise RuntimeError("Polling timed out; the Azure operation may still be running.")
            retry = headers.get("Retry-After", "3")
            delay = min(60, max(1, int(retry))) if retry.isdigit() else 3
            time.sleep(min(delay, max(0, deadline - time.monotonic())))

    def operation(self, path, body):
        headers = {**self.headers(), "Content-Type": "application/json"}
        _, response_headers = self.request(
            f"{self.endpoint}/documentintelligence/{path}?api-version={API_VERSION}",
            "POST", json.dumps(body).encode("utf-8"), headers,
        )
        location = response_headers.get("Operation-Location")
        if not location:
            raise RuntimeError("Azure did not return Operation-Location.")
        return self.wait(location)

    def classify(self, pdf, classifier_id):
        validate_classifier_id(classifier_id)
        headers = {**self.headers(), "Content-Type": "application/json"}
        _, response_headers = self.request(
            f"{self.endpoint}/documentintelligence/documentClassifiers/{classifier_id}:analyze"
            f"?api-version={API_VERSION}&split=auto", "POST",
            json.dumps({"base64Source": base64.b64encode(pdf.read_bytes()).decode("ascii")}).encode("utf-8"),
            headers,
        )
        location = response_headers.get("Operation-Location")
        if not location:
            raise RuntimeError("Classifier response did not include Operation-Location.")
        return self.wait(location)


def validate_classifier_id(value):
    if not re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9._~-]{1,63}", value):
        raise ValueError("Invalid classifier ID.")


def train(client, directory, classifier_id, container_url):
    validate_classifier_id(classifier_id)
    container = urlsplit(container_url)
    if (container.scheme != "https" or container.username or container.port or container.fragment
            or not re.fullmatch(r"[a-z0-9]+\.blob\.core\.windows\.net", container.hostname or "")
            or not re.fullmatch(r"/[^/]+/?", container.path) or not container.query):
        raise ValueError("Training source must be an HTTPS public-Azure blob container with SAS.")
    manifest = read_json(directory / "training-manifest.json")
    classes = {}
    paths = []
    training_root = (directory / "training").resolve()
    for sample in manifest:
        doc_type = sample["docType"]
        if not re.fullmatch(r"[a-zA-Z0-9_-]+", doc_type):
            raise ValueError("Invalid training document type.")
        relative = sample["file"].replace("\\", "/")
        if not relative.startswith(doc_type + "/") or relative in paths:
            raise ValueError("Training paths must be unique and match their class.")
        local = training_root.joinpath(*relative.split("/")).resolve()
        if not local.is_relative_to(training_root) or not local.is_file():
            raise ValueError("Training file is missing or outside the training directory.")
        paths.append(relative)
        classes[doc_type] = classes.get(doc_type, 0) + 1
    if len(classes) < 2 or any(count < 5 for count in classes.values()):
        raise ValueError("At least two classes and five separate samples per class are required.")
    for sample, relative in zip(manifest, paths):
        local = training_root.joinpath(*relative.split("/"))
        blob_path = f"{container.path.rstrip('/')}/{classifier_id}/{quote(relative, safe='/')}"
        pdf_url = urlunsplit(container._replace(path=blob_path))
        upload_headers = {
            "x-ms-blob-type": "BlockBlob", "x-ms-version": "2023-11-03",
            "If-None-Match": "*", "Content-Type": "application/pdf",
        }
        client.request(pdf_url, "PUT", local.read_bytes(), upload_headers)
        print(f"Preparing Layout training data: {relative}")
        layout = client.operation("documentModels/prebuilt-layout:analyze", {
            "base64Source": base64.b64encode(local.read_bytes()).decode("ascii"),
        })
        ocr_url = urlunsplit(container._replace(path=blob_path + ".ocr.json"))
        client.request(ocr_url, "PUT", json.dumps(layout).encode("utf-8"),
                       {**upload_headers, "Content-Type": "application/json"})
    client.operation("documentClassifiers:build", {
        "classifierId": classifier_id,
        "description": "Synthetic mortgage classification and document-boundary experiment",
        "docTypes": {doc_type: {"azureBlobSource": {
            "containerUrl": container_url, "prefix": f"{classifier_id}/{doc_type}/",
        }} for doc_type in classes},
    })


def parse_predictions(result, total, known_classes, threshold=0.8):
    """Validate inference page ranges without consulting any ground truth."""
    if not 0 <= threshold <= 1:
        raise ValueError("Review threshold must be between zero and one.")
    if result["status"] != "succeeded":
        raise ValueError("Only succeeded Azure results can be evaluated.")
    if type(total) is not int or total < 1:
        raise ValueError("PDF must have at least one page.")
    owners, segments = {}, []
    for doc in result["analyzeResult"]["documents"]:
        pages = [region["pageNumber"] for region in doc["boundingRegions"]]
        if not pages or any(type(page) is not int or not 1 <= page <= total for page in pages):
            raise ValueError("Classifier returned invalid page numbers.")
        pages = sorted(set(pages))
        if pages != list(range(pages[0], pages[-1] + 1)):
            raise ValueError("Non-contiguous classifier document; refusing to invent a page range.")
        confidence = doc["confidence"]
        if not isinstance(confidence, (int, float)) or not math.isfinite(confidence) or not 0 <= confidence <= 1:
            raise ValueError("Invalid classifier confidence.")
        segment = {
            "docType": doc["docType"], "startPage": pages[0], "endPage": pages[-1],
            "confidence": confidence,
            "needsReview": confidence < threshold or doc["docType"] not in known_classes,
        }
        segments.append(segment)
        for page in pages:
            owners.setdefault(page, []).append(doc["docType"])
    missing = [page for page in range(1, total + 1) if page not in owners]
    overlaps = [page for page, labels in owners.items() if len(labels) > 1]
    return sorted(segments, key=lambda doc: (doc["startPage"], doc["endPage"])), owners, missing, sorted(overlaps)


def evaluate_result(truth, result, threshold=0.8):
    total = truth["pageCount"]
    expected_labels = {}
    expected = set()
    for doc in truth["documents"]:
        start, end = doc["startPage"], doc["endPage"]
        if not (type(start) is int and type(end) is int and 1 <= start <= end <= total):
            raise ValueError("Invalid ground-truth range.")
        expected.add((doc["docType"], start, end))
        for page in range(start, end + 1):
            if page in expected_labels:
                raise ValueError("Ground truth has overlapping pages.")
            expected_labels[page] = doc["docType"]
    if total < 1 or len(expected_labels) != total:
        raise ValueError("Ground truth must cover all pages exactly once.")
    segments, owners, missing, overlaps = parse_predictions(result, total, set(expected_labels.values()), threshold)
    correct = sum(owners.get(page) == [label] for page, label in expected_labels.items())
    predicted = {(doc["docType"], doc["startPage"], doc["endPage"]) for doc in segments}
    matched = len(expected & predicted)
    expected_boundaries = {end for _, _, end in expected if end < total}
    predicted_boundaries = {end for _, _, end in predicted if end < total}
    boundary_matches = len(expected_boundaries & predicted_boundaries)
    return {
        "evidence": "Azure response evaluated against held-out synthetic ground truth",
        "pageCount": total, "predictedDocumentCount": len(segments),
        "pageLabelAccuracy": correct / total,
        "exactDocumentPrecision": matched / len(segments) if segments else 0,
        "exactDocumentRecall": matched / len(expected),
        "boundaryPrecision": boundary_matches / len(predicted_boundaries) if predicted_boundaries else 0,
        "boundaryRecall": boundary_matches / len(expected_boundaries) if expected_boundaries else 0,
        "reviewThreshold": threshold, "missingPages": missing, "overlappingPages": sorted(overlaps),
        "safePageCoverage": not missing and not overlaps,
        "segments": sorted(segments, key=lambda doc: (doc["startPage"], doc["endPage"])),
    }


def evaluate(pdf, truth_path, response_path, output, threshold=0.8):
    truth, response = read_json(truth_path), read_json(response_path)
    reader = PdfReader(pdf)
    if len(reader.pages) != truth["pageCount"]:
        raise ValueError("PDF page count does not match ground truth.")
    metrics = evaluate_result(truth, response, threshold)
    output.mkdir(parents=True, exist_ok=True)
    write_json(output / "metrics.json", metrics)
    fields = ["docType", "startPage", "endPage", "confidence", "needsReview"]
    write_csv(output / "predicted-documents.csv", metrics["segments"], fields)
    if not metrics["safePageCoverage"]:
        raise ValueError("Missing or overlapping pages detected; metrics saved, no split PDFs produced.")
    split_directory = output / f"split-{uuid4().hex}"
    split_directory.mkdir()
    for index, doc in enumerate(metrics["segments"], start=1):
        label = re.sub(r"[^a-zA-Z0-9_-]", "_", doc["docType"])
        review = "-REVIEW" if doc["needsReview"] else ""
        name = f"{index:02}-{label}-pages-{doc['startPage']}-{doc['endPage']}{review}.pdf"
        writer = PdfWriter()
        for page in range(doc["startPage"] - 1, doc["endPage"]):
            writer.add_page(reader.pages[page])
        with (split_directory / name).open("wb") as destination:
            writer.write(destination)
    print(json.dumps({key: value for key, value in metrics.items() if key != "segments"}, indent=2))
    print(f"Copied original PDF pages into {split_directory}")
    return metrics


def run(client, directory, classifier_id, container_url=None, existing=False):
    pdf = directory / "mortgage-package.pdf"
    if not pdf.is_file():
        raise ValueError("Generate the mock package first.")
    if len(PdfReader(pdf).pages) > 2000 or pdf.stat().st_size > 500_000_000:
        raise ValueError("PDF exceeds the S0 service page or byte limit; chunking is not implemented.")
    output = directory / "runs" / uuid4().hex
    output.mkdir(parents=True)
    if not existing:
        if not container_url:
            raise ValueError("Training requires DI_TRAINING_CONTAINER_SAS or deployment configuration.")
        train(client, directory, classifier_id, container_url)
        write_json(output / "build-result.json", {"status": "succeeded", "classifierId": classifier_id})
    response = client.classify(pdf, classifier_id)
    response_path = output / "azure-response.json"
    write_json(response_path, response)
    write_json(output / "run-info.json", {
        "endpoint": client.endpoint, "classifierId": classifier_id,
        "apiVersion": API_VERSION, "split": "auto", "implementation": "python",
    })
    evaluate(pdf, directory / "ground-truth.json", response_path, output)
    return output


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=["generate", "deploy", "run", "evaluate", "all"])
    parser.add_argument("--demo-dir", type=Path, default=ROOT / "demo")
    parser.add_argument("--subscription")
    parser.add_argument("--resource-group", default="rg-mortgage-classifier-demo")
    parser.add_argument("--location", default="swedencentral")
    parser.add_argument("--endpoint", default=os.environ.get("DI_ENDPOINT"))
    parser.add_argument("--classifier-id", default=f"mortgage-python-{uuid4().hex[:20]}")
    parser.add_argument("--existing-classifier", action="store_true")
    parser.add_argument("--allow-resource-creation", action="store_true")
    parser.add_argument("--allow-billable-calls", action="store_true")
    parser.add_argument("--response", type=Path)
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    try:
        if args.command in ("deploy", "all") and (not args.subscription or not args.allow_resource_creation):
            raise ValueError("Deployment requires --subscription and --allow-resource-creation.")
        if args.command in ("run", "all") and not args.allow_billable_calls:
            raise ValueError("Specify --allow-billable-calls to authorize Layout, training, and classification.")
        if args.command in ("generate", "all"):
            generate(args.demo_dir)
        endpoint, container = args.endpoint, os.environ.get("DI_TRAINING_CONTAINER_SAS")
        if args.command in ("deploy", "all"):
            endpoint, container = deploy(args.subscription, args.resource_group, args.location)
            if args.command == "deploy":
                print(f"Endpoint: {endpoint}. Use all for in-process credential configuration and execution.")
        if args.command in ("run", "all"):
            if not endpoint:
                raise ValueError("Supply --endpoint or set DI_ENDPOINT.")
            output = run(DocumentClient(endpoint, args.subscription), args.demo_dir, args.classifier_id,
                         container, args.existing_classifier)
            print(f"Actual Azure results: {output}")
        if args.command == "evaluate":
            if not args.response or not args.output:
                raise ValueError("Evaluation requires --response and --output.")
            evaluate(args.demo_dir / "mortgage-package.pdf", args.demo_dir / "ground-truth.json",
                     args.response, args.output)
    except (ValueError, RuntimeError, OSError, KeyError) as error:
        parser.exit(1, f"Error: {redact(str(error))}\n")


if __name__ == "__main__":
    main()
