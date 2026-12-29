#!/bin/bash
set -e
WORK=$(mktemp -d)
PKG="$WORK/qsee-supplicant_0.1.1-1_arm64"
mkdir -p "$WORK/src" "$PKG/DEBIAN" "$PKG/usr/share/doc/qsee-supplicant"

curl -fsSL -o "$WORK/qsee.tar.gz" "https://github.com/wrobelda/qsee-supplicant/archive/refs/tags/v0.1.1.tar.gz"
echo "4d7c802ca7e1d3d70c178236697cd96396d09715d1b97ce4d8ef8e754d3eeaee  $WORK/qsee.tar.gz" | sha256sum -c -

tar -xf "$WORK/qsee.tar.gz" --strip-components=1 -C "$WORK/src"
patch -d "$WORK/src" -Np1 -i "$PWD/packages/local/qsee-supplicant/qsee-supplicant-rpmb-gatekeeper.patch"

# 找出所有定义了 TEE_IMPL_ID_QSEECOM 的文件，全部加上 #ifndef 保护
for f in $(grep -rl '^#define TEE_IMPL_ID_QSEECOM' "$WORK/src"); do
  sed -i 's/^#define TEE_IMPL_ID_QSEECOM .*/#ifndef TEE_IMPL_ID_QSEECOM\n&\n#endif/' "$f"
done

make -C "$WORK/src" all check
make -C "$WORK/src" install-systemd install-bin \
  DESTDIR="$PKG" PREFIX=/usr SBINDIR=/usr/bin UNITDIR=/usr/lib/systemd/system

install -m644 "$WORK/src/README.md" "$PKG/usr/share/doc/qsee-supplicant/README.md"
install -m644 packages/local/qsee-supplicant/LICENSE "$PKG/usr/share/doc/qsee-supplicant/copyright"

cat > "$PKG/DEBIAN/postinst" <<'EOF'
#!/bin/sh
systemctl daemon-reload >/dev/null 2>&1 || true
EOF
chmod 755 "$PKG/DEBIAN/postinst"

cat > "$PKG/DEBIAN/control" <<'EOF'
Package: qsee-supplicant
Version: 0.1.1-1
Section: utils
Priority: optional
Architecture: arm64
Depends: libc6, libstdc++6
Maintainer: local <local@localhost>
Description: QSEE trusted-application loader and listener supplicant for elish fingerprint
EOF

dpkg-deb --build "$PKG" ~/elish-debs/
sudo apt install -y ~/elish-debs/qsee-supplicant_0.1.1-1_arm64.deb

sudo install -Dm644 configs/rootfs/usr/lib/udev/rules.d/60-goodix-qsee.rules /etc/udev/rules.d/60-goodix-qsee.rules
sudo install -Dm644 configs/rootfs/usr/lib/udev/rules.d/61-fpc-qsee.rules /etc/udev/rules.d/61-fpc-qsee.rules
sudo udevadm control --reload-rules
rm -rf "$WORK"