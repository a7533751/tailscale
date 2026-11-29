#!/usr/bin/env bash
set -euo pipefail

arch=${1:-amd64}
case "$arch" in
  amd64) wintun_arch=amd64; pe_format=pei-x86-64 ;;
  386) wintun_arch=x86; pe_format=pei-i386 ;;
  *) echo 'Usage: build-win7.sh [amd64|386]' >&2; exit 2 ;;
esac
[[ $(uname -sm) == 'Linux x86_64' ]] || { echo 'Requires a Linux x86_64 build host.' >&2; exit 1; }

version=1.104.4
revision=f58b730c8c1eb30c00127e6a2ebe4fa0540d29f1
toolchain=1.27.3-1
toolchain_sha=069ceddac4917c528be492e560bb71bcf5c8ed5ff5d952ce1c8519e9b169228e
wintun_version=0.14.1
wintun_sha=07c256185d6ee3652e09fa55c0b673e2624b565e02c4b9091c79ca7d2f24ef51
wingoes_module=github.com/dblohm7/wingoes
wingoes_version=v0.0.0-20260526185140-fb298caac7ca

root=$(cd "$(dirname "$0")/.." && pwd)
out="$root/dist/win7/$arch"
[[ ! -e $out ]] || { echo "Output directory already exists: $out" >&2; exit 1; }
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
cd "$work"
mkdir sdk package

git clone --depth 1 --single-branch --branch "v$version" https://github.com/LiuTangLei/tailscale.git src
actual=$(git -C src rev-parse HEAD)
[[ $actual == "$revision" ]] || { echo "Unexpected source commit: $actual" >&2; exit 1; }

download() {
  curl --fail --silent --show-error --location --retry 3 --proto '=https' --proto-redir '=https' --output "$2" "$1"
  printf '%s  %s\n' "$3" "$2" | sha256sum -c -
}
download "https://github.com/thongtech/go-legacy-win7/releases/download/v$toolchain/go-legacy-win7-$toolchain.linux_amd64.tar.gz" sdk.tar.gz "$toolchain_sha"
download "https://www.wintun.net/builds/wintun-$wintun_version.zip" wintun.zip "$wintun_sha"
tar -xzf sdk.tar.gz -C sdk
go_bin=$(find "$work/sdk" -type f -path '*/bin/go' -print -quit)
[[ -x $go_bin ]] || { echo 'No Go binary in the verified archive.' >&2; exit 1; }
export GOROOT=${go_bin%/bin/go}
export PATH="$GOROOT/bin:$PATH" GOTOOLCHAIN=local GOENV=off GOWORK=off GOFLAGS=''
export GOOS=windows GOARCH="$arch" GOAMD64=v1 GO386=sse2 CGO_ENABLED=0
unset TS_USE_TOOLCHAIN TAGS TS_VERSION_OVERRIDE TS_VERSION_EXTRA_GIT_HASH TS_VERSION_EXTRA_GIT_DATE
export TS_VERSION_GIT_HASH="$revision" TS_VERSION_LONG="$version-t${revision:0:9}"
go version
(
  cd src
  selected=$(go list -mod=readonly -m -f '{{.Version}}' "$wingoes_module")
  [[ $selected == "$wingoes_version" ]] || { echo "Unexpected wingoes version: $selected" >&2; exit 1; }
  go mod download "$wingoes_module"
  module_dir=$(go list -mod=readonly -m -f '{{.Dir}}' "$wingoes_module")
  cp -R -- "$module_dir" "$work/wingoes"
  chmod -R u+w "$work/wingoes"
  patch --batch --forward --fuzz=0 -d "$work/wingoes" -p1 < "$root/scripts/win7/wingoes-osversion.patch"
  go mod edit "-replace=$wingoes_module@$wingoes_version=../wingoes"
  ./build_dist.sh --strip -o "$work/package/tailscale.exe" ./cmd/tailscale
  ./build_dist.sh --strip -o "$work/package/tailscaled.exe" ./cmd/tailscaled
)

unzip -p wintun.zip "wintun/bin/$wintun_arch/wintun.dll" > package/wintun.dll
unzip -p wintun.zip wintun/LICENSE.txt > package/Wintun-LICENSE.txt
cp src/LICENSE package/Tailscale-LICENSE.txt
cp src/licenses/windows.md package/Third-party-licenses.md
cd package
for binary in tailscale.exe tailscaled.exe wintun.dll; do
  objdump -f "$binary" | awk -v fmt="$pe_format" '$NF == fmt { found=1 } END { exit !found }' || {
    echo "$binary: not a $pe_format binary" >&2; exit 1;
  }
done
for binary in tailscale.exe tailscaled.exe; do
  objdump -p "$binary" | awk '
    $1 == "MajorOSystemVersion" && $2 == 6 { osmaj=1 }
    $1 == "MinorOSystemVersion" && $2 == 1 { osmin=1 }
    $1 == "MajorSubsystemVersion" && $2 == 6 { submaj=1 }
    $1 == "MinorSubsystemVersion" && $2 == 1 { submin=1 }
    END { exit !(osmaj && osmin && submaj && submin) }
  ' || { echo "$binary: expected Windows 7 (6.1) PE headers" >&2; exit 1; }
done
printf 'LiuTangLei/tailscale v%s (%s)\nthongtech/go-legacy-win7 v%s\nWintun %s\nTarget: windows/%s\n' \
  "$version" "$revision" "$toolchain" "$wintun_version" "$arch" > BUILD-INFO.txt
printf 'wingoes: %s + win7-osversion\n' "$wingoes_version" >> BUILD-INFO.txt
sha256sum ./*.exe ./*.dll ./*.txt ./*.md > SHA256SUMS
mkdir -p "$out"
cp -- ./* "$out/"
printf 'Package ready: %s\n' "$out"
