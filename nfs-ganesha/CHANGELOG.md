# Changelog

## [2.1.0] - YYYY-MM-DD

This release introduces a workaround that allows USB drives and other filesystems mounted inside a shared folder to be shared as well. **This is experimental:** please report any problems, with the app's log.

**Updating from 1.2.x? Read the breaking changes under 2.0.0 below first.** If you never saved the app's options, fewer folders are shared after the update, and only with Home Assistant's own network.

### Check before updating
 - **Clients may be able to reach more of your files.** Any client allowed in `authorized_ips` can now read, change and delete files on the drives mounted inside your shared folders. If you don't want a drive shared, mount it somewhere else or stop sharing the folder it's in.
 - **If you only share the folder holding the drive** (where it already worked), remount it on your clients after updating.

### Fixes
 - **Drives mounted inside a shared folder are shared.** When other folders were also shared, a drive mounted inside one of them (for example under `/media`) could show up as an empty folder. Files written to it ended up hidden under the drive, invisible from Home Assistant. The app now shares each drive when it starts, and clients reach it through the folder as before. Restart the app after connecting a drive. Thanks to pagin on the Home Assistant Community forum for reporting it.
 - **FAT32 and NTFS drives work.** NFS-Ganesha failed every request on them with "Unknown error 524", because they have no ACL support. NTFS drives need to be mounted with the kernel's `ntfs3` driver, which Home Assistant OS includes; ones mounted with `ntfs-3g` can't be shared.
 - **Drives that can't be shared now say so.** exFAT drives, network storage and some other filesystems can't be shared over NFS. The app leaves them out and gives the reason in its log. Clients see a read-only folder with a file that explains why or, in some setups, get an error. See "Drives and network storage inside a shared folder" in the Documentation tab.

### Under the hood
 - The log now lists every drive and other filesystem found inside Home Assistant's folders, and whether each one was shared or why not. "A drive is missing or empty" in the Documentation tab explains the messages.
 - nfs-ganesha now also carries one fix of our own, not (yet) from upstream: on a filesystem without ACL support, such as FAT32 or NTFS, it reports files without an ACL instead of failing the request. The other patches are still upstream commits.

## [2.0.2] - 2026-12-29

This release fixes two security bugs in NFS-Ganesha. One can be reached by any device that can connect to the NFS port, even if it isn't in `authorized_ips`, so everyone should update.

**Updating from 1.2.x? Read the breaking changes under 2.0.0 below first.** If you never saved the app's options, fewer folders are shared after the update, and only with Home Assistant's own network.

 - **Security fix: NFSv3 ACL requests (CVE-2026-147502).** NFS-Ganesha answered these requests even though the app turns NFSv3 off, and without checking `authorized_ips`. The code that handles them has a memory-safety bug that could crash NFS-Ganesha or possibly let an attacker run code. The app only uses NFSv4, so NFS-Ganesha is now built without it. 1.2.x is affected too.
 - **Security fix: repeated NFSv4.1 reads (CVE-2026-123042).** An allowed client could crash NFS-Ganesha, or read parts of its memory, by repeating a read request. This affects 2.0.0 and 2.0.1, and is fixed with a backport from upstream.
 - The app is now built with a fixed version of Debian's backports packages, because the latest ones don't work with this version of NFS-Ganesha.

## [2.0.1] - 2026-12-28

**Updating from 1.2.x? Read the breaking changes under 2.0.0 below first.** If you never saved the app's options, fewer folders are shared after the update, and only with Home Assistant's own network.

 - **Security updates from Debian.** The app's base image is updated from Debian 13.7 to 13.8, with security fixes for glibc, OpenSSL, zlib, xz, zstd, PCRE2 and passwd. NFS-Ganesha itself and the app's options are unchanged.
 - **Corrected the 2.0.0 notes about auto-update.** They said Home Assistant wouldn't install 2.0.0 automatically. With auto-update on, it can.

## [2.0.0] - 2026-12-26

This release marks a fairly major overhaul of the NFS Ganesha app. The base has been rebuilt on Debian trixie with nfs-ganesha 9.14 from trixie-backports (was 4.3) plus several backported upstream fixes, which resolves a number of NFS-level bugs. The configuration has been overhauled and brought up to current Home Assistant standards, including the share names. And I now publish the app as prebuilt images for supported platforms, so installs and updates should be quicker.

On the downside, this also means that support for armhf, armv7 and i386 has been dropped.

A large amount of development has also gone into automated testing and builds, which should streamline future releases.

