#!/usr/bin/env bash
# Prépare un serveur pour la plateforme : Docker Engine + plugin Compose, vm.max_map_count (SonarQube),
# /etc/docker/daemon.json borné (rotation des logs, cache de build), ports du pare-feu (ufw, firewalld),
# nettoyage Docker quotidien (script devops-platform-prune et timer systemd), reprise des projets Compose
# après un démarrage du serveur (script devops-platform-reprise et unité template systemd), taille du
# journal systemd bornée (drop-in journald.conf.d), alerte d'occupation du disque
# (devops-platform-disque.timer).
# Idempotent : chaque étape contrôle l'état avant d'agir ; une ré-exécution ne modifie rien.
# Autonome (aucun autre fichier du repo requis), exécuté sur le serveur en root. Documentation :
# docs/serveur.md.
#
# Usage : sudo bash host-prereqs.sh [--port-ssh-gitlab <port>] [--sans-https] [--redemarrer-docker]
#                                   [--reprise-projet <projet>]…
set -euo pipefail

# Sorties analysées (ufw, apt, sysctl) en anglais et tri des noms de fichiers en ordre octet
export LC_ALL=C DEBIAN_FRONTEND=noninteractive

readonly ENGINE_MIN=25.0
readonly COMPOSE_MIN=2.24.0
readonly MAX_MAP_COUNT_MIN=524288
# Trié après 99-sysctl.conf (lien vers /etc/sysctl.conf sur Debian/Ubuntu) : appliqué en dernier
readonly SYSCTL_FICHIER=/etc/sysctl.d/99-zz-devops-platform.conf
readonly DAEMON_JSON=/etc/docker/daemon.json
readonly LOG_MAX_SIZE=10m LOG_MAX_FILE=3
readonly CACHE_BUILD_MAX=10GB
# Dépôt officiel Docker (https://docs.docker.com/engine/install/)
readonly DOCKER_CLE=/etc/apt/keyrings/docker.asc
readonly DOCKER_CLE_EMPREINTE=9DC858229FC7DD38854AE2D88D81803C0EBFCD88
readonly DOCKER_SOURCE=/etc/apt/sources.list.d/docker.sources
readonly PAQUETS_DOCKER=(docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin)
readonly PAQUETS_PREREQUIS=(ca-certificates curl gnupg jq)
readonly PRUNE_SCRIPT=/usr/local/sbin/devops-platform-prune
# Hors de /etc/systemd/system : systemctl mask (désactivation par l'opérateur) y pose son lien
readonly PRUNE_UNITE=/usr/local/lib/systemd/system/devops-platform-prune
readonly REPRISE_SCRIPT=/usr/local/sbin/devops-platform-reprise
# Unité template : une instance par projet Compose (devops-platform-reprise@<projet>.service)
readonly REPRISE_UNITE=/usr/local/lib/systemd/system/devops-platform-reprise@.service
readonly PROJET_PLATEFORME=devops-platform
readonly JOURNALD_FICHIER=/etc/systemd/journald.conf.d/50-devops-platform.conf
readonly JOURNAL_MAX=500M
readonly DISQUE_SCRIPT=/usr/local/sbin/devops-platform-disque
readonly DISQUE_UNITE=/usr/local/lib/systemd/system/devops-platform-disque
# URL de ping (secrets) et seuils propres au serveur, écrits par l'opérateur
readonly DISQUE_CONFIG=/etc/devops-platform/disque.env

port_ssh_gitlab=2222
https=1
redemarrer_docker=0
# Projets Compose repris au démarrage : la plateforme, puis ceux de --reprise-projet
reprise_projets=("$PROJET_PLATEFORME")
os_id="" os_codename=""
modifications=0
alertes=()

titre() { echo; echo "==> $*"; }
conforme() { echo "    ✔ $*"; }
modifie() { echo "    ➜ $*"; modifications=$((modifications + 1)); }
alerte() { echo "    ⚠ $*"; alertes+=("$*"); }
erreur() { echo "Erreur : $*" >&2; exit 1; }

aide() {
  cat <<'EOF'
Usage : sudo bash host-prereqs.sh [options]

Prépare le serveur pour la plateforme (idempotent) : Docker Engine et plugin Compose,
vm.max_map_count, /etc/docker/daemon.json, ports du pare-feu (ufw ou firewalld actif),
nettoyage Docker quotidien (devops-platform-prune.timer ; le masquer pour le désactiver),
reprise des projets Compose après un démarrage du serveur (devops-platform-reprise@<projet>.service),
journal systemd limité à 500 Mo (surcharge : /etc/systemd/journald.conf.d/90-*.conf),
alerte d'occupation du disque (devops-platform-disque.timer, configurée par
/etc/devops-platform/disque.env).

Options :
  --port-ssh-gitlab <port>  Port SSH de GitLab publié sur l'hôte (GITLAB_SSH_PORT, défaut : 2222)
  --sans-https              N'ouvre pas 443 (instance en TLS_MODE=none)
  --redemarrer-docker       Autorise le redémarrage de Docker pour appliquer daemon.json même si des
                            conteneurs tournent (ils sont arrêtés puis relancés selon leur politique)
  --reprise-projet <projet> Active aussi la reprise au démarrage d'un autre projet Compose (ex. : le
                            frontal d'hôte) ; répétable. La plateforme (devops-platform) l'est toujours
  -h, --aide                Affiche cette aide
EOF
}

# Vrai si la version $1 est supérieure ou égale à $2
version_ge() { printf '%s\n%s\n' "$2" "$1" | sort -V -C; }

paquet_installe() { [[ "$(dpkg-query -W -f='${Status}' "$1" 2>/dev/null)" == "install ok installed" ]]; }

apt_gere() { [[ "$os_id" == debian || "$os_id" == ubuntu ]]; }

# Remplace $2 par le contenu de $1 (fichier temporaire du même répertoire) s'il diffère.
# Retourne 0 si le fichier a été modifié, 1 sinon (temporaire supprimé).
installer_fichier() { # <temporaire> <destination> <mode>
  if [[ -f "$2" ]] && cmp -s "$1" "$2"; then rm -f "$1"; return 1; fi
  chmod "$3" "$1"
  mv -f "$1" "$2"
}

# Ajoute un projet Compose à reprendre (règle de nommage de Compose ; doublons ignorés)
ajouter_projet() { # <projet>
  [[ "$1" =~ ^[a-z0-9][a-z0-9_-]*$ ]] \
    || erreur "--reprise-projet : nom de projet Compose attendu (minuscules, chiffres, - et _) ($1)"
  local p
  for p in "${reprise_projets[@]}"; do [[ "$p" == "$1" ]] && return 0; done
  reprise_projets+=("$1")
}

lire_options() {
  while (($#)); do
    case "$1" in
      --port-ssh-gitlab)
        (($# >= 2)) || erreur "--port-ssh-gitlab attend un port"
        port_ssh_gitlab="$2"; shift ;;
      --port-ssh-gitlab=*) port_ssh_gitlab="${1#*=}" ;;
      --sans-https) https=0 ;;
      --redemarrer-docker) redemarrer_docker=1 ;;
      --reprise-projet)
        (($# >= 2)) || erreur "--reprise-projet attend un nom de projet Compose"
        ajouter_projet "$2"; shift ;;
      --reprise-projet=*) ajouter_projet "${1#*=}" ;;
      -h | --aide | --help) aide; exit 0 ;;
      *) aide >&2; erreur "option inconnue : $1" ;;
    esac
    shift
  done
  if [[ ! "$port_ssh_gitlab" =~ ^[1-9][0-9]{0,4}$ ]] || ((port_ssh_gitlab > 65535)); then
    erreur "--port-ssh-gitlab : entier de 1 à 65535 attendu ($port_ssh_gitlab)"
  fi
  if ((port_ssh_gitlab == 80 || port_ssh_gitlab == 443)); then
    erreur "--port-ssh-gitlab : 80 et 443 sont réservés à Traefik"
  fi
}

