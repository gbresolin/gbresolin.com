#!/usr/bin/env bash
#
# Contrôles du site en ligne, après un déploiement.
#
#   bash scripts/verifier-en-ligne.sh https://www.gbresolin.com
#
# Appelé par le workflow GitHub Actions après l'envoi FTPS, et par
# scripts/deploy.sh après un envoi en production. Une seule implémentation
# pour les deux chemins : un contrôle ajouté ici vaut pour la CI comme pour la
# ligne de commande.
#
# Ce qu'on vérifie n'est pas « le site répond » — c'est que les règles du
# .htaccess sont bien actives. Elles ne vivent dans aucun test, elles ne se
# voient pas dans le build, et une CSP ou un 410 perdus ne se remarquent que
# des semaines plus tard.

set -euo pipefail

BASE="${1:-}"
if [ -z "$BASE" ]; then
  echo "usage : $0 <url-de-base>" >&2
  exit 2
fi
BASE="${BASE%/}" # jamais de slash final : on concatène des chemins ensuite

DELAI=20
ECHECS=0

# Le HTML est servi en max-age=0, must-revalidate, mais l'envoi vient tout
# juste de se terminer : on laisse le serveur reprendre son souffle.
sleep 5

# Code de la PREMIÈRE réponse, sans suivre les redirections : c'est le code
# lui-même qu'on vérifie, pas la page d'arrivée.
code() {
  curl -sS -o /dev/null -w '%{http_code}' --max-time "$DELAI" "$1" 2>/dev/null || echo "000"
}

destination() {
  curl -sS -o /dev/null -w '%{redirect_url}' --max-time "$DELAI" "$1" 2>/dev/null || echo ""
}

verifier() {
  local libelle="$1" url="$2" attendu="$3" obtenu
  obtenu=$(code "$url")

  if [ "$obtenu" = "$attendu" ]; then
    printf '  ✓ %-42s %s\n' "$libelle" "$obtenu"
  else
    printf '  ✗ %-42s %s (attendu %s)\n' "$libelle" "$obtenu" "$attendu"
    ECHECS=$((ECHECS + 1))
  fi
}

# Pour une page, ce qui compte est qu'elle finisse par s'afficher : on suit
# donc les redirections. Apache ajoute lui-même le slash final aux dossiers —
# /mentions-legales répond 301 vers /mentions-legales/, et exiger un 200 sec
# ferait échouer un contrôle sur un comportement parfaitement normal.
verifier_page() {
  local libelle="$1" url="$2" obtenu
  obtenu=$(curl -sSL -o /dev/null -w '%{http_code}' --max-time "$DELAI" "$url" 2>/dev/null || echo "000")

  if [ "$obtenu" = "200" ]; then
    printf '  ✓ %-42s %s\n' "$libelle" "$obtenu"
  else
    printf '  ✗ %-42s %s (attendu 200)\n' "$libelle" "$obtenu"
    ECHECS=$((ECHECS + 1))
  fi
}

# Certaines réponses sont justes sous plusieurs formes : un fichier protégé
# peut répondre 403 comme 404, les deux conviennent.
verifier_parmi() {
  local libelle="$1" url="$2" obtenu
  shift 2
  obtenu=$(code "$url")

  for attendu in "$@"; do
    if [ "$obtenu" = "$attendu" ]; then
      printf '  ✓ %-42s %s\n' "$libelle" "$obtenu"
      return
    fi
  done

  printf '  ✗ %-42s %s (attendu %s)\n' "$libelle" "$obtenu" "$*"
  ECHECS=$((ECHECS + 1))
}

echo "▸ Contrôles sur $BASE"

# --- Canonicalisation -------------------------------------------------------

# Une seule URL par page, sinon les moteurs voient plusieurs sites : c'est le
# premier bloc du .htaccess, et le plus facile à perdre.
verifier "HTTP redirige"  "${BASE/https:\/\//http://}/" 301

