<p align="center">
  <h1 align="center">uservin</h1>
  <p align="center"><strong>Ubuntu Server Initialization Tool</strong></p>
  <p align="center">Automate the boring parts of server setup — security hardening, user management, system optimization, and post-quantum SSH — in a single command.</p>
</p>

<p align="center">
  <a href="https://opensource.org/licenses/MIT"><img src="https://img.shields.io/badge/License-MIT-yellow.svg" alt="License: MIT"></a>
  <img src="https://img.shields.io/badge/bash-4.0%2B-blue.svg" alt="Bash 4.0+">
  <img src="https://img.shields.io/badge/platform-Ubuntu%2020.04%20%7C%2022.04%20%7C%2024.04%20%7C%2026.04-E95420.svg" alt="Platform">
  <img src="https://img.shields.io/badge/tests-156%20passing-brightgreen.svg" alt="Tests">
  <a href="https://github.com/aprakasa/uservin/actions"><img src="https://github.com/aprakasa/uservin/workflows/PR%20Checks/badge.svg" alt="CI"></a>
  <img src="https://img.shields.io/badge/post--quantum-sntrup761%20%7C%20ML--KEM%20optional-purple.svg" alt="Post-Quantum">
  <img src="https://img.shields.io/github/v/release/aprakasa/uservin?display_name=tag" alt="Release">
</p>

---

## Why uservin?

Setting up a new Ubuntu server involves the same repetitive steps: update packages, create users, harden SSH, configure the firewall, tune performance. **uservin** handles all of this with a single script — and puts post-quantum key exchange first in your SSH configuration, with optional ML-KEM.

## How It Works

Run it as root, answer the wizard (or pass `--config`), and uservin does the following:

1. **Check** — root access, Ubuntu version, network and disk space
2. **Configure** — read your answers from the wizard or the config file
3. **Update the system** — set DNS resolvers, upgrade packages, install essentials (OpenSSH is replaced only if you ask for ML-KEM)
4. **Set identity** — hostname and timezone
5. **Create your admin user** — with sudo access and your SSH key
6. **Secure the server** — UFW firewall, fail2ban, then SSH hardening
7. **Tune performance** — sysctl, BBR, and optionally swap and Zram
8. **Enable automatic security updates** — if requested
9. **Report** — connection details and next steps

If a critical step fails (steps 3–6, or sysctl tuning), uservin stops and restores the configuration files it changed. Swap, Zram and automatic updates only log a warning.

## Features

