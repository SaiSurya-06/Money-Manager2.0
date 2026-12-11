"""Promote the one owner-accepted APK through the protected release workflow."""

import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import zipfile


REPO = "SaiSurya-06/MoneyManager-App"
COMMIT = "5f652467f344d8af617f7a28e5f7fcb80f37a279"
RUN = 46738458953
ARTIFACT = 15539015197
ARTIFACT_NAME = "MoneyManager-signed-candidate-96"
ARCHIVE_SHA = "a36925ebe2bc8e784be1f09c5a42b2c1297b6cd384cf77e68823c5563d2556ad"
APK_SHA = "077b2f7f6b145fa43139d8aae94c7cca9ff36b4d06a292c9bc78060d9c7942e8"
CERT = "be036266d1f5fec18450e0bf3d45ae31bdb87c9ef9581e4b742933718788feea"
RETIRED = "91104c4a2ce8535d81f74cf8e5a6d3dcbe99a9ee181d32932fc7164000b78ada"
TAG = "v1.1.2-build96"
TITLE = "Money Manager 1.1.2 (Build 96)"
APK = "Money-Manager-1.1.2-build96.apk"
FILES = (APK, APK + ".sha256", APK + ".metadata.txt")
NOTES = Path(__file__).resolve().parent.parent / "docs" / "reports" / "release" / "BUILD_96_RELEASE_NOTES.md"
MAX_FILE_SIZE = 150_000_000


class PromotionError(Exception):
    """A failed promotion gate."""


def require(condition, message):
    if not condition:
        raise PromotionError(message)


def execute(*args, **kwargs):
    return subprocess.run(args, check=True, **kwargs)


def api(path, *args):
    command = ("gh", "api", f"repos/{REPO}/{path}", *args)
    return json.loads(execute(*command, capture_output=True, text=True).stdout)


def require_dispatch(env):
    require(env.get("GITHUB_EVENT_NAME") == "workflow_dispatch"
            and env.get("GITHUB_REPOSITORY") == REPO
            and env.get("GITHUB_REF") == "refs/heads/main"
            and env.get("DEFAULT_BRANCH") == "main",
            "Promotion requires a manual dispatch on the repository's default branch.")
    owner = REPO.split("/")[0].lower()
    require(all(env.get(name, "").lower() == owner
                for name in ("GITHUB_ACTOR", "TRIGGERING_ACTOR")),
            "The repository owner must dispatch and trigger this run.")
    require(env.get("APPROVED_APK_SHA256") == APK_SHA,
            "Explicit approval must name the pinned APK SHA-256.")
    operation = env.get("PROMOTION_OPERATION")
    require(operation in {"draft", "publish"}, "Unknown promotion operation.")
    enabled = env.get("PUBLICATION_ENABLED")
    require(enabled == ("true" if operation == "publish" else "false"),
            "The protected publication switch does not match the requested operation.")
    environment_signer = env.get("RELEASE_CERT_SHA256", "").replace(":", "").lower()
    require(environment_signer == CERT and environment_signer != RETIRED,
            "The protected production signer does not match Build 96.")
    previous = env.get("PREVIOUS_VERSION_CODE") or "63"
    require(previous.isascii() and previous.isdecimal() and len(previous) <= 10
            and 63 <= int(previous) < 96, "Build 96 must exceed the protected release floor.")
    return operation


def verify_source():
    run = api(f"actions/runs/{RUN}")
    expected = {
        "id": RUN, "run_number": 96, "run_attempt": 1, "workflow_id": 316934059,
        "path": ".github/workflows/flutter_ci.yml", "head_branch": "main",
        "head_sha": COMMIT, "event": "workflow_dispatch", "status": "completed",
        "conclusion": "success",
    }
    require(all(run.get(key) == value for key, value in expected.items())
            and run.get("head_repository", {}).get("full_name") == REPO,
            "The pinned source run is not the accepted successful main build.")
    jobs = api(f"actions/runs/{RUN}/attempts/1/jobs")["jobs"]
    require(any(job["name"] == "Build and verify signed APK"
                and job["conclusion"] == "success"
                and any(step["name"] == "Upload internal signed candidate"
                        and step["conclusion"] == "success"
                        for step in job["steps"])
                for job in jobs), "The protected signed-candidate upload did not succeed.")
    artifact = api(f"actions/artifacts/{ARTIFACT}")
    source = artifact.get("workflow_run", {})
    require(artifact.get("id") == ARTIFACT and artifact.get("name") == ARTIFACT_NAME
            and artifact.get("expired") is False
            and artifact.get("digest") == f"sha256:{ARCHIVE_SHA}"
            and source.get("id") == RUN and source.get("head_sha") == COMMIT
            and source.get("head_branch") == "main",
            "The pinned artifact is unavailable or its provenance does not match.")


