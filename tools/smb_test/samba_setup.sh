#!/bin/bash
# Throwaway Samba for the Dart SMB client tests (test/smb2_client_test.dart,
# test/network_share_test.dart). Runs inside a container only:
#   docker run -d --rm --name vesper-smb-test -p 127.0.0.1:4445:445 \
#     -v "$PWD/tools/smb_test/samba_setup.sh:/setup.sh:ro" ubuntu:24.04 \
#     bash -c "tr -d '\r' </setup.sh >/s.sh && exec bash /s.sh"
#   (tr: a Windows checkout has CRLF line ends; Git Bash needs MSYS_NO_PATHCONV=1)
#   (signing required: add -e SIGNING=mandatory, another name and port)
# then VESPER_SMB_TEST=127.0.0.1:4445 flutter test test/smb2_client_test.dart test/network_share_test.dart
set -e
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq >/dev/null
apt-get install -y -qq samba >/dev/null
useradd -M -s /usr/sbin/nologin vesper
(echo 'test1234'; echo 'test1234') | smbpasswd -s -a vesper
mkdir -p /srv/media/VesperTV/.vespertv /srv/media/VesperTV/Shows/Season1 /srv/open
# A 3 MB "video" with a known pattern, a details file, a nested episode.
python3 - <<'EOF'
data = bytes((i * 7 + 3) % 251 for i in range(3 * 1024 * 1024 + 123))
open('/srv/media/VesperTV/2026-11-29_Occupation_Double_homlpt8t1z.ts', 'wb').write(data)
open('/srv/media/VesperTV/.vespertv/2026-11-29_Occupation_Double_homlpt8t1z.ts.json', 'w').write('{"title":"Occupation Double","group":"Noovo"}')
open('/srv/media/VesperTV/Shows/Season1/Episode 1.mkv', 'wb').write(b'x' * 1000)
open('/srv/media/VesperTV/notes.txt', 'w').write('not a video')
open('/srv/media/VesperTV/Été à Montréal.mp4', 'wb').write(b'y' * 10)
open('/srv/open/guest.mkv', 'wb').write(b'g' * 10)
open('/srv/open/delete-me.mkv', 'wb').write(b'd' * 10)
EOF
chown -R vesper /srv/media
chmod -R 777 /srv/open
SIGNING="${SIGNING:-auto}"
cat > /etc/samba/smb.conf <<EOF
[global]
  server role = standalone server
  map to guest = Bad User
  server min protocol = SMB2_02
  server signing = $SIGNING
  log level = 1
[Media]
  path = /srv/media
  valid users = vesper
  read only = no
[Open]
  path = /srv/open
  guest ok = yes
  read only = no
EOF
exec smbd --foreground --no-process-group --debug-stdout
