#!/usr/bin/env bash
# All inputs are read-only, the build container has no network or release credentials.
set -Eeuo pipefail
[[ -f /.dockerenv && -d /out && -d /recipe && -d /source ]]
export DEB_RELEASE=1ppa DIST=jammy MAINTAINER='Personal packaging test <lab@example.invalid>'
export DATE
DATE=$(date -R)
export SOURCE_DATE_EPOCH
SOURCE_DATE_EPOCH=$(date --date="$DATE" +%s)
mkdir -p /build /out/{original,candidate}
cd /build
for job in original:ansible-core:2.16.5 candidate:ansible-core:2.16.5 original:ansible:9.3.0; do
    mode=${job%%:*}
    spec=${job#*:}
    mkdir -p "/build/$mode"
    cd "/build/$mode"
    export DEB_NAME=${spec%:*} DEB_CHANGELOG_VERSION=${spec#*:}
    folder=$DEB_NAME-$DEB_CHANGELOG_VERSION
    mkdir "$folder"
    tar -xzf "/source/$folder.tar.gz" --strip-components=1 -C "$folder"
    (
        cd "$folder"
        cp -a "/recipe/$DEB_NAME/packaging/debian" ./
        envsubst <"/recipe/$DEB_NAME/packaging/templates/changelog" >debian/changelog
        if [[ $mode == candidate ]]; then
            patch --batch --fuzz=0 -p3 </tests/issue-85.patch
        fi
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
    cp "$file" "/out/$mode/"
done

# A clean source rebuild must change the relationships and keep the payload.
core=ansible-core_2.16.5-1ppa~jammy_all.deb
cp /out/original/ansible_*.deb /out/candidate/
for mode in original candidate; do
    dpkg-deb -x "/out/$mode/$core" "/tmp/$mode"
done
diff -qr --no-dereference /tmp/original /tmp/candidate
for field in Breaks Replaces; do
    dpkg-deb -f "/out/candidate/$core" "$field" | grep -F 'ansible (= 2.10.7+merged+base+2.10.8+dfsg-1)'
done
echo 'PASS identical installed files across the two source builds'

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
