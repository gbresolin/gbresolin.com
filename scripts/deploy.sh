#!/usr/bin/env bash
#
# Déploiement de gbresolin.com vers o2switch, par rsync sur SSH.
#
#   npm run deploy            → préproduction
#   npm run deploy:prod       → production (avec confirmation)
#   npm run deploy -- --dry   → simulation, rien n'est écrit sur le serveur
#
# La configuration vit dans .env.deploy, jamais versionné.
# Voir .env.deploy.example pour le modèle.
#
# La production passe normalement par GitHub Actions : pousser sur `main`
# suffit, et le workflow n'a pas besoin qu'une IP soit en liste blanche. Ce
# script reste pour deux usages : la préproduction, qu'il est le seul à savoir
# marquer en noindex, et le secours quand GitHub est indisponible. Il exige
# alors une machine dont l'IP est autorisée dans cPanel › Autorisation SSH.

set -euo pipefail

RACINE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$RACINE"

CIBLE="preproduction"
DRY=""

for arg in "$@"; do
  case "$arg" in
    --prod) CIBLE="production" ;;
    --dry) DRY="--dry-run" ;;
    *) echo "Option inconnue : $arg" >&2; exit 1 ;;
  esac
done

# --- Configuration ----------------------------------------------------------

if [ ! -f .env.deploy ]; then
  echo "✗ Fichier .env.deploy absent." >&2
  echo "  Copiez .env.deploy.example en .env.deploy et renseignez-le." >&2
  exit 1
fi

# shellcheck disable=SC1091
set -a; source .env.deploy; set +a

for var in SSH_HOTE SSH_UTILISATEUR CHEMIN_PREPRODUCTION CHEMIN_PRODUCTION; do
  if [ -z "${!var:-}" ]; then
    echo "✗ Variable $var manquante dans .env.deploy" >&2
    exit 1
  fi
done

SSH_PORT="${SSH_PORT:-22}"
CLE="${SSH_CLE:-$HOME/.ssh/id_ed25519_o2switch}"

if [ "$CIBLE" = "production" ]; then
  DESTINATION="$CHEMIN_PRODUCTION"
else
  DESTINATION="$CHEMIN_PREPRODUCTION"
fi

# Un chemin vide enverrait le site dans le dossier de connexion et le --delete
# y détruirait tout. On refuse aussi la racine par précaution.
case "$DESTINATION" in
  ""|"/"|"~"|"~/") echo "✗ Chemin de destination dangereux : « $DESTINATION »" >&2; exit 1 ;;
esac

# --- Contrôles --------------------------------------------------------------

echo "▸ Cible      : $CIBLE"
echo "▸ Destination: $SSH_UTILISATEUR@$SSH_HOTE:$DESTINATION"
[ -n "$DRY" ] && echo "▸ Mode       : simulation (aucune écriture)"
echo

# `astro build` ne vérifie pas les types : sans cette étape, une régression de
# typage part en ligne sans que rien ne bronche. Vaut aussi pour la
# préproduction — relire un site construit sur du code cassé n'apprend rien.
echo "▸ Vérification des types…"
npm run --silent check

if [ "$CIBLE" = "production" ]; then
  # La préproduction est justement faite pour relire les textes provisoires ;
  # la production, non.
  echo "▸ Vérification du contenu…"
  npm run --silent check:contenu

  if [ -z "$DRY" ]; then
    read -r -p "Déployer en PRODUCTION sur $SSH_HOTE ? [oui/N] " reponse
    [ "$reponse" = "oui" ] || { echo "Annulé."; exit 0; }
  fi
fi

# --- Construction -----------------------------------------------------------

echo "▸ Construction du site…"
npm run --silent build

if [ ! -f dist/index.html ]; then
  echo "✗ dist/index.html absent : le build a échoué." >&2
  exit 1
fi

# La préproduction est servie sur une URL publique : elle ne doit jamais être
# indexée, sinon elle concurrence le site réel dans les résultats de recherche.
if [ "$CIBLE" = "preproduction" ]; then
  echo "▸ Interdiction de l'indexation…"
  printf 'User-agent: *\nDisallow: /\n' > dist/robots.txt
  find dist -name '*.html' -exec \
    sed -i 's|</head>|<meta name="robots" content="noindex, nofollow"></head>|' {} +
