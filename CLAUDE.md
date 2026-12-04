# gbresolin.com

Portfolio de Grégory Bresolin. Site statique Astro, hébergé chez o2switch,
déployé par `scripts/deploy.sh`. Remplace un WordPress mis hors service en 2026.

## Commandes

```bash
npm run dev            # serveur local sur :4321
npm run build          # génère dist/
npm run preview        # sert dist/ pour vérifier le rendu réel
npm run check          # vérification des types Astro
npm run check:contenu  # échoue s'il reste des marqueurs TODO(contenu)
npm run deploy         # déploie en préproduction
npm run deploy:prod    # déploie en production, avec confirmation

bash scripts/verifier-en-ligne.sh https://www.gbresolin.com   # contrôle le site en ligne
```

Astro 7.4 exige Node ≥ 22.23.4 (installé par nvm). Un push sur `main` ne
déploie rien : la production part de `npm run deploy:prod`, voir Déploiement.

## Ajouter ou modifier un projet

Un fichier Markdown par projet dans `src/content/projets/`. Le frontmatter est
validé par le schéma zod de `src/content.config.ts` — un champ manquant fait
échouer le build, c'est voulu. Le nom du fichier devient l'URL
(`isi-app.md` → `/projets/isi-app`).

`ordre` pilote la position dans la liste (croissant), `brouillon: true` retire
le projet du build sans le supprimer du dépôt.

Aucun code à toucher pour ajouter un projet.

## Conventions

- **Langue** : tout est en français, y compris les noms de composants, de
  variables et les commentaires. `Entete.astro`, pas `Header.astro`.
- **Contenu** : les coordonnées et informations de profil vivent dans
  `src/data/site.ts`, jamais en dur dans un composant.
- **Marqueurs** : `TODO(contenu)` signale un texte provisoire à remplacer.
  `npm run check:contenu` les recense et bloque le déploiement en production.
- **Styles** : Tailwind 4. Les tokens sont dans `src/styles/global.css` sous
  `@theme`. Les couleurs passent toujours par les variables sémantiques
  (`bg-surface`, `text-ink-soft`, `border-rule`) — jamais de valeur hexadécimale
  dans un composant, sinon le mode sombre casse.
- **Polices** : gérées par l'API Fonts d'Astro (`astro.config.mjs`), téléchargées
  au build et servies depuis le domaine. Ne pas ajouter de `<link>` vers Google
  Fonts : le site n'émet aucune requête tierce, et les mentions légales
  s'appuient là-dessus.
- **JavaScript** : le site n'en embarque aucun. Toute interactivité doit se
  justifier — c'est ce qui garantit la performance et l'absence de cookies.

## Déploiement

### Production : `scripts/deploy.sh`, à la main

Choix de décembre 2026 : la production se déploie depuis le poste, par
`npm run deploy:prod`. Le push sur `main` ne déclenche plus rien.

`scripts/deploy.sh` construit le site puis l'envoie en rsync SSH. La
configuration vit dans `.env.deploy`, non versionné (le dépôt est public) —
modèle dans `.env.deploy.example`. Il faut être sur une machine dont l'IP est
autorisée dans cPanel › Autorisation SSH.

La production y demande confirmation, refuse de partir s'il reste des
`TODO(contenu)` ou si le typage échoue, simule les suppressions avant de les
appliquer, et vérifie le site en ligne après l'envoi. Le script sert aussi la
**préproduction**, qu'il est le seul à savoir marquer en `noindex` avec un
`robots.txt` en `Disallow: /`.

La confirmation se lit au clavier : lancé par `! npm run deploy:prod` depuis
Claude Code, le script s'arrête en silence à la question, sans rien envoyer.

### En réserve : GitHub Actions, en FTPS

`.github/workflows/deploy.yml` sait faire la même chose sans dépendre de l'IP
du poste : marqueurs de contenu, typage, build, contrôles du build, envoi en
FTPS, puis vérification du site en ligne. Il ne se lance plus qu'à la main,
par le bouton *Run workflow* de l'onglet Actions, et **échoue tant que ses
secrets ne sont pas renseignés** — ce qui est le cas aujourd'hui. Pour en faire
de nouveau le chemin de production : créer le compte FTP, renseigner les
secrets, et remettre le déclencheur `push` sur `main` dans le workflow.

