#!/bin/bash
set -e
sudo apt install -y libgudev-1.0-dev libgusb-dev libnss3-dev libpixman-1-dev \
  libssl-dev gobject-introspection libgirepository-2.0-dev python3-gi libglib2.0-dev

WORK=$(mktemp -d)
PKG="$WORK/libfprint-2-2_1%3a1.95.99-18+elish1_arm64"
mkdir -p "$WORK/src" "$PKG/DEBIAN" "$PKG/etc/systemd/system/fprintd.service.d" \
  "$PKG/usr/libexec" "$PKG/usr/share/doc/libfprint-2-2"

curl -fsSL -o "$WORK/libfprint.tar.gz" \
  "https://github.com/wrobelda/libfprint/archive/430e24e538ba137b6edcfe2e1b3b8cc29c66fa6a.tar.gz"
echo "60ed43e7567bd63b2fb0d5aa0df1412540fc8859dd056aa8e2cd41ad956613cd  $WORK/libfprint.tar.gz" | sha256sum -c -

tar -xf "$WORK/libfprint.tar.gz" --strip-components=1 -C "$WORK/src"
for p in 0001-udev-platform-discovery.patch \
         0002-fpcqsee-qcbor.patch \
         0003-fpcqsee-driver.patch \
         0004-goodix-qsee-transport-include-proto.patch \
         0005-fpcqsee-wait-hardening.patch \
         0006-fpcqsee-always-on.patch; do
  patch -d "$WORK/src" -Np1 -i "$PWD/packages/local/libfprint/$p"
done

# 必须关闭 LTO，否则单元测试和驱动会出问题
meson setup "$WORK/src/build" "$WORK/src" \
  --prefix=/usr --libdir=lib/aarch64-linux-gnu --buildtype=release \
  -Db_lto=false -Dc_args="-O2 -march=armv8.2-a+fp16+rcpc+dotprod+crypto -mtune=cortex-a77" \
  -Dudev_rules=disabled -Dinstalled-tests=false -Ddoc=false -Dgtk-examples=false
meson compile -C "$WORK/src/build"

# 跑自检测试
meson test -C "$WORK/src/build" --print-errorlogs \
  fpc-qsee-discovery fpc-qsee-finalization goodix-qsee-proto \
  fpi-device fpi-ssm fpi-assembling

DESTDIR="$PKG" meson install -C "$WORK/src/build" --no-rebuild

# 修复 fpcqsee-fprintd 里写死的 Arch 路径 (/usr/lib/fprintd -> /usr/libexec/fprintd)
sed 's|/usr/lib/fprintd|/usr/libexec/fprintd|g' packages/local/libfprint/fpcqsee-fprintd \
  > "$PKG/usr/libexec/fpcqsee-fprintd"
chmod 755 "$PKG/usr/libexec/fpcqsee-fprintd"

install -m644 packages/local/libfprint/fpcqsee.conf "$PKG/etc/systemd/system/fprintd.service.d/"
install -m644 packages/local/libfprint/device-policy.conf "$PKG/etc/systemd/system/fprintd.service.d/"
install -m644 "$WORK/src/libfprint/drivers/fpcqsee/LICENSES/Apache-2.0.txt" "$PKG/usr/share/doc/libfprint-2-2/"
install -m644 "$WORK/src/libfprint/drivers/fpcqsee/LICENSES/QCBOR-BSD-3-Clause.txt" "$PKG/usr/share/doc/libfprint-2-2/"

cat > "$PKG/DEBIAN/postinst" <<'EOF'
#!/bin/sh
ldconfig
systemctl daemon-reload >/dev/null 2>&1 || true
systemctl restart fprintd.service >/dev/null 2>&1 || true
EOF
chmod 755 "$PKG/DEBIAN/postinst"

cat > "$PKG/DEBIAN/control" <<'EOF'
Package: libfprint-2-2
Version: 1:1.95.99-18+elish1
Section: libs
Priority: optional
Architecture: arm64
Depends: libc6, libglib2.0-0t64
Maintainer: local <local@localhost>
Description: Fingerprint library with Goodix GF3626 and elish FPC QSEE backends
EOF

dpkg-deb --build "$PKG" ~/elish-debs/libfprint-2-2_1.95.99-18+elish1_arm64.deb
sudo apt install -y ~/elish-debs/libfprint-2-2_1.95.99-18+elish1_arm64.deb
sudo apt-mark hold libfprint-2-2
rm -rf "$WORK"