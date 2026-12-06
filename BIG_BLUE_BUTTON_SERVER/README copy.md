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
6. [BBB en Greenlight installeren](#bbb-en-greenlight-installeren)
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
2. Maak een **nieuwe, dedicated Ubuntu 24.04 LTS VM** aan. Kies geen bestaande applicatiecatalogusimage en geen desktopimage.
3. Kies ten minste de capaciteit uit de tabel hierboven. Kies bij voorkeur dedicated/compute-georiënteerde CPU-capaciteit wanneer die optie beschikbaar is.
4. Koppel een persistent data volume als opnames langdurig bewaard worden. Noteer het device en stel in SRC in dat het volume bij een herstart behouden blijft.
5. Ken een publiek IPv4-adres toe of leg de SRC-NAT/public-IP-koppeling vast. Een willekeurige SSH-bastion of alleen private toegang is onvoldoende voor externe deelnemers zonder aanvullende publieke ingress/TURN-architectuur.
6. Voeg uitsluitend de publieke SSH-sleutels van beheerders toe. Schakel wachtwoord-login niet in om de eerste toegang makkelijk te maken.
7. Maak of koppel een SRC security group/firewallprofiel met de regels uit de volgende sectie. Beperk SSH tot de beheer-IP-ranges van de organisatie of VPN.
8. Leg vast wie VM-eigenaar, DNS-eigenaar, security-contact en backup-eigenaar is. Dit voorkomt dat certificaatvernieuwing, updates of incidentrespons blijven liggen.

> De benaming en locatie van security groups verschilt per SRC-workspace en catalogusitem. Pas de regels toe in de SRC-netwerklaag **én** op de VM. Alleen UFW op de VM is niet genoeg wanneer de cloudfirewall UDP blokkeert.

---

## DNS, firewall en netwerk

### DNS

Maak vóór de installatie:

```text
bbb.example.org.   A      <publiek-IPv4-van-de-SRC-VM>
```

Voeg alleen een AAAA-record toe als de VM daadwerkelijk publiek via IPv6 bereikbaar is. Controleer vanaf een extern netwerk (niet alleen vanaf de VM):

```bash
dig +short A bbb.example.org
curl -4 https://ifconfig.me
```

Het A-record en het publieke adres moeten overeenkomen. Verlaag desgewenst de DNS-TTL vóór een migratie, maar wijzig het record niet tijdens de installatie.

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
apt update && apt -y full-upgrade
reboot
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

## BBB en Greenlight installeren

1. Kies een definitief FQDN, bijvoorbeeld `bbb.example.org`. Een naamswijziging achteraf betekent certificaat- en configuratiewerk.
2. Controleer DNS en poorten 80/443 van buitenaf.
3. Download eerst het **versiegebonden** officiële script, inspecteer desgewenst de inhoud, en voer het daarna uit. Installeer geen los Docker Compose-project naast BBB.

Zonder apart opnamevolume:

```bash
FQDN='bbb.example.org'
LE_EMAIL='servicebeheer@example.org'

curl -fL https://raw.githubusercontent.com/bigbluebutton/bbb-install/v4.0.x-release/bbb-install.sh \
  -o bbb-install.sh
less bbb-install.sh
sudo bash bbb-install.sh -v noble-400 -s "$FQDN" -e "$LE_EMAIL" -g
```

Met een vooraf gemount persistent volume:

```bash
sudo bash bbb-install.sh -v noble-400 -s "$FQDN" -e "$LE_EMAIL" -g -m /mnt/bbb
```

Gebruik `-g` om Greenlight v3 mee te installeren. Laat de standaard UFW-configuratie van het script actief; gebruik `-W` alleen wanneer een aantoonbaar gelijkwaardige, beheerde hostfirewall al aanwezig is. De verouderde optie `-w` is niet nodig.

Het script kan een paar minuten duren. Onderbreek het niet en voer niet tegelijkertijd eigen Nginx-, Apache-, Docker- of Certbot-commando's uit.

### Installatie verifiëren

```bash
sudo bbb-conf --check
sudo bbb-conf --status
sudo ufw status verbose
sudo docker ps --format 'table {{.Names}}\t{{.Status}}'
sudo ss -lun | grep -E ':(3478|16384|32768)'
```

`bbb-conf --check` moet het FQDN als server URL tonen en eventuele waarschuwingen moeten zijn begrepen voordat gebruikers toegang krijgen. Controleer ook dat `https://bbb.example.org` een geldig certificaat biedt.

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

1. Maak een projectmap met passende leden- en schrijfrechten.
2. Maak een dedicated WebDAV/app-wachtwoord of serviceaccount als het lokale beleid dat toestaat; gebruik geen persoonlijk hoofdwachtwoord.
3. Installeer en configureer `rclone` op de VM met een configuratiebestand dat alleen door bevoegde processen leesbaar is (bijvoorbeeld `root:bigbluebutton`, modus `640`).
4. Test met een niet-gevoelige proefmap via `rclone lsd` en `rclone copy --dry-run`.
5. Richt daarna een gecontroleerde, gelogde exporttaak in die pas start nadat BBB de opname heeft gepubliceerd. Verwijder lokale opnames pas nadat integriteit en herstelbaarheid van de externe kopie zijn geverifieerd.

Neem geen WebDAV-geheimen op in shellcommando's, Docker Compose-bestanden of deze repository. Automatiseer verwijdering alleen als de bewaartermijn, back-upstatus en herstelprocedure expliciet zijn goedgekeurd.

---

## Probleemoplossing

| Symptoom | Controleer eerst | Veilige volgende stap |
|---|---|---|
| Let's Encrypt faalt | A-record, publiek IP, TCP 80, geen proces op 80/443 | Corrigeer DNS/firewall; herhaal daarna de officiële installatieopdracht |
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
