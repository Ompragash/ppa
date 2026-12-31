"""Fetch only source distributions for the two exact packages from issue 85."""
from hashlib import sha256
import json
from pathlib import Path
from urllib.request import urlopen
from urllib.parse import urlsplit
import time


def get(url):
    for attempt in range(3):
        try:
            with urlopen(url, timeout=90) as response:
                if urlsplit(response.url).hostname != urlsplit(url).hostname:
                    raise ValueError("Unexpected source host")
                return response.read()
        except OSError:
            if attempt == 2:
                raise
            time.sleep(3)


for pkg, version in [("ansible-core", "2.16.5"), ("ansible", "9.3.0")]:
    data = json.loads(get(f"https://pypi.org/pypi/{pkg}/{version}/json"))
    source, = [f for f in data["urls"] if f["packagetype"] == "sdist" and not f["yanked"]]
    address = source["url"]
    filename = f"{pkg}-{version}.tar.gz"
    if not address.startswith("https://files.pythonhosted.org/") or source["filename"] != filename:
        raise ValueError("Unexpected source distribution")
    payload = get(address)
    digest = sha256(payload).hexdigest()
    if digest != source["digests"]["sha256"] or len(payload) != source["size"]:
        raise ValueError("Source checksum or length mismatch")
    print(digest, filename)
    Path("inputs", filename).write_bytes(payload)

docs = "5ec4005768d026e7cb227403a3d25d61a8305d3b"
for name in ("ansible.cfg", "hosts"):
    payload = get(f"https://raw.githubusercontent.com/ansible/ansible-documentation/{docs}/examples/{name}")
    print(sha256(payload).hexdigest(), name)
    Path("inputs", name).write_bytes(payload)
