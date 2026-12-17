import unittest
from unittest.mock import MagicMock, patch

from content_understanding_demo import ContentUnderstandingClient, measure_segments
from mortgage_demo import ROOT, read_json


class ContentUnderstandingTests(unittest.TestCase):
    def test_actual_result_matches_all_nine_documents(self):
        folder = ROOT / "demo" / "cu-runs" / "d919e3551cfc49039b2115a632423ad2"
        metrics = measure_segments(read_json(folder / "azure-response.json"),
                                   read_json(ROOT / "demo" / "ground-truth.json"))
        self.assertEqual(metrics, read_json(folder / "metrics.json"))
        self.assertEqual(metrics["predictedDocumentCount"], 9)
        self.assertEqual(metrics["exactDocumentRecall"], 1)

    def test_same_type_merge_is_not_an_exact_match(self):
        truth = {"pageCount": 4, "documents": [
            {"docType": "bank_statement", "startPage": 1, "endPage": 2},
            {"docType": "bank_statement", "startPage": 3, "endPage": 4},
        ]}
        operation = {"status": "Succeeded", "result": {"contents": [{"segments": [
            {"category": "bank_statement", "startPageNumber": 1, "endPageNumber": 4},
        ]}]}}
        metrics = measure_segments(operation, truth)
        self.assertEqual(metrics["pageLabelAccuracy"], 1)
        self.assertEqual(metrics["exactDocumentRecall"], 0)
        self.assertEqual(metrics["boundaryRecall"], 0)

    def test_creation_does_not_overwrite_existing_analyzer(self):
        with patch.dict("os.environ", {"DI_ACCESS_TOKEN": "mock"}):
            client = ContentUnderstandingClient("https://test.cognitiveservices.azure.com")
        client.request = MagicMock(return_value=({"value": [{"analyzerId": "existing"}]}, {}))
        with self.assertRaisesRegex(ValueError, "without overwriting"):
            client.create("existing", {})
        self.assertEqual(client.request.call_count, 1)

    def test_invalid_and_missing_segments(self):
        truth = {"pageCount": 1, "documents": [{"docType": "w2", "startPage": 1, "endPage": 1}]}
        empty = {"status": "Succeeded", "result": {"contents": [{"segments": []}]}}
        self.assertFalse(measure_segments(empty, truth)["safePageCoverage"])
        invalid = {"status": "Succeeded", "result": {"contents": [{"segments": [
            {"category": "w2", "startPageNumber": 0, "endPageNumber": 1},
        ]}]}}
        with self.assertRaises(ValueError):
            measure_segments(invalid, truth)

    def test_poll_handles_ga_statuses_and_rejects_external_urls(self):
        with patch.dict("os.environ", {"DI_ACCESS_TOKEN": "mock"}):
            client = ContentUnderstandingClient("https://test.cognitiveservices.azure.com")
        client.request = MagicMock(side_effect=[
            ({"status": "NotStarted"}, {"Retry-After": "1"}),
            ({"status": "Running"}, {}),
            ({"status": "Succeeded", "result": {}}, {}),
        ])
        with patch("content_understanding_demo.time.sleep"):
            result = client.wait_content(client.endpoint + "/contentunderstanding/analyzerResults/test")
        self.assertEqual(result["status"], "Succeeded")
        client.request.reset_mock()
        with self.assertRaises(ValueError):
            client.wait_content("https://different.example/result")
        client.request.assert_not_called()
        client.request.side_effect = None
        client.request.return_value = ({"status": "Failed", "error": {"code": "BadRequest"}}, {})
        with self.assertRaisesRegex(RuntimeError, "failed"):
            client.wait_content(client.endpoint + "/contentunderstanding/analyzerResults/test")


if __name__ == "__main__":
    unittest.main()