if [[ "$BASE" == https://www.* ]]; then
  SANS_WWW="${BASE/https:\/\/www./https://}"
  verifier "sans www redirige" "$SANS_WWW/" 301

  CIBLE_WWW=$(destination "$SANS_WWW/")
  case "$CIBLE_WWW" in
    "$BASE"/*|"$BASE") printf '  ✓ %-42s %s\n' "… vers www" "$CIBLE_WWW" ;;
    *)
      printf '  ✗ %-42s %s\n' "… vers www" "${CIBLE_WWW:-aucune destination}"
      ECHECS=$((ECHECS + 1))
      ;;
  esac
fi

# --- Les pages --------------------------------------------------------------

verifier_page "accueil"          "$BASE/"
verifier_page "mentions légales" "$BASE/mentions-legales"

# La page projet n'est pas écrite en dur : elle est prise dans le sitemap en
# ligne. Contrôle deux choses à la fois — le sitemap est servi, et la page
# qu'il annonce existe vraiment.
SITEMAP=$(curl -sS --max-time "$DELAI" "$BASE/sitemap-0.xml" 2>/dev/null || echo "")

if [ -z "$SITEMAP" ]; then
  printf '  ✗ %-42s %s\n' "sitemap" "illisible"
  ECHECS=$((ECHECS + 1))
else
  printf '  ✓ %-42s %s\n' "sitemap" "servi"

  PROJET=$(printf '%s' "$SITEMAP" \
    | grep -o '<loc>[^<]*/projets/[^<]*</loc>' \
    | head -1 | sed 's|</\?loc>||g' || true)

  if [ -n "$PROJET" ]; then
    verifier_page "une page projet" "$PROJET"
  else
    printf '  ✗ %-42s %s\n' "une page projet" "aucune dans le sitemap"
    ECHECS=$((ECHECS + 1))
  fi
fi

# --- L'héritage WordPress ---------------------------------------------------

# Les 301 des anciens articles et les 410 des routes PHP sont la seule chose
# qui empêche les liens existants de tomber en 404 et les scanners de sonder
# indéfiniment. Rien dans le build ne les protège.
verifier "ancien blog redirige"  "$BASE/blog" 301
verifier "ancien article redirige" "$BASE/laravel-9-sortie-imminente-80" 301
verifier "route WordPress éteinte" "$BASE/wp-login.php" 410
verifier "wp-content éteint"      "$BASE/wp-content/uploads/x.png" 410

# --- Ce qui ne doit pas être servi ------------------------------------------

verifier "page inexistante"       "$BASE/cette-page-n-existe-pas" 404

# L'action FTP dépose sur le serveur son inventaire des fichiers déployés.
# Lisible publiquement, il donne la carte du site.
verifier_parmi "inventaire FTP non lisible" \
  "$BASE/.ftp-deploy-sync-state.json" 403 404

# --- Les en-têtes -----------------------------------------------------------

# La CSP est ce qui rend crédible la promesse « aucune requête tierce » sur
# laquelle s'appuient les mentions légales.
ENTETES=$(curl -sSI --max-time "$DELAI" "$BASE/" 2>/dev/null || echo "")

for entete in Content-Security-Policy X-Content-Type-Options Referrer-Policy \
  Strict-Transport-Security; do
  if printf '%s' "$ENTETES" | grep -qi "^$entete:"; then
    printf '  ✓ %-42s %s\n' "en-tête $entete" "présent"
  else
    printf '  ✗ %-42s %s\n' "en-tête $entete" "absent"
    ECHECS=$((ECHECS + 1))
  fi
done

# --- Verdict ----------------------------------------------------------------

echo
if [ "$ECHECS" -gt 0 ]; then
  echo "✗ $ECHECS contrôle(s) en échec sur $BASE." >&2
  exit 1
fi

echo "✓ Le site en ligne répond comme attendu."