# --- Étape 0 : contrôles -----------------------------------------------------------------------------

controles() {
  titre "Contrôles"
  ((EUID == 0)) || erreur "à exécuter en root : sudo bash $0 $*"
  command -v systemctl >/dev/null || erreur "systemd requis (systemctl introuvable)"
  [[ -r /etc/os-release ]] || erreur "/etc/os-release introuvable : distribution inconnue"
  # shellcheck disable=SC1091 # fichier du système
  os_id="$(. /etc/os-release && echo "${ID:-}")"
  # shellcheck disable=SC1091
  os_codename="$(. /etc/os-release && echo "${VERSION_CODENAME:-}")"
  if apt_gere; then
    [[ -n "$os_codename" ]] || erreur "VERSION_CODENAME absent de /etc/os-release"
    conforme "distribution : $os_id $os_codename (installation gérée par apt)"
  else
    # Dérivés (Mint, Pop!_OS…) et autres familles : leur codename ne correspond pas au dépôt Docker
    if ! command -v dockerd >/dev/null || ! docker compose version >/dev/null 2>&1; then
      erreur "distribution $os_id non gérée : installer Docker Engine et le plugin Compose, puis relancer"
    fi
    command -v jq >/dev/null || erreur "jq requis : l'installer, puis relancer"
    conforme "distribution : $os_id (installation non gérée, Docker déjà présent)"
  fi
}

# --- Étape 1 : Docker Engine et plugin Compose ----------------------------------------------------------

# Installations de Docker incompatibles avec celle du dépôt officiel : refus, procédure dans la doc
provenance_docker() {
  if command -v snap >/dev/null && snap list docker >/dev/null 2>&1; then
    erreur "Docker installé par snap (ignore /etc/docker/daemon.json) : le désinstaller (snap remove docker), puis relancer — voir docs/serveur.md"
  fi
  if apt_gere; then
    local p
    for p in docker.io podman-docker; do
      if paquet_installe "$p"; then
        erreur "paquet $p installé (conflit avec docker-ce du dépôt officiel) : le désinstaller, puis relancer — voir docs/serveur.md"
      fi
    done
  fi
}

