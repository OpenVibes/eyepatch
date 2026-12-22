#!/usr/bin/env bash
# Makes the release signing key in keystore/ (never in git). Back it up: every update must be signed with it.
set -euo pipefail
cd "$(dirname "$0")"
export PATH="${JAVA_HOME:-/opt/homebrew/opt/openjdk@21}/bin:$PATH"
[ -f keystore/keystore.properties ] && { echo "keystore/ already has a key." >&2; exit 1; }
mkdir -p keystore; chmod 700 keystore
PASS="$(openssl rand -hex 24)"
export PASS
keytool -genkeypair -keystore keystore/eyepatch-release.jks -alias eyepatch -keyalg RSA -keysize 4096 -validity 10950 \
  -storepass:env PASS -keypass:env PASS -dname "CN=Eyepatch, O=OpenVibes" >/dev/null 2>&1
( umask 077; printf 'storeFile=eyepatch-release.jks\nstorePassword=%s\nkeyAlias=eyepatch\nkeyPassword=%s\n' "$PASS" "$PASS" > keystore/keystore.properties )
chmod 600 keystore/*
echo "Made keystore/eyepatch-release.jks"
