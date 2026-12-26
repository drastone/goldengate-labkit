#!/bin/sh
set -eu

prefix=/opt/goldengate-grafana
root="$prefix/embedded"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
fail() { printf 'ERROR: Grafana image build: %s\n' "$*" >&2; exit 1; }

# Do not extract either archive until both have passed their locked hashes.
download_verified() {
  name="$1"
  url="$2"
  digest="$3"
  case "$digest" in *[!0-9a-f]*|"") fail "Invalid SHA-256 for $name" ;; esac
  [ "${#digest}" -eq 64 ] || fail "Invalid SHA-256 for $name"
  case "$url" in https://*) ;; *) fail "Expected an HTTPS URL for $name" ;; esac
  printf '==> Download locked %s runtime\n' "$name"
  curl -qfsSL --proto '=https' --retry 3 --retry-delay 3 --connect-timeout 15 --max-time 240 \
    "$url" -o "$tmp/$name.tgz"
  printf '%s  %s\n' "$digest" "$tmp/$name.tgz" | sha256sum -c - || fail "$name SHA-256 mismatch"
}
download_verified grafana "$1" "$2"
download_verified python "$3" "$4"

install -d -m 755 "$root/grafana"
tar -xzf "$tmp/grafana.tgz" --no-same-owner --strip-components=1 -C "$root/grafana"
tar -xzf "$tmp/python.tgz" --no-same-owner -C "$root"
install -d -m 700 -o nobody -g nobody "$root/state"
"$root/python/bin/python3" -V
"$root/grafana/bin/grafana" -v
ln -s embedded "$prefix/current"
