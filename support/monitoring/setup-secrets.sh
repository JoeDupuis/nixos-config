#!/usr/bin/env bash
set -euo pipefail

server=${SERVER:-tinkles}
agents=(tinkles birdperson plex)

target() {
  if [ "$1" = plex ]; then echo root@plex; else echo "twistedjoe@$1"; fi
}

ntfy_topic=${NTFY_TOPIC:-}
if [ -z "$ntfy_topic" ]; then
  read -rsp "ntfy topic (the one notify-push uses): " ntfy_topic
  echo
fi

put_secret() {
  local host=$1 name=$2 content=$3
  local tmp ssh_target
  ssh_target=$(target "$host")
  tmp=$(ssh "$ssh_target" 'umask 077; mktemp')
  printf '%s\n' "$content" | ssh "$ssh_target" "cat > $tmp"
  ssh -t "$ssh_target" "sudo install -D -m 600 -o root -g root $tmp /var/lib/secrets/$name; rm -f $tmp"
}

gatus_env="NTFY_TOPIC=$ntfy_topic"
for host in "${agents[@]}"; do
  token=$(openssl rand -hex 32)
  var=HEALTH_TOKEN_$(tr '[:lower:]' '[:upper:]' <<< "$host")
  gatus_env+=$'\n'"$var=$token"
  put_secret "$host" health-report-token "$token"
done
put_secret "$server" gatus.env "$gatus_env"

echo "Done. Gatus and health-report secrets are in /var/lib/secrets on: ${agents[*]}"
