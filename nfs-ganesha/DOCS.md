# Home Assistant App: NFS Server (Ganesha)

## Installation

**Requirements:** Home Assistant OS or Supervised on amd64 or aarch64, with Supervisor 2026.07.1 or later (the Supervisor normally updates itself).

1. Add this repository to your Home Assistant instance
2. Install the "NFS Server (Ganesha)" app
3. Configure the app (see Configuration below)
4. Start the app
5. Recommended: turn on **Watchdog** on the app's Info tab, so Home Assistant restarts the app if it stops unexpectedly or NFS stops responding.

## Configuration

> **Defaults (new in 2.0.0)**
>
> - By default the app shares only `share`, `media` and `backup`, and only with clients on Home Assistant's own network (`auto`).
> - **Updating from an earlier version:** if you ever saved the app's options, your settings are kept. If you never changed them, then the new defaults apply after the update, so `config`, `ssl`, `local_apps` and `app_configs` will no longer be shared, and clients outside Home Assistant's own subnet (for example over a VPN or from another VLAN) are refused.
> - To also share `config`, `ssl`, `local_apps` or `app_configs`, add them to `export_folders`. Each one exposes sensitive files:
>   - `config`: your Home Assistant configuration, including `secrets.yaml`
>   - `ssl`: certificates and their private keys
>   - `local_apps`: the source of locally installed apps
>   - `app_configs`: other apps' configuration, which can include their secrets
> - `authorized_ips: "auto"` means that `authorized_ips` will be set to the same subnet as Home Assistant's own network when the app starts. The logs will show a message to indicate what was found (e.g. `authorized_ips "auto" -> 192.168.1.0/24 (primary interface end0, from Supervisor)`). You can combine it with other entries, or replace it with explicit subnets.

### Example Configuration

```yaml
authorized_ips:
  - "192.168.1.0/24"
  - "10.0.0.5"
export_folders:
  - config
  - backup
  - media
```

### Option: `authorized_ips`

**Required:** Yes  
**Type:** List of strings  
**Default:** `auto`

List of IP addresses or CIDR subnets allowed to access your NFS shares, and/or `auto`. Each entry must be an IPv4 or IPv6 address, subnet (for example `192.168.1.0/24`), hostname or host pattern (`*.lan`), a netgroup (`@name`), `auto` or `*`; if an entry is anything else (a typo such as `192.168.1.0/33`), the app refuses to start and names it in the log.

`auto` is replaced at each start by the subnet of Home Assistant's primary network interface (from Settings → System → Network), for example `192.168.1.0/24`. If it can't resolve it (for example while Home Assistant is still starting), the app waits for up to a minute. If it can't be resolved after that, the app refuses to start and logs why. Clients on other subnets, VPNs or VLANs need their own entries.

**Examples:**

```yaml
# Home Assistant's own network (the default)
authorized_ips:
  - auto

# Home Assistant's network plus a VPN subnet
authorized_ips:
  - auto
  - "10.20.0.0/24"

# Allow a specific subnet
authorized_ips:
  - "192.168.1.0/24"

# Allow multiple networks
authorized_ips:
  - "192.168.1.0/24"
  - "10.20.0.0/24"

# Allow specific IPs
authorized_ips:
  - "192.168.1.10"
  - "192.168.1.20"
  - "192.168.1.30"

# Allow all (NOT recommended for security)
authorized_ips:
  - "*"
```

Before 2.0.0 the default was all private network ranges (`10.0.0.0/8`, `172.16.0.0/12` and `192.168.0.0/16`). Installs that saved their options keep them when updating; installs that never did get `auto` (see "Defaults" above).

### Option: `export_folders`

**Required:** Yes  
**Type:** Multi-select list  
**Default:** `share`, `media`, `backup`

Select which Home Assistant folders to export via NFS.

**Available folders:**
- `config` - Home Assistant configuration files, including `secrets.yaml`
- `ssl` - SSL certificates and their private keys
- `local_apps` - Local apps
- `app_configs` - App configuration files, which can include other apps' secrets
- `backup` - Backup files
- `share` - Shared files
- `media` - Media files

`local_apps` and `app_configs` were previously called `addons` and `addon_configs`. The app still accepts the old names and renames them in your saved settings automatically. Clients can still mount the old paths (`/addons`, `/addon_configs`), but they are deprecated. You should switch your mounts to `/local_apps` and `/app_configs`.

