#!/bin/bash
set -e
sudo apt install -y libpisp-dev libyuv-dev libdw-dev libunwind-dev \
  libglvnd-dev libegl-dev libgles-dev libjpeg-dev libgnutls28-dev \
  libyaml-dev libssl-dev libsystemd-dev systemd-dev libudev-dev \
  python3-jinja2 python3-ply python3-yaml

WORK=$(mktemp -d)
PKG="$WORK/libcamera0.7_0.7.2-9+elish1_arm64"
mkdir -p "$WORK/src" "$PKG/DEBIAN" "$PKG/etc/libcamera" \
  "$PKG/etc/udev/rules.d" "$PKG/usr/share/libcamera/ipa/simple" \
  "$PKG/usr/share/doc/libcamera0.7"

curl -fsSL -o "$WORK/libcamera.tar.bz2" \
  "https://gitlab.freedesktop.org/camera/libcamera/-/archive/v0.7.2/libcamera-v0.7.2.tar.bz2"
echo "6f35dd479dd634a1ec50852fa9716c9da81a6c07af93bbf2990f7bbd829f0dfd  $WORK/libcamera.tar.bz2" | sha256sum -c -

tar -xf "$WORK/libcamera.tar.bz2" --strip-components=1 -C "$WORK/src"
for p in 0001-ov13b10-ov8856-sensor-helper-and-properties.patch \
         0002-simple-softisp-lens-and-contrast-af.patch \
         0003-softisp-awb-stability-af-and-media-links.patch \
         0004-softisp-malvar-demosaic-silent-af-and-highlight-agc.patch \
         0005-softisp-af-antishake-lsc-and-tone-chroma.patch; do
  patch -d "$WORK/src" -Np1 -i "$PWD/packages/local/libcamera/$p"
done

meson setup "$WORK/src/build" "$WORK/src" \
  --prefix=/usr --libdir=lib/aarch64-linux-gnu --libexecdir=libexec \
  --buildtype=release -Db_lto=false \
  -Dc_args="-O2 -march=armv8.2-a+fp16+rcpc+dotprod+crypto -mtune=cortex-a77" \
  -Dcpp_args="-O2 -march=armv8.2-a+fp16+rcpc+dotprod+crypto -mtune=cortex-a77" \
  -Dandroid=disabled -Dcam=disabled -Ddocumentation=disabled \
  -Dgstreamer=disabled -Dlc-compliance=disabled \
  -Dpipelines=simple,uvcvideo,vimc,virtual -Dipas=simple,vimc \
  -Dpycamera=disabled -Dqcam=disabled -Drpi-awb-nn=disabled \
  -Dsoftisp-gpu=enabled -Dtest=false -Dtracing=disabled \
  -Dudev=enabled -Dv4l2=enabled
ninja -C "$WORK/src/build"

# 注意：不要 strip 二进制，否则会破坏 ipa_soft_simple.so 的签名
DESTDIR="$PKG" ninja -C "$WORK/src/build" install

rm -f "$PKG/usr/bin/libcamera-bug-report"
install -m644 packages/local/libcamera/configuration.yaml "$PKG/etc/libcamera/configuration.yaml"
install -m644 packages/local/libcamera/ov13b10.yaml "$PKG/usr/share/libcamera/ipa/simple/ov13b10.yaml"
install -m644 packages/local/libcamera/ov8856.yaml "$PKG/usr/share/libcamera/ipa/simple/ov8856.yaml"
install -m644 packages/local/libcamera/82-elish-camera-hw.rules "$PKG/etc/udev/rules.d/82-elish-camera-hw.rules"
install -m644 "$WORK/src/LICENSES/BSD-3-Clause.txt" "$PKG/usr/share/doc/libcamera0.7/"
install -m644 "$WORK/src/LICENSES/MIT.txt" "$PKG/usr/share/doc/libcamera0.7/"

cat > "$PKG/DEBIAN/postinst" <<'EOF'
#!/bin/sh
ldconfig
udevadm control --reload-rules >/dev/null 2>&1 || true
udevadm trigger --subsystem-match=media --subsystem-match=video4linux >/dev/null 2>&1 || true
EOF
chmod 755 "$PKG/DEBIAN/postinst"

cat > "$PKG/DEBIAN/control" <<'EOF'
Package: libcamera0.7
Version: 0.7.2-9+elish1
Section: libs
Priority: optional
Architecture: arm64
Depends: libc6
Provides: libcamera0.7 (= 0.7.2-9+elish1), libcamera-ipa (= 0.7.2-9+elish1), libcamera-dev (= 0.7.2-9+elish1)
Replaces: libcamera-ipa
Maintainer: local <local@localhost>
Description: libcamera 0.7.2 with elish OV13B10/OV8856 SoftISP and Contrast-AF
EOF

dpkg-deb --build "$PKG" ~/elish-debs/libcamera0.7_0.7.2-9+elish1_arm64.deb
sudo apt install -y ~/elish-debs/libcamera0.7_0.7.2-9+elish1_arm64.deb
sudo apt-mark hold libcamera0.7
pkg-config --modversion libcamera
rm -rf "$WORK"
