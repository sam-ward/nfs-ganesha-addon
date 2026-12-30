#!/bin/bash
# Writes ganesha.conf for the add-on options to stdout. Log lines go to stderr.
# Usage: gen-config.sh [options.json] [root] [network-info.json] [mounts]
#   root prefixes the folder existence check (tests only).
#   mounts is the mount table to look for filesystems mounted inside the
#   shared folders (default /proc/self/mounts; tests pass a fixture).
#   network-info.json resolves "auto" in authorized_ips: the Supervisor's
#   /network/info data (or run.sh's routing-table fallback in the same shape),
#   plus a "source" field naming where it came from.
set -e

CONFIG_PATH=${1:-/data/options.json}
ROOT=${2:-/}
NETWORK_INFO=${3:-}
MOUNTS=${4:-/proc/self/mounts}

# Prints the network (a.b.c.d/nn) of HA's primary interface, or fails.
# Accepts the Supervisor v1 shape (interface, connected, ipv4.address[]) and
# the v2 one (name, state.connected, state.ipv4.addresses[]).
resolve_auto() {
    local iface cidr ip prefix a b c d n mask
    [ -n "$NETWORK_INFO" ] && [ -s "$NETWORK_INFO" ] || return 1
    read -r iface cidr < <(jq --raw-output '
        [.interfaces[]?
         | select(.primary == true and ((.connected // .state.connected) == true))
         | [(.interface // .name),
            (((.ipv4.address // .state.ipv4.addresses // []) | map(select(test(":") | not)))[0] // empty)]
         | select(length == 2)][0] // empty | join(" ")' "$NETWORK_INFO") || return 1
    [ -n "$cidr" ] || return 1
    ip=${cidr%/*}; prefix=${cidr#*/}
    [[ "$ip" =~ ^([0-9]+)\.([0-9]+)\.([0-9]+)\.([0-9]+)$ ]] || return 1
    a=${BASH_REMATCH[1]}; b=${BASH_REMATCH[2]}; c=${BASH_REMATCH[3]}; d=${BASH_REMATCH[4]}
    [[ "$prefix" =~ ^[0-9]+$ ]] && (( prefix >= 8 && prefix <= 32 )) || return 1
    (( a <= 255 && b <= 255 && c <= 255 && d <= 255 )) || return 1
    mask=$(( (0xFFFFFFFF << (32 - prefix)) & 0xFFFFFFFF ))
    n=$(( ((a << 24) | (b << 16) | (c << 8) | d) & mask ))
    AUTO_NET="$(( n >> 24 & 255 )).$(( n >> 16 & 255 )).$(( n >> 8 & 255 )).$(( n & 255 ))/${prefix}"
    AUTO_IFACE=$iface
    AUTO_SOURCE=$(jq --raw-output '.source // "network info"' "$NETWORK_INFO")
}

# True if $1 is an entry Ganesha's Clients list can take safely: "*", an IPv4
# address or CIDR, an IPv6 address or CIDR, a netgroup (@name), a host name
# pattern (with * or ?), or a hostname. Anything else could be a typo that
# silently matches no one, or break ganesha.conf.
valid_client() {
    local e=$1
    [ "$e" = "*" ] && return 0
    [[ "$e" =~ ^@[A-Za-z0-9._-]+$ ]] && return 0
    if [[ "$e" == *[*?]* ]]; then
        # "]" first: the only way to put a literal ] in a bracket expression.
        [[ "$e" =~ ^[][A-Za-z0-9.*?-]+$ ]]
        return
    fi
    # IPv4 address or subnet, strict dotted decimal: four octets 0-255 without
    # leading zeros (lenient parsers read "010" as 8), prefix 0-32. Anything
    # else of digits, dots and slashes is a malformed IPv4 entry.
    local octet='(25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])'
    [[ "$e" =~ ^$octet(\.$octet){3}(/(3[0-2]|[12]?[0-9]))?$ ]] && return 0
    [[ "$e" =~ ^[0-9./]+$ ]] && return 1
    # IPv6 address or subnet: iproute2's parser decides (it's strict for IPv6).
    if [[ "$e" == *:* ]]; then
        ip route show to "$e" > /dev/null 2>&1
        return
    fi
    # A hostname: dot-separated labels of letters, digits and inner hyphens,
    # with at least one letter (an all-numeric entry must be a valid IPv4).
    [[ "$e" =~ ^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?)*$ ]] \
        && [[ "$e" == *[A-Za-z]* ]]
}

# Read the authorized_ips array, blank entries dropped
mapfile -t IP_ENTRIES < <(jq --raw-output \
    '.authorized_ips[]? | strings | gsub("^\\s+|\\s+$"; "") | select(length > 0)' \
    "$CONFIG_PATH")

# Replace "auto" with HA's primary subnet. Never guess: refuse if it can't be resolved.
CLIENTS=()
for entry in "${IP_ENTRIES[@]}"; do
    [ "${entry,,}" != auto ] || entry=auto
    if [ "$entry" != auto ] && ! valid_client "$entry"; then
        echo "[ERROR] authorized_ips entry \"$entry\" is not an IP address, subnet (e.g. 192.168.1.0/24), hostname or pattern, @netgroup, \"auto\" or \"*\". Refusing to start." >&2
        exit 1
    fi
    if [ "$entry" = auto ]; then
        if ! resolve_auto; then
            echo "[ERROR] authorized_ips \"auto\" could not be resolved (no connected primary network with an IPv4 address); set your subnet explicitly, e.g. 192.168.1.0/24. Refusing to start." >&2
            exit 3  # run.sh retries this one while the network comes up
        fi
        echo "[NFS] authorized_ips \"auto\" -> ${AUTO_NET} (primary interface ${AUTO_IFACE}, from ${AUTO_SOURCE})" >&2
        entry=$AUTO_NET
    fi
    [[ " ${CLIENTS[*]} " == *" $entry "* ]] || CLIENTS+=("$entry")
done
# Warn about a broad client list. All shared folders sit on one filesystem
# with the rest of Home Assistant's data, and NFS file handles can be forged,
# so every allowed client should be trusted with all of it (Ganesha documents
# this). Broad means "*", a host pattern, a subnet wider than /16 (IPv6: /64),
# or more than one subnet.
BROAD=()
SUBNETS=0
for c in "${CLIENTS[@]}"; do
    case "$c" in
        *[*?]*) BROAD+=("$c") ;;
        */*)
            p=${c#*/}
            if [[ "$c" == *:* ]]; then wide=64 host=128; else wide=16 host=32; fi
            if (( p < wide )); then BROAD+=("$c"); fi
            if (( p < host )); then SUBNETS=$((SUBNETS + 1)); fi
            ;;
    esac
done
if (( ${#BROAD[@]} > 0 || SUBNETS > 1 )); then
    echo "[WARN] authorized_ips allows a wide range of clients (${CLIENTS[*]}). Every allowed client should be a machine you trust with all of Home Assistant's data: see \"Security\" in the app's Documentation. Prefer \"auto\" or specific addresses." >&2
fi

# Join with commas for Ganesha
AUTHORIZED_IPS=$(IFS=,; echo "${CLIENTS[*]}")

# Read the export_folders array
EXPORT_FOLDERS=$(jq --raw-output '.export_folders[]? | strings' "$CONFIG_PATH")

# Missing on installs upgraded from <=1.2.x, so fall back to the default.
LOG_LEVEL=$(jq --raw-output '.log_level // "WARN"' "$CONFIG_PATH")
echo "[NFS] Log level: ${LOG_LEVEL}" >&2

# At WARN and quieter, keep 1.2.x's muting of chatty components. At EVENT and
# above the user is debugging, so show everything. INIT stays at MAJ (unless
# the level is quieter still): Ganesha logs a crash's backtrace as INIT MAJ.
INIT_LEVEL=MAJ
case "$LOG_LEVEL" in NULL|FATAL) INIT_LEVEL=$LOG_LEVEL ;; esac
case "$LOG_LEVEL" in
    NULL|FATAL|MAJ|CRIT|WARN)
        LOG_COMPONENTS="COMPONENTS {
        TIRPC = FATAL;
        NFS_CB = FATAL;
        INIT = ${INIT_LEVEL};
        DISPATCH = FATAL;
    }" ;;
    *) LOG_COMPONENTS="" ;;
esac

echo "[NFS] Authorized IPs: ${AUTHORIZED_IPS}" >&2
echo "[NFS] Export folders: $(jq --raw-output '.export_folders | join(", ")' "$CONFIG_PATH")" >&2

# An empty client list would give "Clients = ;", so refuse rather than guess.
if [ -z "$AUTHORIZED_IPS" ]; then
    echo "[ERROR] authorized_ips is empty; add at least one IP or subnet. Refusing to start." >&2
    exit 1
fi

cat <<EOF
###################################################
#     NFS-Ganesha Config Generated by Addon       #
###################################################

NFS_CORE_PARAM
{
    NFS_Port = 2049;
    NFS_Protocols = 4;
    Enable_NLM = false;
    Enable_RQUOTA = false;
    # Ganesha 6.x calls prctl(PR_SET_IO_FLUSHER), which needs SYS_RESOURCE
    # (granted in config.yaml). If a platform withholds it, start anyway.
    Allow_Set_Io_Flusher_Fail = true;
}

NFSv4
{
    Grace_Period = 60;
    # Use numeric IDs to avoid ID mapping issues
    Only_Numeric_Owners = true;
}

EXPORT_DEFAULTS
{
    Squash = All_Squash;
    Anonymous_Uid = 0;
    Anonymous_Gid = 0;
    # Re-read attributes on every access: Home Assistant and the Supervisor
    # change files directly, and the default 60 s cache hid those changes.
    Attr_Expiration_Time = 0;
}

NFS_KRB5
{
    Active_krb5 = false;
}

LOG {
    Default_Log_Level = ${LOG_LEVEL};
    ${LOG_COMPONENTS}
}
EOF

# Add Exports based on user selection.
# Each option name maps to the folder config.yaml mounts (Path) and the path
# clients mount (Pseudo). As in the Samba add-on, "addons"/"addon_configs" are
# the legacy names of "local_apps"/"app_configs" and stay mountable as aliases.
declare -A FOLDER_PATH=(
    [config]=/homeassistant [ssl]=/ssl [local_apps]=/local_apps
    [app_configs]=/app_configs [backup]=/backup [share]=/share [media]=/media
)
declare -A LEGACY_PSEUDO=([local_apps]=/addons [app_configs]=/addon_configs)
# Fixed export ids: clients' file handles include them, so a folder's id must
# not change when other folders are added or removed. 10-16 follow 1.2.x's
# default order, so installs updated from it keep their ids.
declare -A FOLDER_ID=(
    [config]=10 [ssl]=11 [local_apps]=12 [app_configs]=13
    [backup]=14 [share]=15 [media]=16
)
declare -A LEGACY_ID=([local_apps]=17 [app_configs]=18)

export_block() {  # <id> <path> <pseudo> [RO]
    cat <<EOF

EXPORT
{
    Export_Id = $1;
    Path = "$2";
    Pseudo = "$3";
    FSAL { Name = VFS; }
    Access_Type = None;
    CLIENT
    {
        Clients = $AUTHORIZED_IPS;
        Protocols = 4;
        Access_Type = ${4:-RW};
    }
}
EOF
}

EXPORTED=" "
ALIASES=()

while IFS= read -r FOLDER; do
    case "$FOLDER" in
        addons) FOLDER=local_apps ;;
        addon_configs) FOLDER=app_configs ;;
    esac
    # Only the folders config.yaml maps. An empty name would export "/" itself.
    case "$FOLDER" in
        config|ssl|local_apps|app_configs|backup|share|media) ;;
        "") continue ;;
        *)
            echo "[WARN] Unknown export folder '$FOLDER', skipping..." >&2
            continue
            ;;
    esac
    [[ "$EXPORTED" == *" $FOLDER "* ]] && continue
    DIR=${FOLDER_PATH[$FOLDER]}

    if [ -d "${ROOT%/}$DIR" ]; then
        echo "[NFS] Exporting: /$FOLDER" >&2
        export_block "${FOLDER_ID[$FOLDER]}" "$DIR" "/$FOLDER"
        EXPORTED+="$FOLDER "
        [ -z "${LEGACY_PSEUDO[$FOLDER]:-}" ] || ALIASES+=("$FOLDER")
    else
        echo "[WARN] Directory $DIR does not exist, skipping..." >&2
    fi
