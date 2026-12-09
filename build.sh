#!/bin/sh
# Builds and packages Tailscale 1.106.4 for OPNsense 26.7 (FreeBSD:15:amd64) from the official source, with the
# same options as the FreeBSD port security/tailscale ("Update to 1.106.4", 2026-12-04).
#
# It is a bridge until OPNsense ships 1.106.x: the package version is "1.106.4" (no _N suffix), which sorts above
# the 1.104.7_1 in the OPNsense repository and below the port's 1.106.4_1, so the official package replaces this
# one on a normal `pkg upgrade`.
#
# Run it on a FreeBSD 15 / OPNsense 26.7 machine that has cc (a lab VM, not the production firewall), no root:
#   sh build.sh            # leaves tailscale-1.106.4.pkg in $W/out
# Every download is public and checked by SHA-256.
set -eu

V=1.106.4
GOV=1.27.5
GOSUM=b1df1ca97048c895fd50b3948847fc48a291f7dad477067d2f2ef612411ae368   # go.dev/dl, go$GOV.freebsd-amd64.tar.gz
# distinfo of the FreeBSD port security/tailscale at 1.106.4:
MODSUM=35f135ea482e54dc4fe2b54b30b90763258d5d23dc58dffe858ae3cdfa5647a3
ZIPSUM=7aaf21f7850240ca840f06fd2f8da0fd8f887f598659a5a06a6b083390cb81f4
PROXY=https://proxy.golang.org/github.com/tailscale/tailscale/@v

W=${W:-/var/tmp/tsbuild}
HERE=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$W/dl" "$W/out"
cd "$W"

get() { # url file sha256
    [ -f "dl/$2" ] || fetch -qo "dl/$2" "$1"
    [ "$(sha256 -q "dl/$2")" = "$3" ] || { echo "SHA-256 mismatch: $2" >&2; exit 1; }
}
get "https://go.dev/dl/go$GOV.freebsd-amd64.tar.gz" "go$GOV.freebsd-amd64.tar.gz" "$GOSUM"
get "$PROXY/v$V.mod" "v$V.mod" "$MODSUM"
get "$PROXY/v$V.zip" "v$V.zip" "$ZIPSUM"

rm -rf go src stage
tar -xf "dl/go$GOV.freebsd-amd64.tar.gz"
mkdir src && tar -xf "dl/v$V.zip" -C src
SRC="$W/src/github.com/tailscale/tailscale@v$V"
cmp -s "dl/v$V.mod" "$SRC/go.mod" || { echo "go.mod in the zip differs from the checked .mod" >&2; exit 1; }

export PATH="$W/go/bin:$PATH" GOROOT="$W/go" GOPATH="$W/gopath" GOCACHE="$W/gocache" GOTOOLCHAIN=local
export CGO_ENABLED=1 GOOS=freebsd GOARCH=amd64 GOAMD64=v1 GOFLAGS=-mod=readonly
# Dependencies come from the official Go proxy, checked against Tailscale's own go.sum and sum.golang.org.
mkdir -p "$W/bin"
for c in tailscale tailscaled; do
    ( cd "$SRC" && go build -buildmode=exe -trimpath -buildvcs=false -tags xversion \
        -ldflags "-s -X tailscale.com/version.longStamp=$V -X tailscale.com/version.shortStamp=$V" \
        -o "$W/bin/$c" ./cmd/$c )
done
strip "$W/bin/tailscale" "$W/bin/tailscaled"

# Stage with the same contents as the official package.
P=stage/usr/local
L=$P/share/licenses/tailscale-$V
mkdir -p $P/bin $P/etc/rc.d $L $P/share/sbom/pc
install -m 0555 bin/tailscale bin/tailscaled $P/bin/
sed 's#%%PREFIX%%#/usr/local#g' "$HERE/files/tailscaled.in" > $P/etc/rc.d/tailscaled
chmod 0755 $P/etc/rc.d/tailscaled
install -m 0644 "$SRC/LICENSE" $L/LICENSE
install -m 0644 "$SRC/LICENSE" $L/BSD3CLAUSE
cat > $L/catalog.mk <<EOT
_LICENSE=BSD3CLAUSE
_LICENSE_NAME=BSD 3-clause New or Revised License
_LICENSE_PERMS=dist-mirror dist-sell pkg-mirror pkg-sell auto-accept
_LICENSE_GROUPS=FSF OSI COPYFREE
_LICENSE_DISTFILES=v$V.mod v$V.zip
EOT
cat > $P/share/sbom/pc/tailscale.pc <<EOT
pkgversion=$V
origin=security/tailscale

Name: tailscale
Description: Mesh VPN that makes it easy to connect your devices
Version: $V
License: BSD3CLAUSE
Maintainer: ashish@FreeBSD.org
URL: https://tailscale.com/
Requires: ca_root_nss
FreeBSD-Pkgversion: $V
FreeBSD-Origin: security/tailscale
FreeBSD-CPE: cpe:2.3:a:tailscale:tailscale:$V:*:*:*:*:freebsd15:x64:0
EOT

CA=$(pkg query %v ca_root_nss)
cat > +MANIFEST <<EOT
name: "tailscale"
origin: "security/tailscale"
version: "$V"
comment: "Mesh VPN that makes it easy to connect your devices"
maintainer: "ashish@FreeBSD.org"
www: "https://tailscale.com/"
abi: "FreeBSD:15:amd64"
arch: "freebsd:15:x86:64"
prefix: "/usr/local"
licenselogic: "single"
licenses: [ "BSD3CLAUSE" ]
desc: "Tailscale is a mesh VPN alternative, based on WireGuard, that connects your\ncomputers, databases, and services together securely without any proxies."
deps: { ca_root_nss: { origin: "security/ca_root_nss", version: "$CA" } }
categories: [ "net-vpn", "security" ]
annotations: {
    FreeBSD_version: "$(uname -U)",
    cpe: "cpe:2.3:a:tailscale:tailscale:$V:*:*:*:*:freebsd15:x64:0",
    build: "local build: official source v$V, go$GOV, options of the port security/tailscale; bridge until the OPNsense package"
}
EOT
cat > plist <<EOT
@owner root
@group wheel
bin/tailscale
bin/tailscaled
etc/rc.d/tailscaled
share/licenses/tailscale-$V/BSD3CLAUSE
share/licenses/tailscale-$V/LICENSE
share/licenses/tailscale-$V/catalog.mk
share/sbom/pc/tailscale.pc
EOT
rm -f out/tailscale-$V.pkg
pkg create -M +MANIFEST -p plist -r "$W/stage" -o out
ls -l out; sha256 out/tailscale-$V.pkg
bin/tailscale version; go version -m bin/tailscaled | grep -E 'build' | head -10; ldd bin/tailscaled
