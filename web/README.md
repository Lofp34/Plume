# Plume dans le navigateur

Dicte un texte en français, relis-le, puis copie-le dans l’application de ton choix. Plume fonctionne avec un navigateur récent, sans compte ni clé d’API. Le moteur de transcription s’exécute sur l’appareil.

## Essayer sur son ordinateur

Depuis la racine du dépôt, avec Python 3 installé, lance cette commande dans un terminal.

```sh
python3 -m http.server 8080 --bind 127.0.0.1 --directory web/public
```

Ouvre [Plume sur cet ordinateur](http://127.0.0.1:8080/) dans le navigateur. Laisse le terminal ouvert pendant le premier chargement. Un double clic sur le fichier HTML ne suffit pas pour activer le micro et le mode hors ligne.

1. Attends que **Dicter** apparaisse. Le moteur et ses modèles représentent environ 36 Mo, servis par ta propre installation.
2. Choisis **Réponse**, **Commentaire** ou **Post**. Touche le micro et accorde l’autorisation quand le navigateur te la demande.
3. Essaie « Bonjour, merci pour ton message. Nouveau paragraphe. On en parle demain point d’interrogation ».
4. Touche le carré pour arrêter. Plume relit la prise entière, puis applique le lexique et la mise en forme. Tu peux encore modifier le texte à la main, comparer avec **Original** et toucher **Copier le texte**.

Le livre ouvre ton lexique. Il est vide au départ. Tu peux y associer « espace vert » à « EspaceVert », par exemple. L’horloge permet de retrouver tes brouillons.

## Installer sur iPhone

Héberge le **contenu de `web/public/`** sur un site HTTPS que tu contrôles. Pour la dictée seule, un hébergement statique suffit, sans compilation. Conserve les dossiers et les noms de fichiers. Les modules JavaScript doivent être servis comme JavaScript et les fragments `.bin` comme données binaires. Si le site impose une politique de sécurité, vérifie qu’elle autorise le microphone, les workers locaux et WebAssembly. L’adresse de test de l’ordinateur ne fonctionne que sur cet ordinateur.

Ouvre ton site dans Safari, touche **Partager**, puis **Sur l’écran d’accueil** et **Ajouter**. Lance Plume depuis la nouvelle icône avec une connexion active. Une fois **Prêt hors ligne** affiché, tu peux essayer une dictée en mode avion.

- Garde Plume au premier plan pendant la prise. La dictée web s’arrête si tu quittes l’application. Chaque prise dure au maximum cinq minutes. Tu peux enchaîner plusieurs prises dans le même brouillon.
- Cette version copie le texte. Pour insérer du texte depuis un clavier iOS, consulte [l’application native](../ios/).
- L’audio reste en mémoire sur l’appareil pendant la dictée. Les brouillons, leurs originaux et le lexique restent dans le stockage du navigateur. Utilise un domaine de confiance, distinct des autres sites qui pourraient accéder aux mêmes données.
- Le navigateur peut libérer le cache et redemander le modèle. En cas de coupure, relance le téléchargement. Plume vérifie et réutilise les fragments disponibles. Conserve tes textes importants ailleurs avant d’effacer les données du navigateur.
- La reconnaissance peut se tromper, notamment sur les noms, les chiffres et la ponctuation. Relis le texte avant de le partager.

## Synchroniser son lexique entre appareils, en option

La synchronisation est désactivée par défaut. Elle sert à relier **les appareils d’une même personne** avec une installation privée et un seul lexique partagé. Pour proposer une copie publique de Plume, laisse `syncEnabled` à `false`. Chaque visiteur aura son propre lexique local.

Pour une installation personnelle avec Vercel et Node.js 22, suis les étapes ci-dessous.

1. Crée un projet Vercel avec `web/public` pour dossier racine. Associe-lui un espace Vercel Blob **privé** dédié. Le serveur utilise `BLOB_READ_WRITE_TOKEN` et la route `/api/lexicon`.
2. Depuis la racine du dépôt, exécute une seule fois `node web/tools/create-pairing.mjs`. Le script crée un code privé dans `~/.plume/code.txt` et affiche le vérificateur à enregistrer côté serveur sous `PLUME_LEXICON_VERIFIER`.
3. Mets `syncEnabled` à `true` dans `web/public/config.js` et déploie cette copie personnelle. Si le site était déjà installé, change le numéro de cache `v1` de la même façon dans `app.js` et `sw.js` pour actualiser les fichiers.
4. Depuis l’appareil au lexique le plus complet, ouvre **Mon lexique** puis **Synchroniser mes appareils**. Colle le code privé et touche **Associer cet appareil**. Attends **À jour**, puis répète l’opération sur tes autres appareils.

Le navigateur chiffre les corrections avant l’envoi. Les brouillons et le son restent locaux. Le code est conservé sur chaque appareil associé. Toute personne qui le possède peut lire et modifier le lexique. Garde le code et le jeton Blob hors du dépôt et des fichiers publics. **Dissocier** conserve les corrections locales et arrête les échanges sur cet appareil.

## Vérifier une copie

Depuis le dossier `web/`, avec Node.js 22 et npm, lance `npm test` pour vérifier les modèles, la mise en forme, le lexique et le micro simulé. Les essais facultatifs ci-dessous utilisent un WebKit local, un son artificiel et un serveur de synchronisation fictif.

```sh
npm install --no-save --package-lock=false playwright-core
npx playwright-core install webkit
npm run test:webkit
```

Les [licences du moteur et des modèles](public/licences.txt) sont aussi accessibles depuis l’aide de Plume.

## Démo GitHub Pages

[Essayer Plume](https://lofp34.github.io/Plume/) ou [consulter les fichiers publiés](https://github.com/Lofp34/Plume/tree/gh-pages). La démo utilise uniquement des fichiers statiques. La synchronisation reste désactivée.

Pour reproduire le contenu de la branche `gh-pages` depuis la racine du dépôt, exécute `node web/tools/pages.mjs ../plume-demo`. Le dossier de destination doit être nouveau. Pour un autre site, adapte les liens de partage dans ce script. Une mise à jour du code de la branche `main` ne modifie pas automatiquement la démo.
