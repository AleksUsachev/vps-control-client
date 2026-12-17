#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
ROOT="$PWD"
[[ "$(uname -s)" == Linux && "$(uname -m)" == x86_64 ]] || { echo "Linux x86_64 required"; exit 1; }
[[ "$(id -u)" != 0 ]] || { echo "Build as regular user, not root"; exit 1; }
for cmd in flutter dart python3 clang cmake ninja pkg-config dpkg-deb; do command -v "$cmd" >/dev/null || { echo "Missing: $cmd"; exit 1; }; done
pkg-config --exists gtk+-3.0 libsecret-1 ayatana-appindicator3-0.1 || { echo "Install GTK3, libsecret and Ayatana AppIndicator development packages"; exit 1; }
python3 -B CHECK_SOURCE.py
mkdir -p "$ROOT/work" "$ROOT/dist"
WORK="$(mktemp -d "$ROOT/work/linux-XXXXXXXX")"
flutter create --no-pub --org cc.vpscontrol --project-name vcc_client --platforms linux "$WORK/app"
rm -rf "$WORK/app/lib" "$WORK/app/test" "$WORK/app/analysis_options.yaml"
cp -R lib test assets pubspec.yaml "$WORK/app/"
python3 - "$WORK/app/linux/runner/my_application.cc" <<'PY'
from pathlib import Path
import sys
p=Path(sys.argv[1]);s=p.read_text()
p.write_text(s.replace('"vcc_client"', '"VPS Control Client"'))
PY
python3 -B native/linux/fetch.py "$WORK/runtime"
python3 -B native/linux/check_runtime.py "$WORK/runtime"
(
  cd "$WORK/app"
  flutter pub get
  flutter analyze --no-fatal-infos --no-fatal-warnings
  flutter test
  flutter build linux --release
)
STAGE="$WORK/deb"
install -d "$STAGE/DEBIAN" "$STAGE/opt/vps-control-client" "$STAGE/usr/lib/vcc-client/runtime" "$STAGE/lib/systemd/system" "$STAGE/usr/share/applications" "$STAGE/usr/share/icons/hicolor/512x512/apps"
cp -a "$WORK/app/build/linux/x64/release/bundle/." "$STAGE/opt/vps-control-client/"
cp -a "$WORK/runtime/." "$STAGE/usr/lib/vcc-client/runtime/"
install -m 0644 native/linux/vcc_service.py "$STAGE/usr/lib/vcc-client/vcc_service.py"
install -m 0644 native/linux/vcc-client.{service,socket} "$STAGE/lib/systemd/system/"
install -m 0644 native/linux/vps-control-client.desktop "$STAGE/usr/share/applications/"
install -m 0644 native/linux/app_icon.png "$STAGE/usr/share/icons/hicolor/512x512/apps/vps-control-client.png"
install -m 0755 native/linux/{postinst,prerm,postrm} "$STAGE/DEBIAN/"
cat > "$STAGE/DEBIAN/control" <<'CONTROL'
Package: vps-control-client
Version: 1.0.12-1
Section: net
Priority: optional
Architecture: amd64
Maintainer: VPS Control Cloud
Depends: libgtk-3-0 | libgtk-3-0t64, libsecret-1-0, libayatana-appindicator3-1, libstdc++6, python3 (>= 3.9), iproute2, nftables, systemd, passwd, ca-certificates
Description: VPS Control Client
 Desktop VPN client with a separately privileged scoped Linux TUN service.
CONTROL
test -x "$STAGE/opt/vps-control-client/vcc_client"
test -x "$STAGE/usr/lib/vcc-client/runtime/xray"
test -x "$STAGE/usr/lib/vcc-client/runtime/sing-box"
test -s "$STAGE/usr/lib/vcc-client/runtime/geosite.dat"
OUT="$ROOT/dist/VPS-Control-Client-1.0.12-Linux-amd64.deb"
dpkg-deb --root-owner-group --build "$STAGE" "$OUT"
dpkg-deb --info "$OUT"
sha256sum "$OUT"
echo "LINUX PACKAGE CREATED / VPN AND SLEEP ACCEPTANCE ON REAL OS REQUIRED"
