import contextlib
import io
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import MagicMock, patch

from pypdf import PdfReader, PdfWriter
from pypdf.generic import ArrayObject, DictionaryObject, NameObject, NumberObject, TextStringObject

import mortgage_demo as demo


def document(kind, pages, confidence=0.99):
    return {"docType": kind, "confidence": confidence,
            "boundingRegions": [{"pageNumber": page} for page in pages]}


def response(documents):
    return {"status": "succeeded", "analyzeResult": {"documents": documents}}


class MortgageDemoTests(unittest.TestCase):
    def setUp(self):
        self.truth = {"pageCount": 6, "documents": [
            {"docType": "bank_statement", "startPage": 1, "endPage": 2},
            {"docType": "bank_statement", "startPage": 3, "endPage": 4},
            {"docType": "w2", "startPage": 5, "endPage": 6},
        ]}

    def test_same_class_merge_fails_boundary_scoring(self):
        metrics = demo.evaluate_result(self.truth, response([
            document("bank_statement", [1, 2, 3, 4]), document("w2", [5, 6]),
        ]))
        self.assertEqual(metrics["pageLabelAccuracy"], 1)
        self.assertEqual(metrics["boundaryRecall"], 0.5)
        self.assertLess(metrics["exactDocumentRecall"], 1)

    def test_missing_overlap_and_review_flags(self):
        metrics = demo.evaluate_result(self.truth, response([
            document("bank_statement", [1, 2, 3], 0.4),
            document("unknown", [3, 4]),
        ]))
        self.assertEqual(metrics["missingPages"], [5, 6])
        self.assertEqual(metrics["overlappingPages"], [3])
        self.assertFalse(metrics["safePageCoverage"])
        self.assertTrue(all(doc["needsReview"] for doc in metrics["segments"]))

    def test_invalid_pages_are_rejected(self):
        for pages in ([0], [7], [1, 3], [1.5], [True], []):
            with self.subTest(pages=pages), self.assertRaises(ValueError):
                demo.evaluate_result(self.truth, response([document("w2", pages)]))

    def test_training_uploads_full_layout_sidecars_before_build(self):
        with tempfile.TemporaryDirectory() as folder, contextlib.redirect_stdout(io.StringIO()):
            directory = Path(folder)
            demo.generate(directory)
            client = MagicMock()
            layout = {"status": "succeeded", "analyzeResult": {
                "modelId": "prebuilt-layout", "apiVersion": demo.API_VERSION,
            }}
            client.operation.return_value = layout
            demo.train(client, directory, "test-classifier",
                       "https://teststorage.blob.core.windows.net/training?sig=mock")
            uploads = client.request.call_args_list
            sidecars = [call for call in uploads if ".pdf.ocr.json?" in call.args[0]]
            self.assertEqual(len(uploads), 60)
            self.assertEqual(len(sidecars), 30)
            self.assertTrue(all(json.loads(call.args[2]) == layout for call in sidecars))
            calls = client.operation.call_args_list
            self.assertEqual(sum(call.args[0] == "documentModels/prebuilt-layout:analyze" for call in calls), 30)
            self.assertEqual(calls[-1].args[0], "documentClassifiers:build")
            self.assertEqual(len(calls[-1].args[1]["docTypes"]), 6)

    def test_package_is_sent_directly_as_base64_with_auto_splitting(self):
        with patch.dict("os.environ", {"DI_ACCESS_TOKEN": "mock", "DI_KEY": ""}):
            client = demo.DocumentClient("https://test-di.cognitiveservices.azure.com")
        client.request = MagicMock(return_value=(None, {
            "Operation-Location": client.endpoint + "/operation",
        }))
        client.wait = MagicMock(return_value=response([]))
        package = demo.ROOT / "demo" / "mortgage-package.pdf"
        client.classify(package, "test-classifier")
        call = client.request.call_args
        self.assertIn("split=auto", call.args[0])
        body = json.loads(call.args[2])
        self.assertEqual(list(body), ["base64Source"])
        self.assertEqual(demo.base64.b64decode(body["base64Source"]), package.read_bytes())

    def test_external_operation_url_does_not_receive_credentials(self):
        with patch.dict("os.environ", {"DI_ACCESS_TOKEN": "mock", "DI_KEY": ""}):
            client = demo.DocumentClient("https://test-di.cognitiveservices.azure.com")
        client.request = MagicMock()
        with self.assertRaises(ValueError):
            client.wait("https://other.cognitiveservices.azure.com/operation")
        client.request.assert_not_called()

    def test_generated_package_has_held_out_instances_and_no_bookmarks(self):
        with tempfile.TemporaryDirectory() as folder, contextlib.redirect_stdout(io.StringIO()):
            directory = Path(folder)
            demo.generate(directory)
            package = PdfReader(directory / "mortgage-package.pdf")
            self.assertEqual(len(package.pages), 25)
            self.assertFalse(package.outline)
            self.assertEqual(package.pages[0].extract_text(), package.pages[24].extract_text())
            self.assertNotEqual(package.pages[1].extract_text(), package.pages[5].extract_text())
            training = demo.read_json(directory / "training-manifest.json")
            self.assertEqual(sum(sample["pageCount"] for sample in training), 90)
            self.assertEqual(len(training), 30)
            self.assertIn("Sample Borrower 101", PdfReader(
                directory / "training" / "w2" / "sample-01.pdf").pages[0].extract_text())
            self.assertIn("Sample Borrower 901", package.pages[0].extract_text())

    def test_original_service_response_splits_original_pdf_pages(self):
        run = demo.ROOT / "demo" / "runs" / "b8721c94430848ee814090be7bf1358c"
        pdf = demo.ROOT / "demo" / "mortgage-package.pdf"
        original = pdf.read_bytes()
        with tempfile.TemporaryDirectory() as folder, contextlib.redirect_stdout(io.StringIO()):
            output = Path(folder)
            metrics = demo.evaluate(pdf, demo.ROOT / "demo" / "ground-truth.json",
                                    run / "azure-response.json", output)
            expected = demo.read_json(run / "metrics.json")
            self.assertEqual(metrics, expected)
            splits = sorted(output.glob("split-*/*.pdf"))
            self.assertEqual(len(splits), 9)
            pages = [page.extract_text() for split in splits for page in PdfReader(split).pages]
            self.assertEqual(pages, [page.extract_text() for page in PdfReader(pdf).pages])
        self.assertEqual(pdf.read_bytes(), original)

    def test_bad_coverage_saves_metrics_without_split_pdfs(self):
        with tempfile.TemporaryDirectory() as folder, contextlib.redirect_stdout(io.StringIO()):
            directory = Path(folder)
            demo.generate(directory)
            result = directory / "bad-response.json"
            demo.write_json(result, response([document("w2", [1])]))
            output = directory / "evaluation"
            with self.assertRaisesRegex(ValueError, "no split PDFs"):
                demo.evaluate(directory / "mortgage-package.pdf", directory / "ground-truth.json",
                              result, output)
            self.assertTrue((output / "metrics.json").exists())
            self.assertEqual(list(output.glob("split-*")), [])

    def test_page_annotation_survives_python_splitting(self):
        with tempfile.TemporaryDirectory() as folder, contextlib.redirect_stdout(io.StringIO()):
            directory = Path(folder)
            demo.generate(directory)
            pdf = directory / "mortgage-package.pdf"
            writer = PdfWriter()
            writer.append(pdf)
            writer.add_annotation(0, DictionaryObject({
                NameObject("/Type"): NameObject("/Annot"),
                NameObject("/Subtype"): NameObject("/Text"),
                NameObject("/Rect"): ArrayObject([NumberObject(n) for n in (10, 10, 30, 30)]),
                NameObject("/Contents"): TextStringObject("Synthetic review note"),
            }))
            with pdf.open("wb") as destination:
                writer.write(destination)
            source = demo.ROOT / "demo" / "runs" / "b8721c94430848ee814090be7bf1358c" / "azure-response.json"
            output = directory / "evaluation"
            demo.evaluate(pdf, directory / "ground-truth.json", source, output)
            first = sorted(output.glob("split-*/*.pdf"))[0]
            annotation = PdfReader(first).pages[0]["/Annots"][0].get_object()
            self.assertEqual(annotation["/Contents"], "Synthetic review note")


if __name__ == "__main__":
    unittest.main()
