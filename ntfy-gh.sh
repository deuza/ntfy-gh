#!/bin/sh
# =============================================================================
# ntfy-gh.sh - Surveille la dernière release stable d'un ou de plusieurs
#              dépôts GitHub et envoie une notification ntfy pour chaque
#              release nouvelle (anciennement github-release-ntfy.sh).
#
# Projet : ntfy-gh (https://github.com/deuza/ntfy-gh)
#
# Version : 1.0.0
#
# Usage :
#   ntfy-gh.sh [-f liste] [-r propriétaire/dépôt]... [-c conf_ntfy]
#              [-s rép_état] [-x ntfy-send.sh] [-p priorité]
#              [-t] [-n] [-h] [-v]
#
# Dépôts surveillés :
#   - par défaut, ceux du fichier repos.conf du répertoire du script, un
#     "propriétaire/dépôt" par ligne (lignes vides et # ignorées) ;
#   - avec -f, ceux d'un autre fichier ;
#   - avec un ou plusieurs -r, ceux-là seulement (le fichier n'est pas lu).
#   Aucun dépôt n'est surveillé par défaut : sans liste, le script s'arrête.
#
# Autonome : par défaut, la liste, la configuration ntfy, ntfy-send.sh et
# l'état sont cherchés dans le répertoire du script, qui peut donc être lancé
# depuis n'importe où, sans installation, par root ou par un compte ordinaire.
#
# Principe, pour chaque dépôt :
#   https://github.com/<dépôt>/releases/latest répond par une redirection
#   (302) vers .../releases/tag/<tag>. Seul l'en-tête Location est lu : pas
#   d'API, donc pas de quota de 60 requêtes/heure, ni de JSON à analyser.
#   GitHub ne désigne comme "latest" qu'une release publiée, ni brouillon ni
#   pré-version : les versions alpha, beta et nightly sont donc ignorées.
#
#   Le dernier tag vu est conservé dans <rép_état>/<propriétaire>_<dépôt>.tag.
#   - Premier passage : le tag est mémorisé, sans notification.
#   - Dépôt sans aucune release : mémorisé comme tel ; sa première release
#     sera notifiée.
#   - Tag différent du précédent : notification, puis mémorisation. Si l'envoi
#     échoue, l'état n'est pas modifié : le passage suivant réessaiera.
#   Un dépôt en erreur n'empêche pas de traiter les suivants : une
#   notification est envoyée pour chaque dépôt qui a une nouvelle release.
#
# Codes de sortie (le plus élevé rencontré parmi tous les dépôts) :
#   0  rien de nouveau, premier passage, ou notifications envoyées
#   1  échec réseau (GitHub ou ntfy) ou réponse inattendue de GitHub
#   2  erreur d'usage ou de configuration
#   3  une autre instance traite déjà l'un des dépôts
#
# Dépendances : curl, logger, mkdir, mv, ntfy-send.sh (>= 0.5.0)
#
# Écrit en shell POSIX : fonctionne sous dash, bash et posh.
# =============================================================================

# Une variable non définie est une erreur ; les erreurs des commandes sont
# traitées explicitement, d'où l'absence de "set -e".
set -u

# Pas d'expansion des jokers : les noms de dépôts sont parcourus par une
# boucle for, ils ne doivent jamais être interprétés comme des motifs.
set -f

# Locale C : les classes de caractères des motifs restent strictement ASCII.
LC_ALL=C
export LC_ALL

# Le fichier d'état n'a pas à être lisible par d'autres comptes.
umask 077

VERSION='1.0.0'
PROG='ntfy-gh.sh'

# Contenu du fichier d'état d'un dépôt qui n'a encore aucune release. Les
# parenthèses sont refusées dans un tag : aucune confusion possible.
NO_RELEASE='(none)'

# Saut de ligne seul, séparateur de la liste des dépôts.
NL='
'

# -----------------------------------------------------------------------------
# Réglages
# -----------------------------------------------------------------------------

# Répertoire réel du script, base de tous les chemins par défaut. cd -P et
# pwd -P résolvent un répertoire symbolique, mais pas un lien symbolique vers
# le script lui-même (readlink -f n'est pas POSIX) : appelez le script par
# son chemin, ou par un alias, plutôt que par un lien dans ~/bin.
BASE_DIR=$(CDPATH='' cd -P -- "$(dirname -- "$0")" && pwd -P) || {
	printf '%s\n' "$PROG: répertoire du script introuvable" >&2
	exit 2
}

