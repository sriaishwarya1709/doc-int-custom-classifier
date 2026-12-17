"""Local-only browser demo for the existing Azure Document Intelligence classifier."""

import argparse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import io
import json
from pathlib import Path
import re
import threading
from urllib.parse import urlsplit
from uuid import uuid4
from zipfile import ZipFile

from pypdf import PdfReader, PdfWriter
from pypdf.errors import PdfReadError

from mortgage_demo import API_VERSION, ROOT, DocumentClient, parse_predictions, redact, validate_classifier_id, write_csv, write_json

MAX_UPLOAD = 20 * 1024 * 1024


def split_upload(data, result, known_classes, output):
    reader = PdfReader(io.BytesIO(data))
    segments, _, missing, overlapping = parse_predictions(result, len(reader.pages), known_classes)
    write_json(output / "azure-response.json", result)
    summary = {
        "pageCount": len(reader.pages), "documentCount": len(segments),
        "segments": segments, "missingPages": missing, "overlappingPages": overlapping,
        "safePageCoverage": not missing and not overlapping,
        "evidence": "Live Azure inference; no ground-truth accuracy score",
    }
    write_json(output / "summary.json", summary)
    write_csv(output / "predicted-documents.csv", segments, [
        "docType", "startPage", "endPage", "confidence", "needsReview",
    ])
    if missing or overlapping:
        return summary
    names = []
    for index, segment in enumerate(segments, start=1):
        label = re.sub(r"[^a-zA-Z0-9_-]", "_", segment["docType"])
        name = f"{index:02}-{label}-{segment['startPage']}-{segment['endPage']}.pdf"
        writer = PdfWriter()
        for page in range(segment["startPage"] - 1, segment["endPage"]):
            writer.add_page(reader.pages[page])
        with (output / name).open("wb") as destination:
            writer.write(destination)
        names.append(name)
    with ZipFile(output / "split-documents.zip", "w") as archive:
        for name in names:
            archive.write(output / name, name)
    return summary


