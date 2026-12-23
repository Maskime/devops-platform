# Préparation d'un serveur

`scripts/host-prereqs.sh` installe et règle sur un serveur neuf tout ce dont la plateforme a besoin :
Docker Engine et le plugin Compose, `vm.max_map_count` pour SonarQube, un `/etc/docker/daemon.json`
borné, l'ouverture des ports dans le pare-feu, un nettoyage Docker quotidien, la reprise des projets
Compose après un redémarrage du serveur, une taille bornée du journal systemd et une alerte e-mail
quand le disque se remplit. Il est **idempotent** : chaque étape contrôle l'état avant d'agir, une
nouvelle exécution n'affiche que des `✔` et termine par « 0 modification(s) ».

## Exécution

Le script est autonome (aucun autre fichier du repo requis) et s'exécute **sur le serveur, en root** :

```bash
scp scripts/host-prereqs.sh <serveur>:/tmp/
ssh -t <serveur> sudo bash /tmp/host-prereqs.sh --port-ssh-gitlab 2222
```

| Option | Rôle |
|---|---|
| `--port-ssh-gitlab <port>` | Port SSH de GitLab publié sur l'hôte : reprendre `GITLAB_SSH_PORT` de `envs/<env>.env` (défaut : 2222) |
| `--sans-https` | N'ouvre pas 443 : instance en `TLS_MODE=none` |
| `--redemarrer-docker` | Autorise le redémarrage de Docker pour appliquer `daemon.json` même si des conteneurs tournent |
| `--reprise-projet <projet>` | Active aussi la [reprise après une interruption](#reprise-après-une-interruption) d'un autre projet Compose, par exemple le frontal d'hôte (`--reprise-projet frontal`). Répétable |
| `-h`, `--aide` | Aide |

Chaque ligne de sortie est `✔` (déjà conforme), `➜` (modifié) ou `⚠` (à traiter par l'opérateur,
rappelé dans le résumé final). Le script s'arrête sur une erreur explicite dès qu'une situation exige
une décision de l'opérateur ; il est alors relancé une fois celle-ci prise.

## Étapes

### Docker Engine et plugin Compose

- **Debian et Ubuntu** (`ID` de `/etc/os-release`) : installation depuis le dépôt officiel Docker
  (clé `/etc/apt/keyrings/docker.asc`, dont l'empreinte est vérifiée, et source
  `/etc/apt/sources.list.d/docker.sources`), paquets `docker-ce`, `docker-ce-cli`, `containerd.io`,
  `docker-buildx-plugin`, `docker-compose-plugin`, plus `ca-certificates`, `curl`, `gnupg` et `jq`.
  Une source `download.docker.com` déjà déclarée (ancienne procédure, `docker.list`) est réutilisée.
- **Autres distributions** (dérivés compris) : Docker Engine, le plugin Compose et `jq` doivent déjà
  être installés ; le script contrôle les versions et poursuit.
- **Versions minimales** : Engine 25.0, Compose 2.24.0. Une version plus ancienne arrête le script :
  la mise à jour de Docker redémarre les conteneurs, elle reste une décision de l'opérateur (voir plus
  bas).
- **Installations refusées** : Docker en **snap** (il ignore `/etc/docker/daemon.json`) et les paquets
  de la distribution **`docker.io`** ou **`podman-docker`** (en conflit avec `docker-ce`). Plateforme
  arrêtée, les désinstaller (`snap remove docker`, ou `apt-get remove docker.io podman-docker`, qui
  conserve images et volumes dans `/var/lib/docker`), puis relancer le script.
- Le service `docker` est activé au démarrage et démarré. Aucun utilisateur n'est ajouté au groupe
  `docker` (accès équivalent à root).

À la première installation, le script installe la dernière version du dépôt : deux serveurs préparés à
des dates différentes peuvent avoir des Engines différents (images de la plateforme, elles, épinglées).

### `/etc/docker/daemon.json`

| Clé | Valeur | Effet |
|---|---|---|
| `log-driver` | `json-file` | Pilote lu par Promtail via l'API Docker |
| `log-opts` | `max-size: 10m`, `max-file: 3` | 30 Mo de logs au plus par conteneur |
| `builder.gc` | `enabled: true`, `defaultMaxUsedSpace: 10GB` | Cache de build (jobs CI du runner) borné à 10 Go |

