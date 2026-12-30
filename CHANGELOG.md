# Journal des modifications

Toutes les modifications notables de ce projet sont documentées dans ce fichier.

Le format est basé sur [Keep a Changelog](https://keepachangelog.com/fr/1.1.0/),
et ce projet adhère au [Semantic Versioning](https://semver.org/lang/fr/spec/v2.0.0.html).

## [Non publié]

## [0.9.2] - 2026-12-30

Correctifs de sécurité de la base SonarQube et de son serveur MCP. SonarQube est coupé un instant
pendant le déploiement (voir *Migration*).

### Modifié

- Base SonarQube : PostgreSQL monté de 17.11 en 17.12 (`SONARQUBE_DB_VERSION`), avec ses correctifs de
  sécurité. Version mineure : ni dump ni restauration.
- Serveur MCP SonarQube monté de 1.29.0 en 1.35.0 (`SONARQUBE_MCP_VERSION=1.35.0.6306`, CVE-2026-113602 et
  CVE-2026-142547 corrigées). Les outils *security hotspot* sont dépréciés par l'éditeur, mais toujours
  présents.
- Image du scanner SonarQube montée de 12.2 en 12.5 (`12.5.0.4351_8.5.0`) dans le smoke test et les
  exemples de `docs/`. Les projets qui ont copié l'exemple gardent leur version.
- `make verify` : shellcheck monté de 0.11.0 en 0.12.0.

### Migration

- `make deploy ENV=<env>` recrée la base SonarQube et le serveur MCP. `make backup ENV=<env>` conseillé
  avant ; il arrête toute l'instance le temps de l'archivage.
- Les notes de PostgreSQL 17.12 conseillent un `REINDEX` des index btree sur des colonnes `bpchar` et des
  index GiST `pg_trgm`, si la base en contient.
- Instance qui surcharge `SONARQUBE_DB_VERSION` ou `SONARQUBE_MCP_VERSION` dans `envs/<env>.env` : mettre à
  jour ou retirer la surcharge.

## [0.9.1] - 2026-12-27

Correctifs de sécurité de la passerelle d'authentification et de Grafana. Prérequis : sauvegarde faite,
la base de Grafana est migrée sans retour possible (voir *Migration*).

### Modifié

- Passerelle d'authentification : oauth2-proxy monté de 7.15.5 en 7.15.6
  (`OAUTH2_PROXY_VERSION=v7.15.6-alpine`, 18 CVE corrigées). Un e-mail non vérifié ou un jeton destiné à
  une autre application reste refusé, avec une réponse 403 au lieu de 500. Les sessions ouvertes restent
  valables.
- Grafana monté de 13.2.3 en 13.4.1 (`GRAFANA_VERSION`), avec ses correctifs de sécurité. Nouvelle page
  d'accueil, et plugin « Grafana Assistant Onboarding » préinstallé par Grafana.
- Image par défaut des jobs CI montée d'Alpine 3.24.2 en 3.25.1 (`scripts/bootstrap/gitlab.sh`), appliquée
  par `make bootstrap` seulement.

### Migration

- Grafana migre sa base (`grafana.db`) au premier démarrage : `make backup ENV=<env>` avant
  `make deploy ENV=<env>`. Un retour en 13.2.3 impose de restaurer cette sauvegarde.
- Instance déjà en service : relancer `make bootstrap ENV=<env>` après le déploiement, sans job CI en cours,
  pour que les jobs sans `image:` utilisent Alpine 3.25.1. Le runner est ré-enregistré ; sans cette étape,
  il garde Alpine 3.24.2.
- Instance qui surcharge `OAUTH2_PROXY_VERSION` ou `GRAFANA_VERSION` dans `envs/<env>.env` : mettre à jour
  ou retirer la surcharge.

## [0.9.0] - 2026-12-27

Montée de GitLab en 19.7.0, Portainer, Loki, PlantUML et nginx. Prérequis : instance déjà en 19.6,
migrations d'arrière-plan terminées et sauvegarde faite (voir *Migration*).

### Ajouté

- Veille des versions par Renovate : PR relues à la main pour les défauts des images compose et
  `envs/.env.example` (marqueurs `# renovate:`), les images d'outillage des scripts, l'image du smoke test
  et les actions GitHub ; mineures GitLab et majeures sur approbation dans le Dependency Dashboard
  (`renovate.json`, `docs/montee-de-version.md`).
- Alerte e-mail d'occupation du disque. `scripts/host-prereqs.sh` installe le timer systemd
  `devops-platform-disque.timer` : toutes les 5 min, l'occupation de `/` (espace et inodes) est envoyée
  à deux checks healthchecks.io, en échec au-delà de 85 % (alerte) et de 93 % (critique), avec retour à
  la normale sous 82 % et 90 %. Inactive tant que `/etc/devops-platform/disque.env` (URL de ping) n'existe
  pas ; relancer le script en root après l'avoir créé (`docs/serveur.md`).
- Journal systemd limité à 500 Mo : `scripts/host-prereqs.sh` pose le drop-in
  `/etc/systemd/journald.conf.d/50-devops-platform.conf` (`SystemMaxUse=500M`) et redémarre
  `systemd-journald`. Un réglage existant de l'opérateur est respecté ; surcharge par un `90-*.conf`.
  **Relancer le script sur un serveur en service supprime l'historique du journal au-delà de 500 Mo**
  (`docs/serveur.md`).

### Modifié

- GitLab CE monté de 19.6.2 en 19.7.0 (`GITLAB_VERSION=19.7.0-ce.0`), GitLab Runner en 19.7.0
  (`GITLAB_RUNNER_VERSION=v19.7.0`), avec leurs correctifs de sécurité. Montée directe : 19.7 n'est pas
  un arrêt obligatoire (le prochain est 19.8).
- Portainer monté de 2.45.1 en 2.45.6 (`PORTAINER_VERSION=2.45.6-alpine`, correctifs de sécurité), Loki de
  3.7.8 en 3.7.11 (`LOKI_VERSION`), PlantUML de 1.2026.8 en 1.2026.10 (`PLANTUML_VERSION`), nginx en 1.30.9
  pour la page d'accueil et le relais SonarQube (`HOME_VERSION`, `SONARQUBE_SSO_VERSION`).
- Nettoyage Docker planifié : seule l'image Renovate la plus récente est gardée, sans attendre 7 jours.
  Elle reste soumise à ce délai. Relancer `scripts/host-prereqs.sh` en root sur le serveur pour l'installer (`docs/serveur.md`).

### Migration

- GitLab 19.6 → 19.7.0, procédure GitLab de `docs/montee-de-version.md`. **Prérequis** : instance déjà
  en 19.6 (version 0.7.0 ou 0.8.0 de la plateforme), migrations d'arrière-plan terminées (la commande de
  vérification affiche `0`) et `make backup ENV=<env>`. Puis `make deploy ENV=<env>` (ne pas interrompre
  le conteneur) : GitLab est indisponible quelques minutes.
- Après la montée, une migration d'arrière-plan recopie les commits des merge requests
  (`BackfillAllDiffCommitsToPartitioned`) : attendre que la commande de vérification affiche de nouveau
  `0` avant de passer en 19.8.
- Les clés SSH DSA ne sont plus acceptées par `gitlab-sshd` (non utilisé par défaut). Un pare-feu sortant
  doit autoriser les hôtes de synchronisation des avis de sécurité (notes de montée GitLab 19.7).
- Instance qui surcharge `GITLAB_VERSION` ou `GITLAB_RUNNER_VERSION` dans `envs/<env>.env` : mettre à
  jour ou retirer la surcharge.

## [0.8.0] - 2026-12-11

Reprise automatique de l'instance après un redémarrage du serveur.
Le déploiement recrée GitLab, son runner, SonarQube et sa base (voir *Migration*).

### Ajouté

- Release GitHub publiée automatiquement au push d'un tag de version (workflow `release`,
  `.github/workflows/release.yml`) : création ou mise à jour, notes tirées du `CHANGELOG.md` par
  `scripts/ci/notes-release.sh`, *Latest* pour le plus haut tag seulement. `make verify` contrôle les
  notes de chaque tag et le chapeau des nouvelles versions (`docs/deploiement-github.md`).
