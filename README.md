# ubuntu-headless-provisioner

Builds reproducible Ubuntu Server images for zero-interaction provisioning of headless K3s cluster nodes. GitHub Actions generates bootable installer images that install Ubuntu, configure SSH, enrol with Tailscale, and automatically provision K3s server or agent nodes.

Two workflows are provided:

- **Build Ubuntu Autoinstall ISO** – x86-64 devices (ZimaBlade, ZimaBoard, standard servers)
- **Build Raspberry Pi Image** – ARM64 Raspberry Pi devices

## What happens on first boot

1. Installs Ubuntu automatically (x86) or configures the system on first boot (Raspberry Pi).
2. Sets the hostname supplied at build time.
3. Creates an admin user with SSH key authentication.
4. Installs essential packages (Tailscale, Git, htop, curl, unattended-upgrades).
5. Optionally installs K3s and joins the cluster as a server or agent node.
6. Optionally registers the node with Rancher Elemental for managed OS lifecycle.

> The target Ubuntu version is **24.04 LTS** by default.

## Device guide

| Device | Architecture | Workflow |
|---|---|---|
| Raspberry Pi 4 / 5 | ARM64 | Build Raspberry Pi Image |
| Raspberry Pi 3 | ARM64 | Build Raspberry Pi Image |
| ZimaBlade 7700 | x86-64 | Build Ubuntu Autoinstall ISO |
| ZimaBoard 832 / 216 | x86-64 | Build Ubuntu Autoinstall ISO |
| Generic server / VM | x86-64 | Build Ubuntu Autoinstall ISO |

## Repository structure

```
.
├── .github/workflows/
│   ├── build-autoinstall-iso.yml   # x86-64 workflow
│   └── build-rpi-image.yml         # Raspberry Pi workflow
├── scripts/
│   ├── build-iso.sh                # x86-64 ISO build script
│   └── build-rpi-image.sh          # Raspberry Pi image build script
├── templates/
│   ├── user-data.tpl               # x86-64 cloud-init template
│   ├── user-data-rpi.tpl           # Raspberry Pi cloud-config template
│   └── meta-data.tpl               # NoCloud meta-data template
└── README.md
```

## Required GitHub secrets

Go to **Settings → Secrets and variables → Actions** and add:

| Secret | Required | Description |
|---|---|---|
| `SSH_PUBLIC_KEY` | Yes | Contents of your `~/.ssh/id_ed25519.pub`. |
| `USER_PASSWORD_HASH` | Yes | SHA-512 hashed password. Generate with `mkpasswd -m sha-512`. |
| `TAILSCALE_AUTHKEY` | No | Tailscale auth key. If omitted, Tailscale is installed but not enrolled. |
| `K3S_TOKEN` | No | Shared cluster token. Use the same value for all nodes. Generate with `openssl rand -hex 32`. |
| `RANCHER_REGISTRATION_URL` | No | Rancher Elemental `MachineRegistration` URL. |

```bash
# Generate a password hash (requires the whois package)
sudo apt-get install -y whois
mkpasswd -m sha-512
```

## Triggering a build

### x86-64 (ZimaBlade, ZimaBoard, servers)

1. Go to **Actions → Build Ubuntu Autoinstall ISO → Run workflow**.
2. Fill in the inputs:

| Input | Default | Description |
|---|---|---|
| `hostname` | `node01` | Hostname for the target device. |
| `ubuntu_version` | `24.04.1` | Ubuntu Server version. |
| `iso_url` | *(empty)* | Optional custom ISO URL. |
| `username` | `admin` | Admin username. |
| `artifact_name` | `ubuntu-headless` | Output artefact base name. |
| `kubernetes_role` | `none` | `none`, `server`, or `agent`. |
| `k3s_server_url` | *(empty)* | Required for agent nodes (e.g. `https://192.168.1.10:6443`). |

### Raspberry Pi (ARM64)

1. Go to **Actions → Build Raspberry Pi Image → Run workflow**.
2. Fill in the inputs:

