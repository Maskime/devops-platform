# Montée de version des images

Chaque image de la plateforme est épinglée sur une version précise. Deux instances installées à des dates
différentes exécutent donc les mêmes versions. Ce document décrit comment faire évoluer ces versions sans
perte de données.

## Principe

- **Défaut du repo.** Chaque image compose est paramétrée par une variable `*_VERSION` dont la valeur par
  défaut figure dans le fichier compose (`image: gitlab/gitlab-ce:${GITLAB_VERSION:-19.6.2-ce.0}`) et,
  à l'identique, dans `envs/.env.example`.
- **Surcharge par instance.** Une instance peut fixer sa propre version dans `envs/<env>.env`
  (`GITLAB_VERSION=19.6.2-ce.0`). Une instance surchargée **ne suit plus** les défauts du repo : à chaque
  montée de version du repo, il faut mettre à jour ou retirer sa surcharge.
- **Garde-fous.** `scripts/check-images.sh` (lancé par `make verify`, `make check-images` et la CI à chaque
  push et PR) refuse une image compose non paramétrée, un défaut sans version `majeure.mineure` (`latest`,
  `17`, `lts`…), un défaut différent de celui de `envs/.env.example`, une image de script ou de pipeline
  GitLab non versionnée, un tag `latest` explicite et une version vide ou `latest` dans `envs/*.env`
  (fichiers absents en CI, contrôlés localement seulement). `make deploy` (cible `check-env`) refuse une version vide ou `latest` dans le fichier de l'instance.
- **Limite : les tags sont mutables.** Un éditeur peut republier un tag (`postgres:17.11` est reconstruit à
  chaque mise à jour de son image de base, `mc1arke/…` peut être republié). L'épinglage par tag garantit la
  **version applicative**, pas l'identité bit à bit. Pour cette dernière, épingler aussi le digest dans
  l'instance : `SONARQUBE_DB_VERSION=17.11@sha256:<digest>` (digest affiché par
  `docker buildx imagetools inspect postgres:17.11`).

## Inventaire