# Valeurs par défaut, modifiables par les options.
REPOS_FILE="$BASE_DIR/repos.conf"
NTFY_CONF="$BASE_DIR/ntfy-send.conf"
STATE_DIR="$BASE_DIR/state"
NTFY_SEND="$BASE_DIR/ntfy-send.sh"
PRIORITY='default'
DRY_RUN=0
TEST=0

# Dépôts passés par -r, séparés par des sauts de ligne. Vide : le fichier
# REPOS_FILE est lu.
CLI_REPOS=''

# Délais curl, en secondes : un GitHub lent ne doit pas bloquer cron.
CONNECT_TIMEOUT=10
MAX_TIME=20

# Verrou du dépôt en cours, supprimé à la fin de son traitement ou à la
# sortie du script.
LOCK_DIR=''

# -----------------------------------------------------------------------------
# Fonctions utilitaires
# -----------------------------------------------------------------------------

# Écrit un message sur la sortie d'erreur et dans le journal système.
#   $1 : priorité syslog (err, warning, info)
#   $2 : message
# Les messages "info" ne vont sur la sortie d'erreur que dans un terminal :
# sous cron, ils produiraient un courriel à chaque nouvelle release.
log() {
	if [ "$1" != 'info' ] || [ -t 2 ]; then
		printf '%s: %s\n' "$PROG" "$2" >&2
	fi
	logger -t "$PROG" -p "user.$1" -- "$2" 2>/dev/null || :
}

# Journalise une erreur puis quitte.
#   $1 : code de sortie
#   $2 : message
die() {
	log err "$2"
	exit "$1"
}

# Supprime le verrou du dépôt en cours, s'il y en a un. Appelée à la fin du
# traitement de chaque dépôt, et automatiquement à la sortie.
# shellcheck disable=SC2317
cleanup() {
	if [ -n "$LOCK_DIR" ]; then
		rmdir -- "$LOCK_DIR" 2>/dev/null || :
		LOCK_DIR=''
	fi
}

usage() {
	cat <<EOF
Usage : $PROG [options]

Options :
  -f FICHIER      liste des dépôts, un propriétaire/dépôt par ligne
                  (défaut : $REPOS_FILE)
  -r DÉPÔT        dépôt à surveiller à la place de la liste ; répétable
                  (ex. : -r electron/electron -r LeelaChessZero/lc0)
  -c FICHIER      configuration de ntfy-send.sh
                  (défaut : $NTFY_CONF)
  -s RÉPERTOIRE   répertoire d'état (défaut : $STATE_DIR)
  -x CHEMIN       chemin de ntfy-send.sh (défaut : $NTFY_SEND)
  -p PRIORITÉ     priorité des notifications, 1 à 5 ou nom ntfy
                  (défaut : $PRIORITY)
  -t, --test      envoie, pour chaque dépôt, une notification de test avec la
                  release en cours, sans modifier l'état (vérifie toute la
                  chaîne : GitHub, configuration, topic)
  -n              simulation : interroge GitHub, n'envoie rien (ntfy-send.sh
                  -n) et ne modifie pas l'état ; combinable avec -t
  -h              affiche cette aide
  -v              affiche la version

Les formes longues --test, --help et --version sont aussi acceptées.
EOF
}