Trois secrets dans *Settings › Secrets and variables › Actions* :

| Secret | Valeur |
| --- | --- |
| `FTP_HOST` | le nom du serveur o2switch (`griend.o2switch.net`), **pas** `gbresolin.com` : le certificat FTPS porte le nom du serveur, et l'envoi est en `security: strict` |
| `FTP_USER` | un compte FTP dédié, créé dans cPanel avec `public_html` pour répertoire de base |
| `FTP_PASSWORD` | son mot de passe |

Le compte FTP est **cloisonné à `public_html`** : même divulgué, ce mot de passe
ne donne accès ni aux autres sites du compte — placés hors de cette racine — ni
au reste du cPanel. C'est ce qui a fait préférer le FTPS au SSH en CI.

**Pourquoi le FTPS et pas le SSH, en CI :** o2switch protège l'accès SSH par une
liste blanche d'IP, sans plages et limitée à cinq exceptions. Un runner GitHub
Actions change d'IP à chaque exécution : il faudrait l'autoriser puis la retirer
par l'API cPanel à chaque déploiement — donc confier à GitHub un token cPanel,
qui ouvre tout l'hébergement. Le port 21 n'est, lui, soumis à aucune liste
blanche. Un compte FTP cloisonné est donc à la fois plus simple et de moindre
privilège. C'est le même montage que prixgagnant.com, sur le même compte.

**Différence de modèle à connaître :** l'action FTP ne supprime que ce qu'elle a
elle-même déployé, d'après un inventaire qu'elle tient côté serveur. Elle est
donc plus sûre que `--delete` contre l'accident, mais elle laissera indéfiniment
en place un fichier arrivé par un autre chemin. Le `rsync --delete` du script
manuel, lui, fait de la destination un miroir exact du build.

### Les contrôles en ligne

`scripts/verifier-en-ligne.sh <url>` vérifie ce que ni les tests ni le build ne
peuvent voir : la canonicalisation HTTPS/www, les 301 des anciennes URLs
WordPress, les 410 des routes PHP, les pages servies, le sitemap, l'inventaire
FTP non lisible publiquement, et la présence des en-têtes de sécurité.

Le workflow et le script manuel l'appellent tous les deux — un contrôle ajouté
là vaut donc pour les deux chemins. Ces règles vivent uniquement dans
`public/.htaccess` : rien d'autre ne les protège, et une régression ne se voit
qu'au recul de trafic, des semaines plus tard.

## Héberger d'autres sites sur le même compte

Le déploiement manuel synchronise `public_html` avec `--delete` : tout dossier
tiers qui s'y trouverait serait effacé. Or cPanel propose par défaut une racine
**sous** `public_html` à la création d'un domaine additionnel.

La CI est moins brutale — elle ne supprime que ce qu'elle a déployé — mais un
site tiers sous cette racine resterait de toute façon accessible au compte FTP
du workflow, et exposé au premier déploiement manuel.

Placer les autres sites en dehors, par exemple `~/sites/<domaine>/`, en
modifiant le *Document Root* proposé. Chaque site garde son dépôt, son
`.env.deploy` et son propre `CHEMIN_PRODUCTION`.

Le script simule la suppression avant de l'appliquer et demande confirmation
s'il trouve à la racine de la destination un élément absent du build — le
garde-fou vaut pour l'oubli, pas comme méthode de travail.

## Pièges connus

- `public/.htaccess` porte les redirections 301 des anciennes URLs WordPress.
  Ne pas le supprimer : les liens vers les 3 anciens articles de blog
  retomberaient en 404.
- Le rsync manuel utilise `--delete`. Les exclusions (`.well-known/`,
  `cgi-bin/`), présentes dans le script comme dans le workflow, protègent ce que
  cPanel dépose dans `public_html` — les retirer casserait le renouvellement du
  certificat SSL.
- Dans `@theme`, ne jamais nommer une variable de police `--font-display` si
  elle référence la variable Astro du même nom : cela crée une référence
  circulaire. Astro injecte `--ff-display` / `--ff-body`, le thème les
  réexpose sous `--font-display` / `--font-body`.
