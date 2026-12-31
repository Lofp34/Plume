# Composants tiers de Plume

La [licence de Plume](LICENSE) couvre le code original du projet. Les composants tiers conservent leurs licences et leurs mentions d’origine. Les deux versions de l’application embarquent les textes d’Apache 2.0 et de la licence MIT de Silero dans [la version iOS](ios/Assets/licences.txt) et [la version web](web/public/licences.txt). Conservez ces fichiers lors de la redistribution.

## Moteur de dictée et modèles

| Composant | Utilisation | Référence |
| --- | --- | --- |
| TinyASR | Reconnaissance vocale avec le modèle français et allemand `fr-de.tzf` | [TinyASR de Telegram Messenger](https://huggingface.co/TelegramMessenger/TinyASR) · [Apache 2.0](https://github.com/dkaraush/tinyasr/blob/c2e03f26442ab2e4b9e14c3919a85eede2f86d84/LICENSE) |
| TinyPar | Découpage en paragraphes avec `tinypar.tpar` | [Modèles TinyASR](https://github.com/dkaraush/tinyasr/tree/c2e03f26442ab2e4b9e14c3919a85eede2f86d84/models) · Apache 2.0 |
| Silero VAD | Détection de la parole avec `silero_vad.onnx` | [Silero Team](https://github.com/snakers4/silero-vad) · [MIT](https://github.com/snakers4/silero-vad/blob/master/LICENSE) |

Plume utilise la [révision `c2e03f2` de TinyASR](https://github.com/dkaraush/tinyasr/tree/c2e03f26442ab2e4b9e14c3919a85eede2f86d84). Sur iOS, la bibliothèque Rust est compilée pour iPhone et simulateur ARM64 avec son interface C. Les modèles sont décompressés. Sur le web, Plume reprend le module WebAssembly du projet et sert le modèle de transcription compressé en seize parties. Leur réassemblage restitue le fichier d’origine.

La [documentation du moteur](https://github.com/dkaraush/tinyasr/blob/c2e03f26442ab2e4b9e14c3919a85eede2f86d84/README.md#license) indique que les modèles ont été entraînés principalement sur [YODAS v3](https://huggingface.co/datasets/espnet/yodas3), publié par ESPnet sous [CC BY 3.0](https://creativecommons.org/licenses/by/3.0/). Le corpus audio reste chez ses distributeurs.

## Bibliothèque standard de Rust

Les binaires du moteur intègrent des parties de la bibliothèque standard de Rust, © The Rust Project Developers, disponible sous [Apache 2.0](https://github.com/rust-lang/rust/blob/1.89.0/LICENSE-APACHE) ou [MIT](https://github.com/rust-lang/rust/blob/1.89.0/LICENSE-MIT), sous réserve des mentions particulières de ses composants.

- Les bibliothèques iOS utilisent Rust 1.89.0. Le fichier [COPYRIGHT-library-1.89.0.html](third-party/rust/COPYRIGHT-library-1.89.0.html) reproduit les mentions du paquet officiel de cette bibliothèque standard.
- Le module WebAssembly fourni par TinyASR indique le compilateur [Rust 1.102.0-nightly, révision `995a63205`](https://github.com/rust-lang/rust/tree/995a63205eff9820d50bcdd66137a222c8f67cc2/library).
- Les données Unicode de la bibliothèque standard bénéficient de la [licence Unicode v3](third-party/rust/Unicode-3.0.txt).

## Synchronisation facultative du lexique

Lors d’un déploiement avec synchronisation, la fonction serveur de la version web utilise [`@vercel/blob`](https://www.npmjs.com/package/@vercel/blob), sous licence Apache 2.0. Le [fichier de verrouillage npm](web/public/package-lock.json) répertorie les versions et les licences déclarées des dépendances. Le dépôt ne contient pas leur répertoire d’installation.
