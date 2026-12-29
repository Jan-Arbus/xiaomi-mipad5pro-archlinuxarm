#!/bin/bash
set -e
WORK=$(mktemp -d)
PKG="$WORK/elish-system-tweaks_1.0.0-2+kde1_arm64"
mkdir -p "$PKG/DEBIAN" "$PKG/etc/tmpfiles.d" "$PKG/usr/lib/elish" \
  "$PKG/usr/lib/systemd/system/bluetooth.service.d"

install -m644 packages/local/elish-system-tweaks/elish-pcie-aspm.conf "$PKG/etc/tmpfiles.d/"
install -m755 packages/local/elish-system-tweaks/elish-bt-le-latency "$PKG/usr/lib/elish/"
install -m644 packages/local/elish-system-tweaks/elish-bt-le-latency.service "$PKG/usr/lib/systemd/system/"
install -m644 packages/local/elish-system-tweaks/10-elish-ble-latency.conf "$PKG/usr/lib/systemd/system/bluetooth.service.d/"

cat > "$PKG/DEBIAN/postinst" <<'EOF'
#!/bin/sh
systemd-tmpfiles --create elish-pcie-aspm.conf >/dev/null 2>&1 || true
systemctl daemon-reload >/dev/null 2>&1 || true
systemctl enable elish-bt-le-latency.service >/dev/null 2>&1 || true
systemctl start elish-bt-le-latency.service >/dev/null 2>&1 || true
EOF
chmod 755 "$PKG/DEBIAN/postinst"

cat > "$PKG/DEBIAN/control" <<'EOF'
Package: elish-system-tweaks
Version: 1.0.0-2+kde1
Section: admin
Priority: optional
Architecture: arm64
Depends: python3
Maintainer: local <local@localhost>
Description: PCIe ASPM powersupersave and BLE latency tweaks for xiaomi-elish (KDE adapted)
EOF

dpkg-deb --build "$PKG" ~/elish-debs/
sudo apt install -y ~/elish-debs/elish-system-tweaks_1.0.0-2+kde1_arm64.deb
rm -rf "$WORK"