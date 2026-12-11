"""Exercise promotion gates with no GitHub writes or Android builds."""

import hashlib
import tempfile
from pathlib import Path
from types import SimpleNamespace
import unittest
from unittest.mock import patch
import zipfile

from scripts import promote_build96 as m


def dispatch(operation="draft"):
    return {
        "GITHUB_EVENT_NAME": "workflow_dispatch", "GITHUB_REPOSITORY": m.REPO,
        "GITHUB_REF": "refs/heads/main", "DEFAULT_BRANCH": "main",
        "GITHUB_ACTOR": "SaiSurya-06", "TRIGGERING_ACTOR": "SaiSurya-06",
        "PROMOTION_OPERATION": operation, "APPROVED_APK_SHA256": m.APK_SHA,
        "PUBLICATION_ENABLED": "true" if operation == "publish" else "false",
        "RELEASE_CERT_SHA256": m.CERT, "ANDROID_HOME": "/sdk",
    }


def release(draft=True):
    return {
        "id": 123, "draft": draft, "prerelease": False, "target_commitish": m.COMMIT,
        "tag_name": m.TAG, "name": m.TITLE, "author": {"login": "github-actions[bot]"},
        "body": m.NOTES.read_text(),
        "assets": [
            {"id": i, "name": name, "state": "uploaded", "size": 4,
             "browser_download_url": f"https://github.com/{m.REPO}/releases/download/{m.TAG}/{name}"}
            for i, name in enumerate(m.FILES, start=1)
        ],
    }


class DispatchTests(unittest.TestCase):
    def test_each_operation_requires_its_own_switch_state(self):
        for operation in ("draft", "publish"):
            env = dispatch(operation)
            self.assertEqual(m.require_dispatch(env), operation)
            for switched in ("", "false" if operation == "publish" else "true"):
                with self.subTest(operation=operation, value=switched), self.assertRaises(m.PromotionError):
                    m.require_dispatch(dict(env, PUBLICATION_ENABLED=switched))

    def test_wrong_dispatch_fails_closed(self):
        cases = {
            "GITHUB_EVENT_NAME": "pull_request", "GITHUB_REPOSITORY": "fork/MoneyManager-App",
            "GITHUB_REF": "refs/heads/feature", "DEFAULT_BRANCH": "other",
            "GITHUB_ACTOR": "collaborator", "TRIGGERING_ACTOR": "collaborator",
            "PROMOTION_OPERATION": "other", "APPROVED_APK_SHA256": "bad",
            "RELEASE_CERT_SHA256": m.RETIRED, "PREVIOUS_VERSION_CODE": "96",
        }
        for key, value in cases.items():
            with self.subTest(key=key), self.assertRaises(m.PromotionError):
                m.require_dispatch(dict(dispatch(), **{key: value}))


class ProvenanceTests(unittest.TestCase):
    def data(self):
        return [
            {"id": m.RUN, "run_number": 96, "run_attempt": 1, "workflow_id": 316934059,
             "path": ".github/workflows/flutter_ci.yml", "head_branch": "main",
             "head_sha": m.COMMIT, "event": "workflow_dispatch", "status": "completed",
             "conclusion": "success", "head_repository": {"full_name": m.REPO}},
            {"jobs": [{"name": "Build and verify signed APK", "conclusion": "success",
                       "steps": [{"name": "Upload internal signed candidate", "conclusion": "success"}]}]},
            {"id": m.ARTIFACT, "name": m.ARTIFACT_NAME, "expired": False,
             "digest": f"sha256:{m.ARCHIVE_SHA}", "workflow_run": {
                 "id": m.RUN, "head_sha": m.COMMIT, "head_branch": "main"}},
        ]

    def test_pinned_source(self):
        with patch.object(m, "api", side_effect=self.data()) as api:
            m.verify_source()
        self.assertEqual(api.call_args_list[2].args, (f"actions/artifacts/{m.ARTIFACT}",))

    def test_failed_run_or_substituted_artifact(self):
        for index, key, value in (
            (0, "head_sha", "untrusted"), (0, "conclusion", "failure"),
            (0, "run_attempt", 2), (1, "jobs", []),
            (2, "id", 1), (2, "expired", True), (2, "digest", "sha256:bad"),
            (2, "workflow_run", {"id": 1, "head_sha": m.COMMIT}),
        ):
            data = self.data()
            data[index][key] = value
            with self.subTest(key=key), patch.object(m, "api", side_effect=data):
                with self.assertRaises(m.PromotionError):
                    m.verify_source()

    def test_existing_or_wrong_tag(self):
        ref = {"ref": f"refs/tags/{m.TAG}", "object": {"type": "commit", "sha": m.COMMIT}}
        with patch.object(m, "api", return_value=[ref]):
            m.verify_tag(True)
            with self.assertRaises(m.PromotionError):
                m.verify_tag(False)
        ref["object"]["sha"] = "not accepted"
        with patch.object(m, "api", return_value=[ref]), self.assertRaises(m.PromotionError):
            m.verify_tag(True)


class ByteTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.candidate = self.root / "candidate"
        self.candidate.mkdir()

    def test_unexpected_zip_entries_and_digest_are_rejected(self):
        path = self.root / "source.zip"
        with zipfile.ZipFile(path, "w") as archive:
            for name in (*m.FILES, "../unexpected"):
                archive.writestr(name, b"bytes")
        with self.assertRaisesRegex(m.PromotionError, "checksum"):
            m.extract_candidate(path, self.candidate)
        with patch.object(m, "ARCHIVE_SHA", m.sha256(path)):
            with self.assertRaisesRegex(m.PromotionError, "unexpected"):
                m.extract_candidate(path, self.candidate)
        self.assertEqual(list(self.candidate.iterdir()), [])

    def test_valid_zip_and_apk_identity(self):
        path = self.root / "source.zip"
        digest = hashlib.sha256(b"test APK").hexdigest()
        with zipfile.ZipFile(path, "w") as archive:
            archive.writestr(m.APK, b"test APK")
            archive.writestr(m.FILES[1], f"{digest}  {m.APK}\n")
            archive.writestr(m.FILES[2], "metadata")
        with patch.object(m, "ARCHIVE_SHA", m.sha256(path)):
            m.extract_candidate(path, self.candidate)
        badging = ("package: name='com.example.money_manager' versionCode='96' versionName='1.1.2'\n"
                   "application-label:'Money Manager'")
        with patch.object(m, "APK_SHA", digest):
            for fingerprint, version, valid in ((m.CERT, "96", True), (m.RETIRED, "96", False),
                                                (m.CERT, "97", False)):
                report = f"APK Signature Scheme v2): true\nSigner #1 certificate SHA-256 digest: {fingerprint}"
                responses = [SimpleNamespace(stdout=badging.replace("Code='96'", f"Code='{version}'")),
                             SimpleNamespace(stdout=report)]
                with patch.object(m, "execute", side_effect=responses):
                    if valid:
                        m.verify_apk(self.candidate, Path("/sdk"))
                    else:
                        with self.assertRaises(m.PromotionError):
                            m.verify_apk(self.candidate, Path("/sdk"))
        with self.assertRaisesRegex(m.PromotionError, "checksum"):
            m.verify_apk(self.candidate, Path("/sdk"))

    def test_draft_and_public_assets_are_compared_against_original(self):
        for name in m.FILES:
            (self.candidate / name).write_bytes(b"same")

        def download(*args, **kwargs):
            args[1].write_bytes(b"same")

        def curl(*args, **kwargs):
            Path(args[-2]).write_bytes(b"same")

        with patch.object(m, "download_api", side_effect=download):
            m.verify_release(release(), self.candidate, self.root / "draft", draft=True)
        with patch.object(m, "execute", side_effect=curl):
            m.verify_release(release(False), self.candidate, self.root / "public", draft=False)

        def substitute(*args, **kwargs):
            args[1].write_bytes(b"evil")

        with patch.object(m, "download_api", side_effect=substitute):
            with self.assertRaisesRegex(m.PromotionError, "bytes differ"):
                m.verify_release(release(), self.candidate, self.root / "bad", draft=True)


class OperationTests(unittest.TestCase):
    def test_publish_requires_successful_draft_revalidation(self):
        with (
            tempfile.TemporaryDirectory() as location,
            patch.object(m, "find_release", return_value=release()),
            patch.object(m, "verify_tag"),
            patch.object(m, "verify_latest_release"),
            patch.object(m, "verify_source"),
            patch.object(m, "download_api"),
            patch.object(m, "extract_candidate"),
            patch.object(m, "verify_apk"),
            patch.object(m, "verify_release", side_effect=m.PromotionError("asset mismatch")),
            patch.object(m, "api") as write,
        ):
            with self.assertRaisesRegex(m.PromotionError, "asset mismatch"):
                m.promote(dispatch("publish"), Path(location))
            write.assert_not_called()

    def test_publish_rechecks_draft_then_verifies_public_assets(self):
        for altered in (False, True):
            draft = release()
            reread = release()
            if altered:
                reread["assets"][0]["id"] = 999
            events = []
            with (
                tempfile.TemporaryDirectory() as location,
                patch.object(m, "find_release", side_effect=[draft, reread, release(False)]),
                patch.object(m, "verify_tag"),
                patch.object(m, "verify_latest_release"),
                patch.object(m, "verify_source"),
                patch.object(m, "download_api"),
                patch.object(m, "extract_candidate"),
                patch.object(m, "verify_apk"),
                patch.object(m, "verify_release",
                             side_effect=lambda *args, draft: events.append("draft" if draft else "public")),
                patch.object(m, "api", side_effect=lambda *args: events.append(args)) as write,
            ):
                if altered:
                    with self.assertRaisesRegex(m.PromotionError, "draft changed"):
                        m.promote(dispatch("publish"), Path(location))
                    write.assert_not_called()
                else:
                    m.promote(dispatch("publish"), Path(location))
                    self.assertEqual(events, ["draft", ("releases/123", "-X", "PATCH", "-F", "draft=false"), "public"])

    def test_draft_never_patches_release(self):
        with (
            tempfile.TemporaryDirectory() as location,
            patch.object(m, "find_release", side_effect=[None, release()]),
            patch.object(m, "verify_tag"),
            patch.object(m, "verify_latest_release"),
            patch.object(m, "verify_source"),
            patch.object(m, "download_api"),
            patch.object(m, "extract_candidate"),
            patch.object(m, "verify_apk"),
            patch.object(m, "verify_release") as verified,
            patch.object(m, "execute") as cli,
            patch.object(m, "api") as write,
        ):
            m.promote(dispatch(), Path(location))
            self.assertEqual(write.call_args.args[:3], ("git/refs", "-X", "POST"))
            write.assert_called_once()
            self.assertIn("--draft", cli.call_args.args)
            self.assertTrue(verified.call_args.kwargs["draft"])


if __name__ == "__main__":
    unittest.main()
