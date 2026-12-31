<p align="center">
  <img src="web/public/icon-192.png" alt="" width="78">
</p>

<h1 align="center">Plume</h1>

<p align="center">
  <strong>Dicte en français, corrige quelques mots et partage ton texte.</strong><br>
  La voix est transcrite sur ton appareil avec TinyASR.
</p>

<p align="center">
  <a href="https://lofp34.github.io/Plume/"><strong>Essayer Plume dans le navigateur</strong></a>
  · <a href="ios/README.md">Installer le clavier iPhone</a>
  · <a href="web/README.md">Héberger sa copie</a>
</p>

Plume sert à écrire une réponse, un commentaire ou un post à partir de ce que tu dis. La transcription apparaît au fil de la voix. À l’arrêt, Plume reprend la phrase entière et applique la ponctuation, les paragraphes et ton lexique. Tu peux comparer le résultat à l’original avant de le copier ou de l’insérer.

## Premier essai

1. [Ouvre Plume](https://lofp34.github.io/Plume/) dans Safari ou un navigateur récent. Au premier lancement, laisse le temps au navigateur de télécharger environ 36 Mo.
2. Choisis **Réponse**, touche le micro et autorise son utilisation. Garde Plume au premier plan.
3. Dis « Bonjour, merci pour ton message. Nouveau paragraphe. On en parle demain point d’interrogation ».
4. Touche le carré d’arrêt, relis le texte puis choisis **Copier le texte**. Tu décides où le coller et quand l’envoyer.

Sur iPhone, ouvre le menu **Partager** de Safari puis **Sur l’écran d’accueil**. Lance Plume depuis l’icône avec une connexion active et attends **Prêt hors ligne**. Le navigateur peut libérer le stockage, auquel cas Plume récupère les fichiers manquants.

<p align="center">
  <img src="docs/plume-web.png" width="218" alt="Une réponse dictée et mise en forme dans la version web">
  &nbsp;&nbsp;
  <img src="docs/plume-ios.png" width="265" alt="Choix du format et bouton de dictée dans l’application iPhone">
</p>

## Quelle version choisir ?

| Pour… | Choisis… | Ce qu’il te faut |
| --- | --- | --- |
| Dicter puis copier un texte, y compris sur iPhone | [Plume web](https://lofp34.github.io/Plume/) | Un navigateur récent et un micro |
| Retoucher la dictée dans une autre application et insérer le texte depuis le clavier | [Plume pour iPhone et son clavier](ios/README.md) | iOS 17 ou ultérieur, un Mac, Xcode et ta propre signature Apple |
| Utiliser ton propre hébergement | [Le guide web](web/README.md) | Un hébergement HTTPS statique pour la dictée locale |

Le clavier s’installe avec l’application iOS. Lance le micro dans Plume, puis passe à l’application où tu souhaites écrire. Ouvre le clavier Plume avec la touche globe et touche le texte pour le modifier. Si un mot revient souvent avec la mauvaise orthographe, **Corriger et retenir** l’enregistre dans le lexique. L’accès complet du clavier permet d’enregistrer les corrections et de piloter l’arrêt de la dictée.

<p align="center">
  <img src="docs/clavier.png" width="315" alt="Retouche d’une phrase avant insertion depuis le clavier AZERTY">
  &nbsp;
  <img src="docs/lexique.png" width="245" alt="Correction du nom Martin et ajout au lexique">
</p>

## Où vont les données ?

La démo fonctionne sans compte ni clé d’API. Le navigateur télécharge le moteur et les modèles depuis GitHub Pages. **Plume n’envoie ni la voix, ni les brouillons, ni le lexique au serveur de la démo.** Les brouillons et corrections sont conservés dans le navigateur. Effacer les données du site peut les supprimer.

La synchronisation du lexique est désactivée par défaut. Si tu héberges ta propre copie, tu peux [configurer le partage chiffré du lexique](web/README.md) entre tes appareils.

## Développement et contributions

[Télécharger le code et les modèles](https://github.com/Lofp34/Plume/archive/refs/heads/main.zip) ou cloner le dépôt. Pour un essai local avec Python 3, exécute les commandes suivantes puis ouvre [Plume en local](http://127.0.0.1:8080/).

```sh
git clone https://github.com/Lofp34/Plume.git
cd Plume
python3 -m http.server 8080 --bind 127.0.0.1 --directory web/public
```

Les modèles sont inclus. Les guides [web](web/README.md) et [iOS](ios/README.md) détaillent les tests. Une transcription inattendue ? [Signale-la avec une phrase fictive](CONTRIBUTING.md).

Le code original de Plume est sous [licence MIT](LICENSE). Merci aux équipes de [TinyASR](https://huggingface.co/TelegramMessenger/TinyASR) et [Silero VAD](https://github.com/snakers4/silero-vad). Les [composants tiers](THIRD_PARTY_NOTICES.md) conservent leurs propres licences.
