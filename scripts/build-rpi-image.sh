#!/usr/bin/env bash
###############################################################################
# build-rpi-image.sh
#
# Downloads the official Ubuntu Server ARM64 pre-installed Raspberry Pi image,
# injects a cloud-init configuration into the system-boot (FAT32) partition,
# and outputs a ready-to-flash .img file for headless provisioning.
#
# Required environment variables:
#   HOSTNAME            – target device hostname
#   UBUNTU_VERSION      – e.g. 24.04.1
#   IMG_URL             – full URL of the upstream .img.xz image
#   USERNAME            – default admin username
#   SSH_PUBLIC_KEY      – public key to install for the admin user
#   USER_PASSWORD_HASH  – hashed password (mkpasswd output)
#
# Optional environment variables:
#   TAILSCALE_AUTHKEY        – Tailscale auth key for automatic enrolment
#   KUBERNETES_ROLE          – none | server | agent  (default: none)
#   K3S_SERVER_URL           – K3s server URL for agent nodes
#   K3S_TOKEN                – K3s cluster token
#   RANCHER_REGISTRATION_URL – Rancher Elemental MachineRegistration URL
###############################################################################
set -euo pipefail

###############################################################################
# Paths
###############################################################################
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
TEMPLATE_DIR="${REPO_ROOT}/templates"
WORK_DIR="${REPO_ROOT}/rpi_tmp"
MOUNT_DIR="${WORK_DIR}/boot-mount"
OUTPUT_DIR="${REPO_ROOT}/output"
IMG_DOWNLOAD="${WORK_DIR}/ubuntu-rpi-original.img.xz"

###############################################################################
# Validation
###############################################################################
: "${HOSTNAME:?HOSTNAME must be set}"
: "${UBUNTU_VERSION:?UBUNTU_VERSION must be set}"
: "${IMG_URL:?IMG_URL must be set}"
: "${USERNAME:?USERNAME must be set}"
: "${SSH_PUBLIC_KEY:?SSH_PUBLIC_KEY must be set}"
: "${USER_PASSWORD_HASH:?USER_PASSWORD_HASH must be set}"

TAILSCALE_AUTHKEY="${TAILSCALE_AUTHKEY:-}"
KUBERNETES_ROLE="${KUBERNETES_ROLE:-none}"
K3S_SERVER_URL="${K3S_SERVER_URL:-}"
K3S_TOKEN="${K3S_TOKEN:-}"
RANCHER_REGISTRATION_URL="${RANCHER_REGISTRATION_URL:-}"

echo "==> Configuration"
echo "    Hostname          : ${HOSTNAME}"
echo "    Ubuntu version    : ${UBUNTU_VERSION}"
echo "    Image URL         : ${IMG_URL}"
echo "    Username          : ${USERNAME}"
echo "    Tailscale key     : ${TAILSCALE_AUTHKEY:+(provided)}"
echo "    Kubernetes role   : ${KUBERNETES_ROLE}"
echo "    K3s server URL    : ${K3S_SERVER_URL:-none}"
echo "    K3s token         : ${K3S_TOKEN:+(provided)}"
echo "    Rancher Elemental : ${RANCHER_REGISTRATION_URL:+(provided)}"

###############################################################################
# Prepare directories
###############################################################################
mkdir -p "${WORK_DIR}" "${MOUNT_DIR}" "${OUTPUT_DIR}"

###############################################################################
# Step 1 – Download the upstream Raspberry Pi image
###############################################################################
echo "==> Downloading upstream Raspberry Pi image …"
if [ ! -f "${IMG_DOWNLOAD}" ]; then
  curl -fSL -o "${IMG_DOWNLOAD}" "${IMG_URL}"
fi
echo "    Download complete."

###############################################################################
# Step 2 – Decompress the image
###############################################################################
IMG_FILE="${WORK_DIR}/ubuntu-rpi-original.img"
echo "==> Decompressing image …"
if [ ! -f "${IMG_FILE}" ]; then
  xz --decompress --keep --verbose "${IMG_DOWNLOAD}"
  mv "${WORK_DIR}/ubuntu-rpi-original.img" "${IMG_FILE}" 2>/dev/null || true
fi
echo "    Decompression complete."

