#!/bin/bash
set -e
WORK=$(mktemp -d)
PKG="$WORK/elish-display-color_1.0.0-5+kde1_arm64"
mkdir -p "$PKG/DEBIAN" "$PKG/usr/local/bin" "$PKG/usr/local/lib/elish-display-color" \
  "$PKG/usr/share/color/icc/elish" "$PKG/etc/udev/rules.d" "$PKG/usr/share/applications"

install -m755 packages/local/elish-display-color/elish-display-color "$PKG/usr/local/bin/"
install -m755 packages/local/elish-display-color/elish-display-color-app "$PKG/usr/local/bin/"
install -m755 packages/local/elish-display-color/elish-hdr "$PKG/usr/local/bin/"
install -m755 packages/local/elish-display-color/generate-icc.py "$PKG/usr/local/lib/elish-display-color/"

# 生成原厂 HyperOS 1 校色 ICC 文件，可在 KDE 系统设置 -> 显示与监控 -> 颜色配置文件 里直接选用
python3 packages/local/elish-display-color/generate-icc.py \
  --out "$PKG/usr/share/color/icc/elish" --with-luts --verify
chmod 0644 "$PKG/usr/share/color/icc/elish/"*

# 仅保留硬件 CABC udev 规则；故意不装 GNOME 自启动服务，避免与 KWin 冲突
install -m644 packages/local/elish-display-color/82-elish-panel-cabc.rules "$PKG/etc/udev/rules.d/"
install -m644 packages/local/elish-display-color/org.elish.DisplayColor.desktop "$PKG/usr/share/applications/"

cat > "$PKG/DEBIAN/postinst" <<'EOF'
#!/bin/sh
udevadm control --reload-rules >/dev/null 2>&1 || true
udevadm trigger --subsystem-match=drm >/dev/null 2>&1 || true
EOF
chmod 755 "$PKG/DEBIAN/postinst"

cat > "$PKG/DEBIAN/control" <<'EOF'
Package: elish-display-color
Version: 1.0.0-5+kde1
Section: utils
Priority: optional
Architecture: arm64
Depends: bash, python3, python3-gi, gir1.2-gtk-4.0, gir1.2-adw-1
Maintainer: local <local@localhost>
Description: Display CABC udev rules and HyperOS 1 ICC profiles for xiaomi-elish (KDE adapted)
EOF

dpkg-deb --build "$PKG" ~/elish-debs/
sudo apt install -y ~/elish-debs/elish-display-color_1.0.0-5+kde1_arm64.deb
rm -rf "$WORK"