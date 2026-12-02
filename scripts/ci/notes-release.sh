#!/usr/bin/env bash
# Notes de la release GitHub d'une version (workflow release, .github/workflows/release.yml ;
# docs/deploiement-github.md, « Publier une version »), tirées de CHANGELOG.md :
#   - corps : section « ## [X.Y.Z] » sans son en-tête, suivie du lien « Journal complet » vers la
#     comparaison avec le tag de version précédent (omis s'il n'y en a pas) ;
#   - titre (--titre) : « vX.Y.Z — <première phrase du chapeau> », chapeau = premier paragraphe de la
#     section (lignes recollées), phrase coupée au premier « . » ; « vX.Y.Z » seul sans chapeau.
# Le tag n'a pas besoin d'exister : make verify contrôle les notes avant la pose du tag.
# Erreurs émises en annotations GitHub (::error::). Lecture seule.
#
# Usage : scripts/ci/notes-release.sh [--titre] <tag vX.Y.Z>
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"
# shellcheck source=scripts/lib/version.sh
source "$ROOT/scripts/lib/version.sh"

DEPOT_URL="https://github.com/Maskime/devops-platform"
CHANGELOG="CHANGELOG.md"

erreur() { echo "::error::$*" >&2; exit 1; }

mode=corps
if [[ "${1:-}" == --titre ]]; then mode=titre; shift; fi
(($# == 1)) || erreur "usage : $0 [--titre] <tag vX.Y.Z>"
tag="$1"
[[ "$tag" =~ $SEMVER_REGEX ]] \
  || erreur "Tag « $tag » refusé : tag de version v<X>.<Y>.<Z> attendu (sans zéro initial ni suffixe)."
version="${tag#v}"
[[ -f "$CHANGELOG" ]] || erreur "$CHANGELOG introuvable."

# Section de la version : de l'en-tête « ## [X.Y.Z] » (seul ou suivi de « - <date> ») jusqu'à l'en-tête
# suivant ou aux définitions de liens. Comparaison de chaînes : la version n'est pas une regex.
section="$(awk -v en_tete="## [$version]" '
  dans && (/^## \[/ || /^\[[^]]+\]: /) { exit }
  dans { print; next }
  index($0, en_tete) == 1 {
    reste = substr($0, length(en_tete) + 1)
    if (reste == "" || substr(reste, 1, 3) == " - ") dans = 1
  }
' "$CHANGELOG" | sed '/[^[:space:]]/,$!d')"
[[ -n "$section" ]] || erreur "Section « ## [$version] » absente de $CHANGELOG (ou vide)."

if [[ "$mode" == titre ]]; then
  # Chapeau : lignes jusqu'à la première ligne vide ou au premier sous-titre « ### »
  chapeau="$(awk '/^[[:space:]]*$/ || /^###/ { exit } { printf "%s%s", (n++ ? " " : ""), $0 }' <<<"$section")"
  phrase="${chapeau%%. *}"
  phrase="${phrase%.}"
  if [[ -n "$phrase" ]]; then printf '%s — %s\n' "$tag" "$phrase"; else printf '%s\n' "$tag"; fi
  exit 0
fi

# Tag de version précédent : plus haut tag vX.Y.Z strictement inférieur
precedent=""
while IFS= read -r t; do
  [[ "$t" =~ $SEMVER_REGEX ]] || continue
  [[ "$(version_comparer "$t" "$tag")" == -1 ]] || continue
  if [[ -z "$precedent" || "$(version_comparer "$t" "$precedent")" == 1 ]]; then precedent="$t"; fi
done < <(git tag -l 'v*')

printf '%s\n' "$section"
if [[ -n "$precedent" ]]; then
  printf '\n**Journal complet** : %s/compare/%s...%s\n' "$DEPOT_URL" "$precedent" "$tag"
fi
