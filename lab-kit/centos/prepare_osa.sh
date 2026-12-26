#!/bin/sh
set -eu
box="${1:-demo_centos}"
archive="${LABKIT_OSA_MEDIA:-/home/oracle/pkg/V1054826-01.zip}"
docker exec -i -u root "$box" bash -s -- "$archive" <<'OSA_PREPARE'
set -euo pipefail
archive="$1"
release=OSA-26.1.0.0.0
jar=osa-base/bin/osa.installer.jar
link=/home/oracle/osa
dest="/home/oracle/$release"
stage=
fail() { printf 'ERROR: OSA: %s\n' "$*" >&2; exit 1; }
trap '[ -z "$stage" ] || rm -rf -- "$stage"' EXIT

# Refuse the one reproduced broken installer before touching OSA metadata.
# This is an availability check, not a substitute for Oracle's signature check.
check_known_expiry() {
  local digest cutoff
  digest=$(sha256sum "$1")
  digest=${digest%% *}
  if [ "$digest" = f86974a714c847b73c03b822638e50f549776da1c9fbee752131b607a0ed7eac ]; then
    cutoff=$(date -u -d '2026-12-19 14:01:20 UTC' +%s)
    if [ "$(date -u +%s)" -gt "$cutoff" ]; then
      fail "The original OSA 26.1 installer signing certificate expired on 2026-12-19. Use corrected Oracle media; no signature check was bypassed."
    fi
  fi
}

if [ -f "$link/$jar" ]; then
  check_known_expiry "$link/$jar"
  echo "OK: existing OSA runtime kept; the Oracle installer will validate it on startup."
  exit 0
fi
[ ! -e "$link" ] && [ ! -L "$link" ] && [ ! -e "$dest" ] ||
  fail "Partial or existing OSA files found. Back them up and review before retrying."
[ -r "$archive" ] || fail "Official OSA media missing: $archive."
stage=$(mktemp -d /home/oracle/.osa-prepare.XXXXXX)
unzip -p "$archive" "$release/$jar" > "$stage/installer.jar" ||
  fail "Cannot read the OSA installer from the official ZIP."
test -s "$stage/installer.jar" || fail "OSA installer is empty."
check_known_expiry "$stage/installer.jar"

unzip -oq "$archive" -d "$stage"
test -s "$stage/$release/$jar"
cp /home/oracle/conf/osa-env.sh /home/oracle/conf/jetty-osa-datasource.xml "$stage/$release/osa-base/etc/"
chown -R oracle:oinstall "$stage/$release"
mv -T "$stage/$release" "$dest"
ln -s "$release" "$link"
echo "OK: OSA files prepared; no OSA metadata or services were started."
OSA_PREPARE
