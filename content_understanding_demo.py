"""Create and test a separate Studio-visible Content Understanding analyzer."""

import argparse
import json
from pathlib import Path
import re
import time
from urllib.parse import urlsplit
from uuid import uuid4

from mortgage_demo import DocumentClient, ROOT, read_json, redact, write_csv, write_json

CU_API_VERSION = "2025-11-01"


class ContentUnderstandingClient(DocumentClient):
    def wait_content(self, url, timeout=1800):
        parsed = urlsplit(url)
        if (parsed.scheme != "https" or parsed.netloc != urlsplit(self.endpoint).netloc
                or parsed.username or parsed.fragment):
            raise ValueError("Operation URL is outside the selected resource.")
        deadline = time.monotonic() + timeout
        while True:
            operation, headers = self.request(url, headers=self.headers())
            status = operation["status"].lower()
            if status == "succeeded":
                return operation
            if status not in ("running", "notstarted"):
                raise RuntimeError(f"Content Understanding operation {status}: {redact(json.dumps(operation.get('error')))}")
            if time.monotonic() >= deadline:
                raise RuntimeError("Content Understanding polling timed out; the service operation may still run.")
            retry = headers.get("Retry-After", "3")
            delay = min(60, max(1, int(retry))) if retry.isdigit() else 3
            time.sleep(min(delay, max(0, deadline - time.monotonic())))

    def create(self, analyzer_id, definition):
        existing, _ = self.request(
            f"{self.endpoint}/contentunderstanding/analyzers?api-version={CU_API_VERSION}",
            headers=self.headers(),
        )
        if any(item["analyzerId"] == analyzer_id for item in existing["value"]):
            raise ValueError("Analyzer already exists; omit --create to test it without overwriting.")
        _, headers = self.request(
            f"{self.endpoint}/contentunderstanding/analyzers/{analyzer_id}?api-version={CU_API_VERSION}",
            "PUT", json.dumps(definition).encode("utf-8"),
            {**self.headers(), "Content-Type": "application/json"},
        )
        location = headers.get("Operation-Location")
        if not location:
            raise RuntimeError("Analyzer creation did not return Operation-Location.")
        return self.wait_content(location)

    def analyze_pdf(self, analyzer_id, pdf):
        _, headers = self.request(
            f"{self.endpoint}/contentunderstanding/analyzers/{analyzer_id}:analyzeBinary?api-version={CU_API_VERSION}",
            "POST", pdf.read_bytes(), {**self.headers(), "Content-Type": "application/pdf"},
        )
        location = headers.get("Operation-Location")
        if not location:
            raise RuntimeError("Analysis did not return Operation-Location.")
        return self.wait_content(location)


def measure_segments(operation, truth):
    if operation["status"].lower() != "succeeded":
        raise ValueError("Only succeeded Content Understanding results can be evaluated.")
    total = truth["pageCount"]
    segments = []
    for content in operation["result"]["contents"]:
        for segment in content.get("segments", []):
            start, end = segment["startPageNumber"], segment["endPageNumber"]
            if type(start) is not int or type(end) is not int or not 1 <= start <= end <= total:
                raise ValueError("Invalid Content Understanding segment page range.")
            segments.append({
                "docType": segment["category"], "startPage": start, "endPage": end,
            })
    owners = {}
    for segment in segments:
        for page in range(segment["startPage"], segment["endPage"] + 1):
            owners.setdefault(page, []).append(segment["docType"])
    expected_labels = {}
    expected = set()
    for doc in truth["documents"]:
        expected.add((doc["docType"], doc["startPage"], doc["endPage"]))
        for page in range(doc["startPage"], doc["endPage"] + 1):
            expected_labels[page] = doc["docType"]
    predicted = {(doc["docType"], doc["startPage"], doc["endPage"]) for doc in segments}
    expected_edges = {end for _, _, end in expected if end < total}
    predicted_edges = {end for _, _, end in predicted if end < total}
    matches = len(expected & predicted)
    edges = len(expected_edges & predicted_edges)
    missing = [page for page in range(1, total + 1) if page not in owners]
    overlapping = [page for page, labels in owners.items() if len(labels) > 1]
    return {
        "evidence": "Separate Content Understanding live run; not Document Intelligence classifier results",
        "pageCount": total, "predictedDocumentCount": len(segments),
        "pageLabelAccuracy": sum(owners.get(page) == [label] for page, label in expected_labels.items()) / total,
        "exactDocumentPrecision": matches / len(segments) if segments else 0,
        "exactDocumentRecall": matches / len(expected),
        "boundaryPrecision": edges / len(predicted_edges) if predicted_edges else 0,
        "boundaryRecall": edges / len(expected_edges) if expected_edges else 0,
        "missingPages": missing, "overlappingPages": sorted(overlapping),
        "safePageCoverage": not missing and not overlapping,
        "segments": sorted(segments, key=lambda doc: doc["startPage"]),
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--subscription", required=True)
    parser.add_argument("--endpoint", required=True)
    parser.add_argument("--analyzer-id", default="mortgage_package_studio_demo")
    parser.add_argument("--create", action="store_true")
    parser.add_argument("--allow-billable-calls", action="store_true")
    parser.add_argument("--demo-dir", type=Path, default=ROOT / "demo")
    args = parser.parse_args()
    if not args.allow_billable_calls:
        parser.error("Specify --allow-billable-calls to authorize analyzer creation and testing.")
    if not re.fullmatch(r"[a-zA-Z0-9._]{1,64}", args.analyzer_id):
        parser.error("Invalid analyzer ID.")
    client = ContentUnderstandingClient(args.endpoint, args.subscription)
    output = args.demo_dir / "cu-runs" / uuid4().hex
    output.mkdir(parents=True)
    if args.create:
        definition = read_json(ROOT / "content-understanding" / "analyzer.json")
        client.create(args.analyzer_id, definition)
        print(f"Created separate Content Understanding analyzer: {args.analyzer_id}", flush=True)
    analyzer, _ = client.request(
        f"{client.endpoint}/contentunderstanding/analyzers/{args.analyzer_id}?api-version={CU_API_VERSION}",
        headers=client.headers(),
    )
    write_json(output / "analyzer.json", analyzer)
    print("Analyzing the full 25-page package through Content Understanding.", flush=True)
    operation = client.analyze_pdf(args.analyzer_id, args.demo_dir / "mortgage-package.pdf")
    write_json(output / "azure-response.json", operation)
    metrics = measure_segments(operation, read_json(args.demo_dir / "ground-truth.json"))
    write_json(output / "metrics.json", metrics)
    write_csv(output / "predicted-documents.csv", metrics["segments"], ["docType", "startPage", "endPage"])
    write_json(output / "run-info.json", {
        "endpoint": client.endpoint, "analyzerId": args.analyzer_id,
        "apiVersion": CU_API_VERSION, "service": "Content Understanding",
    })
    print(json.dumps(metrics, indent=2), flush=True)
    print(f"Saved separate Content Understanding evidence: {output}", flush=True)


if __name__ == "__main__":
    main()
