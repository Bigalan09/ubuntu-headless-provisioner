# ubuntu-headless-provisioner

Builds reproducible Ubuntu Server autoinstall ISOs for zero-interaction provisioning of headless devices. The repository generates a bootable installer image through GitHub Actions that installs Ubuntu, configures SSH access, installs a predefined package set, enables Docker and Tailscale, and assigns a hostname automatically.

## Project overview

This repository automates the creation of custom Ubuntu Server autoinstall ISOs. Each ISO is configured to install Ubuntu without requiring a keyboard or monitor. When a device boots from the generated USB drive, the autoinstall process:

1. Begins installation automatically.
2. Configures the hostname supplied at build time.
3. Creates a default admin user with SSH key authentication.
4. Installs essential packages (Docker, Tailscale, Git, htop, and more).
5. Enables Docker, Tailscale, SSH, and unattended-upgrades services.
6. Reboots into the fully provisioned operating system.

The target Ubuntu version is **24.04 LTS** by default, but it can be changed easily via workflow inputs.

## How it works

```
┌──────────────────────────────────────────────────┐
│             GitHub Actions Workflow               │
│                                                   │
│  1. Download official Ubuntu Server live ISO       │
│  2. Extract ISO contents                          │
│  3. Render cloud-init templates (user-data,       │
│     meta-data) using envsubst                     │
│  4. Inject NoCloud datasource into the ISO        │
│  5. Patch GRUB and ISOLINUX bootloader configs    │
│     to enable autoinstall                         │
│  6. Rebuild ISO with xorriso                      │
│  7. Compute SHA256 checksum                       │
│  8. Upload artefact for download                  │
└──────────────────────────────────────────────────┘
```

The build script uses only standard Linux tools available through `apt`:

- `xorriso` – ISO remastering
- `p7zip-full` – ISO extraction
- `rsync` – file synchronisation
- `genisoimage` – ISO utilities
- `curl` – HTTP downloads
- `jq` – JSON processing
- `gettext-base` – `envsubst` for template rendering

## Repository structure

```
.
├── .github/
│   └── workflows/
│       └── build-autoinstall-iso.yml   # GitHub Actions workflow
├── scripts/
│   └── build-iso.sh                    # Main ISO build script
├── templates/
│   ├── user-data.tpl                   # Autoinstall cloud-init template
│   └── meta-data.tpl                   # NoCloud meta-data template
├── .gitignore
└── README.md
```

## Required GitHub secrets

Configure the following secrets in your repository settings under **Settings → Secrets and variables → Actions**.

| Secret | Required | Description |
|---|---|---|
| `SSH_PUBLIC_KEY` | Yes | SSH public key to install for the admin user (e.g. contents of `~/.ssh/id_ed25519.pub`). |
| `USER_PASSWORD_HASH` | Yes | Hashed password for the admin user. Generate with `mkpasswd -m sha-512`. |
| `TAILSCALE_AUTHKEY` | No | Tailscale authentication key for automatic enrolment. If omitted, Tailscale is installed but not enrolled. |

### Generating a password hash

```bash
# Install mkpasswd (part of the whois package on Debian/Ubuntu)
sudo apt-get install -y whois
mkpasswd -m sha-512
```

Copy the output and store it as the `USER_PASSWORD_HASH` secret.

## How to trigger a build

1. Navigate to **Actions** in the repository.
2. Select the **Build Ubuntu Autoinstall ISO** workflow.
3. Click **Run workflow**.
4. Fill in the inputs:

| Input | Default | Description |
|---|---|---|
| `hostname` | `node01` | Hostname for the target device. |
| `ubuntu_version` | `24.04.1` | Ubuntu Server version to use. |
| `iso_url` | *(empty)* | Optional custom ISO download URL. Leave empty to use the default release URL. |
| `username` | `admin` | Default admin username on the installed system. |
| `artifact_name` | `ubuntu-headless` | Base name for the output artefact. |

5. Click **Run workflow**.

### Building for multiple devices

Run the workflow multiple times with different `hostname` values to generate unique installer images for each device:

- `hostname: node01` → `ubuntu-headless-node01-24.04.iso`
- `hostname: node02` → `ubuntu-headless-node02-24.04.iso`
- `hostname: gateway` → `ubuntu-headless-gateway-24.04.iso`

## How to download the ISO artefact

1. Open the completed workflow run.
2. Scroll to the **Artefacts** section at the bottom of the run summary.
3. Download the ZIP archive (e.g. `ubuntu-headless-node01-24.04`).
4. Extract the ZIP to obtain the `.iso` and `.sha256` files.

## Writing the ISO to USB

### macOS

1. Identify the USB drive:

   ```bash
   diskutil list
   ```

2. Unmount the drive (replace `diskX` with the correct identifier):

   ```bash
   diskutil unmountDisk /dev/diskX
   ```

3. Write the ISO to the drive:

   ```bash
   sudo dd if=ubuntu-headless-node01-24.04.iso of=/dev/rdiskX bs=4m
   ```

   > **Note:** Use `/dev/rdiskX` (raw disk) for significantly faster writes.

4. Eject the drive:

   ```bash
   diskutil eject /dev/diskX
   ```

### Linux

```bash
sudo dd if=ubuntu-headless-node01-24.04.iso of=/dev/sdX bs=4M status=progress
sync
```

Replace `/dev/sdX` with the correct device path.

## Hostname configuration

The hostname is supplied as a workflow input and injected into two locations:

- **`autoinstall.identity.hostname`** in the `user-data` cloud-init configuration – sets the system hostname during installation.
- **`local-hostname`** in the `meta-data` NoCloud file – ensures the hostname is available during early boot.

This allows each workflow run to produce a uniquely named device image.

## Installed packages

The following packages are installed automatically during provisioning:

- `docker.io` – container runtime
- `docker-compose-plugin` – Docker Compose v2
- `tailscale` – mesh VPN
- `git` – version control
- `htop` – interactive process viewer
- `unattended-upgrades` – automatic security updates
- `python3` – Python runtime
- `python3-pip` – Python package manager
- `curl` – HTTP client
- `wget` – HTTP client
- `net-tools` – classic networking utilities

## Enabled services

- Docker (`docker.service`)
- Tailscale (`tailscaled.service`)
- SSH (`ssh.service`)
- Unattended upgrades (`unattended-upgrades.service`)

## Security considerations

- **No credentials are stored in the repository.** All sensitive values (SSH keys, password hashes, Tailscale keys) are read from GitHub Secrets at build time.
- The password hash uses SHA-512, which is the recommended algorithm for `/etc/shadow` entries.
- SSH key authentication is configured automatically, enabling password-less access.
- `unattended-upgrades` is enabled to ensure security patches are applied automatically.
- The autoinstall configuration is baked into the ISO. Anyone with access to the ISO can read the `user-data` file. Store generated ISOs securely and treat them as sensitive artefacts.
- If a `TAILSCALE_AUTHKEY` is provided, it is embedded in the ISO. Use single-use or short-lived keys where possible.
- Review and rotate secrets regularly.

## Autoinstall schema

The autoinstall configuration uses **schema version 1** and configures:

- `identity` – hostname, username, and password
- `ssh` – OpenSSH server with authorised keys
- `storage` – direct (whole-disk) layout
- `packages` – full package list
- `late-commands` – service enablement and provisioning stamp
- `user-data` – timezone and root account settings

A provisioning stamp file is written to `/etc/provisioned-by-github-actions` on the installed system to confirm that the device was set up by this workflow.