prerequis_apt() {
  local manquants=() p
  for p in "${PAQUETS_PREREQUIS[@]}"; do paquet_installe "$p" || manquants+=("$p"); done
  if ((${#manquants[@]})); then
    apt-get -qq update </dev/null
    apt-get -qq install -y "${manquants[@]}" </dev/null >/dev/null
    modifie "paquets installés : ${manquants[*]}"
  else
    conforme "paquets prérequis : ${PAQUETS_PREREQUIS[*]}"
  fi
}

depot_docker() {
  # Source déjà déclarée par ailleurs (ancienne procédure, docker.list) : réutilisée, une seconde
  # déclaration avec une autre clé ferait échouer apt (« Conflicting values set for option Signed-By »)
  local existante
  existante="$(grep -rlsE '^[^#]*download\.docker\.com' /etc/apt/sources.list /etc/apt/sources.list.d/ \
    | grep -vxF "$DOCKER_SOURCE" || true)"
  if [[ -n "$existante" ]]; then
    conforme "dépôt Docker déjà déclaré : $(paste -sd ' ' - <<<"$existante")"
    return
  fi

  local change=0 tmp empreintes
  install -d -m 0755 /etc/apt/keyrings
  tmp="$(mktemp /etc/apt/keyrings/.docker.asc.XXXXXX)"
  curl -fsSL "https://download.docker.com/linux/$os_id/gpg" -o "$tmp" || { rm -f "$tmp"; erreur "téléchargement de la clé du dépôt Docker"; }
  empreintes="$(gpg --show-keys --with-colons "$tmp" 2>/dev/null | awk -F: '$1 == "fpr" { print $10 }')"
  if ! grep -qxF "$DOCKER_CLE_EMPREINTE" <<<"$empreintes"; then
    rm -f "$tmp"; erreur "clé du dépôt Docker inattendue (empreinte attendue : $DOCKER_CLE_EMPREINTE)"
  fi
  if installer_fichier "$tmp" "$DOCKER_CLE" 0644; then change=1; modifie "clé du dépôt Docker : $DOCKER_CLE"; fi

  tmp="$(mktemp /etc/apt/sources.list.d/.docker.sources.XXXXXX)"
  cat >"$tmp" <<EOF
Types: deb
URIs: https://download.docker.com/linux/$os_id
Suites: $os_codename
Components: stable
Architectures: $(dpkg --print-architecture)
Signed-By: $DOCKER_CLE
EOF
  if installer_fichier "$tmp" "$DOCKER_SOURCE" 0644; then change=1; modifie "dépôt Docker : $DOCKER_SOURCE"; fi

  if ((change)); then
    apt-get -qq update </dev/null
  else
    conforme "dépôt Docker : $DOCKER_SOURCE"
  fi
}

paquets_docker_manquants() {
  local p
  for p in "${PAQUETS_DOCKER[@]}"; do paquet_installe "$p" || echo "$p"; done
}

# Version de l'Engine : installée, sinon celle qu'apt installera
version_engine() {
  local v=""
  if command -v dockerd >/dev/null; then
    v="$(dockerd --version)"
  elif apt_gere; then
    v="$(apt-cache policy docker-ce | sed -n 's/^ *Candidate: //p')"
  fi
  # 29.1.2, 5:29.1.2-1~debian.13~trixie, Docker version 29.1.2, build … → 29.1.2
  v="${v#*:}"
  grep -oE '[0-9]+\.[0-9]+(\.[0-9]+)?' <<<"$v" | head -n1 || true
}

installer_docker() {
  local manquants
  mapfile -t manquants < <(paquets_docker_manquants)
  if ((${#manquants[@]})); then
    apt-get -qq install -y "${manquants[@]}" </dev/null >/dev/null
    modifie "paquets Docker installés : ${manquants[*]}"
  else
    conforme "paquets Docker : ${PAQUETS_DOCKER[*]}"
  fi
}

verifier_versions() {
  local engine compose
  engine="$(version_engine)"
  [[ -n "$engine" ]] || erreur "version de Docker Engine illisible"
  version_ge "$engine" "$ENGINE_MIN" \
    || erreur "Docker Engine $engine trop ancien (minimum $ENGINE_MIN) : le mettre à jour (redémarre les conteneurs) — voir docs/serveur.md"
  compose="$(docker compose version --short 2>/dev/null || true)"
  compose="${compose#v}"
  [[ -n "$compose" ]] || erreur "plugin Docker Compose introuvable (docker compose version)"
  version_ge "$compose" "$COMPOSE_MIN" \
    || erreur "Docker Compose $compose trop ancien (minimum $COMPOSE_MIN) — voir docs/serveur.md"
  conforme "versions : Engine $engine (≥ $ENGINE_MIN), Compose $compose (≥ $COMPOSE_MIN)"
}

service_docker() {
  if systemctl is-enabled --quiet docker.service; then
    conforme "service docker activé au démarrage"
  else
    systemctl enable --quiet docker.service
    modifie "service docker activé au démarrage"
  fi
  if systemctl is-active --quiet docker.service; then
    conforme "service docker démarré"
  else
    systemctl start docker.service
    modifie "service docker démarré"
  fi
}

# --- Étape 2 : /etc/docker/daemon.json ------------------------------------------------------------------

# Clés gérées. Cache de build : seuil haut (defaultMaxUsedSpace) depuis l'Engine 28 ; avant,
# defaultKeepStorage (dépréciée depuis, équivalente à defaultReservedSpace).
daemon_json_gere() { # <version engine>
  local recent=false
  version_ge "$1" 28.0 && recent=true
  jq -n --arg size "$LOG_MAX_SIZE" --arg file "$LOG_MAX_FILE" --arg max "$CACHE_BUILD_MAX" --argjson recent "$recent" '{
    "log-driver": "json-file",
    "log-opts": { "max-size": $size, "max-file": $file },
    "builder": { "gc": ({ "enabled": true }
      + (if $recent then { "defaultMaxUsedSpace": $max } else { "defaultKeepStorage": $max } end)) }
  }'
}

daemon_json() {
  local engine gere existant cible tmp sauvegarde
  engine="$(version_engine)"
  [[ -n "$engine" ]] || erreur "version de Docker Engine introuvable (ni installée, ni proposée par apt)"
  version_ge "$engine" "$ENGINE_MIN" \
    || erreur "Docker Engine $engine trop ancien (minimum $ENGINE_MIN) : le mettre à jour (redémarre les conteneurs) — voir docs/serveur.md"
  gere="$(daemon_json_gere "$engine")"

  existant='{}'
  if [[ -s "$DAEMON_JSON" ]]; then
    existant="$(jq -e 'if type == "object" then . else error("objet attendu") end' "$DAEMON_JSON" 2>/dev/null)" \
      || erreur "$DAEMON_JSON n'est pas un objet JSON valide : le corriger, puis relancer"
  fi

  # Fusion : autres clés conservées ; log-opts remplacé en bloc (des options d'un autre pilote de logs
  # empêcheraient dockerd de démarrer) ; une seule clé de seuil du cache de build
  cible="$(jq -S --argjson g "$gere" '
    . * { "log-driver": $g["log-driver"], "builder": $g.builder }
    | .["log-opts"] = $g["log-opts"]
    | if $g.builder.gc.defaultMaxUsedSpace then del(.builder.gc.defaultKeepStorage) else . end
  ' <<<"$existant")"

  # Valeurs de l'opérateur remplacées : signalées
  local chemin avant
  for chemin in '["log-driver"]' '["log-opts"]' '["builder","gc","enabled"]' \
      '["builder","gc","defaultMaxUsedSpace"]' '["builder","gc","defaultKeepStorage"]'; do
    avant="$(jq -c --argjson p "$chemin" 'getpath($p)' <<<"$existant")"
    [[ "$avant" == null || "$avant" == "$(jq -c --argjson p "$chemin" 'getpath($p)' <<<"$cible")" ]] && continue
    alerte "$DAEMON_JSON : $(jq -r 'join(".")' <<<"$chemin") = $avant remplacé"
  done

  if [[ "$(jq -S . <<<"$existant")" == "$cible" && -f "$DAEMON_JSON" ]]; then
    conforme "$DAEMON_JSON : logs json-file ($LOG_MAX_SIZE × $LOG_MAX_FILE), cache de build ≤ $CACHE_BUILD_MAX"
  else
    install -d -m 0755 /etc/docker
    tmp="$(mktemp /etc/docker/.daemon.json.XXXXXX)"
    printf '%s\n' "$cible" >"$tmp"
    if command -v dockerd >/dev/null && ! dockerd --validate --config-file "$tmp" >/dev/null 2>&1; then
      dockerd --validate --config-file "$tmp" >&2 || true
      rm -f "$tmp"; erreur "configuration Docker refusée par dockerd --validate (voir ci-dessus)"
    fi
    if [[ -f "$DAEMON_JSON" ]]; then
      sauvegarde="$DAEMON_JSON.$(date +%Y%m%d-%H%M%S).bak"
      cp -p "$DAEMON_JSON" "$sauvegarde"
      echo "    sauvegarde : $sauvegarde"
    fi
    chmod 0644 "$tmp"
    mv -f "$tmp" "$DAEMON_JSON"
    modifie "$DAEMON_JSON : logs json-file ($LOG_MAX_SIZE × $LOG_MAX_FILE), cache de build ≤ $CACHE_BUILD_MAX"
  fi
}

# dockerd ne relit pas les logs ni le cache de build à chaud : redémarrage si le fichier est plus récent
# que le démarrage du service. Jamais d'interruption de conteneurs sans --redemarrer-docker.
appliquer_daemon_json() {
  systemctl is-active --quiet docker.service || return 0
  local depuis debut
  depuis="$(systemctl show docker.service -p ActiveEnterTimestamp --value)"
  debut="$(date -d "$depuis" +%s 2>/dev/null || echo 0)"
  if (($(stat -c %Y "$DAEMON_JSON") <= debut)); then
    conforme "$DAEMON_JSON pris en compte par dockerd"
    return
  fi
  local nb
  nb="$(docker ps -q | wc -l)"
  if ((nb == 0 || redemarrer_docker)); then
    systemctl restart docker.service
    modifie "service docker redémarré pour appliquer $DAEMON_JSON ($nb conteneur(s) en cours)"
  else
    alerte "$DAEMON_JSON pas encore appliqué : $nb conteneur(s) en cours. Redémarrer Docker hors production (systemctl restart docker) ou relancer avec --redemarrer-docker"
  fi
}

# --- Étape 3 : vm.max_map_count ---------------------------------------------------------------------

# Dernière valeur de vm.max_map_count fixée par un fichier sysctl (vide si absente)
valeur_sysctl() { sed -nE 's/^[[:space:]]*-?vm[./]max_map_count[[:space:]]*=[[:space:]]*([0-9]+).*/\1/p' "$1" | tail -n1; }

max_map_count() {
  local courant persiste cible
  courant="$(sysctl -n vm.max_map_count)"
  persiste="$( [[ -f "$SYSCTL_FICHIER" ]] && valeur_sysctl "$SYSCTL_FICHIER" || true)"
  # Jamais abaissé : un réglage plus élevé (courant ou déjà persisté) est conservé
  cible="$MAX_MAP_COUNT_MIN"
  ((courant > cible)) && cible="$courant"
  ((${persiste:-0} > cible)) && cible="$persiste"

  local tmp
  tmp="$(mktemp /etc/sysctl.d/.devops-platform.XXXXXX)"
  printf '# Géré par host-prereqs.sh (devops-platform) : Elasticsearch de SonarQube\nvm.max_map_count = %s\n' "$cible" >"$tmp"
  if installer_fichier "$tmp" "$SYSCTL_FICHIER" 0644; then
    modifie "$SYSCTL_FICHIER : vm.max_map_count = $cible"
  else
    conforme "$SYSCTL_FICHIER : vm.max_map_count = $cible"
  fi

  if ((courant < cible)); then
    sysctl -q -w "vm.max_map_count=$cible"
    modifie "vm.max_map_count appliqué : $courant → $cible"
  else
    conforme "vm.max_map_count courant : $courant"
  fi

  # Valeur au démarrage : fichiers lus par systemd-sysctl / sysctl --system, par nom (le premier
  # répertoire l'emporte pour un même nom), puis /etc/sysctl.conf (lu en dernier par sysctl --system).
  # Un fichier appliqué après le nôtre avec une valeur inférieure l'annulerait au redémarrage.
  local -A vus=()
  local d f nom v suivants=()
  for d in /etc/sysctl.d /run/sysctl.d /usr/local/lib/sysctl.d /usr/lib/sysctl.d; do
    for f in "$d"/*.conf; do
      [[ -f "$f" ]] || continue
      nom="${f##*/}"
      [[ -n "${vus[$nom]:-}" ]] && continue
      vus[$nom]="$f"
      [[ "$nom" > "${SYSCTL_FICHIER##*/}" ]] && suivants+=("$f")
    done
  done
  [[ -f /etc/sysctl.conf ]] && suivants+=(/etc/sysctl.conf)
  for f in "${suivants[@]}"; do
    v="$(valeur_sysctl "$f")"
    if [[ -n "$v" ]] && ((v < cible)); then
      erreur "$f fixe vm.max_map_count = $v, appliqué après $SYSCTL_FICHIER : la valeur retomberait au redémarrage. Supprimer cette ligne (ou la porter à $cible), puis relancer"
    fi
  done
  conforme "aucun fichier sysctl ne l'abaisse au démarrage"
}

# --- Étape 4 : pare-feu ---------------------------------------------------------------------------

pare_feu() {
  local ports=(80/tcp) p actif=0
  ((https)) && ports+=(443/tcp)
  ports+=("$port_ssh_gitlab/tcp")

  if command -v ufw >/dev/null && [[ "$(ufw status 2>/dev/null | head -n1)" == "Status: active" ]]; then
    actif=1
    local sortie
    for p in "${ports[@]}"; do
      sortie="$(ufw allow "$p")"
      if grep -q '^Rule added' <<<"$sortie"; then modifie "ufw : $p autorisé"; else conforme "ufw : $p autorisé"; fi
    done
  fi

  if command -v firewall-cmd >/dev/null && [[ "$(firewall-cmd --state 2>/dev/null || true)" == running ]]; then
    actif=1
    local zone ajout=0
    zone="$(firewall-cmd --get-default-zone)"
    for p in "${ports[@]}"; do
      if firewall-cmd --permanent --zone="$zone" --query-port="$p" >/dev/null; then
        conforme "firewalld (zone $zone) : $p autorisé"
      else
        firewall-cmd --permanent --zone="$zone" --add-port="$p" >/dev/null
        ajout=1
        modifie "firewalld (zone $zone) : $p autorisé"
      fi
    done
    ((ajout)) && firewall-cmd --reload >/dev/null
  fi

  if ((actif)); then
    echo "    Les ports publiés par Docker contournent ufw et firewalld : la plateforme n'en publie que"
    echo "    ${ports[*]} (contrôlé par make verify) ; voir docs/serveur.md."
  else
    # Activer un pare-feu pourrait couper l'accès SSH à l'hôte : laissé à l'opérateur
    conforme "aucun pare-feu actif (ufw, firewalld) : rien à ouvrir"
  fi
}

# --- Étape 5 : nettoyage Docker planifié ------------------------------------------------------------

# Script installé sur le serveur : copie générée, à modifier ici uniquement (linté par verify.sh, qui
# extrait ce heredoc). Ne supprime que ce qu'aucun conteneur n'utilise : sûr plateforme démarrée.
contenu_prune() {
  cat <<'PRUNE'
#!/usr/bin/env bash
# Nettoyage Docker de la plateforme devops-platform (installé par host-prereqs.sh, ne pas modifier :
# relancer host-prereqs.sh). Lancé chaque nuit par devops-platform-prune.timer ; journal :
# journalctl -u devops-platform-prune. Documentation : docs/serveur.md du repo devops-platform.
#
# Usage : devops-platform-prune [--delai <durée>]
set -euo pipefail
export LC_ALL=C

readonly VERROU=/run/devops-platform-prune.lock
# Labels posés par l'exécuteur docker de GitLab Runner sur ses conteneurs et volumes
readonly LABEL_RUNNER=com.gitlab.gitlab-runner.managed=true
readonly LABEL_CACHE_RUNNER=com.gitlab.gitlab-runner.type=cache
# Images Renovate (jobs CI) : presque une version par jour, plus de 1 Go chacune, peu de couches communes
readonly LABEL_RENOVATE=org.opencontainers.image.source=https://github.com/renovatebot/renovate

delai=168h
echec=0

aide() {
  cat <<'EOF'
Usage : devops-platform-prune [--delai <durée>]

Supprime ce qu'aucun conteneur n'utilise : conteneurs arrêtés des jobs CI, volumes de cache du
runner orphelins, images Renovate sauf la plus récente, images inutilisées, cache de build. Les
volumes de la plateforme ne sont jamais touchés.

Options :
  --delai <durée>  Âge minimal des images (date de création) et du cache de build (dernière
                   utilisation) supprimés : <n>s, <n>m ou <n>h (défaut : 168h) ; sans effet sur
                   les images Renovate
  -h, --aide       Affiche cette aide
EOF
}

etape() { echo; echo "==> $*"; }
erreur() { echo "Erreur : $*" >&2; exit 1; }

while (($#)); do
  case "$1" in
    --delai) (($# >= 2)) || erreur "--delai attend une durée"; delai="$2"; shift ;;
    --delai=*) delai="${1#*=}" ;;
    -h | --aide | --help) aide; exit 0 ;;
    *) aide >&2; erreur "option inconnue : $1" ;;
  esac
  shift
done
[[ "$delai" =~ ^[0-9]+[smh]$ ]] || erreur "--delai : durée <n>s, <n>m ou <n>h attendue ($delai)"

# Une seule exécution à la fois (timer et lancement manuel)
exec 9>"$VERROU"
flock -n 9 || erreur "nettoyage déjà en cours ($VERROU)"

racine="$(docker info -f '{{.DockerRootDir}}')"
espace() { df -h --output=used,avail,pcent "$racine" | tail -n1; }
echo "Espace de $racine (utilisé, libre, %) : $(espace)"

# Conteneurs arrêtés depuis plus de 24 h laissés par les jobs CI (ils retiennent les volumes de cache)
etape "Conteneurs arrêtés des jobs CI"
docker container prune -f --filter "label=$LABEL_RUNNER" --filter until=24h || echec=1

# Un job en cours détache ses volumes entre deux étapes : purge reportée tant qu'il reste un conteneur
# du runner (démarré ou arrêté). -a : volumes nommés compris (Engine ≥ 23).
etape "Volumes de cache du runner orphelins"
if [[ -n "$(docker ps -aq --filter "label=$LABEL_RUNNER")" ]]; then
  echo "Reporté : conteneur(s) du runner présent(s) (job en cours)."
else
  docker volume prune -a -f --filter "label=$LABEL_CACHE_RUNNER" || echec=1
fi

# Garde la plus récente (date de création) des images Renovate. until : strictement avant la seconde de
# création de celle-ci. prune écarte les images utilisées par un conteneur. ls -a : images sans tag comprises.
purger_renovate() {
  local ids recente borne
  ids="$(docker image ls -aq --no-trunc --filter "label=$LABEL_RENOVATE" | sort -u)" || return 1
  if (($(wc -w <<<"$ids") < 2)); then
    echo "Rien à supprimer : au plus une image."
    return 0
  fi
  # shellcheck disable=SC2086 # un identifiant par mot
  recente="$(docker image inspect -f '{{.Created}}' $ids | sort | tail -n1)" || return 1
  borne="$(date -d "$recente" +%s)" || return 1
  docker image prune -a -f --filter "label=$LABEL_RENOVATE" --filter "until=$((borne - 1))"
}

# L'image d'un job en cours peut n'être encore utilisée par aucun conteneur (récupération des sources)
etape "Images Renovate (sauf la plus récente)"
if [[ -n "$(docker ps -aq --filter "label=$LABEL_RUNNER")" ]]; then
  echo "Reporté : conteneur(s) du runner présent(s) (job en cours)."
else
  purger_renovate || echec=1
fi

# Images non référencées par un conteneur (démarré ou arrêté). Sans aucun conteneur Compose
# (plateforme arrêtée par `down`), sautée : les images de la plateforme seraient supprimées.
etape "Images inutilisées (créées il y a plus de $delai)"
if [[ -z "$(docker ps -aq --filter label=com.docker.compose.project)" ]]; then
  echo "Sautée : aucun conteneur Compose (plateforme arrêtée ?)."
else
  docker image prune -a -f --filter "until=$delai" || echec=1
fi

etape "Cache de build (inutilisé depuis plus de $delai)"
docker builder prune -a -f --filter "until=$delai" || echec=1

echo
echo "Espace de $racine (utilisé, libre, %) : $(espace)"
exit "$echec"
PRUNE
}

contenu_service() {
  cat <<EOF
# Géré par host-prereqs.sh (devops-platform)
[Unit]
Description=Nettoyage Docker de la plateforme devops-platform
Documentation=https://github.com/Maskime/devops-platform/blob/main/docs/serveur.md
# Requisite (et non Requires) : ne démarre jamais Docker s'il a été arrêté
Requisite=docker.service
After=docker.service

[Service]
Type=oneshot
ExecStart=$PRUNE_SCRIPT
TimeoutStartSec=1h
EOF
}

contenu_timer() {
  cat <<'EOF'
# Géré par host-prereqs.sh (devops-platform)
[Unit]
Description=Nettoyage Docker quotidien de la plateforme devops-platform

[Timer]
OnCalendar=*-*-* 03:30:00
# Étale les serveurs qui partagent un registre ou un stockage
RandomizedDelaySec=30min
# Rattrape une exécution manquée (serveur éteint)
Persistent=true

[Install]
WantedBy=timers.target
EOF
}

# Installe <contenu> dans <destination> avec <mode> ; retourne 0 si le fichier a changé
installer_contenu() { # <contenu> <destination> <mode>
  local tmp change=1
  tmp="$(mktemp "$(dirname "$2")/.${2##*/}.XXXXXX")"
  printf '%s\n' "$1" >"$tmp"
  installer_fichier "$tmp" "$2" "$3" && change=0
  # Contenu identique mais mode modifié à la main
  if [[ "$(stat -c %a "$2")" != "${3#0}" ]]; then chmod "$3" "$2"; change=0; fi
  return "$change"
}

nettoyage_planifie() {
  local unites=0
  install -d -m 0755 "${PRUNE_SCRIPT%/*}" "${PRUNE_UNITE%/*}"
  if installer_contenu "$(contenu_prune)" "$PRUNE_SCRIPT" 0755; then
    modifie "script de nettoyage : $PRUNE_SCRIPT"
  else
    conforme "script de nettoyage : $PRUNE_SCRIPT"
  fi
  if installer_contenu "$(contenu_service)" "$PRUNE_UNITE.service" 0644; then
    unites=1; modifie "unité : $PRUNE_UNITE.service"
  else
    conforme "unité : $PRUNE_UNITE.service"
  fi
  if installer_contenu "$(contenu_timer)" "$PRUNE_UNITE.timer" 0644; then
    unites=1; modifie "unité : $PRUNE_UNITE.timer"
  else
    conforme "unité : $PRUNE_UNITE.timer"
  fi
  ((unites)) && systemctl daemon-reload

  local timer="${PRUNE_UNITE##*/}.timer" etat
  etat="$(systemctl is-enabled "$timer" 2>/dev/null || true)"
  if [[ "$etat" == masked ]]; then
    conforme "$timer masqué : nettoyage désactivé par l'opérateur (systemctl unmask $timer pour le réactiver)"
    return
  fi
  if [[ "$etat" == enabled ]]; then
    conforme "$timer activé au démarrage"
  else
    systemctl enable --quiet "$timer"
    modifie "$timer activé au démarrage"
  fi
  if systemctl is-active --quiet "$timer"; then
    conforme "$timer démarré (chaque nuit vers 03:30)"
  else
    systemctl start "$timer"
    modifie "$timer démarré (chaque nuit vers 03:30)"
  fi
}

# --- Étape 6 : reprise après une interruption du serveur ----------------------------------------------

# Script installé sur le serveur : copie générée, à modifier ici uniquement (linté par verify.sh, qui
# extrait ce heredoc). Source : les conteneurs existants du projet (labels com.docker.compose.*), l'hôte
# d'une instance distante n'ayant ni fichiers compose ni fichier d'instance.
contenu_reprise() {
  cat <<'REPRISE'
#!/usr/bin/env bash
# Reprise d'un projet Compose après un démarrage du serveur (installé par host-prereqs.sh, ne pas
# modifier : relancer host-prereqs.sh). Lancé au démarrage par devops-platform-reprise@<projet>.service ;
# journal : journalctl -u devops-platform-reprise@<projet>. Documentation : docs/serveur.md du repo
# devops-platform.
#
# Docker a déjà relancé les conteneurs (politique restart) : le script attend que le projet converge,
# relance dans l'ordre des depends_on les conteneurs qui n'ont pas pu démarrer ou restent unhealthy,
# et échoue (code 1) si le projet n'a pas convergé au bout du délai. Un conteneur arrêté à la main est
# respecté ; un projet entièrement arrêté (make stop, docker compose stop) n'est pas touché.
#
# Usage : devops-platform-reprise --delai <durée> <projet>
set -euo pipefail
export LC_ALL=C
command -v jq >/dev/null || { echo "<3>Erreur : jq requis (installé par host-prereqs.sh)" >&2; exit 2; }

# Secondes : fenêtre laissée à Docker pour relancer les conteneurs, intervalle de sondage, écart
# minimal entre deux relances d'un conteneur, délai d'arrêt d'un conteneur relancé, borne d'une
# commande docker
readonly GRACE=20 PAS=10 ECART_RELANCES=120 ARRET=60 TIMEOUT_DOCKER=180
readonly RELANCES_MAX=3
readonly LABEL_PROJET=com.docker.compose.project

delai="" projet=""

aide() {
  cat <<'EOF'
Usage : devops-platform-reprise --delai <durée> <projet>

Attend que les conteneurs du projet Compose <projet> soient sains (healthy, ou démarrés sans
healthcheck), relance dans l'ordre des depends_on ceux qui n'ont pas pu démarrer ou restent
unhealthy, et échoue si le projet n'a pas convergé au bout du délai.

Options :
  --delai <durée>  Délai de convergence : <n>s, <n>m ou <n>h
  -h, --aide       Affiche cette aide
EOF
}

# Préfixes de priorité sd-daemon : avertissements et échecs filtrables (journalctl -p warning)
info() { echo "$*"; }
avertir() { echo "<4>⚠ $*" >&2; }
signaler() { echo "<3>✖ $*" >&2; }
erreur() { echo "<3>Erreur : $*" >&2; exit 2; }

while (($#)); do
  case "$1" in
    --delai) (($# >= 2)) || erreur "--delai attend une durée"; delai="$2"; shift ;;
    --delai=*) delai="${1#*=}" ;;
    -h | --aide | --help) aide; exit 0 ;;
    -*) aide >&2; erreur "option inconnue : $1" ;;
    *) [[ -z "$projet" ]] || erreur "un seul projet attendu ($projet, $1)"; projet="$1" ;;
  esac
  shift
done
[[ -n "$projet" ]] || { aide >&2; erreur "projet Compose attendu"; }
[[ "$projet" =~ ^[a-z0-9][a-z0-9_-]*$ ]] || erreur "nom de projet Compose invalide : $projet"
[[ "$delai" =~ ^([0-9]+)([smh])$ ]] || erreur "--delai : durée <n>s, <n>m ou <n>h attendue (« $delai »)"
case "${BASH_REMATCH[2]}" in
  s) delai_s="${BASH_REMATCH[1]}" ;;
  m) delai_s=$((BASH_REMATCH[1] * 60)) ;;
  h) delai_s=$((BASH_REMATCH[1] * 3600)) ;;
esac

# Une seule exécution par projet (démarrage et lancement manuel)
verrous=/run
[[ -w "$verrous" ]] || verrous="${XDG_RUNTIME_DIR:-/tmp}"
exec 9>"$verrous/devops-platform-reprise-$projet.lock"
flock -n 9 || erreur "reprise du projet $projet déjà en cours"

# Conteneurs du projet (hors one-off : docker compose run), une ligne chacun :
# id|service|statut|santé|politique|code|depends_on|erreur (JSON, en dernier : texte libre)
inventaire() {
  local ids
  mapfile -t ids < <(timeout "$TIMEOUT_DOCKER" docker ps -aq --no-trunc --filter "label=$LABEL_PROJET=$projet" \
    --filter label=com.docker.compose.oneoff=False)
  ((${#ids[@]})) || return 0
  # Un conteneur supprimé entre-temps (make deploy, make down) est ignoré. jq plutôt qu'un format Go :
  # un champ absent (State.Health sans healthcheck) y est une valeur nulle, jamais une erreur.
  { timeout "$TIMEOUT_DOCKER" docker inspect --type container "${ids[@]}" 2>/dev/null || true; } | jq -r '
    .[] | [.Id, (.Config.Labels["com.docker.compose.service"] // ""), .State.Status,
      (.State.Health.Status // "none"), (.HostConfig.RestartPolicy.Name // ""), (.State.ExitCode | tostring),
      (.Config.Labels["com.docker.compose.depends_on"] // ""), (.State.Error // "" | tojson)] | join("|")'
}

# Arrêt manuel d'un conteneur (docker stop, docker compose stop), enregistré par Docker dans son état
# interne (lisible en root) : true, false, ou vide si illisible
racine_docker="$(timeout "$TIMEOUT_DOCKER" docker info -f '{{.DockerRootDir}}' 2>/dev/null || true)"
arret_manuel() { # <id>
  jq -r '.HasBeenManuallyStopped // empty' "$racine_docker/containers/$1/config.v2.json" 2>/dev/null || true
}

# Classe d'un conteneur : sain, termine (one-shot sorti en succès), en_cours, echec_demarrage,
# unhealthy, arrete (arrêté à la main, respecté). Docker relance seul un conteneur qui plante : un
# conteneur à relancer (always, unless-stopped) arrêté sans l'avoir été à la main n'a pas pu démarrer
# (au démarrage du serveur, par exemple). Sans accès à l'état interne, seule une erreur de démarrage
# enregistrée par Docker le signale.
classer() { # <statut> <santé> <politique> <code> <erreur JSON> <arrêt manuel : true, false ou vide>
  case "$1" in
    running)
      case "$2" in
        healthy | none) echo sain ;;
        unhealthy) echo unhealthy ;;
        *) echo en_cours ;;
      esac ;;
    restarting | removing) echo en_cours ;;
    exited | created | dead)
      if [[ "$5" != '""' ]]; then
        echo echec_demarrage
      elif [[ "$1" != created && "$6" == false && ("$3" == always || "$3" == unless-stopped) ]]; then
        echo echec_demarrage
      elif [[ "$3" != always && "$3" != unless-stopped && "$1" == exited && "$4" == 0 ]]; then
        echo termine
      else
        echo arrete
      fi ;;
    *) echo arrete ;;
  esac
}

declare -A relances=() derniere=() signales=()
declare -A classe=() service=() depends=() etat=()
declare -A svc_running=() svc_sain=() svc_termine=() svc_present=()
ids=()

# Lit l'inventaire dans les tableaux ci-dessus
lire_etat() {
  classe=() service=() depends=() etat=() svc_running=() svc_sain=() svc_termine=() svc_present=() ids=()
  local id svc statut sante politique code deps err c
  while IFS='|' read -r id svc statut sante politique code deps err; do
    [[ -n "$id" ]] || continue
    c="$(classer "$statut" "$sante" "$politique" "$code" "$err" "$(arret_manuel "$id")")"
    ids+=("$id")
    classe[$id]="$c" service[$id]="$svc" depends[$id]="$deps"
    etat[$id]="$statut"
    [[ "$statut" != running || "$sante" == none ]] || etat[$id]+=" ($sante)"
    # Erreur de démarrage enregistrée par Docker, abrégée
    [[ "$err" == '""' ]] || etat[$id]+=", erreur : ${err:0:160}"
    svc_present[$svc]=1
    : "${svc_running[$svc]:=1}" "${svc_sain[$svc]:=1}" "${svc_termine[$svc]:=1}"
    [[ "$statut" == running ]] || svc_running[$svc]=0
    [[ "$c" == sain ]] || svc_sain[$svc]=0
    [[ "$c" == termine ]] || svc_termine[$svc]=0
  done < <(inventaire)
}

# Vrai si les dépendances du conteneur sont satisfaites selon leur condition (label depends_on :
# service:condition:restart,…) ; une dépendance sans conteneur (profil inactif) est ignorée
dependances_ok() { # <id>
  local dep svc cond
  local -a liste
  IFS=, read -r -a liste <<<"${depends[$1]}"
  for dep in "${liste[@]}"; do
    svc="${dep%%:*}" cond="${dep#*:}" cond="${cond%%:*}"
    [[ -n "$svc" && -n "${svc_present[$svc]:-}" ]] || continue
    case "$cond" in
      service_started) [[ "${svc_running[$svc]}" == 1 ]] || return 1 ;;
      service_completed_successfully) [[ "${svc_termine[$svc]}" == 1 ]] || return 1 ;;
      *) [[ "${svc_sain[$svc]}" == 1 ]] || return 1 ;;
    esac
  done
}

