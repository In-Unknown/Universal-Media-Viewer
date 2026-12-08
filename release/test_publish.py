"""Publication boundaries that should never need a real GitHub release to exercise."""
import hashlib
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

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
