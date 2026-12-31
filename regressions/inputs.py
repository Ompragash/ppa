"""Fetch only source distributions for the two exact packages from issue 85."""
from hashlib import sha256
import json
from pathlib import Path
from urllib.request import urlopen
from urllib.parse import urlsplit
import time


EXPECTED = {
    "ansible-core-2.16.5.tar.gz": "cdd29b0ec3f20c35657355a2f6a9c1d0cf1131da99cc9a4a3401801b0ab36d6d",
    "ansible-9.3.0.tar.gz": "7f4ea0e4d065538879b3e11e81e85eed4d802d1940f6564ad950e9d11a31b03c",
    "ansible.cfg": "b78823e900aa77e3e30949530a8fe14aaeec17377a6ab0d0b3df449c65a80d54",
    "hosts": "da30330c67fc6473ed1e4d660896c1a4b12d7d2e0921f6125b08f23320c087e5"
}


def save(filename, payload):
    digest = sha256(payload).hexdigest()
    if digest != EXPECTED[filename]:
        raise ValueError(f"Unexpected input hash for {filename}")
    print(digest, filename)
    Path("inputs", filename).write_bytes(payload)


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
    save(filename, payload)

docs = "5ec4005768d026e7cb227403a3d25d61a8305d3b"
for name in ("ansible.cfg", "hosts"):
    payload = get(f"https://raw.githubusercontent.com/ansible/ansible-documentation/{docs}/examples/{name}")
    save(name, payload)
