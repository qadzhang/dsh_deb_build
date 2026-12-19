#!/bin/bash
# Pack the extracted contents of a DeepSeek Harness AppImage into a Debian package.
#
# The extracted tree is installed unchanged under /opt/deepseek-harness. The package adds a
# command that runs its AppRun, the menu entry, and the icons. The application files are not
# modified, so the package runs exactly like the AppImage and needs the same system libraries.
#
# usage: appimage-to-deb.sh <file.AppImage> [output.deb]
set -euo pipefail

NAME=deepseek-harness
INSTALL=opt/$NAME
REVISION=1
MAINTAINER='DeepSeek Harness local build <dsh-desktop@localhost>'
# Every glibc system ships these; naming the C library floor gives a clear message on older systems.
DEPENDS='libc6 (>= 2.28), libgcc-s1 | libgcc1, libstdc++6'
ICON_SIZES='16 22 24 32 36 48 64 72 96 128 192 256 512'

fail() { echo "appimage-to-deb: $*" >&2; exit 1; }
command -v dpkg-deb >/dev/null 2>&1 || fail 'dpkg-deb is not installed'
command -v convert >/dev/null 2>&1 || fail 'ImageMagick convert is not installed'

[ "$#" -ge 1 ] && [ "$#" -le 2 ] || { echo "usage: $0 <file.AppImage> [output.deb]" >&2; exit 2; }
APPIMAGE=$(readlink -f "$1")
[ -x "$APPIMAGE" ] || fail "$1 is not an executable AppImage"
shift

WORK=$(mktemp -d -t appimage-to-deb.XXXXXX)
trap 'rm -rf "$WORK"' EXIT

# 1. Extract the AppImage exactly as its runtime would.
( cd "$WORK" && "$APPIMAGE" --appimage-extract >/dev/null 2>&1 ) || fail 'the AppImage runtime could not extract the image'
APPDIR="$WORK/squashfs-root"
[ -x "$APPDIR/AppRun" ] && [ -f "$APPDIR/$NAME.desktop" ] || fail "$APPIMAGE does not hold a $NAME AppDir"

# 2. Read the identity from the embedded menu entry.
VERSION=$(sed -n 's/^X-AppImage-Version=//p' "$APPDIR/$NAME.desktop" | head -1)
[ -n "$VERSION" ] || fail 'the embedded desktop entry has no X-AppImage-Version'
COMMENT=$(sed -n 's/^Comment=//p' "$APPDIR/$NAME.desktop" | head -1)
# The embedded icon is a relative link; resolve it after the tree moves into the package root.
ICON_LINK=$(readlink "$APPDIR/$NAME.png")
[ -n "$ICON_LINK" ] && [ -f "$APPDIR/$ICON_LINK" ] || fail 'the embedded icon is missing'
OUTPUT=${1:-${NAME}_${VERSION}-${REVISION}_amd64.deb}
case "$OUTPUT" in /*) ;; *) OUTPUT=$PWD/$OUTPUT ;; esac

# 3. Assemble the package root with the extracted tree unchanged.
ROOT="$WORK/root"
mkdir -p "$ROOT/$(dirname "$INSTALL")" "$ROOT/usr/bin" "$ROOT/usr/share/applications" \
  "$ROOT/usr/share/doc/$NAME" "$ROOT/DEBIAN"
mv "$APPDIR" "$ROOT/$INSTALL"
ICON="$ROOT/$INSTALL/$ICON_LINK"
# /usr/bin is two levels below the root, so the link needs two `..`.
ln -s "../../$INSTALL/AppRun" "$ROOT/usr/bin/$NAME"
[ -x "$ROOT/usr/bin/$NAME" ] || fail "the command link does not resolve to $INSTALL/AppRun"
sed -e "s|^Exec=AppRun |Exec=$NAME |" -e '/^X-AppImage-Version=/d' "$ROOT/$INSTALL/$NAME.desktop" \
  > "$ROOT/usr/share/applications/$NAME.desktop"
for SIZE in $ICON_SIZES; do
  DIR="$ROOT/usr/share/icons/hicolor/${SIZE}x${SIZE}/apps"
  mkdir -p "$DIR"
  convert "$ICON" -resize "${SIZE}x${SIZE}" -strip "$DIR/$NAME.png"
done
cat > "$ROOT/usr/share/doc/$NAME/copyright" <<EOF
DeepSeek Harness

The application is copyright Hangzhou DeepSeek Artificial Intelligence Co., Ltd.
and is licensed under the MIT license; see LICENSE.electron.txt and the license
files under /$INSTALL for the components it contains.
EOF

# 4. Control files. The desktop databases change with the package, so each update refreshes them.
# File sizes, not disk usage: a filesystem that preallocates space (XFS) makes freshly extracted
# files look larger than they are.
INSTALLED=$(du -sk --apparent-size "$ROOT/opt" "$ROOT/usr" | awk '{ total += $1 } END { print total }')
cat > "$ROOT/DEBIAN/control" <<EOF
Package: $NAME
Version: $VERSION-$REVISION
Architecture: amd64
Maintainer: $MAINTAINER
Installed-Size: $INSTALLED
Depends: $DEPENDS
Section: devel
Priority: optional
Description: ${COMMENT:-DeepSeek Harness desktop application}
 The contents of the application AppImage, installed unchanged under /$INSTALL.
EOF
for SCRIPT in postinst postrm; do
  if [ "$SCRIPT" = postinst ]; then ACTION=configure; else ACTION='remove|purge'; fi
  cat > "$ROOT/DEBIAN/$SCRIPT" <<EOF
#!/bin/sh
set -e

case "\$1" in
  $ACTION)
    if command -v update-desktop-database >/dev/null 2>&1; then
      update-desktop-database -q || true
    fi
    ;;
esac
exit 0
EOF
  chmod 755 "$ROOT/DEBIAN/$SCRIPT"
done
( cd "$ROOT" && find . -type f ! -path './DEBIAN/*' -print0 | sort -z | xargs -0 md5sum | sed 's|  \./|  |' ) > "$ROOT/DEBIAN/md5sums"

# 5. Build. xz level 1 keeps decompression memory small on older machines.
dpkg-deb --root-owner-group -Zxz -z1 --uniform-compression -b "$ROOT" "$OUTPUT"
echo "wrote $OUTPUT ($(stat -c %s "$OUTPUT") bytes, installed ${INSTALLED} KiB)"