| Input | Default | Description |
|---|---|---|
| `hostname` | `rpi01` | Hostname for the target device. |
| `ubuntu_version` | `24.04.1` | Ubuntu Server version. |
| `username` | `admin` | Admin username. |
| `artifact_name` | `ubuntu-rpi` | Output artefact base name. |
| `kubernetes_role` | `none` | `none`, `server`, or `agent`. |
| `k3s_server_url` | *(empty)* | Required for agent nodes. |

## Downloading and flashing

1. Open the completed workflow run and scroll to **Artefacts**.
2. Download the ZIP (e.g. `ubuntu-headless-node01-24.04`).
3. Extract to get the `.iso` / `.img` and `.sha256` files.

### x86-64 ISO → USB

```bash
# macOS
diskutil unmountDisk /dev/diskX
sudo dd if=ubuntu-headless-node01-24.04.iso of=/dev/rdiskX bs=4m
diskutil eject /dev/diskX

# Linux
sudo dd if=ubuntu-headless-node01-24.04.iso of=/dev/sdX bs=4M status=progress && sync
```

### Raspberry Pi image → SD card

Use [Raspberry Pi Imager](https://www.raspberrypi.com/software/) (**Choose OS → Use custom**), or:

```bash
sudo dd if=ubuntu-rpi-rpi01-24.04.img of=/dev/sdX bs=4M status=progress && sync
```

## K3s cluster setup

K3s is a lightweight certified Kubernetes distribution ideal for edge devices. It uses its own embedded containerd runtime — no Docker required.

**Step 1 – Generate a shared cluster token**

```bash
openssl rand -hex 32
```

Store as the `K3S_TOKEN` secret. Use the same value for all nodes.

**Step 2 – Build and flash node images**

Run the workflow once per node, varying `hostname` and `kubernetes_role`:

- `node01` → `kubernetes_role: server` (note its IP, e.g. `192.168.1.10`)
- `node02`, `node03` → `kubernetes_role: agent`, `k3s_server_url: https://192.168.1.10:6443`

**Step 3 – Boot devices and verify**

```bash
# SSH into the server node
sudo k3s kubectl get nodes
# All nodes should show Ready
```

You can mix x86-64 and ARM64 nodes in the same cluster using the same `K3S_TOKEN`.

## Rancher Elemental (optional)

[Rancher Elemental](https://elemental.docs.rancher.com) provides centralised OS lifecycle management. To enable it:

1. Create a `MachineRegistration` in Rancher Manager and copy its URL.
2. Store the URL as the `RANCHER_REGISTRATION_URL` secret.
3. Build node images — on first boot each node registers itself automatically.

> You can enable both K3s and Rancher Elemental together by setting `kubernetes_role` **and** `RANCHER_REGISTRATION_URL`.

## Installed packages

| Package | Purpose |
|---|---|
| `tailscale` | Mesh VPN |
| `git` | Version control |
| `htop` | Process viewer |
| `unattended-upgrades` | Automatic security updates |
| `curl` | HTTP client |

K3s is installed separately by the [official installer](https://get.k3s.io) and brings its own containerd runtime.

## Enabled services

| Service | When |
|---|---|
| `tailscaled` | Always |
| `ssh` | Always |
| `unattended-upgrades` | Always |
| `k3s` / `k3s-agent` | When `kubernetes_role` is `server` / `agent` |
| `elemental-register` | When `RANCHER_REGISTRATION_URL` is set |

## Security notes

- All sensitive values (SSH keys, passwords, tokens) are read from GitHub Secrets — nothing is stored in the repository.
- Password hashes use SHA-512. SSH password authentication is disabled; key-only access is enforced.
- `unattended-upgrades` keeps security patches current automatically.
- Generated images contain baked-in secrets (Tailscale key, K3s token). **Treat them as sensitive artefacts.**
- K3s tokens and Tailscale auth keys are written to `/run` (tmpfs, cleared on reboot) during installation to minimise exposure.
- The K3s installer (`curl -sfL https://get.k3s.io | sh -`) verifies binary checksums before execution.

