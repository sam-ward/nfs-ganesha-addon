#!/usr/bin/env bats
bats_require_minimum_version 1.5.0   # for run --separate-stderr
bats_load_library bats-support
bats_load_library bats-assert

GEN="$BATS_TEST_DIRNAME/../../nfs-ganesha/gen-config.sh"
MIGRATE="$BATS_TEST_DIRNAME/../../nfs-ganesha/migrate-options.sh"
CONFIG_YAML="$BATS_TEST_DIRNAME/../../nfs-ganesha/config.yaml"

setup() {
    ROOT="$BATS_TEST_TMPDIR/root"
    # The folders as the Supervisor mounts them (config.yaml map).
    mkdir -p "$ROOT"/{homeassistant,ssl,local_apps,app_configs,backup,share,media}
}

# MOUNTS: the mount table gen-config.sh reads (default: none, so the tests don't
# depend on the machine's own mounts).
gen() { bash "$GEN" "$BATS_TEST_DIRNAME/fixtures/$1.json" "$ROOT" "" "${MOUNTS:-/dev/null}"; }

@test "golden: output matches the reviewed snapshot for every fixture" {
    for f in "$BATS_TEST_DIRNAME"/fixtures/*.json; do
        n=$(basename "$f" .json)
        run --separate-stderr gen "$n"
        assert_success
        diff -u "$BATS_TEST_DIRNAME/golden/$n.conf" <(printf '%s\n' "$output") \
            || fail "golden mismatch for $n"
    done
}

@test "security: every EXPORT denies by default and grants RW only inside CLIENT" {
    run --separate-stderr gen default
    # 7 folders plus the /addons and /addon_configs legacy aliases.
    # Top-level (4-space indent) Access_Type in each EXPORT must be None.
    assert_equal "$(grep -c '^EXPORT$' <<< "$output")" 9
    assert_equal "$(grep -c '^    Access_Type = None;$' <<< "$output")" 9
    # RW only appears at CLIENT depth (8 spaces), once per export.
    assert_equal "$(grep -c 'Access_Type = RW;' <<< "$output")" 9
    assert_equal "$(grep -c '^        Access_Type = RW;$' <<< "$output")" 9
}

@test "security: CLIENT list is exactly authorized_ips" {
    run --separate-stderr gen single-ip
    assert_equal "$(grep -c 'Clients = 192.168.1.50;' <<< "$output")" 2
    refute_output --partial 'Clients = *'
}

@test "protocol: NFSv4 only, NLM and RQUOTA off" {
    run --separate-stderr gen default
    assert_output --partial 'NFS_Protocols = 4;'
    assert_output --partial 'Enable_NLM = false;'
    assert_output --partial 'Enable_RQUOTA = false;'
    refute_output --regexp 'Protocols = [^4]'
}

@test "Ganesha 6 io_flusher: failure is tolerated as a safety net" {
    run --separate-stderr gen default
    assert_output --partial 'Allow_Set_Io_Flusher_Fail = true;'
}

@test "config.yaml grants exactly the capabilities the add-on needs" {
    run python3 -c 'import sys, yaml; print(" ".join(sorted(yaml.safe_load(open(sys.argv[1]))["privileged"])))' "$CONFIG_YAML"
    assert_output "DAC_READ_SEARCH SYS_RESOURCE"
}

@test "config.yaml leaves AppArmor enabled" {
    run python3 -c 'import sys, yaml; print(yaml.safe_load(open(sys.argv[1])).get("apparmor", True))' "$CONFIG_YAML"
    assert_output "True"
}

@test "log_level missing (upgraded install) defaults to WARN with 1.2.0 muting" {
    run --separate-stderr gen single-ip
    assert_output --partial 'Default_Log_Level = WARN;'
    assert_output --partial 'TIRPC = FATAL;'
}

@test "log_level WARN keeps component muting" {
    run --separate-stderr gen warn
    assert_output --partial 'Default_Log_Level = WARN;'
    assert_output --partial 'DISPATCH = FATAL;'
}

@test "log_level FULL_DEBUG drops muting so nothing is hidden" {
    run --separate-stderr gen debug
    assert_output --partial 'Default_Log_Level = FULL_DEBUG;'
    refute_output --partial 'COMPONENTS'
}

# Runs the generator on inline JSON options (for cases without a golden file).
# $2, if given, names a network-info fixture (tests/unit/fixtures/network/).
gen_json() {
    printf '%s' "$1" > "$BATS_TEST_TMPDIR/options.json"
    bash "$GEN" "$BATS_TEST_TMPDIR/options.json" "$ROOT" \
        "${2:+$BATS_TEST_DIRNAME/fixtures/network/$2.json}" "${MOUNTS:-/dev/null}"
}

@test "log_level WARN keeps INIT at MAJ, where Ganesha logs crash backtraces" {
    run --separate-stderr gen warn
    assert_output --partial 'INIT = MAJ;'
}

@test "log_level FATAL keeps INIT no louder than FATAL" {
    run --separate-stderr gen_json '{"authorized_ips":["192.168.1.0/24"],"export_folders":["config"],"log_level":"FATAL"}'
    assert_success
    assert_output --partial 'INIT = FATAL;'
}

@test "missing folder is skipped with a warning, others still exported" {
    rmdir "$ROOT/media"
    run --separate-stderr gen_json '{"authorized_ips":["192.168.1.0/24"],"export_folders":["config","media"]}'
    assert_success
    assert_equal "$(grep -c '^EXPORT$' <<< "$output")" 1
    assert_output --partial 'Pseudo = "/config";'
    [[ "$stderr" == *"/media does not exist"* ]]
}

@test "security: empty export_folders refuses to start instead of exporting /" {
    run --separate-stderr gen_json '{"authorized_ips":["192.168.1.0/24"],"export_folders":[]}'
    assert_failure
    refute_output --partial 'Path = "/";'
    [[ "$stderr" == *"No export folders"* ]]
}

@test "security: empty folder names are never exported as /" {
    run --separate-stderr gen_json '{"authorized_ips":["192.168.1.0/24"],"export_folders":["","config"]}'
    assert_success
    refute_output --partial 'Path = "/";'
    assert_equal "$(grep -c '^EXPORT$' <<< "$output")" 1
    assert_output --partial 'Path = "/homeassistant";'
    refute_output --partial 'Pseudo = "/";'
}

@test "security: folder names outside the allowed list are rejected" {
    run --separate-stderr gen_json '{"authorized_ips":["192.168.1.0/24"],"export_folders":["../etc","config"]}'
    assert_success
    refute_output --partial 'etc'
    assert_equal "$(grep -c '^EXPORT$' <<< "$output")" 1
    [[ "$stderr" == *"Unknown export folder"* ]]
}

@test "no existing folders refuses to start" {
    rmdir "$ROOT/media"
    run --separate-stderr gen_json '{"authorized_ips":["192.168.1.0/24"],"export_folders":["media"]}'
    assert_failure
    [[ "$stderr" == *"No export folders"* ]]
}

@test "security: empty authorized_ips refuses to start" {
    run --separate-stderr gen_json '{"authorized_ips":[],"export_folders":["config"]}'
    assert_failure
    refute_output --partial 'Clients = ;'
    [[ "$stderr" == *"authorized_ips"* ]]
}

@test "blank authorized_ips entries are dropped" {
    run --separate-stderr gen_json '{"authorized_ips":["", " 10.0.0.5 ", "192.168.1.0/24"],"export_folders":["config"]}'
    assert_success
    assert_output --partial 'Clients = 10.0.0.5,192.168.1.0/24;'
}

@test "security: only blank authorized_ips refuses to start" {
    run --separate-stderr gen_json '{"authorized_ips":["", "  "],"export_folders":["config"]}'
    assert_failure
    [[ "$stderr" == *"authorized_ips"* ]]
}

@test "each folder keeps a fixed export id, whatever else is selected" {
    # Clients' file handles include the export id: if a folder's id changed
    # when another folder was added or removed, its mounts would go stale.
    # The ids follow 1.2.x's default order, so default installs keep theirs.
    local -A want=([config]=10 [ssl]=11 [local_apps]=12 [app_configs]=13
                   [backup]=14 [share]=15 [media]=16)
    local sel f
    for sel in "config" "media" "share,media,backup" "media,config" "backup,share" \
               "config,ssl,local_apps,app_configs,backup,share,media" "app_configs,ssl"; do
        run --separate-stderr gen_json "{\"authorized_ips\":[\"192.168.1.0/24\"],\"export_folders\":[\"${sel//,/\",\"}\"]}"
        for f in ${sel//,/ }; do
            assert_output --regexp "Export_Id = ${want[$f]};[^}]*Pseudo = \"/$f\""
        done
    done
}

@test "legacy aliases have fixed export ids too (/addons 17, /addon_configs 18)" {
    run --separate-stderr gen_json '{"authorized_ips":["192.168.1.0/24"],"export_folders":["app_configs"]}'
    assert_output --regexp 'Export_Id = 18;[^}]*Pseudo = "/addon_configs"'
    run --separate-stderr gen_json '{"authorized_ips":["192.168.1.0/24"],"export_folders":["share","addons"]}'
    assert_output --regexp 'Export_Id = 17;[^}]*Pseudo = "/addons"'
}


# --- authorized_ips "auto" (HA's primary LAN subnet) ---

AUTO='{"authorized_ips":["auto"],"export_folders":["config"]}'

@test "auto: wired primary interface resolves to its network" {
    run --separate-stderr gen_json "$AUTO" wired
    assert_success
    assert_output --partial 'Clients = 192.168.1.0/24;'
    [[ "$stderr" == *'authorized_ips "auto" -> 192.168.1.0/24 (primary interface end0, from Supervisor)'* ]]
}

@test "auto: non-octet prefix (/22) gives the right network" {
    run --separate-stderr gen_json "$AUTO" wifi
    assert_output --partial 'Clients = 10.0.4.0/22;'
}

@test "auto: only the primary interface is used" {
    run --separate-stderr gen_json "$AUTO" multi
    assert_output --partial 'Clients = 172.16.0.0/16;'
    refute_output --partial '192.168.50'
}

@test "auto: Supervisor v2 field names are understood" {
    run --separate-stderr gen_json "$AUTO" v2-shape
    assert_output --partial 'Clients = 192.168.1.0/24;'
}

@test "auto: routing-table fallback is understood and named in the log" {
    run --separate-stderr gen_json "$AUTO" fallback
    assert_output --partial 'Clients = 192.168.20.0/24;'
    [[ "$stderr" == *'(primary interface eth0, from routing table)'* ]]
}

@test "auto: combined with explicit entries, both are listed" {
    run --separate-stderr gen_json '{"authorized_ips":["auto","10.20.0.0/24"],"export_folders":["config"]}' wired
    assert_output --partial 'Clients = 192.168.1.0/24,10.20.0.0/24;'
}

@test "auto: duplicates are removed" {
    run --separate-stderr gen_json '{"authorized_ips":["192.168.1.0/24","auto"],"export_folders":["config"]}' wired
    assert_output --partial 'Clients = 192.168.1.0/24;'
}

@test "security: auto with a disconnected primary interface refuses to start" {
    run --separate-stderr gen_json "$AUTO" primary-disconnected
    assert_failure
    [[ "$stderr" == *'authorized_ips "auto" could not be resolved'* ]]
}

@test "security: auto with no IPv4 address refuses to start" {
    run --separate-stderr gen_json "$AUTO" no-ipv4
    assert_failure
    [[ "$stderr" == *'could not be resolved'* ]]
}

@test "security: auto never resolves to an overly broad network (/0-/7)" {
    run --separate-stderr gen_json "$AUTO" too-broad
    assert_failure
    [[ "$stderr" == *'could not be resolved'* ]]
}

@test "security: auto with no network info refuses to start" {
    run --separate-stderr gen_json "$AUTO"
    assert_failure
    [[ "$stderr" == *'could not be resolved'* ]]
    refute_output --partial 'Clients'
}

@test "explicit-only authorized_ips ignore network info" {
    run --separate-stderr gen_json '{"authorized_ips":["10.9.9.9"],"export_folders":["config"]}' wired
    assert_output --partial 'Clients = 10.9.9.9;'
    refute_output --partial '192.168.1.0/24'
}

@test "config.yaml defaults for new installs: auto, and share/media/backup only" {
    run python3 -c 'import sys, json, yaml; o = yaml.safe_load(open(sys.argv[1]))["options"]; print(json.dumps([o["authorized_ips"], o["export_folders"]]))' "$CONFIG_YAML"
    assert_output '[["auto"], ["share", "media", "backup"]]'
}

# --- Folder mappings (as the Samba add-on: new map names, legacy aliases) ---

# Prints "Path -> Pseudo" for each EXPORT, in order.
exports() { awk -F'"' '/^    Path = /{p=$2} /^    Pseudo = /{print p " -> " $2}' <<< "$output"; }

@test "folders: config is served from /homeassistant but still mounted as /config" {
    run --separate-stderr gen_json '{"authorized_ips":["192.168.1.0/24"],"export_folders":["config"]}'
    assert_success
    assert_equal "$(exports)" "/homeassistant -> /config"
}

@test "folders: local_apps and app_configs also answer on their legacy paths" {
    run --separate-stderr gen_json '{"authorized_ips":["192.168.1.0/24"],"export_folders":["local_apps","app_configs"]}'
    assert_equal "$(exports)" "$(printf '%s\n' \
        '/local_apps -> /local_apps' '/app_configs -> /app_configs' \
        '/local_apps -> /addons' '/app_configs -> /addon_configs')"
    [[ "$stderr" == *'/addons is a legacy path for /local_apps'* ]]
}

@test "folders: legacy option names give the same exports as the new ones" {
    run --separate-stderr gen_json '{"authorized_ips":["192.168.1.0/24"],"export_folders":["addons","addon_configs"]}'
    assert_equal "$(exports)" "$(printf '%s\n' \
        '/local_apps -> /local_apps' '/app_configs -> /app_configs' \
        '/local_apps -> /addons' '/app_configs -> /addon_configs')"
}

@test "folders: a folder listed under both names is exported once" {
    run --separate-stderr gen_json '{"authorized_ips":["192.168.1.0/24"],"export_folders":["addons","local_apps"]}'
    assert_equal "$(exports)" "$(printf '%s\n' '/local_apps -> /local_apps' '/local_apps -> /addons')"
}

@test "config.yaml maps folders with the current Supervisor names" {
    run python3 -c 'import sys, yaml; print(" ".join(sorted(yaml.safe_load(open(sys.argv[1]))["map"])))' "$CONFIG_YAML"
    assert_output "all_app_configs:rw backup:rw homeassistant_config:rw local_apps:rw media:rw share:rw ssl:rw"
}

# --- Migrating saved options (migrate-options.sh) ---

@test "migrate: legacy folder names are renamed, everything else kept" {
    run bash "$MIGRATE" <<< '{"authorized_ips":["10.0.0.0/8"],"export_folders":["addons","config","addon_configs"],"log_level":"WARN"}'
    assert_success
    assert_output '{"options":{"authorized_ips":["10.0.0.0/8"],"export_folders":["local_apps","config","app_configs"],"log_level":"WARN"}}'
}

@test "migrate: a folder listed under both names ends up once" {
    run bash "$MIGRATE" <<< '{"authorized_ips":["auto"],"export_folders":["addons","local_apps","share"]}'
    assert_output '{"options":{"authorized_ips":["auto"],"export_folders":["local_apps","share"]}}'
}

@test "migrate: nothing to do prints nothing" {
    run bash "$MIGRATE" <<< '{"authorized_ips":["auto"],"export_folders":["share","media"]}'
    assert_success
    assert_output ""
    run bash "$MIGRATE" <<< '{"authorized_ips":["auto"]}'
    assert_success
    assert_output ""
}

# --- AppArmor profile (nfs-ganesha/apparmor.txt) ---

@test "apparmor.txt has exactly one top-level profile, as the Supervisor requires" {
    # The Supervisor's get_profile_name(): lines matching ^profile ([^ ]+)
    run grep -cE '^profile [^ ]+' "$BATS_TEST_DIRNAME/../../nfs-ganesha/apparmor.txt"
    assert_output 1
}

@test "apparmor.txt parses" {
    run apparmor_parser --skip-kernel-load --quiet "$BATS_TEST_DIRNAME/../../nfs-ganesha/apparmor.txt"
    assert_success
}

@test "config.yaml offers export_folders as a fixed list (a picker), current names first" {
    # A list(...) schema renders as a multi-select in the HA UI; match(...) is
    # free text. The legacy names stay last so saved options from 1.2.x still
    # validate until the add-on migrates them.
    run python3 -c 'import sys, yaml; print(yaml.safe_load(open(sys.argv[1]))["schema"]["export_folders"][0])' "$CONFIG_YAML"
    assert_output "list(config|ssl|local_apps|app_configs|backup|share|media|addons|addon_configs)"
}

@test "auto that can't be resolved exits with status 3, which run.sh retries" {
    run --separate-stderr gen_json "$AUTO" no-ipv4
    assert_equal "$status" 3
    # A real configuration error is not retried: it keeps status 1.
    run --separate-stderr gen_json '{"authorized_ips":[],"export_folders":["config"]}'
    assert_equal "$status" 1
}

@test "health: a Docker HEALTHCHECK runs /healthcheck.sh (watchdog: is obsolete)" {
    # The HA app linter rejects config.yaml's watchdog URL; the Supervisor's
    # watchdog acts on the container's health instead.
    run python3 -c 'import sys, yaml; print(yaml.safe_load(open(sys.argv[1])).get("watchdog"))' "$CONFIG_YAML"
    assert_output "None"
    run grep -A1 '^HEALTHCHECK' "$BATS_TEST_DIRNAME/../../nfs-ganesha/Dockerfile"
    assert_output --partial "/healthcheck.sh"
}

# --- authorized_ips validation ---

@test "security: malformed authorized_ips entries refuse to start, naming the entry" {
    local bad
    # Includes forms a lenient parser accepts: leading zeros (octal in bash,
    # and "010" is 8 to inet_aton), short IPv4, huge prefixes, malformed IPv6.
    for bad in "192.168.1.0/33" "192.168.1.300" "a b" "a,b" "10.0.0.1;" "}" "fe80::/129" "10.0.0.0/" "-host" \
               "192.168.1.0/033" "192.168.1.08" "192.168.010.5" "1.2.3" "1.2.3.4/18446744073709551615" \
               "::::" "fe80:::1" "1:2:3:4:5:6:7:8:9" "fd00::/048" "2001:db8::g"; do
        run --separate-stderr gen_json "{\"authorized_ips\":[\"$bad\"],\"export_folders\":[\"config\"]}"
        assert_failure
        [[ "$stderr" == *"authorized_ips entry \"$bad\" is not"* ]] || fail "no clear error for '$bad': $stderr"
        [[ "$stderr" != *"value too great"* ]] || fail "bash arithmetic error for '$bad': $stderr"
        refute_output --partial "Clients ="
    done
}

@test "valid authorized_ips forms are accepted as written" {
    # Every form Ganesha documents for Clients, so configs saved by 1.2.x keep working.
    run --separate-stderr gen_json '{"authorized_ips":["192.168.1.5","10.0.0.0/8","fe80::/10","2001:db8::1","::1","0.0.0.0/0","nas.local","*","@lan","*.lan","192.168.1.*","pc-[12]?"],"export_folders":["config"]}'
    assert_success
    assert_output --partial 'Clients = 192.168.1.5,10.0.0.0/8,fe80::/10,2001:db8::1,::1,0.0.0.0/0,nas.local,*,@lan,*.lan,192.168.1.*,pc-[12]?;'
}

@test "auto is recognised regardless of case and surrounding spaces" {
    run --separate-stderr gen_json '{"authorized_ips":[" Auto "],"export_folders":["config"]}' wired
    assert_success
    assert_output --partial 'Clients = 192.168.1.0/24;'
}

@test "Ganesha re-reads attributes on every access (no 60 s cache)" {
    # Home Assistant and the Supervisor change files directly (config edits,
    # backups); with Ganesha's default 60 s attribute cache, clients saw old
    # contents, missed new files and listed deleted ones for up to a minute.
    run --separate-stderr gen default
    assert_output --regexp 'EXPORT_DEFAULTS'$'\n''\{[^}]*Attr_Expiration_Time = 0;'
}

# --- Warning about broad client lists ---
# Every allowed client can reach more than the shared folders (they share one
# filesystem), so a broad list deserves a warning at startup.

@test "broad authorized_ips warn at startup" {
    local ips
    for ips in '"*"' '"*.lan"' '"10.0.0.0/8"' '"192.168.0.0/15"' \
               '"10.0.0.0/8","172.16.0.0/12","192.168.0.0/16"' \
               '"192.168.1.0/24","192.168.2.0/24"' '"fd00::/48"'; do
        run --separate-stderr gen_json "{\"authorized_ips\":[$ips],\"export_folders\":[\"config\"]}"
        assert_success
        [[ "$stderr" == *"[WARN] authorized_ips"*"trust with all of Home Assistant's data"* ]] \
            || fail "no warning for [$ips]: $stderr"
    done
}

@test "auto plus another subnet warns (more than one subnet)" {
    run --separate-stderr gen_json '{"authorized_ips":["auto","10.20.0.0/24"],"export_folders":["config"]}' wired
    [[ "$stderr" == *"[WARN] authorized_ips"* ]]
}

@test "narrow authorized_ips don't warn" {
    local ips
    for ips in '"192.168.1.0/24"' '"192.168.0.0/16"' '"192.168.1.5"' '"192.168.1.5","192.168.1.6/32","nas.local"' \
               '"192.168.1.0/24","192.168.1.50"' '"fd00:1:2:3::/64"' '"@lan"'; do
        run --separate-stderr gen_json "{\"authorized_ips\":[$ips],\"export_folders\":[\"config\"]}"
        assert_success
        [[ "$stderr" != *"[WARN] authorized_ips"* ]] || fail "unexpected warning for [$ips]: $stderr"
    done
    run --separate-stderr gen_json "$AUTO" wired
    [[ "$stderr" != *"[WARN] authorized_ips"* ]]
}

@test "config.yaml points the Supervisor at the published images" {
    # publish.yml pushes ghcr.io/<owner>/{arch}-addon-nfs_ganesha:<version>
    # ({arch}-addon-<slug>, as the official apps and on-device builds name them).
    run python3 -c 'import sys, yaml; c = yaml.safe_load(open(sys.argv[1])); print(c["image"], c["slug"])' "$CONFIG_YAML"
    assert_output "ghcr.io/sam-ward/{arch}-addon-nfs_ganesha nfs_ganesha"
}

# --- Filesystems mounted inside a shared folder (USB drives, network storage) ---
# fixtures/mounts/haos.txt is /proc/self/mounts as an app container on HA OS
# might see it: every HA folder on the data partition (/dev/vda8), plus drives
# and network storage mounted inside them.
NESTED='{"authorized_ips":["192.168.1.0/24"],"export_folders":["config","share","media"]}'

# Prints the EXPORT block whose Pseudo is $1, from $output.
export_for() {
    awk -v p="    Pseudo = \"$1\";" '
        /^EXPORT$/ { b = ""; on = 1 }
        on { b = b $0 "\n" }
        $0 == p { hit = 1 }
        on && /^}$/ { if (hit) { printf "%s", b; exit } on = 0 }' <<< "$output"
}

@test "nested mounts: a drive inside a shared folder gets its own export" {
    MOUNTS="$BATS_TEST_DIRNAME/fixtures/mounts/haos.txt" run --separate-stderr gen_json "$NESTED"
    assert_success
    block=$(export_for /media/MUSIC)
    [ -n "$block" ] || fail "no export for /media/MUSIC"
    [[ "$block" == *'Path = "/media/MUSIC";'* ]]
    # Same access rules as every other export: denied by default, RW for the clients.
    [[ "$block" == *$'\n    Access_Type = None;\n'* ]]
    [[ "$block" == *$'\n        Clients = 192.168.1.0/24;\n'* ]]
    [[ "$block" == *$'\n        Access_Type = RW;\n'* ]]
    [[ "$stderr" == *"[NFS] Exporting: /media/MUSIC (ntfs3 filesystem mounted inside /media)"* ]]
}

@test "nested mounts: a drive inside a drive, a name with a space, and the config folder" {
    MOUNTS="$BATS_TEST_DIRNAME/fixtures/mounts/haos.txt" run --separate-stderr gen_json "$NESTED"
    assert_success
    [[ "$(export_for /media/MUSIC/inner)" == *'Path = "/media/MUSIC/inner";'* ]]
    [[ "$(export_for '/media/My Drive')" == *'Path = "/media/My Drive";'* ]]
    # /homeassistant is shared as /config.
    [[ "$(export_for /config/www/cams)" == *'Path = "/homeassistant/www/cams";'* ]]
}

@test "nested mounts: filesystems NFS can't serve aren't exported, with the reason in the log" {
    MOUNTS="$BATS_TEST_DIRNAME/fixtures/mounts/haos.txt" run --separate-stderr gen_json "$NESTED"
    assert_success
    for p in /media/camera /media/nas /share/films /media/windows /share/scratch; do
        export_for "$p" | grep -q '^    Path = "/data/nfs-placeholders/' || fail "$p has no placeholder"
        [[ "$(export_for "$p")" != *"Path = \"/media/"* && "$(export_for "$p")" != *"Path = \"/share/"* ]] \
            || fail "$p itself was exported"
    done
    [[ "$stderr" == *"[WARN] /media/camera is not being shared: it's an exFAT drive"* ]]
    [[ "$stderr" == *"[WARN] /media/nas is not being shared: it's network storage (cifs)"* ]]
    [[ "$stderr" == *"[WARN] /share/films is not being shared: it's network storage (nfs4)"* ]]
    [[ "$stderr" == *"[WARN] /media/windows is not being shared: it's a FUSE filesystem (fuseblk)"* ]]
    [[ "$stderr" == *"[WARN] /share/scratch is not being shared: it's a memory filesystem (tmpfs)"* ]]
}

@test "nested mounts: in a later folder on the same filesystem, clients get a read-only placeholder" {
    # config (/homeassistant) comes first on /dev/vda8, so share and media are
    # later folders there: what's under a mount Ganesha can't serve would show.
    MOUNTS="$BATS_TEST_DIRNAME/fixtures/mounts/haos.txt" run --separate-stderr gen_json "$NESTED"
    assert_success
    block=$(export_for /media/camera)
    id=$(sed -n 's/^    Export_Id = \([0-9]*\);$/\1/p' <<< "$block")
    [[ "$block" == *"Path = \"/data/nfs-placeholders/$id\";"* ]]
    # Read-only for the same clients, and denied to everyone else.
    [[ "$block" == *$'\n    Access_Type = None;\n'* ]]
    [[ "$block" == *$'\n        Clients = 192.168.1.0/24;\n'* ]]
    [[ "$block" == *$'\n        Access_Type = RO;\n'* ]]
    run cat "$ROOT/data/nfs-placeholders/$id/THIS FOLDER CAN'T BE SHARED OVER NFS.txt"
    assert_line --index 0 "/media/camera can't be shared over NFS: it's an exFAT drive, and Linux can't share exFAT over NFS."
    [[ "$stderr" == *"[NFS] Clients see a read-only folder at /media/camera that says so."* ]]
}

@test "nested mounts: no placeholder in the first folder on a filesystem" {
    # There Ganesha reaches the mount itself, so clients get an error, and a
    # placeholder over network storage would stop Ganesha at startup.
    MOUNTS="$BATS_TEST_DIRNAME/fixtures/mounts/haos.txt" run --separate-stderr gen_json \
        '{"authorized_ips":["192.168.1.0/24"],"export_folders":["media","share"]}'
    assert_success
    for p in /media/camera /media/nas /media/windows; do
        [ -z "$(export_for "$p")" ] || fail "$p has an export"
    done
    [[ "$stderr" == *"[WARN] /media/nas is not being shared"* ]]
    # share comes after media on the same filesystem, so it gets them.
    export_for /share/films | grep -q '^        Access_Type = RO;$'
    export_for /share/scratch | grep -q '^        Access_Type = RO;$'
    # Only media: no placeholders at all.
    MOUNTS="$BATS_TEST_DIRNAME/fixtures/mounts/haos.txt" run --separate-stderr gen_json \
        '{"authorized_ips":["192.168.1.0/24"],"export_folders":["media"]}'
    refute_output --partial 'nfs-placeholders'
}

@test "nested mounts: placeholders from an earlier start are removed" {
    mkdir -p "$ROOT/data/nfs-placeholders/12345"
    echo old > "$ROOT/data/nfs-placeholders/12345/old.txt"
    MOUNTS="$BATS_TEST_DIRNAME/fixtures/mounts/haos.txt" run --separate-stderr gen_json \
        '{"authorized_ips":["192.168.1.0/24"],"export_folders":["media"]}'
    assert_success
    [ ! -e "$ROOT/data/nfs-placeholders/12345" ]
}

@test "nested mounts: a placeholder that can't be created is skipped with a warning" {
    mkdir -p "$ROOT/data"
    touch "$ROOT/data/nfs-placeholders"   # a file where the directory should be
    MOUNTS="$BATS_TEST_DIRNAME/fixtures/mounts/haos.txt" run --separate-stderr gen_json "$NESTED"
    assert_success
    [[ "$stderr" == *"[WARN] Couldn't create the placeholder for /media/camera"* ]]
    [ -z "$(export_for /media/camera)" ]
}

@test "nested mounts: same-filesystem binds, look-alike paths and unshared folders are left alone" {
    MOUNTS="$BATS_TEST_DIRNAME/fixtures/mounts/haos.txt" run --separate-stderr gen_json "$NESTED"
    assert_success
    # A bind of the data partition is just a directory of the /media export.
    [ -z "$(export_for /media/bound)" ]
    refute_output --partial '/mediaextra'
    [[ "$stderr" == *"[NFS] /media/bound is on the same filesystem as the folder it's in"* ]]
    # backup isn't shared here, so neither is a drive inside it; the log says so.
    refute_output --partial '/backup/usb'
    [[ "$stderr" == *"[NFS] Found /backup/usb: ext4 filesystem on /dev/sde1, read-write"* ]]
    [[ "$stderr" == *"[NFS] /backup/usb is not being shared: 'backup' isn't in export_folders."* ]]
    [[ "$stderr" != *"/mediaextra"* ]]
}

@test "nested mounts: a path Ganesha's config can't hold safely is skipped" {
    MOUNTS="$BATS_TEST_DIRNAME/fixtures/mounts/haos.txt" run --separate-stderr gen_json "$NESTED"
    assert_success
    refute_output --partial 'odd'
    [[ "$stderr" == *"[WARN] A filesystem mounted at /media/odd"*"is not being shared: its path contains a character"* ]]
}

@test "nested mounts: export ids are fixed by the path, unique, and clear of the folders' ids" {
    ids() { sed -n 's/^    Export_Id = \([0-9]*\);$/\1/p' <<< "$output"; }
    id_of() { export_for "$1" | sed -n 's/^    Export_Id = \([0-9]*\);$/\1/p'; }
    MOUNTS="$BATS_TEST_DIRNAME/fixtures/mounts/haos.txt" run --separate-stderr gen_json "$NESTED"
    music=$(id_of /media/MUSIC)
    (( music >= 100 && music <= 65535 )) || fail "id $music out of range"
    assert_equal "$(ids | sort | uniq -d)" ""
    # Removing the other drives doesn't change /media/MUSIC's id.
    grep -v -E ' /media/(MUSIC/inner|My|camera)' "$BATS_TEST_DIRNAME/fixtures/mounts/haos.txt" > "$BATS_TEST_TMPDIR/fewer.txt"
    MOUNTS="$BATS_TEST_TMPDIR/fewer.txt" run --separate-stderr gen_json "$NESTED"
    assert_equal "$(id_of /media/MUSIC)" "$music"
}

@test "nested mounts: two paths that hash to the same export id get different ones" {
    # Both hash to 19934. One of each kind, as drives and placeholders share the ids.
    local fs
    for fs in ext4 exfat; do
        printf '%s\n' '/dev/vda8 /share ext4 rw 0 0' '/dev/vda8 /media ext4 rw 0 0' \
            '/dev/sda1 /media/disk259 ext4 rw 0 0' "/dev/sdb1 /media/disk556 $fs rw 0 0" \
            > "$BATS_TEST_TMPDIR/mounts.txt"
        MOUNTS="$BATS_TEST_TMPDIR/mounts.txt" run --separate-stderr gen_json \
            '{"authorized_ips":["192.168.1.0/24"],"export_folders":["share","media"]}'
        assert_success
        export_for /media/disk259 | grep -qx '    Export_Id = 19934;' || fail "$fs: disk259 isn't 19934"
        export_for /media/disk556 | grep -qx '    Export_Id = 19935;' || fail "$fs: disk556 isn't 19935"
    done
}

@test "nested mounts: none found, or the mount table unreadable, adds no exports" {
    run --separate-stderr gen_json "$NESTED"
    assert_success
    assert_equal "$(grep -c '^EXPORT$' <<< "$output")" 3
    [[ "$stderr" == *"[NFS] None found."* && "$stderr" != *"[WARN]"* ]]
    MOUNTS="$BATS_TEST_TMPDIR/missing" run --separate-stderr gen_json "$NESTED"
    assert_success
    assert_equal "$(grep -c '^EXPORT$' <<< "$output")" 3
    [[ "$stderr" == *"[WARN] Couldn't read the list of mounted filesystems"* ]]
}

@test "nested mounts: the log names every filesystem found, then what was decided" {
    MOUNTS="$BATS_TEST_DIRNAME/fixtures/mounts/haos.txt" run --separate-stderr gen_json "$NESTED"
    assert_success
    [[ "$stderr" == *$'[NFS] Found /media/MUSIC: ntfs3 filesystem on /dev/sda1, read-write\n[NFS] Exporting: /media/MUSIC ('* ]]
    [[ "$stderr" == *$'[NFS] Found /media/nas: cifs filesystem on //nas.local/music, read-write\n[WARN] /media/nas is not being shared: '* ]]
    [[ "$stderr" == *"[NFS] Found /media/My Drive: ext4 filesystem on /dev/sdb1"* ]]
    # Shared under /config, though the app has it at /homeassistant.
    [[ "$stderr" == *"[NFS] Found /config/www/cams: "* ]]
    [[ "$stderr" != *"None found"* && "$stderr" != *"mount options"* ]]
    # One line for each mount inside a Home Assistant folder in the fixture.
    n=$(grep -cE '^[^ ]+ /(homeassistant|ssl|local_apps|app_configs|backup|share|media)/' "$BATS_TEST_DIRNAME/fixtures/mounts/haos.txt")
    assert_equal "$(grep -c '^\[NFS\] Found ' <<< "$stderr")" "$n"
}

@test "nested mounts: a drive mounted read-only is shared, with a warning" {
    printf '%s\n' '/dev/vda8 /media ext4 rw 0 0' '/dev/sda1 /media/usb ntfs3 ro,errors=remount-ro 0 0' \
        '/dev/sdb1 /media/ok ext4 rw,errors=remount-ro 0 0' > "$BATS_TEST_TMPDIR/mounts.txt"
    MOUNTS="$BATS_TEST_TMPDIR/mounts.txt" run --separate-stderr gen_json "$NESTED"
    assert_success
    [ -n "$(export_for /media/usb)" ] || fail "no export for /media/usb"
    [[ "$stderr" == *"[NFS] Found /media/usb: ntfs3 filesystem on /dev/sda1, read-only"* ]]
    [[ "$stderr" == *"[WARN] /media/usb is mounted read-only in Home Assistant"* ]]
    [[ "$stderr" != *"/media/ok is mounted read-only"* ]]
}

@test "nested mounts: DEBUG adds mount options, but never a network login" {
    printf '%s\n' '/dev/vda8 /media ext4 rw 0 0' '/dev/sda1 /media/usb vfat rw,fmask=0022 0 0' \
        '//nas/music /media/nas cifs rw,username=alice,domain=home 0 0' \
        'alice@nas:/films /media/films fuse.sshfs rw,user_id=0 0 0' > "$BATS_TEST_TMPDIR/mounts.txt"
    MOUNTS="$BATS_TEST_TMPDIR/mounts.txt" run --separate-stderr gen_json \
        '{"authorized_ips":["192.168.1.0/24"],"export_folders":["media"],"log_level":"DEBUG"}'
    assert_success
    [[ "$stderr" == *"[NFS] Found /media/usb: vfat filesystem on /dev/sda1, read-write, mount options rw,fmask=0022"* ]]
    [[ "$stderr" == *"[NFS] Found /media/films: fuse.sshfs filesystem on nas:/films, read-write"* ]]
    [[ "$stderr" != *alice* ]] || fail "the log shows a user name"
}