# Vrai si le nom de dépôt est valide : "propriétaire/nom", caractères
# autorisés par GitHub. Le contrôle empêche aussi toute sortie du répertoire
# d'état ("../") et toute interprétation comme motif.
#   $1 : nom du dépôt
valid_repo() {
	case $1 in
	'' | */*/* | /* | */ | .*/* | */.*) return 1 ;;
	*[!A-Za-z0-9._/-]*) return 1 ;;
	*/*) return 0 ;;
	*) return 1 ;;
	esac
}

# Lit la liste des dépôts et l'écrit sur la sortie standard, un par ligne.
# Format : un dépôt par ligne ; lignes vides et commençant par # ignorées ;
# espaces en début et fin de ligne ignorés ; tout ce qui suit le premier mot
# (un commentaire, par exemple) est ignoré.
#   $1 : chemin du fichier
read_repos_file() {
	lineno=0
	# Le "|| [ -n ... ]" traite aussi une dernière ligne sans retour chariot.
	while IFS= read -r line || [ -n "$line" ]; do
		lineno=$((lineno + 1))
		# read sans IFS vide retire les blancs et coupe au premier blanc.
		read -r first _rest <<EOF
$line
EOF
		case $first in
		'' | '#'*) continue ;;
		*) ;; # nom de dépôt, contrôlé ci-dessous
		esac
		valid_repo "$first" ||
			die 2 "$1:$lineno : dépôt invalide : $first (forme propriétaire/dépôt attendue)"
		printf '%s\n' "$first"
	done <"$1"
}

# Envoie une notification par ntfy-send.sh.
#   $1 : titre
#   $2 : tags ntfy
#   $3 : message
notify() {
	if [ "$DRY_RUN" -eq 1 ]; then
		printf '%s\n' "$3" | "$NTFY_SEND" -c "$NTFY_CONF" -t "$1" \
			-p "$PRIORITY" -g "$2" -n
	else
		printf '%s\n' "$3" | "$NTFY_SEND" -c "$NTFY_CONF" -t "$1" \
			-p "$PRIORITY" -g "$2"
	fi
}

# Traite un dépôt : lecture de la release en cours, comparaison avec l'état,
# notification. Ne quitte jamais le script : renvoie un code, pour que les
# dépôts suivants soient traités.
#   $1 : nom du dépôt, déjà validé
# Code de retour : celui décrit en tête de fichier, pour ce dépôt.
check_repo() {
	repo=$1

	# Un fichier d'état par dépôt : "electron/electron" devient
	# "electron_electron.tag".
	name=$(printf '%s' "$repo" | tr '/' '_')
	state_file="$STATE_DIR/$name.tag"

	# Verrou par dépôt : mkdir est atomique, contrairement à un test suivi
	# d'une création. flock(1) n'est pas POSIX, d'où ce choix.
	if [ "$WRITE_STATE" -eq 1 ]; then
		if ! mkdir -- "$STATE_DIR/$name.lock" 2>/dev/null; then
			log err "$repo : verrou présent ($STATE_DIR/$name.lock) : autre instance en cours, ou verrou orphelin à supprimer"
			return 3
		fi
		LOCK_DIR="$STATE_DIR/$name.lock"
	fi

	url="https://github.com/$repo/releases/latest"

	# -q : ignore ~/.curlrc. Pas de -L : la redirection n'est pas suivie,
	# seul son en-tête Location est lu, grâce à %{redirect_url}. La sortie
	# contient le code HTTP puis l'URL cible, séparés par une espace.
	if ! out=$(curl -q --silent --show-error \
		--proto '=https' \
		--connect-timeout "$CONNECT_TIMEOUT" --max-time "$MAX_TIME" \
		--output /dev/null \
		--write-out '%{http_code} %{redirect_url}' \
		-- "$url" 2>&1); then
		log err "$repo : échec de la requête vers $url : $(printf '%s' "$out" | tr '\n' ' ')"
		return 1
	fi

	code=${out%% *}
	location=${out#* }

	# Un dépôt sans release répond 404 ; tout autre code que 302 est
	# inattendu.
	case $code in
	302) ;;
	404)
		log err "$repo : aucune release publiée, ou dépôt inexistant (HTTP 404)"
		return 1
		;;
	*)
		log err "$repo : réponse inattendue de GitHub pour $url : HTTP $code"
		return 1
		;;
	esac

	# Deux cibles possibles :
	#   - https://github.com/<dépôt>/releases/tag/<tag> : release en cours ;
	#   - https://github.com/<dépôt>/releases : le dépôt existe mais n'a
	#     encore aucune release publiée. Ce n'est pas une erreur : le dépôt
	#     est mémorisé comme "sans release", et sa première release sera
	#     notifiée.
	# GitHub peut corriger la casse du dépôt : seul le suffixe est exigé.
	case $location in
	https://github.com/*/releases/tag/?*)
		tag=${location##*/releases/tag/}
		;;
	https://github.com/?*/releases)
		tag=''
		;;
	*)
		log err "$repo : redirection inattendue : $location"
		return 1
		;;
	esac

	# Le tag est écrit dans un fichier et dans la notification : caractères
	# restreints, longueur bornée. Les parenthèses sont exclues, ce qui
	# garantit qu'aucun tag ne peut valoir NO_RELEASE.
	case $tag in
	*[!A-Za-z0-9._+-]*)
		log err "$repo : tag inattendu : $tag"
		return 1
		;;
	*) ;; # tag accepté (ou vide), longueur vérifiée ci-dessous
	esac
	if [ "${#tag}" -gt 100 ]; then
		log err "$repo : tag trop long : $tag"
		return 1
	fi

	previous=''
	if [ -f "$state_file" ]; then
		# Première ligne seulement ; un fichier vide donne une chaîne vide.
		IFS= read -r previous <"$state_file" || :
	fi

	# Mode test : notification avec la release en cours et le dernier tag
	# mémorisé, sans toucher à l'état.
	if [ "$TEST" -eq 1 ]; then
		if [ -n "$tag" ]; then
			test_title="Test $repo $tag"
			test_current=$tag
		else
			test_title="Test $repo (aucune release)"
			test_current='aucune release publiée'
		fi
		case $previous in
		'') test_previous='aucun' ;;
		"$NO_RELEASE") test_previous='aucun (dépôt sans release)' ;;
		*) test_previous=$previous ;;
		esac
		if ! notify "$test_title" 'test_tube' \
			"Test : dernière release stable de $repo : $test_current