def make_handler(client, classifier_id, metadata, output_root, port):
    lock = threading.Lock()

    class Handler(BaseHTTPRequestHandler):
        def send(self, status, content, content_type="application/json", attachment=None):
            self.send_response(status)
            self.send_header("Content-Type", content_type)
            self.send_header("Content-Length", str(len(content)))
            self.send_header("Cache-Control", "no-store")
            self.send_header("X-Content-Type-Options", "nosniff")
            self.send_header("Content-Security-Policy",
                             "default-src 'self'; script-src 'self'; style-src 'self'; "
                             "frame-src 'self' blob:; object-src 'none'; base-uri 'none'; frame-ancestors 'none'")
            if attachment:
                self.send_header("Content-Disposition", f'attachment; filename="{attachment}"')
            self.end_headers()
            self.wfile.write(content)

        def json(self, status, value):
            self.send(status, json.dumps(value).encode("utf-8"))

        def allowed_host(self):
            return self.headers.get("Host") in (f"localhost:{port}", f"127.0.0.1:{port}")

        def do_GET(self):
            if not self.allowed_host():
                self.json(403, {"error": "Invalid local host."})
                return
            path = urlsplit(self.path).path
            static = {"/": ("index.html", "text/html; charset=utf-8"),
                      "/app.js": ("app.js", "text/javascript"), "/style.css": ("style.css", "text/css")}
            if path in static:
                name, content_type = static[path]
                self.send(200, (ROOT / "web" / name).read_bytes(), content_type)
            elif path == "/api/classifier":
                self.json(200, metadata)
            elif path == "/sample.pdf":
                self.send(200, (ROOT / "demo" / "mortgage-package.pdf").read_bytes(), "application/pdf")
            else:
                match = re.fullmatch(r"/download/([0-9a-f]{32})/(split-documents\.zip|azure-response\.json|predicted-documents\.csv)", path)
                if not match:
                    self.json(404, {"error": "Not found."})
                    return
                run_id, name = match.groups()
                file = output_root / run_id / name
                if not file.is_file():
                    self.json(404, {"error": "Result not found."})
                    return
                content_type = "application/zip" if name.endswith(".zip") else "application/octet-stream"
                self.send(200, file.read_bytes(), content_type, name)

        def do_POST(self):
            origin = self.headers.get("Origin")
            if not self.allowed_host() or origin not in (f"http://localhost:{port}", f"http://127.0.0.1:{port}"):
                self.json(403, {"error": "Only this local demo page may submit requests."})
                return
            if self.path != "/api/analyze":
                self.json(404, {"error": "Not found."})
                return
            if self.headers.get("Content-Type") != "application/pdf":
                self.json(415, {"error": "Upload a PDF."})
                return
            length = self.headers.get("Content-Length", "")
            if not length.isdigit() or not 0 < int(length) <= MAX_UPLOAD:
                self.json(413, {"error": "Upload limit is 20 MB for this local demo."})
                return
            if not lock.acquire(blocking=False):
                self.json(409, {"error": "An analysis is already running. Wait for it to complete."})
                return
            try:
                self.connection.settimeout(120)
                data = self.rfile.read(int(length))
                if len(data) != int(length) or not data.startswith(b"%PDF-"):
                    raise ValueError("Invalid or incomplete PDF.")
                reader = PdfReader(io.BytesIO(data))
                if reader.is_encrypted or not 0 < len(reader.pages) <= 2000:
                    raise ValueError("Use an unencrypted PDF with 1 to 2,000 pages.")
                run_id = uuid4().hex
                output = output_root / run_id
                output.mkdir(parents=True)
                pdf = output / "input.pdf"
                pdf.write_bytes(data)
                result = client.classify(pdf, classifier_id)
                summary = split_upload(data, result, metadata["classes"], output)
                summary["runId"] = run_id
                self.json(200, summary)
            except (ValueError, PdfReadError) as error:
                print(f"Invalid upload or classifier ranges: {redact(str(error))}", flush=True)
                self.json(400, {"error": redact(str(error))})
            except (RuntimeError, OSError, KeyError) as error:
                print(f"Analysis failed: {redact(str(error))}", flush=True)
                self.json(502, {"error": redact(str(error))})
            finally:
                lock.release()

    return Handler


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--subscription", required=True)
    parser.add_argument("--endpoint", required=True)
    parser.add_argument("--classifier-id", required=True)
    parser.add_argument("--port", type=int, default=8765)
    parser.add_argument("--allow-billable-calls", action="store_true")
    args = parser.parse_args()
    if not args.allow_billable_calls:
        parser.error("Specify --allow-billable-calls; clicking Analyze makes a billable Azure call.")
    if not 1024 <= args.port <= 65535:
        parser.error("Choose a port from 1024 to 65535.")
    validate_classifier_id(args.classifier_id)
    client = DocumentClient(args.endpoint, args.subscription)
    model, _ = client.request(
        f"{client.endpoint}/documentintelligence/documentClassifiers/{args.classifier_id}?api-version={API_VERSION}",
        headers=client.headers(),
    )
    metadata = {"classifierId": model["classifierId"], "apiVersion": model["apiVersion"],
                "endpoint": client.endpoint, "classes": sorted(model["docTypes"]),
                "source": "Verified live Document Intelligence resource"}
    output_root = ROOT / "demo" / "ui-runs"
    output_root.mkdir(exist_ok=True)
    server = ThreadingHTTPServer(("127.0.0.1", args.port),
                                make_handler(client, args.classifier_id, metadata, output_root, args.port))
    print(f"Verified classifier {args.classifier_id}. Open http://localhost:{args.port}", flush=True)
    print("Local demo only. Use synthetic data; uploads and results persist under demo/ui-runs.", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("Stopping local demo.", flush=True)
    finally:
        server.server_close()


if __name__ == "__main__":
    main()