**Examples:**

```yaml
# The default
export_folders:
  - share
  - media
  - backup

# Export everything (includes secrets and private keys)
export_folders:
  - config
  - ssl
  - local_apps
  - app_configs
  - backup
  - share
  - media

# Export only config and backups
export_folders:
  - config
  - backup

# Export only media
export_folders:
  - media
```

#### Drives and network storage inside a shared folder

> **Experimental (new in 2.1.0).** Please report any problems, with the app's log. See [A drive is missing or empty](#a-drive-is-missing-or-empty).

A drive mounted inside a shared folder, for example a USB drive mounted under `/media`, is shared along with the folder: clients see it at the same path (`/media/<drive>`) through their `/media` mount. Every client allowed in `authorized_ips` can read and write it, as with the folder itself. The app looks for these drives when it starts, so **restart the app after connecting a drive**. The log lists each one it finds and what it did with it.

Some filesystems can't be shared over NFS:
- **exFAT drives.** Linux can't share exFAT over NFS. Reformat the drive as ext4 to share it.
- **Network storage** (Settings → System → Storage, or any other NFS or SMB/CIFS mount). It can't be shared again over NFS; connect your clients to the storage's own server instead.
- **FUSE filesystems**, including NTFS drives mounted with `ntfs-3g` (`fuseblk` in the log), and memory filesystems (tmpfs).

