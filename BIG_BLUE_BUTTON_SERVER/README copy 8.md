# BigBlueButton + Greenlight op een SURF Research Cloud Ubuntu-VM

Deze handleiding beschrijft een herhaalbare, productiegerichte installatie van **BigBlueButton (BBB) 4.0** met **Greenlight v3** op een **dedicated Ubuntu 24.04 LTS-VM** in SURF Research Cloud (SRC). Greenlight is de webportal waarin gebruikers accounts, kamers en opnames beheren; BBB verzorgt de videoconferenties.

> **Belangrijk:** installeer BBB op een schone, uitsluitend voor BBB bestemde VM. Gebruik geen catalogusimage waarop al Langflow, Apache, een reverse proxy of andere containers/webapplicaties draaien. Die kunnen poort 80 of 443 bezetten en maken de installatie en WebRTC minder betrouwbaar.
>
> Deze README vervangt de eerdere, omgevingsspecifieke instructies. Er staan bewust **geen IP-adressen, e-mailadressen, gebruikersnamen, URL's of wachtwoorden** in. Bewaar dergelijke gegevens in de eigen wachtwoordkluis en niet in Git.

## Inhoud

1. [Doelarchitectuur](#doelarchitectuur)
2. [Benodigdheden en capaciteit](#benodigdheden-en-capaciteit)
3. [SURF Research Cloud voorbereiden](#surf-research-cloud-voorbereiden)
4. [DNS, firewall en netwerk](#dns-firewall-en-netwerk)
5. [VM voorbereiden](#vm-voorbereiden)
6. [Automatisch installatiescript](#3-automatisch-installatiescript-create_bbbgreenlightv3rclonesh)
7. [Eerste configuratie](#eerste-configuratie)
8. [Functionele acceptatietest](#functionele-acceptatietest)
9. [Beheer, updates en herstel](#beheer-updates-en-herstel)
10. [Opnames en SURF Research Drive](#opnames-en-surf-research-drive)
11. [Probleemoplossing](#probleemoplossing)
12. [Versiebeleid en bronverwijzingen](#versiebeleid-en-bronverwijzingen)

---

## Doelarchitectuur

```text
Gebruiker/browser
  └─ HTTPS 443 ───────────────┐
  └─ WebRTC media (UDP) ──────┼─> SRC firewall / public IP / NAT ─> Ubuntu 24.04 VM
                              │                                  ├─ Nginx + Greenlight v3
                              │                                  ├─ BigBlueButton 4.0
                              │                                  ├─ coturn (3478 TCP/UDP)
                              │                                  └─ media UDP 16384–32768
Publieke DNS: bbb.<domein> ──┘
```

De VM heeft een publiek bereikbaar IPv4-adres en een vast FQDN, bijvoorbeeld `bbb.example.org`. Het FQDN wijst met een DNS A-record naar het publieke IPv4-adres. Het installatiescript vraagt een Let's Encrypt-certificaat aan; daarom moeten DNS, TCP 80 en TCP 443 **vóór** de installatie werken.

BBB gebruikt WebRTC. Een pagina die via HTTPS opent bewijst dus niet dat audio/video werkt: de UDP-media- en TURN-poorten moeten ook door de SRC-netwerklaag en de VM-firewall worden toegelaten.

---

## Benodigdheden en capaciteit

Gebruik voor productie minimaal de actuele BBB-aanbeveling:

| Onderdeel | Minimum / advies |
|---|---|
| Besturingssysteem | Schone **Ubuntu Server 24.04 LTS**, 64-bit (x86_64), kernel 6.x |
| CPU | 8 dedicated vCPU's, goede single-core performance |
| Geheugen | 16 GB RAM of meer, met swap ingeschakeld |
| Opslag | 500 GB vrije snelle opslag mét opnames; circa 50 GB alleen wanneer opnemen serverbreed uit staat |
| Netwerk | Publiek IPv4; IPv6 waar SRC dit aanbiedt; symmetrisch minimaal 250 Mbit/s |
| Domein | Beheerd FQDN met toegang om A/AAAA-records te maken |
| Toegang | SRC-projectlidmaatschap, SSH-sleutel en rechten om VM, security group en volume te beheren |
| E-mail | Functioneel adres voor Let's Encrypt-meldingen |

Capaciteit hangt sterk af van webcams, gedeeld scherm, dial-in, opnames en gelijktijdige kamers. Begin met één VM voor beperkt gebruik en voer een representatieve bijeenkomsttest uit vóór ingebruikname. Schaal voor veel gelijktijdige bijeenkomsten niet blind verticaal; BBB vraagt dan om een expliciet schaalontwerp.

---

## SURF Research Cloud voorbereiden

1. Open in SRC de collaboration/projectomgeving die eigenaar van de dienst wordt.
2. Open **Development** → **Catalog items** en gebruik het catalog item

>**`TINY-24.04-BBB-4.0`**

Dit is het goedgekeurde BBB-specifieke catalog item; gebruik niet het eerdere Flowise-, Langflow- of Traefik-catalog item.
3. Maak vanuit **`TINY-24.04-BBB-4.0`** een **nieuwe, dedicated Ubuntu 24.04 LTS VM** aan. Kies geen bestaande applicatiecatalogusimage en geen desktopimage.
4. Kies de grootte **8 Core – 64 GB RAM**. Dit voldoet ruim aan de BBB-minimumvereisten; kies geen kleiner profiel voor productie.
5. Laat **Docker Environment** in het catalog item niet selecteren. De officiële BBB-installer installeert zelf de benodigde Docker-componenten; Flowise of Traefik mag niet worden meegeleverd.
6. Koppel een persistent data volume als opnames langdurig bewaard worden. Noteer het device en stel in SRC in dat het volume bij een herstart behouden blijft.
7. Ken een publiek IPv4-adres toe of leg de SRC-NAT/public-IP-koppeling vast. Een willekeurige SSH-bastion of alleen private toegang is onvoldoende voor externe deelnemers zonder aanvullende publieke ingress/TURN-architectuur.
8. Voeg uitsluitend de publieke SSH-sleutels van beheerders toe. Schakel wachtwoord-login niet in om de eerste toegang makkelijk te maken.
9. Maak of koppel een SRC security group/firewallprofiel met de regels uit de volgende sectie. Beperk SSH tot de beheer-IP-ranges van de organisatie of VPN.
10. Leg vast wie VM-eigenaar, DNS-eigenaar, security-contact en backup-eigenaar is. Dit voorkomt dat certificaatvernieuwing, updates of incidentrespons blijven liggen.

> **Verplichte cataloguskeuze:** gebruik alleen **`TINY-24.04-BBB-4.0`**. De catalogusomschrijving bevestigt Ubuntu 24.04 en een BBB-dedicated VM zonder Flowise, Traefik, Apache of andere reverse proxy. Controleer na het aanmaken alsnog op de VM dat `cat /etc/os-release` `VERSION_ID="24.04"` meldt en dat poort 80 en 443 nog niet in gebruik zijn.

> De benaming en locatie van security groups verschilt per SRC-workspace en catalogusitem. Pas de regels toe in de SRC-netwerklaag **én** op de VM. Alleen UFW op de VM is niet genoeg wanneer de cloudfirewall UDP blokkeert.

---

## DNS, firewall en netwerk

### DNS: maak eerst de workspace, daarna de domeinnaam

Een BBB-server heeft een vaste, publieke domeinnaam nodig. Die naam wordt niet automatisch door het installatiescript of door de catalogus gemaakt: hij is afhankelijk van de **nieuwe SRC-workspace** die u vanuit het catalog item aanmaakt.

**Voorbeeld uit deze implementatie:**

- Bestaande SRC Collaboration Organisation (CO): `src-happy-frien.src.surf-hosted.nl`
- Nieuwe SRC-workspace voor de BBB-server: `bbbrclone`
- Gewenste BBB-domeinnaam (FQDN): `bbbrclone.src-happy-frien.src.surf-hosted.nl`
- Publiek IPv4-adres dat SRC aan de nieuwe workspace/VM toekent: `<publiek-IPv4-van-bbbrclone>`

Maak, nadat de workspace **`bbbrclone`** is aangemaakt en een publiek IPv4-adres heeft, in de DNS-zone van de bestaande CO een DNS **A-record**:

| DNS-veld | Waarde in dit voorbeeld |
|---|---|
| Naam / Host | `bbbrclone` |
| Type | `A` |
| Waarde / Target / Points to | `<publiek-IPv4-van-bbbrclone>` |
| Volledige naam | `bbbrclone.src-happy-frien.src.surf-hosted.nl` |

Het resultaat moet zijn:

```text
bbbrclone.src-happy-frien.src.surf-hosted.nl  →  <publiek-IPv4-van-bbbrclone>
```

Vervang voor een andere workspace alleen de naam en het IP-adres. Bijvoorbeeld: een workspace `bbbproject1` binnen dezelfde CO krijgt het FQDN `bbbproject1.src-happy-frien.src.surf-hosted.nl` en een A-record naar het publieke IP-adres van die nieuwe VM.

Dit is essentieel omdat:

- deelnemers de BBB-server via deze HTTPS-URL openen;
- browsers zonder geldig HTTPS-certificaat geen microfoon- of cameratoegang geven;
- Let's Encrypt de naam controleert voordat het een certificaat afgeeft; en
- het installatiescript stopt als de naam naar een ander publiek IP-adres wijst dan de VM.

#### Controle vóór het script wordt uitgevoerd

Controleer vanaf uw eigen Windows-computer eerst of DNS naar het publieke IP-adres van de nieuwe workspace verwijst:

```powershell
nslookup bbbrclone.src-happy-frien.src.surf-hosted.nl
```

Het resultaat moet het publieke IPv4-adres van de nieuwe VM tonen. Controleer vervolgens op de Ubuntu-VM zelf:

```bash
dig +short A bbbrclone.src-happy-frien.src.surf-hosted.nl
curl -4 https://ifconfig.me
```

De twee uitvoerwaarden moeten exact hetzelfde publieke IPv4-adres zijn. Pas wanneer dit klopt, mogen de Data Scientist en het installatiescript verdergaan.

#### Voorbeeld: geslaagde DNS- en public-IP-controle

Voor een workspace `bbbtestrfvdw` met het publieke SRC-adres `145.38.187.67` ziet de controle er als volgt uit.

1. Controleer eerst op uw eigen Windows-computer in PowerShell:

   ```powershell
   nslookup bbbtestrfvdw.src-happy-frien.src.surf-hosted.nl
   ```

   In de uitvoer moet de naam naar het publieke VM-adres verwijzen:

   ```text
   Name:    bbbtestrfvdw.src-happy-frien.src.surf-hosted.nl
   Address: 145.38.187.67
   ```

   De regel `Server: UnKnown` bij uw lokale DNS-resolver is niet relevant, zolang het antwoord onder **Non-authoritative answer** het juiste IP-adres toont.

2. Meld daarna via SSH aan op diezelfde nieuwe Ubuntu 24.04-VM, word `root` met `sudo -i`, en voer beide regels in één keer uit:

   ```bash
   dig +short A bbbtestrfvdw.src-happy-frien.src.surf-hosted.nl
   curl -4 https://ifconfig.me
   ```

   De verwachte uitvoer is tweemaal hetzelfde adres:

   ```text
   145.38.187.67
   145.38.187.67
   ```

   `curl` plaatst soms geen lege regel achter het IP-adres; een prompt zoals `145.38.187.67root@bbbtestrfvdw:~#` is daarom normaal en betekent niet dat de controle is mislukt.

3. Wanneer beide controles het publieke IP-adres van de nieuwe VM tonen, zijn DNS en de SRC-public-IP/NAT-koppeling gereed. Ga dan verder met [het automatische installatiescript](#3-automatisch-installatiescript-create_bbbgreenlightv3rclonesh). Wijst één waarde naar een ander adres, stop dan en corrigeer eerst het DNS A-record of de SRC-public-IP-koppeling.

Voeg alleen een AAAA-record toe als de VM daadwerkelijk publiek via IPv6 bereikbaar is. Verlaag desgewenst de DNS-TTL vóór een migratie, maar wijzig het record niet tijdens de installatie.

### Vereiste inkomende regels

| Poort/protocol | Bron | Functie |
|---|---|---|
| 22/TCP | Alleen beheer-VPN of vaste beheer-IP's | SSH-beheer |
| 80/TCP | Internet | Let's Encrypt HTTP-validatie en redirect naar HTTPS |
| 443/TCP | Internet | Greenlight, BBB-webclient en beveiligde WebSocket/WebRTC-signalling |
| 3478/TCP en 3478/UDP | Internet | TURN/STUN (coturn) |
| 16384–32768/UDP | Internet | BBB/WebRTC-mediaverkeer |

Sta daarnaast uitgaand DNS, HTTPS en pakketupdates toe. Open **niet** standaard 3389, 7860, 8080, Docker-poorten, databases of interne BBB-poorten naar het internet. Gebruik geen brede `1-65535` inbound-regel.

### NAT-opmerking

Een SRC-VM kan een privéadres op de NIC hebben en via NAT een publiek adres gebruiken. Dat is toegestaan wanneer het FQDN naar het publieke adres wijst en de firewall de bovenstaande poorten doorstuurt. Het BBB-installatiescript controleert NAT en configureert de relevante public/announced IP-instellingen. Wijzig FreeSWITCH-, Nginx- of WebRTC-configuratie niet handmatig voordat `bbb-conf --check` is beoordeeld.

---

## VM voorbereiden

Meld aan via SSH en vervang de voorbeeldwaarden:

```bash
ssh <beheerder>@<publiek-ip>
sudo -i
```

```bash
apt update && apt -y full-upgrade
reboot
```

### Uitleg: update de nieuwe VM vóór de BBB-installatie

#### 1. `sudo -i` — beheerder (`root`) worden

```bash
sudo -i
```

Dit wisselt van de normale SSH-gebruiker naar de Linux-beheerder `root`. De volgende installatie- en updatecommando's mogen alleen als beheerder worden uitgevoerd. De terminalprompt verandert meestal van `$` naar `#`, bijvoorbeeld:

```text
ubuntu@bbbrclone:~$ sudo -i
root@bbbrclone:~#
```

#### 2. `apt update && apt -y full-upgrade` — Ubuntu bijwerken

```bash
apt update && apt -y full-upgrade
```

Dit doet twee dingen:

1. `apt update` haalt de actuele lijst met beschikbare Ubuntu-pakketten en beveiligingsupdates op.
2. `&&` betekent: voer de update-installatie alleen uit wanneer de vorige stap gelukt is.
3. `apt -y full-upgrade` installeert alle beschikbare systeem- en beveiligingsupdates. De optie `-y` beantwoordt installatievragen automatisch met **yes**.

Hierdoor kan ook een nieuwe Linux-kernel worden geïnstalleerd. Wacht tot de opdracht klaar is en controleer dat er geen foutmelding is.

#### 3. `reboot` — VM opnieuw opstarten

```bash
reboot
```

Hiermee start de SRC-VM opnieuw op zodat een eventuele nieuwe kernel en andere systeemupdates werkelijk actief worden. Uw SSH-verbinding wordt direct gesloten; dat is verwacht gedrag, geen fout.

Wacht na `reboot` enkele minuten tot de VM weer beschikbaar is. Maak dan vanaf uw eigen computer opnieuw verbinding met hetzelfde SSH-commando en herhaal `sudo -i` voordat u verdergaat:

```bash
ssh <beheerder>@<publiek-ip>
sudo -i
```

Log daarna opnieuw in als beheerder en controleer de basisvoorwaarden:

```bash
cat /etc/os-release
uname -m
uname -r
free -h
nproc
df -h /
ip addr
sudo ss -ltnp '( sport = :80 or sport = :443 )'
```

Verwacht Ubuntu 24.04, `x86_64`, kernel 6.x, minimaal 16 GB RAM, 8 CPU's en geen proces dat TCP 80/443 bezet. Stel de UTF-8-locale in indien nodig:

```bash
sudo apt-get install -y language-pack-en
sudo update-locale LANG=en_US.UTF-8
sudo systemctl set-environment LANG=en_US.UTF-8
```

Log hierna uit en opnieuw in. Controleer vervolgens:

```bash
cat /etc/default/locale
sudo systemctl show-environment | grep LANG
```

### Optioneel: persistent opnamevolume

Maak en mount het volume vóór installatie. Controleer altijd eerst de device-naam met `lsblk`; gebruik nooit klakkeloos een device uit een ander project.

```bash
lsblk -f
sudo mkdir -p /mnt/bbb
# Voeg het UUID van het door SRC gekoppelde en geformatteerde volume toe aan /etc/fstab.
sudoedit /etc/fstab
sudo mount -a
df -h /mnt/bbb
```

Pas daarna de BBB-installatie aan met `-m /mnt/bbb`. Het script koppelt dan `/var/bigbluebutton` aan die persistente locatie. Zonder apart volume blijven opnames onder de systeemschijf staan en kunnen zij de VM laten vollopen.

---

## 3. Automatisch Installatiescript (`create_BBB+greenlightv3+rclone.sh`)

Het onderstaande script installeert **BigBlueButton 4.0**, **Greenlight v3** en een veilige **rclone/WebDAV-koppeling met SURF Research Drive**. Daarnaast plaatst het een BBB *post-publish hook*: zodra BBB een opname heeft gepubliceerd, kopieert die hook de gepubliceerde opname naar de gekozen SURF Research Drive-map.

Het script is bewust bedoeld voor een **nieuwe, dedicated Ubuntu 24.04-VM**. Het verwijdert of stopt geen bestaande webservers, containers of processen. Is TCP 80 of 443 al bezet, dan stopt het met een foutmelding. Dat voorkomt dat een bestaande applicatie onbedoeld wordt beschadigd.

> **Vooraf gereedmaken:** volg eerst [SURF Research Cloud voorbereiden](#surf-research-cloud-voorbereiden), [DNS, firewall en netwerk](#dns-firewall-en-netwerk) en [VM voorbereiden](#vm-voorbereiden). In het bijzonder moeten het FQDN, de SRC-firewall en TCP 80/443 al werken. Voor automatische export zijn de exacte SURF Research Drive **WebDAV-URL**, een serviceaccount-/app-wachtwoord en het doelpad nodig. Vraag deze gegevens op via het project- of SURF Research Drive-beheer; raadpleeg geen oude voorbeeldwaarde zoals `https://surf.nl`.

### Verplichte SRC-instellingen vóór u het script uitvoert

> **Stop hier als deze checklist niet volledig is afgerond.** Het script kan de SURF Research Cloud-security group, publieke IP-koppeling, DNS-zone of Research Drive-rechten niet voor u aanmaken. Configureer deze eerst in SRC; pas daarna mag de Data Scientist het script kopiëren of uitvoeren.

De getoonde SRC-security group heeft momenteel de onderstaande uitgangssituatie. De bestaande regels voor TCP 80, 443 en 22 en alle uitgaande TCP/UDP-poorten zijn bruikbaar. De drie gemarkeerde BBB/WebRTC-regels ontbreken echter en moeten worden toegevoegd.

| In screenshot aanwezige regel | Beoordeling voor BBB | Actie vóór installatie |
|---|---|---|
| `80/TCP`, inbound, `0.0.0.0/0` | Vereist voor Let's Encrypt | Behouden |
| `443/TCP`, inbound, `0.0.0.0/0` | Vereist voor Greenlight en BBB HTTPS | Behouden |
| `22/TCP`, inbound, `0.0.0.0/0` | Vereist voor SSH-beheer | Beperk vóór productie tot VPN- of vaste beheer-IP-ranges |
| `1–65535/TCP` en `1–65535/UDP`, outbound | Voldoende voor pakketupdates, Let's Encrypt en rclone/Research Drive | Behouden |
| `3389/TCP`, `7860/TCP`, `8080/TCP`, inbound | Niet nodig voor een dedicated Ubuntu BBB-VM | Verwijder deze publieke regels, tenzij een apart goedgekeurde dienst ze aantoonbaar nodig heeft |

#### Voeg deze regels toe in **Security groups**

Klik in SRC op het groene **+** naast **Security groups** en voeg **drie afzonderlijke inbound-regels** toe:

| From port | To port | IP address(es) | Traffic | Protocol | Waarom vereist |
|---:|---:|---|---|---|---|
| 3478 | 3478 | `0.0.0.0/0` | `in` | `tcp` | TURN/STUN-fallback voor deelnemers achter beperkende firewalls |
| 3478 | 3478 | `0.0.0.0/0` | `in` | `udp` | TURN/STUN en WebRTC-connectiviteit |
| 16384 | 32768 | `0.0.0.0/0` | `in` | `udp` | BBB-media: audio, webcam en scherm delen |

De SRC-cloudfirewall en de door BBB ingestelde VM-firewall moeten beide deze mediaregelingen doorlaten. Een werkende website op poort 443 is **geen** bewijs dat audio/video werkt: zonder UDP 3478 en UDP 16384–32768 mislukken WebRTC-sessies vaak.

#### Vul vóór uitvoering deze gegevens in of verzamel ze

1. **Dedicated SRC-VM:** schone Ubuntu Server 24.04 LTS, met minimaal 8 vCPU, 16 GB RAM en voldoende persistente opslag voor opnames.
2. **Publieke netwerktoegang:** een publiek IPv4-adres of correct ingestelde SRC-NAT-koppeling naar deze VM.
3. **Definitief FQDN:** bijvoorbeeld `bbbrclone.src-happy-frien.src.surf-hosted.nl`. Maak vooraf een DNS **A-record** dat naar het publieke IPv4-adres van deze VM verwijst. Dit wordt tijdens het script gecontroleerd; een mismatch stopt de installatie.
4. **Let's Encrypt-e-mail:** een functioneel adres voor certificaatmeldingen.
5. **SURF Research Drive:** maak in de Research Drive-interface eerst afzonderlijke **WebDAV credentials** aan (gebruikersnaam en wachtwoord). Dit zijn niet automatisch dezelfde gegevens als de normale SURF/HR-aanmelding. Voor de HR Research Drive-omgeving is de WebDAV-URL `https://hr.data.surf.nl/remote.php/webdav/`; `https://my-researchdrive.surf.nl/remote.php/webdav/` is slechts een voorbeeld uit algemene rclone-documentatie. Verzamel daarnaast het exacte doelpad. Gebruik een account met uitsluitend de noodzakelijke rechten op de doelmap en sla de waarden op in de projectwachtwoordkluis. Gebruik **niet** een browserdeel-link zoals `https://hr.data.surf.nl/s/...`; die werkt niet als WebDAV-endpoint voor rclone.
6. **Optioneel opnamevolume:** als opnames niet op de systeemschijf mogen staan, koppel, formatteer en mount het SRC-volume vooraf, bijvoorbeeld op `/mnt/bbb`. De mount moet actief zijn voordat het script start.
7. **Geen concurrerende webdienst:** TCP 80 en TCP 443 mogen op de VM niet door Apache, Nginx, Langflow, een reverse proxy of een andere container worden gebruikt.

### Het script

```bash
#!/usr/bin/env bash
# ==============================================================================
# Script name: create_BBB+greenlightv3+rclone.sh
# Purpose: Install BigBlueButton 4.0 + Greenlight v3 on a clean Ubuntu 24.04 VM
#          and export published recordings to SURF Research Drive through rclone.
# Usage:   sudo ./create_BBB+greenlightv3+rclone.sh
# ==============================================================================

set -Eeuo pipefail

BBB_VERSION='noble-400'
BBB_INSTALL_BRANCH='v4.0.x-release'
INSTALLER='/root/bbb-install.sh'
RCLONE_CONFIG='/etc/rclone/rclone.conf'
RCLONE_REMOTE_FILE='/etc/bigbluebutton/rclone-recordings-remote'
POST_PUBLISH_DIR='/usr/local/bigbluebutton/core/scripts/post_publish'
POST_PUBLISH_SCRIPT="$POST_PUBLISH_DIR/post_publish_rclone.rb"

log()  { printf '[+] %s\n' "$*"; }
die()  { printf '[-] %s\n' "$*" >&2; exit 1; }
trap 'die "Installation stopped at line $LINENO. Review the message above; do not rerun until it is resolved."' ERR

[ "${EUID}" -eq 0 ] || die 'Run this script as root: sudo ./create_BBB+greenlightv3+rclone.sh'
. /etc/os-release
[ "${ID:-}" = 'ubuntu' ] && [ "${VERSION_ID:-}" = '24.04' ] || \
  die "Ubuntu 24.04 is required (found ${PRETTY_NAME:-unknown})."
[ "$(uname -m)" = 'x86_64' ] || die 'A 64-bit x86_64 VM is required.'

# BBB hostnames can exceed Nginx's default server-name hash size. Create this
# before the official installer starts Nginx, so the ACME HTTP-01 challenge works.
install -d -m 0755 /etc/nginx/conf.d
cat > /etc/nginx/conf.d/99-bbb-server-names.conf <<'EOF'
server_names_hash_bucket_size 128;
server_names_hash_max_size 1024;
EOF

# Read deployment values from a root-only .env file stored beside this script.
# This intentionally avoids secret values in shell history or the script source.
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
ENV_FILE="${BBB_ENV_FILE:-$SCRIPT_DIR/.env}"
[ -f "$ENV_FILE" ] || die "Configuration file not found: $ENV_FILE"
[ "$(stat -c '%U' "$ENV_FILE")" = 'root' ] || die "$ENV_FILE must be owned by root."
[ "$(stat -c '%a' "$ENV_FILE")" = '600' ] || die "$ENV_FILE must have permissions 600 (run: chmod 600 $ENV_FILE)."

set -a
# shellcheck disable=SC1090
. "$ENV_FILE"
set +a

HOSTNAME_FQDN="${BBB_HOSTNAME:-}"
LE_EMAIL="${BBB_LE_EMAIL:-}"
RD_URL="${RD_URL:-}"
RD_USER="${RD_USER:-}"
RD_PASS="${RD_PASS:-}"
RD_TARGET="${RD_TARGET:-}"
RECORDING_PATH="${RECORDING_PATH:-}"

[ -n "$HOSTNAME_FQDN" ] && [ -n "$LE_EMAIL" ] || die 'BBB_HOSTNAME and BBB_LE_EMAIL are required in .env.'
[ -n "$RD_URL" ] && [ -n "$RD_USER" ] && [ -n "$RD_PASS" ] && [ -n "$RD_TARGET" ] || \
  die 'RD_URL, RD_USER, RD_PASS and RD_TARGET are required in .env.'

RECORDING_OPTION=()
if [ -n "$RECORDING_PATH" ]; then
  [ -d "$RECORDING_PATH" ] && mountpoint -q "$RECORDING_PATH" || \
    die "$RECORDING_PATH is not a mounted directory. Mount the SRC data volume first."
  RECORDING_OPTION=(-m "$RECORDING_PATH")
fi

export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y ca-certificates curl dnsutils rclone

DNS_IP="$(dig +short A "$HOSTNAME_FQDN" | tail -n 1)"
PUBLIC_IP="$(curl --fail --silent --show-error --max-time 15 https://ifconfig.me)"
[ -n "$DNS_IP" ] || die "No A record found for $HOSTNAME_FQDN. Create it and wait for DNS propagation."
[ "$DNS_IP" = "$PUBLIC_IP" ] || die "DNS resolves $HOSTNAME_FQDN to $DNS_IP, but this VM presents $PUBLIC_IP. Correct the SRC public-IP/NAT or DNS configuration."

LISTENERS="$(ss -ltnpH '( sport = :80 or sport = :443 )' || true)"
if [ -n "$LISTENERS" ]; then
  # A previous interrupted BBB attempt can already have installed its Nginx site.
  # Stop only that Nginx instance so bbb-install can complete its own setup.
  if printf '%s\n' "$LISTENERS" | grep -q 'nginx' && \
     [ -e /etc/nginx/sites-available/bigbluebutton ]; then
    log 'Detected Nginx from an earlier incomplete BBB installation; stopping it before retrying.'
    systemctl stop nginx
  else
    die "TCP 80 or 443 is already in use. Use a clean dedicated VM. Current listeners:\n$LISTENERS"
  fi
fi

log 'Downloading the official, version-pinned BBB installer.'
curl --fail --location --silent --show-error \
  "https://raw.githubusercontent.com/bigbluebutton/bbb-install/$BBB_INSTALL_BRANCH/bbb-install.sh" \
  -o "$INSTALLER"
chmod 700 "$INSTALLER"

log 'Installing BigBlueButton and Greenlight. The installer configures UFW; do not use -W.'
bash "$INSTALLER" -v "$BBB_VERSION" -s "$HOSTNAME_FQDN" -e "$LE_EMAIL" -g "${RECORDING_OPTION[@]}"

systemctl is-active --quiet nginx || die 'Nginx is not active after installation.'
# Store the rclone secret only in a root-owned configuration file. rclone obscures
# the password; this is not encryption, therefore filesystem permissions remain vital.
install -d -m 0750 -o root -g bigbluebutton /etc/rclone
OBSCURED_RD_PASS="$(rclone obscure "$RD_PASS")"
umask 027
cat > "$RCLONE_CONFIG" <<EOF
[research-drive]
type = webdav
url = $RD_URL
vendor = nextcloud
user = $RD_USER
pass = $OBSCURED_RD_PASS
EOF
chown root:bigbluebutton "$RCLONE_CONFIG"
chmod 0640 "$RCLONE_CONFIG"

# This file contains no credential. A separate file prevents a remote path with
# spaces from being interpolated into the Ruby hook source.
install -d -m 0750 -o root -g bigbluebutton /etc/bigbluebutton
printf 'research-drive:%s\n' "${RD_TARGET#/}" > "$RCLONE_REMOTE_FILE"
chown root:bigbluebutton "$RCLONE_REMOTE_FILE"
chmod 0640 "$RCLONE_REMOTE_FILE"

log 'Testing the SURF Research Drive connection as the BBB service account.'
sudo -u bigbluebutton rclone lsd "research-drive:${RD_TARGET#/}" --config "$RCLONE_CONFIG" >/dev/null

install -d -m 0755 "$POST_PUBLISH_DIR"
cat > "$POST_PUBLISH_SCRIPT" <<'RUBY'
#!/usr/bin/ruby
# Copies each published BBB recording to the configured SURF Research Drive path.
require 'optimist'
require File.expand_path('../../../lib/recordandplayback', __FILE__)

opts = Optimist::options do
  opt :meeting_id, 'Meeting id to archive', type: String
  opt :format, 'Playback format name', type: String
end
meeting_id = opts[:meeting_id]
format = opts[:format]
abort 'Missing meeting id or playback format' if meeting_id.to_s.empty? || format.to_s.empty?
abort 'Unsafe recording path' unless meeting_id.match?(/\A[[:alnum:]_.-]+\z/) && format.match?(/\A[[:alnum:]_.-]+\z/)

logger = Logger.new('/var/log/bigbluebutton/rclone-post-publish.log', 'weekly')
logger.level = Logger::INFO
BigBlueButton.logger = logger
published_dir = File.join('/var/bigbluebutton/published', format, meeting_id)
remote_base = File.read('/etc/bigbluebutton/rclone-recordings-remote', encoding: 'UTF-8').strip
abort 'No rclone remote destination configured' if remote_base.empty?

unless File.directory?(published_dir)
  logger.warn("Published directory not found: #{published_dir}")
  exit 1
end

remote_dir = "#{remote_base}/#{format}/#{meeting_id}"
logger.info("Copying #{published_dir} to #{remote_dir}")
success = system('rclone', 'copy', published_dir, remote_dir,
                 '--config', '/etc/rclone/rclone.conf',
                 '--transfers', '4', '--checkers', '8', '--retries', '3',
                 '--log-file', '/var/log/bigbluebutton/rclone-copy.log',
                 '--log-level', 'INFO')
logger.info("SURF Research Drive copy completed for #{meeting_id}") if success
logger.error("SURF Research Drive copy failed for #{meeting_id}") unless success
exit(success ? 0 : 1)
RUBY
chown root:bigbluebutton "$POST_PUBLISH_SCRIPT"
chmod 0750 "$POST_PUBLISH_SCRIPT"
touch /var/log/bigbluebutton/rclone-post-publish.log /var/log/bigbluebutton/rclone-copy.log
chown bigbluebutton:bigbluebutton /var/log/bigbluebutton/rclone-post-publish.log /var/log/bigbluebutton/rclone-copy.log
chmod 0640 /var/log/bigbluebutton/rclone-post-publish.log /var/log/bigbluebutton/rclone-copy.log

log 'Validating the BBB installation.'
bbb-conf --check
bbb-conf --status
log "Installation complete. Open https://$HOSTNAME_FQDN and create the Greenlight administrator as described below."
log 'Run a short recorded meeting to verify the post-publish copy before relying on the export.'
```

### Aanmaken en activeren van het script

Gebruik een gewone beheerder met sudo-rechten. Voer de stappen via SSH uit op de SRC-VM:

```bash
mkdir -p ~/bbb-install
cd ~/bbb-install
nano create_BBB+greenlightv3+rclone.sh
```

1. Kopieer de **volledige** scriptcode hierboven naar Nano.
2. Sla op met `Ctrl+O`, druk op `Enter`, en sluit Nano met `Ctrl+X`.
3. Maak daarna in **dezelfde map** een geheim `.env`-bestand. Dit bevat uw implementatiegegevens en wordt niet gecommit naar Git:

   ```bash
   nano .env
   ```

4. Voeg het onderstaande voorbeeld toe, vervang uitsluitend `VUL_HIER_IN` door de eigen waarden en laat `RECORDING_PATH` leeg wanneer geen apart SRC-opnamevolume is gemount:

   ```bash
   BBB_HOSTNAME='bbbtestrfvdw.src-happy-frien.src.surf-hosted.nl'
   BBB_LE_EMAIL='aihubpilot@hr.nl'

   # Password-protected publieke Research Drive-deel-link:
   RD_URL='https://hr.data.surf.nl/public.php/webdav/'
   RD_USER='MR7Qw6nPRDbepKF'
   RD_PASS='VUL_HIER_HET_DEEL_LINK_WACHTWOORD_IN'
   RD_TARGET='.'

   # Leeg laten zonder vooraf gemount SRC-opnamevolume.
   RECORDING_PATH=''
   ```

   Sla op met `Ctrl+O`, druk op `Enter`, en sluit Nano met `Ctrl+X`.

5. Beveilig het configuratiebestand en controleer eerst de Bash-syntaxis. De syntaxcontrole geeft bij succes geen uitvoer:

   ```bash
   chown root:root .env
   chmod 600 .env
   bash -n create_BBB+greenlightv3+rclone.sh
   ```

6. Maak het script uitvoerbaar en voer het uit:

   ```bash
   chmod 700 create_BBB+greenlightv3+rclone.sh
   sudo ./create_BBB+greenlightv3+rclone.sh
   ```

Het script leest de waarden vervolgens uit `.env`; er verschijnen geen interactieve vragen en het WebDAV-wachtwoord komt niet in de shellhistorie of de scriptbron terecht. Start het script nooit met `source .env` en commit `.env` nooit naar Git.

### De rclone/Research Drive-waarden in `.env`

Het script configureert rclone automatisch; u hoeft **niet** vooraf `rclone config` uit te voeren en u hoeft Research Drive **niet** via `rclone mount` te koppelen. BBB verwerkt opnames op de lokale VM-schijf en de post-publish hook gebruikt vervolgens `rclone copy` om alleen volledig gepubliceerde opnames te exporteren. Dit is betrouwbaarder dan een WebDAV-mount gebruiken als actieve BBB-opslag.

Maak vóór uitvoering in de Research Drive-webinterface afzonderlijke **WebDAV credentials**. Gebruik niet uw normale Research Drive-wachtwoord als de interface aparte WebDAV-gegevens aanbiedt. Een browser-share-link, bijvoorbeeld `https://hr.data.surf.nl/s/<deelcode>`, is uitsluitend voor browsers en mag niet bij een scriptprompt worden ingevuld.

| `.env`-variabele | Waarde voor deze HR Research Drive-omgeving |
|---|---|
| `RD_URL` | `https://hr.data.surf.nl/remote.php/webdav/` |
| `RD_USER` | De bij Research Drive aangemaakte **WebDAV-gebruikersnaam** |
| `RD_PASS` | Het bijbehorende **WebDAV-wachtwoord** |
| `RD_TARGET` | Het pad vanaf de Research Drive-root, bijvoorbeeld `EXPERTISE_TEAM_USE_CASE_CODE_2026 (Projectfolder)/BBBV04_RECORDINGS` |
| `RECORDING_PATH` | Leeg (`''`), tenzij u vooraf een apart SRC-volume hebt gemount, bijvoorbeeld op `/mnt/bbb` |

#### Alternatief voorbeeld: password-protected publieke deel-link

Gebruik bij voorkeur afzonderlijke WebDAV credentials met schrijfrechten. Wanneer het project echter expliciet een **password-protected publieke deel-link** gebruikt, configureert u de link eerst in Research Drive met een schrijfrecht zoals **Upload and edit / Can edit**. Een link met alleen **View only** kan geen BBB-opnames ontvangen.

Voor een deel-link in de vorm `https://hr.data.surf.nl/s/MR7Qw6nPRDbepKF` gebruikt u bij het script de volgende waarden. Vul nooit de browserlink zelf in bij de WebDAV-URL.

| `.env`-variabele | Voorbeeldwaarde voor een publieke deel-link |
|---|---|
| `BBB_HOSTNAME` | `bbbtestrfvdw.src-happy-frien.src.surf-hosted.nl` |
| `BBB_LE_EMAIL` | Het functionele beheeradres, bijvoorbeeld `aihubpilot@hr.nl` |
| `RD_URL` | `https://hr.data.surf.nl/public.php/webdav/` |
| `RD_USER` | `MR7Qw6nPRDbepKF` — het token, dus het deel na `/s/` in de deel-link |
| `RD_PASS` | Het wachtwoord dat op deze **deel-link** is ingesteld |
| `RD_TARGET` | `.` — de root van de gedeelde map; voer geen bovenliggende Research Drive-paden in |
| `RECORDING_PATH` | Leeg (`''`), tenzij een apart SRC-volume vooraf is gemount |

Bij dit voorbeeld is de gedeelde rootmap al `BBBV04_RECORDINGS`; de post-publish hook kopieert opnames daarom naar `BBBV04_RECORDINGS/<format>/<meeting-id>`. Als de scriptverbindingstest faalt, controleer eerst het deel-token, het deel-linkwachtwoord en dat de deel-link upload-/bewerkrechten heeft. Gebruik daarna zo nodig de voorkeursmethode met afzonderlijke WebDAV credentials en schrijfrechten op de doelmap.

Voor het voorbeeldpad maakt het script automatisch deze rclone remote-configuratie in `/etc/rclone/rclone.conf`:

```ini
[research-drive]
type = webdav
url = https://hr.data.surf.nl/remote.php/webdav/
vendor = nextcloud
user = <uw-WebDAV-gebruikersnaam>
pass = <door-rclone-obscured-WebDAV-wachtwoord>
```

De remote heet in dit script `research-drive`; de naam `RD` in andere rclone-handleidingen is slechts een alternatief label. Beide namen zijn geldig, maar gebruik in de vervolgcommando's uit deze README steeds `research-drive:`. Na installatie wordt iedere gepubliceerde BBB-opname naar het volgende pad gekopieerd:

```text
research-drive:EXPERTISE_TEAM_USE_CASE_CODE_2026 (Projectfolder)/BBBV04_RECORDINGS/<format>/<meeting-id>
```

De configuratie is beperkt tot `root` en de groep `bigbluebutton`; het script test de WebDAV-verbinding voordat de post-publish hook wordt geactiveerd.

### Wat het script configureert

| Onderdeel | Resultaat |
|---|---|
| BBB + Greenlight | Officiële BBB 4.0-installatie met Greenlight v3 via `-g` |
| TLS en firewall | Let's Encrypt via het FQDN en de door het officiële script ingestelde UFW-regels |
| Opnameopslag | Optioneel `-m <mountpoint>` voor een vooraf gekoppeld SRC-volume |
| rclone | WebDAV remote `research-drive`, in `/etc/rclone/rclone.conf` met `root:bigbluebutton` en modus `0640` |
| Automatische export | Uitvoerbare BBB post-publish Ruby hook die iedere gepubliceerde opname naar `<Research-Drive-map>/<format>/<meeting-id>` kopieert |
| Logbestanden | `/var/log/bigbluebutton/rclone-post-publish.log` en `/var/log/bigbluebutton/rclone-copy.log` |

### Eerste validatie van rclone en opname-export

Het script test alleen of de doelmap bereikbaar is. Valideer daarna de complete keten met een korte testopname:

```bash
sudo bbb-conf --check
sudo bbb-conf --status
sudo -u bigbluebutton rclone lsd 'research-drive:<uw-doelpad>' --config /etc/rclone/rclone.conf
sudo tail -n 100 /var/log/bigbluebutton/rclone-post-publish.log
sudo tail -n 100 /var/log/bigbluebutton/rclone-copy.log
```

Start vervolgens een Greenlight-kamer, neem ongeveer één minuut op, beëindig de bijeenkomst en wacht tot BBB de opname heeft gepubliceerd. Controleer zowel de playback in Greenlight als de nieuwe map in SURF Research Drive. Een geslaagde `rclone lsd` bewijst **niet** dat de post-publish hook is uitgevoerd.

#### Voorbeeld van een geslaagde opname-export

De onderstaande screenshot toont het verwachte resultaat in SURF Research Drive nadat BBB een opname heeft gepubliceerd en de post-publish hook `rclone copy` succesvol heeft uitgevoerd.

![SURF Research Drive toont de automatisch geëxporteerde BBB-opname](./images/surf-research-drive-recording-export-success.png)

De mapnaam is het BBB **meeting ID**. Binnen die map staan de gepubliceerde playbackbestanden, waaronder:

- `presentation/` met presentaties, slides en whiteboardgegevens;
- `video/` met webcam-/videogegevens;
- `metadata.xml` met opname- en vergadermetadata;
- `captions.json`, `deskshare.xml`, `layout.xml` en andere playbackbestanden.

Deze bestandsstructuur is het bewijs dat de gehele keten werkt: **BBB-opname → BBB-publicatie → post-publish hook → rclone → SURF Research Drive**. Controleer ook de logregel `SURF Research Drive copy completed for <meeting-id>` in `/var/log/bigbluebutton/rclone-post-publish.log` voordat u lokale opnames volgens het bewaarbeleid verwijdert.

**Belangrijk:** `rclone obscure` maakt een wachtwoord slechts minder leesbaar; het is geen sterke versleuteling. Bescherm daarom de VM, de groep `bigbluebutton`, `/etc/rclone/rclone.conf` en VM-snapshots. Kopieer of commit dit bestand nooit.

---

## Eerste configuratie

### Administrator maken

Maak direct na een succesvolle installatie een eigen administrator aan. Kies een uniek, lang wachtwoord uit de wachtwoordkluis; zet het niet in de shellhistorie, scripts of README.

```bash
sudo docker exec -it greenlight-v3 bundle exec rake admin:create
```

De opdracht vraagt interactief om de gegevens. Log vervolgens in op `https://bbb.example.org` en bewaar de herstelgegevens volgens het organisatiebeleid.

Om een bestaand lokaal account administrator te maken:

```bash
sudo docker exec -it greenlight-v3 \
  bundle exec rake "user:set_admin_role['gebruiker@example.org']"
```

Bij externe OIDC-aanmelding beheert de identity provider accounts en wachtwoorden; reset dan geen OIDC-wachtwoorden in Greenlight.

### Registratie en organisatiebeleid

1. Meld aan als administrator.
2. Open **Organization** → **Site Settings**.
3. Zet de registratiemethode op **Invite Only** wanneer self-service registratie niet is toegestaan.
4. Controleer gast-, kamer- en opnamebeleid voordat de eerste echte bijeenkomst start.
5. Configureer SMTP wanneer uitnodigingen, wachtwoordherstel en systeemmeldingen nodig zijn. Sla SMTP-wachtwoorden op als geheim in de gekozen beheeroplossing, niet in Git.

Gebruik bij voorkeur de Greenlight-interface voor instellingen. Daardoor blijven wijzigingen zichtbaar en kleiner de kans dat een update lokale containerwijzigingen overschrijft.

### SSH en beheer hardenen

- Houd SSH alleen toegankelijk vanaf beheerde netwerken.
- Gebruik SSH-sleutels, geen wachtwoord-login; behoud altijd een tweede beheerder en een console/herstelpad in SRC voordat SSH-configuratie wijzigt.
- Installeer reguliere beveiligingsupdates volgens een onderhoudsvenster en monitor schijfruimte, certificaatstatus en servicegezondheid.
- Geef alleen noodzakelijke beheerders sudo-toegang. Deel het root-account niet.

---

## Functionele acceptatietest

Voer deze test uit vanaf een extern netwerk en met ten minste twee browsers/gebruikers:

1. Open `https://bbb.example.org`; controleer een geldig TLS-certificaat en geen browserwaarschuwing.
2. Meld aan met de beheerder, maak een tijdelijke kamer en nodig een tweede gebruiker uit.
3. Start een bijeenkomst; accepteer microfoon- en cameratoegang.
4. Test tweewegsaudio, webcam, chat, scherm delen en een presentatie.
5. Start een korte opname, beëindig de bijeenkomst, wacht tot de verwerking klaar is en speel de opname terug af.
6. Controleer op de VM:

   ```bash
   sudo bbb-conf --check
   sudo bbb-conf --status
   sudo journalctl -u nginx --since '15 minutes ago' --no-pager
   sudo df -h / /var/bigbluebutton
   ```

7. Test ook vanaf een netwerk buiten de organisatie. Vooral deze stap ontdekt ontbrekende UDP/TURN-regels.

Als audio/video faalt terwijl de website werkt, controleer eerst SRC-security groups, UFW en NAT/public-IP-uitlijning — niet browserinstellingen of willekeurige configuratiebestanden.

---

## Beheer, updates en herstel

### Dagelijkse/wekelijkse controles

```bash
sudo bbb-conf --status
sudo systemctl --failed
sudo df -h
sudo docker ps
sudo ufw status verbose
```

Controleer daarnaast de vervaldatum van het certificaat, mislukte systemd-jobs, opnamewachtrijen en de beschikbare ruimte op het opnamevolume.

### Update binnen dezelfde BBB-versielijn

Plan een onderhoudsvenster, maak backups en herhaal vervolgens dezelfde versiegebonden installatieopdracht met `v4.0.x-release` en `-v noble-400`. Lees vooraf de actuele release notes. Test daarna de volledige acceptatietest opnieuw.

```bash
curl -fL https://raw.githubusercontent.com/bigbluebutton/bbb-install/v4.0.x-release/bbb-install.sh \
  -o bbb-install.sh
sudo bash bbb-install.sh -v noble-400 -s 'bbb.example.org' -e 'servicebeheer@example.org' -g
```

### Backup en herstel

Leg vóór elke wijziging vast:

- VM-/volume-snapshot volgens SRC-beleid;
- Greenlight-data en relevante configuratie;
- DNS-record, firewallregels, FQDN, gebruikte BBB-versie en installatieopdracht;
- testopname en herstelprocedure.

Een snapshot is geen getest herstel. Herstel periodiek naar een aparte test-VM, geef die een ander FQDN en test daar een opname. Publiceer snapshots of exportbestanden nooit naar een publiek toegankelijke locatie.

---

## Opnames en SURF Research Drive

BBB-opnames bevatten potentieel persoonsgegevens, audio/video en gedeelde scherminhoud. Bepaal vooraf bewaartermijnen, toegangsrechten, toestemming/informatie voor deelnemers en de verantwoordelijke volgens het lokale onderzoeks- en privacybeleid.

Voor export naar SURF Research Drive:

1. Maak een projectmap met passende leden- en schrijfrechten, bijvoorbeeld `EXPERTISE_TEAM_USE_CASE_CODE_2026 (Projectfolder)/BBBV04_RECORDINGS`.
2. Maak in Research Drive afzonderlijke **WebDAV credentials**. Voor de HR-omgeving gebruikt rclone de WebDAV-endpoint `https://hr.data.surf.nl/remote.php/webdav/`, niet een browserdeel-link (`https://hr.data.surf.nl/s/...`).
3. Het installatiescript installeert en configureert `rclone` automatisch als een WebDAV-remote met de naam `research-drive`, in een bestand dat alleen bevoegde processen kunnen lezen (`root:bigbluebutton`, modus `640`). Voer daarom niet aanvullend `rclone config` uit voor deze BBB-export.
4. Het script test de doelmap met `rclone lsd` voordat het de exporthook configureert. Test na installatie met een niet-gevoelige BBB-testopname en controleer de logbestanden.
5. De post-publish hook voert `rclone copy` uit nadat BBB een opname heeft gepubliceerd; zij gebruikt geen `rclone mount`. Verwijder lokale opnames pas nadat integriteit en herstelbaarheid van de externe kopie zijn geverifieerd.

Neem geen WebDAV-geheimen op in shellcommando's, Docker Compose-bestanden of deze repository. Automatiseer verwijdering alleen als de bewaartermijn, back-upstatus en herstelprocedure expliciet zijn goedgekeurd.

---

## Probleemoplossing

| Symptoom | Controleer eerst | Veilige volgende stap |
|---|---|---|
| Let's Encrypt faalt | A-record, publiek IP, TCP 80, geen proces op 80/443 | Corrigeer DNS/firewall; herhaal daarna de officiële installatieopdracht |
| Nginx meldt `could not build server_names_hash` | Lange BBB-hostnaam overschrijdt Nginx' standaard hashgrootte | Maak `/etc/nginx/conf.d/99-bbb-server-names.conf` met `server_names_hash_bucket_size 128;` en `server_names_hash_max_size 1024;`, valideer met `nginx -t`, start Nginx opnieuw en herhaal het script |
| Website opent niet | SRC security group, UFW, Nginx status, certificaat | `sudo bbb-conf --status`, `sudo systemctl status nginx --no-pager` |
| Website opent, maar geen audio/video | 3478 TCP/UDP, UDP 16384–32768, NAT/public IP | Test extern netwerk en bekijk `sudo bbb-conf --check` |
| Greenlight werkt niet | Containerstatus en logs | `sudo docker ps`; daarna `sudo docker logs --tail 100 greenlight-v3` |
| Opname ontbreekt | Vrije opslag, verwerking, opnamebeleid | `sudo df -h`; controleer BBB-status en publicatielogging |
| Server is instabiel | RAM, CPU, disk I/O en gelijktijdige gebruikers | Verminder belasting of schaal na een capaciteitsmeting |

Vermijd `pkill -9`, het verwijderen van Nginx-sites, het uitschakelen van firewalls en niet-gedocumenteerde wijzigingen aan FreeSWITCH/WebRTC-configuratie als eerste reactie. Verzamel eerst status en logs; zulke acties kunnen een werkende installatie beschadigen of de oorzaak verbergen.

---

## Versiebeleid en bronverwijzingen

- Deze handleiding gebruikt **BBB 4.0 op Ubuntu 24.04**. Installeer BBB 4.0 niet op Ubuntu 22.04.
- Een bestaande BBB 3.0/Ubuntu 22.04-machine wordt niet door deze procedure in-place naar BBB 4.0 geüpgraded. Maak een nieuwe Ubuntu 24.04-VM, migreer gecontroleerd en wijzig DNS pas na acceptatietest.
- Volg steeds de actuele officiële documentatie, release notes en het versiegebonden `bbb-install.sh`-script. Controleer deze ook vlak vóór een productie-installatie.

Officiële documentatie:

- [BigBlueButton installatie](https://docs.bigbluebutton.org/administration/install/)
- [BigBlueButton firewallconfiguratie](https://docs.bigbluebutton.org/administration/firewall-configuration/)
- [Greenlight v3 installatie](https://docs.bigbluebutton.org/greenlight/v3/install/)
- [bbb-install repository](https://github.com/bigbluebutton/bbb-install)

---

## Implementatiechecklist

- [ ] Dedicated SRC Ubuntu 24.04 VM met voldoende CPU, RAM en persistente opslag
- [ ] Publiek IPv4 en definitief FQDN met correct A-record
- [ ] SRC-firewall én UFW: 22 beperkt, 80/443 TCP, 3478 TCP/UDP, 16384–32768 UDP
- [ ] Geen andere service op poort 80/443
- [ ] BBB 4.0 + Greenlight v3 geïnstalleerd met het versiegebonden script
- [ ] `bbb-conf --check` en `bbb-conf --status` zonder onbegrepen fouten
- [ ] Greenlight-administrator gemaakt; registratiebeleid ingesteld
- [ ] Externe tweegebruikerstest inclusief audio, video, schermdelen en opname geslaagd
- [ ] Back-up-, update-, logging- en privacyverantwoordelijkheid vastgelegd
- [ ] Optionele export naar SURF Research Drive getest zonder geheimen in de repository