Dernier tag mémorisé : $test_previous
$location"; then
			log err "$repo : notification de test non envoyée"
			return 1
		fi
		if [ "$DRY_RUN" -eq 0 ]; then
			log info "$repo : notification de test envoyée (${tag:-aucune release})"
		fi
		return 0
	fi

	# Dépôt sans release : rien à notifier. Au premier passage, il est
	# mémorisé comme tel, pour que sa première release soit notifiée. S'il
	# avait déjà une release (toutes supprimées depuis), l'état est conservé.
	if [ -z "$tag" ]; then
		if [ "$DRY_RUN" -eq 1 ]; then
			printf '%s\n' "$repo : aucune release publiée pour l'instant"
			return 0
		fi
		if [ -z "$previous" ]; then
			save_tag "$state_file" "$NO_RELEASE" || return 2
			log info "$repo : aucune release publiée, sa première sera notifiée"
		fi
		return 0
	fi

	if [ -z "$previous" ]; then
		if [ "$DRY_RUN" -eq 1 ]; then
			printf '%s\n' "$repo : premier passage, $tag serait mémorisé sans notification"
			return 0
		fi
		save_tag "$state_file" "$tag" || return 2
		log info "$repo : premier passage, $tag mémorisé"
		return 0
	fi

	if [ "$previous" = "$tag" ]; then
		if [ "$DRY_RUN" -eq 1 ]; then
			printf '%s\n' "$repo : rien de nouveau ($tag)"
		fi
		return 0
	fi

	# Aucune comparaison de versions : un changement de tag est signalé tel
	# quel, y compris un retour en arrière (release retirée).
	if [ "$previous" = "$NO_RELEASE" ]; then
		title="Première release $repo $tag"
		body="$repo : première release, $tag
$location"
	else
		title="Nouvelle release $repo $tag"
		body="$repo : $previous -> $tag
$location"
	fi

	if ! notify "$title" 'package,new' "$body"; then
		# ntfy-send.sh a déjà journalisé la cause. L'état reste inchangé
		# pour que le passage suivant réessaie.
		log err "$repo : notification de $tag non envoyée, nouvel essai au prochain passage"
		return 1
	fi

	if [ "$DRY_RUN" -eq 0 ]; then
		save_tag "$state_file" "$tag" || return 2
		log info "$repo : $previous -> $tag, notification envoyée"
	fi
	return 0
}

# Écrit un tag dans un fichier d'état de façon atomique (fichier temporaire
# puis renommage dans le même répertoire).
#   $1 : fichier d'état
#   $2 : tag
save_tag() {
	if ! { printf '%s\n' "$2" >"$1.tmp" && mv -f -- "$1.tmp" "$1"; }; then
		log err "impossible d'écrire l'état : $1"
		return 1
	fi
}

# -----------------------------------------------------------------------------
# Options
# -----------------------------------------------------------------------------

# Seules --test, --help et --version ont une forme longue ; elles sont
# traduites avant getopts. ${1+"$@"} évite l'erreur "parameter not set" de
# posh (set -u).
for arg; do
	shift
	case $arg in
	--test) set -- ${1+"$@"} -t ;;
	--help) set -- ${1+"$@"} -h ;;
	--version) set -- ${1+"$@"} -v ;;
	*) set -- ${1+"$@"} "$arg" ;;
	esac
