#!/bin/bash
set -e
sudo apt install -y protobuf-compiler libglib2.0-dev libqmi-glib-dev \
  libqrtr-glib-dev libprotobuf-c-dev protobuf-c-compiler python3-gi

WORK=$(mktemp -d)
PKG="$WORK/libssc_0.4.4-5_arm64"
mkdir -p "$WORK/src" "$PKG/DEBIAN"

curl -fsSL -o "$WORK/libssc.tar.gz" "https://codeberg.org/DylanVanAssche/libssc/archive/v0.4.4.tar.gz"
echo "716d6bd6b34d2d753060c6b54c9a87e34fae75b724c763bf9ef487efa3621587  $WORK/libssc.tar.gz" | sha256sum -c -

tar -xf "$WORK/libssc.tar.gz" --strip-components=1 -C "$WORK/src"
patch -d "$WORK/src" -Np1 -i "$PWD/packages/local/libssc/libssc-error-propagation.patch"
patch -d "$WORK/src" -Np1 -i "$PWD/packages/local/libssc/0002-ssc-batch-period-and-non-wakeup.patch"

meson setup "$WORK/src/build" "$WORK/src" \
  --prefix=/usr --libdir=lib/aarch64-linux-gnu --buildtype=release \
  -Dc_args="-O2 -march=armv8.2-a+fp16+rcpc+dotprod+crypto -mtune=cortex-a77"
ninja -C "$WORK/src/build"
DESTDIR="$PKG" ninja -C "$WORK/src/build" install

cat > "$PKG/DEBIAN/postinst" <<'EOF'
#!/bin/sh
ldconfig
EOF
chmod 755 "$PKG/DEBIAN/postinst"

cat > "$PKG/DEBIAN/control" <<'EOF'
Package: libssc
Version: 0.4.4-5
Section: libs
Priority: optional
Architecture: arm64
Depends: libc6, libglib2.0-0t64, libqmi-glib5, libqrtr-glib0, libprotobuf-c1, python3, python3-gi
Maintainer: local <local@localhost>
Description: Qualcomm Snapdragon Sensor Core library (elish patched)
EOF

dpkg-deb --build "$PKG" ~/elish-debs/
sudo apt install -y ~/elish-debs/libssc_0.4.4-5_arm64.deb
pkg-config --modversion libssc
rm -rf "$WORK"