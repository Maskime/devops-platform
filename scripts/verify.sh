#!/usr/bin/env bash
# Vérifications statiques du repo (`make verify`, étape 5 du workflow d'implémentation).
# Les linters tournent dans des conteneurs : rien à installer sur l'hôte hormis Docker.
# Code de sortie non nul si au moins une vérification échoue.
set -uo pipefail

ROOT="$(git rev-parse --show-toplevel)"
cd "$ROOT" || exit 1
failed=0
# shellcheck source=scripts/lib/env.sh
source "$ROOT/scripts/lib/env.sh"
# shellcheck source=scripts/lib/config-montee.sh
source "$ROOT/scripts/lib/config-montee.sh"

# Images des linters : tag versionné ou digest (contrôlé par scripts/check-images.sh).
# yamllint : aucun tag versionné publié, le tag 1 est figé par son digest.
SHELLCHECK_IMAGE="koalaman/shellcheck:v0.11.0"
YAMLLINT_IMAGE="cytopia/yamllint:1@sha256:596fb19eb71e55ba5b2fa56d8c18a615ec82adc8d3bf2d73918cb78c8f3240fb"
ACTIONLINT_IMAGE="rhysd/actionlint:1.7.12"

section() { echo; echo "==> $*"; }
ko() { echo "    ✖ $*"; failed=1; }
ok() { echo "    ✔ $*"; }