# Relance un conteneur qui n'a pas pu démarrer ou reste unhealthy, si ses dépendances le permettent
relancer() { # <id>
  local id="$1" svc="${service[$1]}" n="${relances[$1]:-0}"
  dependances_ok "$id" || return 0
  ((n < RELANCES_MAX)) || return 0
  ((SECONDS - ${derniere[$id]:-0} >= ECART_RELANCES || n == 0)) || return 0
  if [[ "${classe[$id]}" == unhealthy && -z "${depends[$id]}" ]]; then
    # Sans dépendance, l'ordre de démarrage n'est pas en cause : un redémarrage interromprait une
    # migration ou une restauration en cours
    if [[ -z "${signales[$id]:-}" ]]; then
      avertir "$svc unhealthy (sans dépendance) : non relancé, à examiner"
      signales[$id]=1
    fi
    return 0
  fi
  relances[$id]=$((n + 1)) derniere[$id]=$SECONDS
  info "Relance de $svc (${etat[$id]}), tentative $((n + 1))/$RELANCES_MAX"
  if [[ "${classe[$id]}" == unhealthy ]]; then
    timeout "$TIMEOUT_DOCKER" docker restart -t "$ARRET" "$id" >/dev/null || avertir "relance de $svc en échec" # check-noms: id
  else
    timeout "$TIMEOUT_DOCKER" docker start "$id" >/dev/null || avertir "démarrage de $svc en échec" # check-noms: id
  fi
}