fi

# --- Envoi ------------------------------------------------------------------

# --delete garde la cible propre, mais il effacerait aussi tout dossier tiers
# présent dans la destination — typiquement un autre site dont cPanel aurait
# placé la racine sous public_html. On simule d'abord la suppression et on
# s'arrête si elle touche un élément de premier niveau que le build ne produit
# pas.
echo "▸ Contrôle des suppressions…"

# `|| true` en fin de pipeline : sous `set -euo pipefail`, un grep qui ne
# trouve rien renvoie 1 et interromprait le script — c'est-à-dire précisément
# dans le cas normal où il n'y a aucune suppression suspecte à signaler.
SUPPRESSIONS=$(
  {
    rsync -rlz --checksum --delete --dry-run --out-format='%o %n' \
      --exclude '.well-known/' --exclude 'cgi-bin/' \
      --exclude '.htpasswd' --exclude '.user.ini' \
      -e "ssh -p $SSH_PORT -i $CLE" \
      dist/ "$SSH_UTILISATEUR@$SSH_HOTE:$DESTINATION/" 2>/dev/null \
    | awk '$1 == "del." {print $2}' \
    | grep -vE '/.' \
    | sed 's:/$::' \
    | while read -r item; do
        # Ne signale que ce qui n'existe pas dans le build : le reste est du
        # remplacement normal de fichiers.
        [ -e "dist/$item" ] || echo "$item"
      done
  } || true
)

if [ -n "$SUPPRESSIONS" ]; then
  echo
  echo "⚠ Ces éléments présents sur le serveur ne sont pas dans le build et"
  echo "  seraient SUPPRIMÉS :"
  echo "$SUPPRESSIONS" | sed 's/^/    /'
  echo
  echo "  S'il s'agit d'un autre site, interrompez et déplacez-le hors de"
  echo "  $DESTINATION avant de continuer."
  if [ -z "$DRY" ]; then
    read -r -p "  Confirmer la suppression ? [oui/N] " confirmation
    [ "$confirmation" = "oui" ] || { echo "Annulé."; exit 0; }
  fi
fi

echo "▸ Envoi vers o2switch…"

# Les exclusions protègent ce qu'Apache et cPanel déposent eux-mêmes,
# notamment le renouvellement du certificat Let's Encrypt.
rsync -rlvz --checksum --delete $DRY \
  --exclude '.well-known/' \
  --exclude 'cgi-bin/' \
  --exclude '.htpasswd' \
  --exclude '.user.ini' \
  -e "ssh -p $SSH_PORT -i $CLE" \
  dist/ \
  "$SSH_UTILISATEUR@$SSH_HOTE:$DESTINATION/"

echo
if [ -n "$DRY" ]; then
  echo "✓ Simulation terminée — rien n'a été modifié sur le serveur."
  exit 0
fi

echo "✓ Envoi $CIBLE terminé."

# Un envoi qui se termine sans erreur ne prouve pas que le site répond : les
# règles du .htaccess, elles, ne sont vérifiées par personne. On va voir.
#
# En production seulement : la préproduction vit dans un sous-dossier, ses
# chemins ne sont pas ceux du site et les contrôles n'y voudraient rien dire.
if [ "$CIBLE" = "production" ]; then
  echo
  # L'URL canonique vient du sitemap, donc de `site` dans astro.config.mjs :
  # une seule source de vérité, rien à tenir à jour ici.
  URL_SITE=$(grep -o '<loc>[^<]*</loc>' dist/sitemap-0.xml \
    | head -1 | sed 's|</\?loc>||g' | sed 's|/$||')

  if [ -z "$URL_SITE" ]; then
    echo "⚠ URL du site introuvable dans dist/sitemap-0.xml : contrôles sautés." >&2
  else
    bash "$RACINE/scripts/verifier-en-ligne.sh" "$URL_SITE"
  fi
fi