- Reprise automatique après une interruption du serveur. `scripts/host-prereqs.sh` installe l'unité
  systemd template `devops-platform-reprise@.service`, activée pour la plateforme et pour chaque
  `--reprise-projet <projet>` (par exemple le frontal d'hôte). Au démarrage, elle attend que le projet
  soit sain et relance dans l'ordre des `depends_on` les conteneurs restés en défaut. Elle passe en
  `failed` au bout de 15 min (délai surchargeable par drop-in) et respecte les arrêts volontaires
  (`docs/serveur.md`).

### Modifié

- GitLab, GitLab Runner, SonarQube et sa base PostgreSQL passent de `restart: always` à
  `restart: unless-stopped`, comme les autres services : une instance arrêtée par `make stop` le
  reste après un redémarrage du serveur. `make verify` contrôle la politique de chaque service.

### Migration

- `make deploy ENV=<env>` recrée ces quatre services : GitLab est indisponible quelques minutes, et
  le runner attend la fin des jobs en cours. Ensuite, relancer `scripts/host-prereqs.sh` en root sur
  le serveur, avec `--reprise-projet <projet>` pour chaque autre projet Compose à reprendre (frontal
  d'hôte), pour installer l'unité de reprise.

## [0.7.0] - 2026-11-30

Montée de GitLab en 19.6.2. Prérequis : instance déjà en 19.5 (0.6.1 ou 0.6.2) et migrations
d'arrière-plan terminées (voir *Migration*).

### Modifié

- GitLab CE monté de 19.5 en 19.6.2 (`GITLAB_VERSION=19.6.2-ce.0`), GitLab Runner en 19.6.1
  (`GITLAB_RUNNER_VERSION=v19.6.1`). Cible 19.6.2 : la migration `DropAiEventsCounts` de 19.6.0 et
  19.6.1 peut échouer (`PG::DependentObjectsStillExist`). Nouvelles limites de débit de GitLab 19.6
  (API, commentaires, variables de pipeline plafonnées à 10 Mio).

### Corrigé

- `docs/montee-de-version.md` : la vérification des migrations d'arrière-plan n'utilise plus
  `Gitlab::BackgroundMigration.remaining`, absente de GitLab 19 (`undefined method`).

### Migration

- GitLab 19.5 → 19.6.2, procédure GitLab de `docs/montee-de-version.md`. **Prérequis** : instance
  déjà en 19.5 (version 0.6.1 ou 0.6.2 de la plateforme) et migrations d'arrière-plan terminées (la
  commande de vérification affiche `0`) ; une instance encore en 19.4 doit d'abord déployer 0.6.2.
  Puis `make deploy ENV=<env>` (ne pas interrompre le conteneur).

  Instance qui surcharge `GITLAB_VERSION` ou `GITLAB_RUNNER_VERSION` dans `envs/<env>.env` : mettre à
  jour ou retirer la surcharge.

## [0.6.2] - 2026-11-30

Correctif du déploiement d'une instance derrière un frontal en service. Une instance qui n'a pas déployé
0.6.1 applique aussi sa *Migration* (GitLab 19.5.9).

### Corrigé

- `make deploy` refusait une instance derrière un frontal en service : le garde-fou des doublons
  signalait le conteneur du frontal sur le réseau `devops-platform_frontal`, qu'il rejoint par contrat,
  et proposait de le supprimer. Ce réseau n'est plus contrôlé, comme ceux des jobs et des consommateurs
  (`docs/garde-fous.md`) (#270).

## [0.6.1] - 2026-11-30

Montée de GitLab en 19.5.9, arrêt obligatoire du chemin de mise à jour avant 19.6. Étapes manuelles :
section *Migration*.

### Modifié

- GitLab CE monté de 19.4.1 en 19.5.9 (`GITLAB_VERSION=19.5.9-ce.0`), GitLab Runner en 19.5.4
  (`GITLAB_RUNNER_VERSION=v19.5.4`). 19.5 est un arrêt obligatoire du chemin de mise à jour GitLab :
  la montée en 19.6 suit dans une version distincte.

### Migration

- GitLab 19.4 → 19.5.9, procédure GitLab de `docs/montee-de-version.md` :
  1. vérifier qu'aucune migration d'arrière-plan n'est en cours (les deux commandes affichent `0`) ;
  2. `make deploy ENV=<env>` (migrations de schéma au démarrage, ne pas interrompre le conteneur) ;
  3. attendre la fin des migrations d'arrière-plan de 19.5 avant toute montée suivante.

  Instance qui surcharge `GITLAB_VERSION` ou `GITLAB_RUNNER_VERSION` dans `envs/<env>.env` : mettre à
  jour ou retirer la surcharge.

## [0.6.0] - 2026-11-21

Exposition derrière un frontal d'hôte et collecte des logs des conteneurs hors plateforme
(épopée 15). Aucune image montée. Comportement inchangé tant que `EXPOSITION` n'est pas renseignée.

### Ajouté

- Smoke test d'une instance derrière un frontal (`EXPOSITION=frontal`). Une étape dédiée vérifie :
  - aucun port web publié ;
  - présence du frontal ;
  - chaque hostname servi par le frontal et remis à Traefik avec le PROXY protocol ;
  - en-tête PROXY forgé ignoré sur le réseau du frontal.

  Les appels MCP SonarQube et la passerelle d'authentification passent par le frontal. Les diagnostics
  distinguent un frontal absent ou mal configuré d'une plateforme en panne. Comportement inchangé en
  `directe`. Documentation : `docs/smoke-test.md` (US 15-4).

- Exposition derrière un frontal d'hôte (`EXPOSITION=frontal`) : l'instance partage les ports 80/443
  du serveur avec d'autres sites. Traefik ne publie plus de port web, n'écoute qu'en HTTPS et rejoint
  le réseau `devops-platform_frontal` (`FRONTAL_SUBNET`, `FRONTAL_IP_TRAEFIK`), où il honore le PROXY
  protocol de la seule `FRONTAL_IP`. Variables, modes TLS admis (`custom`, `letsencrypt` avec
  `ACME_CHALLENGE=tls`) et adresses contrôlés par `make check-env`. `make verify` contrôle les ports
  publiés de chaque mode d'exposition. Documentation : `docs/frontal.md` (contrat du frontal,
  configuration Traefik v3 de référence) (US 15-3).

- Logs des conteneurs de l'hôte hors plateforme : Promtail collecte aussi les conteneurs portant le
  label `devops-platform.logs=true` (job `host-containers`, labels `project` et `service`, sans
  identifiant de conteneur), avec des limites de débit par projet et globales qui préservent les logs
  de la plateforme. Liste blanche du proxy de socket inchangée. `make smoke` vérifie la collecte d'une
  sentinelle avec le label et l'absence d'une sentinelle sans. Documentation : `docs/logs.md`,
  `docs/branchement-projet.md` (US 15-2).

## [0.5.1] - 2026-11-16

Aucun changement fonctionnel ni d'image : version de validation du redéploiement idempotent par le
push d'un tag (cycle réel de la US 13-4).

## [0.5.0] - 2026-11-15

Déploiement de production au push d'un tag de version, version déployée inscrite sur le serveur
(US 13-4).

### Ajouté

- Déploiement de production au push d'un tag de version `vX.Y.Z` : le workflow `deploy` lance
  `make deploy` sur chaque instance de la variable de dépôt `INSTANCES_TAG`, après approbation de son
  environnement. Le job `controle` refuse, avant tout contact avec le serveur, un tag hors format, un
  tag dont le commit n'est pas atteignable depuis `main` et un `deploy` lancé depuis une branche
  (`scripts/ci/controler-ref.sh`). Il vérifie aussi les règles des environnements (relecteur, branche
  `main` et tags `v*`) et le ruleset des tags (`docs/deploiement-github.md`, « Publier une version »).
- Version déployée inscrite sur le serveur d'une instance distante (`${DEPLOY_DIR}/version`) et
  affichée par `make status`. Une version inférieure à la version en place est refusée par
  `make deploy` et `make restore`, sauf avec `RETOUR_ARRIERE=1` depuis le poste (`docs/deploiement.md`,
  « Version déployée »).
- Procédure de passage d'une instance installée en local au mode distant (`docs/passage-distant.md`).

### Modifié

- Workflow `deploy` : le lancement manuel accepte `status` depuis `main`, et `deploy` uniquement depuis
  un tag de version. Les environnements GitHub doivent autoriser la branche `main` **et** les tags `v*`.

## [0.4.0] - 2026-11-15

Authentification unique par GitLab, sauvegarde et restauration, réseau dédié aux projets co-localisés
et déploiement depuis GitHub Actions (épopées 11 et 14, premières US des épopées 12 et 13).

### Ajouté

- Déploiement depuis GitHub Actions : workflow `deploy` (déclenchement manuel, `deploy` ou `status`) qui
  pilote une instance distante dans l'environnement GitHub du même nom, protégé (branche `main` seule,
  relecteur obligatoire, contrôlés avant tout accès aux secrets). `scripts/ci/preparer-poste.sh`
  reconstitue le poste (fichier d'instance, clé SSH dédiée, `known_hosts` vérifié, certificats) et
  masque les secrets et `DEPLOY_SSH` dans les logs. `make verify` contrôle les workflows (actionlint) et
  le masquage de chaque secret de `envs/.env.example` (`docs/deploiement-github.md`).
- `make verify` contrôle que chaque fichier de `config/` monté par un service est copié sur le serveur
  d'une instance distante, avec le bon service à recréer (liste dans `scripts/lib/config-montee.sh`,
  `docs/deploiement.md`).