Avant l'Engine 28, la limite du cache s'écrit `defaultKeepStorage` (choisie selon la version installée).

- Les **autres clés** d'un fichier existant sont conservées. Une valeur différente sur une clé gérée est
  remplacée et signalée (`⚠`) ; `log-opts` est remplacé en bloc (les options d'un autre pilote
  empêcheraient Docker de démarrer). L'ancien fichier est sauvegardé (`daemon.json.<date>.bak`).
- Sur un serveur neuf, le fichier est posé **avant** l'installation : Docker démarre directement avec.
- Docker ne relit pas ces réglages à chaud. Si le fichier est plus récent que le démarrage de Docker :
  sans conteneur en cours, Docker est redémarré ; sinon le script **ne redémarre pas** (cela arrêterait
  la plateforme) et l'indique à chaque exécution (`⚠`) jusqu'à un `systemctl restart docker` dans une
  fenêtre de maintenance, ou une relance avec `--redemarrer-docker`.
- Les options de logs ne s'appliquent qu'aux conteneurs **créés** après le redémarrage :
  `docker compose … up -d --force-recreate` (volumes conservés) pour les étendre aux conteneurs
  existants.

### `vm.max_map_count`

Elasticsearch, embarqué dans SonarQube, exige `vm.max_map_count` ≥ 524288. Le script applique cette
valeur à chaud et la persiste dans `/etc/sysctl.d/99-zz-devops-platform.conf` ; une valeur plus élevée
déjà en place est conservée, jamais abaissée.

