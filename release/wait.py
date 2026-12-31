#!/usr/bin/env python3
"""Read-only Launchpad and APT readiness check, scoped to the two personal PPAs."""
import argparse
import gzip
import json
import lzma
import os
import re
import sys
import time
from email.parser import BytesHeaderParser
from urllib.error import HTTPError, URLError
from urllib.parse import urlencode
from urllib.request import Request, urlopen

SUITES = {"14": {"noble": "24.04", "resolute": "26.04"},
          "15": {"resolute": "26.04", "stonking": "26.10"}}
VERSIONS = {"14": {"ansible-core": "2.21.7", "ansible": "14.7.0"},
            "15": {"ansible-core": "2.22.1", "ansible": "15.1.0"}}
OWNER = "https://api.launchpad.net/devel/~ompragash"
ARCHIVE_KEY = "1A929F461DE3CCA93137140BE30AC6C1AA5B44F8"


def read(url):
    headers = {"Cache-Control": "no-cache"}
    if url.startswith(OWNER + "/"):
        headers["Accept"] = "application/json"
    with urlopen(Request(url, headers=headers), timeout=30) as r:
        return r.read()


def records(archive, operation, **filters):
    offset = 0
    while True:
        query = {"ws.op": operation, "ws.size": 100, "ws.start": offset, **filters}
        page = json.loads(read(archive + "?" + urlencode(query)))
        yield from page["entries"]
        offset += len(page["entries"])
        if offset >= page["total_size"]:
            return
        if not page["entries"]:
            raise SystemExit("Incomplete Launchpad response")


def in_index(ppa, suite, package, version, arch):
    base = (f"https://ppa.launchpadcontent.net/ompragash/{ppa}/ubuntu/dists/"
            f"{suite}/main/binary-{arch}/Packages")
    for ext, unpack in [(".gz", gzip.decompress), (".xz", lzma.decompress)]:
        try:
            index = unpack(read(base + ext))
        except HTTPError as exc:
            if exc.code != 404:
                raise
            continue
        for paragraph in index.split(b"\n\n"):
            entry = BytesHeaderParser().parsebytes(paragraph)
            if (entry.get("Package") == package and entry.get("Version") == version
                    and entry.get("Architecture") in ("all", arch)):
                return True
    return False


def check(major, suite, package, version, arch="amd64"):
    ppa = f"testing-ansible-{major}"
    archive = f"{OWNER}/+archive/ubuntu/{ppa}"
    info = json.loads(read(archive))
    if (info["owner_link"] != OWNER or info["name"] != ppa or info["status"] != "Active"
            or info["private"] or info.get("publish", True) is False):
        raise SystemExit("Expected an active public personal PPA with publishing enabled")
    key = info.get("signing_key_fingerprint") or ""
    if key != ARCHIVE_KEY:
        raise SystemExit("Invalid archive signing fingerprint")

    def matches(item):
        return (item["source_package_name"] == package
                and item["source_package_version"] == version
                and item["distro_series_link"].endswith("/" + suite))

    sources = [s for s in records(archive, "getPublishedSources", source_name=package,
                                 exact_match="true") if matches(s)]
    if not sources:
        return "absent", key
    if not any(s["status"] in ("Pending", "Published") for s in sources):
        raise SystemExit(f"Version already used ({sources[0]['status']}). Increase DEB_RELEASE.")
    published = any(s["status"] == "Published" for s in sources)
    if published and key:
        for b in records(archive, "getPublishedBinaries", binary_name=package,
                         exact_match="true", status="Published"):
            if (b["binary_package_name"] == package and b["binary_package_version"] == version
                    and b["distro_arch_series_link"].endswith((f"/{suite}/{arch}", f"/{suite}/all"))):
                if b.get("source_package_name") != package or b.get("source_package_version") != version:
                    raise SystemExit("Published binary does not belong to the requested source")
                return ("published" if in_index(ppa, suite, package, version, arch)
                        else "waiting for APT index"), key
    for build in records(archive, "getBuildRecords", source_name=package):
        if matches(build):
            state = build["buildstate"]
            if state in {"Failed to build", "Failed to upload", "Chroot problem",
                         "Build for superseded Source", "Cancelled build", "Build failed",
                         "Upload failed", "Failed to build from source"}:
                raise SystemExit(f"{state}: {build.get('web_link')}. Inspect build before retrying.")
            return state, key
    return "accepted, waiting for publication", key


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("major", choices=SUITES)
    parser.add_argument("suite")
    parser.add_argument("package", choices=["ansible", "ansible-core"])
    parser.add_argument("--arch", choices=["amd64", "arm64"], default="amd64",
                        help="Require the binary publication and APT index for this architecture")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--preflight", action="store_true")
    mode.add_argument("--resume", action="store_true",
                      help="Return upload=true only when the exact version has no source record")
    args = parser.parse_args()
    revision = os.getenv("DEB_RELEASE", "1ppa")
    if args.suite not in SUITES[args.major] or not re.fullmatch("[1-9][0-9]*ppa", revision):
        parser.error("Unsupported Ubuntu target or Debian revision")
    version = VERSIONS[args.major][args.package]
    if args.major == "14":
        version += f"-{revision}~{args.suite}"
    else:
        version += f"+pypi-{revision}~ubuntu{SUITES[args.major][args.suite]}"
    timeout = int(os.getenv("WAIT_TIMEOUT", "7200"))
    interval = int(os.getenv("WAIT_INTERVAL", "60"))
    if timeout < 1 or interval < 1:
        parser.error("WAIT_TIMEOUT and WAIT_INTERVAL must be positive seconds")
    deadline = time.monotonic() + timeout
    while True:
        try:
            status, fp = check(args.major, args.suite, args.package, version, args.arch)
            print(f"{args.package} {version}: {status}", flush=True)
            if args.resume:
                # An accepted or indexing version is monitored by the next step.
                # A failed, deleted or superseded version has already raised an error.
                if "GITHUB_OUTPUT" in os.environ:
                    with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf-8") as out:
                        print("upload=" + str(status == "absent").lower(), file=out)
                return
            if status == "published" or (args.preflight and status == "absent"):
                if "GITHUB_OUTPUT" in os.environ:
                    with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf-8") as out:
                        print(f"version={version}\nfingerprint={fp}\npublished={str(status == 'published').lower()}", file=out)
                return
            if args.preflight:
                raise SystemExit("Existing upload is not ready. Run in wait mode, do not resubmit.")
        except (URLError, TimeoutError, ConnectionError, EOFError, gzip.BadGzipFile, lzma.LZMAError) as exc:
            if args.preflight or args.resume or (isinstance(exc, HTTPError) and exc.code < 500 and exc.code not in (408, 429)):
                raise SystemExit(f"Cannot establish archive state: {exc}") from exc
            print(f"Temporary read failure: {exc}", flush=True)
        remaining = deadline - time.monotonic()
        if remaining <= 0:
            raise SystemExit(f"Timeout waiting for {args.package} {version}. Check Launchpad before retrying.")
        time.sleep(min(remaining, interval))


if __name__ == "__main__":
    main()