- Connexion automatique à SonarQube avec l'identité GitLab (SSO par en-têtes, relais `sonarqube-sso`) :
  compte créé à la première visite (login et e-mail GitLab), groupes GitLab synchronisés, membres de
  `SSO_GROUPE_ADMIN` dans `sonar-administrators`. Scanner, API par jeton, serveur MCP et compte admin
  local inchangés ; `make smoke` vérifie l'arrivée connectée et les tentatives d'usurpation
  (`docs/sso.md`).
- Connexion automatique à Grafana avec l'identité GitLab (`auth.proxy`) : compte créé à la première
  visite, rôle `Admin` pour les membres du groupe `SSO_GROUPE_ADMIN`, `Viewer` pour les autres ;
  identité acceptée de la seule adresse de Traefik sur le réseau dédié `grafana-proxy`
  (`GRAFANA_PROXY_SUBNET`, `GRAFANA_PROXY_IP_TRAEFIK`) ; `make smoke` vérifie la connexion et le rôle
  (`docs/sso.md`, « Grafana »).
- Portainer : connexion avec l'identité GitLab (OAuth, seconde application GitLab de confiance créée par
  `make bootstrap`), réservée aux membres du groupe `SSO_GROUPE_ADMIN` : filtre de groupe à la passerelle
  et comptes Portainer administrateurs synchronisés par `make bootstrap` ; le compte `admin` local reste
  l'accès de secours. `make smoke` vérifie les réglages et le refus d'un utilisateur hors du groupe
  (`docs/sso.md`, « Portainer »).
- Authentification unique : passerelle oauth2-proxy (fournisseur GitLab) devant la page d'accueil,
  PlantUML, Grafana, SonarQube et Portainer ; sans session, redirection vers la connexion GitLab,
  restriction facultative à un groupe (`SSO_GITLAB_GROUPE`). `make bootstrap` crée l'application OAuth
  de confiance et désactive l'inscription libre et la visibilité publique de GitLab ; `make smoke`
  vérifie la passerelle (`docs/sso.md`).
- `make init ENV=<env> COMPLETER=1` : ajoute à un fichier d'instance existant les secrets générés qui
  lui manquent, sans modifier le reste (`docs/initialisation.md`).
- `make stop ENV=<env>` : arrête les conteneurs de l'instance sans les supprimer (`docker compose stop`) ;
  `make deploy` les relance. Instance distante : même confirmation que `make down` (`docs/deploiement.md`).
