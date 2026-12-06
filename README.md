# ntfy-gh

Une notification [ntfy](https://ntfy.sh/) pour chaque nouvelle release
stable des dépôts GitHub que vous choisissez. Dossier autonome : rien à
installer, un seul appel (à la main ou par cron) traite tous les dépôts.

## Contenu

```text
ntfy-gh-1.0.0/
├── ntfy-gh.sh               veille (1.0.0)
├── ntfy-send.sh             envoi ntfy (0.5.0, issu de needrestart-ntfy 0.4.0)
├── ntfy-send.conf           serveur et topic, droits 0600
├── repos.conf               dépôts surveillés, un par ligne
├── README.md
├── CHANGELOG.md
└── SHA256SUMS
```

Le sous-dossier `state/` (droits 0700), créé au premier lancement, contient un fichier par dépôt,
`propriétaire_dépôt.tag`, avec le dernier tag vu. Il est toujours lu à côté
du script, où que soit installé le dossier (par exemple
`/usr/local/bin/ntfy-gh/state/`), quel que soit le répertoire courant.

ntfy-gh se surveille lui-même : `repos.conf` contient `deuza/ntfy-gh`. Le
premier lancement mémorise la version publiée à ce moment ; vous êtes
ensuite prévenu dès qu'une version plus récente sort. Retirez la ligne de
`repos.conf` pour ne plus l'être.

## Fonctionnement

- Pour chaque dépôt de `repos.conf`,
  `https://github.com/<dépôt>/releases/latest` répond par une redirection
  302 vers `.../releases/tag/<tag>` : seul l'en-tête `Location` est lu. Pas
  d'API, donc pas de quota de 60 requêtes/heure ni de JSON à analyser.
- GitHub ne désigne comme "latest" ni brouillon ni pré-version : les alpha,
  beta et nightly sont ignorées.
- Premier passage d'un dépôt : son tag actuel est mémorisé, sans
  notification.
- Dépôt qui n'a encore aucune release (GitHub redirige alors
  `/releases/latest` vers `/releases`) : ce n'est pas une erreur. Il est
  mémorisé comme tel (`(none)` dans son fichier d'état) et sa première
  release sera notifiée.
- Passages suivants : une notification par dépôt dont le tag a changé, puis
  mémorisation. Si un envoi échoue, rien n'est mémorisé pour ce dépôt et le
  passage suivant réessaie.
- Un dépôt en erreur (réseau, 404, verrou) n'empêche pas de traiter les
  autres.
- Aucun dépôt par défaut : sans `repos.conf` ni `-r`, le script s'arrête.

## Prérequis

```sh
apt install curl
```

`iconv`, `logger` et les autres commandes utilisées sont présentes sur une
Debian standard.

## Mise à jour depuis une version précédente

Ne décompressez pas l'archive par-dessus votre dossier : `ntfy-send.conf`
(votre topic) serait remplacé. Copiez seulement les fichiers nécessaires :

```sh
tar xzf ntfy-gh-1.0.0.tar.gz
cd ntfy-gh-1.0.0 && sha256sum -c SHA256SUMS && cd ..
cp ntfy-gh-1.0.0/ntfy-gh.sh /chemin/du/dossier/
rm /chemin/du/dossier/github-release-ntfy.sh
echo deuza/ntfy-gh >>/chemin/du/dossier/repos.conf   # si absent
```

Depuis la 1.0.0, le script s'appelle `ntfy-gh.sh` : supprimez l'ancien
`github-release-ntfy.sh` et corrigez la ligne cron. Le journal syslog
change d'étiquette (`ntfy-gh.sh`).

`ntfy-send.sh` n'a pas changé depuis la 0.2.0. Les fichiers de `state/`
sont repris tels quels : les dépôts déjà suivis ne renvoient pas
de notification.

## Première installation

```sh
tar xzf ntfy-gh-1.0.0.tar.gz
cd ntfy-gh-1.0.0
sha256sum -c SHA256SUMS
```

Choisissez un topic aléatoire : il fait office de mot de passe.

```sh
topic=$(tr -dc 'A-Za-z0-9_-' </dev/urandom | head -c 32)
sed -i "s/^NTFY_TOPIC=.*/NTFY_TOPIC=$topic/" ntfy-send.conf
chmod 600 ntfy-send.conf
echo "$topic"     # à saisir dans l'application ntfy (abonnement)
```

Pour une instance auto-hébergée, modifiez `NTFY_SERVER` (et `NTFY_TOKEN` si
le serveur a des ACL) dans `ntfy-send.conf`.

`ntfy-send.conf` doit appartenir à root ou au compte qui lance les scripts,
sans aucun droit pour le groupe ni pour les autres.

## Liste des dépôts

`repos.conf` : un dépôt par ligne, tel qu'il apparaît dans l'adresse
`https://github.com/propriétaire/dépôt`. Lignes vides et commençant par `#`
ignorées ; tout ce qui suit le nom sur la ligne est ignoré.

```text
deuza/ntfy-gh
electron/electron
LeelaChessZero/lc0
official-stockfish/Stockfish   # moteur d'échecs
```

Toute la liste est vérifiée avant la première requête : une ligne invalide
arrête le script (code 2) en indiquant son numéro.

## Utilisation

```sh
# Test de bout en bout : une notification par dépôt, avec sa release en cours.
./ntfy-gh.sh -t

# Simulation : interroge GitHub, n'envoie rien, n'écrit rien.
./ntfy-gh.sh -n

# Lancement réel.
./ntfy-gh.sh

# Un ou plusieurs dépôts précis, à la place de repos.conf.
./ntfy-gh.sh -r electron/electron -r LeelaChessZero/lc0 -t
```

Le script peut être appelé par son chemin depuis n'importe quel répertoire.
Évitez un lien symbolique vers lui (dans `~/bin` par exemple) : il
chercherait ses fichiers à côté du lien. Préférez un alias.

Pour vérifier une vraie notification, remplacez un tag mémorisé par un
ancien puis relancez :

```sh
echo v0.0.0 >state/electron_electron.tag
./ntfy-gh.sh
```

## Options

```text
-f FICHIER      liste des dépôts (défaut : repos.conf du dossier)
-r DÉPÔT        dépôt à surveiller à la place de la liste ; répétable
-c FICHIER      configuration ntfy (défaut : ntfy-send.conf du dossier)
-s RÉPERTOIRE   répertoire d'état (défaut : state du dossier)
-x CHEMIN       ntfy-send.sh (défaut : celui du dossier)
-p PRIORITÉ     1 à 5 ou min, low, default, high, max, urgent
-t, --test      une notification de test par dépôt, état inchangé
-n              simulation (combinable avec -t)
-h, --help      aide
-v, --version   version
```

## Codes de sortie

Le code le plus élevé rencontré parmi tous les dépôts :

| Code | Signification                                               |
|------|-------------------------------------------------------------|
| 0    | rien de nouveau, premier passage, ou notifications envoyées |
| 1    | échec réseau (GitHub ou ntfy) ou réponse inattendue         |
| 2    | erreur d'usage ou de configuration                          |
| 3    | verrou présent sur l'un des dépôts                          |

Un verrou orphelin (arrêt brutal) se supprime avec, par exemple,
`rmdir state/electron_electron.lock`.

## Journal

Les erreurs s'affichent et partent aussi dans syslog :

```sh
journalctl -t ntfy-gh.sh -t ntfy-send.sh
```

## Lancement automatique

Un seul appel pour tous les dépôts, par exemple dans `/etc/crontab`
(toutes les heures, minute 23) :

```text
23 *    * * *   root    /chemin/vers/le/dossier/ntfy-gh.sh
```
