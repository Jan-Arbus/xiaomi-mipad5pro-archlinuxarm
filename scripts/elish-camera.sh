#!/bin/bash
set -e
WORK=$(mktemp -d)
PKG="$WORK/elish-camera_1.0.0-2_arm64"
mkdir -p "$PKG/DEBIAN" "$PKG/usr/local/bin" "$PKG/usr/share/applications"

g++ -std=c++20 -O2 -march=armv8.2-a+fp16+rcpc+dotprod+crypto -mtune=cortex-a77 \
  -Wall -Wextra packages/local/elish-camera/elish-camera-engine.cpp \
  $(pkg-config --cflags --libs libcamera libjpeg) -lpthread \
  -o "$PKG/usr/local/bin/elish-camera-engine"

install -m755 packages/local/elish-camera/elish-camera "$PKG/usr/local/bin/"
install -m644 packages/local/elish-camera/org.elish.Camera.desktop "$PKG/usr/share/applications/"

cat > "$PKG/DEBIAN/control" <<'EOF'
Package: elish-camera
Version: 1.0.0-2
Section: video
Priority: optional
Architecture: arm64
Depends: libc6, libstdc++6, libcamera0.7, python3, python3-gi, gir1.2-gtk-4.0, gir1.2-adw-1
Maintainer: local <local@localhost>
Description: Full-resolution touch camera app for xiaomi-elish
EOF

dpkg-deb --build "$PKG" ~/elish-debs/
sudo apt install -y ~/elish-debs/elish-camera_1.0.0-2_arm64.deb
rm -rf "$WORK"