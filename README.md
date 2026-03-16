# ubuntu-headless-provisioner

Builds reproducible Ubuntu Server images for zero-interaction provisioning of headless devices. The repository generates bootable installer images through GitHub Actions that install Ubuntu, configure SSH access, install a predefined package set, enable Docker and Tailscale, and optionally provision a Kubernetes cluster via K3s and register nodes with Rancher Elemental.

Two workflows are provided:

- **Build Ubuntu Autoinstall ISO** – for x86-64 devices (ZimaBlade, ZimaBoard, standard servers)
- **Build Raspberry Pi Image** – for ARM64 Raspberry Pi devices

## Project overview

Each image is configured to install Ubuntu without requiring a keyboard or monitor. When a device boots from the generated USB drive or SD card, the provisioning process:

1. Begins installation automatically (x86) or configures the system on first boot (Raspberry Pi).
2. Configures the hostname supplied at build time.
3. Creates a default admin user with SSH key authentication.
4. Installs essential packages (Docker, Tailscale, Git, htop, and more).
5. Enables Docker, Tailscale, SSH, and unattended-upgrades services.
6. Optionally installs K3s and joins a Kubernetes cluster.
7. Optionally registers the node with Rancher Elemental for managed OS lifecycle.
8. Reboots into the fully provisioned operating system.

The target Ubuntu version is **24.04 LTS** by default, but it can be changed via workflow inputs.

## How it works

```
┌──────────────────────────────────────────────────┐
│             GitHub Actions Workflow               │
│                                                   │
│  x86 ISO workflow:                                │
│  1. Download official Ubuntu Server live ISO      │
│  2. Extract ISO contents                          │
│  3. Render cloud-init templates (user-data,       │
│     meta-data) using envsubst                     │
│  4. Inject NoCloud datasource into the ISO        │
│  5. Patch GRUB and ISOLINUX bootloader configs    │
│     to enable autoinstall                         │
│  6. Rebuild ISO with xorriso                      │
│  7. Compute SHA256 checksum                       │
│  8. Upload artefact for download                  │
│                                                   │
│  Raspberry Pi workflow:                           │
│  1. Download Ubuntu Server ARM64 Raspberry Pi     │
│     pre-installed image (.img.xz)                 │
│  2. Decompress image                              │
│  3. Render cloud-init templates using envsubst    │
│  4. Mount system-boot partition (FAT32)           │
│  5. Inject user-data and meta-data                │
│  6. Unmount and compute SHA256 checksum           │
│  7. Upload artefact for download                  │
└──────────────────────────────────────────────────┘
```

## Device guide

| Device | Architecture | Workflow to use |
|---|---|---|
| Raspberry Pi 4 / 5 | ARM64 | Build Raspberry Pi Image |
| Raspberry Pi 3 | ARM64 | Build Raspberry Pi Image |
| ZimaBlade 7700 | x86-64 | Build Ubuntu Autoinstall ISO |
| ZimaBoard 832 / 216 | x86-64 | Build Ubuntu Autoinstall ISO |
| Generic server / VM | x86-64 | Build Ubuntu Autoinstall ISO |

## Repository structure

```
.
├── .github/
│   └── workflows/
│       ├── build-autoinstall-iso.yml   # x86-64 GitHub Actions workflow
│       └── build-rpi-image.yml         # Raspberry Pi ARM64 workflow
├── scripts/
│   ├── build-iso.sh                    # x86-64 ISO build script
│   └── build-rpi-image.sh              # Raspberry Pi image build script
├── templates/
│   ├── user-data.tpl                   # x86-64 autoinstall cloud-init template
│   ├── user-data-rpi.tpl               # Raspberry Pi cloud-config template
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
| `K3S_TOKEN` | No | K3s cluster token. Required for Kubernetes deployments. Use the same value for all nodes in a cluster. Generate with `openssl rand -hex 32`. |
| `RANCHER_REGISTRATION_URL` | No | Rancher Elemental MachineRegistration URL. Enables automatic node registration with Rancher. |

### Generating a password hash

```bash
# Install mkpasswd (part of the whois package on Debian/Ubuntu)
sudo apt-get install -y whois
mkpasswd -m sha-512
```

Copy the output and store it as the `USER_PASSWORD_HASH` secret.

## How to trigger a build

### x86-64 devices (ZimaBlade, ZimaBoard, servers)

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
| `kubernetes_role` | `none` | Kubernetes role: `none`, `server`, or `agent`. |
| `k3s_server_url` | *(empty)* | K3s server URL for agent nodes (e.g. `https://192.168.1.10:6443`). Required when `kubernetes_role` is `agent`. |