- **One-Liner Install** — Single command setup from GitHub Releases
- **Post-Quantum SSH** — sntrup761x25519 key exchange with Ubuntu's own OpenSSH (22.04+), plus ML-KEM on 26.04
- **Optional ML-KEM** — `enable_mlkem = true` installs OpenSSH 9.9p1 from a pre-built `.deb` or source
- **Interactive Wizard** — Step-by-step configuration with sensible defaults
- **Config File Support** — Non-interactive setup via INI config file
- **SSH Hardening** — Key-only auth, custom port, disabled root login, strengthened ciphers
- **UFW Firewall** — Configured with SSH port and sensible defaults ([resets existing rules](#safety-features))
- **fail2ban** — Intrusion prevention out of the box
- **Safety Features** — Dry-run mode, automatic backups, rollback on failure
- **Performance Tuning** — BBR congestion control, Zram, sysctl optimization
- **Auto-Detection** — Detects RAM and recommends swap/Zram settings
- **Background Execution** — Auto-backgrounds in interactive terminals so you can disconnect
- **Status Tracking** — Check progress anytime with `--status`
- **Comprehensive Logging** — All output saved to `/var/log/uservin/`

## Post-Quantum SSH

By default uservin keeps Ubuntu's OpenSSH, so security patches keep arriving through `apt`, and lists its post-quantum algorithms first:

| Ubuntu | Default post-quantum key exchange |
|--------|-----------------------------------|
| 26.04 | `mlkem768x25519-sha256` (ML-KEM, no extra setting needed) |
| 22.04, 24.04 | `sntrup761x25519-sha512@openssh.com` |
| 20.04 | none (uservin warns you) |

`sntrup761x25519` is a hybrid with X25519, but it is not a NIST standard.

### Optional ML-KEM (FIPS 203)

Set `enable_mlkem = true` under `[ssh]`, or answer yes in the wizard, to get `mlkem768x25519-sha256`. If your OpenSSH lacks it, uservin installs a newer one:

1. **apt** — if the system repository has OpenSSH 9.9+
2. **Pre-built `.deb`** — from [GitHub Releases](https://github.com/aprakasa/uservin/releases/tag/openssh-9.9p1-ubuntu24.04), used only if its SHA256 matches the one pinned in uservin (currently 24.04 amd64), extracted with `dpkg-deb -x`
3. **Source compile** — OpenSSH 9.9p1, SHA256 verified, built with `--prefix=/usr/local` and copied over the system binaries

**Trade-off:** a build from step 2 or 3 is **not patched by `apt`**, and a later package upgrade may overwrite it. You are responsible for keeping it up to date.

### Verifying PQ Key Exchange

After setup, connect with verbose output to confirm:

```bash
ssh -v -p <port> <user>@<host>
# Look for: kex: algorithm: sntrup761x25519-sha512@openssh.com
# (mlkem768x25519-sha256 with enable_mlkem = true)
```

## What Gets Configured

### System
- Hostname and timezone configuration
- Package updates (`apt update` / `upgrade` / `dist-upgrade`)
- Essential packages installation (curl, git, htop, ufw, fail2ban, etc.)
- Automatic security updates (unattended-upgrades)

### Security
- Optional OpenSSH 9.9p1 for ML-KEM (off by default)
- SSH hardening (custom port, disable root login, key-only auth, strong ciphers)
- UFW firewall with port configuration
- fail2ban intrusion prevention
- Post-quantum algorithms prepended in KexAlgorithms

### Users
- Non-root admin user creation
- SSH key authentication setup
- Sudo privileges

### Performance
- Linux kernel BBR congestion control
- Zram setup (compressed RAM swap)
- Traditional swap configuration
- Sysctl optimizations based on RAM

## Requirements

| Component | Minimum | Recommended |
|-----------|---------|-------------|
| OS | Ubuntu 20.04 LTS | Ubuntu 24.04 LTS |
| RAM | 512 MB | 1 GB+ |
| Disk | 10 GB | 20 GB+ |
| CPU | 1 core | 2+ cores |
| Access | Root | Root |
| Network | Internet | Internet |

The test suite runs on Ubuntu 20.04, 22.04, 24.04 and 26.04 containers with system commands stubbed.

## Quick Start

### One-Liner Install

```bash
wget -qO- https://github.com/aprakasa/uservin/releases/latest/download/uservin.sh | sudo bash
```

### With Config File

```bash
curl -LO https://github.com/aprakasa/uservin/releases/latest/download/uservin.sh
chmod +x uservin.sh

cp config.example.ini config.ini
$EDITOR config.ini

sudo ./uservin.sh --config config.ini
```

### Build from Source

```bash
git clone https://github.com/aprakasa/uservin.git
cd uservin
make build
sudo ./uservin.sh
```

## Usage

```bash
sudo ./uservin.sh                  # Interactive wizard
sudo ./uservin.sh --config c.ini   # Config file mode
sudo ./uservin.sh --dry-run        # Preview changes without applying them
sudo ./uservin.sh --verbose        # Detailed output
sudo ./uservin.sh --quiet          # Errors only
sudo ./uservin.sh --no-background  # Keep in foreground
./uservin.sh --status              # Check progress of a running instance
./uservin.sh --help                # Show help
```

## Configuration Reference

Create an INI file to run non-interactively. See [`config.example.ini`](config.example.ini) for a fully annotated example:

```ini
[system]
hostname = myserver
timezone = Asia/Jakarta

[user]
username = admin
ssh_key = ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAI... user@example.com

[ssh]
port = 22
enable_mlkem = false

[updates]
auto_updates = true

[performance]
enable_swap = false
enable_zram = true
```

## Background Execution

When run interactively with a config file, uservin auto-backgrounds itself so you can disconnect immediately (the interactive wizard always stays in the foreground):

```bash
sudo ./uservin.sh --config config.ini
# Output:
# uservin is now running in background.
# Log file: /var/log/uservin/uservin-20250401-143022-12345.log

# Check progress
tail -f /var/log/uservin/uservin-*.log
./uservin.sh --status
```

### Foreground Mode

For debugging or CI/CD, keep the script in the foreground:

```bash
sudo ./uservin.sh --no-background
```

### Running on a Remote Server

Since SSH configuration changes may disconnect your session:

```bash
nohup ./uservin.sh --config config.ini --no-background > /tmp/uservin-output.log 2>&1 &
```

## Safety Features

- **Pre-flight checks** — Ubuntu version, root access, disk space, internet connectivity
- **Automatic backups** — All modified files backed up to `/root/uservin-backups/`
- **Rollback** — Automatic rollback on critical failures; trap-based cleanup on interruption
- **Dry-run mode** — Preview all changes without applying them

> **Warning: existing firewall rules are removed.** uservin runs `ufw reset`, then allows only SSH (the new port and the ones SSH is currently using). Rules for web servers, databases or VPNs are lost and those services become unreachable until you add them again. Save them first with `sudo ufw show added`, then re-add what you need, for example `sudo ufw allow 443/tcp`. Copies of the previous rule files are kept in `/root/uservin-backups/`.

## Project Structure

```
uservin/
├── uservin.sh              # Bundled single-file script (generated by make build)
├── lib/                    # Modular library files
│   ├── utils.sh            # Logging, validation, helpers
│   ├── safety.sh           # Backup, rollback, preflight checks
│   ├── wizard.sh           # Interactive wizard, config file parsing
│   ├── system.sh           # System updates, OpenSSH upgrade/compile
│   ├── security.sh         # SSH hardening, UFW, fail2ban
│   ├── user.sh             # User creation, SSH keys
│   ├── performance.sh      # BBR, Zram, swap
│   ├── background.sh       # Auto-background execution
│   └── report.sh           # Setup orchestration, completion report
├── tests/                  # Test suite (156 tests)
├── .github/workflows/      # CI/CD
│   ├── build-openssh.yml   # Build pre-compiled OpenSSH .deb
│   ├── pr-checks.yml       # PR validation
│   ├── auto-build.yml      # Auto-rebuild uservin.sh
│   ├── release.yml         # Release automation
│   └── scheduled.yml       # Weekly tests
├── build.sh                # Build script
├── Makefile                # Build automation
├── config.example.ini      # Example configuration
└── VERSION                 # Version (single source of truth)
```

## Development

```bash
make build    # Bundle lib/ files into uservin.sh
make test     # Run 156 tests
make lint     # Run shellcheck
make clean    # Remove generated files
```

### Contributing

1. Fork the repository
2. Create a feature branch: `git checkout -b feature/my-feature`
3. Edit files in `lib/` (not `uservin.sh` — it is auto-generated)
4. Run `make build && make test`
5. Commit with [conventional commits](https://www.conventionalcommits.org/)
6. Push and submit a PR

## Troubleshooting

### Lost SSH Connection

Wait 2–3 minutes, then reconnect with your configured port:

```bash
ssh -p <port> <username>@<hostname>
```

### Check Logs

```bash
sudo tail -f /var/log/uservin/uservin-*.log
./uservin.sh --status
```

### OpenSSH Compile Failed

The script tries pre-built binaries first. If source compile also fails:

- Check `/tmp/openssh-build/` for build logs
- Ensure `build-essential` and `libssl-dev` are available
- Run `apt-get install -f -y` to fix broken dependencies

## License

[MIT](LICENSE)
