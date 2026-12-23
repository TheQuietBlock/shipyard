#!/bin/bash
# Provisions this Raspberry Pi as the Shipyard ADS-B host.
# Single-node docker compose deployment - no Swarm.
set -euo pipefail
umask 077

REPO_URL="git@github.com:TheQuietBlock/shipyard.git"
REPO_DIR="$HOME/git/shipyard"
STACK_DIR="$REPO_DIR/flight-tracking"

echo "==> Cloning/updating repository in $REPO_DIR"
mkdir -p "$HOME/git"
if [ -d "$REPO_DIR/.git" ]; then
    git -C "$REPO_DIR" pull --ff-only
else
    git clone "$REPO_URL" "$REPO_DIR"
fi

echo "==> Removing the retired web-hosting stack, if still running"
# The nginx/cloudflared stack was removed from this repo. Tear down anything
# left over from it so it does not keep running unmanaged.
if [ -f "$REPO_DIR/web-hosting/docker-compose.yml" ]; then
    docker compose -f "$REPO_DIR/web-hosting/docker-compose.yml" down || true
fi
if docker ps -q --filter 'name=^cloudflared$' | grep -q .; then
    docker rm -f cloudflared || true
fi

echo "==> Installing manual update script at $HOME/update_shipyard.sh"
cat << EOF > "$HOME/update_shipyard.sh"
#!/bin/bash
set -euo pipefail
cd "$STACK_DIR"
git -C "$REPO_DIR" pull --ff-only
docker compose pull
docker compose up -d --remove-orphans
docker system prune -f
EOF
chmod +x "$HOME/update_shipyard.sh"

echo "==> Note: unattended daily git-pull cronjob is no longer registered."
echo "    Review changes and run $HOME/update_shipyard.sh manually to update."
# Remove any previously installed unattended update cronjob.
# Only touch the crontab when there is something to remove, and back it up first.
if crontab -l 2>/dev/null | grep -q 'update_shipyard.sh'; then
    CRON_BACKUP="$HOME/crontab.bak-$(date +%Y%m%d-%H%M%S)"
    crontab -l > "$CRON_BACKUP"
    echo "    Old crontab saved to $CRON_BACKUP"
    (grep -v 'update_shipyard.sh' "$CRON_BACKUP" || true) | crontab -
fi
echo "    Also check for root-level auto-update jobs and timers, and remove them:"
echo "      sudo crontab -l; ls /etc/cron.d /etc/cron.daily /etc/cron.hourly"
echo "      systemctl list-timers --all"

echo "==> Checking configuration"
if [ ! -f "$STACK_DIR/.env" ]; then
    cp "$STACK_DIR/temp.env" "$STACK_DIR/.env"
    chmod 600 "$STACK_DIR/.env"
    echo "WARNING: no .env found - seeded one from temp.env (mode 600)."
    echo "         Edit $STACK_DIR/.env and fill in the keys, then re-run"
    echo "         ~/update_shipyard.sh. Feeders will not connect until you do."
else
    chmod 600 "$STACK_DIR/.env"
fi

echo "==> Installing RTL-SDR udev rules"
# install -m 0644: with umask 077 above, a plain cp would leave the rule 0600.
sudo install -o root -g root -m 0644 "$STACK_DIR/60-rtl-sdr.rules" /etc/udev/rules.d/60-rtl-sdr.rules
sudo udevadm control --reload-rules
sudo udevadm trigger

echo "==> Running initial deployment"
"$HOME/update_shipyard.sh"

echo "Done. Map should be available at http://$(hostname -I | awk '{print $1}'):8080"