info "Reprise du projet Compose $projet : attente de la convergence (délai $delai)"
debut=$SECONDS
echeance=$((SECONDS + delai_s))
attente_precedente=""
while :; do
  lire_etat
  if ((${#ids[@]} == 0)); then
    if ((SECONDS - debut < GRACE)); then
      # Rien du tout au premier passage : projet absent de l'hôte
      avertir "projet $projet introuvable sur cet hôte (aucun conteneur) : rien à reprendre"
    else
      info "Plus aucun conteneur du projet $projet (make down ?) : rien à reprendre"
    fi
    exit 0
  fi

  actifs=0 attendus=() en_attente=()
  for id in "${ids[@]}"; do
    case "${classe[$id]}" in
      arrete) continue ;;
      termine) ;;
      *) actifs=$((actifs + 1)) ;;
    esac
    attendus+=("$id")
    [[ "${classe[$id]}" == sain || "${classe[$id]}" == termine ]] || en_attente+=("$id")
  done

  # Aucun conteneur démarré ni en échec : projet arrêté volontairement, avant ou pendant la reprise
  if ((actifs == 0)); then
    if ((SECONDS - debut < GRACE)); then sleep 5; continue; fi
    info "Projet $projet arrêté (make stop, docker compose stop) : rien à reprendre"
    exit 0
  fi

  if ((${#en_attente[@]} == 0)); then
    info "Projet $projet sain : ${#attendus[@]} conteneur(s) healthy ou démarré(s) sans healthcheck, en $((SECONDS - debut)) s"
    exit 0
  fi

  if ((SECONDS >= echeance)); then
    signaler "Projet $projet non convergé au bout de $delai, service(s) en défaut :"
    for id in "${en_attente[@]}"; do
      signaler "  ${service[$id]} : ${etat[$id]}, relancé ${relances[$id]:-0} fois"
    done
    exit 1
  fi

  # Liste des services attendus, journalisée quand elle change
  attente=""
  for id in "${en_attente[@]}"; do attente+="${service[$id]} (${etat[$id]}) "; done
  if [[ "$attente" != "$attente_precedente" ]]; then
    info "En attente : $attente"
    attente_precedente="$attente"
  fi

  for id in "${en_attente[@]}"; do
    case "${classe[$id]}" in
      echec_demarrage | unhealthy) relancer "$id" ;;
    esac
  done
  sleep "$PAS"
done
REPRISE
}

contenu_unite_reprise() {
  # Heredoc littéral : ${DELAI} est développé par systemd, pas par ce script
  cat <<'EOF'
# Géré par host-prereqs.sh (devops-platform)
# Unité template : l'instance est le nom du projet Compose (%i tel quel : %I changerait les - en /)
[Unit]
Description=Reprise du projet Compose %i après un démarrage du serveur
Documentation=https://github.com/Maskime/devops-platform/blob/main/docs/serveur.md
# Requisite (et non Requires) : ne démarre jamais Docker s'il a été arrêté
Requisite=docker.service
After=docker.service

[Service]
# exec et non oneshot : l'attente ne retarde pas multi-user.target ; active une fois terminée en succès
Type=exec
RemainAfterExit=yes
# Délai de convergence, surchargeable par drop-in : systemctl edit devops-platform-reprise@<projet>
Environment=DELAI=15m
ExecStart=/usr/local/sbin/devops-platform-reprise --delai ${DELAI} %i
# Filet si le script restait bloqué (sans effet une fois terminé)
RuntimeMaxSec=6h

[Install]
WantedBy=multi-user.target
EOF
}

# Instances activées (liens posés par systemctl enable), une par ligne
instances_activees() {
  local lien n
  shopt -s nullglob
  for lien in /etc/systemd/system/*.wants/devops-platform-reprise@*.service; do
    n="${lien##*/devops-platform-reprise@}"
    echo "${n%.service}"
  done | sort -u
  shopt -u nullglob
}

