"""Sign only verified ARM64 builds, on a runner separate from the project code."""
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
from zipfile import ZipFile


def package_info(apk, sdk):
    return subprocess.check_output([sdk / "aapt2", "dump", "badging", apk], text=True).splitlines()[0]


def sign(apk, code, key, sdk):
    metadata = package_info(apk, sdk)
    expected = f"package: name='dev.maccam912.afterlight' versionCode='{code}' versionName='0.3.{code}'"
    if not metadata.startswith(expected):
        raise ValueError(f"Unexpected APK metadata: {metadata}")
    with ZipFile(apk) as archive:
        if not archive.getinfo("lib/arm64-v8a/libcinder.so").file_size:
            raise ValueError("Empty native library")
    subprocess.run([sdk / "zipalign", "-c", "-P", "16", "4", apk], check=True)
    subprocess.run([sdk / "apksigner", "sign", "--ks", key, "--ks-key-alias", "afterlight",
                    "--ks-pass", "env:ANDROID_KEY_PASSWORD", "--key-pass", "env:ANDROID_KEY_PASSWORD",
                    apk], check=True)
    subprocess.run([sdk / "apksigner", "verify", "--verbose", apk], check=True)
    with apk.open("rb") as f:
        digest = hashlib.file_digest(f, "sha256").hexdigest()
    sums = apk.with_name("SHA256SUMS.txt")
    sums.write_text(f"{digest}  {apk.name}\n")
    return sums


def publish(work, sdk, revisions):
    repo = os.environ["GITHUB_REPOSITORY"]
    url = f"https://github.com/{repo}"
    pages = json.loads(subprocess.check_output([
        "gh", "api", "--paginate", "--slurp", f"repos/{repo}/releases?per_page=100"
    ]))
    releases = {r["tag_name"]: r for page in pages for r in page}
    highest = max((int(tag[6:]) for tag, r in releases.items()
                   if re.fullmatch(r"build-[0-9]+", tag) and not r["draft"]
                   and not r["prerelease"]), default=0)

    # download-artifact extracts a single match directly into the destination,
    # even for a matrix where just one build succeeded. Match it by version.
    single = work / "apks" / "Afterlight.apk"
    single_info = package_info(single, sdk) if single.is_file() else ""
    failures = []
    for rev in revisions:
        code, sha = rev["code"], rev["sha"]
        tag = f"build-{code}"
        previous = releases.get(tag)
        if previous and not previous["draft"]:
            print(f"Keeping already published {tag} on retry")
            continue
        apk = work / "apks" / f"unsigned-{code}-{sha}" / "Afterlight.apk"
        if f" versionCode='{code}' " in single_info:
            apk = single
        if not apk.is_file():
            failures.append(f"{tag} (missing APK)")
            continue
        try:
            sums = sign(apk, code, work / "afterlight.jks", sdk)
            notes = (f"[Download Afterlight.apk]({url}/releases/download/{tag}/{apk.name}) "
                     f"for Android ARM64 · version 0.3.{code}\n\n"
                     f"[Commit {sha[:7]}]({url}/commit/{sha}) · "
                     f"[Build log]({url}/actions/runs/{os.environ['GITHUB_RUN_ID']})")
            options = ["--target", sha, "--title", f"Afterlight — Build {code}", "--notes", notes,
                       "--latest=true" if code > highest else "--latest=false"]
            if previous:  # A canceled upload may have left a draft.
                subprocess.run(["gh", "release", "upload", tag, apk, sums, "--clobber"], check=True)
                subprocess.run(["gh", "release", "edit", tag, "--draft=false", *options], check=True)
            else:
                subprocess.run(["gh", "release", "create", tag, apk, sums, *options], check=True)
            highest = max(highest, code)
        except (ValueError, KeyError, subprocess.CalledProcessError) as error:
            failures.append(f"{tag} ({error})")

    if failures:
        sys.exit("Unpublished releases: " + ", ".join(failures))


if __name__ == "__main__":
    publish(Path(os.environ["RUNNER_TEMP"]), Path(os.environ["ANDROID_HOME"]) / "build-tools/36.1.0",
            json.loads(os.environ["REVISIONS"])["include"])