### Raspberry Pi (ARM64)

1. Navigate to **Actions** in the repository.
2. Select the **Build Raspberry Pi Image** workflow.
3. Click **Run workflow**.
4. Fill in the inputs:

| Input | Default | Description |
|---|---|---|
| `hostname` | `rpi01` | Hostname for the target device. |
| `ubuntu_version` | `24.04.1` | Ubuntu Server version for Raspberry Pi. |
| `username` | `admin` | Default admin username on the installed system. |
| `artifact_name` | `ubuntu-rpi` | Base name for the output artefact. |
| `kubernetes_role` | `none` | Kubernetes role: `none`, `server`, or `agent`. |
| `k3s_server_url` | *(empty)* | K3s server URL for agent nodes. Required when `kubernetes_role` is `agent`. |

### Building for multiple devices

Run the workflow multiple times with different `hostname` values to generate unique images for each device:

- `hostname: node01` → K3s server
- `hostname: node02`, `hostname: node03` → K3s agents pointing at `node01`

## How to download the artefact

1. Open the completed workflow run.
2. Scroll to the **Artefacts** section at the bottom of the run summary.
3. Download the ZIP archive (e.g. `ubuntu-headless-node01-24.04`).
4. Extract the ZIP to obtain the `.iso` (or `.img`) and `.sha256` files.

## Writing to storage media

### x86-64 ISO → USB drive

**macOS**

```bash
# Identify the USB drive
diskutil list

# Unmount (replace diskX with the correct identifier)
diskutil unmountDisk /dev/diskX

# Write the ISO
sudo dd if=ubuntu-headless-node01-24.04.iso of=/dev/rdiskX bs=4m

# Eject
diskutil eject /dev/diskX
```

> **Note:** Use `/dev/rdiskX` (raw disk) for significantly faster writes.

**Linux**

```bash
sudo dd if=ubuntu-headless-node01-24.04.iso of=/dev/sdX bs=4M status=progress
sync
```

Replace `/dev/sdX` with the correct device path.

### Raspberry Pi image → SD card

**Using Raspberry Pi Imager (recommended)**