- `make backup ENV=<env>` : sauvegarde à froid des volumes à état de l'instance, locale ou distante,
  dans un répertoire du poste (`~/.local/share/devops-platform/sauvegardes/<env>/` par défaut), avec un
  manifeste (versions d'image, architecture, empreintes). `make restore ENV=<env> SAUVEGARDE=<répertoire>`
  contrôle la sauvegarde, restaure les volumes et redéploie (`docs/sauvegarde.md`).

### Migration

- Portainer avec l'identité GitLab (`docs/sso.md`, « Portainer ») :
  1. `make init ENV=<env> COMPLETER=1` (`SSO_PORTAINER_CLIENT_ID`, `SSO_PORTAINER_CLIENT_SECRET`) ;
  2. renseigner `SSO_GROUPE_ADMIN` (groupe GitLab des administrateurs) dans `envs/<env>.env` ;
  3. vérifier que `PORTAINER_ADMIN_PASSWORD` est bien le mot de passe actuel du compte `admin` de
     Portainer (le reporter s'il a été changé dans l'interface) ;
  4. supprimer dans Portainer les comptes locaux autres que `admin` qui ne correspondent pas à un membre
     du groupe : `make bootstrap` s'arrête sans rien modifier tant qu'il en reste ;
  5. `make deploy ENV=<env>`, `make bootstrap ENV=<env>`, `make smoke ENV=<env>`.
- Authentification unique (`docs/sso.md`) :
  1. `make init ENV=<env> COMPLETER=1` (identifiants de la passerelle) ;
  2. `make deploy ENV=<env>` : les services protégés affichent « Passerelle d'authentification non
     initialisée » jusqu'à l'étape suivante ;
  3. `make bootstrap ENV=<env>` : application OAuth GitLab, inscription libre désactivée, visibilité
     publique restreinte (les projets et groupes déjà publics le restent : à revoir) ;
  4. `make smoke ENV=<env>`.

  Les appels par jeton à l'API de Grafana ou de Portainer passent désormais par la passerelle.
- Connexion automatique à Grafana (`docs/sso.md`, « Grafana ») : facultatif, `SSO_GROUPE_ADMIN` dans
  `envs/<env>.env` ; `GRAFANA_ADMIN_USER=root` est refusé (homonyme du compte administrateur GitLab) ;
  puis `make deploy ENV=<env>` (réseau `devops-platform_grafana-proxy` créé, Traefik et Grafana
  recréés). Les comptes Grafana existants de même login qu'un utilisateur GitLab lui sont reliés.
- Connexion automatique à SonarQube (`docs/sso.md`, « SonarQube ») :
  1. facultatif : `SSO_GROUPE_ADMIN=<chemin du groupe GitLab des administrateurs>` dans `envs/<env>.env` ;
  2. vérifier les comptes locaux créés à la main dans SonarQube : un utilisateur GitLab de même login
     les reprend ;
  3. `make deploy ENV=<env>` (nouveau service `sonarqube-sso`, SonarQube redémarré ; brève erreur 404
     sur l'interface pendant la bascule du routeur), puis `make smoke ENV=<env>`.

  Le formulaire de connexion de SonarQube ne sert plus sur le hostname public : compte `admin` par
  l'API ou l'accès de secours. Tout utilisateur admis par la passerelle consulte tous les projets
  SonarQube (droits par défaut de `sonar-users`).
- Projets co-localisés (conteneurs d'autres projets sur l'hôte de l'instance) :
  1. `make deploy ENV=<env>` : crée le réseau des consommateurs et recrée Traefik (brève coupure) ;
  2. `make bootstrap ENV=<env>`, puis recopier `outputs/<env>.env` sur le serveur ;
  3. dans le `compose.yml` de chaque projet, remplacer `DEVOPS_PLATFORM_CI_NETWORK` par
     `DEVOPS_PLATFORM_CONSUMER_NETWORK`, puis `docker compose … up -d --force-recreate` ;
  4. vérifier que le réseau des jobs ne porte plus que Traefik et des jobs :
     `docker network inspect -f '{{range .Containers}}{{.Name}} {{end}}' devops-platform_ci`.

  Rien ne casse avant la migration d'un projet (Traefik reste sur les deux réseaux), mais il reste
  exposé aux jobs CI jusque-là. Runner de projet sur l'hôte : son conteneur passe sur le réseau des
  consommateurs, ses jobs restent sur le réseau des jobs (`network_mode` inchangé).

### Corrigé

- Instance distante : `config/grafana/role/` est copié sur le serveur avec le reste de la configuration ;
  `grafana-role` ne démarrait pas (source du montage absente du serveur), ce qui faisait échouer
  `make deploy` et empêchait toute connexion à Grafana. En local, une modification du lanceur
  redémarre `grafana-role` au `make deploy` suivant (#233).
- `make backup` et `make restore` ne refusent plus une instance saine en lisant l'image de GitLab pour
  `gitlab-runner` (image d'un service lue dans sa propre définition, pas dans celles de ses dépendances).
- `docs/montee-de-version.md` : sauvegarde et retour arrière par `make backup` / `make restore`, commandes
  manuelles par `scripts/instance.sh compose <env>` et le contexte Docker de l'instance, valables pour
  une instance distante (#187).
- `make init` termine par les étapes suivantes, dont la préparation du serveur (`DEPLOY_SSH`,
  `scripts/host-prereqs.sh`, groupe `docker`) pour une instance distante.
- Documentation : les commandes manuelles visent le serveur de l'instance (`scripts/instance.sh
  compose <env>`, contexte Docker `devops-platform-<env>`) et non le moteur Docker du poste, dont le
  passage du staging à la production de Let's Encrypt (`docs/letsencrypt.md`). Une modification de
  `config/loki/loki-config.yaml` s'applique par `make deploy`.

### Sécurité

- Réseau dédié aux projets co-localisés (`CONSUMER_NETWORK`, défaut `devops-platform_consumers`),
  créé par `make deploy` et exporté dans `outputs/<env>.env` (`DEVOPS_PLATFORM_CONSUMER_NETWORK`).
  Traefik y est le seul membre de la plateforme, avec les mêmes alias que sur le réseau des jobs. Les
  conteneurs d'un projet co-localisé ne partagent plus le réseau des jobs CI : un utilisateur capable
  de lancer un pipeline ne les joint plus, et réciproquement. `make check-env` refuse un réseau égal à
  `GITLAB_RUNNER_NETWORK` ou à un réseau de la plateforme ; `make smoke` vérifie l'isolation dans les
  deux sens. Voir `docs/branchement-projet.md`.

## [0.3.0] - 2026-10-19

Intégration des agents IA : page d'accueil de l'instance et serveurs MCP de GitLab et de SonarQube
(épopée 10).

### Ajouté

- Page d'accueil (`HOME_HOSTNAME`, défaut `home.<domaine>`) : liens vers GitLab, SonarQube, Grafana,
  Portainer et PlantUML, servie par nginx derrière Traefik. Au prochain `make deploy`, le service
  `home` est créé ; pour une instance existante, ajouter son hostname au DNS (ou à `/etc/hosts`) et,
  en `TLS_MODE=custom`, au certificat.
- Serveurs MCP pour les agents IA (Claude Code…), documentés dans `docs/mcp.md` :
  - SonarQube : service `sonarqube-mcp` (image officielle `sonarsource/sonarqube-mcp`, licence SSAL),
    sur `SONARQUBE_MCP_HOSTNAME` (défaut `sonarqube-mcp.<domaine>`), authentifié par le jeton
    utilisateur de chaque client ; actif par défaut sauf en `TLS_MODE=none` (`SONARQUBE_MCP_ENABLED`) ;
  - GitLab : serveur intégré (`/api/v4/mcp`, OAuth), dont `make bootstrap` autorise l'accès ;
  - URLs affichées par `make status`, la page d'accueil et `outputs/<env>.env` (`GITLAB_MCP_URL`,
    `SONARQUBE_MCP_URL`) ; vérifiées par `make smoke`.

  Pour une instance existante en `TLS_MODE` `custom` ou `letsencrypt`, le serveur MCP SonarQube est
  créé au prochain `make deploy` : ajouter `SONARQUBE_MCP_HOSTNAME` au DNS (ou à `/etc/hosts`) et, en
  `custom`, au certificat ; sinon `SONARQUBE_MCP_ENABLED=false`.

## [0.2.0] - 2026-10-08

Première version exploitable : instances paramétrées par environnement, déployables en local ou sur
un serveur distant, avec TLS, bootstrap, smoke test, documentation et durcissement (épopées 2 à 7).

### Migration

- CA privée et arrêt gracieux du runner, au prochain `make deploy` :
  - tous modes : `gitlab-runner` est recréé une fois (délai d'arrêt `GITLAB_RUNNER_STOP_GRACE_PERIOD`) ;
    il attend désormais la fin des jobs en cours, comme à chaque arrêt ;
  - `TLS_MODE=custom` : `sonarqube` est recréé une fois (environ deux minutes d'indisponibilité),
    avec ou sans CA ;
  - `TLS_MODE=custom` distant : le runner passe de `config-<empreinte>/certs/ca` à
    `ca-<empreinte>`. Avec une CA, l'empreinte de la configuration change aussi : Traefik, Grafana,
    Loki et Promtail sont recréés une fois.
- Mot de passe admin Grafana : `GRAFANA_ADMIN_PASSWORD` est désormais transmis par un secret Compose.
  Aucune action : même variable, `grafana` recréé au prochain `make deploy` (volume `grafana_data` et
  compte admin conservés, mot de passe inchangé). Son absence est refusée par `make check-env` et non
  plus par `docker compose config` ; un lancement `docker compose up` sans make avec une valeur vide
  est refusé par l'entrypoint de Grafana. Une surcharge locale qui définirait `GF_SECURITY_ADMIN_PASSWORD`
  est à retirer (Grafana refuse de démarrer).
- Proxy de socket Docker : l'ancien proxy commun `socket-proxy` est remplacé par un proxy par client.
  Au prochain `make deploy`, son conteneur est supprimé avant le démarrage de `socket-proxy-traefik`
  et `socket-proxy-promtail`, Traefik et Promtail sont recréés (coupure HTTP de quelques secondes ;
  Promtail reprend la collecte à ses positions), puis le réseau `devops-platform_socket-proxy` est
  supprimé. Une surcharge locale qui viserait `socket-proxy` est à adapter.
- Token d'analyse SonarQube : le premier `make bootstrap` crée le compte technique
  `devops-platform-analyse`, lui génère un nouveau token, le pose dans `SONAR_TOKEN` et révoque
  l'ancien token `devops-platform-analyse` du compte `admin`. Les projets consommateurs qui utilisent
  l'ancien token (`outputs/<env>.env`) sont à reconfigurer avec le nouveau.
- Isolation réseau des jobs CI : `GITLAB_RUNNER_NETWORK` désigne désormais un réseau **dédié**, créé
  par Compose (défaut `devops-platform_ci`), et non plus un réseau existant ; une valeur égale à
  `PLATFORM_NETWORK` (ancien défaut) ou à un autre réseau de la plateforme est refusée par
  `make check-env` : commenter la ligne. Le prochain `make deploy` recrée Traefik et GitLab (coupure de
  GitLab de quelques minutes, volumes conservés) ; lancer ensuite `make bootstrap`, qui ré-enregistre le
  runner sur le nouveau réseau (avant cela, les jobs restent sur le réseau de la plateforme). Si le
  sous-réseau par défaut du lien Traefik → GitLab (`172.31.254.0/28`) chevauche un réseau de l'hôte,
  fixer `GITLAB_PROXY_SUBNET` avant le déploiement.
- Les montages de configuration de Loki, Promtail et Grafana passent en syntaxe longue
  (`create_host_path: false`, source `${PLATFORM_CONFIG_DIR:-../config}`) : ces trois services sont
  recréés au prochain `make deploy` (volumes conservés).
- Traefik et Promtail passent par le proxy de socket `socket-proxy` : au prochain `make deploy`, ils
  sont recréés (coupure HTTP de quelques secondes ; Promtail reprend la collecte à ses positions) et
  l'image `wollomatic/socket-proxy` est téléchargée. Une surcharge locale qui remonterait le socket
  dans `traefik` ou `promtail` est refusée par `make verify` : la retirer.
- `GITLAB_EXTERNAL_URL` devient optionnelle : commenter la ligne de chaque `envs/<env>.env` existant
  pour adopter l'URL dérivée (`https://<GITLAB_HOSTNAME>` en `letsencrypt` et `custom`,
  `http://<GITLAB_HOSTNAME>` en `none`). Une valeur explicite reste contrôlée (même hôte, schéma du mode).
- Runner enregistré par l'ancien bootstrap (`factory-runner`) : le premier `make bootstrap` le
  supprime et enregistre à sa place le runner d'instance `devops-platform-runner`.
- L'ancien bootstrap laisse sur l'instance des données de test et des jetons actifs que rien ne
  retire : projets GitLab et SonarQube `factory-test`, jeton d'accès personnel GitLab `setup-token` de
  `root` (droit `api`, valable 365 jours), jeton SonarQube `factory-scanner` de `admin`. Révoquer ces
  jetons (GitLab : jetons d'accès du profil de `root` ; SonarQube : *My Account > Security* de
  `admin`) et supprimer les projets à la main.
- Traefik est désormais configuré par variables `TRAEFIK_*` (`environment`) et non plus par `command`,
  et ce qui dépend du mode TLS vit dans `compose/tls/<mode>.yml` (fusionné avec `compose/proxy.yml`).
  Les labels `traefik.http.routers.<service>.entrypoints` ont disparu : les routeurs suivent les
  entrypoints par défaut. Une surcharge locale de `command` ou de ces labels est à reporter.
- Ajouter `PORTAINER_ADMIN_PASSWORD` (12 caractères minimum) à chaque `envs/<env>.env` existant, sinon
  `make deploy` et `make check-env` refusent de démarrer. Sur une instance déjà initialisée, Portainer
  ignore cette valeur : y reporter le mot de passe admin réel pour garder le fichier à jour.
- Supprimer `PORTAINER_EDGE_PORT`, devenue sans effet.
- `TLS_MODE=custom` : `gitlab-runner` monte `config/certs/ca/` et est recréé au prochain
  `make deploy` (jobs en cours interrompus). En déploiement distant, la copie de configuration change
  d'empreinte une fois. Rien ne change en `none` et `letsencrypt`.
- Token d'analyse SonarQube stocké sur l'instance : lancer d'abord `make bootstrap-sonarqube ENV=<env>`
  depuis le poste qui détient `outputs/<env>.sonarqube-token`, qui le recopie dans le stockage de
  l'instance. Depuis un autre poste, le bootstrap refuse de révoquer un token dont il n'a aucune copie.
  Supprimer ce fichier ne provoque plus de rotation : utiliser `ROTATION=1`.

### Ajouté

- CA privée (`TLS_MODE=custom`) : SonarQube fait confiance à `config/certs/ca/ca.pem` (intégration
  GitLab, décoration des merge requests), par un magasin de confiance construit au démarrage
  (`compose/tls/sonarqube/<mode>.yml`). Un changement de CA est appliqué au runner et à SonarQube,
  et à eux seuls, par `make reload-certs` ou `make deploy`. En distant, la CA a sa propre copie
  `${DEPLOY_DIR}/ca-<empreinte>` : un autre changement de configuration ne recrée plus le runner
  (`docs/certificats.md`, `docs/deploiement.md`).
- Arrêt gracieux du runner (`SIGQUIT`, `GITLAB_RUNNER_STOP_GRACE_PERIOD`, 1 h par défaut) : recréation
  et arrêt laissent finir les jobs en cours (`docs/deploiement.md`, « Arrêt du runner »).
- `make down` sur une instance distante (`DEPLOY_SSH`) demande de retaper le nom de l'instance, ou
  `CONFIRMER=1` sur la ligne de commande hors terminal ; aucun contact avec le serveur avant
  confirmation.
- Guide de branchement d'un projet (`docs/branchement-projet.md`) : `outputs/<env>.env`, exemple de
  `.gitlab-ci.yml` avec analyse SonarQube, projet hébergé, co-localisé (réseau Docker externe) ou
  distant (URLs publiques).
- Contrôle d'épinglage des images extrait de `verify.sh` dans `scripts/check-images.sh` (bash, sans
  Docker), lancé par `make verify`, `make check-images` et le job GitHub Actions `check-images` à chaque
  push et PR. Il couvre en plus les images des pipelines `*.gitlab-ci.yml` versionnés et recherche les
  tags `latest` dans `envs/.env.example` et `.github/`.
- `outputs/<env>.env` exporte `DEVOPS_PLATFORM_CI_NETWORK`, le réseau des jobs CI à rejoindre par un
  projet co-localisé.
- Guide d'installation d'une instance vierge (`docs/installation.md`) : prérequis, choix du
  `TLS_MODE`, enchaînement `init` → `host-prereqs` → `deploy` → `bootstrap` → `smoke`, dépannage.
- Compte technique SonarQube `devops-platform-analyse`, créé par `make bootstrap`, limité aux
  permissions *Execute Analysis* et *Create Projects* : `SONAR_TOKEN` et `outputs/<env>.env` portent
  désormais un token d'analyse de ce compte, et non plus du compte `admin`.
- `make bootstrap` retire les variables CI d'instance `SONAR_HOST_URL` et `SONAR_TOKEN` gérées par la
  plateforme quand le service `sonarqube` est absent de l'instance (les variables posées à la main sont
  conservées).
- `make bootstrap` signale un runner déployé dans une autre version que `GITLAB_RUNNER_VERSION`.
- Isolation réseau des jobs CI : les conteneurs de jobs tournent sur un réseau dédié
  (`GITLAB_RUNNER_NETWORK`) où seul Traefik est joignable (ni bases, ni Loki, ni nginx de GitLab) ; en
  `*.localhost` et pour SonarQube avec une CA privée, ils passent par l'entrypoint interne de Traefik
  (`*.devops-platform.internal:8000`). GitLab ne fait plus confiance à `X-Forwarded-For` que depuis le
  sous-réseau fixé qui le relie à Traefik (`GITLAB_PROXY_SUBNET`), au lieu des plages RFC 1918.
  `make smoke` vérifie l'isolation depuis un job. Voir `docs/gitlab-proxy.md`.
- Smoke test `make smoke ENV=<env>` : projet de test `root/devops-platform-smoke` dans GitLab, pipeline
  poussé avec un job simple et un job `sonar-scanner` (variables CI d'instance), vérification du
  pipeline au vert et de l'analyse du commit dans SonarQube ; `NETTOYER=1` supprime les projets de test
  après un succès. Appels aux API GitLab et SonarQube du bootstrap regroupés dans `scripts/lib/gitlab.sh`
  et `scripts/lib/sonarqube.sh`. Documentation : `docs/smoke-test.md`.
- Variables CI d'instance SonarQube : l'étape GitLab de `make bootstrap` crée ou met à jour
  `SONAR_HOST_URL` (URL publique, ou `http://sonarqube:9000` en `*.localhost` et avec une CA privée) et
  `SONAR_TOKEN` (masquée, token d'analyse validé auprès de SonarQube avant écriture). Exemple de job
  `sonar-scanner` dans `docs/analyse-sonarqube.md`.
- Fichier de sortie `outputs/<env>.env` pour les projets consommateurs : URLs publiques de GitLab,
  SonarQube et Grafana, URL de l'API et URL SSH de GitLab, token d'analyse SonarQube (`SONAR_HOST_URL`,
  `SONAR_TOKEN`). Régénéré après chaque étape réussie de `make bootstrap`, permissions `600`, non
  versionné. Voir `docs/sortie-instance.md`.
- Bootstrap commun : `make bootstrap ENV=<env>` enchaîne SonarQube puis GitLab sur une cible Docker
  préparée une seule fois (contexte SSH, garde-fou d'instance en lecture seule) ; une étape dont le
  service est absent de l'instance est ignorée. `make bootstrap-sonarqube` et `make bootstrap-gitlab`
  lancent une seule étape. Voir `docs/bootstrap.md`.
- CA privée en `TLS_MODE=custom` : `config/certs/ca/ca.pem`, facultatif, est monté en lecture seule
  dans `gitlab-runner` (`compose/tls/gitlab/custom.yml`) ; `make bootstrap` vérifie l'URL publique
  avec cette CA et enregistre le runner avec `--tls-ca-file` (enregistrement, jobs, clone du helper,
  `CI_SERVER_TLS_CA_FILE`) ; `make check-env` contrôle la CA. Voir `docs/certificats.md`.
- Bootstrap GitLab : `make bootstrap ENV=<env>` (instance locale ou distante) attend GitLab, renouvelle
  le jeton d'administration root `devops-platform-bootstrap` (révocation des précédents, expiration
  au lendemain) et enregistre un runner d'instance ; `gitlab-runner verify --delete` avant tout
  ré-enregistrement, aucun runner orphelin, aucune donnée de test, idempotent. Variables optionnelles
  `GITLAB_RUNNER_DESCRIPTION` et `GITLAB_RUNNER_NETWORK`. Voir `docs/bootstrap.md`.
- Verrou du bootstrap : une seule étape GitLab de `make bootstrap` à la fois par instance (`flock` sur
  `/etc/gitlab-runner/.bootstrap.lock`, dans le volume du runner, valable quel que soit le poste) ; une
  seconde exécution s'arrête sans modifier GitLab en indiquant le détenteur. Libéré en fin de script,
  y compris en échec ou sur interruption. L'étape SonarQube n'est pas couverte.
- Image auxiliaire du runner : `GITLAB_RUNNER_HELPER_IMAGE` (dépôt sans tag, vide par défaut) remplace
  `registry.gitlab.com` pour le helper des jobs, qui démarrent alors sans accès à gitlab.com (par
  exemple `gitlab/gitlab-runner-helper` sur Docker Hub). Tag `v${CI_RUNNER_VERSION}` développé par le
  runner : multi-arch, aligné sur la version du runner. Voir `docs/bootstrap.md`.
- Bootstrap SonarQube : étape de `make bootstrap` (`scripts/bootstrap/sonarqube.sh`),
  instance locale ou distante. Vérifie `vm.max_map_count` sur l'hôte cible et la présence du plugin
  community branch, remplace le mot de passe par défaut du compte `admin` par
  `SONARQUBE_ADMIN_PASSWORD` et génère un token d'analyse (`GLOBAL_ANALYSIS_TOKEN`) dans
  `outputs/<env>.sonarqube-token` (600), conservé tant qu'il reste valide. Idempotent, aucune donnée
  créée. Documentation : `docs/bootstrap-sonarqube.md`.
- Nettoyage Docker planifié : `scripts/host-prereqs.sh` installe `/usr/local/sbin/devops-platform-prune`
  et le timer systemd `devops-platform-prune.timer` (chaque nuit vers 03:30). Supprime les conteneurs
  de jobs CI arrêtés, les volumes de cache du runner orphelins (reporté pendant un job), les images
  inutilisées (sauté si la plateforme est arrêtée par `down`) et le cache de build inutilisé ; volumes
  et conteneurs de la plateforme jamais touchés. Désactivable par `systemctl mask`, respecté par
  `host-prereqs.sh`. Le script, embarqué dans `host-prereqs.sh`, est contrôlé par shellcheck dans
  `make verify`. Détails : `docs/serveur.md`.
- Déploiement distant : `DEPLOY_SSH=ssh://[utilisateur@]hôte[:port]` dans `envs/<env>.env` fait
  piloter l'instance par le contexte Docker SSH `devops-platform-<env>` (créé ou mis à jour par
  `make`). Les fichiers de config montés sont copiés sur le serveur dans
  `${DEPLOY_DIR}/config-<empreinte>` (`DEPLOY_DIR`, défaut `/opt/devops-platform`), par un conteneur
  `busybox:1.38.0` ; un marqueur refuse une seconde instance sur le même serveur (`FORCER=1`).
  Nouvelles cibles `make down` (volumes conservés) et `make status` ; `make deploy` et `make status`
  affichent le récapitulatif des URLs. Commandes manuelles : `scripts/instance.sh compose <env> …`.
  Détails : `docs/deploiement.md`.
- Accès restreint à l'API Docker : Traefik (provider Docker) et Promtail (`docker_sd_configs`) ne
  montent plus le socket Docker et passent par un proxy filtrant (`compose/socket-proxy.yml`,
  `wollomatic/socket-proxy:1.13.1`, variable `SOCKET_PROXY_VERSION`) : lecture seule sur une liste
  blanche d'endpoints (ping, version, conteneurs, logs, réseaux, événements), clients limités à
  `traefik` et `promtail`, réseau dédié interne non partagé avec les jobs CI. `make verify` contrôle
  les montages du socket et l'isolement de ce réseau ; le contrôle de réseau renommé de
  `make deploy` admet un conteneur placé sur ce seul réseau. Détails : `docs/acces-docker.md`.
- Préparation d'un serveur : `scripts/host-prereqs.sh`, idempotent, exécuté en root sur le serveur.
  Installe Docker Engine et le plugin Compose depuis le dépôt officiel (Debian, Ubuntu ; ailleurs,
  contrôle des versions minimales Engine 25.0 / Compose 2.24.0), applique et persiste
  `vm.max_map_count` ≥ 524288, pose un `/etc/docker/daemon.json` borné (logs `json-file` 10m × 3, cache
  de build ≤ 10 Go, autres clés conservées) sans redémarrer Docker quand des conteneurs tournent
  (`--redemarrer-docker`), et autorise 80, 443 (sauf `--sans-https`) et le port SSH de GitLab
  (`--port-ssh-gitlab`) dans ufw ou firewalld s'ils sont actifs. Procédure : `docs/serveur.md`.
- `TLS_MODE=letsencrypt` : HTTPS sur le port 443 avec des certificats Let's Encrypt obtenus et
  renouvelés automatiquement par Traefik (resolver ACME, `compose/tls/letsencrypt.yml`), port 80
  redirigé vers HTTPS. Nouvelles variables `ACME_EMAIL` (obligatoire dans ce mode), `ACME_CHALLENGE`
  (`http`, HTTP-01, par défaut ; ou `tls`, TLS-ALPN-01) et `ACME_CA_SERVER` (staging). Compte et
  certificats conservés sur le volume `devops-platform_traefik_acme`. `make check-env` (donc `deploy`)
  exige un email valide, des `*_EXTERNAL_URL` renseignées en `https://` et refuse les hostnames
  locaux ou IP ; `make init` demande l'email et génère des URLs en `https://`. Procédure :
  `docs/letsencrypt.md`.
- `TLS_MODE=custom` : HTTPS sur le port 443 avec les certificats fournis dans `config/certs/`
  (`cert.pem`, chaîne complète ; `key.pem`, non chiffrée), port 80 redirigé vers HTTPS (302).
  `make check-env` (donc `deploy`) refuse un certificat absent, illisible, chiffré, expiré, sans SAN,
  non apparié à sa clé ou ne couvrant pas chaque `*_HOSTNAME` (`openssl` requis sur l'hôte), ainsi que
  des `*_EXTERNAL_URL` absentes ou hors `https://` ; avertissement à 30 jours de l'expiration. Nouvelle
  cible `make reload-certs ENV=<env>` après renouvellement ; procédure : `docs/certificats.md`.
  `make init` génère des URLs en `https://` en mode `custom`.
- GitLab derrière le proxy : `external_url` dérivée de `GITLAB_HOSTNAME` et du `TLS_MODE`
  (`GITLAB_EXTERNAL_URL` optionnelle) ; nginx interne en HTTP seul (ni HTTPS, ni redirection, ni
  Let's Encrypt d'Omnibus : pas de double TLS), schéma public transmis (`X-Forwarded-Proto`), IP réelle
  des clients (`X-Forwarded-For`). `make check-env` valide `GITLAB_SSH_PORT` (affiché dans les URLs de
  clone SSH). **Le conteneur `gitlab` est recréé au prochain `make deploy`** (configuration Omnibus
  modifiée : quelques minutes d'indisponibilité). Détails : `docs/gitlab-proxy.md`.
- Traefik porte les `*_HOSTNAME` en alias réseau : le runner s'enregistre et clone
  par l'URL publique de GitLab, via Traefik ; clone par `http://gitlab` pour un hostname `*.localhost`
  (libcurl le résout toujours vers `127.0.0.1`).

- `TLS_MODE=none` (HTTP simple, usage local) : services servis en HTTP par Traefik sur le port 80.
  `make check-env` (donc `deploy`) valide `TLS_MODE` (vide ou absent : `none`), exige des
  `*_EXTERNAL_URL` en `http://` en mode `none` et avertit, sans bloquer, si un hostname n'est pas local
  (`localhost`, `*.localhost`) ; `make init` affiche le même avertissement (`scripts/lib/tls.sh`).
  **Changement de comportement** : un `TLS_MODE` invalide, ou une URL `https://` en mode `none`, fait
  désormais échouer `make deploy`.
- Reverse proxy Traefik (`compose/proxy.yml`, `traefik:v3.7.13`, variable `TRAEFIK_VERSION`) : seul
  point d'entrée web, sur le port 80, routant GitLab, SonarQube, Grafana, Portainer et PlantUML selon
  leur `*_HOSTNAME`. Provider Docker limité aux conteneurs du projet, API et dashboard désactivés,
  logs d'accès collectés par promtail. HTTP seul : TLS à venir (US 3-2 à 3-4).
- `make check-env` (donc `deploy`) refuse une `*_EXTERNAL_URL` dont l'hôte
  diffère du `*_HOSTNAME` du service ou qui porte un port (`scripts/check-env-urls.sh`).
- `make verify` contrôle les ports publiés : seuls Traefik (80, et 443 pour le TLS à venir) et le SSH
  GitLab sont autorisés, en comparant port publié et port du conteneur ; tout `network_mode` `host`,
  `service:` ou `container:` est refusé.
- Portainer : compte `admin` créé au premier démarrage avec la nouvelle variable **obligatoire**
  `PORTAINER_ADMIN_PASSWORD` (secret Compose ; ≥ 12 caractères, contrôlé par `make check-env` ;
  générée par `make init`). Plus aucune fenêtre où un visiteur pourrait créer l'administrateur.
- Grafana : inscription, création d'organisation, dashboards partagés publiquement et snapshots
  désactivés explicitement (accès anonyme déjà désactivé).
- `make init` signale les hostnames `*.localhost` non résolus par le système et la ligne
  `/etc/hosts` à ajouter.
- Garde-fou contre les lancements en double : un module `compose/<module>.yml` lancé seul ou la
  plateforme lancée sous un autre nom de projet (`-p`) est refusé par Compose dès le chargement, avant
  tout conteneur (`PLATFORM_GARDE_FOU`, `compose/projet-autorise/`). `make deploy` refuse en outre de
  démarrer si des conteneurs d'un autre projet utilisent les volumes ou le réseau de l'instance
  (`scripts/check-doublons.sh`) ; `make verify` contrôle le garde-fou.
- `make init ENV=<env>` (`scripts/init-env.sh`) génère `envs/<env>.env` depuis le modèle : questions
  (domaine, hostnames, `TLS_MODE`, profil) avec valeurs par défaut, mots de passe aléatoires conformes
  aux règles SonarQube, fichier en permissions 600 ; refuse d'écraser un fichier existant sans
  `FORCE=1` (sauvegarde horodatée, secrets repris sauf `NOUVEAUX_MDP=1`).
- `envs/.env.example` : `TLS_MODE` et hostnames des services (`*_HOSTNAME`), consommés à partir de
  l'épopée 3.
- `check-secrets.sh` et `.gitignore` couvrent les sauvegardes `envs/<env>.env.*`.
- Configuration d'une instance entièrement portée par `envs/<env>.env` : ports publiés
  (`GITLAB_HTTP_PORT`, `GITLAB_SSH_PORT`, `SONARQUBE_PORT`, `PORTAINER_PORT`, `PORTAINER_EDGE_PORT`,
  `GRAFANA_PORT`, `PLANTUML_PORT`), URLs publiques (`SONARQUBE_EXTERNAL_URL`, `GRAFANA_EXTERNAL_URL`),
  réseau (`PLATFORM_NETWORK`), socket Docker (`DOCKER_SOCKET`) et tags d'images (`*_VERSION`),
  avec valeurs par défaut.
- `envs/.env.example` documente chaque variable : rôle, valeur par défaut, obligatoire ou non.
- `make check-env` (préalable des cibles d'instance) : exige `ENV=<env>` sur la ligne de commande,
  valide son format, refuse les versions vides ou `latest` et signale les variables obligatoires
  manquantes.
- `verify.sh` vérifie que chaque variable des fichiers compose est documentée dans `envs/.env.example`.
- Procédure de montée de version des images (`docs/montee-de-version.md`) : chemin de mise à jour
  GitLab, migration de schéma SonarQube et renouvellement du volume des plugins, version majeure de
  PostgreSQL, sauvegarde et retour arrière.
- `verify.sh` contrôle l'épinglage des images : variable `*_VERSION` pour chaque image compose, défaut
  versionné (`majeure.mineure`) et identique à `envs/.env.example`, images des scripts versionnées,
  aucun tag `latest`, aucune version vide ou `latest` dans `envs/*.env`.
- GitLab : port SSH affiché dans les URLs de clone (`gitlab_shell_ssh_port`).
- SonarQube : URL publique (`sonar.core.serverBaseURL`) issue de `SONARQUBE_EXTERNAL_URL` ;
  Grafana : `root_url` issue de `GRAFANA_EXTERNAL_URL`.
- Garde-fou contre les fuites de secrets `scripts/check-secrets.sh` (repris de Software Factory dans
  sa partie générique), exécuté par `make check-secrets`, `make verify` et la CI GitHub Actions
  sur chaque push et pull request ; mode `--history` pour l'historique de la branche.
- Hook pre-commit optionnel (`.githooks/pre-commit`), activé par `make install-hooks`.
- Profils de dimensionnement `PLATFORM_PROFILE` (`small`, `medium`, `large` ; défaut `medium`) :
  `config/profiles/<profil>.env` règle Puma, Sidekiq et le PostgreSQL embarqué de GitLab, ainsi que
  les heaps JVM de SonarQube. `make check-env` valide le profil, `make verify` contrôle les profils.
- Rétention des logs Loki : le compacteur purge les logs au-delà de `LOKI_RETENTION_PERIOD`
  (défaut 744h, soit 31 jours ; `0s` = illimitée), purge effective de l'ordre de 4h après l'échéance.
  `scripts/check-loki-config.sh`, appelé par `make check-env` et `make verify`, refuse une durée mal
  formée ou inférieure à 24h et valide la configuration résolue avec `loki -verify-config`
  (`make verify` télécharge désormais l'image Loki).

### Modifié

- **Une liste blanche par client du proxy de socket Docker** (`compose/socket-proxy.yml`) : Traefik et
  Promtail passent chacun par leur propre proxy (`socket-proxy-traefik`, `socket-proxy-promtail`), sur
  leur propre réseau interne. Traefik, exposé sur 80/443, n'a plus accès aux logs des conteneurs ;
  Promtail n'a plus accès aux événements ni à `/version`. `make verify` contrôle les listes blanches
  (client unique, options admises, logs réservés au proxy de Promtail) et l'isolement des réseaux.
  `make deploy` ignore les conteneurs orphelins pour décider d'une recréation forcée. Documentation :
  `docs/acces-docker.md`.
- **Verrous d'instance étendus** (`scripts/lib/verrou.sh`, détenteur `flock` factorisé) : `make bootstrap`
  tient le verrou du conteneur `gitlab-runner` pendant toutes ses étapes, l'étape SonarQube prend en
  plus un verrou dans le conteneur `sonarqube` (mot de passe admin, rotation du token), et `make smoke`
  prend le verrou d'instance : deux smoke tests, ou un smoke test et un bootstrap, ne s'exécutent plus
  en même temps sur une instance. Un battement toutes les 30 s garde active la connexion qui tient le
  verrou (contexte SSH d'une instance distante). Documentation : `docs/bootstrap.md`.
- `make smoke` valide `SONAR_TOKEN` auprès de SonarQube avant de lancer le pipeline (valeur jamais
  affichée) : un token révoqué est signalé tout de suite.
- Format du token d'analyse défini une seule fois (`MOTIF_TOKEN_SONAR`, `scripts/lib/sonarqube.sh`) :
  `scripts/bootstrap/outputs.sh` exige désormais 8 caractères au moins, comme le bootstrap.
- Un `make bootstrap` d'une version antérieure, refusé parce qu'un smoke test tient le verrou, annonce
  « un autre make bootstrap » ; le détenteur affiché est exact.

- **Token d'analyse SonarQube récupérable depuis tout poste** : référence dans le volume `sonarqube_data`
  de l'instance (`600`), `outputs/<env>.sonarqube-token` devient une copie locale rafraîchie à chaque
  bootstrap. Relancé depuis un autre poste, le bootstrap réutilise le token au lieu de le révoquer
  (variable CI `SONAR_TOKEN` et `outputs/<env>.env` restent valides). Rotation explicite par
  `make bootstrap ENV=<env> ROTATION=1`.
- README raccourci (présentation, démarrage rapide, configuration, commandes) : la documentation
  d'exploitation passe dans `docs/` (`initialisation.md`, `exposition.md`, `dimensionnement.md`,
  `logs.md`, `garde-fous.md`), à côté des pages existantes.
- **Services web derrière Traefik** : GitLab, SonarQube, Grafana, Portainer et PlantUML ne publient
  plus de port sur l'hôte ; ils sont servis sur `http://<hostname>` (défaut `<service>.localhost`).
  Portainer est servi en HTTP (port interne 9000) au lieu de HTTPS auto-signé sur 9443.
  URLs publiques par défaut (modèle, `make init`) : `http://<hostname>`.
  **Migration d'une instance existante** : corriger dans `envs/<env>.env` les URLs générées avant
  le proxy (`GITLAB_EXTERNAL_URL=http://localhost`, `SONARQUBE_EXTERNAL_URL=http://localhost:9000`,
  `GRAFANA_EXTERNAL_URL=http://localhost:3100`) en `http://<hostname du service>` — `make deploy`
  l'exige et indique les lignes —, ajouter si besoin les hostnames `*.localhost` à `/etc/hosts`,
  puis `make deploy` (services web recréés, volumes conservés).
- Outillage Claude Code migré en skills (`.claude/skills/`) : `implement-us`, `plan-epic`,
  `launch-wave` et `github`, qui embarque les scripts d'accès à GitHub et de suivi des US.
  `.claude/commands/`, `.claude/scripts/` et `.claude/workflows/` disparaissent.
- `verify.sh` : image `cytopia/yamllint` figée par son digest (aucun tag versionné publié).
- `verify.sh` déplacé dans `scripts/` (toujours lancé par `make verify`).
- `/launch-wave` ouvre les sessions des US dans [herdr](https://herdr.dev) au lieu de tmux
  (`us-worktree.sh` supprimé) ; herdr devient un prérequis pour lancer une vague.
- Réseau Docker renommé `factory-network` → `devops-platform` (paramétrable via `PLATFORM_NETWORK`).
  Au prochain `make deploy`, les conteneurs d'une instance existante sont recréés sur le nouveau
  réseau (quelques minutes d'indisponibilité de GitLab, volumes conservés) : `make deploy` détecte
  le changement de réseau et force la recréation, faute de quoi Compose se contente de reconnecter
  les conteneurs, qui ne redémarrent plus (`network factory-network not found`). Le réseau des jobs CI du
  runner déjà enregistré est réaligné par `make bootstrap`, ou à la main (`network_mode` dans
  `/etc/gitlab-runner/config.toml`). L'ancien réseau peut ensuite être supprimé :
  `docker network rm factory-network`.
- Conteneurs nommés par Compose (`devops-platform-<service>-1`) : plus de `container_name` fixe,
  donc plus de collision avec d'autres stacks de l'hôte. Les commandes ciblent un service
  (`docker compose exec <service>`) et non plus un nom (`docker exec <nom>`) ; `make verify` le contrôle.
  Au prochain `make deploy`, les conteneurs d'une instance existante sont recréés : GitLab indisponible
  quelques minutes, jobs CI en cours interrompus. Le label `container` des logs Loki prend les nouveaux
  noms (le dashboard, fondé sur le label `service`, n'est pas affecté).
- Volumes nommés explicitement (`devops-platform_<volume>`), sous le nom que leur donnait déjà
  Compose : données conservées, aucune migration. Conséquence : ne jamais lancer `up` sur un module
  seul ni sous un autre nom de projet (`-p`), les conteneurs créés partageraient les volumes de l'instance.
- Loki lancé avec `-config.expand-env=true` ; API de suppression `/loki/api/v1/delete` désactivée.
  Au prochain `make deploy`, une instance existante purge ses logs de plus de 31 jours (défaut) :
  fixer `LOKI_RETENTION_PERIOD` avant pour les conserver. La première compaction d'un gros volume
  `loki_data` peut générer un pic d'entrées/sorties disque.
- `GITLAB_EXTERNAL_URL`, `GITLAB_ROOT_PASSWORD`, `SONARQUBE_DB_PASSWORD` et `GRAFANA_ADMIN_PASSWORD`
  sont obligatoires : `docker compose` refuse de démarrer sans elles.

### Supprimé

- Publication du port du tunnel des agents Edge Portainer (`PORTAINER_EDGE_PORT`, 8000) : les agents
  Edge déjà enrôlés ne peuvent plus joindre l'instance.
- Variables de port web `GITLAB_HTTP_PORT`, `SONARQUBE_PORT`, `GRAFANA_PORT`, `PORTAINER_PORT` et
  `PLANTUML_PORT` (ignorées si encore présentes dans un `envs/<env>.env`).
- `make bootstrap-legacy` et ses scripts repris de Software Factory, qui créaient des données de test :
  remplacés par `make bootstrap` et `make smoke`. Variables `GITLAB_TEST_PROJECT_NAME` et
  `SONARQUBE_TEST_PROJECT_KEY` (ignorées si encore présentes).

### Corrigé

- `make check-env` et `make verify` valident la configuration Loki sur un moteur Docker du poste, quels
  que soient le contexte Docker courant et `DOCKER_HOST` (contexte courant s'il est local, sinon
  `default`) ; sans moteur local, contrôles statiques seuls avec un avertissement.
- `make deploy` ne refuse plus un conteneur d'un autre projet Compose attaché au réseau des jobs CI
  (projet co-localisé) ; le réseau de la plateforme et les volumes restent contrôlés.
- `scripts/instance.sh` : en distant (`DEPLOY_SSH`), le pré-test SSH consommait l'entrée standard
  destinée à `scripts/instance.sh compose <env> exec -T …` (`ssh -n`).
- GitLab : la concurrence Sidekiq était réglée par `sidekiq['max_concurrency']`, supprimé en GitLab
  17.0 et ignoré (Sidekiq tournait à 20). Elle passe par `sidekiq['concurrency']` : 10 avec le
  profil `medium`. Le profil `medium` porte aussi `max_connections` du PostgreSQL embarqué de 100 à 150.
  Au prochain `make deploy`, `gitlab` et `sonarqube` sont recréés (volumes conservés).

### Sécurité

- Mot de passe admin Grafana transmis par un secret Compose (`GF_SECURITY_ADMIN_PASSWORD__FILE`), comme
  celui de Portainer : il n'apparaît plus dans `docker inspect` ni dans `docker compose config`.
  Présence contrôlée par `make check-env` ; un secret vide fait refuser le démarrage de Grafana au lieu
  de créer le compte admin avec le mot de passe par défaut.
- Plus aucun secret en argument de processus dans les scripts (visible par `ps` ou `docker inspect`) :
  identifiants et jetons passent par l'entrée standard (`curl -K -`, API GitLab) ou par une variable
  d'environnement héritée (`CI_SERVER_TOKEN` de `gitlab-runner register`).

## [0.1.0] - 2026-10-05

Base de référence : extraction à l'identique de l'infrastructure de Software Factory (épopée 1).

### Ajouté

- README présentant la plateforme et sa cible de déploiement.
- Licence MIT.
- `.gitignore` excluant les fichiers d'environnement (`envs/*.env`, sauf `envs/.env.example`),
  les sorties du bootstrap (`outputs/`) et les certificats fournis (`config/certs/`).
- Arborescence `compose/`, `config/`, `envs/`, `scripts/`.
- Makefile auto-documenté : `make help` (cible par défaut) et `make verify`.
- Ce journal des modifications.
- Configuration Loki (`config/loki/`) et Promtail (`config/promtail/`) reprises de Software Factory.
  La collecte Promtail est limitée aux conteneurs du projet compose `devops-platform`.
- Provisioning Grafana (`config/grafana/provisioning/`) : datasource Loki par défaut et dashboard
  « Container Logs » (dossier *Plateforme*) avec des panneaux GitLab et SonarQube. Le dashboard
  `pipeline-runs` et les panneaux propres à Software Factory ne sont pas repris.
- `make deploy ENV=<env>` : démarre l'instance en local et attend que tous les services soient
  healthy ; refuse un fichier d'environnement absent ou contenant encore des valeurs `change_me`.
- Healthchecks pour `gitlab-runner` (métriques internes), `promtail` (sonde aussi Loki, dont l'image
  distroless n'en permet aucun) et `portainer`.
- `make bootstrap-legacy ENV=local` (temporaire) : scripts de bootstrap repris de Software Factory
  dans `scripts/legacy/` (GitLab, SonarQube, analyse de test), créant des données de test.
- Variable `SONARQUBE_ADMIN_PASSWORD` dans `envs/.env.example`.

### Modifié

- Portainer passe à la variante `2.45.1-alpine` (même version) pour permettre un healthcheck.

[Non publié]: https://github.com/Maskime/devops-platform/compare/v0.9.2...HEAD
[0.9.2]: https://github.com/Maskime/devops-platform/releases/tag/v0.9.2
[0.9.1]: https://github.com/Maskime/devops-platform/releases/tag/v0.9.1
[0.9.0]: https://github.com/Maskime/devops-platform/releases/tag/v0.9.0
[0.8.0]: https://github.com/Maskime/devops-platform/releases/tag/v0.8.0
[0.7.0]: https://github.com/Maskime/devops-platform/releases/tag/v0.7.0
[0.6.2]: https://github.com/Maskime/devops-platform/releases/tag/v0.6.2
[0.6.1]: https://github.com/Maskime/devops-platform/releases/tag/v0.6.1
[0.6.0]: https://github.com/Maskime/devops-platform/releases/tag/v0.6.0
[0.5.1]: https://github.com/Maskime/devops-platform/releases/tag/v0.5.1
[0.5.0]: https://github.com/Maskime/devops-platform/releases/tag/v0.5.0
[0.4.0]: https://github.com/Maskime/devops-platform/releases/tag/v0.4.0
[0.3.0]: https://github.com/Maskime/devops-platform/releases/tag/v0.3.0
[0.2.0]: https://github.com/Maskime/devops-platform/releases/tag/v0.2.0
[0.1.0]: https://github.com/Maskime/devops-platform/releases/tag/v0.1.0
