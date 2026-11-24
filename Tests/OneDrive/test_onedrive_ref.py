import copy
import hashlib
import importlib.util
import io
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location("onedrive_ref", Path(__file__).parents[2] / "scripts/onedrive-ref.py")
od = importlib.util.module_from_spec(spec)
spec.loader.exec_module(od)


class GraphStub:
    def __init__(self, item):
        self.item = item
        self.calls = 0

    def metadata(self, relative):
        self.calls += 1
        return self.item

    def request(self, path):
        self.calls += 1
        return {"download": "https://example.files.1drv.com/content"} if path.endswith("/content") else self.item


class OneDriveTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.home = Path(self.temp.name)
        self.root = self.home / "OneDrive"
        self.root.mkdir()
        self.config = {"stagingRoot": str(self.root), "folder": od.FOLDER, "driveId": "drive", "role": "sender"}
        self.source = self.home / "项目.pdf"
        self.source.write_bytes(b"saved document\n")
        self.payload = self.source.read_bytes()
        self.sha = hashlib.sha256(self.payload).hexdigest()
        self.item = {"id": "item", "name": self.sha + "-项目.pdf", "webUrl": "https://onedrive.live.com/?id=item",
                     "parentReference": {"id": "parent", "driveId": "drive"}, "file": {},
                     "size": len(self.payload), "cTag": "version-1", "eTag": "metadata-1"}
        # Graph's file facet is commonly an object with MIME/hash data.
        self.item["file"] = {"mimeType": "application/pdf"}

    def reference(self):
        path, _ = od.stage_file(self.source, self.config)
        return od.reference_for(path, self.config, GraphStub(self.item), pause=lambda _: None)

    def test_snapshot_does_not_move_or_overwrite_source(self):
        first, sha = od.stage_file(self.source, self.config)
        self.assertEqual(sha, self.sha)
        self.assertEqual(first.read_bytes(), self.payload)
        self.assertEqual(self.source.read_bytes(), self.payload)
        self.source.write_bytes(b"new content")
        second, _ = od.stage_file(self.source, self.config)
        self.assertNotEqual(first, second)
        self.assertEqual(first.read_bytes(), self.payload)

    def test_unchanged_content_reuses_snapshot(self):
        first, _ = od.stage_file(self.source, self.config)
        second, _ = od.stage_file(self.source, self.config)
        self.assertEqual(first, second)
        self.assertEqual(len(list((self.root / od.FOLDER).iterdir())), 1)

    def test_symlinks_and_directories_rejected(self):
        link = self.home / "link.pdf"
        link.symlink_to(self.source)
        for source in [link, self.root]:
            with self.assertRaises(od.RefError):
                od.stage_file(source, self.config)

    def test_changed_during_copy_is_rejected(self):
        original = od.shutil.copyfileobj
        def change_after_copy(origin, target, length):
            original(origin, target, length)
            self.source.write_bytes(b"new content during capture")
        with patch.object(od.shutil, "copyfileobj", change_after_copy), self.assertRaises(od.RefError):
            od.stage_file(self.source, self.config)
        self.assertEqual(list((self.root / od.FOLDER).iterdir()), [])

    def test_bad_existing_snapshot_is_not_replaced(self):
        path, _ = od.stage_file(self.source, self.config)
        path.write_bytes(b"tampered")
        with self.assertRaises(od.RefError):
            od.stage_file(self.source, self.config)
        self.assertEqual(path.read_bytes(), b"tampered")

    def test_pending_upload_is_bounded_and_never_produces_link(self):
        path, _ = od.stage_file(self.source, self.config)
        graph = GraphStub(None)
        with self.assertRaises(od.RefError):
            od.reference_for(path, self.config, graph, attempts=3, pause=lambda _: None)
        self.assertEqual(graph.calls, 3)

    def test_wrong_size_or_pending_operations_not_ready(self):
        path, _ = od.stage_file(self.source, self.config)
        for change in [{"size": 1000}, {"pendingOperations": {"pendingContentUpdate": True}}]:
            item = self.item | change
            with self.assertRaises(od.RefError):
                od.reference_for(path, self.config, GraphStub(item), attempts=1)

    def test_reference_has_private_web_link_and_no_token(self):
        ref = self.reference()
        self.assertEqual(ref["sha256"], self.sha)
        self.assertEqual(ref["mode"], "snapshot")
        self.assertNotIn("access_token", json.dumps(ref))
        self.assertNotIn("downloadUrl", json.dumps(ref))

    def test_download_verifies_actual_bytes(self):
        ref = self.reference()
        with patch.object(od, "open_storage", return_value=io.BytesIO(self.payload)) as network:
            result = od.download_reference(ref, self.home / "mini", self.config, GraphStub(self.item))
        self.assertEqual(result.read_bytes(), self.payload)
        # The storage request has no Graph bearer header.
        self.assertIsInstance(network.call_args.args[0], str)

    def test_personal_content_host_is_allowed_exactly_and_still_verifies_bytes(self):
        url = "https://my.microsoftpersonalcontent.com/personal/test/download?tempauth=example"
        self.assertTrue(od.storage_url_allowed(url))
        for bad in [url.replace("https:", "http:"), url.replace(".com/", ".com.evil.example/"),
                    url.replace("my.microsoft", "other.microsoft"), url.replace("https://", "https://user:pass@")]:
            self.assertFalse(od.storage_url_allowed(bad))
        graph = GraphStub(self.item)
        request = graph.request
        graph.request = lambda path: {"download": url} if path.endswith("/content") else request(path)
        with patch.object(od, "open_storage", return_value=io.BytesIO(self.payload)) as network:
            result = od.download_reference(self.reference(), self.home / "personal-mini", self.config, graph)
        self.assertEqual(result.read_bytes(), self.payload)
        network.assert_called_once_with(url)

    def test_modified_or_extra_bytes_are_not_delivered(self):
        ref = self.reference()
        for data in [b"X" * len(self.payload), self.payload + b"extra", b"short"]:
            home = self.home / ("failed-" + str(len(data)))
            with patch.object(od, "open_storage", return_value=io.BytesIO(data)), self.assertRaises(od.RefError):
                od.download_reference(ref, home, self.config, GraphStub(self.item))
            self.assertEqual(list((home / "cache").iterdir()), [])

    def test_other_drive_or_changed_version_is_rejected_before_download(self):
        ref = self.reference()
        for config, item in [
            (self.config | {"driveId": "other"}, self.item),
            (self.config, self.item | {"cTag": "version-2"}),
            (self.config, self.item | {"parentReference": {"id": "moved"}}),
        ]:
            with patch.object(od, "open_storage") as network, self.assertRaises(od.RefError):
                od.download_reference(ref, self.home / "mini", config, GraphStub(item))
            network.assert_not_called()

    def test_untrusted_references_and_storage_redirects_rejected(self):
        ref = self.reference()
        for change in [{"url": "https://evil.example/file"}, {"sha256": "../bad"}, {"size": True}, {"size": od.MAX_BYTES + 1}]:
            with self.assertRaises(od.RefError):
                od.validate_reference(ref | change)
        graph = GraphStub(self.item)
        request = graph.request
        graph.request = lambda path: {"download": "https://evil.example/file"} if path.endswith("/content") else request(path)
        with patch.object(od, "open_storage") as network, self.assertRaises(od.RefError):
            od.download_reference(ref, self.home / "mini", self.config, graph)
        network.assert_not_called()

    def test_private_config_permissions(self):
        path = self.home / "private" / "config.json"
        od.private_write(path, "{}")
        self.assertEqual(path.stat().st_mode & 0o777, 0o600)
        self.assertEqual(path.parent.stat().st_mode & 0o777, 0o700)

    def test_long_names_preserve_extension_and_fit_onedrive_component_limit(self):
        for original in ["项目" * 180 + ".pdf", "😀" * 180 + ".pptx"]:
            name = od.safe_name(original)
            self.assertEqual(Path(name).suffix, Path(original).suffix)
            self.assertLessEqual(len(name.encode("utf-16-le")), 280)

    def test_rclone_authorization_accepts_json_and_encoded_config_without_printing_tokens(self):
        token = {"access_token": "fake-access", "refresh_token": "fake-refresh", "expiry": "2030-01-01T00:00:00Z"}
        encoded = od.base64.urlsafe_b64encode(json.dumps({"token": json.dumps(token)}).encode()).decode().rstrip("=")
        for payload in [json.dumps(token), encoded]:
            raw = "Paste the following into your remote machine --->\n" + payload + "\n<---End paste\n"
            self.assertEqual(od.authorization_token(raw), token)
        with self.assertRaises(od.RefError):
            od.authorization_token("incomplete authorization")

    def test_custom_scopes_do_not_enable_legacy_scope_override(self):
        for role, scopes in [("sender", "Files.ReadWrite offline_access"), ("reader", "Files.Read offline_access")]:
            settings = od.authorization_options(role)
            self.assertEqual(settings["access_scopes"], scopes)
            self.assertEqual(settings["disable_site_permission"], "false")
            self.assertNotIn(".All", settings["access_scopes"])

    def test_storage_redirect_cannot_downgrade_or_forward_graph_bearer(self):
        handler = od.StorageRedirect()
        request = od.urllib.request.Request("https://example.files.1drv.com/file", headers={"Authorization": "Bearer private"})
        for url in ["http://example.files.1drv.com/file", "https://evil.example/file"]:
            with self.assertRaises(od.RefError):
                handler.redirect_request(request, None, 302, "", {}, url)
        redirected = handler.redirect_request(request, None, 302, "", {}, "https://other.files.1drv.com/file")
        self.assertFalse(redirected.has_header("Authorization"))

    def test_reader_cannot_upload(self):
        path, _ = od.stage_file(self.source, self.config)
        graph = GraphStub(None)
        with self.assertRaises(od.RefError):
            od.upload_snapshot(path, self.config | {"role": "reader"}, graph)
        self.assertEqual(graph.calls, 0)

    def test_existing_cloud_object_is_preserved(self):
        path, _ = od.stage_file(self.source, self.config)
        graph = GraphStub(self.item)
        od.upload_snapshot(path, self.config, graph)
        self.assertEqual(graph.calls, 1)
        graph = GraphStub(self.item | {"size": 9999})
        with self.assertRaises(od.RefError):
            od.upload_snapshot(path, self.config, graph)
        self.assertEqual(graph.calls, 1)

    def test_only_selected_snapshot_is_uploaded_with_fail_on_conflict(self):
        path, _ = od.stage_file(self.source, self.config)
        calls = []
        class UploadGraph:
            def metadata(self, relative):
                return None
            def request(self, endpoint, method="GET", body=None):
                calls.append((endpoint, method, body))
                return {"id": "folder", "folder": {}}
        od.upload_snapshot(path, self.config, UploadGraph())
        self.assertEqual(calls[0][1:], ("POST", {"name": od.FOLDER, "folder": {}, "@microsoft.graph.conflictBehavior": "fail"}))
        self.assertIn("conflictBehavior=fail", calls[1][0])
        self.assertEqual(calls[1][1:], ("PUT", self.payload))


if __name__ == "__main__":
    unittest.main()
