#!/usr/bin/env bash
# Instalador do Jarvis numa VPS Ubuntu 24.04 limpa. Rode como root:
#   curl -fsSL <url-do-install.sh> | bash      ou      bash install.sh
set -euo pipefail
TARBALL="${TARBALL:-https://raw.githubusercontent.com/pablonogueira99/jarvis/main/jarvis.tar.gz}"
APP=/opt/jarvis
U=jarvis
say(){ printf '\n\033[1;36m== %s\033[0m\n' "$*"; }

[ "$(id -u)" = 0 ] || { echo "Rode como root."; exit 1; }
export DEBIAN_FRONTEND=noninteractive

say "1/7 Pacotes do sistema"
apt-get update -y
apt-get install -y curl git ufw ca-certificates gnupg debian-keyring debian-archive-keyring apt-transport-https

say "2/7 Node.js 22"
if ! command -v node >/dev/null || [ "$(node -v | cut -c2- | cut -d. -f1)" -lt 20 ]; then
  curl -fsSL https://deb.nodesource.com/setup_22.x | bash -
  apt-get install -y nodejs
fi
node -v

say "3/7 Caddy (HTTPS automático)"
if ! command -v caddy >/dev/null; then
  curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/gpg.key' | gpg --dearmor -o /usr/share/keyrings/caddy-stable-archive-keyring.gpg
  curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/debian.deb.txt' > /etc/apt/sources.list.d/caddy-stable.list
  apt-get update -y && apt-get install -y caddy
fi

say "4/7 Usuário $U e Claude Code"
id $U >/dev/null 2>&1 || useradd -m -s /bin/bash $U
sudo -u $U -i bash -c 'command -v claude >/dev/null || [ -x ~/.local/bin/claude ] || curl -fsSL https://claude.ai/install.sh | bash'
CLAUDE_BIN=/home/$U/.local/bin/claude
[ -x "$CLAUDE_BIN" ] || CLAUDE_BIN="$(sudo -u $U -i bash -c 'command -v claude' || true)"
echo "claude: $CLAUDE_BIN"

say "5/7 Código do Jarvis"
mkdir -p $APP && chown $U:$U $APP
curl -fsSL "$TARBALL" -o /tmp/jarvis.tar.gz
tar -xzf /tmp/jarvis.tar.gz -C $APP && chown -R $U:$U $APP
cd $APP
sudo -u $U npm ci --omit=dev || sudo -u $U npm install --omit=dev

say "6/7 Configuração"
IP="$(curl -fsS4 https://api.ipify.org || hostname -I | awk '{print $1}')"
DOMAIN="${DOMAIN:-$(echo "$IP" | tr . -).sslip.io}"
if [ ! -f $APP/.env ]; then
  PASS="$(openssl rand -base64 18 | tr -dc a-zA-Z0-9 | cut -c1-12)"
  cat > $APP/.env <<EOF
PORT=3000
TZ=America/Sao_Paulo
JARVIS_PASSWORD=$PASS
SESSION_SECRET=$(openssl rand -hex 32)
WHATSAPP_TOKEN=$(openssl rand -hex 24)
CLAUDE_BIN=$CLAUDE_BIN
COLLECT_MODEL=haiku
ASK_MODEL=sonnet
COLLECT_EVERY_MIN=30
AZURE_SPEECH_KEY=
AZURE_SPEECH_REGION=brazilsouth
AZURE_VOICE=pt-BR-AntonioNeural
PUSH_CONTACT=mailto:jarvis@$DOMAIN
EOF
  chown $U:$U $APP/.env && chmod 600 $APP/.env
  NEWPASS=1
fi
cat > /etc/caddy/Caddyfile <<EOF
$DOMAIN {
  encode gzip
  reverse_proxy 127.0.0.1:3000
}
EOF
systemctl reload caddy || systemctl restart caddy

cat > /etc/systemd/system/jarvis.service <<EOF
[Unit]
Description=Jarvis do Pablo
After=network-online.target
Wants=network-online.target

[Service]
User=$U
WorkingDirectory=$APP
Environment=HOME=/home/$U
Environment=PATH=/home/$U/.local/bin:/usr/local/bin:/usr/bin:/bin
ExecStart=/usr/bin/node server.js
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF
cat > $APP/update.sh <<'EOF'
#!/usr/bin/env bash
set -e
curl -fsSL "https://raw.githubusercontent.com/pablonogueira99/jarvis/main/jarvis.tar.gz?$(date +%s)" -o /tmp/jarvis.tar.gz
tar -xzf /tmp/jarvis.tar.gz -C /opt/jarvis && chown -R jarvis:jarvis /opt/jarvis
cd /opt/jarvis && sudo -u jarvis npm ci --omit=dev || sudo -u jarvis npm install --omit=dev
systemctl restart jarvis
echo "Jarvis atualizado."
EOF
chmod +x $APP/update.sh
systemctl daemon-reload
systemctl enable --now jarvis

say "7/7 Firewall"
ufw allow OpenSSH >/dev/null; ufw allow 80/tcp >/dev/null; ufw allow 443/tcp >/dev/null
ufw --force enable >/dev/null

say "Pronto"
echo "Endereço do Jarvis: https://$DOMAIN"
[ "${NEWPASS:-}" = 1 ] && echo "Senha do app: $(grep ^JARVIS_PASSWORD $APP/.env | cut -d= -f2)"
echo
echo "Falta só logar o Claude Code na sua conta:"
echo "  sudo -u $U -i claude"
echo "  (dentro dele, digite /login, abra o link e aprove)"
echo "Depois: systemctl restart jarvis"