done <<< "$EXPORT_FOLDERS"

for FOLDER in "${ALIASES[@]}"; do
    echo "[NFS] Also exporting: ${LEGACY_PSEUDO[$FOLDER]} (${LEGACY_PSEUDO[$FOLDER]} is a legacy path for /$FOLDER; switch clients to /$FOLDER)" >&2
    export_block "${LEGACY_ID[$FOLDER]}" "${FOLDER_PATH[$FOLDER]}" "${LEGACY_PSEUDO[$FOLDER]}"
done

if [ "$EXPORTED" = " " ]; then
    echo "[ERROR] No export folders to share; select at least one in export_folders. Refusing to start." >&2
    exit 1
fi

# Filesystems mounted inside a shared folder: a USB drive under /media, or HA's
# network storage. Ganesha registers one filesystem per device, and on HA OS
# all the folders share the data partition, so it only knows that partition by
# the first folder's path. A drive mounted inside a later folder then belongs
# to no export: clients see the empty directory under it, and writes land
# there. An export of its own fixes that. Clients still reach it through the
# folder's mount (Ganesha joins the paths), and the same clients are allowed.
# Mounts added after the app starts are picked up at the next start.
#
# Filesystems NFS can't serve (exFAT, network storage, ...) can't have an
# export, and in a folder after the first on the same filesystem clients would
# still see the directory under them, where writes "succeed" but are never
# seen. There they get a read-only placeholder export instead, holding a file
# that says why. Not in the first folder on a filesystem: Ganesha reaches the
# mount from there, so clients already get an error, and a placeholder over
# network storage there stops Ganesha at startup ("can't cross filesystems";
# measured, D26).
#
# The mount table, by mount point (still escaped, \040 for a space). The last
# mount at a path wins, as it hides the others. Plain bash throughout: the
# AppArmor profile lets this script run only the few tools it needs.
#
# Every filesystem found is logged, then what was decided about it, so a user's
# log shows why a drive is or isn't shared. run.sh logs the outcome once
# Ganesha is up.
echo "[NFS] Looking for drives and other filesystems mounted inside Home Assistant's folders (experimental)..." >&2
declare -A MSRC=() MFS=() MOPT=()
if ! { while read -r src mp fs opts _; do
        MSRC[$mp]=$src; MFS[$mp]=$fs; MOPT[$mp]=$opts
    done < "$MOUNTS"; } 2>/dev/null; then
    echo "[WARN] Couldn't read the list of mounted filesystems ($MOUNTS), so drives mounted inside the shared folders may show up empty." >&2
