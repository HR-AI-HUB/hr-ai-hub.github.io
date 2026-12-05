# BBB+Greenlightv3_installatie_JULI_2026.md

Dit document beschrijft de volledige technische handleiding, het geautomatiseerde deploymentscript en de nabeveiligingsstappen voor een productie-waardige **BigBlueButton 3.0** en **Greenlight v3** omgeving, uitgevoerd in juli 2026 op de **SURF HPC Cloud**.

---

## 1. Infrastructuur & Cloud Specificaties

De virtuele machine is ingericht binnen de SURF HPC Cloud omgeving onder de volgende specificaties (afgeleid van de deployment configuratie):

| Component | Waarde / Specificatie |
| :--- | :--- |
| **Cloud Provider** | SURF HPC Cloud |
| **Catalogus Item** | Docker Compose Langflow TINY |
| **Besturingssysteem** | Ubuntu 22.04.5 LTS (Jammy Jellyfish) |
| **Hardware Resources** | 8 CPU Cores, 64 GB RAM |
| **IP-adres (IPv4)** | `145.38.205.177` |
| **Fully Qualified Domain Name (FQDN)** | `greenroom.cyber-secure-te.src.surf-hosted.nl` |
| **E-mailbeheerder** | `aihubpilot@hr.nl` |
| **Collaboratie / Wallet** | `cyber-secure-tele-intervw-hr` |

---

## 2. Netwerk & Security Groups

De firewall en security groups van de instance zijn geconfigureerd met de volgende poorttoewijzingen:

| Van Poort | Naar Poort | Protocol | Verkeer (Traffic) | Doel / Functie |
| :---: | :---: | :---: | :---: | :--- |
| 22 | 22 | tcp | in | SSH Remote Beheer |
| 80 | 80 | tcp | in | HTTP / Let's Encrypt Validatie |
| 443 | 443 | tcp | in | HTTPS (Secure BigBlueButton & Greenlight v3) |
| 3389 | 3389 | tcp | in | Remote Desktop / Beheer |
| 7860 | 7860 | tcp | in | Langflow / UI Services |
| 8080 | 8080 | tcp | in | Container Services / Proxy |
| 1 | 65535 | udp | out | Uitgaand UDP-verkeer (TURN/STUN & media streams) |
| 1 | 65535 | tcp | out | Uitgaand TCP-verkeer |

---

## 3. Automatisch Installatiescript (`create_BBB+greenlightv3.sh`)

Het gehele deploymentproces geautomatiseerd middels het volgende bash-script:


```bash
#!/bin/bash
# ==============================================================================
# Script Name: create_BBB+greenlightv3.sh
# Description: Installs BigBlueButton 3.0 + Greenlight v3 + LiveKit on Ubuntu 
#              22.04 using the HTTP-01 (webroot) Let's Encrypt challenge. Handles
#              long hostnames, NAT SIP/WSS routing, LiveKit ports, and Greenlight
#              admin provisioning cleanly in a single pass.
# Usage:       sudo ./create_BBB+greenlightv3.sh
# ==============================================================================

set -uo pipefail

HOSTNAME_FQDN="${BBB_HOSTNAME:-bbbexpert.src-happy-frien.src.surf-hosted.nl}"
EMAIL="${BBB_EMAIL:-aihubpilot@hr.nl}"
BBB_VERSION="${BBB_VERSION:-jammy-300}"
ADMIN_NAME="${ADMIN_NAME:-Administrator}"
ADMIN_EMAIL="${ADMIN_EMAIL:-aihubpilot@hr.nl}"
ADMIN_PASSWORD="${ADMIN_PASSWORD:-$(head -c 24 /dev/urandom | base64 | tr -dc 'A-Za-z0-9' | head -c 20)Aa1!}"
CRED_FILE="/root/bbb-greenlight-admin.txt"
INSTALLER_URL="https://githubusercontent.com"
INSTALLER="/root/bbb-install.sh"
MAX_ATTEMPTS=2
TEMP_SITE="/etc/nginx/sites-enabled/bbb-acme-temp"

log()  { echo "[+] $*"; }
warn() { echo "[!] $*" >&2; }
die()  { echo "[-] $*" >&2; exit 1; }

[ "$EUID" -eq 0 ] || die "Run as root: sudo ./create_BBB+greenlightv3.sh"

log "Starting BigBlueButton 3.0 + Greenlight v3 + LiveKit deployment"
log "Hostname: $HOSTNAME_FQDN | Email: $EMAIL | Version: $BBB_VERSION"

. /etc/os-release
[ "${VERSION_ID:-}" = "22.04" ] || die "Ubuntu 22.04 required (found ${VERSION_ID:-unknown})"

export DEBIAN_FRONTEND=noninteractive

# ---------- Download installer upfront BEFORE touching webservers / proxies ----------
log "Downloading bbb-install bundle while network interface is hot..."
wget -q -O "$INSTALLER" "$INSTALLER_URL" || die "Could not download $INSTALLER_URL. Check internet routing."
chmod +x "$INSTALLER"

command -v dig  >/dev/null 2>&1 || { apt-get update -qq; apt-get install -y -qq dnsutils >/dev/null; }
command -v curl >/dev/null 2>&1 || apt-get install -y -qq curl >/dev/null

# ---------- DNS & IP Detection ----------
DNS_IP="$(dig +short "$HOSTNAME_FQDN" A | tail -n1)"
EXT_IP="$(curl -4 -s --max-time 10 https://ifconfig.me || true)"
INTERNAL_IP="$(hostname -I | awk '{print $1}')"
log "DNS A record: ${DNS_IP:-<none>} | External IP: ${EXT_IP:-<unknown>} | Internal IP: ${INTERNAL_IP:-<unknown>}"
[ -n "$DNS_IP" ] || die "No DNS A record for $HOSTNAME_FQDN"
[ -z "$EXT_IP" ] || [ "$DNS_IP" = "$EXT_IP" ] || warn "DNS ($DNS_IP) != external IP ($EXT_IP)"

# ---------- Fix 1: Long hostname -> nginx server_names_hash ----------
log "Setting nginx server_names_hash_bucket_size 128"
mkdir -p /etc/nginx/conf.d
cat > /etc/nginx/conf.d/00-server-names-hash.conf <<'EOF'
server_names_hash_bucket_size 128;
server_names_hash_max_size 1024;
EOF

# ---------- Configure UFW firewall once (BBB + Coturn + LiveKit) ----------
if command -v ufw >/dev/null 2>&1; then
  log "Configuring UFW rules for SSH, HTTP/S, TURN, and LiveKit WebRTC"
  ufw allow OpenSSH >/dev/null || true
  ufw allow 80/tcp >/dev/null || true
  ufw allow 443/tcp >/dev/null || true
  ufw allow 3478/tcp >/dev/null || true
  ufw allow 3478/udp >/dev/null || true
  ufw allow 7881/tcp >/dev/null || true
  ufw allow 7882/udp >/dev/null || true
  ufw allow 16384:32768/udp >/dev/null || true
  ufw --force enable >/dev/null || true
fi

# ---------- Stop stray web servers (do NOT delete the BBB nginx site) ----------
systemctl stop apache2 2>/dev/null || true
systemctl disable apache2 2>/dev/null || true
systemctl stop nginx 2>/dev/null || true
pkill -9 nginx 2>/dev/null || true
rm -f "$TEMP_SITE"
sleep 2

LISTENERS="$(ss -ltnpH '( sport = :80 or sport = :443 )' 2>/dev/null || true)"
if [ -n "$LISTENERS" ]; then
  warn "Something still listens on 80/443:"; echo "$LISTENERS" >&2
  for p in $(echo "$LISTENERS" | grep -o 'pid=[0-9]*' | cut -d= -f2 | sort -u); do
    if ps -p "$p" -o comm= 2>/dev/null | grep -q "haproxy"; then
      warn "Found HAProxy on PID $p. Gracefully stopping system service instead of hard kill..."
      systemctl stop haproxy 2>/dev/null || true
    else
      warn "Killing PID $p ($(ps -p "$p" -o comm= 2>/dev/null))"
      kill -9 "$p" 2>/dev/null || true
    fi
  done
  sleep 2
fi

mkdir -p /var/www/bigbluebutton-default/assets/

# ---------- Fix 2: Restore BBB site if an earlier run removed it ----------
if [ ! -e /etc/nginx/sites-enabled/bigbluebutton ] && [ -e /etc/nginx/sites-available/bigbluebutton ]; then
  log "Re-linking nginx site bigbluebutton"
  ln -sf /etc/nginx/sites-available/bigbluebutton /etc/nginx/sites-enabled/bigbluebutton
fi

ensure_port80() {
  if [ ! -e /etc/nginx/sites-enabled/bigbluebutton ]; then
    log "Creating temporary port-80 site for ACME challenge"
    cat > "$TEMP_SITE" <<EOF
server {
  listen 80;
  listen [::]:80;
  server_name $HOSTNAME_FQDN;
  root /var/www/bigbluebutton-default/assets;
  location /.well-known/acme-challenge/ { allow all; }
}
EOF
  fi
  if nginx -t >/dev/null 2>&1; then
    systemctl restart nginx || true
  fi
  sleep 2
  ss -ltnH '( sport = :80 )' | grep -q . || return 1
  return 0
}

nginx_diag() {
  warn "---- nginx diagnostics ----"
  nginx -t 2>&1 | sed 's/^/    /' >&2 || true
  journalctl -u nginx --no-pager -n 15 2>&1 | sed 's/^/    /' >&2 || true
  ss -ltnp '( sport = :80 or sport = :443 )' 2>&1 | sed 's/^/    /' >&2 || true
  warn "---------------------------"
}

# ---------- Install (-W preserves our custom UFW rules; -L enables LiveKit) ----------
attempt=1
while true; do
  log "Running bbb-install (attempt $attempt/$MAX_ATTEMPTS)"
  if bash "$INSTALLER" -v "$BBB_VERSION" -s "$HOSTNAME_FQDN" -e "$EMAIL" -g -L -W </dev/null; then
    break
  fi
  warn "bbb-install failed (attempt $attempt)"
  nginx_diag
  [ "$attempt" -lt "$MAX_ATTEMPTS" ] || die "Installation failed. See diagnostics above."
  ensure_port80 || { nginx_diag; die "Nothing listens on port 80; cannot pass the ACME challenge."; }
  log "Port 80 is listening; retrying"
  attempt=$((attempt+1))
  sleep 5
done

rm -f "$TEMP_SITE"
nginx -t >/dev/null 2>&1 && systemctl reload nginx 2>/dev/null || true

# ---------- Fix 3: NAT IP alignment for FreeSWITCH SIP/WSS ----------
SFU_CONFIG="/etc/bigbluebutton/bbb-webrtc-sfu/production.yml"
if [ -n "$INTERNAL_IP" ] && [ -n "$EXT_IP" ] && [ "$INTERNAL_IP" != "$EXT_IP" ] && [ -f "$SFU_CONFIG" ]; then
  log "NAT detected ($INTERNAL_IP -> $EXT_IP); aligning freeswitch.sip_ip in $SFU_CONFIG"
  yq e -i ".freeswitch.sip_ip = \"$INTERNAL_IP\"" "$SFU_CONFIG"
  chown bigbluebutton:bigbluebutton "$SFU_CONFIG"
  chmod 644 "$SFU_CONFIG"
  systemctl restart bbb-webrtc-sfu
fi

# ---------- Post-install Verification & Greenlight Admin Setup ----------
systemctl is-active --quiet nginx || { nginx_diag; die "nginx is not running after install."; }

GREENLIGHT_DIR="/root/greenlight-v3"
[ -d "$GREENLIGHT_DIR" ] || die "Expected $GREENLIGHT_DIR was not created by the installer."
cd "$GREENLIGHT_DIR" || die "Cannot cd to $GREENLIGHT_DIR"

log "Waiting for greenlight-v3 container (max 5 min)"
for i in $(seq 1 60); do
  docker compose ps --status running 2>/dev/null | grep -q "greenlight-v3" && break
  sleep 5
  [ "$i" -eq 60 ] && die "greenlight-v3 container did not start."
done
sleep 15

log "Creating Greenlight administrator"
if docker compose exec -T greenlight-v3 bundle exec rake "admin:create[$ADMIN_NAME,$ADMIN_EMAIL,$ADMIN_PASSWORD]"; then
  umask 077
  { echo "URL:      https://$HOSTNAME_FQDN"
    echo "Email:    $ADMIN_EMAIL"
    echo "Password: $ADMIN_PASSWORD"; } > "$CRED_FILE"
  log "Credentials saved to $CRED_FILE (root-only)"
else
  warn "Admin creation failed or user exists. Manual: cd $GREENLIGHT_DIR && docker compose exec greenlight-v3 bundle exec rake admin:create"
fi

bbb-conf --check 2>&1 | tail -n 25 || true

echo "=========================================================================="
log "Deployment completed successfully"
log "URL:         https://$HOSTNAME_FQDN"
log "Admin email: $ADMIN_EMAIL"
log "Password:    stored in $CRED_FILE"
echo "=========================================================================="
```