###############################################################################
# Step 3 – Copy image to output location
###############################################################################
MAJOR_MINOR="${UBUNTU_VERSION%.*}"
OUTPUT_IMG="${OUTPUT_DIR}/ubuntu-rpi-${HOSTNAME}-${MAJOR_MINOR}.img"
echo "==> Copying image to output …"
cp "${IMG_FILE}" "${OUTPUT_IMG}"

###############################################################################
# Step 4 – Render cloud-init templates
###############################################################################
echo "==> Rendering cloud-init templates …"

export HOSTNAME USERNAME SSH_PUBLIC_KEY USER_PASSWORD_HASH \
       TAILSCALE_AUTHKEY KUBERNETES_ROLE K3S_SERVER_URL K3S_TOKEN \
       RANCHER_REGISTRATION_URL

# Substitute only the known build-time variables; all other ${...} patterns
# (e.g. shell variables inside runcmd scripts) are left untouched.
ENVSUBST_VARS='${HOSTNAME} ${USERNAME} ${SSH_PUBLIC_KEY} ${USER_PASSWORD_HASH} ${TAILSCALE_AUTHKEY} ${KUBERNETES_ROLE} ${K3S_SERVER_URL} ${K3S_TOKEN} ${RANCHER_REGISTRATION_URL}'

RENDERED_USER_DATA="${WORK_DIR}/user-data"
RENDERED_META_DATA="${WORK_DIR}/meta-data"

envsubst "${ENVSUBST_VARS}" < "${TEMPLATE_DIR}/user-data-rpi.tpl" > "${RENDERED_USER_DATA}"
envsubst "${ENVSUBST_VARS}" < "${TEMPLATE_DIR}/meta-data.tpl"     > "${RENDERED_META_DATA}"

echo "    Templates rendered."

###############################################################################
# Step 5 – Mount system-boot partition and inject cloud-init
###############################################################################
echo "==> Mounting system-boot partition …"

LOOP_DEV=$(losetup -f --show --partscan "${OUTPUT_IMG}")
echo "    Loop device: ${LOOP_DEV}"

# Give the kernel time to register partition devices
sleep 2

# Detect the FAT32 system-boot partition by filesystem type (label: system-boot)
BOOT_PART=""
for PART in "${LOOP_DEV}p1" "${LOOP_DEV}p2" "${LOOP_DEV}p3"; do
  if [ -b "${PART}" ]; then
    FSTYPE=$(blkid -o value -s TYPE "${PART}" 2>/dev/null || true)
    if [ "${FSTYPE}" = "vfat" ]; then
      BOOT_PART="${PART}"
      break
    fi
  fi
done

if [ -z "${BOOT_PART}" ]; then
  echo "ERROR: Could not find a FAT32 (vfat) partition in ${OUTPUT_IMG}" >&2
  losetup -d "${LOOP_DEV}"
  exit 1
fi

echo "    Detected system-boot partition: ${BOOT_PART}"
mount "${BOOT_PART}" "${MOUNT_DIR}"

echo "==> Injecting cloud-init configuration …"
cp "${RENDERED_USER_DATA}" "${MOUNT_DIR}/user-data"
cp "${RENDERED_META_DATA}" "${MOUNT_DIR}/meta-data"

# Disable the default firstboot interactive setup if present
if [ -f "${MOUNT_DIR}/firstboot.sh" ]; then
  rm -f "${MOUNT_DIR}/firstboot.sh"
  echo "    Removed firstboot.sh (replaced by cloud-init user-data)."
fi

echo "    Cloud-init files written to ${MOUNT_DIR}"

###############################################################################
# Step 6 – Unmount and detach loop device
###############################################################################
echo "==> Unmounting …"
umount "${MOUNT_DIR}"
losetup -d "${LOOP_DEV}"
echo "    Unmounted."

###############################################################################
# Step 7 – Compute checksum
###############################################################################
echo "==> Computing SHA256 checksum …"
CHECKSUM_FILE="${OUTPUT_IMG}.sha256"
sha256sum "${OUTPUT_IMG}" | awk '{print $1}' > "${CHECKSUM_FILE}"
echo "    $(cat "${CHECKSUM_FILE}")  ${OUTPUT_IMG}"

###############################################################################
# Clean up working directory
###############################################################################
echo "==> Cleaning up …"
rm -rf "${WORK_DIR}"

echo "==> Build complete."
echo "    Image    : ${OUTPUT_IMG}"
echo "    Checksum : ${CHECKSUM_FILE}"