reprise_apres_interruption() {
  local change=0
  install -d -m 0755 "${REPRISE_SCRIPT%/*}" "${REPRISE_UNITE%/*}"
  if installer_contenu "$(contenu_reprise)" "$REPRISE_SCRIPT" 0755; then
    modifie "script de reprise : $REPRISE_SCRIPT"
  else
    conforme "script de reprise : $REPRISE_SCRIPT"
  fi
  if installer_contenu "$(contenu_unite_reprise)" "$REPRISE_UNITE" 0644; then
    change=1; modifie "unité : $REPRISE_UNITE"
  else
    conforme "unité : $REPRISE_UNITE"
  fi
  ((change)) && systemctl daemon-reload

  local p unite etat always
  for p in "${reprise_projets[@]}"; do
    unite="devops-platform-reprise@$p.service"
    etat="$(systemctl is-enabled "$unite" 2>/dev/null || true)"
    if [[ "$etat" == masked ]]; then
      conforme "$unite masqué : reprise désactivée par l'opérateur (systemctl unmask $unite pour la réactiver)"
      continue
    fi
    if [[ "$etat" == enabled ]]; then
      conforme "$unite activé au démarrage"
    else
      systemctl enable --quiet "$unite"
      modifie "$unite activé au démarrage"
    fi
    if [[ -z "$(docker ps -aq --filter "label=com.docker.compose.project=$p")" ]]; then
      # Serveur neuf (plateforme pas encore déployée) : l'unité le signalera au démarrage
      conforme "projet $p : aucun conteneur sur cet hôte (pas encore déployé ?), signalé au démarrage par l'unité"
      continue
    fi
    always="$(docker ps -aq --filter "label=com.docker.compose.project=$p" \
      | xargs -r docker inspect --type container --format '{{if eq .HostConfig.RestartPolicy.Name "always"}}{{index .Config.Labels "com.docker.compose.service"}}{{end}}' \
      | sed '/^$/d' | sort -u | paste -sd ' ' -)"
    if [[ -n "$always" ]]; then
      alerte "projet $p : service(s) en restart: always ($always), relancés au démarrage même après un stop : passer en unless-stopped"
    fi
  done

  local autres=()
  mapfile -t autres < <(instances_activees)
  for p in "${autres[@]}"; do
    local demande=0 q
    for q in "${reprise_projets[@]}"; do [[ "$q" == "$p" ]] && demande=1; done
    ((demande)) || conforme "également activé : devops-platform-reprise@$p.service (désactiver : systemctl disable devops-platform-reprise@$p.service)"
  done
}

