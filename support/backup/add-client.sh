#!/usr/bin/env bash
set -euo pipefail

client=${1:?usage: add-client.sh <client-host>}
secrets=/var/lib/secrets
port=$(nix-instantiate --eval -E "(import /etc/nixos/modules/backup/settings.nix).server.port")
address=$(nix-instantiate --eval -E "(import /etc/nixos/modules/backup/settings.nix).server.tailnetAddress" | tr -d '"')
[ "$client" = "$(hostname)" ] && address=127.0.0.1

umask 077
mkdir -p "$secrets"
if [ ! -e "$secrets/restic-$client-password" ]; then
  head -c 32 /dev/urandom | base64 > "$secrets/restic-$client-password"
fi
http_password=$(head -c 24 /dev/urandom | base64 | tr -d '/+=')

touch "$secrets/restic-htpasswd"
sed -i "/^$client:/d" "$secrets/restic-htpasswd"
nix-shell -p apacheHttpd --run "htpasswd -nbB '$client' '$http_password'" | head -1 >> "$secrets/restic-htpasswd"
chown restic:restic "$secrets/restic-htpasswd" 2>/dev/null || true
chmod 0400 "$secrets/restic-htpasswd"
systemctl restart restic-rest-server.socket 2>/dev/null || true

echo "Install on $client as root:"
echo "  $secrets/restic-repository: rest:http://$client:$http_password@$address:$port/$client/"
echo "  $secrets/restic-password:   (copy of $secrets/restic-$client-password on $(hostname))"
