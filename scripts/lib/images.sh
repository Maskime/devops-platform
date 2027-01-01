#!/usr/bin/env bash
# Images utilitaires lancées par les scripts (docker run), partagées par scripts/instance.sh (copie et
# nettoyage des fichiers de config sur l'hôte cible) et scripts/smoke.sh (sentinelles de l'isolation des
# projets co-localisés). Montée de version : docs/montee-de-version.md.
# Fichier à sourcer : ne modifie pas les options du shell appelant.

# Dernière stable, tag figé par son digest
# shellcheck disable=SC2034 # lue par les scripts qui sourcent ce fichier
readonly BUSYBOX_IMAGE="busybox:1.38.0@sha256:850f8d5ddea5167d5818f023fbbf809d9dcffc9d3c844e597e26b27b401ab7d5"