# --- Étape 7 : taille du journal systemd ---------------------------------------------------------------

contenu_journald() {
  cat <<EOF
# Géré par host-prereqs.sh (devops-platform) : taille maximale du journal systemd
[Journal]
SystemMaxUse=$JOURNAL_MAX
EOF
}

# Dernière valeur de SystemMaxUse lue par journald (vide si absente)
journal_max_effectif() {
  { systemd-analyze cat-config systemd/journald.conf 2>/dev/null || true; } \
    | sed -nE 's/^[[:space:]]*SystemMaxUse[[:space:]]*=[[:space:]]*//p' | tail -n1
}

journal_systemd() {
  local effectif depuis debut
  effectif="$(journal_max_effectif)"
  # Réglage de l'opérateur antérieur au nôtre : respecté
  if [[ ! -f "$JOURNALD_FICHIER" && -n "$effectif" ]]; then
    conforme "journal systemd déjà limité par l'opérateur : SystemMaxUse=$effectif"
    return
  fi
  install -d -m 0755 "${JOURNALD_FICHIER%/*}"
  if installer_contenu "$(contenu_journald)" "$JOURNALD_FICHIER" 0644; then
    modifie "$JOURNALD_FICHIER : journal ≤ $JOURNAL_MAX"
  else
    conforme "$JOURNALD_FICHIER : journal ≤ $JOURNAL_MAX"
  fi
  effectif="$(journal_max_effectif)"
  [[ "$effectif" == "$JOURNAL_MAX" ]] || conforme "surchargé par l'opérateur : SystemMaxUse=$effectif"

  # journald ne relit pas sa configuration à chaud. UTC : date -d ne connaît pas tous les fuseaux
  depuis="$(TZ=UTC systemctl show systemd-journald.service -p ActiveEnterTimestamp --value)"
  debut="$(date -d "$depuis" +%s 2>/dev/null || echo 0)"
  if (($(stat -c %Y "$JOURNALD_FICHIER") > debut)); then
    systemctl restart systemd-journald.service
    modifie "systemd-journald redémarré pour appliquer la limite"
  fi
}

# --- Étape 8 : alerte d'occupation du disque ------------------------------------------------------------

