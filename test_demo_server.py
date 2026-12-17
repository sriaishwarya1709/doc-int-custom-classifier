from pathlib import Path
import tempfile
import unittest
from zipfile import ZipFile

from pypdf import PdfReader

from demo_server import split_upload
from mortgage_demo import CLASS_PAGES, ROOT, read_json


class BrowserDemoTests(unittest.TestCase):
    def test_live_result_splits_without_ground_truth(self):
        data = (ROOT / "demo" / "mortgage-package.pdf").read_bytes()
        result = read_json(ROOT / "demo" / "runs" / "3a3e082c9e134292a6110bd93fbd8c4d" / "azure-response.json")
        with tempfile.TemporaryDirectory() as folder:
            output = Path(folder)
            summary = split_upload(data, result, CLASS_PAGES, output)
            self.assertEqual(summary["documentCount"], 9)
            self.assertTrue(summary["safePageCoverage"])
            self.assertNotIn("pageLabelAccuracy", summary)
            self.assertEqual(sum(len(PdfReader(path).pages) for path in output.glob("*.pdf")), 25)
            with ZipFile(output / "split-documents.zip") as archive:
                self.assertEqual(len(archive.namelist()), 9)
            self.assertTrue((output / "predicted-documents.csv").is_file())

    def test_missing_pages_do_not_produce_downloadable_splits(self):
        data = (ROOT / "demo" / "mortgage-package.pdf").read_bytes()
        result = {"status": "succeeded", "analyzeResult": {"documents": [
            {"docType": "w2", "confidence": 0.99, "boundingRegions": [{"pageNumber": 1}]},
        ]}}
        with tempfile.TemporaryDirectory() as folder:
            output = Path(folder)
            summary = split_upload(data, result, CLASS_PAGES, output)
            self.assertFalse(summary["safePageCoverage"])
            self.assertEqual(summary["missingPages"], list(range(2, 26)))
            self.assertFalse((output / "split-documents.zip").exists())
            self.assertTrue((output / "summary.json").exists())


if __name__ == "__main__":
    unittest.main()