Les fichiers sysctl sont appliqués au démarrage par ordre alphabétique de nom (le dernier l'emporte),
puis `/etc/sysctl.conf`. Si un fichier lu après le nôtre fixe une valeur inférieure, la valeur
retomberait au redémarrage : le script s'arrête en citant ce fichier, sans le modifier.

### Pare-feu

Si **ufw** ou **firewalld** est actif, le script y autorise uniquement les ports de la plateforme :
`80/tcp`, `443/tcp` (sauf `--sans-https`) et le port SSH de GitLab (zone par défaut et configuration
permanente pour firewalld). Aucune règle n'est supprimée ; le SSH de l'hôte n'est pas touché. Derrière
un [frontal d'hôte](frontal.md) (`EXPOSITION=frontal`), 80 et 443 sont publiés par le frontal et non
par la plateforme, mais doivent rester ouverts.

Sans pare-feu actif, rien n'est fait : en activer un pourrait couper l'accès SSH au serveur.

> Les ports publiés par Docker **contournent** ufw et firewalld (règles iptables/nftables propres à
> Docker). La garantie « uniquement 80, 443 et SSH GitLab » vient des `ports:` des fichiers compose,
> contrôlés par `make verify` (voir [Exposition](exposition.md)). Un pare-feu en amont (fournisseur
> cloud, routeur) reste la protection de référence.

### Nettoyage Docker planifié

Le script installe `/usr/local/sbin/devops-platform-prune` et le lance chaque nuit vers 03:30 (délai
aléatoire de 30 min au plus) par le timer systemd `devops-platform-prune.timer`. Une exécution manquée
(serveur éteint) est rattrapée au démarrage. Les unités sont posées dans
`/usr/local/lib/systemd/system/`.

Il ne supprime que ce qu'**aucun conteneur n'utilise**, démarré ou arrêté. Il est donc sûr plateforme
démarrée :

| Étape | Supprimé | Report ou saut |
|---|---|---|
| Conteneurs des jobs CI | Conteneurs du runner arrêtés depuis plus de 24 h | — |
| Volumes de cache du runner | Volumes `com.gitlab.gitlab-runner.type=cache` qu'aucun conteneur n'utilise | Reporté s'il reste un conteneur du runner (job en cours) |
| Images Renovate | Toutes sauf la plus récente (date de création), sans condition d'âge | Reporté s'il reste un conteneur du runner (job en cours) |
| Images | Images non référencées par un conteneur, créées il y a plus de 7 jours | Sauté s'il n'existe aucun conteneur Compose |
| Cache de build | Cache inutilisé depuis plus de 7 jours | — |

**Jamais supprimés :**
- les volumes de la plateforme (données GitLab, SonarQube, PostgreSQL, Grafana, Loki…) ;
- les réseaux ;
- les conteneurs arrêtés de la plateforme.

**Comportements à connaître :**
- **Ancienneté des images.** Le délai porte sur la date de **création** de l'image (en amont), pas sur
  son téléchargement. Une image inutilisée est donc presque toujours supprimée, y compris une image
  tirée la veille pour préparer une montée de version (`docker compose pull`), à re-télécharger.
- **Images Renovate.** Repérées par leur label `org.opencontainers.image.source`
  (`https://github.com/renovatebot/renovate`), qu'une image construite à partir de Renovate porte aussi.
  Si un projet fige une version plus ancienne que la dernière téléchargée (MR de mise à jour en
  attente), elle est re-téléchargée au job suivant. La plus récente reste soumise à la règle générale :
  inutilisée et créée il y a plus de 7 jours, elle est supprimée à l'étape suivante. L'étape ne fait
  rien s'il n'y a pas d'image Renovate.
- **Jobs CI.** Les images des jobs et du helper du runner sont re-téléchargées après chaque
  nettoyage. Les caches CI (`/cache`, `/builds` en stratégie `fetch`) repartent de zéro.
- **Plateforme arrêtée par `docker compose down`.** Ses conteneurs n'existent plus, ses images ne sont
  plus protégées : l'étape « images » est sautée pour les conserver. `stop` les conserve dans tous les
  cas.

**Exploitation :**
- **Lancement manuel** : `systemctl start devops-platform-prune.service`, ou
  `devops-platform-prune [--delai <n>h]` (`--delai` change le délai de 7 jours, `168h`, sans effet sur les images Renovate).
- **Journal** : `journalctl -u devops-platform-prune`. Il n'est pas collecté par Promtail, donc
  absent de Grafana.
- **Docker arrêté** : le service ne démarre pas, et ne relance jamais Docker.
- **Code de retour** : non nul si une étape échoue, l'unité apparaît alors dans
  `systemctl --failed`.
- **Désactivation durable** : `systemctl mask --now devops-platform-prune.timer`. `host-prereqs.sh`
  respecte le masque ; `systemctl unmask` puis une relance du script le réactivent.
- **Modification** : le script et les unités sont réécrits par `host-prereqs.sh`. Toute modification
  se fait dans le repo, pas sur le serveur.

### Reprise après une interruption

Après une coupure ou un redémarrage du serveur, Docker relance seul les conteneurs : tous les services
sont en `restart: unless-stopped`. Il les relance en parallèle, sans tenir compte des `depends_on`.
Le script installe `/usr/local/sbin/devops-platform-reprise` et l'unité template
`devops-platform-reprise@.service` (dans `/usr/local/lib/systemd/system/`). Il en active une instance
par projet Compose : `devops-platform` toujours, plus un projet par option `--reprise-projet`.
Chaque instance juge son propre projet : un projet en échec ne marque pas les autres.

Au démarrage, après Docker, chaque instance :

1. attend que les conteneurs du projet soient sains : `healthy`, ou démarrés s'ils n'ont pas de
   healthcheck (Loki) ;
2. relance, dans l'ordre des `depends_on` (une fois leurs dépendances satisfaites), les conteneurs
   que Docker n'a pas pu démarrer, et ceux qui restent `unhealthy` alors qu'ils ont des dépendances.
   Trois tentatives au plus par conteneur, à deux minutes d'écart. Un conteneur `unhealthy` sans
   dépendance (GitLab, PostgreSQL) n'est pas relancé, l'ordre de démarrage n'étant pas en cause :
   il est signalé dans le journal ;
3. se termine en succès quand tout est sain, ou en échec au bout du délai (15 min), en nommant les
   services en défaut.

Rien n'est fait à l'extinction : Docker arrête les conteneurs comme d'habitude.

| État (`systemctl status devops-platform-reprise@<projet>`) | Signification |
|---|---|
| `active (running)` | Attente de la convergence, au démarrage ou après une relance manuelle |
| `active (exited)` | Projet sain, ou arrêté volontairement, ou absent de l'hôte (voir le journal) |
| `failed` | Projet non convergé au bout du délai : visible dans `systemctl --failed` |

**Arrêts volontaires respectés :**
- **Projet entier** (`make stop`, `docker compose stop`) : il reste arrêté au redémarrage du
  serveur, l'unité le journalise et se termine en succès. Après `make down`, il n'y a plus de
  conteneurs : rien à reprendre.
- **Un service seul** (`docker compose stop gitlab-runner`) : il reste arrêté et l'unité ne l'attend
  pas. Docker enregistre l'arrêt manuel dans son état interne, que le script lit en root.
- **Conteneur en `restart: always`** (projet ajouté par `--reprise-projet`) : Docker le relance au
  démarrage même après un stop. Le script le signale (`⚠`) : passer ces services en `unless-stopped`.

**Exploitation :**
- **Journal** : `journalctl -u devops-platform-reprise@<projet>`. Les échecs seuls :
  `journalctl -p err -u devops-platform-reprise@<projet>`.
- **Vérification immédiate**, sans redémarrer le serveur :
  `systemctl restart devops-platform-reprise@<projet>`, puis `journalctl -fu …`. La commande rend
  la main aussitôt. `start` est sans effet sur une unité déjà `active`.
- **Délai de convergence** : 15 min par défaut, à ajuster par drop-in pour un projet
  (`systemctl edit devops-platform-reprise@<projet>`) ou pour tous
  (`systemctl edit devops-platform-reprise@.service`) :
  ```ini
  [Service]
  Environment=DELAI=30m
  ```
  Valeurs `<n>s`, `<n>m` ou `<n>h`. Au-delà de 6 h, relever aussi `RuntimeMaxSec`, la borne de
  l'unité.
- **Projet déclaré mais absent** (aucun conteneur, par exemple un serveur pas encore déployé) :
  signalé dans le journal, sans échec. Les projets non déclarés ne sont jamais touchés.
- **Redémarrage de Docker** (`systemctl restart docker`, mise à jour) : l'unité dépend de Docker,
  la vérification est donc relancée.
- **Désactivation** : `systemctl disable devops-platform-reprise@<projet>`. Le script n'active pas
  un projet absent de ses options mais ne le désactive pas non plus, il le liste. Pour la
  plateforme, `systemctl mask devops-platform-reprise@devops-platform`, respecté par le script.
- **Docker arrêté** : l'unité ne démarre pas, et ne relance jamais Docker.

### Journal systemd

Sans réglage, journald garde jusqu'à 4 Go ou 100 fichiers : plusieurs Go et des mois d'historique sur
un serveur exposé (tentatives SSH). Le script pose le drop-in
`/etc/systemd/journald.conf.d/50-devops-platform.conf` (`SystemMaxUse=500M`), environ deux semaines
d'historique au rythme d'un serveur ordinaire, puis redémarre `systemd-journald` si le fichier est plus
récent que son démarrage (sans effet sur les services, qui gardent leur connexion au journal).

- **Historique supprimé.** journald retire aussitôt les entrées les plus anciennes au-delà de
  500 Mo : sur un serveur déjà en service, la première exécution efface cet historique, sans retour
  possible. Les fichiers actifs peuvent dépasser un peu la limite.
- **Réglage existant respecté.** Si `SystemMaxUse` est déjà fixé ailleurs avant le passage du script,
  rien n'est posé (`✔ déjà limité par l'opérateur`).
- **Autre valeur.** Créer un fichier lu après le nôtre, par exemple
  `/etc/systemd/journald.conf.d/90-local.conf` :
  ```ini
  [Journal]
  SystemMaxUse=1G
  ```
  puis `systemctl restart systemd-journald` : le script signale la surcharge mais ne redémarre
  journald que lorsqu'il modifie son propre fichier.
- **Contrôle** : `journalctl --disk-usage`, et
  `systemd-analyze cat-config systemd/journald.conf | grep SystemMaxUse` pour la valeur lue.
- **Retrait** : supprimer le fichier, puis `systemctl restart systemd-journald` ; il est reposé à la
  prochaine exécution du script.

### Alerte d'occupation du disque

Le script installe `/usr/local/sbin/devops-platform-disque` et le lance toutes les 5 min par le timer
systemd `devops-platform-disque.timer` (unités dans `/usr/local/lib/systemd/system/`). Il lit
l'occupation de `/` (espace **et** inodes, la plus forte des deux) et envoie un ping à deux checks
[healthchecks.io](https://healthchecks.io) : succès sous le seuil, `/fail` au-dessus. healthchecks.io
envoie l'e-mail, uniquement au changement d'état du check : un message par dépassement, puis un message
de retour à la normale.

| Seuil | Déclenchement | Retour à la normale | Variables |
|---|---|---|---|
| Alerte | 85 % | sous 82 % | `SEUIL_ALERTE`, `RETOUR_ALERTE` |
| Critique | 93 % | sous 90 % | `SEUIL_CRITIQUE`, `RETOUR_CRITIQUE` |

L'écart entre déclenchement et retour évite les oscillations. La mémoire d'un seuil franchi est un
fichier vide dans `/run/devops-platform-disque` (en mémoire) : rien n'est écrit sur le disque
surveillé, l'alerte part donc encore disque plein. Si le serveur, le timer ou le script s'arrête, les
pings cessent et healthchecks.io alerte après la période de grâce.

**Mise en place (par serveur) :**

1. Sur healthchecks.io, créer deux checks, par exemple `<serveur>-disque-alerte` et
   `<serveur>-disque-critique` : **période 5 min, grâce 30 min**, notification e-mail activée. Les URL
   de ping sont des secrets : ni dans le repo, ni dans un ticket.
2. Créer la configuration, lisible par root seul :
   ```bash
   sudo install -d -m 0755 /etc/devops-platform
   sudo test -e /etc/devops-platform/disque.env || sudo install -m 0600 /dev/null /etc/devops-platform/disque.env
   sudoedit /etc/devops-platform/disque.env
   ```
   ```ini
   PING_ALERTE=https://hc-ping.com/<uuid du check alerte>
   PING_CRITIQUE=https://hc-ping.com/<uuid du check critique>
   # Facultatif, valeurs par défaut
   SEUIL_ALERTE=85
   RETOUR_ALERTE=82
   SEUIL_CRITIQUE=93
   RETOUR_CRITIQUE=90
   ```
3. Relancer `host-prereqs.sh`. Sans ce fichier, le timer est installé mais le service ne démarre pas
   (`ConditionPathExists`) : la surveillance est inactive, ce que le script rappelle (`✔`).

**Test des e-mails**, sans remplir le disque : changer provisoirement les quatre seuils dans
`disque.env`, puis `systemctl start devops-platform-disque.service` (une minute entre deux lancements) :

1. les quatre à `101` : les deux checks sont « up » ;
2. les quatre à `1` : deux e-mails « down » ;
3. relancer sans rien changer : aucun nouvel e-mail ;
4. les quatre à `101` : deux e-mails « up » ;
5. remettre 85 / 82 / 93 / 90.

Sans e-mail reçu : vérifier les indésirables et l'intégration e-mail du check.

**Exploitation :**
- **Journal** : `journalctl -u devops-platform-disque` (franchissements de seuil et erreurs ; un
  passage sans changement n'écrit rien). Le corps de chaque ping donne l'occupation, visible sur
  healthchecks.io.
- **Code de retour** : non nul si la mesure ou un ping échoue (surveillance en panne), pas pour un
  disque trop plein.
- **Désactivation** : `systemctl mask --now devops-platform-disque.timer`, respecté par
  `host-prereqs.sh`, **et** mettre les deux checks en pause sur healthchecks.io, sinon ils alertent sur
  l'absence de ping.

**Limites :**
- Dépendance à healthchecks.io et à Internet : une coupure de plus de 35 min déclenche l'alerte
  « absence de ping ». Pas de second canal.
- Un seul e-mail par dépassement : s'il est manqué, seul le seuil critique relance. Des rappels
  périodiques se règlent dans les préférences du compte healthchecks.io.
- Un check déjà « down » n'envoie rien quand les pings cessent : entre 85 et 93 %, un arrêt de la
  surveillance n'est signalé que par le check critique, et au-delà de 93 % il ne l'est pas.
- Un redémarrage du serveur entre les deux valeurs d'un seuil efface sa mémoire : le retour à la
  normale peut partir un peu tôt.

## Mise à jour de Docker

Le script n'installe que les paquets manquants et ne met jamais Docker à jour. La mise à jour
(`apt-get install --only-upgrade docker-ce docker-ce-cli containerd.io docker-buildx-plugin
docker-compose-plugin`) redémarre Docker, donc tous les conteneurs : à faire dans une fenêtre de
maintenance, puis vérifier l'état avec `docker compose … ps`.
