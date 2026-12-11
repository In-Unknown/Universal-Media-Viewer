"""Publication boundaries that should never need a real GitHub release to exercise."""
import hashlib
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch, Mock
from contextlib import ExitStack

import build_release
import publish


class ReleaseTests(unittest.TestCase):
    def test_version_and_icons(self):
        self.assertEqual([publish.next_version("0.3.4", part) for part in ("patch", "minor", "major")],
                         ["0.3.5", "0.4.0", "1.0.0"])
        self.assertEqual(publish.next_icon([1, 2, 3], 1), 2)
        self.assertEqual(publish.next_icon([1, 2, 3], 3), 1)
        with self.assertRaises(ValueError):
            publish.next_version("0.3", "minor")

    def test_preview_lifecycle(self):
        version = "0.4.0"
        for kind, expected in (("beta", "0.4.1beta"), ("alpha", "0.4.1alpha"),
                               ("gamma", "0.4.1gamma"), ("stable", "0.4.1")):
            new = publish.next_version(version, kind)
            self.assertEqual(new, expected)
            self.assertGreater(publish.version_key(new), publish.version_key(version))
            version = new
        self.assertEqual(publish.next_version("0.4.1beta", "stable"), "0.4.1")
        for kind in ("minor", "patch", "beta", "alpha", "gamma"):
            with self.assertRaises(ValueError):
                publish.next_version("0.4.1gamma", kind)

    def test_explicit_version_after_preview(self):
        self.assertEqual(publish.choose_version("0.3.6beta", explicit="0.3.7"), "0.3.7")
        for target in ("0.3.5", "0.3.6beta", "invalid"):
            with self.assertRaises(ValueError):
                publish.choose_version("0.3.6beta", explicit=target)
        with self.assertRaises(ValueError):
            publish.choose_version("0.3.5", kind="patch", explicit="0.3.7")

    def test_publish_only_never_deploys_or_cleans_packages(self):
        with tempfile.TemporaryDirectory() as tmp, ExitStack() as stack:
            directory = Path(tmp)
            output = directory / "0.3.7"
            output.mkdir()
            paths = [output / name for name in publish.cleanup.filenames("0.3.7")]
            for path in paths:
                path.write_bytes(b"verified package")
            hashes = {p.name: hashlib.sha256(p.read_bytes()).hexdigest() for p in paths}
            receipt = directory / "local-deployment.json"
            receipt.write_bytes(b'{"version":"0.3.6beta"}')
            saved_receipt = receipt.read_bytes()
            stack.enter_context(patch.object(publish.build, "DIST", directory))
            stack.enter_context(patch.object(publish, "PENDING", directory / "pending.json"))
            stack.enter_context(patch.object(publish.deploy_local, "STATE", receipt))
            stack.enter_context(patch.object(publish.build, "repository", return_value="example/repo"))
            stack.enter_context(patch.object(publish, "prepare_commit", return_value="commit"))
            stack.enter_context(patch.object(publish, "artifacts", return_value=(paths, hashes)))
            stack.enter_context(patch.object(publish, "git", side_effect=lambda *a: "commit" if a[0] == "rev-parse" else ""))
            stack.enter_context(patch.object(publish.build, "upload", return_value=[]))
            stack.enter_context(patch.object(publish.cleanup, "uploaded"))
            deploy_check = stack.enter_context(patch.object(publish, "deployed"))
            launch = stack.enter_context(patch.object(publish.subprocess, "run"))
            remove = stack.enter_context(patch.object(publish.cleanup, "cleanup"))
            state = dict(repo="example/repo", version="0.3.7", message="fix(menu): 修复菜单", icon=1, deploy=False)
            publish.publish(state)
            deploy_check.assert_not_called()
            launch.assert_not_called()
            remove.assert_not_called()
            self.assertEqual(receipt.read_bytes(), saved_receipt)
            self.assertTrue(all(p.is_file() for p in paths))
            self.assertFalse(publish.PENDING.exists())
            # A resumed, already-uploaded publish-only run keeps that boundary.
            publish.cleanup.write_json(publish.PENDING, state)
            publish.publish(state)
            deploy_check.assert_not_called()
            launch.assert_not_called()
            remove.assert_not_called()
            self.assertEqual(receipt.read_bytes(), saved_receipt)

    def test_upload_progress_preserves_stream_bytes(self):
        with tempfile.TemporaryDirectory() as tmp:
            file = Path(tmp) / "package.zip"
            payload = bytes(range(256)) * 50
            file.write_bytes(payload)
            with file.open("rb") as stream, patch("builtins.print"):
                reader = build_release.UploadProgress(stream, file)
                result = bytearray()
                while True:
                    chunk = reader.read(257)
                    if not chunk:
                        break
                    result.extend(chunk)
            self.assertEqual(bytes(result), payload)
            self.assertEqual(reader.sent, len(payload))
            self.assertTrue(reader.complete_reported)

    def test_upload_progress_works_with_http_body_streaming(self):
        import http.client
        with tempfile.TemporaryDirectory() as tmp:
            file = Path(tmp) / "package.zip"
            payload = bytes(range(256)) * 100
            file.write_bytes(payload)
            connection = http.client.HTTPConnection("unit.invalid")
            connection.sock = Mock()
            with file.open("rb") as stream, patch("builtins.print"):
                reader = build_release.UploadProgress(stream, file)
                connection.request("POST", "/upload", body=reader, headers={"Content-Length": str(len(payload))})
            sent = b"".join(bytes(call.args[0]) for call in connection.sock.sendall.call_args_list)
            self.assertEqual(sent.split(b"\r\n\r\n", 1)[1], payload)
            self.assertEqual(reader.sent, len(payload))
            connection.close()

    def test_resume_verifies_before_publication(self):
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp) / "source.zip"
            p.write_bytes(b"sample")
            item = {"name": p.name, "digest": "sha256:" + hashlib.sha256(b"sample").hexdigest(),
                    "state": "uploaded"}
            release = {"id": 1, "draft": True, "target_commitish": "abc",
                       "upload_url": "https://uploads.github.com/mock", "html_url": "mock"}
            with patch.object(build_release, "github_token", return_value="unused"), \
                 patch.object(build_release, "upload_asset") as send, patch.object(build_release, "api") as api:
                def upload():
                    return build_release.upload("example/test", "v1.0.0", "abc", [p], True)
                api.side_effect = [release, [item], [item], dict(release, draft=False)]
                self.assertEqual(upload(), [item])
                send.assert_not_called()
                self.assertEqual(api.call_args.args[0], "PATCH")
                api.reset_mock()
                api.side_effect = [release, [dict(item, digest="other")]]
                with self.assertRaisesRegex(RuntimeError, "different asset"):
                    upload()
                send.assert_not_called()
                api.reset_mock()
                api.side_effect = [release, [], []]
                with self.assertRaisesRegex(RuntimeError, "hashes differ"):
                    upload()
                self.assertFalse(any(call.args[0] == "PATCH" for call in api.call_args_list))


if __name__ == "__main__":
    unittest.main()
