#!/bin/bash
set -e
sudo apt install -y gstreamer1.0-tools gstreamer1.0-plugins-base \
  gstreamer1.0-plugins-good gstreamer1.0-pipewire

# 检查当前内核有没有 v4l2loopback 模块，没有就自动装 dkms 版
modinfo v4l2loopback >/dev/null 2>&1 || sudo apt install -y v4l2loopback-dkms

WORK=$(mktemp -d)
PKG="$WORK/elish-camera-bridge_1.0.0-3_arm64"
mkdir -p "$PKG/DEBIAN" "$PKG/usr/local/bin" \
  "$PKG/usr/lib/systemd/user/graphical-session.target.wants" \
  "$PKG/etc/modules-load.d" "$PKG/etc/modprobe.d" \
  "$PKG/etc/wireplumber/wireplumber.conf.d"

install -m755 packages/local/elish-camera-bridge/elish-camera-bridge "$PKG/usr/local/bin/"
# 顺手防止里面万一也用了 Ubuntu 不支持的 GLibUnix.signal_add
sed -i 's/from gi.repository import \(.*\), GLibUnix/from gi.repository import \1/g; s/GLibUnix\.signal_add(/GLib.unix_signal_add(/g' \
  "$PKG/usr/local/bin/elish-camera-bridge"

install -m644 packages/local/elish-camera-bridge/elish-camera-bridge.service "$PKG/usr/lib/systemd/user/"
ln -s ../elish-camera-bridge.service \
  "$PKG/usr/lib/systemd/user/graphical-session.target.wants/elish-camera-bridge.service"
install -m644 packages/local/elish-camera-bridge/elish-v4l2loopback.conf "$PKG/etc/modules-load.d/"
install -m644 packages/local/elish-camera-bridge/60-elish-v4l2loopback.conf "$PKG/etc/modprobe.d/"
install -m644 packages/local/elish-camera-bridge/62-elish-v4l2loopback-hide.conf "$PKG/etc/wireplumber/wireplumber.conf.d/"

cat > "$PKG/DEBIAN/postinst" <<'EOF'
#!/bin/sh
modprobe v4l2loopback >/dev/null 2>&1 || true
systemctl --global daemon-reload >/dev/null 2>&1 || true
EOF
chmod 755 "$PKG/DEBIAN/postinst"

cat > "$PKG/DEBIAN/control" <<'EOF'
Package: elish-camera-bridge
Version: 1.0.0-3
Section: video
Priority: optional
Architecture: arm64
Depends: python3, python3-gi, gstreamer1.0-tools, gstreamer1.0-plugins-base, gstreamer1.0-plugins-good, gstreamer1.0-pipewire, pipewire
Maintainer: local <local@localhost>
Description: On-demand PipeWire/libcamera to v4l2loopback camera bridge for elish
EOF

dpkg-deb --build "$PKG" ~/elish-debs/
sudo apt install -y ~/elish-debs/elish-camera-bridge_1.0.0-3_arm64.deb
rm -rf "$WORK"