done

while getopts ':f:r:c:s:x:p:tnhv' opt; do
	case $opt in
	f) REPOS_FILE=$OPTARG ;;
	# Validé après la boucle : sous posh, appeler une fonction pendant la
	# boucle getopts perturbe OPTIND (constaté avec posh 0.14).
	r)
		[ -n "$OPTARG" ] || die 2 "option -r : dépôt vide"
		CLI_REPOS="$CLI_REPOS$OPTARG$NL"
		;;
	c) NTFY_CONF=$OPTARG ;;
	s) STATE_DIR=$OPTARG ;;
	x) NTFY_SEND=$OPTARG ;;
	p) PRIORITY=$OPTARG ;;
	t) TEST=1 ;;
	n) DRY_RUN=1 ;;
	h)
		usage
		exit 0
		;;
	v)
		printf '%s %s\n' "$PROG" "$VERSION"
		exit 0
		;;
	:) die 2 "option -$OPTARG : argument manquant (voir $PROG -h)" ;;
	*) die 2 "option inconnue : -$OPTARG (voir $PROG -h)" ;;
	esac
done
shift $((OPTIND - 1))

[ $# -eq 0 ] || die 2 "argument inattendu : $1 (voir $PROG -h)"

# -----------------------------------------------------------------------------
# Contrôles
# -----------------------------------------------------------------------------

# Liste des dépôts : options -r, sinon le fichier. Toute la liste est
# validée avant la première requête : une faute de frappe arrête tout, au
# lieu d'être découverte au milieu des notifications.
if [ -n "$CLI_REPOS" ]; then
	IFS=$NL
	for repo in $CLI_REPOS; do
		valid_repo "$repo" ||
			die 2 "dépôt invalide : $repo (forme propriétaire/dépôt attendue)"
	done
	IFS=' 	'"$NL"
	REPOS=$CLI_REPOS
else
	[ -f "$REPOS_FILE" ] ||
		die 2 "liste des dépôts introuvable : $REPOS_FILE (créez-la, ou utilisez -r)"
	[ -r "$REPOS_FILE" ] ||
		die 2 "liste des dépôts illisible : $REPOS_FILE"
	REPOS=$(read_repos_file "$REPOS_FILE") || exit 2
fi
[ -n "$REPOS" ] || die 2 "aucun dépôt à surveiller dans $REPOS_FILE"

# Priorité : contrôlée de nouveau par ntfy-send.sh, mais une erreur ici
# évite d'interroger GitHub pour rien.
case $PRIORITY in
[1-5] | min | low | default | high | max | urgent) ;;
*) die 2 "priorité invalide : $PRIORITY" ;;
esac

command -v curl >/dev/null 2>&1 || die 2 "commande introuvable : curl"
[ -x "$NTFY_SEND" ] || die 2 "ntfy-send.sh introuvable ou non exécutable : $NTFY_SEND"

# L'état n'est écrit ni en simulation ni en test : dans ces deux cas, ni
# répertoire d'état, ni verrou.
WRITE_STATE=1
if [ "$DRY_RUN" -eq 1 ] || [ "$TEST" -eq 1 ]; then
	WRITE_STATE=0
fi

# Le répertoire d'état est créé au besoin (0700 grâce à l'umask).
if [ "$WRITE_STATE" -eq 1 ]; then
	mkdir -p -- "$STATE_DIR" ||
		die 2 "impossible de créer le répertoire d'état : $STATE_DIR"
fi

trap cleanup 0
trap 'exit 1' HUP INT TERM

# -----------------------------------------------------------------------------
# Traitement des dépôts
# -----------------------------------------------------------------------------

# Code de sortie : le plus élevé rencontré. Un dépôt cité deux fois n'est
# traité qu'une fois.
status=0
seen="$NL"
IFS=$NL
for repo in $REPOS; do
	IFS=' 	'"$NL"
	case $seen in
	*"$NL$repo$NL"*) continue ;;
	*) seen="$seen$repo$NL" ;;
	esac

	check_repo "$repo"
	rc=$?
	cleanup
	if [ "$rc" -gt "$status" ]; then
		status=$rc
	fi
done
IFS=' 	'"$NL"

exit "$status"
