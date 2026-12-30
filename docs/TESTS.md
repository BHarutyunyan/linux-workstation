# Test results

Machine under test: **Lenovo Legion Y520** (i5-7300HQ, 8 GB, GTX 1050), Ubuntu 26.04.1 LTS,
GNOME Shell 50.1, installed in October 2026 with no setup of my own; dual-boot with Windows.
Scanner: **ThinkPad E16**, same home network. Date: 2026-11-07.

| # | Test | How | Result |
|---|---|---|---|
| 1 | Full install with one command | `wget … main.tar.gz \| tar xz && ~/linux-workstation-main/install.sh` | **PASS** – all 10 steps, no errors, about 12 minutes |
| 2 | Safe to run again | Same command a second time | **PASS** – files `ok`, n8n container and model reused, ufw skipped existing rules, no apps reinstalled |
| 3 | Only SSH is reachable from the network | Script self-check | **PASS** – `only 22/tcp listens outside localhost` |
| 4 | Outside view | `sudo nmap -p- 192.168.15.73` from the E16 | **PASS** – only `22/tcp open ssh` ([screenshot](nmap.png)) |
| 5 | SSH accepts my key | `ssh anmahana@192.168.15.73` from the E16 | **PASS** – logged in, no password asked |
| 6 | SSH refuses passwords | `ssh -o PubkeyAuthentication=no anmahana@192.168.15.73` | **PASS** – `Permission denied (publickey)` ([screenshot](ssh-password-denied.png)) |
| 7 | n8n only on localhost | `docker port n8n`, `curl 127.0.0.1:5678` | **PASS** – `127.0.0.1:5678`, HTTP 200 |
| 8 | Ollama only on localhost | `ss -tln`, `curl 127.0.0.1:11434/api/version` | **PASS** – `127.0.0.1:11434`, version 0.40.15, `qwen2.5:1.5b` loaded |
| 9 | Desktop matches my main laptop | Log out and in | **PASS** – 7 extensions on, 3 keyboard layouts, theme, keys |
| 10 | Dual-boot switch both ways | "Windows" icon in Ubuntu, "To Ubuntu" on the Windows desktop | **PASS** on both laptops |
| 11 | Code quality | `shellcheck install.sh dualboot/to-windows` | **PASS** – 0 warnings |
| 12 | Daily updates are scheduled | `systemctl list-timers daily-upgrade.timer --no-pager`; compared `/etc/systemd/system/daily-upgrade.{service,timer}` with the text in `install.sh` | **PASS** – timer enabled, next run `00:00` (E16 and Legion); the two unit files on the Legion are byte-identical to what the script writes, so step 10 has nothing to change. Not yet run end to end through `install.sh` |

## Self-check output (test 1, end of the run)

```text
==> 10. Self-check
--- TCP ports open to the network (expect only 22):
    PASS  only 22/tcp listens outside localhost
--- All listening ports (TCP):
tcp   LISTEN 0  4096   127.0.0.54:53      0.0.0.0:*
tcp   LISTEN 0  4096    127.0.0.1:5678    0.0.0.0:*      <- n8n
tcp   LISTEN 0  4096 127.0.0.53%lo:53     0.0.0.0:*
tcp   LISTEN 0  4096    127.0.0.1:32867   0.0.0.0:*
tcp   LISTEN 0  4096    127.0.0.1:631     0.0.0.0:*      <- printing
tcp   LISTEN 0  4096    127.0.0.1:11434   0.0.0.0:*      <- Ollama
tcp   LISTEN 0  4096      0.0.0.0:22      0.0.0.0:*      <- SSH, the only open door
tcp   LISTEN 0  4096        [::1]:631        [::]:*
tcp   LISTEN 0  4096         [::]:22         [::]:*
--- Firewall:
Status: active
Default: deny (incoming), allow (outgoing), deny (routed)
22/tcp                     ALLOW IN    Anywhere
22/tcp (v6)                ALLOW IN    Anywhere (v6)
--- SSH settings in force:
permitrootlogin no
pubkeyauthentication yes
passwordauthentication no
kbdinteractiveauthentication no
--- n8n:
5678/tcp -> 127.0.0.1:5678
    http://127.0.0.1:5678 -> HTTP 200
--- Ollama:
    version 0.40.15
NAME            ID              SIZE      MODIFIED
qwen2.5:1.5b    65ec06548149    986 MB    2 minutes ago
```