# 1. shellcheck sur tous les scripts versionnés ou nouveaux
section "shellcheck"
mapfile -t sh_files < <(git ls-files --cached --others --exclude-standard '*.sh')
if ((${#sh_files[@]})); then
  if docker run --rm -v "$ROOT:/mnt:ro" -w /mnt "$SHELLCHECK_IMAGE" -x "${sh_files[@]}"; then
    ok "${#sh_files[@]} script(s)"
  else
    ko "shellcheck"
  fi
else
  ok "aucun script"
fi
# Scripts embarqués dans host-prereqs.sh (heredocs PRUNE : nettoyage, REPRISE : reprise après une
# interruption, DISQUE : alerte d'occupation du disque), installés tels quels sur les serveurs
HEREDOC_SOURCE=scripts/host-prereqs.sh
heredoc_embarque() { # <marqueur> <libellé>
  local ligne script
  ligne="$(grep -n "<<'$1'\$" "$HEREDOC_SOURCE" | cut -d: -f1 | head -n1)"
  script="$(sed -n "/<<'$1'\$/,/^$1\$/{//!p}" "$HEREDOC_SOURCE")"
  if [[ -z "$ligne" || "$script" != '#!/usr/bin/env bash'* ]]; then
    ko "$HEREDOC_SOURCE : heredoc $1 introuvable ou sans shebang"
  elif docker run --rm -i "$SHELLCHECK_IMAGE" -s bash - <<<"$script"; then
    ok "$HEREDOC_SOURCE : $2 embarqué"
  else
    ko "$HEREDOC_SOURCE : $2 embarqué (ligne N ci-dessus = ligne $ligne + N du fichier)"
  fi
}
if [[ -f "$HEREDOC_SOURCE" ]]; then
  heredoc_embarque PRUNE "script de nettoyage"
  heredoc_embarque REPRISE "script de reprise"
  heredoc_embarque DISQUE "script d'alerte disque"
fi

# 2. yamllint (config relaxed : on vise les erreurs de syntaxe, pas le style)
section "yamllint"
mapfile -t yml_files < <(git ls-files --cached --others --exclude-standard '*.yml' '*.yaml')
if ((${#yml_files[@]})); then
  if docker run --rm -v "$ROOT:/data:ro" -w /data "$YAMLLINT_IMAGE" \
      -d "{extends: relaxed, rules: {line-length: disable}}" "${yml_files[@]}"; then
    ok "${#yml_files[@]} fichier(s)"
  else
    ko "yamllint"
  fi
else
  ok "aucun fichier YAML"
fi

# 2 bis. actionlint sur les workflows GitHub Actions (syntaxe, expressions, shellcheck des `run:` par
#        l'image, qui embarque shellcheck)
section "actionlint"
mapfile -t workflows < <(git ls-files --cached --others --exclude-standard '.github/workflows/*.yml' \
  '.github/workflows/*.yaml')
if ((${#workflows[@]})); then
  if docker run --rm -v "$ROOT:/repo:ro" -w /repo "$ACTIONLINT_IMAGE" -color "${workflows[@]}"; then
    ok "${#workflows[@]} workflow(s)"
  else
    ko "actionlint"
  fi
else
  ok "aucun workflow"
fi

# 2 ter. Secrets du fichier d'instance masqués par le workflow de déploiement (scripts/ci/
#        preparer-poste.sh) : chaque clé affectée (non commentée) de envs/.env.example est un secret
#        à renseigner, son nom doit correspondre à MOTIF_CLE_SENSIBLE (scripts/lib/env.sh)
section "secrets masqués en CI"
mapfile -t cles_secretes < <(sed -nE 's/^([A-Z0-9_]+)=.*/\1/p' envs/.env.example)
non_masquees=()
for cle in "${cles_secretes[@]}"; do
  [[ "$cle" =~ $MOTIF_CLE_SENSIBLE ]] || non_masquees+=("$cle")
done
if ((${#cles_secretes[@]} == 0)); then
  ko "envs/.env.example : aucune clé affectée lue"
elif ((${#non_masquees[@]})); then
  ko "envs/.env.example : ${non_masquees[*]} non masqué(s) en CI (MOTIF_CLE_SENSIBLE, scripts/lib/env.sh)"
else
  ok "${#cles_secretes[@]} secret(s) de envs/.env.example masqué(s)"
fi

# 2 quater. Notes de release (scripts/ci/notes-release.sh, workflow release) : notes non vides pour chaque
#           tag de version existant ; pour chaque version du CHANGELOG supérieure à 0.7.0 (convention du
#           chapeau, docs/deploiement-github.md), première phrase du chapeau présente, en texte brut, de
#           80 caractères au plus. Contrôle porté par la PR de publication : un tag poussé n'est plus
#           déplaçable.
section "notes de release"
NOTES_RELEASE=scripts/ci/notes-release.sh
NOTES_VERSION_CONVENTION=v0.7.0
TITRE_MAX=80
# shellcheck source=scripts/lib/version.sh
source "$ROOT/scripts/lib/version.sh"
nb_tags=0
notes_ko=0
while IFS= read -r t; do
  [[ "$t" =~ $SEMVER_REGEX ]] || continue
  nb_tags=$((nb_tags + 1))
  if ! notes="$("$NOTES_RELEASE" "$t" 2>&1)" || [[ -z "$notes" ]]; then
    ko "$t : notes de release vides ou en échec : $notes"; notes_ko=1
  fi
done < <(git tag -l 'v*')
if ((nb_tags == 0)); then
  ok "aucun tag de version (clone sans tags)"
elif ((!notes_ko)); then
  ok "$nb_tags tag(s) de version : notes de release produites"
fi
# Longueur en caractères : locale UTF-8 requise
if [[ "$(LC_ALL=C.UTF-8 bash -c 'x=é; echo ${#x}')" != 1 ]]; then
  ko "locale C.UTF-8 indisponible : longueur des titres de release non contrôlable"
else
  nb_versions=0
  notes_ko=0
  while IFS= read -r v; do
    [[ "$(version_comparer "v$v" "$NOTES_VERSION_CONVENTION")" == 1 ]] || continue
    nb_versions=$((nb_versions + 1))
    if ! notes="$("$NOTES_RELEASE" "v$v" 2>&1)" || [[ -z "$notes" ]]; then
      ko "CHANGELOG.md [$v] : notes de release vides ou en échec : $notes"; notes_ko=1
      continue
    fi
    titre="$("$NOTES_RELEASE" --titre "v$v")"
    phrase="${titre#"v$v — "}"
    longueur="$(LC_ALL=C.UTF-8 bash -c 'echo ${#1}' _ "$phrase")"
    if [[ "$titre" == "v$v" || -z "$phrase" ]]; then
      ko "CHANGELOG.md [$v] : chapeau absent (première phrase courte attendue, titre de la release)"; notes_ko=1
    elif [[ "$phrase" =~ ^[-*#\>] ]]; then
      ko "CHANGELOG.md [$v] : le chapeau doit être un paragraphe de texte, pas « ${phrase:0:20}… »"; notes_ko=1
    elif ((longueur > TITRE_MAX)); then
      ko "CHANGELOG.md [$v] : première phrase du chapeau de $longueur caractères (max $TITRE_MAX) : « $phrase »"; notes_ko=1
    fi
  done < <(sed -nE 's/^## \[([0-9]+\.[0-9]+\.[0-9]+)\]( - .*)?$/\1/p' CHANGELOG.md)
  ((notes_ko)) || ok "$nb_versions version(s) du CHANGELOG postérieure(s) à $NOTES_VERSION_CONVENTION contrôlée(s)"
fi

# 3. docker compose config pour chaque environnement (dont l'exemple), pour chaque mode TLS et pour chaque
#    mode d'exposition ; tous les profils actifs (--profile '*') : services à profil, comme sonarqube-mcp,
#    contrôlés aussi
section "docker compose config"
shopt -s nullglob
tls_modes=(compose/tls/*.yml)
shopt -u nullglob
tls_modes=("${tls_modes[@]##*/}") tls_modes=("${tls_modes[@]%.yml}")
shopt -s nullglob
expositions=(compose/exposition/*.yml)
shopt -u nullglob
expositions=("${expositions[@]##*/}") expositions=("${expositions[@]%.yml}")
# Variables obligatoires d'un mode, absentes de l'exemple (lignes commentées) : valeurs de test
# fournies quand un mode est imposé (ACME_EMAIL : TLS_MODE=letsencrypt)
VARS_MODE_TLS=(ACME_EMAIL=verify@devops-platform.test)
# Variables obligatoires d'EXPOSITION=frontal (docs/frontal.md), absentes de l'exemple : valeurs de test
VARS_FRONTAL=(FRONTAL_SUBNET=172.31.253.0/29 FRONTAL_IP=172.31.253.2 FRONTAL_IP_TRAEFIK=172.31.253.3)
# Combinaisons admises par make check-env : en frontal, TLS_MODE custom ou letsencrypt (ACME_CHALLENGE=tls)
combinaison_admise() { # <TLS_MODE> <EXPOSITION>
  [[ "$2" != frontal || "$1" != none ]]
}
# Variables imposées pour un TLS_MODE et une EXPOSITION (vides : valeurs du fichier) → VARIABLES_CIBLE
variables_cible() { # <TLS_MODE ou vide> <EXPOSITION ou vide>
  VARIABLES_CIBLE=()
  if [[ -n "$1" ]]; then VARIABLES_CIBLE+=(TLS_MODE="$1" "${VARS_MODE_TLS[@]}"); fi
  if [[ "$2" == frontal ]]; then
    VARIABLES_CIBLE+=(EXPOSITION=frontal "${VARS_FRONTAL[@]}")
    if [[ "$1" == letsencrypt ]]; then VARIABLES_CIBLE+=(ACME_CHALLENGE=tls); fi
  elif [[ -n "$2" ]]; then
    VARIABLES_CIBLE+=(EXPOSITION="$2")
  fi
}
if [[ -f compose.yml ]]; then
  shopt -s nullglob dotglob
  env_files=(envs/*.env envs/.env.example)
  shopt -u dotglob
  ((${#env_files[@]})) || ko "aucun fichier dans envs/"
  for f in "${env_files[@]}"; do
    if docker compose --env-file "$f" -f compose.yml --profile '*' config -q; then ok "$f"; else ko "$f"; fi
  done
  # Chaque overlay de mode TLS (compose/tls/<mode>.yml et compose/tls/<brique>/<mode>.yml), sur l'exemple
  for mode in "${tls_modes[@]}"; do
    if env "${VARS_MODE_TLS[@]}" TLS_MODE="$mode" docker compose --env-file envs/.env.example -f compose.yml --profile '*' config -q; then
      ok "envs/.env.example, TLS_MODE=$mode"
    else
      ko "envs/.env.example, TLS_MODE=$mode"
    fi
  done
  # Chaque overlay de mode d'exposition (compose/exposition/<mode>.yml) avec chaque mode TLS admis
  for expo in "${expositions[@]}"; do
    for mode in "${tls_modes[@]}"; do
      combinaison_admise "$mode" "$expo" || continue
      variables_cible "$mode" "$expo"
      if env "${VARIABLES_CIBLE[@]}" docker compose --env-file envs/.env.example -f compose.yml --profile '*' config -q; then
        ok "envs/.env.example, TLS_MODE=$mode, EXPOSITION=$expo"
      else
        ko "envs/.env.example, TLS_MODE=$mode, EXPOSITION=$expo"
      fi
    done
  done
  # Entrypoint de sonarqube en TLS_MODE=custom (compose/tls/sonarqube/custom.yml) : les options de l'image
  # (agent du plugin branch) sont complétées dans le conteneur, jamais interpolées (vidées) par Compose
  if [[ -f compose/tls/sonarqube/custom.yml ]]; then
    rendu="$(TLS_MODE=custom docker compose --env-file envs/.env.example -f compose.yml config sonarqube 2>/dev/null || true)"
    # shellcheck disable=SC2016 # motifs littéraux ($$ = échappement Compose)
    if grep -qF '"$${SONAR_WEB_JAVAADDITIONALOPTS:-} ' <<<"$rendu" \
        && grep -qF '"$${SONAR_CE_JAVAADDITIONALOPTS:-} ' <<<"$rendu"; then
      ok "sonarqube, TLS_MODE=custom : options JVM de l'image conservées"
    else
      ko "sonarqube, TLS_MODE=custom : SONAR_{WEB,CE}_JAVAADDITIONALOPTS interpolées par Compose (écrire \$\${…})"
    fi
  fi
  # Chaque challenge ACME de TLS_MODE=letsencrypt (config/traefik/acme-<challenge>.env), sur l'exemple
  shopt -s nullglob
  for c in config/traefik/acme-*.env; do
    c="${c##*/acme-}" c="${c%.env}"
    if env "${VARS_MODE_TLS[@]}" TLS_MODE=letsencrypt ACME_CHALLENGE="$c" \
        docker compose --env-file envs/.env.example -f compose.yml config -q; then
      ok "envs/.env.example, TLS_MODE=letsencrypt, ACME_CHALLENGE=$c"
    else
      ko "envs/.env.example, TLS_MODE=letsencrypt, ACME_CHALLENGE=$c"
    fi
  done
  shopt -u nullglob
else
  ok "pas encore de compose.yml"
fi

# 3 bis. Profils de dimensionnement : chacun se résout dans compose et tous définissent les mêmes clés
#        (une clé absente ferait échouer le reconfigure GitLab au démarrage, invisible pour `config`)
section "profils de dimensionnement"
shopt -s nullglob
profile_files=(config/profiles/*.env)
shopt -u nullglob
if [[ -f compose.yml ]] && ((${#profile_files[@]})); then
  ref_keys="$(grep -oE '^[A-Z][A-Z0-9_]*=' "${profile_files[0]}" | sort)"
  for f in "${profile_files[@]}"; do
    p="$(basename "$f" .env)"
    if PLATFORM_PROFILE="$p" docker compose --env-file envs/.env.example -f compose.yml config -q; then
      ok "$p : compose"
    else
      ko "$p : compose"
    fi
    keys="$(grep -oE '^[A-Z][A-Z0-9_]*=' "$f" | sort)"
    if [[ "$keys" == "$ref_keys" ]]; then
      ok "$p : mêmes clés que ${profile_files[0]}"
    else
      ko "$p : clés différentes de ${profile_files[0]} : $(comm -3 <(echo "$ref_keys") <(echo "$keys") | tr -d '=\t' | paste -sd ' ' -)"
    fi
  done
else
  ok "aucun profil"
fi

# 3 ter. Configuration Loki de chaque environnement (rétention, -verify-config avec l'image résolue).
#        Télécharge l'image Loki à la première exécution (accès au registre requis).
section "configuration Loki"
if [[ -f compose.yml ]]; then
  shopt -s nullglob dotglob
  env_files=(envs/*.env envs/.env.example)
  shopt -u nullglob dotglob
  for f in "${env_files[@]}"; do
    if msg="$(scripts/check-loki-config.sh "$f" 2>&1)"; then ok "${msg##*$'\n'}"; else echo "$msg"; ko "$f : Loki"; fi
  done
else
  ok "pas encore de compose.yml"
fi

# 3 quater. Ports publiés, par mode d'exposition. En directe : seuls 80 (et 443, TLS) via Traefik et le
#           SSH GitLab ; le web passe par Traefik (routage par hostname). En frontal : le SSH GitLab seul
#           (80 et 443 de l'hôte appartiennent au frontal, docs/frontal.md), entrypoint web de Traefik
#           limité à la boucle locale et PROXY protocol configuré. Liste blanche service:publié:cible,
#           contrôlée pour chaque environnement et pour chaque mode TLS et d'exposition (sur l'exemple) ;
#           `*` = port publié libre (GITLAB_SSH_PORT). `expose` ne publie rien (non contrôlé).
#           Un network_mode host, service:… ou container:… contournerait la liste : refusé.
section "ports publiés"
# traefik:443:443 : HTTPS (TLS_MODE custom ou letsencrypt, overlay compose/tls/<mode>.yml)
PORTS_AUTORISES_DIRECTE=(traefik:80:80 traefik:443:443 'gitlab:*:22')
PORTS_AUTORISES_FRONTAL=('gitlab:*:22')
# Cible : <fichier env>[|<TLS_MODE imposé>|<EXPOSITION imposée>] → CIBLE_FICHIER, CIBLE_TLS, CIBLE_EXPO
# et CIBLE_LIBELLE (sections 3 quater à sexies)
decouper_cible() { # <cible>
  IFS='|' read -r CIBLE_FICHIER CIBLE_TLS CIBLE_EXPO <<<"$1"
  CIBLE_LIBELLE="$CIBLE_FICHIER"
  if [[ -n "$CIBLE_TLS" ]]; then CIBLE_LIBELLE+=", TLS_MODE=$CIBLE_TLS"; fi
  if [[ -n "$CIBLE_EXPO" ]]; then CIBLE_LIBELLE+=", EXPOSITION=$CIBLE_EXPO"; fi
}
# Configuration résolue d'une cible (sections 3 quater à sexies)
config_cible() { # <cible>
  decouper_cible "$1"
  variables_cible "$CIBLE_TLS" "$CIBLE_EXPO"
  env "${VARIABLES_CIBLE[@]}" docker compose --env-file "$CIBLE_FICHIER" -f compose.yml --profile '*' config 2>/dev/null
}
# Montages d'une configuration résolue (entrée standard), une ligne service:source:cible. Sortie
# normalisée : clés de service à 4 espaces, éléments à 6, champs à 8.
montages_config() {
  awk '
    function sortir() { if (src != "" || dst != "") print service ":" src ":" dst; src = dst = "" }
    /^[^ ]/ { sortir(); dans_services = ($0 == "services:"); dans_vol = 0; next }
    !dans_services { next }
    /^  [^ ]/ { sortir(); service = $1; sub(/:$/, "", service); dans_vol = 0; next }
    /^    [^ ]/ { sortir(); dans_vol = ($1 == "volumes:"); next }
    dans_vol && /^      - / { sortir() }
    dans_vol && /^ +(- )?source:/ { src = $NF }
    dans_vol && /^ +(- )?target:/ { dst = $NF }
    END { sortir() }
  '
}
port_autorise() { # <service:publié:cible>
  local a
  for a in "${PORTS_AUTORISES[@]}"; do
    # shellcheck disable=SC2053 # motif voulu : `*` de la liste blanche
    [[ "$1" == $a ]] && return 0
  done
  return 1
}
if [[ -f compose.yml ]]; then
  # Cibles : chaque environnement, puis l'exemple dans chaque mode TLS (exposition du fichier : directe),
  # et dans chaque mode TLS admis de chaque autre mode d'exposition
  cibles=("${env_files[@]}")
  for mode in "${tls_modes[@]}"; do cibles+=("envs/.env.example|$mode|"); done
  for expo in "${expositions[@]}"; do
    [[ "$expo" == directe ]] && continue
    for mode in "${tls_modes[@]}"; do
      if combinaison_admise "$mode" "$expo"; then cibles+=("envs/.env.example|$mode|$expo"); fi
    done
  done
  for cible in "${cibles[@]}"; do
    decouper_cible "$cible"
    f="$CIBLE_LIBELLE"
    # Liste blanche du mode d'exposition effectif (imposé, sinon celui du fichier)
    expo="${CIBLE_EXPO:-$(env_valeur "$CIBLE_FICHIER" EXPOSITION)}"
    if [[ "${expo:-directe}" == frontal ]]; then
      PORTS_AUTORISES=("${PORTS_AUTORISES_FRONTAL[@]}")
    else
      PORTS_AUTORISES=("${PORTS_AUTORISES_DIRECTE[@]}")
    fi
    # Sortie normalisée : service à 2 espaces, `ports:` / `network_mode:` à 4, éléments `- ` à 6,
    # champs `target:` / `published:` à 8
    if ! config="$(config_cible "$cible")"; then
      ko "$f : configuration illisible"; continue
    fi
    mapfile -t publies < <(awk '
      function sortir() { if (cible != "") print service ":" (publie == "" ? "?" : publie) ":" cible; cible = publie = "" }
      /^[^ ]/ { sortir(); dans_services = ($0 == "services:"); dans_ports = 0; next }
      !dans_services { next }
      /^  [^ ]/ { sortir(); service = $1; sub(/:$/, "", service); dans_ports = 0; next }
      /^    [^ ]/ { sortir(); dans_ports = ($1 == "ports:"); next }
      dans_ports && /^      - / { sortir() }
      dans_ports && /^ +(- )?target:/ { cible = $NF }
      dans_ports && /^ +(- )?published:/ { publie = $NF; gsub(/"/, "", publie) }
      END { sortir() }
    ' <<< "$config")
    mapfile -t modes < <(awk '
      /^[^ ]/ { dans_services = ($0 == "services:"); next }
      dans_services && /^  [^ ]/ { service = $1; sub(/:$/, "", service); next }
      dans_services && /^    network_mode:/ { print service ":" $2 }
    ' <<< "$config")
    if ((${#publies[@]} == 0)); then
      ko "$f : aucun port publié lu (format de docker compose config inattendu ?)"; continue
    fi
    interdits=()
    for p in "${publies[@]}"; do
      port_autorise "$p" || interdits+=("$p")
    done
    for m in "${modes[@]}"; do
      [[ "${m#*:}" =~ ^(host|service:|container:) ]] && interdits+=("network_mode ${m}")
    done
    # Frontal : entrypoint web sur la boucle locale seulement, en-tête PROXY honoré du seul frontal
    if [[ "${expo:-directe}" == frontal ]]; then
      grep -qxE ' +TRAEFIK_ENTRYPOINTS_WEB_ADDRESS: "?127\.0\.0\.1:80"?' <<< "$config" \
        || interdits+=("entrypoint web de traefik hors boucle locale")
      grep -qE '^ +TRAEFIK_ENTRYPOINTS_WEBSECURE_PROXYPROTOCOL_TRUSTEDIPS: "?[0-9]' <<< "$config" \
        || interdits+=("PROXY protocol de websecure non configuré")
    fi
    if ((${#interdits[@]})); then
      ko "$f : exposition hors liste autorisée (${PORTS_AUTORISES[*]}) : ${interdits[*]}"
    else
      ok "$f : ${publies[*]}"
    fi
  done
else
  ok "pas encore de compose.yml"
fi

# 3 quinquies. Accès au socket Docker : seuls les proxys filtrants (socket-proxy-<client>) et les
#              services hors périmètre (gitlab-runner, portainer) montent un socket Docker (cible ou
#              source contenant docker.sock, ou /run, /var/run, /run/user/<uid> entiers). Un proxy par
#              client (PROXYS_ATTENDUS), chacun seul avec son client sur son réseau dédié
#              socket-proxy-<client>, interne. Liste blanche par client : options du proxy limitées à
#              OPTIONS_PROXY (aucune méthode d'écriture, ni liste par labels, ni socket ou bind mount),
#              `-allowfrom` réduit à son client, aucune variable SP_*, lecture des logs réservée à
#              LOGS_AUTORISES. Mêmes cibles que la section précédente.
section "accès au socket Docker"
SOCKET_AUTORISES=(gitlab-runner portainer 'socket-proxy-?*')
PROXYS_ATTENDUS=(socket-proxy-traefik socket-proxy-promtail)
LOGS_AUTORISES=(socket-proxy-promtail)
# Options admises dans le `command` d'un proxy (-allowGET et -allowHEAD : lecture seule)
OPTIONS_PROXY=(-listenip -allowfrom -allowGET -allowHEAD -allowhealthcheck -watchdoginterval
  -stoponwatchdog -shutdowngracetime -loglevel -logjson)
dans_liste() { # <valeur> <motifs…>
  local v="$1" e; shift
  # shellcheck disable=SC2053 # motif voulu : `*` des listes
  for e in "$@"; do [[ "$v" == $e ]] && return 0; done
  return 1
}
if [[ -f compose.yml ]]; then
  for cible in "${cibles[@]}"; do
    decouper_cible "$cible"
    f="$CIBLE_LIBELLE"
    if ! config="$(config_cible "$cible")"; then
      ko "$f : configuration illisible"; continue
    fi
    # Montages (service:source:cible), réseaux (service:clé), réseaux internes (clé), arguments
    # (service<TAB>argument) et variables (service<TAB>clé) des proxys. Sortie normalisée : clés de
    # service à 4 espaces, éléments à 6, champs à 8.
    mapfile -t montages < <(montages_config <<< "$config")
    mapfile -t reseaux < <(awk '
      /^[^ ]/ { dans_services = ($0 == "services:"); dans_net = 0; next }
      !dans_services { next }
      /^  [^ ]/ { service = $1; sub(/:$/, "", service); dans_net = 0; next }
      /^    [^ ]/ { dans_net = ($1 == "networks:"); next }
      dans_net && /^      [^ -]/ { r = $1; sub(/:$/, "", r); print service ":" r }
    ' <<< "$config")
    mapfile -t internes < <(awk '
      /^[^ ]/ { dans = ($0 == "networks:"); next }
      dans && /^  [^ ]/ { reseau = $1; sub(/:$/, "", reseau); next }
      dans && /^    internal: true$/ { print reseau }
    ' <<< "$config")
    mapfile -t parametres < <(awk '
      /^[^ ]/ { dans_services = ($0 == "services:"); cle = ""; next }
      !dans_services { next }
      /^  [^ ]/ { service = $1; sub(/:$/, "", service); cle = ""; next }
      service !~ /^socket-proxy/ { next }
      /^    [^ ]/ { cle = $1; sub(/:.*$/, "", cle); next }
      cle == "command" && /^      - / { a = $0; sub(/^      - /, "", a); gsub(/^["\x27]|["\x27]$/, "", a); print service "\t" a }
      cle == "environment" && /^      [^ ]/ { v = $1; sub(/:$/, "", v); print service "\tenv:" v }
    ' <<< "$config")
    if ((${#montages[@]} == 0 || ${#reseaux[@]} == 0)); then
      ko "$f : aucun montage ou réseau lu (format de docker compose config inattendu ?)"; continue
    fi
    interdits=()
    for m in "${montages[@]}"; do
      s="${m%%:*}" reste="${m#*:}" src="${reste%%:*}" dst="${reste#*:}"
      if [[ "$src" == *docker.sock* || "$dst" == *docker.sock* || "$src" =~ ^/(var/)?run/?$ \
            || "$src" =~ ^/run/user/[0-9]+/?$ ]]; then
        dans_liste "$s" "${SOCKET_AUTORISES[@]}" || interdits+=("socket monté par $s ($src)")
      fi
    done
    # Membres de chaque réseau socket-proxy* : le proxy et son client (traefik pour socket-proxy-traefik)
    for r in "${reseaux[@]}"; do
      s="${r%%:*}" n="${r#*:}"
      if [[ "$n" == socket-proxy* ]]; then
        [[ "$s" == "$n" || "$s" == "${n#socket-proxy-}" ]] || interdits+=("$s sur le réseau $n")
      elif [[ "$s" == socket-proxy* ]]; then
        interdits+=("$s sur le réseau $n")
      fi
    done
    for p in "${PROXYS_ATTENDUS[@]}"; do
      client="${p#socket-proxy-}"
      dans_liste "$p:$p" "${reseaux[@]}" || interdits+=("$p absent ou hors du réseau $p")
      dans_liste "$client:$p" "${reseaux[@]}" || interdits+=("$client hors du réseau $p")
    done
    # Tout réseau socket-proxy* déclaré par un service est interne
    for r in "${reseaux[@]}"; do
      n="${r#*:}"
      [[ "$n" == socket-proxy* ]] && ! dans_liste "$n" "${internes[@]}" \
        && interdits+=("réseau $n non interne")
    done
    # Liste blanche de chaque proxy
    declare -A allowfrom=()
    for l in "${parametres[@]}"; do
      s="${l%%$'\t'*}" a="${l#*$'\t'}"
      case "$a" in
        env:SP_*) interdits+=("$s : variable ${a#env:} (configuration du proxy par command uniquement)") ;;
        env:*) ;;
        -allowfrom=*) allowfrom[$s]+="${a#-allowfrom=} " ;;
        *)
          dans_liste "${a%%=*}" "${OPTIONS_PROXY[@]}" || interdits+=("$s : option ${a%%=*} non admise")
          if [[ "$a" == -allow* && "$a" == *logs* ]] && ! dans_liste "$s" "${LOGS_AUTORISES[@]}"; then
            interdits+=("$s : lecture des logs autorisée")
          fi
          ;;
      esac
    done
    # Un seul client par proxy : celui que désigne son nom
    for s in $(printf '%s\n' "${reseaux[@]%%:*}" | grep '^socket-proxy' | sort -u); do
      [[ "${allowfrom[$s]:-}" == "${s#socket-proxy-} " ]] \
        || interdits+=("$s : -allowfrom=${allowfrom[$s]:-(absent) }au lieu de -allowfrom=${s#socket-proxy-}")
    done
    unset allowfrom
    mapfile -t interdits < <(printf '%s\n' "${interdits[@]}" | sed '/^$/d' | sort -u)
    if ((${#interdits[@]})); then
      ko "$f : $(printf '%s ; ' "${interdits[@]}" | sed 's/ ; $//')"
    else
      ok "$f : socket monté par ${SOCKET_AUTORISES[*]} au plus ; ${PROXYS_ATTENDUS[*]} seuls avec leur client sur leur réseau interne ; logs : ${LOGS_AUTORISES[*]}"
    fi
  done
else
  ok "pas encore de compose.yml"
fi

# 3 sexies. Configuration copiée sur l'hôte d'une instance distante (scripts/lib/config-montee.sh) :
#           chaque montage de ${PLATFORM_CONFIG_DIR}/… figure dans CONFIG_MONTEE (service attendu :
#           SERVICE_CONFIG) ou dans CONFIG_MONTEE_CUSTOM ; sinon la source manque sur le serveur
#           (create_host_path: false) et le service ne démarre pas. Aucun montage direct de config/
#           (non copié en distant). Chaque entrée des listes est montée et existe dans config/.
#           PLATFORM_CONFIG_DIR et PLATFORM_CA_DIR remplacés par des sentinelles. Mêmes cibles que
#           les sections précédentes.
section "configuration copiée sur l'hôte"
SENTINELLE_CONFIG=/verify-platform-config
SENTINELLE_CA=/verify-platform-ca
if [[ -f compose.yml ]]; then
  declare -A montees=()
  for cible in "${cibles[@]}"; do
    decouper_cible "$cible"
    f="$CIBLE_LIBELLE"
    if ! config="$(PLATFORM_CONFIG_DIR="$SENTINELLE_CONFIG" PLATFORM_CA_DIR="$SENTINELLE_CA" \
        config_cible "$cible")"; then
      ko "$f : configuration illisible"; continue
    fi
    mapfile -t montages < <(montages_config <<< "$config")
    interdits=() nb=0
    for m in "${montages[@]}"; do
      s="${m%%:*}" reste="${m#*:}" src="${reste%%:*}"
      if [[ "$src" == "$ROOT/config" || "$src" == "$ROOT/config/"* ]]; then
        interdits+=("$s monte ${src#"$ROOT"/} sans \${PLATFORM_CONFIG_DIR} ni \${PLATFORM_CA_DIR}")
        continue
      fi
      [[ "$src" == "$SENTINELLE_CONFIG/"* ]] || continue
      chemin="${src#"$SENTINELLE_CONFIG"/}" nb=$((nb + 1))
      montees[$chemin]=1
      if dans_liste "$chemin" "${CONFIG_MONTEE_CUSTOM[@]}"; then continue; fi
      if ! dans_liste "$chemin" "${CONFIG_MONTEE[@]}"; then
        interdits+=("$chemin (monté par $s) absent de CONFIG_MONTEE")
      elif [[ "${SERVICE_CONFIG[$chemin]:-}" != "$s" ]]; then
        interdits+=("$chemin monté par $s, SERVICE_CONFIG : ${SERVICE_CONFIG[$chemin]:-aucun}")
      fi
    done
    if ((nb == 0)); then
      ko "$f : aucun montage de \${PLATFORM_CONFIG_DIR} lu (format de docker compose config inattendu ?)"
    elif ((${#interdits[@]})); then
      ko "$f : ${interdits[*]} (scripts/lib/config-montee.sh)"
    else
      ok "$f : $nb montage(s) copiés sur l'hôte"
    fi
  done
  # Entrées des listes : montées par au moins une cible, présentes dans config/, SERVICE_CONFIG complet
  orphelins=()
  for chemin in "${CONFIG_MONTEE[@]}" "${CONFIG_MONTEE_CUSTOM[@]}"; do
    [[ -n "${montees[$chemin]:-}" ]] || orphelins+=("$chemin non monté")
  done
  for chemin in "${CONFIG_MONTEE[@]}"; do
    [[ -e "config/$chemin" ]] || orphelins+=("config/$chemin introuvable")
  done
  for chemin in "${!SERVICE_CONFIG[@]}"; do
    dans_liste "$chemin" "${CONFIG_MONTEE[@]}" || orphelins+=("SERVICE_CONFIG[$chemin] hors CONFIG_MONTEE")
  done
  if ((${#orphelins[@]})); then
    ko "scripts/lib/config-montee.sh : ${orphelins[*]}"
  else
    ok "scripts/lib/config-montee.sh : ${#CONFIG_MONTEE[@]} + ${#CONFIG_MONTEE_CUSTOM[@]} entrée(s) montée(s)"
  fi
else
  ok "pas encore de compose.yml"
fi

# 3 septies. Politique de redémarrage : chaque service en `restart: unless-stopped` (relancé s'il plante,
#            laissé arrêté au démarrage du serveur après un stop ; docs/serveur.md, reprise après
#            interruption). Un service sans clé restart est signalé. Mêmes cibles que la section 3 quater.
section "politique de redémarrage"
if [[ -f compose.yml ]]; then
  for cible in "${cibles[@]}"; do
    decouper_cible "$cible"
    if ! config="$(config_cible "$cible")"; then
      ko "$CIBLE_LIBELLE : configuration illisible"; continue
    fi
    # Une ligne service:politique (vide si absente). Clés de service à 2 espaces, champs à 4.
    mapfile -t ecarts < <(awk '
      function sortir() { if (service != "" && politique != "unless-stopped") print service ":" politique; service = "" }
      /^[^ ]/ { sortir(); dans_services = ($0 == "services:"); next }
      !dans_services { next }
      /^  [^ ]/ { sortir(); service = $1; sub(/:$/, "", service); politique = ""; next }
      /^    restart:/ { politique = $2 }
      END { sortir() }
    ' <<<"$config")
    if ((${#ecarts[@]})); then
      ko "$CIBLE_LIBELLE : restart autre que unless-stopped (service:politique) : ${ecarts[*]}"
    else
      ok "$CIBLE_LIBELLE"
    fi
  done
else
  ok "pas encore de compose.yml"
fi

# 4. Chaque variable interpolée par compose est documentée dans envs/.env.example
#    ($${…} = échappement compose, ignoré ; minuscules = variables shell des healthchecks)
section "variables documentées"
if [[ -f compose.yml && -f envs/.env.example ]]; then
  # Variables interpolées, et sources `environment: <VAR>` des secrets (lues sans interpolation)
  mapfile -t compose_vars < <({
    grep -ohE '(^|[^$])\$\{[A-Z][A-Z0-9_]*' compose.yml compose/*.yml compose/tls/*.yml compose/tls/*/*.yml compose/exposition/*.yml | sed -E 's/.*\$\{//'
    awk '/^[^ ]/ { s = ($0 == "secrets:") } s && /^    environment: [A-Z]/ { print $2 }' compose.yml compose/*.yml compose/tls/*.yml compose/tls/*/*.yml compose/exposition/*.yml
  } | sort -u)
  missing=0
  for v in "${compose_vars[@]}"; do
    # Variables internes : fournie par Compose / définie par le garde-fou de lancement (section 6 bis) /
    # positionnées par scripts/instance.sh (copies de config/ et de la CA sur l'hôte d'une instance distante,
    # activation du serveur MCP SonarQube)
    case "$v" in
      COMPOSE_PROJECT_NAME | PLATFORM_GARDE_FOU | PLATFORM_CONFIG_DIR | PLATFORM_CA_DIR | PLATFORM_SONARQUBE_MCP_ACTIF) continue ;;
    esac
    grep -qE "^#?${v}=" envs/.env.example || { ko "$v absente de envs/.env.example"; missing=1; }
  done
  ((missing)) || ok "${#compose_vars[@]} variable(s) (dont 5 internes)"
else
  ok "pas encore de compose.yml"
fi

# 5. Images épinglées : délégué à scripts/check-images.sh (sans Docker, également lancé par la CI)
section "images épinglées"
scripts/check-images.sh || ko "images épinglées (voir ci-dessus)"

# 6. Noms de conteneurs : Compose les attribue, les scripts ciblent les services
#    (`docker compose exec <service>`). Commentaires ignorés ; `docker run` et `docker inspect <id>` admis.
section "noms de conteneurs"
if [[ -f compose.yml ]] && grep -nE '^[[:space:]]*container_name:' compose.yml compose/*.yml compose/tls/*.yml compose/tls/*/*.yml compose/exposition/*.yml; then
  ko "nom de conteneur fixé dans un fichier compose (voir ci-dessus)"
else
  ok "aucun nom fixé dans les fichiers compose"
fi
mapfile -t cible_files < <(git ls-files --cached --others --exclude-standard 'scripts/*.sh' Makefile)
# Exception : ligne marquée `check-noms: id` (conteneurs désignés par leur identifiant)
if ((${#cible_files[@]})) && grep -nE '^[^#]*\bdocker (container )?(exec|logs|cp|restart|stop|start|kill|rm)\b' \
    "${cible_files[@]}" | grep -v 'check-noms: id'; then
  ko "conteneur ciblé par son nom (voir ci-dessus) : passer par docker compose <commande> <service>"
else
  ok "${#cible_files[@]} fichier(s) (scripts, Makefile) : services ciblés par compose"
fi

# 6 bis. Garde-fou de lancement : un module seul ou un autre nom de projet doit être refusé au
#        chargement (conteneurs en double sur les volumes de l'instance). Variables du shell neutralisées ;
#        un refus ne compte que s'il vient du garde-fou (motif attendu dans la sortie).
section "garde-fou de lancement"
if [[ -f compose.yml ]]; then
  compose_propre() { env -u COMPOSE_PROJECT_NAME -u PLATFORM_GARDE_FOU docker compose --env-file envs/.env.example "$@" config -q 2>&1; }
  refus_attendu() { # <motif> <description> <arguments compose…>
    local motif="$1" desc="$2" sortie; shift 2
    if sortie="$(compose_propre "$@")"; then
      ko "$desc : accepté (refus attendu)"
    elif grep -q -- "$motif" <<<"$sortie"; then
      ok "$desc : refusé"
    else
      ko "$desc : refusé pour une autre raison : $sortie"
    fi
  }
  if sortie="$(compose_propre)"; then ok "compose.yml : accepté"; else ko "compose.yml : refusé : $sortie"; fi
  for f in compose/*.yml compose/tls/*.yml compose/tls/*/*.yml compose/exposition/*.yml; do
    m="$(basename "$f" .yml)"
    case "$f" in
      compose/tls/*/*) m="tls-$(basename "$(dirname "$f")")-$m" ;;
      compose/tls/*) m="tls-$m" ;;
      compose/exposition/*) m="exposition-$m" ;;
    esac
    grep -qE "^x-garde-fou-${m}: \"\\$\{PLATFORM_GARDE_FOU:\?" "$f" || ko "$f : extension x-garde-fou-${m} absente"
    refus_attendu "PLATFORM_GARDE_FOU" "$f seul" -f "$f"
  done
  refus_attendu "projet-autorise/devops-platform-garde-fou-test.env" "-p devops-platform-garde-fou-test" \
    -p devops-platform-garde-fou-test
  # Entrées d'include (chemin simple ou liste de chemins fusionnés)
  nb_includes="$(grep -cE '^  - path:' compose.yml)"
  # shellcheck disable=SC2016 # ${COMPOSE_PROJECT_NAME} littéral, interpolé par Compose
  nb_gardes="$(grep -cxF '    env_file: compose/projet-autorise/${COMPOSE_PROJECT_NAME}.env' compose.yml)"
  if ((nb_includes == nb_gardes)); then
    ok "$nb_includes include(s) avec env_file compose/projet-autorise/\${COMPOSE_PROJECT_NAME}.env"
  else
    ko "compose.yml : $((nb_includes - nb_gardes)) include(s) sans env_file du garde-fou"
  fi
  if grep -nE '^#?[[:space:]]*PLATFORM_GARDE_FOU=' envs/.env.example; then
    ko "envs/.env.example définit PLATFORM_GARDE_FOU (neutraliserait le garde-fou des modules)"
  fi
else
  ok "pas encore de compose.yml"
fi

# 7. Secrets : délégué au garde-fou du repo (fichiers suivis et non suivis non ignorés)
section "secrets"
if scripts/check-secrets.sh; then ok "rien à signaler"; else ko "secrets (voir ci-dessus)"; fi

echo
if ((failed)); then echo "Vérification : ÉCHEC"; exit 1; fi
echo "Vérification : OK"
