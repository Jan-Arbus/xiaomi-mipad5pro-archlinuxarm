#!/bin/bash
set -e
WORK=$(mktemp -d)
PKG="$WORK/elish-speaker-dsp_0.1.0-1+elish1_arm64"
mkdir -p "$PKG/DEBIAN" "$PKG/usr/lib/ladspa" "$PKG/usr/lib/aarch64-linux-gnu/ladspa" \
  "$PKG/etc/wireplumber/wireplumber.conf.d" "$PKG/usr/local/bin" \
  "$PKG/usr/share/applications" "$PKG/usr/lib/systemd/user/default.target.wants" \
  "$PKG/usr/share/doc/elish-speaker-dsp"

# 1) 编译 elish-speaker-dsp.so
gcc -O2 -march=armv8.2-a+fp16+rcpc+dotprod+crypto -mtune=cortex-a77 \
  -Wall -Wextra -fPIC -shared \
  -I packages/local/elish-speaker-dsp \
  -o "$PKG/usr/lib/ladspa/elish-speaker-dsp.so" \
  packages/local/elish-speaker-dsp/elish-speaker-dsp.c -lm
ln -s /usr/lib/ladspa/elish-speaker-dsp.so \
  "$PKG/usr/lib/aarch64-linux-gnu/ladspa/elish-speaker-dsp.so"

# 2) 安装配置、CLI、GUI 和用户服务
install -m644 packages/local/elish-speaker-dsp/99-elish-speaker-dsp.conf \
  "$PKG/etc/wireplumber/wireplumber.conf.d/99-elish-speaker-dsp.conf"
install -m755 packages/local/elish-speaker-dsp/elish-speaker-dsp-ctl "$PKG/usr/local/bin/"
install -m755 packages/local/elish-speaker-dsp/elish-speaker-dsp-app "$PKG/usr/local/bin/"
sed -i 's/from gi.repository import \(.*\), GLibUnix/from gi.repository import \1/g; s/GLibUnix\.signal_add(/GLib.unix_signal_add(/g' \
  "$PKG/usr/local/bin/elish-speaker-dsp-app" "$PKG/usr/local/bin/elish-speaker-dsp-ctl"

install -m644 packages/local/elish-speaker-dsp/org.elish.SpeakerDsp.desktop \
  "$PKG/usr/share/applications/"
install -m644 packages/local/elish-speaker-dsp/elish-speaker-dsp-restore.service \
  "$PKG/usr/lib/systemd/user/"
ln -s ../elish-speaker-dsp-restore.service \
  "$PKG/usr/lib/systemd/user/default.target.wants/elish-speaker-dsp-restore.service"
install -m644 packages/local/elish-speaker-dsp/LICENSE \
  "$PKG/usr/share/doc/elish-speaker-dsp/copyright"

cat > "$PKG/DEBIAN/postinst" <<'EOF'
#!/bin/sh
systemctl --global daemon-reload >/dev/null 2>&1 || true
EOF
chmod 755 "$PKG/DEBIAN/postinst"

cat > "$PKG/DEBIAN/control" <<'EOF'
Package: elish-speaker-dsp
Version: 0.1.0-1+elish1
Section: sound
Priority: optional
Architecture: arm64
Depends: libc6, wireplumber, python3, python3-gi, gir1.2-gtk-4.0, gir1.2-adw-1
Conflicts: elish-speaker-compressor
Replaces: elish-speaker-compressor
Provides: elish-speaker-compressor
Maintainer: local <local@localhost>
Description: elish opt-in Audio X LADSPA speaker DSP, safety limiter, CLI and GTK4 GUI
EOF

dpkg-deb --build "$PKG" ~/elish-debs/
sudo apt install -y ~/elish-debs/elish-speaker-dsp_0.1.0-1+elish1_arm64.deb
sudo rm -f /usr/lib/aarch64-linux-gnu/ladspa/elish-speaker-compressor.so
rm -rf "$WORK"

# 3) 把开机自动挂接脚本切换为加载 elish_speaker_dsp（保留同样的安全限幅参数）
sudo tee /usr/local/bin/elish-apply-compressor >/dev/null <<'EOF'
#!/bin/sh
set -eu

SINK_NAME="alsa_output.platform-sound.HiFi__Speaker__sink"
SEARCH_DIRS="${LADSPA_PATH:+$LADSPA_PATH:}/usr/lib/ladspa:/usr/lib64/ladspa:/usr/lib/aarch64-linux-gnu/ladspa:/usr/local/lib/ladspa"

find_plugin() {
  old_ifs=$IFS
  IFS=:
  for dir in $SEARCH_DIRS; do
    [ -n "$dir" ] || continue
    if [ -f "$dir/$1.so" ]; then
      IFS=$old_ifs
      return 0
    fi
  done
  IFS=$old_ifs
  return 1
}

MODE="${1:-auto}"
case "$MODE" in
  dsp|elish-speaker-dsp)
    PLUGIN="elish-speaker-dsp"
    LABEL="elish_speaker_dsp"
    ;;
  compressor|elish-speaker-compressor)
    PLUGIN="elish-speaker-compressor"
    LABEL="elish_speaker_compressor"
    ;;
  auto)
    if find_plugin "elish-speaker-dsp"; then
      PLUGIN="elish-speaker-dsp"
      LABEL="elish_speaker_dsp"
    elif find_plugin "elish-speaker-compressor"; then
      PLUGIN="elish-speaker-compressor"
      LABEL="elish_speaker_compressor"
    else
      echo "Error: neither elish-speaker-dsp.so nor elish-speaker-compressor.so found." >&2
      exit 1
    fi
    ;;
  *)
    echo "Usage: $0 [auto|dsp|compressor]" >&2
    exit 2
    ;;
esac

echo "Using LADSPA plugin: $PLUGIN ($LABEL)" >&2

PARAMS=$(printf '{ params = [ "audioconvert.filter-graph.0" "{\\"nodes\\":[{\\"type\\":\\"ladspa\\",\\"name\\":\\"%s\\",\\"plugin\\":\\"%s\\",\\"label\\":\\"%s\\",\\"control\\":{\\"Threshold (dB)\\":-15.0,\\"Ratio\\":4.0,\\"Attack (ms)\\":5.0,\\"Release (ms)\\":150.0,\\"Knee (dB)\\":6.0,\\"Makeup (dB)\\":0.0,\\"Ceiling (dB)\\":-2.0,\\"Limiter Release (ms)\\":120.0,\\"Sample Rate\\":48000.0}}]}" ] }' "$LABEL" "$PLUGIN" "$LABEL")

for _ in $(seq 1 40); do
  SINK_ID=$(pw-dump Node 2>/dev/null | python3 -c '
import sys, json
sink = sys.argv[1]
try:
    data = json.load(sys.stdin)
except Exception:
    sys.exit(0)
for o in data:
    p = o.get("info", {}).get("props", {})
    if p.get("node.name") == sink:
        print(o["id"])
        break
' "$SINK_NAME")
  if [ -n "${SINK_ID:-}" ]; then
    pw-cli set-param "$SINK_ID" Props "$PARAMS" >/dev/null
    exit 0
  fi
  sleep 0.5
done

echo "Error: sink $SINK_NAME not found." >&2
exit 1
EOF
sudo chmod 755 /usr/local/bin/elish-apply-compressor

# 4) 重启音频链路并激活 DSP
systemctl --user daemon-reload
systemctl --user restart pipewire wireplumber
systemctl --user restart elish-speaker-compressor.service
systemctl --user start elish-speaker-dsp-restore.service || true
elish-speaker-dsp-ctl status