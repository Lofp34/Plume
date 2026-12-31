# Plume pour iPhone

**Version 1.2.1 (4) · iOS 17 ou version ultérieure · Mac avec puce Apple pour le simulateur**

Dicte un texte en français, choisis le format Réponse, Commentaire ou Post, puis relis le résultat. Le modèle est intégré à l’application. La dictée, la mise en forme et les corrections du lexique fonctionnent hors ligne. Le clavier permet de retoucher et d’insérer le résultat dans une autre app.

Pour utiliser Plume dans Safari sans compiler de code, consulte la [version web](../web/).

## Premier essai dans Xcode

1. Télécharge le dépôt complet, décompresse-le si nécessaire et ouvre `ios/Plume.xcodeproj` dans Xcode.
2. Sélectionne le schéma **Plume**, puis un simulateur d’iPhone avec iOS 17 ou une version ultérieure.
3. Lance avec **⌘R**. Autorise le micro lorsque tu veux essayer la dictée.

Le projet Xcode est déjà généré. Les bibliothèques ARM64 et les modèles se trouvent dans `Engine/` et `Assets/`. Le fichier `project.yml` sert uniquement à régénérer le projet avec XcodeGen.

## Installation sur ton iPhone

Cette installation de développement demande un Mac, Xcode avec le SDK iOS et une équipe de signature pouvant utiliser le même groupe d’apps pour les deux cibles.

1. Connecte ton compte Apple à Xcode. Dans le dossier `ios/`, duplique le fichier de configuration local avec la commande suivante.

   ```sh
   cp -n Support/EquipeLocale.xcconfig.example Support/EquipeLocale.xcconfig
   ```

2. Dans la copie, remplace `PLUME_ID` par un identifiant unique de ton choix et `DEVELOPMENT_TEAM` par l’identifiant de ton équipe Apple. Le fichier local est exclu de Git.
3. Dans **Signing & Capabilities**, vérifie que les cibles **Plume** et **PlumeClavier** utilisent la même équipe, la signature automatique et le même groupe dans **App Groups**. Si Xcode signale un groupe absent, enregistre-le pour les deux cibles. Les noms se déduisent de `PLUME_ID`.

   | Élément | Exemple avec `PLUME_ID = org.example.monPlume` |
   | --- | --- |
   | App | `org.example.monPlume` |
   | Clavier | `org.example.monPlume.clavier` |
   | Groupe partagé | `group.org.example.monPlume` |

4. Connecte l’iPhone au Mac, accepte le jumelage, puis sélectionne l’iPhone comme destination dans Xcode. Si iOS le demande, active **Mode développeur** sur l’iPhone dans **Réglages › Confidentialité et sécurité**. Lance **Plume** avec **⌘R**.

Les identifiants du tableau sont fictifs. Si la signature échoue, vérifie que ton identifiant est disponible et que les deux profils de signature incluent le même groupe.

## Dicter dans une autre app

1. Dans **Réglages › Général › Clavier › Claviers › Ajouter un clavier**, sélectionne **Plume**.
2. Démarre la dictée dans l’app Plume. Dès que **Micro actif** apparaît, passe dans l’app de destination. Sélectionne le clavier Plume avec la touche globe.
3. Touche le texte pour le modifier. Touche deux fois un mot, puis **Corriger et retenir** pour mémoriser son orthographe. Relis avant de toucher **Insérer**.

L’option **Autoriser l’accès complet** permet au clavier d’envoyer les commandes d’arrêt et de correction à l’app et de sauvegarder le lexique. Elle est facultative pour modifier et insérer le texte. Si elle est désactivée, arrête la dictée dans l’app Plume. La prise dure au maximum cinq minutes. La dernière prise terminée est accessible depuis le clavier pendant dix minutes.

## Données et synchronisation facultative

Le lexique est vide au départ. Le clavier lit la dernière prise et les corrections dans le groupe partagé. Il ne contacte aucun serveur. La configuration fournie ne définit aucun serveur de synchronisation.

Si tu as déployé le [service web de Plume](../web/) avec la synchronisation activée, renseigne uniquement son nom d’hôte dans `Support/EquipeLocale.xcconfig`, puis recompile l’app.

```xcconfig
PLUME_SYNC_HOST = plume.example.org
```

L’app utilise HTTPS et ajoute le chemin `/api/lexicon`. Dans **Mon lexique**, saisis le code personnel généré par ta version web. Seul le lexique chiffré est synchronisé. Garde ce code privé et hors du dépôt. Pour rester en local, laisse ce réglage vide.

## Vérifications

Depuis le dossier `ios/`, lance les tests sur un Mac équipé de Xcode et de Node.js.

```sh
./Checks/mac.sh
./Checks/simulateur.sh
```

La première commande exerce la mise en forme, les échanges app-clavier, les corrections de texte et la synchronisation simulée. La seconde compile les deux cibles sans signature et vérifie la présence des modèles. Pour vérifier le micro et le passage d’une app à l’autre en conditions réelles, utilise un iPhone.

## Moteur et modèles

Les [licences et crédits](Assets/licences.txt) accompagnent les fichiers fournis. Les deux bibliothèques statiques proviennent de [TinyASR, révision c2e03f2](https://github.com/dkaraush/tinyasr/tree/c2e03f26442ab2e4b9e14c3919a85eede2f86d84). Pour les reconstruire, installe les cibles Rust `aarch64-apple-ios` et `aarch64-apple-ios-sim`, puis exécute dans cette révision des sources de TinyASR les commandes suivantes.

```sh
IPHONEOS_DEPLOYMENT_TARGET=17.0 cargo build --release --features c-api --target aarch64-apple-ios
IPHONEOS_DEPLOYMENT_TARGET=17.0 cargo build --release --features c-api --target aarch64-apple-ios-sim
```

Copie chaque `libtinyasr.a` depuis `target/<cible>/release/` vers le sous-dossier correspondant de `Engine/`, respectivement `iphoneos/` et `iphonesimulator/`. L’en-tête provient de `include/tinyasr.h` dans la même révision.
