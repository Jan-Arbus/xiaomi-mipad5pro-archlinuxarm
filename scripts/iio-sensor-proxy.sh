#!/bin/bash
set -e
sudo apt install -y libgudev-1.0-dev libpolkit-gobject-1-dev libsystemd-dev systemd-dev

WORK=$(mktemp -d)
PKG="$WORK/iio-sensor-proxy_3.9-3+elish1_arm64"
mkdir -p "$WORK/src" "$PKG/DEBIAN"

git -C "$WORK/src" init
git -C "$WORK/src" fetch --depth 1 https://gitlab.freedesktop.org/hadess/iio-sensor-proxy.git 0085ddf8ecb173a1c5fcf2344aa40e561125354f
git -C "$WORK/src" checkout -q FETCH_HEAD

patch -d "$WORK/src" -Np1 -i "$PWD/packages/local/iio-sensor-proxy/0001-claim-race.patch"

meson setup "$WORK/src/build" "$WORK/src" \
  --prefix=/usr --libdir=lib/aarch64-linux-gnu --libexecdir=libexec \
  --buildtype=release -Db_lto=false \
  -Dssc-support=enabled -Dtests=false -Dgtk-tests=false
ninja -C "$WORK/src/build"
DESTDIR="$PKG" ninja -C "$WORK/src/build" install

cat > "$PKG/DEBIAN/postinst" <<'EOF'
#!/bin/sh
udevadm control --reload-rules >/dev/null 2>&1 || true
udevadm trigger --subsystem-match=misc >/dev/null 2>&1 || true
systemctl daemon-reload >/dev/null 2>&1 || true
systemctl restart iio-sensor-proxy.service >/dev/null 2>&1 || true
EOF
chmod 755 "$PKG/DEBIAN/postinst"

cat > "$PKG/DEBIAN/control" <<'EOF'
Package: iio-sensor-proxy
Version: 3.9-3+elish1
Section: utils
Priority: optional
Architecture: arm64
Depends: libc6, libglib2.0-0t64, libgudev-1.0-0, libpolkit-gobject-1-0, libsystemd0, libssc
Maintainer: local <local@localhost>
Description: IIO sensors to D-Bus proxy (elish libssc enabled)
EOF

dpkg-deb --build "$PKG" ~/elish-debs/
sudo apt install -y ~/elish-debs/iio-sensor-proxy_3.9-3+elish1_arm64.deb
sudo apt-mark hold iio-sensor-proxy
rm -rf "$WORK"

# 测试传感器是否已经开始吐数据（竖起/横放平板看输出，Ctrl+C 退出）
timeout 8 monitor-sensor || true