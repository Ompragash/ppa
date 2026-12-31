#!/usr/bin/env bash
# All inputs are read-only, the build container has no network or release credentials.
set -Eeuo pipefail
[[ -f /.dockerenv && -d /out && -d /recipe && -d /source ]]
export DEB_RELEASE=1ppa DIST=jammy MAINTAINER='Personal packaging test <lab@example.invalid>'
export DATE
DATE=$(date -R)
mkdir -p /build /out/{original,candidate}
cd /build
for spec in ansible-core:2.16.5 ansible:9.3.0; do
    export DEB_NAME=${spec%:*} DEB_CHANGELOG_VERSION=${spec#*:}
    folder=$DEB_NAME-$DEB_CHANGELOG_VERSION
    mkdir "$folder"
    tar -xzf "/source/$folder.tar.gz" --strip-components=1 -C "$folder"
    (
        cd "$folder"
        cp -a "/recipe/$DEB_NAME/packaging/debian" ./
        envsubst <"/recipe/$DEB_NAME/packaging/templates/changelog" >debian/changelog
        if [[ $DEB_NAME == ansible-core ]]; then
            mkdir -p examples docs/man/man1
            cp /source/{ansible.cfg,hosts} examples/
            python3 packaging/cli-doc/build.py man --output-dir docs/man/man1
        fi
        dpkg-buildpackage --build=binary --no-sign >"/tmp/$DEB_NAME-build.log" 2>&1 || {
            tail -100 "/tmp/$DEB_NAME-build.log"
            exit 1
        }
    )
    file=${DEB_NAME}_${DEB_CHANGELOG_VERSION}-1ppa~jammy_all.deb
    dpkg-deb -f "$file" Package Version Depends Breaks Replaces
    cp "$file" /out/original/
done

# Use the same binary payload. Test the two relationship changes in isolation.
core=ansible-core_2.16.5-1ppa~jammy_all.deb
cp /out/original/ansible_*.deb /out/candidate/
dpkg-deb -R "/out/original/$core" fixed
python3 - <<'PY'
from pathlib import Path
path = Path("fixed/DEBIAN/control")
lines = path.read_text().splitlines()
for field in ("Breaks", "Replaces"):
    index, = [i for i, line in enumerate(lines) if line.startswith(field + ":")]
    if "ansible (<< 2.10.0)" not in lines[index]:
        raise SystemExit("Historical packaging drifted")
    lines[index] += ", ansible (= 2.10.7+merged+base+2.10.8+dfsg-1)"
path.write_text("\n".join(lines) + "\n")
PY
dpkg-deb --root-owner-group --build fixed "/out/candidate/$core"
dpkg-deb -f "/out/candidate/$core" Breaks Replaces
# Generate an ephemeral key for file repositories inside this container only.
export GNUPGHOME
GNUPGHOME=$(mktemp -d)
gpg --batch --pinentry-mode loopback --passphrase '' --quick-gen-key "$MAINTAINER" rsa3072 sign 1d
gpg --batch --export >/out/test.gpg
for mode in original candidate; do
    cd "/out/$mode"
    apt-ftparchive packages . >Packages
    apt-ftparchive release . >Release
    gpg --batch --clearsign --output InRelease Release
done