def sha256(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def download_api(path, target, limit=MAX_FILE_SIZE, *, release_asset=False):
    # Let gh handle authenticated API redirects. Bound bytes written to disk.
    command = ("gh", "api", f"repos/{REPO}/{path}")
    if release_asset:
        command += ("-H", "Accept: application/octet-stream")
    with subprocess.Popen(
        command, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
    ) as process:
        try:
            size = 0
            with target.open("xb") as stream:
                while chunk := process.stdout.read(1024 * 1024):
                    size += len(chunk)
                    require(size <= limit, "Download exceeds the expected size limit.")
                    stream.write(chunk)
            require(process.wait() == 0, "GitHub asset download failed.")
        finally:
            if process.poll() is None:
                process.kill()


def extract_candidate(archive, directory):
    require(sha256(archive) == ARCHIVE_SHA, "Source ZIP checksum does not match.")
    with zipfile.ZipFile(archive) as zipped:
        entries = zipped.infolist()
        require(sorted(entry.filename for entry in entries) == sorted(FILES),
                "Source ZIP has unexpected or duplicate entries.")
        for entry in entries:
            limit = MAX_FILE_SIZE if entry.filename == APK else 16384
            require(0 < entry.file_size <= limit, "Source ZIP entry size is invalid.")
            # Copy bytes to an exact allowlisted filename without extracting paths or links.
            with zipped.open(entry) as source, (directory / entry.filename).open("xb") as target:
                shutil.copyfileobj(source, target)


def verify_apk(directory, tools):
    path = directory / APK
    require(sha256(path) == APK_SHA, "APK checksum does not match the accepted bytes.")
    sidecar = (directory / FILES[1]).read_text().split()
    require(sidecar == [APK_SHA, APK], "The checksum sidecar is invalid.")
    badging = execute(str(tools / "aapt"), "dump", "badging", str(path),
                      capture_output=True, text=True).stdout
    package = "package: name='com.example.money_manager' versionCode='96' versionName='1.1.2'"
    require(any(line == package or line.startswith(package + " ")
                for line in badging.splitlines()) and "application-label:'Money Manager'"
            in badging.splitlines(), "APK package identity does not match Build 96.")
    report = execute(str(tools / "apksigner"), "verify", "--verbose", "--print-certs",
                     str(path), capture_output=True, text=True).stdout
    signers = re.findall(r"^Signer #\d+ certificate SHA-256 digest: ([a-f0-9]{64})$",
                         report, re.MULTILINE)
    require(signers == [CERT] and RETIRED not in report
            and "APK Signature Scheme v2): true" in report,
            "APK signatures or certificate do not match the approved production signer.")


def find_release():
    rows = execute("gh", "api", f"repos/{REPO}/releases?per_page=100",
                   "--paginate", "--jq", '.[] | @json',
                   capture_output=True, text=True).stdout.splitlines()
    matches = [release for release in map(json.loads, rows) if release["tag_name"] == TAG]
    require(len(matches) <= 1, "Multiple releases use the intended tag.")
    return matches[0] if matches else None


def verify_tag(expect_existing):
    refs = api(f"git/matching-refs/tags/{TAG}")
    matches = [ref for ref in refs if ref["ref"] == f"refs/tags/{TAG}"]
    if not expect_existing:
        require(not matches, "Release tag already exists.")
        return
    require(len(matches) == 1 and matches[0]["object"]["type"] == "commit"
            and matches[0]["object"]["sha"] == COMMIT,
            "The release tag does not point directly to the tested commit.")


def verify_release(release, candidate, directory, draft):
    require(release is not None and release.get("draft") is draft
            and release.get("prerelease") is False
            and release.get("target_commitish") == COMMIT
            and release.get("tag_name") == TAG
            and release.get("name") == TITLE
            and release.get("author", {}).get("login") == "github-actions[bot]"
            and release.get("body", "").strip() == NOTES.read_text().strip(),
            "The release is not the expected workflow-created Build 96 release.")
    assets = release["assets"]
    require(sorted(asset["name"] for asset in assets) == sorted(FILES),
            "Release assets have unexpected or duplicate filenames.")
    directory.mkdir()
    for asset in assets:
        name = asset["name"]
        original = candidate / name
        require(asset.get("state") == "uploaded"
                and asset.get("size") == original.stat().st_size,
                f"Release asset metadata differs for {name}.")
        target = directory / name
        if draft:
            asset_id = asset["id"]
            require(type(asset_id) is int and asset_id > 0, "Invalid release asset ID.")
            download_api(f"releases/assets/{asset_id}", target, original.stat().st_size,
                         release_asset=True)
        else:
            url = f"https://github.com/{REPO}/releases/download/{TAG}/{name}"
            require(asset.get("browser_download_url") == url, "Unexpected public asset URL.")
            execute("curl", "--fail", "--silent", "--show-error", "--location",
                    "--proto", "=https", "--proto-redir", "=https", "--retry", "5",
                    "--retry-all-errors", "--max-time", "90", "--max-filesize",
                    str(original.stat().st_size), "--output", str(target), url)
        require(sha256(target) == sha256(original), f"Release bytes differ for {name}.")


def release_revision(release):
    if release is None:
        return None
    return (
        release["id"], release["draft"], release["tag_name"], release["target_commitish"],
        release["name"], release["body"], release["prerelease"], release["author"]["login"],
        sorted((asset["id"], asset["name"], asset.get("updated_at"), asset.get("digest"))
               for asset in release["assets"]),
    )


def verify_latest_release():
    require(api("releases/latest").get("tag_name") == "v1.1.1-build63",
            "The latest public release changed. Review the Build 96 promotion.")


def promote(env, workspace):
    operation = require_dispatch(env)
    # Check the destination before any write, and only download the pinned artifact.
    release = find_release()
    if operation == "draft":
        require(release is None, "A draft or public release already uses this tag.")
    verify_tag(operation == "publish")
    verify_latest_release()
    verify_source()

    archive = workspace / "source.zip"
    download_api(f"actions/artifacts/{ARTIFACT}/zip", archive)
    candidate = workspace / "candidate"
    candidate.mkdir()
    extract_candidate(archive, candidate)
    verify_apk(candidate, Path(env["ANDROID_HOME"]) / "build-tools" / "34.0.0")

    if operation == "draft":
        api("git/refs", "-X", "POST", "-f", f"ref=refs/tags/{TAG}", "-f", f"sha={COMMIT}")
        verify_tag(True)
        execute("gh", "release", "create", TAG,
                *(str(candidate / name) for name in FILES), "--repo", REPO,
                "--verify-tag", "--target", COMMIT, "--title", TITLE,
                "--notes-file", str(NOTES), "--draft")
        verify_release(find_release(), candidate, workspace / "draft", draft=True)
        print("Draft assets verified. Publication requires a separate approved dispatch.")
        return

    verify_release(release, candidate, workspace / "draft", draft=True)
    verify_tag(True)
    verify_latest_release()
    require(release_revision(find_release()) == release_revision(release),
            "The draft changed during verification; no publication was attempted.")
    api(f"releases/{release['id']}", "-X", "PATCH", "-F", "draft=false")
    verify_release(find_release(), candidate, workspace / "public", draft=False)
    print(f"Published and independently re-downloaded {APK} with SHA-256 {APK_SHA}.")


if __name__ == "__main__":
    try:
        with tempfile.TemporaryDirectory(prefix="build96-promotion-") as directory:
            promote(os.environ, Path(directory))
    except (PromotionError, OSError, subprocess.SubprocessError, ValueError, zipfile.BadZipFile) as error:
        raise SystemExit(f"Promotion stopped: {error}")
