#!/usr/bin/env bash
set -euo pipefail

arch=${1:-amd64}
tag=${2:-v1.104.4}
toolchain_override=${3:-}
if [[ $# -gt 3 || ! $tag =~ ^v?([0-9]+\.[0-9]+\.[0-9]+)(-[A-Za-z0-9][A-Za-z0-9.-]*)?$ ]]; then
  echo 'Usage: build-win7.sh [amd64|386] [upstream tag] [Win7 toolchain version, e.g. v1.27.4-1]' >&2; exit 2
fi
version=${BASH_REMATCH[1]}
if [[ -n $toolchain_override && ! $toolchain_override =~ ^v?[0-9]+\.[0-9]+\.[0-9]+-[0-9]+$ ]]; then
  echo 'Invalid Win7 toolchain version: expected a release like v1.27.4-1 or 1.27.4-1.' >&2; exit 2
fi
tag="v${tag#v}"
git check-ref-format "refs/tags/$tag" || { echo "Invalid tag: $tag" >&2; exit 2; }
case "$arch" in
  amd64) wintun_arch=amd64; pe_format=pei-x86-64 ;;
  386) wintun_arch=x86; pe_format=pei-i386 ;;
  *) echo "Unsupported Windows architecture: $arch" >&2; exit 2 ;;
esac
[[ $(uname -sm) == 'Linux x86_64' ]] || { echo 'Requires a Linux x86_64 build host.' >&2; exit 1; }

wintun_version=0.14.1
wintun_sha=07c256185d6ee3652e09fa55c0b673e2624b565e02c4b9091c79ca7d2f24ef51
wingoes_module=github.com/dblohm7/wingoes
wingoes_version=v0.0.0-20260526185140-fb298caac7ca

root=$(cd "$(dirname "$0")/.." && pwd)
out="$root/dist/win7/$tag/$arch"
[[ ! -e $out ]] || { echo "Output directory already exists: $out" >&2; exit 1; }
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
cd "$work"
mkdir sdk package

git init -q src
git -C src fetch --depth=1 --no-tags https://github.com/LiuTangLei/tailscale.git "refs/tags/$tag:refs/tags/$tag"
revision=$(git -C src rev-parse --verify "refs/tags/$tag^{commit}")
if [[ $tag == v1.104.4 && $revision != f58b730c8c1eb30c00127e6a2ebe4fa0540d29f1 ]]; then
  echo "Unexpected commit for pinned $tag: $revision" >&2; exit 1
fi
git -C src -c advice.detachedHead=false checkout -q --detach "$revision"
printf 'Source: LiuTangLei/tailscale %s (%s)\n' "$tag" "$revision"

go_version=$(awk '$1 == "go" {print $2; exit}' src/go.mod)
if [[ -n $toolchain_override ]]; then
  toolchain=${toolchain_override#v}
  printf 'Using requested Win7 toolchain v%s (go.mod: %s)\n' "$toolchain" "$go_version"
else
  [[ $go_version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Cannot select a toolchain for go $go_version; set toolchain_version explicitly." >&2; exit 1; }
  toolchain=$go_version-1
  printf 'Auto-selected Win7 toolchain v%s (go.mod: %s)\n' "$toolchain" "$go_version"
fi
asset="go-legacy-win7-$toolchain.linux_amd64.tar.gz"
case "$toolchain" in
  1.27.3-1) toolchain_sha=069ceddac4917c528be492e560bb71bcf5c8ed5ff5d952ce1c8519e9b169228e ;;
  1.27.4-1) toolchain_sha=ac19ede77803f1b7e1de6bd43fa01882c6b16e8efd06a78416392a08bca99bc2 ;;
  *)
    echo "Looking up the Win7 toolchain v$toolchain for $tag" >&2
    toolchain_sha=$(curl -fsSL --retry 3 "https://api.github.com/repos/thongtech/go-legacy-win7/releases/tags/v$toolchain" |
      python3 -c 'import json, re, sys
for asset in json.load(sys.stdin)["assets"]:
    if asset["name"] == sys.argv[1] and re.fullmatch(r"sha256:[0-9a-f]{64}", asset.get("digest") or ""):
        print(asset["digest"][7:]); break
else:
    sys.exit("No matching Win7 toolchain archive with a SHA-256 digest: " + sys.argv[1])' "$asset") || {
      echo "Cannot verify Win7 toolchain v$toolchain; refusing to use stock Go." >&2; exit 1;
    } ;;
esac

download() {
  curl --fail --silent --show-error --location --retry 3 --proto '=https' --proto-redir '=https' --output "$2" "$1"
  printf '%s  %s\n' "$3" "$2" | sha256sum -c -
}
download "https://github.com/thongtech/go-legacy-win7/releases/download/v$toolchain/$asset" sdk.tar.gz "$toolchain_sha"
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
printf 'LiuTangLei/tailscale %s (%s)\nthongtech/go-legacy-win7 v%s\nWintun %s\nTarget: windows/%s\n' \
  "$tag" "$revision" "$toolchain" "$wintun_version" "$arch" > BUILD-INFO.txt
printf 'wingoes: %s + win7-osversion\n' "$wingoes_version" >> BUILD-INFO.txt
sha256sum ./*.exe ./*.dll ./*.txt ./*.md > SHA256SUMS
mkdir -p "$out"
cp -- ./* "$out/"
if [[ -n ${GITHUB_OUTPUT:-} ]]; then
  printf 'artifact=tailscale-%s-win7-%s\npath=dist/win7/%s/%s\n' "${tag#v}" "$arch" "$tag" "$arch" >> "$GITHUB_OUTPUT"
fi
printf 'Package ready: %s\n' "$out"
