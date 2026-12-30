# linux-workstation

One Bash script that turns a fresh **Ubuntu 26.04 LTS** desktop into my workstation,
the same as my main laptop, and safe on a home network.
Part of my TUMO Labs Guided Self-Learning, cybersecurity track, cycle 1 (KPI 1).

**Test results:** [docs/TESTS.md](docs/TESTS.md) – 12 tests, all passed on 7–8 November 2026.
The script has changed since; what is re-checked and what is not is at the end of that file.

## Proof

Tested on my second laptop (Lenovo Legion, training machine), scanned from my main one.
Full log, including what went wrong and how it was fixed: [docs/TESTS.md](docs/TESTS.md).

**Since 30 December 2026** SSH and GSConnect answer only through Tailscale and Deskflow is gone. From
the home network, connections to ports 22, 1716 and 24800 get no answer
([test log](docs/TESTS.md#tailscale-only-30-december-2026)). The scans below are older and kept as history.

**What the network saw on [14 December 2026](docs/scan-2026-12-14.txt)**:

```text
$ nmap -Pn -p- -T4 192.168.15.9
Not shown: 65482 filtered tcp ports (no-response), 50 closed tcp ports (conn-refused)
PORT      STATE SERVICE
22/tcp    open  ssh        <- keys only
1716/tcp  open  xmsg       <- GSConnect (phone link)
24800/tcp open  unknown    <- Deskflow (one mouse for two laptops)

$ ssh -o PubkeyAuthentication=no -o BatchMode=yes -o ConnectTimeout=5 anmahana@192.168.15.9 true
anmahana@192.168.15.9: Permission denied (publickey).
```

"Filtered" means the firewall did not answer at all. The 50 "closed" ports are the rest of the
GSConnect range (1714–1764): allowed by the firewall, but nothing listens on them.

**Password login is refused** (7 November):

![SSH login with a key works; without a key: Permission denied (publickey)](docs/ssh-password-denied.png)

**The first scan** (7 November), when SSH was the only open port. Ports 1716 and 24800 were
opened later, on purpose, for GSConnect and Deskflow:

![nmap on 7 November 2026: only 22/tcp open](docs/nmap.png)

**What this does not prove**

- The 14 December run of the script was a repeat on an already set up machine, not a clean install.
- The run of 30 December was on the same machine, so it was a repeat too. `DRY_RUN` was not used in it.
- The scan was made from inside the home network, so it cannot show that 1714–1764 and 24800 are
  closed to other networks. That limit comes from the firewall rules (see the self-check in the test log).
- The main laptop's role ran end to end on 30 December, but on a laptop that already had everything, not on a clean one.
- The firewall step was tested on its own with a fake `sudo`. The step that installs Tailscale has not been run from this script
  on a real machine (both laptops got Tailscale from a separate script), only with a fake `sudo`.

**Backups** are the second half of this work: [laptopguard](https://github.com/BHarutyunyan/laptopguard#proof), with restore screenshots.

## Run it

On the machine you want to set up, as your normal user (not root):

```bash
cd ~ && wget -qO- https://github.com/BHarutyunyan/linux-workstation/archive/main.tar.gz | tar xz && ~/linux-workstation-main/install.sh
```

- `wget` and `tar` come with Ubuntu; `git` and `curl` do not, so the script installs them first.
- It first asks `Set up THIS machine, "<hostname>", as "<role>"? Type yes`, so it cannot run on the wrong laptop by accident.
- Each machine has a role, taken from the hostname or from `ROLE=`. On an unknown hostname the script asks `main or test?` and stops on any other answer.

| Role | Machine | Gets |
|---|---|---|
| `main` | ThinkPad E16, real data | n8n and Ollama on `127.0.0.1`, cloudflared, OpenVPN; no SSH server |
| `test` | Lenovo Legion, training | SSH with keys only, Wi-Fi power saving off, a guard against Bluetooth crackling, no driver for its faulty NVIDIA card |

- It asks for the sudo password once.
- It is **safe to run again**: every step checks before it changes anything.

## What it does

| Step | What | Security point |
|---|---|---|
| 1 | System update, basic tools | Updates first |
| 2 | My `bashrc`, `.bash_aliases`, Vim, git | Linked from this repo; old files kept as `.bak-<date>`, never deleted |
| 3 | Tailscale, ufw firewall | Every network counts as untrusted, home included. Deny all incoming; GSConnect (1714–1764) and SSH (22, if installed) only on the `tailscale0` interface. Tailscale's signing key is checked against a saved checksum |
| 4 | SSH (`test`) | Keys from `github.com/BHarutyunyan.keys`; passwords and root login off; `sshd -t` checks the config before restart; if no key is found, passwords stay on (no lockout) |
| 5 | Docker | I am not in the `docker` group: membership equals root |
| 6 | n8n in Docker (`main`) | Published on `127.0.0.1:5678` only. Docker writes its own firewall rules and bypasses ufw, so the address is what keeps it private |
| 7 | Ollama + `qwen2.5:1.5b` (`main`) | `OLLAMA_HOST=127.0.0.1:11434`; manual install without the CUDA libraries, runs on the CPU |
| 8 | Apps | Brave, Claude, ChatGPT, Discord, Zoom from the vendors' own downloads; the rest from `apps.txt` through `apps.sh` |
| 9 | GNOME + dual-boot | My keys, layouts (us, ru, am), theme, extensions (GSConnect, Caffeine and Soft Brightness too); a dock that is already set stays; the main laptop keeps its own sleep time and top bar; with a fingerprint reader the login screen asks for the password at once; a "Windows" icon if Windows is installed |
| 10 | Daily updates | A systemd timer runs `apt upgrade` and `flatpak update` at the first start of each day (no password, no new packages removed, waits if apt is busy, retries without network) |
| 11 | Self-check | Checks listening ports and firewall rules against the role and prints `CHECK` for anything unexpected; at the very end it names every GNOME extension that is switched on but does not run |

Ubuntu sets the battery charge limit itself, so the script no longer does.

On the main machine n8n listens on `127.0.0.1`, and I publish it on purpose through a Cloudflare
Tunnel behind Cloudflare Access. The tunnel is set up by hand and is not part of this script.

After it finishes: log out and in (extensions), `sudo tailscale up` (sign in), then `gh auth login` and `gh auth setup-git`.

## Same apps and dock on both laptops

`apps.txt` is one list (`apt`, `snap` or `flatpak` lines); the dock order is `favorite-apps`
in `gnome/settings.ini`. `apps.sh` never removes anything.

```bash
./apps.sh save     # laptop I changed: pick new apps for the list, save the dock, commit, push
./apps.sh          # other laptop: git pull, install what is missing, same dock order
```

A line in `apps.txt` can end with `host=<part of hostname>` to keep an app on one machine only.
Sign-ins inside apps are never synced: they stay on each machine.

## Dual-boot switch

| From | Click | What happens |
|---|---|---|
| Ubuntu | **Windows** icon in the dock | `pkexec /usr/local/sbin/to-windows` sets UEFI `BootNext` to Windows Boot Manager and reboots |
| Windows | **To Ubuntu** on the desktop | A SYSTEM task runs `bcdedit /set {fwbootmgr} bootsequence {ubuntu}` and reboots |

Both switch **once**; the default boot entry does not change.
Windows side, once, in PowerShell as administrator: [windows/to-ubuntu-setup.ps1](windows/to-ubuntu-setup.ps1).

Security rule used on both sides: a script that runs as root or SYSTEM lives where only an
administrator can write (`/usr/local/sbin`, `C:\Program Files`), never in a user's folder.

## Files

```text
install.sh                     the one command
apps.sh, apps.txt              extra apps: one list for all my machines
dotfiles/                      bashrc, .bash_aliases, .vimrc, .vim/
gnome/settings.ini             chosen GNOME settings (not a whole dconf dump)
gnome/settings-main.ini        the few values only the main laptop has
gnome/extensions/              my own GNOME extension
dualboot/                      to-windows script and its icon
linkup/                        the "Link Up" icon: shared clipboard on
legion/                        Bluetooth guard and driver blacklist, only for the Legion
camera/                        built-in camera settings, put back at boot, replug and wake-up
windows/to-ubuntu-setup.ps1    Windows side of the switch
docs/TESTS.md                  test results and screenshots
```

## Options

`ASSUME_YES=1` (no question), `ROLE=main|test`, `ENABLE_SSH=1|0`, `LAN_SUBNET=192.168.15.0/24`,
`SKIP_APPS=1`, `SKIP_DESKTOP=1`, `OLLAMA_MODEL=name`, `GITHUB_USER=name`, `GIT_EMAIL=address`,
`DRY_RUN=1` (show the system-update plan, change nothing, stop before the other steps).

Only one copy of the script runs at a time; a second one refuses to start while the first
is still going. Before the big system update it checks there is enough free space, and at
the end it says if a reboot is recommended. These three ideas, and the test for the
free-space check, follow the structure of a system-maintenance script a teammate (Gevorg
Hovhannisyan) wrote for a different machine; the code here is my own.

## No secrets here

No passwords, tokens or private keys are in this repository. SSH trusts only the public keys
GitHub already shows for my account. Sign-ins (GitHub, apps) are done by hand after the install.
