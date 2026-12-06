# Changelog

Toutes les évolutions notables de ntfy-gh (anciennement github-release-ntfy) sont consignées dans ce
fichier.

Le format suit [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) et le
projet applique le [versionnage sémantique](https://semver.org/).

## [Unreleased]

## [1.0.0] - 2026-12-06

Première version publiée sur GitHub, sous le nom ntfy-gh. Le script et la
ligne de commande sont désormais considérés comme stables (versionnage
sémantique). `ntfy-send.sh` garde sa propre version, 0.5.0.

### Added

- Dépôt sans aucune release : GitHub redirige `/releases/latest` vers
  `/releases`. Ce cas n'est plus une erreur ("redirection inattendue",
  code 1) : le dépôt est mémorisé comme sans release (`(none)` dans son
  fichier d'état) et sa première release est notifiée ("Première release").
- ntfy-gh se surveille lui-même : `repos.conf` livré avec `deuza/ntfy-gh`.

### Changed

- Projet renommé ntfy-gh (archive `ntfy-gh-<version>.tar.gz`), et script
  `github-release-ntfy.sh` renommé `ntfy-gh.sh` : ligne cron à corriger,
  étiquette syslog `ntfy-gh.sh`. `ntfy-send.sh` garde son nom.
- `repos.conf` livré : electron/electron, LeelaChessZero/lc0 et
  official-stockfish/Stockfish passent en exemples commentés.
- `-t` sur un dépôt sans release : notification de test qui le signale.

## [0.4.0] - 2026-12-05

### Added

- Surveillance de plusieurs dépôts en un seul appel : liste `repos.conf`
  dans le dossier du script, un `propriétaire/dépôt` par ligne (lignes vides,
  `#` et texte après le nom ignorés). Une notification par dépôt qui a une
  nouvelle release.
- Option `-f FICHIER` : autre liste de dépôts.
- `-r` répétable : plusieurs dépôts sur la ligne de commande, à la place de
  la liste.
- `repos.conf` livré avec electron/electron, LeelaChessZero/lc0 et
  official-stockfish/Stockfish.

### Changed

- Plus de dépôt par défaut : sans `repos.conf` ni `-r`, le script s'arrête
  (code 2). Auparavant, electron/electron était surveillé par défaut.
- Un dépôt en erreur (réseau, 404, verrou, envoi échoué) n'arrête plus le
  script : les dépôts suivants sont traités. Le code de sortie est le plus
  élevé rencontré.
- Toute la liste des dépôts est validée avant la première requête.
- Un dépôt cité deux fois n'est traité qu'une fois.
- `-t` envoie une notification de test par dépôt.

## [0.3.0] - 2026-12-05

### Added

- `github-release-ntfy.sh -t` (`--test`) : envoie une notification de test
  avec la release en cours et le dernier tag mémorisé, sans modifier l'état
  ni prendre de verrou. Combinable avec `-n`.

## [0.2.0] - 2026-12-05

### Changed

- Archive réduite à un seul dossier autonome, sans arborescence `files/`
  ni installation : scripts, configuration et état dans le même dossier.
- `github-release-ntfy.sh` : chemins par défaut relatifs au dossier du
  script (`ntfy-send.conf`, `ntfy-send.sh`, `state/`) au lieu de `/etc`,
  `/usr/local/sbin` et `/var/lib`.
- `github-release-ntfy.sh` : `-r` devient facultatif, `electron/electron`
  par défaut.
- `ntfy-send.sh` 0.5.0 : la configuration peut appartenir à root ou au
  compte qui lance le script (seul root était accepté), pour un lancement
  sans privilège. Les droits exigés restent 0600 ou 0400.

### Removed

- `/etc/cron.d/github-release-ntfy`, remplacé par un exemple de ligne
  `crontab -e` dans le README.
- `ntfy-send-electron.conf` : la configuration unique `ntfy-send.conf` du
  dossier sert de topic dédié.

## [0.1.0] - 2026-12-05

### Added

- `github-release-ntfy.sh` : suit la release "latest" d'un dépôt GitHub par
  la redirection de `/releases/latest`, mémorise le dernier tag et envoie une
  notification par `ntfy-send.sh` à chaque changement. Options `-r`, `-c`,
  `-s`, `-x`, `-p`, `-n`, `-h` (`--help`), `-v` (`--version`).
- Verrou par dépôt, écriture atomique de l'état, état inchangé si l'envoi
  échoue.
- `/etc/cron.d/github-release-ntfy` : veille horaire d'electron/electron.
- `/etc/ntfy-send-electron.conf` : modèle de configuration pour un topic
  dédié.
- `ntfy-send.sh` 0.4.0 et `ntfy-send.conf`, repris sans modification de
  needrestart-ntfy 0.4.0.