1. Open [Raspberry Pi Imager](https://www.raspberrypi.com/software/).
2. Click **Choose OS** → **Use custom** and select the `.img` file.
3. Click **Choose Storage** and select your SD card.
4. Click **Write**.

**Linux (dd)**

```bash
sudo dd if=ubuntu-rpi-rpi01-24.04.img of=/dev/sdX bs=4M status=progress
sync
```

Replace `/dev/sdX` with the SD card device path.

## Kubernetes with K3s

[K3s](https://k3s.io/) is a lightweight, certified Kubernetes distribution ideal for edge devices including Raspberry Pi, ZimaBlade, and ZimaBoard.

### Cluster setup

A typical cluster consists of one server (control plane) and one or more agents (worker nodes).

**Step 1 – Choose a cluster token**

Generate a strong random token and store it as the `K3S_TOKEN` GitHub secret:

```bash
openssl rand -hex 32
```

This same token is used for all nodes in the cluster. By pre-setting the token you can build all node images in a single GitHub Actions run.

**Step 2 – Build the server image**

- Set `kubernetes_role` to `server`.
- Note the IP address that the server will use (e.g. `192.168.1.10`). This can be a static IP configured via your router's DHCP reservation.

**Step 3 – Build agent images**

For each agent node:
- Set `kubernetes_role` to `agent`.
- Set `k3s_server_url` to `https://192.168.1.10:6443` (replace with the server's IP).

**Step 4 – Provision devices**

Flash each image, boot each device. After first boot:
- The server node starts the K3s control plane automatically.
- Each agent node contacts the server and joins the cluster.

**Verifying the cluster**

SSH into the server node and run:

```bash
sudo k3s kubectl get nodes
```

All nodes should appear with status `Ready`.

### Mixing architectures

You can mix x86-64 nodes (ZimaBlade, ZimaBoard) and ARM64 nodes (Raspberry Pi) in the same K3s cluster. Build the appropriate image for each device type and use the same `K3S_TOKEN` and `k3s_server_url`.

## Rancher Elemental

[Rancher Elemental](https://elemental.docs.rancher.com) provides a Kubernetes-native OS lifecycle management platform. This provisioner can register nodes with Rancher Elemental so that OS updates and node provisioning are managed centrally through Rancher Manager.

### Prerequisites

- A running [Rancher Manager](https://www.rancher.com/) instance.
- The [Elemental Operator](https://elemental.docs.rancher.com/operator-install) installed in Rancher.
- A `MachineRegistration` resource created in Rancher for your cluster.

### How it works

1. Create a `MachineRegistration` in Rancher Manager to obtain a registration URL.
2. Store the URL as the `RANCHER_REGISTRATION_URL` GitHub secret.
3. Build node images with `RANCHER_REGISTRATION_URL` set.
4. On first boot, the `elemental-register` service downloads the registration agent, connects to Rancher, and registers the node as a `MachineInventory` entry.
5. From Rancher, select the registered nodes and provision them into a Kubernetes cluster.

The registration runs only once per node (guarded by `/etc/rancher/elemental/.registered`).

> **Note:** The `elemental-register` service is always written to disk but only activates when `RANCHER_REGISTRATION_URL` is set. If you do not configure Rancher Elemental, the service file has no effect.

### Combining K3s with Rancher Elemental

You can use K3s for immediate Kubernetes provisioning and Rancher Elemental for ongoing OS lifecycle management. Set both `kubernetes_role` and `RANCHER_REGISTRATION_URL` to enable both.

## Hostname configuration

The hostname is supplied as a workflow input and injected into two locations:

- **`autoinstall.identity.hostname`** (x86) or **`hostname:`** (Raspberry Pi) in the `user-data` cloud-init configuration – sets the system hostname during installation.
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

K3s (if enabled) is installed separately by the [official K3s installer](https://get.k3s.io).

## Enabled services

- Docker (`docker.service`)
- Tailscale (`tailscaled.service`)
- SSH (`ssh.service`)
- Unattended upgrades (`unattended-upgrades.service`)
- K3s or K3s agent (`k3s.service` / `k3s-agent.service`) – when `kubernetes_role` is set
- Rancher Elemental registration (`elemental-register.service`) – when `RANCHER_REGISTRATION_URL` is set

## Security considerations

- **No credentials are stored in the repository.** All sensitive values (SSH keys, password hashes, Tailscale keys, K3s tokens, Rancher URLs) are read from GitHub Secrets at build time.
- The password hash uses SHA-512, which is the recommended algorithm for `/etc/shadow` entries.
- SSH key authentication is configured automatically, enabling password-less access.
- `unattended-upgrades` is enabled to ensure security patches are applied automatically.
- The configuration is baked into the image. Anyone with access to the image can read the `user-data` file. Store generated images securely and treat them as sensitive artefacts.
- If a `TAILSCALE_AUTHKEY` is provided, it is embedded in the image. Use single-use or short-lived keys where possible.
- If a `K3S_TOKEN` is provided, it is embedded in the image. Treat images containing K3s tokens as sensitive artefacts.
- If `RANCHER_REGISTRATION_URL` is provided, it is embedded in the image. This URL may contain authentication material; treat it as sensitive.
- **K3s installer** uses the official `curl -sfL https://get.k3s.io | sh -` pattern. This is the canonical, documented K3s installation method. The installer itself verifies the integrity of all downloaded K3s binaries using checksums before execution.
- **`elemental-register`** is downloaded at first boot from the GitHub releases page (`rancher/elemental-toolkit`) over HTTPS. If your security policy requires binary verification, download the accompanying checksum file from the same release and verify with `sha256sum` before use.
- Sensitive values (K3s token, Tailscale key) are written to `/run` (a tmpfs mount cleared on reboot) rather than `/tmp` to reduce the window of exposure.
- Review and rotate secrets regularly.

## Autoinstall schema (x86 only)

The autoinstall configuration uses **schema version 1** and configures:

- `identity` – hostname, username, and password
- `ssh` – OpenSSH server with authorised keys
- `storage` – direct (whole-disk) layout
- `packages` – full package list
- `late-commands` – service enablement and provisioning stamp
- `user-data` – first-boot cloud-config including K3s installation and Rancher Elemental registration

A provisioning stamp file is written to `/etc/provisioned-by-github-actions` on the installed system to confirm that the device was set up by this workflow.