## Problems found while testing, and fixes

| Problem | Cause | Fix |
|---|---|---|
| Wallpaper kept going back to an old picture | The app **Variety** (wallpaper changer, in autostart) reset it at login | Removed Variety; the script's setting was correct |
| Script was run by mistake on the main laptop | Same command works on any Ubuntu | Script now asks `Set up THIS machine, "<hostname>"? Type yes` first. Rolled back in minutes: originals were kept as `.bak` |
| "To Ubuntu" did nothing on Windows | 1) `bcdedit` labels are translated on Russian Windows; 2) a normal user may not start a SYSTEM task | 1) find the entry by the word `ubuntu` and its `{GUID}`; 2) allow read+execute on that one task (`(A;;GRGX;;;AU)`) |
| Old "Windows" icon ran a file from my home folder as root | `pkexec /home/…/to-windows.sh`: anything running as me could edit it | Script is now root-owned in `/usr/local/sbin` |
| Claude app: "Hardware acceleration disabled" | Intel + NVIDIA laptop after a graphics stack update, before reboot | Reboot; not caused by the script |
| Russian phonetic layout: `ю` and `ч` were on the wrong keys for me | Stock `ru(phonetic)` puts `ю` on the `` ` `` key and `ч` on `=` | Script swaps the two keys with `sed`, only inside the `phonetic` section of `/usr/share/X11/xkb/symbols/ru`; keeps `ru.bak-<date>`; skips if already done. An `xkb-data` update undoes it: run the script again |
| Soft Brightness Plus stopped working after the script ran | Script sets the whole `enabled-extensions` list, so extensions not in it were switched off | Added `soft-brightness-plus@joelkitching.com` to the list |
| Soft Brightness was listed as on but did not work after the run of 30 December | The settings were loaded with the short saved list first and the full list was put back a moment later; GNOME switched the extension off in between | `load_gnome_settings` merges the lists before one single load. Repeated on the Legion: all extensions stayed active |
| The cursor no longer disappeared on the Legion (30 December) | Below 100% Soft Brightness hides the real cursor and draws its own copy; Hide Cursor can only hide the real one | `clone-mouse=false` in `gnome/settings.ini`: no copy, the screen still dims; `tests/keep-extensions.sh` checks it |
| Dock flickered over maximized apps (Deezer, Firefox) when the top bar was hidden | GNOME "unredirect": a window covering the whole screen skips the compositor, and the dock kept switching this on and off. Found by turning extensions off one by one: Hide Top Bar was the trigger | My dock extension calls `global.compositor.disable_unredirect()` on enable and `enable_unredirect()` on disable |

## Honest limits

- Tested on a machine with a recent, unconfigured Ubuntu, not on a freshly wiped disk.
- UDP services such as device discovery (5353, 3702) still listen, but ufw blocks all incoming
  traffic except 22/tcp.
- Desktop apps are downloaded from their vendors at install time; their versions are not pinned.

## Re-check, December 2026

The table above is the run of 7–8 November 2026 (tested commit `37a2fe1`, test 12 added the next
day). It stays as it was. What changed on the machines and in the script since then:

| Tests | State on 13–14 December 2026 |
|---|---|
| 3, 4 (only SSH reachable) | No longer true as written: Deskflow (24800) and GSConnect (1714–1764) were opened by hand on 15 November, to any network. The script now limits them to the home subnet |
| 7, 8 (n8n and Ollama on localhost) | No longer true for the Legion: both were removed from it on 13 December (faulty GPU, small disk). They are now part of the main machine's role |
| 1, 2, 9 (full run of the script) | Repeated on the Legion on 14 December, see below |
| 11 (ShellCheck) | Repeated on 14 December on `install.sh`, `apps.sh`, `dualboot/to-windows`: 0 warnings |

The main machine's role has not been run end to end: it holds real data. Checked on it on 14 December, one part at a time:

| Test | How | Result |
|---|---|---|
| 8 on the main machine | Step 7 of `install.sh` run alone (the function itself, not a copy) | **PASS** – Ollama 0.40.22, `127.0.0.1:11434` only, `qwen2.5:1.5b` answers, no CUDA files, `/usr/lib/ollama` 77 MB |
| 7 on the main machine | `ss -tln` (the n8n container from November, not created by the new script) | **PASS** – `127.0.0.1:5678` only |

### Test machine (Legion), 14 December 2026, commit `1544476`

A repeat run on an already set up machine, not a fresh install.

| Test | How | Result |
|---|---|---|
| Full run | `./install.sh` at the Legion | First run stopped at step 8: one app (`grub-customizer`) comes from a source this machine does not have. Fixed in `apps.sh`; second run finished with `Done` |
| Firewall | `ufw status`, from the script's self-check | **PASS** – deny incoming; 22 from anywhere; 1714–1764 and 24800 from the home subnet only |
| Open ports | `nmap -Pn -p-` from the main laptop, on the home network | 22, 1716 (GSConnect), 24800 (Deskflow), as expected. The scan is from inside the subnet, so the home-only limit is shown by the firewall rules, not by the scan |
| SSH password | Login with the key turned off | **PASS** – `Permission denied (publickey)`; key login works |

## Tailscale only, 30 December 2026

Every network now counts as untrusted, home included. Tailscale was installed on both laptops,
GSConnect was moved to it and Deskflow was removed. This was done by a separate script; `install.sh`
was changed afterwards to give the same result and was run end to end on the Legion the same day.

| Test | How | Result |
|---|---|---|
| Old ports from the home network | TCP connection to 1716 and 24800 on the home address, from each laptop to the other | **PASS** – no answer, both directions |
| GSConnect through Tailscale | TCP connection to 1716 on the Tailscale address, both directions; `ss -tnp` | **PASS** – open, and the live connection uses it |
| Firewall rules | `ufw status verbose` on both | **PASS** – 1714–1764 only `on tailscale0`; 22 on the Legion only `on tailscale0`; 24800 has no rule |
| SSH on the Legion | TCP connection to 22 on the home address and on the Tailscale address; key login | **PASS** – home address: no answer; Tailscale: login works |
| `install.sh` firewall step | `tests/tailscale-ports.sh` (the real functions with a fake `sudo`) | **PASS** |
| Full run of `install.sh` on the Legion | Role `test`, on the already set up machine | **PASS** – reached Done; one extension went off, fixed afterwards (see "Problems found while testing") |
| All 65,535 TCP ports of the Legion after that run | `nmap -Pn -p-` from the main laptop | **PASS** – home address: no port answers; Tailscale address: 22, 1716 and one port of Tailscale itself |

Tailscale puts its own rule in front of ufw, so ufw does not filter traffic between my own devices:
anything that listens on all addresses can be reached from them.

## Main machine (E16), full run, 30 December 2026, commit `63617c3`

The first end-to-end run of the `main` role, on a laptop that was already set up by hand. It took about
a minute and ended with `Done`; both self-checks said `PASS`, n8n answered HTTP 200, and the login step
said `ok` because the change was already there. The dock and the extensions stayed as they were.

Found: two GNOME values went back to the shared ones (sleep on mains power, how hard to press for the top
bar). They now live in `gnome/settings-main.ini`; `tests/role-settings.sh` fails if the main machine loses them.
A second full run the same day (`fdc0cde`) kept both values.