The app leaves them out and says why in the log (`[WARN] /media/<drive> is not being shared: ...`). On clients, the folder is read-only and holds one file, `THIS FOLDER CAN'T BE SHARED OVER NFS.txt`, that says why, so writes fail with "Read-only file system" instead of going somewhere Home Assistant can't see. In the first shared folder of your selection that is on Home Assistant's data partition (for example `media` if it's the only one), clients get an error instead ("Invalid argument" or "Invalid cross-device link").

ext4, FAT32 and NTFS drives can all be shared, but NTFS only when it's mounted with the kernel's `ntfs3` driver, which Home Assistant OS includes. FAT32 has no Unix owners or permissions, so on a FAT32 drive, changing a file's mode from a client has no effect, and changing its owner fails with "Operation not permitted".

### Option: `log_level`

**Required:** No  
**Type:** One of `NULL`, `FATAL`, `MAJ`, `CRIT`, `WARN`, `EVENT`, `INFO`, `DEBUG`, `MID_DEBUG`, `FULL_DEBUG`  
**Default:** `WARN`

How much the app and the NFS server log. Leave it at `WARN` unless you're troubleshooting, because the debug levels are very verbose.

**What the app logs at each level:**

| Level | What you see in the app's log |
|---|---|
| Every level | The app version, the NFS-Ganesha version, the log level, the authorized IPs, each exported folder, and each drive or other filesystem found inside Home Assistant's folders. Include these lines when you ask for help. |
| `NULL` to `WARN` | NFS-Ganesha's warnings and errors. A few noisy Ganesha components (`TIRPC`, `NFS_CB`, `INIT`, `DISPATCH`) only log fatal errors, as in earlier versions, and Ganesha's messages about log-level changes are hidden. |
| `EVENT` and above | Nothing is muted or hidden: every Ganesha component logs at the chosen level. |
| `DEBUG`, `MID_DEBUG`, `FULL_DEBUG` | Also prints the full generated `ganesha.conf` before the server starts. It contains your authorized IPs and folder names. Drives found inside the folders are listed with their mount options. |

For what each level means inside NFS-Ganesha, see the [NFS-Ganesha logging documentation](https://github.com/nfs-ganesha/nfs-ganesha/blob/next/src/doc/man/ganesha-log-config.rst).

**Example:**

```yaml
log_level: DEBUG
```

## Mounting from Clients

### Linux

#### NFSv4 (Recommended)

**Mount all exports:**
```bash
sudo mkdir -p /mnt/homeassistant
sudo mount -t nfs4 <HA_IP>:/ /mnt/homeassistant
```

You can then access:
- `/mnt/homeassistant/share`
- `/mnt/homeassistant/media`
- `/mnt/homeassistant/backup`
- and any other folders you share

**Mount individual export:**
```bash
sudo mkdir -p /mnt/ha-share
sudo mount -t nfs4 <HA_IP>:/share /mnt/ha-share
```

#### Make Permanent

Add to `/etc/fstab`:

```bash
# Mount all exports
<HA_IP>:/  /mnt/homeassistant  nfs4  defaults,_netdev  0  0

# Or mount individually
<HA_IP>:/share  /mnt/ha-share  nfs4  defaults,_netdev  0  0
<HA_IP>:/backup  /mnt/ha-backup  nfs4  defaults,_netdev  0  0
```

The `_netdev` option tells the system to wait for network before mounting.

#### Unmounting

```bash
sudo umount /mnt/homeassistant
```

### macOS

```bash
# Create mount point
sudo mkdir -p /Volumes/homeassistant

# Mount
sudo mount -t nfs -o nfsvers=4 <HA_IP>:/share /Volumes/homeassistant

# Unmount
sudo umount /Volumes/homeassistant
```

**Note:** macOS Finder may not show NFS mounts in the sidebar, but they're accessible via Terminal or by navigating to `/Volumes/`.

### Windows

Windows' built-in NFS client ("Services for NFS") only supports NFSv3, and this app is NFSv4-only, so it can't connect. Either:

- **Use the official Samba share app (recommended).** It shares the same Home Assistant folders over SMB, which Windows supports natively.
- **Use a third-party NFSv4 client for Windows.**

## Troubleshooting

### Can't write to files

**Check these:**

1. **Is the folder exported?**
   - Verify the folder is in your `export_folders` configuration
   - Restart the app after changing configuration

2. **Is your IP authorized?**
   - Check your `authorized_ips` includes your client IP
   - Find your client IP: `ip addr show` (Linux), `ifconfig` (macOS), `ipconfig` (Windows)

3. **Check the app's logs:**
   - Settings → Apps → NFS Server (Ganesha) → Logs
   - Look for errors or warnings
   - For more detail, set `log_level` to `DEBUG`, restart the app and try again

### A drive is missing or empty

This is about a drive mounted inside a shared folder, such as `/media/<drive>`. The app looks for drives each time it starts, so restart it first, then look for the drive in the app's log:

| In the log | What it means |
|---|---|
| `Found /media/<drive>: ...` | The app sees the drive. The next line says what it did with it. |
| `Now shared: /media/<drive> (confirmed by NFS-Ganesha, ...)` | It's shared. If a client still sees an empty folder, unmount the share on the client and mount it again. |
| `/media/<drive> is not being shared: ...` | It can't be shared, or its folder isn't in `export_folders`. The line gives the reason. |
| `/media/<drive> is NOT being shared: NFS-Ganesha could not export it` | NFS-Ganesha refused it. The `CRIT` lines above say why. |
| `/media/<drive> is mounted read-only in Home Assistant` | Clients can read the drive but not write to it. Check the drive for errors, or whether it's write-protected. |
| No line for the drive | It wasn't mounted inside one of Home Assistant's folders when the app started. |

To report a problem, set `log_level` to `DEBUG`, restart the app, try again, and send the whole log with what you see on the client. Say what kind of drive it is and how it's mounted in Home Assistant. The log includes your IP addresses, folder and drive names, and the addresses of any network storage, so check it before posting it publicly.

### The app stopped unexpectedly

If the log ends with `Ganesha exited with code ...` and a name such as `(killed by SIGSEGV)`, NFS-Ganesha crashed. The lines just above, marked `gsh_backtrace`, show where.

- Report it with the whole log, the app version and your architecture (amd64 or aarch64); the backtrace lines are what's needed to find the cause.
- Turn on the Watchdog switch on the app's Info tab so Home Assistant restarts the app after a crash.

### `showmount -e` doesn't work

**This is expected.** The app runs in host network mode where `showmount` may not function properly.

**Workaround:** Mount the root directory to see all available exports:
```bash
mount -t nfs4 <HA_IP>:/ /mnt/test
ls /mnt/test  # Shows all exported folders
umount /mnt/test
```

### Connection refused / No route to host

**Possible causes:**

1. **App not running** - Check Home Assistant app status
2. **Firewall blocking** - Check network firewall for port 2049
3. **Wrong IP address** - Verify Home Assistant IP address

**Debug:**
```bash
# Check if port 2049 is accessible
telnet <HA_IP> 2049

# Or with nc (netcat)
nc -zv <HA_IP> 2049
```

### "No such file or directory" when mounting

**Cause:** Either the folder isn't shared, or your client isn't in `authorized_ips`. NFS-Ganesha hides exports from clients it doesn't allow, so both give the same error.

**Solution:**
1. Check that the folder is in `export_folders` (by default only `share`, `media` and `backup` are)
2. Check the app's log for the `authorized_ips "auto" ->` line to see which subnet `auto` resolved to
3. If your client is on another subnet (a VPN or VLAN, for example), add that subnet to `authorized_ips`
4. Restart the app if you changed its configuration

### Mount hangs or times out

**Cause:** Network issues or firewall blocking NFS traffic.

**Solution:**
- Check the client can reach Home Assistant over the network, especially from another subnet or VLAN
- Check the firewall allows port 2049 (TCP)

### Stale file handle error

**Cause:** The share's internal id changed while it was mounted. This can happen once when updating from a version before 2.0.0.

**Solution:** Unmount the share on the client and mount it again.
```bash
# Force unmount
sudo umount -f /mnt/homeassistant

# Or lazy unmount
sudo umount -l /mnt/homeassistant

# Then remount
sudo mount -t nfs4 <HA_IP>:/ /mnt/homeassistant
```

## Performance Tips

1. **Mount the root (`/`)** instead of individual exports to reduce overhead
2. **Use wired connections** for best performance
3. **Adjust buffer sizes** with mount options if needed:
   ```bash
   mount -t nfs4 -o rsize=1048576,wsize=1048576 <HA_IP>:/ /mnt/ha
   ```

## Security

**Treat every client in `authorized_ips` as trusted with all of Home Assistant's data.** The folders this app shares sit on the same filesystem as everything else: Home Assistant's configuration and secrets, other apps' data, and backups. NFS identifies files by "file handles", and [NFS-Ganesha's documentation](https://github.com/nfs-ganesha/nfs-ganesha/blob/next/src/doc/man/ganesha-export-config.rst) notes that when one filesystem is shared as several exports, a rogue client may be able to forge file handles and reach parts of it that weren't shared with it. So the folders you choose control what clients normally see, but they aren't a barrier against an allowed machine that deliberately crafts NFS requests: `authorized_ips` is the real boundary. This is how NFS generally works, including Linux's own NFS server by default.

1. **Keep `authorized_ips` tight** - Prefer `auto` or specific addresses; avoid broad ranges, and never use `*`. The app logs a warning at startup when the list is broad (`*` or a host pattern, a subnet wider than `/16`, or more than one subnet).
2. **Network isolation** - Keep NFS on a trusted network/VLAN
3. **No encryption** - NFSv4 traffic is not encrypted (use a VPN if needed)
4. **Firewall** - Consider blocking port 2049 at your network edge
5. **Home use only** - This configuration is designed for home networks

### Privileges

The app asks Home Assistant for two extra capabilities, and nothing more:

- **`DAC_READ_SEARCH`** - the NFS server reopens files by their file handle, which needs this capability.
- **`SYS_RESOURCE`** - lets the NFS server tell the kernel it is part of the storage path, which prevents stalls when memory is low.

The app runs under its own AppArmor profile, which limits what the NFS server and the startup scripts can do (capabilities, network access and programs they can run). Its security rating is 4 (up from 2).

## Advanced Usage

### Read-Only Mounts (Client-side)

To mount a share as read-only on the client:

```bash
sudo mount -t nfs4 -o ro <HA_IP>:/backup /mnt/ha-backup
```

This doesn't change the server configuration, just prevents the client from writing.

### Multiple Mount Points

You can mount different exports to different locations:

```bash
sudo mount -t nfs4 <HA_IP>:/share /mnt/ha-share
sudo mount -t nfs4 <HA_IP>:/media /mnt/ha-media
sudo mount -t nfs4 <HA_IP>:/backup /mnt/ha-backup
```

## Support

- [Report bugs](https://github.com/sam-ward/nfs-ganesha-addon/issues)
- [Ask questions](https://community.home-assistant.io/t/new-haos-app-nfs-server/984352) (Home Assistant Community thread)
- [Home Assistant Community](https://community.home-assistant.io/)

## License

MIT License - see LICENSE file for details.

## Credits

This app uses [nfs-ganesha](https://github.com/nfs-ganesha/nfs-ganesha), a userspace NFS server.