fi

# Prints the mount point of the filesystem $1 is on: the longest one above it.
mount_of() {
    local p=$1
    while [ -n "$p" ] && [ -z "${MSRC[$p]+set}" ]; do p=${p%/*}; done
    echo "${p:-/}"
}

# Prints "<mountpoint> <fstype> <new|same>" for each mount inside $1, sorted so
# export ids don't depend on mount order. "same" is a bind of the filesystem it
# is mounted on: just a directory, which needs no export.
nested_mounts() {
    local m p i j kind
    local found=()
    for m in "${!MSRC[@]}"; do
        [[ "$m" != "$1"/* ]] || found+=("$m")
    done
    for ((i = 1; i < ${#found[@]}; i++)); do
        m=${found[i]}
        for ((j = i - 1; j >= 0; j--)); do
            [[ "${found[j]}" > "$m" ]] || break
            found[j + 1]=${found[j]}
        done
        found[j + 1]=$m
    done
    for m in "${found[@]}"; do
        p=$(mount_of "${m%/*}")
        kind=new
        [ "${MSRC[$p]:-}|${MFS[$p]:-}" != "${MSRC[$m]}|${MFS[$m]}" ] || kind=same
        echo "$m ${MFS[$m]} $kind"
    done
}

# Logs a filesystem found: what it is, what it's on, and whether it's writable.
# DEBUG levels add its mount options. Neither may reveal a login: network
# storage options can hold a user name, and a source can be user@server:path.
FOUND=0
log_found() {  # <mount point, as in the mount table> <pseudo>
    local src=${MSRC[$1]//\\040/ } fs=${MFS[$1]} mode=read-write opts=""
    [[ ",${MOPT[$1]}," != *,ro,* ]] || mode=read-only
    case "$LOG_LEVEL/$fs" in
        */nfs|*/nfs4|*/cifs|*/smb3|*/fuse|*/fuse.*) ;;
        DEBUG/*|MID_DEBUG/*|FULL_DEBUG/*) opts=", mount options ${MOPT[$1]}" ;;
    esac
    echo "[NFS] Found $2: $fs filesystem on ${src##*@}, $mode$opts" >&2
    FOUND=$((FOUND + 1))
}

# Export ids for nested mounts come from the path (they are in clients' file
# handles, so must not change when other drives come and go): a 32-bit FNV-1a
# hash of its bytes mapped to 100-65535, clear of the folders' 10-18; a
# collision takes the next free one. Sets NESTED_ID instead of printing it: in a
# $(...) subshell, the change to USED_IDS would be lost.
USED_IDS=" ${FOLDER_ID[*]} ${LEGACY_ID[*]} "
nested_id() {
    local LC_ALL=C s=$1 h=2166136261 i c id
    for ((i = 0; i < ${#s}; i++)); do
        printf -v c '%d' "'${s:i:1}"
        h=$(( ((h ^ (c & 255)) * 16777619) & 0xFFFFFFFF ))
    done
    id=$(( 100 + h % 65436 ))
    while [[ "$USED_IDS" == *" $id "* ]]; do
        id=$(( id >= 65535 ? 100 : id + 1 ))
    done
    USED_IDS+="$id "
    NESTED_ID=$id
}

# Placeholders live in the app's own /data (on a filesystem Ganesha can
# export, unlike the image's overlay), rebuilt at every start.
PLACEHOLDERS=/data/nfs-placeholders
PLACEHOLDER_FILE="THIS FOLDER CAN'T BE SHARED OVER NFS.txt"
[ ! -d "${ROOT%/}$PLACEHOLDERS" ] || rm -rf "${ROOT%/}$PLACEHOLDERS"

# placeholder <pseudo> <reason>: a read-only export at <pseudo> holding one file.
placeholder() {
    local id dir
    nested_id "$1"
    id=$NESTED_ID
    dir=$PLACEHOLDERS/$id
    if mkdir -p "${ROOT%/}$dir" 2>/dev/null && printf '%s\n' \
            "$1 can't be shared over NFS: $2." \
            "" \
            "What Home Assistant has at $1 isn't available here, and nothing can be" \
            "written here. See the NFS app's log, and \"Drives and network storage inside" \
            "a shared folder\" in its Documentation." > "${ROOT%/}$dir/$PLACEHOLDER_FILE" 2>/dev/null; then
        echo "[NFS] Clients see a read-only folder at $1 that says so." >&2
        export_block "$id" "$dir" "$1" RO
    else
        echo "[WARN] Couldn't create the placeholder for $1 in $PLACEHOLDERS; clients may see the empty folder under it." >&2
    fi
}

SEEN_FS=" "
for FOLDER in $EXPORTED; do
    DIR=${FOLDER_PATH[$FOLDER]}
    # Is an earlier shared folder on the same filesystem? (Then Ganesha knows
    # the filesystem by that folder's path, and this folder's nested mounts
    # are hidden from it.)
    ROOT_MP=$(mount_of "$DIR")
    FS_KEY="${MSRC[$ROOT_MP]:-?}|${MFS[$ROOT_MP]:-?}"
    SHADOWED=no
    [[ "$SEEN_FS" != *" $FS_KEY "* ]] || SHADOWED=yes
    SEEN_FS+="$FS_KEY "
    while read -r MP FSTYPE KIND; do
        [ -n "$MP" ] || continue
        MODE=${MOPT[$MP]}
        SHOWN=${MP//\\040/ }
        log_found "$MP" "/$FOLDER${SHOWN#"$DIR"}"
        if [ "$KIND" = same ]; then
            echo "[NFS] /$FOLDER${SHOWN#"$DIR"} is on the same filesystem as the folder it's in, so it needs no export of its own." >&2
            continue
        fi
        # The mount table escapes spaces as \040. Anything else escaped (tab,
        # newline, backslash) or a double quote could break ganesha.conf.
        MP=${MP//\\040/ }
        PSEUDO="/$FOLDER${MP#"$DIR"}"
        if [[ "$MP" == *[\\\"]* ]]; then
            echo "[WARN] A filesystem mounted at ${PSEUDO} is not being shared: its path contains a character (\\ or \") that can't be shared safely. Rename the folder it's mounted on." >&2
            continue
        fi
        case "$FSTYPE" in
            exfat) WHY="it's an exFAT drive, and Linux can't share exFAT over NFS"
                ADVICE="Reformat it as ext4 to share it over NFS." ;;
            nfs|nfs4|cifs|smb3) WHY="it's network storage ($FSTYPE), which can't be shared again over NFS"
                ADVICE="Connect clients to the storage's own server instead." ;;
            fuse|fuse.*|fuseblk) WHY="it's a FUSE filesystem ($FSTYPE), which NFS-Ganesha can't share"
                ADVICE="" ;;
            tmpfs|ramfs) WHY="it's a memory filesystem ($FSTYPE), which NFS-Ganesha can't share"
                ADVICE="" ;;
            *)
                echo "[NFS] Exporting: $PSEUDO ($FSTYPE filesystem mounted inside /$FOLDER)" >&2
                nested_id "$PSEUDO"
                export_block "$NESTED_ID" "$MP" "$PSEUDO"
                [[ ",$MODE," != *,ro,* ]] ||
                    echo "[WARN] $PSEUDO is mounted read-only in Home Assistant, so clients can read it but not write to it." >&2
                continue ;;
        esac
        echo "[WARN] $PSEUDO is not being shared: $WHY.${ADVICE:+ $ADVICE}" >&2
        [ "$SHADOWED" = no ] || placeholder "$PSEUDO" "$WHY"
    done < <(nested_mounts "$DIR")
done

# Folders that aren't selected share nothing, but say what's in them: "my drive
# is missing" may only mean its folder isn't in export_folders.
for FOLDER in config ssl local_apps app_configs backup share media; do
    [[ "$EXPORTED" != *" $FOLDER "* ]] || continue
    DIR=${FOLDER_PATH[$FOLDER]}
    while read -r MP FSTYPE KIND; do
        [ "$KIND" = new ] || continue
        SHOWN=${MP//\\040/ }
        log_found "$MP" "/$FOLDER${SHOWN#"$DIR"}"
        echo "[NFS] /$FOLDER${SHOWN#"$DIR"} is not being shared: '$FOLDER' isn't in export_folders." >&2
    done < <(nested_mounts "$DIR")
done
[ "$FOUND" -gt 0 ] || echo "[NFS] None found. If you expected a drive here, check that it's mounted, then restart the app." >&2