#### With thanks:
 - @morgaroth for the Debian trixie and nfs-ganesha upgrade (PR #4) that this release is built on.
 - @andremmfaria for the new icon and logo, the folder mapping change and the push for prebuilt images (PR #2), and for raising the security rating and missing AppArmor profile (issue #3).
 - @hh-here for reporting the dead support links (issue #1).
 - @backcountrymountains for tracking down the cause of the "Remote I/O error" and reporting a crash in the beta (issue #10).
 - Anyone else who tried the beta.

### Breaking changes
 - **Dropped support for armhf, armv7 and i386** as these are no longer supported by Home Assistant (since 2025.12).
 - **Supervisor 2026.07.1 or later required.** The Supervisor normally updates itself automatically; check under Settings → System → Updates if you've held it back.
 - **Safer defaults.** For new installations, the app only shares `share`, `media` and `backup` by default, and only with clients on Home Assistant's own network (`auto`). **If you never changed and saved the app's configuration options, these defaults will apply when you update:**
   - `config`, `ssl`, `addons`/`local_apps` and `addon_configs`/`app_configs` stop being shared, and
   - clients outside Home Assistant's subnet (e.g. VPN, other VLANs) are refused. Add them back in the options if you need them.
 - **If auto-update is on, Home Assistant may install this version by itself.** Turn it off first if you want to read these notes and check your options before updating.
 - **Remount may be needed.** Each shared folder now has a fixed export id, so adding or removing other folders no longer breaks existing mounts. Updating may change a folder's id once, and a client that has `/addons` or `/addon_configs` mounted, or any folder of an install that didn't share all seven 1.2.x folders, may report a "stale file handle". Unmount the share (on the client) and mount it again to resolve.
 - **`authorized_ips` entries are now syntax checked.** An entry that isn't an IP address, subnet, hostname or host pattern, `@netgroup`, `auto` or `*` (for example a typo like `192.168.1.0/33`) stops the app from starting, with the entry named in the log, instead of producing a configuration that could silently match no one.

### Fixes
 - **Security fix.** Fixes a memory-safety bug in NFS-Ganesha's NFSv4.1 session handling that any host able to reach the NFS port could trigger, even one not in `authorized_ips`. Earlier versions of the app have the same bug, so updating is recommended.
 - **Legacy share names have been updated.** `addons` and `addon_configs` are now `local_apps` and `app_configs` respectively. Saved settings are updated automatically, and clients can still mount `/addons` and `/addon_configs`, but these paths are deprecated; you should switch to `/local_apps` and `/app_configs`. `/config` remains unchanged. Thanks to @andremmfaria for raising the folder mapping change in PR #2.
 - **Fixed "Remote I/O error" on Linux 6.19 and later clients.** These clients ask for directory delegations by default, and the old NFS-Ganesha refused in a way the client couldn't handle. Over NFS 4.1/4.2 this caused intermittent "Remote I/O error"s, for example on every second directory listing, or when checking the share right after writing to it. Thanks to @backcountrymountains for tracking down the cause (issue #10).
 - **Changes made on the Home Assistant side are visible immediately.** Configuration edits, new backups and files added by other apps now reach NFS clients straight away. Before, clients would see old content, miss new files and still list deleted ones for up to a minute.
 - **Improved logging.**
   - **Startup failure reason is no longer lost.** NFS-Ganesha now logs straight to the app log. The app exits with NFS-Ganesha's exit code when it stops, so crashes show as errors.
   - **Folders that can't be shared are logged.** If NFS-Ganesha can't share one of the selected folders (for example one on an unsupported filesystem), the log now says so (`[ERROR] /media is NOT being shared ...`) while the other folders keep working. Before, clients just got "No such file or directory".
   - **Crashes are logged with where they happened.** If NFS-Ganesha crashes, the log now includes a backtrace, and the last line names the signal (for example `Ganesha exited with code 139 (killed by SIGSEGV)`). The Documentation's Troubleshooting section says what to include in a report.
   - **Additional startup information logged.** The log now always starts with the app and NFS-Ganesha versions, so a pasted log shows exactly what is running.
 - **Stopping the app shuts NFS-Ganesha down cleanly**, including while it's still starting up, instead of it being force-killed after 10 seconds.

### New
 - **New `auto` option for `authorized_ips`.** Setting `authorized_ips` to `auto` sets it, each time the app starts, to the same subnet as Home Assistant itself (based on the Supervisor's network information or the host's routing table). It can also be combined with other entries. If it can't be determined within 60 seconds of starting, the app refuses to start.
 - **Watchdog support.** A health check is configured that makes an NFS call every 30 seconds, so with the Watchdog switch on, Home Assistant restarts the app if NFS stops responding.
 - **Optional `log_level` setting.** Configurable for troubleshooting (default `WARN`).
 - **Warning for overly broad `authorized_ips`.** A warning is logged at startup when `authorized_ips` is too broad (`*`, a host pattern, a subnet wider than `/16`, or more than one subnet). The Documentation's new "Security" section explains why: every allowed client should be trusted with all of Home Assistant's data, not just the shared folders.
 - **Shared folder pick list.** The shared folders are picked from a list instead of typed in, and the options have names and descriptions on the Configuration tab.
 - **A new icon and logo.** Thanks to @andremmfaria for designing them in PR #2.

### Under the hood
 - The app is now installed from prebuilt images (amd64 and aarch64) instead of being built on your device, so installs and updates are faster and you run exactly the build that passed the tests.
 - nfs-ganesha is built from Debian's own 9.14 source package with these upstream fixes backported:
   - [commit 6c076b4](https://github.com/nfs-ganesha/nfs-ganesha/commit/6c076b4ea9a963249987daa158808e33910e86e3), which fixes a buffer overflow and missing null-termination in `name2id()`. Without it, this version of nfs-ganesha breaks changing a file's group or owner over NFS (for example `chown` or `rsync -a`).
   - [commit 4357cec](https://github.com/nfs-ganesha/nfs-ganesha/commit/4357cecdd6c311110c4161171c36b661a4dc9614), which fixes a directory cache reference count error. Without it, this version of nfs-ganesha crashes when a client lists a folder while Home Assistant replaces files in it, as it does with its `.storage` files.
   - Six smaller fixes from nfs-ganesha 9.15 and 9.16 that harden it against malformed requests and fix two memory leaks: bounds checks on attributes sent by clients ([9f74a34](https://github.com/nfs-ganesha/nfs-ganesha/commit/9f74a34831), [fda79a3](https://github.com/nfs-ganesha/nfs-ganesha/commit/fda79a3de7)), a buffer check when encoding directory listings ([20de4be](https://github.com/nfs-ganesha/nfs-ganesha/commit/20de4beb39)), validation of delegation stateids on open ([1a6dd26](https://github.com/nfs-ganesha/nfs-ganesha/commit/1a6dd26401)), and two reference leaks in file locking ([a42eeef](https://github.com/nfs-ganesha/nfs-ganesha/commit/a42eeefa9c), [5a38655](https://github.com/nfs-ganesha/nfs-ganesha/commit/5a38655d34)).
   - Two use-after-free fixes in NFSv4.1 session handling, from nfs-ganesha 15.13: [5ec52b7](https://github.com/nfs-ganesha/nfs-ganesha/commit/5ec52b7723) stops a request that fails its reply size check from writing its reply into a session slot it no longer holds, which a client could time to write to freed memory, and [78fd44e](https://github.com/nfs-ganesha/nfs-ganesha/commit/78fd44e022) fixes a read of freed memory when logging at `DEBUG`. Session setup is open to any host that can reach the NFS port, including ones outside `authorized_ips`.
 - Fewer privileges: the app no longer needs SYS_ADMIN, and it now runs under its own AppArmor profile (previously AppArmor was disabled). The security rating improves from 2 to 4.
 - The app requests the SYS_RESOURCE capability so NFS-Ganesha can register as an IO flusher, which avoids stalls under memory pressure. It still starts without it.
 - Quieter startup: at `WARN` and below, the app hides the ~45 lines NFS-Ganesha prints about log-level changes at every start.

### Documentation
 - New "Security" section, and the defaults and `auto` are explained.
 - Windows: its built-in NFS client only supports NFSv3, so the docs now recommend the official Samba app (or a third-party NFSv4 client).
 - Support links now point to the Home Assistant Community thread (GitHub Discussions isn't enabled), plus small fixes (PR #8).

## [1.2.1] - 2026-09-30
 - Security fix - An empty `export_folders` list exported the container's root directory (`/`) read-write to authorized clients. The app now refuses to start and logs why when there are no folders to share, and empty folder names are ignored.
 - Security fix - Export folder names are now checked against the supported list (config, ssl, addons, addon_configs, backup, share, media); anything else is skipped with a warning.
 - An empty `authorized_ips` list produced an invalid configuration. The app now refuses to start with a clear message, and blank entries are ignored.
 - If none of the selected folders exist, the app now refuses to start instead of running with nothing shared.
 - Internal: configuration generation moved to `gen-config.sh`, with automated tests and CI. The generated configuration is unchanged for valid options, apart from the "Starting D-Bus..." log line now appearing after the "Exporting" lines.

## [1.2.0] - 2026-03-15
 - Removed NFSv3 support. The addon is now NFSv4-only. NFSv3 was non-functional due to a conflict with the rpcbind service already running on the HAOS host.

## [1.1.0] - 2026-03-13
 - Security fix - Previously all exports were published RW regardless of client IPs.  This has now been fixed to a default deny configuration.

## [1.0.1] - 2026-03-04
 - Fixed missing addon_configs export

## [1.0.0] - 2026-02-08
 - Initial Release

### Added
- Initial release
- NFSv3 and NFSv4 support
- IP-based access control
- Automatic export of HA directories