Aanmaken & Activeren van het script:
>
> nano create_BBB+greenlightv3.sh
>
> copy paste de bovenstaande code
>
> ctr X
>
> shift Y
>
>chmod +x ./create_BBB+greenlightv3.sh
>
>sudo ./create_BBB+greenlightv3.sh
>

---

## 4. Handmatige Correctie & Account Provisioning

Tijdens de live implementatie kon het standaardwachtwoord vanwege complexiteitseisen of Bash-escape tekens specifiek worden ingesteld via de volgende handmatige rake-opdracht:

```bash
sudo docker compose -f /root/greenlight-v3/docker-compose.yml exec greenlight-v3 bundle exec rake 'admin:create[admin,aihubpilot@hr.nl,Exxxxxxx!]'
```

**Credentials Resultaat:**
- **Name:** `admin`
- **Email:** `aihubpilot@hr.nl`
- **Password:** `xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx`
- **Role:** `Administrator`

---

## 5. Testomgeving en Gebruik (`TESTROOM001`)

Na inloggen op `https://greenroom.cyber-secure-te.src.surf-hosted.nl`, is een testruimte aangemaakt:
- **Room Name:** `TESTROOM001`
- **Join URL:** `https://greenroom.cyber-secure-te.src.surf-hosted.nl/rooms/yf2-map-0gg-frw/join`
- **Features:** Geverifieerd met actieve audio (speaker brug) en video-integratie.

---

## 6. Beveiliging: Blokkeren van Open Registraties (Sign-ups uitschakelen)

Om te voorkomen dat willekeurige gebruikers accounts aanmaken op de server, kan de registratiemethode worden omgezet naar *Invite Only*.

### Methode 1: Via de Rails Console (Aanbevolen)
Voer het volgendecommando uit in de terminal:
```bash
sudo docker compose -f /root/greenlight-v3/docker-compose.yml exec greenlight-v3 bundle exec rails runner '
  setting = Setting.find_by(name: "RegistrationMethod")
  site_setting = SiteSetting.find_by(setting: setting)
  site_setting.update!(value: "invite")
'
```

### Methode 2: Via het Admin Panel
1. Log in op de Greenlight v3 interface met het administratoraccount (`admin`).
2. Klik rechtsboven op je profielmenu en selecteer **Organization**.
3. Navigeer naar **Site Settings**.
4. Wijzig de **Registration Method** in **Invite Only**.
5. Sla de wijzigingen op.