| Image | Variable | Contrainte de version | Releases |
|---|---|---|---|
| `gitlab/gitlab-ce` | `GITLAB_VERSION` | [chemin de mise à jour](#gitlab-ce) obligatoire | [GitLab releases](https://about.gitlab.com/releases/categories/releases/) |
| `gitlab/gitlab-runner` | `GITLAB_RUNNER_VERSION` | même `majeure.mineure` que GitLab | [gitlab-runner](https://gitlab.com/gitlab-org/gitlab-runner/-/releases) |
| `mc1arke/sonarqube-with-community-branch-plugin` | `SONARQUBE_VERSION` | tag publié par mc1arke (plugin compatible embarqué) | [plugin community branch](https://github.com/mc1arke/sonarqube-community-branch-plugin/releases) |
| `sonarsource/sonarqube-mcp` | `SONARQUBE_MCP_VERSION` | SonarQube Server ≥ 2025.1 ou Community Build ≥ 25.1 ; licence SSAL ([serveurs MCP](mcp.md)) | [sonarqube-mcp-server](https://github.com/SonarSource/sonarqube-mcp-server/releases) |
| `postgres` (base SonarQube) | `SONARQUBE_DB_VERSION` | majeure supportée par SonarQube | [Docker Hub](https://hub.docker.com/_/postgres) |
| `grafana/grafana` | `GRAFANA_VERSION` | — | [grafana](https://github.com/grafana/grafana/releases) |
| `grafana/loki` | `LOKI_VERSION` | configuration `config/loki/` | [loki](https://github.com/grafana/loki/releases) |
| `grafana/promtail` | `PROMTAIL_VERSION` | déprécié, 3.6.x = dernière (#35) | [loki](https://github.com/grafana/loki/releases) |
| `portainer/portainer-ce` | `PORTAINER_VERSION` | variante `-alpine` (healthcheck) | [portainer](https://github.com/portainer/portainer/releases) |
| `plantuml/plantuml-server` | `PLANTUML_VERSION` | variante `jetty-` | [plantuml-server](https://github.com/plantuml/plantuml-server/releases) |
| `nginx` (page d'accueil) | `HOME_VERSION` | variante `-alpine` (healthcheck) ; branche *stable* (version mineure paire) | [nginx](https://nginx.org/en/download.html) |
| `nginx` (relais de la [connexion automatique](sso.md#sonarqube) à SonarQube) | `SONARQUBE_SSO_VERSION` | variante `-alpine` (module njs, healthcheck) ; branche *stable* | [nginx](https://nginx.org/en/download.html) |
| `traefik` | `TRAEFIK_VERSION` | ≥ 3.6.1 pour Docker Engine 29 ; préfixe `v` | [traefik](https://github.com/traefik/traefik/releases) |
| `quay.io/oauth2-proxy/oauth2-proxy` | `OAUTH2_PROXY_VERSION` | variante `-alpine` (lanceur, healthcheck) ; préfixe `v` | [oauth2-proxy](https://github.com/oauth2-proxy/oauth2-proxy/releases) |
| `wollomatic/socket-proxy` | `SOCKET_PROXY_VERSION` | tag sans préfixe `v` ; listes blanches à revalider ([accès à l'API Docker](acces-docker.md)) | [socket-proxy](https://github.com/wollomatic/socket-proxy/releases) |

Images d'outillage, épinglées en dur dans les scripts (variables `*_IMAGE`, contrôlées par `scripts/check-images.sh`) :

| Image | Script | Usage |
|---|---|---|
| `koalaman/shellcheck` | `scripts/verify.sh` | lint des scripts |
| `cytopia/yamllint` | `scripts/verify.sh` | lint YAML (aucun tag versionné publié : figé par digest) |
| `rhysd/actionlint` | `scripts/verify.sh` | lint des workflows GitHub Actions (shellcheck des blocs `run:` inclus) |
| `alpine` | `scripts/bootstrap/gitlab.sh` | image par défaut des jobs du runner d'instance |
| `busybox` | `scripts/lib/images.sh` | lecture et écriture du marqueur d'instance sur l'hôte (`scripts/instance.sh`), sentinelles de l'isolation des projets co-localisés (`make smoke`), copie des volumes par `make backup` et `make restore` (`scripts/sauvegarde.sh`) |

`sonarsource/sonar-scanner-cli` est épinglée dans le pipeline du smoke test
(`scripts/smoke/projet/.gitlab-ci.yml`) et dans l'exemple de [`analyse-sonarqube.md`](analyse-sonarqube.md) :
les monter ensemble.

## Veille des versions (Renovate)

Renovate (instance self-hosted de l'opérateur, une exécution par nuit) ouvre une PR par nouvelle version :
chaque PR est relue et fusionnée à la main, puis suit la procédure ci-dessous. Configuration :
`renovate.json`.

- **Images compose** : le défaut `${<NOM>_VERSION:-<tag>}` du fichier compose et, dans la même PR, la ligne
  `#<NOM>_VERSION=` de `envs/.env.example` avec son commentaire `[optionnel — défaut : …]`. Les lignes de
  `envs/.env.example` sont repérées par un marqueur `# renovate: datasource=docker depName=<image>` placé
  au-dessus du commentaire « défaut » : **toute nouvelle image compose reçoit son marqueur**, avec le même
  nom d'image que dans le fichier compose (sinon les deux fichiers divergent et `scripts/check-images.sh`
  échoue).
- **Images d'outillage** (variables `*_IMAGE` des scripts), image du pipeline de smoke test et ses exemples
  dans `docs/`, actions GitHub (non majeures regroupées en une PR).
- `gitlab/gitlab-ce` et `gitlab/gitlab-runner` dans la même PR ; une **mineure** GitLab n'arrive qu'après
  approbation dans le Dependency Dashboard (issue du dépôt), comme toute **majeure** : vérifier d'abord le
  [chemin de mise à jour](#gitlab-ce).
- nginx : branche *stable* seulement. Digests (busybox, yamllint) : au plus une PR par mois.
- Une instance qui surcharge une version dans `envs/<env>.env` n'est pas suivie : sa surcharge reste à
  mettre à jour à la main. Le `CHANGELOG.md` est complété par l'opérateur à la release.

## Procédure générale

Les exemples se lancent depuis la racine du repo, avec :

```bash
ENV=<env>
# Commandes Compose sur l'instance, locale ou distante (DEPLOY_SSH) : docs/deploiement.md
dc() { scripts/instance.sh compose "$ENV" "$@"; }
# Commandes Docker sur l'hôte de l'instance : moteur local, ou contexte créé par make deploy
DK=(docker)                                 # distante : DK=(docker --context "devops-platform-$ENV")
SONARQUBE_URL=http://sonarqube.localhost   # SONARQUBE_EXTERNAL_URL de l'instance
SAUVEGARDES=~/sauvegardes/"$ENV"           # dumps PostgreSQL, sur le poste
```

Les redirections (`> fichier`, `< fichier`) lisent et écrivent sur le poste, y compris pour une
instance distante.

1. **Choisir la version.** Dernière version stable de l'éditeur (Docker Hub, releases GitHub), en lisant
   les notes de version de **chaque** version intermédiaire (ruptures, migrations, configuration).
   Respecter les contraintes de l'[inventaire](#inventaire) et les sections propres à chaque brique
   ci-dessous.
2. **Sauvegarder à froid** : `make backup ENV=<env>` (instance arrêtée le temps de l'archivage, puis
   redémarrée ; [Sauvegarde et restauration](sauvegarde.md)). Noter le répertoire affiché.
3. **Changer la version.**
   - Une instance seulement : modifier la variable dans `envs/<env>.env`.
   - Défaut du repo : modifier le défaut dans `compose/<module>.yml` **et** dans `envs/.env.example`, noter
     la montée dans `CHANGELOG.md` (avec les étapes manuelles éventuelles), puis `make verify`.
4. **Déployer** : `make deploy ENV=<env>` (télécharge l'image, recrée le conteneur, attend `healthy`).
   Exceptions : GitLab (une étape du chemin à la fois) et SonarQube (migration de schéma avant
   `make deploy`).
5. **Contrôler** : `dc ps` (tous `healthy`), connexion à l'interface, logs (`dc logs --tail 200 <service>`).

**Retour arrière.** Une version qui a migré des données (schéma GitLab, SonarQube, `grafana.db`,
Portainer…) ne peut pas être redescendue en changeant simplement le tag. Le retour arrière consiste à
remettre l'**ancien** tag (dans `envs/<env>.env` ou le compose) **et** à restaurer la sauvegarde, qui
refuse toute autre version que celle qu'elle a enregistrée :

```bash
make restore ENV=<env> SAUVEGARDE=<répertoire affiché par make backup> FORCER=1   # puis make deploy, enchaîné
```

## GitLab CE

GitLab impose un **chemin de mise à jour** : on ne saute pas de versions arbitrairement.

1. **Calculer le chemin** avec l'[Upgrade Path tool](https://gitlab-com.gitlab.io/support/toolbox/upgrade-path/)
   (édition CE, version actuelle → version cible). Il liste les **arrêts obligatoires** (*required stops*),
   décrits dans [Upgrade paths](https://docs.gitlab.com/update/upgrade_paths/). Lire les notes de version
   de chaque arrêt ([Upgrade notes](https://docs.gitlab.com/update/)).
2. **Vérifier qu'aucune migration en arrière-plan n'est en cours** (à refaire avant **chaque** étape) :

   ```bash
   dc exec gitlab gitlab-rails runner -e production \
     'puts Gitlab::Database::BackgroundMigration::BatchedMigration.queued.count'
   ```

   La commande doit afficher `0` (vue équivalente : *Admin → Monitoring → Background migrations*).
   Sinon, attendre ; ne jamais enchaîner une étape tant qu'il en reste.
3. **Sauvegarder** : `make backup ENV=<env>`. La sauvegarde comprend la configuration et les secrets
   (`gitlab-secrets.json`, volume `gitlab_config`) et ne se restaure que sur **exactement** la version
   qui l'a produite (contrôlé par `make restore`).

4. **Monter d'un arrêt** : `GITLAB_VERSION=<arrêt suivant>` puis `make deploy ENV=<env>`. Les migrations
   de schéma tournent au démarrage et peuvent être longues : suivre `dc logs -f gitlab`, **ne pas
   interrompre** le conteneur. Si `make deploy` expire (`--wait-timeout 900`) alors que les migrations
   avancent encore, attendre que `dc ps gitlab` passe `healthy` sans relancer.
5. **Reprendre au point 2** pour l'arrêt suivant, jusqu'à la version cible.
6. **PostgreSQL embarqué.** Si les notes de version d'un arrêt exigent une montée de la base embarquée,
   la lancer une fois l'arrêt atteint : `dc exec gitlab gitlab-ctl pg-upgrade` (sauvegarde préalable).
7. **Runner** : une fois GitLab à la version cible, aligner `GITLAB_RUNNER_VERSION` sur la même
   `majeure.mineure` (tag `v<version>`), puis `make deploy ENV=<env>` ; tant que le déploiement n'est
   pas fait, `make bootstrap` signale l'écart de version. L'enregistrement du runner est
   conservé dans le volume `gitlab_runner_config` ; une image auxiliaire personnalisée
   (`GITLAB_RUNNER_HELPER_IMAGE`) suit la nouvelle version sans relancer le bootstrap : le miroir
   éventuel doit publier le tag `v<version>` correspondant ([bootstrap](bootstrap.md#image-auxiliaire-des-jobs)).

**Retour arrière** : remettre la version de l'arrêt précédent, puis restaurer la sauvegarde prise à cette
version : `make restore ENV=<env> SAUVEGARDE=<répertoire> FORCER=1`.

## SonarQube

- **Version cible.** Le plugin community branch borne la version de SonarQube : la contrainte réelle est
  l'existence d'un tag `mc1arke/sonarqube-with-community-branch-plugin:<version>-community`, qui embarque un
  plugin compatible. Ne jamais remplacer l'image par `sonarqube` officielle.
- **Chemin.** Depuis une version antérieure à la dernière LTA (*Long-Term Active*), passer d'abord par
  cette LTA (documentation [SonarQube Community Build](https://docs.sonarsource.com/sonarqube-community-build/),
section *Server upgrade and maintenance*).
- **Base PostgreSQL.** Vérifier que la version de PostgreSQL utilisée est supportée par la version cible
  (voir [PostgreSQL](#postgresql-base-sonarqube)).

1. **Sauvegarder** : `make backup ENV=<env>` (base, données et versions d'image). Si une montée de
   version **majeure** de PostgreSQL suit, prendre en plus un dump logique de la base (SonarQube arrêté
   pour une copie cohérente), seul format relu par une autre majeure :

   ```bash
   mkdir -p -m 700 "$SAUVEGARDES"
   dc stop sonarqube
   dc exec -T sonarqube-db pg_dump -U sonar -Fc sonar > "$SAUVEGARDES/sonar-$(date +%F).dump"
   ```

2. **Renouveler le volume `sonarqube_extensions`.** Le plugin (`extensions/plugins/sonarqube-community-branch-plugin.jar`,
   chargé en `-javaagent`) vit dans ce volume, qui n'est rempli depuis l'image **qu'à sa création** : sans
   cette étape, l'ancien plugin est conservé et SonarQube démarre avec un plugin incompatible. Le volume ne
   contient que les plugins de l'image (un plugin installé à la main via le Marketplace serait perdu) ;
   **ne pas** toucher à `sonarqube_data` (qui contient aussi le [token
   d'analyse](bootstrap-sonarqube.md#token-danalyse)) ni `sonarqube_db`.

   ```bash
   dc rm -sf sonarqube
   "${DK[@]}" volume rm devops-platform_sonarqube_extensions
   ```

   `make restore` fait de même. Suppression structurelle de ce volume : #56.
3. **Changer `SONARQUBE_VERSION`**, puis démarrer SonarQube **sans** `make deploy` : tant que le schéma
   n'est pas migré, SonarQube reste en `DB_MIGRATION_NEEDED`, le healthcheck échoue et `make deploy`
   tomberait en erreur.

   ```bash
   dc up -d sonarqube
   curl -s "$SONARQUBE_URL/api/system/status"     # attendre "status":"DB_MIGRATION_NEEDED" (ou "UP")
   ```

4. **Migrer le schéma** : ouvrir `<SONARQUBE_EXTERNAL_URL>/setup`, ou
   `curl -s -X POST "$SONARQUBE_URL/api/system/migrate_db"`. Suivre `api/system/status`
   (`DB_MIGRATION_RUNNING` → `UP`) et `dc logs -f sonarqube`.
5. **Finaliser** : `make deploy ENV=<env>` une fois le statut `UP`. Les index Elasticsearch sont reconstruits
   au démarrage (`sonarqube_data`), ce qui peut prendre du temps sur une grosse instance.

**Retour arrière** : ancien tag, puis `make restore ENV=<env> SAUVEGARDE=<répertoire> FORCER=1`
(base, données, et `sonarqube_extensions` renouvelé). Sans sauvegarde `make backup`, depuis le dump
logique : renouveler `sonarqube_extensions` (point 2), puis :

```bash
dc rm -sf sonarqube
dc exec -T sonarqube-db sh -c 'dropdb -U sonar sonar && createdb -U sonar sonar'
dc exec -T sonarqube-db pg_restore -U sonar -d sonar < "$SAUVEGARDES/sonar-<date>.dump"
make deploy ENV=<env>
```

## Serveur MCP SonarQube

Sans état (aucun volume) : changer `SONARQUBE_MCP_VERSION` et `make deploy ENV=<env>`. Vérifier dans les
notes de version la compatibilité avec la version de SonarQube déployée et le nom des outils (le smoke
test appelle `search_my_sonarqube_projects`), puis `make smoke ENV=<env>`.

## PostgreSQL (base SonarQube)

- **Version mineure** (`17.11` → `17.12`) : changer `SONARQUBE_DB_VERSION`, `make deploy ENV=<env>`.
- **Version majeure** (`17` → `18`) : le répertoire de données n'est **pas** compatible entre majeures.
  Une sauvegarde `make backup` ne franchit pas une majeure (fichiers de données incompatibles, version
  refusée par `make restore`) : elle sert au retour arrière, le passage se fait par dump logique.
  Procédure : vérifier que la version de SonarQube la supporte (PostgreSQL 18 : SonarQube 26.8 et plus),
  `make backup`, `pg_dump` (voir SonarQube, point 1), arrêter la pile SonarQube
  (`dc rm -sf sonarqube sonarqube-db`), supprimer le volume (`"${DK[@]}" volume rm
  devops-platform_sonarqube_db`) **après** contrôle du dump, changer la version, démarrer
  `sonarqube-db` seul (`dc up -d sonarqube-db`), `pg_restore` (voir le retour arrière de SonarQube),
  puis `make deploy ENV=<env>`.
- **PostgreSQL 18 et plus** : l'image stocke ses données sous `/var/lib/postgresql/<majeure>/docker` et
  déclare le volume sur `/var/lib/postgresql`. Le montage actuel (`sonarqube_db:/var/lib/postgresql/data`
  dans `compose/sonarqube.yml`) doit passer à `sonarqube_db:/var/lib/postgresql` lors de cette montée.

## Grafana, Loki, Promtail

- **Grafana** migre sa base (`grafana.db`, volume `grafana_data`) au démarrage, sans retour possible :
  `make backup` obligatoire avant la montée. Le provisioning (`config/grafana/`) est relu à chaque démarrage.
- **Loki** : les notes de version peuvent imposer des changements de `config/loki/loki-config.yaml`
  (`schema_config`, options retirées). Valider la configuration avec la nouvelle image avant de déployer :
  `LOKI_VERSION=<version> scripts/check-loki-config.sh envs/<env>.env` (image et rétention de
  l'instance), ou à la main :
  `docker run --rm -v "$PWD/config/loki:/etc/loki:ro" grafana/loki:<version> -config.file=/etc/loki/loki-config.yaml -config.expand-env=true -verify-config`
  (`-config.expand-env=true` obligatoire : le fichier lit `LOKI_RETENTION_PERIOD`). Les logs ne sont
  sauvegardés qu'avec `make backup ENV=<env> AVEC_LOKI=1`.
- **Promtail** est déprécié par Grafana ; 3.6.x est la dernière version. Migration vers Alloy : #35.

## Portainer, PlantUML, page d'accueil

- **Portainer** : garder la variante `-alpine` (le healthcheck exige `wget`). `make backup` avant la
  montée (migration de sa base, volume `portainer_data`, au démarrage).
- **PlantUML** : sans état ; garder la variante `jetty-`. Changer le tag et `make deploy ENV=<env>`.
- **Passerelle d'authentification** (`oauth2-proxy`) : sans état (sessions dans les cookies) ; garder
  la variante `-alpine`. Relire les notes de version (options du lanceur
  `config/oauth2-proxy/lanceur.sh`), changer le tag, `make deploy ENV=<env>` puis `make smoke ENV=<env>`.
- **Page d'accueil** (`nginx`) : sans état ; garder la variante `-alpine`. Changer le tag et
  `make deploy ENV=<env>`.
