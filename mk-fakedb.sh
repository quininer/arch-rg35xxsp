#!/bin/sh
# Create fake local-DB entries so makepkg can resolve makedepends offline.
set -eu
DB=/var/lib/pacman/local
ts=$(date +%s)
mkdir -p "$DB"
printf '9\n' > "$DB/ALPM_DB_VERSION"
mkentry() {
  name=$1
  ver=$2
  dir="$DB/$name-$ver"
  mkdir -p "$dir"
  cat > "$dir/desc" <<EOF
%NAME%
$name

%VERSION%
$ver

%DESC%fake entry for offline makepkg builds
%ARCH%aarch64
%SIZE%0
%PACKAGER%local
%BUILDDATE%$ts
%REASON%0
%INSTALL_SCRIPT%
%VALIDATION%
%CHECKSUM%
EOF
  echo "made: $name-$ver"
}
for spec in "$@"; do
  mkentry "${spec%%:*}" "${spec#*:}"
done