# Script installé sur le serveur : copie générée, à modifier ici uniquement (linté par verify.sh, qui
# extrait ce heredoc).
contenu_disque() {
  cat <<'DISQUE'
#!/usr/bin/env bash
# Alerte d'occupation de / (espace et inodes), installé par host-prereqs.sh, ne pas modifier : relancer
# host-prereqs.sh. Lancé toutes les 5 min par devops-platform-disque.timer ; journal :
# journalctl -u devops-platform-disque. Documentation : docs/serveur.md du repo devops-platform.
#
# Ping healthchecks.io de deux checks : succès sous le seuil, /fail au-dessus. healthchecks.io n'envoie un
# message qu'au changement d'état. N'écrit jamais sur le disque surveillé (mémoire du seuil dans /run).
# Sortie non nulle : la surveillance ne fonctionne pas (mesure ou ping), pas un disque trop plein.
set -uo pipefail
export LC_ALL=C

memoire="${RUNTIME_DIRECTORY:-/run/devops-platform-disque}"
echec=0

if ! sortie="$(df --output=pcent,ipcent,avail -BG /)"; then
  echo "Erreur : df a échoué" >&2
  exit 1
fi
read -r espace inodes libre <<<"${sortie##*$'\n'}"
espace="${espace%\%}" inodes="${inodes%\%}"
# « - » : système de fichiers sans compteur d'inodes
[[ "$inodes" == - ]] && inodes=0
if [[ ! "$espace" =~ ^[0-9]+$ || ! "$inodes" =~ ^[0-9]+$ ]]; then
  echo "Erreur : sortie de df inattendue ($sortie)" >&2
  exit 1
fi
pire=$((espace > inodes ? espace : inodes))
message="/ : espace $espace %, inodes $inodes %, $libre libres"

controler() { # <nom> <seuil> <seuil de retour> <url de ping>
  local nom="$1" seuil="$2" retour="$3" url="${4%/}" fichier="$memoire/$1" suffixe="" reponse
  if [[ ! "$seuil" =~ ^[0-9]+$ || ! "$retour" =~ ^[0-9]+$ || "$url" != https://* ]]; then
    echo "Erreur : configuration du seuil $nom absente ou invalide" >&2
    echec=1
    return
  fi
  if ((pire >= seuil)) || { [[ -e "$fichier" ]] && ((pire >= retour)); }; then
    suffixe=/fail
    if [[ ! -e "$fichier" ]]; then
      echo "Seuil $nom ($seuil %) atteint : $message"
      : >"$fichier" || echec=1
    fi
  elif [[ -e "$fichier" ]]; then
    echo "Seuil $nom : retour sous $retour % : $message"
    rm -f "$fichier"
  fi
  # URL hors des arguments (visibles dans ps). healthchecks.io répond 200 même pour un check inconnu
  # (« OK (not found) ») : le corps doit être exactement « OK ».
  if ! reponse="$(curl -sS --max-time 10 --retry 2 --data-raw "$message (seuil $seuil %, retour sous $retour %)" \
    --config <(printf 'url = "%s"\n' "$url$suffixe") 2>&1)" || [[ "$reponse" != OK ]]; then
    echo "Erreur : ping du seuil $nom refusé : ${reponse//"$url"/<url>}" >&2
    echec=1
  fi
}

controler alerte "${SEUIL_ALERTE:-85}" "${RETOUR_ALERTE:-82}" "${PING_ALERTE:-}"
controler critique "${SEUIL_CRITIQUE:-93}" "${RETOUR_CRITIQUE:-90}" "${PING_CRITIQUE:-}"
exit "$echec"
DISQUE
}

contenu_disque_service() {
  cat <<EOF
# Géré par host-prereqs.sh (devops-platform)
[Unit]
Description=Alerte d'occupation du disque (devops-platform)
Documentation=https://github.com/Maskime/devops-platform/blob/main/docs/serveur.md
# Sans configuration, la surveillance est simplement inactive
ConditionPathExists=$DISQUE_CONFIG

[Service]
Type=oneshot
EnvironmentFile=$DISQUE_CONFIG
ExecStart=$DISQUE_SCRIPT
TimeoutStartSec=2min
# Mémoire des seuils franchis, en tmpfs, gardée entre deux passages
RuntimeDirectory=devops-platform-disque
RuntimeDirectoryPreserve=yes
# Ni PrivateTmp ni DynamicUser : ils créent un répertoire dans /var/tmp, impossible disque plein
NoNewPrivileges=yes
EOF
}

contenu_disque_timer() {
  cat <<'EOF'
# Géré par host-prereqs.sh (devops-platform)
[Unit]
Description=Alerte d'occupation du disque toutes les 5 minutes (devops-platform)

[Timer]
OnCalendar=*:0/5
AccuracySec=30s

[Install]
WantedBy=timers.target
EOF
}

alerte_disque() {
  local unites=0 timer="${DISQUE_UNITE##*/}.timer" etat
  install -d -m 0755 "${DISQUE_SCRIPT%/*}" "${DISQUE_UNITE%/*}"
  if installer_contenu "$(contenu_disque)" "$DISQUE_SCRIPT" 0755; then
    modifie "script d'alerte : $DISQUE_SCRIPT"
  else
    conforme "script d'alerte : $DISQUE_SCRIPT"
  fi
  if installer_contenu "$(contenu_disque_service)" "$DISQUE_UNITE.service" 0644; then
    unites=1; modifie "unité : $DISQUE_UNITE.service"
  else
    conforme "unité : $DISQUE_UNITE.service"
  fi
  if installer_contenu "$(contenu_disque_timer)" "$DISQUE_UNITE.timer" 0644; then
    unites=1; modifie "unité : $DISQUE_UNITE.timer"
  else
    conforme "unité : $DISQUE_UNITE.timer"
  fi
  ((unites)) && systemctl daemon-reload

  etat="$(systemctl is-enabled "$timer" 2>/dev/null || true)"
  if [[ "$etat" == masked ]]; then
    conforme "$timer masqué : alerte désactivée par l'opérateur (systemctl unmask $timer pour la réactiver)"
    return
  fi
  if [[ "$etat" == enabled ]] && systemctl is-active --quiet "$timer"; then
    conforme "$timer activé et démarré (toutes les 5 min)"
  else
    systemctl enable --now --quiet "$timer"
    modifie "$timer activé et démarré (toutes les 5 min)"
  fi
  [[ -f "$DISQUE_CONFIG" ]] || conforme "alerte inactive tant que $DISQUE_CONFIG n'existe pas (docs/serveur.md)"
}

main() {
  lire_options "$@"
  controles "$@"

  titre "Docker Engine et plugin Compose"
  provenance_docker
  local installation=0
  if apt_gere; then
    prerequis_apt
    if [[ -n "$(paquets_docker_manquants)" ]]; then
      installation=1
      depot_docker
    fi
  fi

  # Avant l'installation : le premier démarrage de dockerd prend le fichier en compte
  titre "Configuration du démon Docker"
  daemon_json

  if ((installation)); then
    titre "Installation de Docker"
    installer_docker
  fi
  titre "Service Docker"
  verifier_versions
  service_docker
  appliquer_daemon_json

  titre "vm.max_map_count (Elasticsearch de SonarQube)"
  max_map_count

  titre "Pare-feu"
  pare_feu

  titre "Nettoyage Docker planifié"
  nettoyage_planifie

  titre "Reprise après une interruption du serveur"
  reprise_apres_interruption

  titre "Journal systemd"
  journal_systemd

  titre "Alerte d'occupation du disque"
  alerte_disque

  echo
  echo "Prérequis : $modifications modification(s)."
  if ((${#alertes[@]})); then
    echo "À traiter :"
    printf '  ⚠ %s\n' "${alertes[@]}"
  fi
}

main "$@"
