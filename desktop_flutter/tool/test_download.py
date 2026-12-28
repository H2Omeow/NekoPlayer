import hashlib
import io
from pathlib import Path
import tempfile
import unittest
import urllib.error
from unittest.mock import patch

from download import fetch, fetch_verified


class Response(io.BytesIO):
    def __init__(self, content, length=None):
        super().__init__(content)
        self.headers = {} if length is None else {"Content-Length": str(length)}

    def __enter__(self):
        return self

    def __exit__(self, *arguments):
        return False


class DownloadTests(unittest.TestCase):
    def test_retries_gateway_timeouts(self):
        with tempfile.TemporaryDirectory() as temporary:
            destination = Path(temporary) / "file.bin"
            calls = []

            def opener(url, timeout=90):
                calls.append(url)
                if len(calls) == 1:
                    raise urllib.error.HTTPError(url, 504, "Gateway Time-out", {}, None)
                return Response(b"payload")

            with patch("download.urllib.request.urlopen", side_effect=opener), \
                    patch("download.time.sleep") as sleep:
                fetch("https://example.invalid/file", destination)
            self.assertEqual(destination.read_bytes(), b"payload")
            self.assertEqual(len(calls), 2)
            sleep.assert_called_once()

    def test_retries_when_the_connection_ends_early(self):
        with tempfile.TemporaryDirectory() as temporary:
            destination = Path(temporary) / "file.bin"
            responses = [Response(b"pay", 7), Response(b"payload", 7)]
            with patch("download.urllib.request.urlopen", side_effect=responses), \
                    patch("download.time.sleep") as sleep:
                fetch("https://example.invalid/file", destination)
            self.assertEqual(destination.read_bytes(), b"payload")
            sleep.assert_called_once()

    def test_client_errors_fail_without_retrying(self):
        with tempfile.TemporaryDirectory() as temporary:
            destination = Path(temporary) / "file.bin"
            with patch(
                "download.urllib.request.urlopen",
                side_effect=urllib.error.HTTPError("https://example.invalid", 404, "Not Found", {}, None),
            ) as opener, patch("download.time.sleep"):
                with self.assertRaises(urllib.error.HTTPError):
                    fetch("https://example.invalid/file", destination)
            self.assertEqual(opener.call_count, 1)
            self.assertFalse(destination.exists())

    def test_only_verified_files_are_kept(self):
        with tempfile.TemporaryDirectory() as temporary:
            destination = Path(temporary) / "file.bin"
            good = hashlib.sha256(b"original").hexdigest()
            with patch("download.fetch", side_effect=lambda url, path: path.write_bytes(b"tampered")) as fetched:
                with self.assertRaisesRegex(ValueError, "Checksum mismatch"):
                    fetch_verified("https://example.invalid/file", destination, good)
                self.assertFalse(destination.exists())
                destination.write_bytes(b"original")
                self.assertEqual(fetch_verified("https://example.invalid/file", destination, good), destination)
            fetched.assert_called_once()


if __name__ == "__main__":
    unittest.main()
