#!/usr/bin/env bash
###############################################################################
# build-iso.sh
#
# Downloads the official Ubuntu Server live ISO, injects a cloud-init
# autoinstall configuration (NoCloud datasource), patches bootloader
# entries, and rebuilds a new ISO suitable for headless provisioning.
#
# Required environment variables:
#   HOSTNAME            – target device hostname
#   UBUNTU_VERSION      – e.g. 24.04.1
#   ISO_URL             – full URL of the upstream ISO
#   USERNAME            – default admin username
#   SSH_PUBLIC_KEY      – public key to install for the admin user
#   USER_PASSWORD_HASH  – hashed password (mkpasswd output)
#
# Optional environment variables:
#   TAILSCALE_AUTHKEY   – Tailscale auth key for automatic enrolment
###############################################################################
set -euo pipefail

###############################################################################
# Paths
###############################################################################
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
TEMPLATE_DIR="${REPO_ROOT}/templates"
WORK_DIR="${REPO_ROOT}/iso_tmp"
EXTRACT_DIR="${WORK_DIR}/extract"
NOCLOUD_DIR="${EXTRACT_DIR}/nocloud"
OUTPUT_DIR="${REPO_ROOT}/output"
ISO_DOWNLOAD="${WORK_DIR}/ubuntu-original.iso"

###############################################################################
# Validation
###############################################################################
: "${HOSTNAME:?HOSTNAME must be set}"
: "${UBUNTU_VERSION:?UBUNTU_VERSION must be set}"
: "${ISO_URL:?ISO_URL must be set}"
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
echo "    ISO URL           : ${ISO_URL}"
echo "    Username          : ${USERNAME}"
echo "    Tailscale key     : ${TAILSCALE_AUTHKEY:+(provided)}"
echo "    Kubernetes role   : ${KUBERNETES_ROLE}"
echo "    K3s server URL    : ${K3S_SERVER_URL:-none}"
echo "    K3s token         : ${K3S_TOKEN:+(provided)}"
echo "    Rancher Elemental : ${RANCHER_REGISTRATION_URL:+(provided)}"

###############################################################################
# Prepare directories
###############################################################################
mkdir -p "${WORK_DIR}" "${EXTRACT_DIR}" "${NOCLOUD_DIR}" "${OUTPUT_DIR}"

###############################################################################
# Step 1 – Download the upstream ISO
###############################################################################
echo "==> Downloading upstream ISO …"
if [ ! -f "${ISO_DOWNLOAD}" ]; then
  curl -fSL -o "${ISO_DOWNLOAD}" "${ISO_URL}"
fi
echo "    Download complete."

###############################################################################
# Step 2 – Extract ISO contents
###############################################################################
echo "==> Extracting ISO contents …"
7z x -y -o"${EXTRACT_DIR}" "${ISO_DOWNLOAD}" > /dev/null
echo "    Extraction complete."

# Ensure write permissions on extracted files
chmod -R u+w "${EXTRACT_DIR}"

###############################################################################
# Step 3 – Render cloud-init templates
###############################################################################
echo "==> Rendering cloud-init templates …"

export HOSTNAME USERNAME SSH_PUBLIC_KEY USER_PASSWORD_HASH \
       TAILSCALE_AUTHKEY KUBERNETES_ROLE K3S_SERVER_URL K3S_TOKEN \
       RANCHER_REGISTRATION_URL

# Substitute only the known build-time variables; all other ${...} patterns
# (e.g. shell variables inside runcmd scripts) are left untouched.
ENVSUBST_VARS='${HOSTNAME} ${USERNAME} ${SSH_PUBLIC_KEY} ${USER_PASSWORD_HASH} ${TAILSCALE_AUTHKEY} ${KUBERNETES_ROLE} ${K3S_SERVER_URL} ${K3S_TOKEN} ${RANCHER_REGISTRATION_URL}'

envsubst "${ENVSUBST_VARS}" < "${TEMPLATE_DIR}/user-data.tpl" > "${NOCLOUD_DIR}/user-data"
envsubst "${ENVSUBST_VARS}" < "${TEMPLATE_DIR}/meta-data.tpl"  > "${NOCLOUD_DIR}/meta-data"

echo "    Templates rendered into ${NOCLOUD_DIR}"

###############################################################################
# Step 4 – Patch bootloader configuration
###############################################################################
AUTOINSTALL_ARGS="autoinstall ds=nocloud;s=/cdrom/nocloud/"

echo "==> Patching GRUB configuration …"
GRUB_CFG="${EXTRACT_DIR}/boot/grub/grub.cfg"
if [ -f "${GRUB_CFG}" ]; then
  # Insert autoinstall parameters into every linux/linuxefi line
  sed -i "s|---| ${AUTOINSTALL_ARGS} ---|g" "${GRUB_CFG}"
  # Reduce timeout so installation begins promptly
  sed -i 's/^set timeout=.*/set timeout=3/' "${GRUB_CFG}"
  echo "    GRUB configuration patched."
else
  echo "    WARNING: grub.cfg not found at expected path."
fi

echo "==> Patching ISOLINUX configuration …"
ISOLINUX_CFG="${EXTRACT_DIR}/isolinux/txt.cfg"
if [ -f "${ISOLINUX_CFG}" ]; then
  sed -i "s|---| ${AUTOINSTALL_ARGS} ---|g" "${ISOLINUX_CFG}"
  echo "    ISOLINUX txt.cfg patched."
else
  echo "    WARNING: isolinux/txt.cfg not found — trying isolinux.cfg."
  ISOLINUX_CFG="${EXTRACT_DIR}/isolinux/isolinux.cfg"
  if [ -f "${ISOLINUX_CFG}" ]; then
    sed -i "s|---| ${AUTOINSTALL_ARGS} ---|g" "${ISOLINUX_CFG}"
    echo "    ISOLINUX isolinux.cfg patched."
  else
    echo "    WARNING: No ISOLINUX configuration found."
  fi
fi

# Also patch syslinux boot configs if present
for SYSLINUX_FILE in "${EXTRACT_DIR}"/boot/syslinux/*.cfg; do
  if [ -f "${SYSLINUX_FILE}" ]; then
    sed -i "s|---| ${AUTOINSTALL_ARGS} ---|g" "${SYSLINUX_FILE}"
    echo "    Patched ${SYSLINUX_FILE}"
  fi
done

###############################################################################
# Step 5 – Rebuild the ISO with xorriso
###############################################################################
MAJOR_MINOR="${UBUNTU_VERSION%.*}"
OUTPUT_ISO="${OUTPUT_DIR}/ubuntu-headless-${HOSTNAME}-${MAJOR_MINOR}.iso"

echo "==> Rebuilding ISO → ${OUTPUT_ISO} …"

# Locate MBR binary for BIOS boot
MBR_BIN=""
for candidate in \
  "${EXTRACT_DIR}/isolinux/isohdpfx.bin" \
  "${EXTRACT_DIR}/boot/grub/i386-pc/boot_hybrid.img"; do
  if [ -f "${candidate}" ]; then
    MBR_BIN="${candidate}"
    break
  fi
done

# Build xorriso command
XORRISO_CMD=(
  xorriso -as mkisofs
  -r -V "UBUNTU-HEADLESS"
  -J -joliet-long
  -iso-level 3
)

# Add BIOS boot if MBR binary found
if [ -n "${MBR_BIN}" ]; then
  XORRISO_CMD+=(
    -isohybrid-mbr "${MBR_BIN}"
    -partition_offset 16
  )
fi

# Add boot catalogue and BIOS eltorito
if [ -f "${EXTRACT_DIR}/isolinux/boot.cat" ] && [ -f "${EXTRACT_DIR}/isolinux/isolinux.bin" ]; then
  XORRISO_CMD+=(
    -b isolinux/isolinux.bin
    -c isolinux/boot.cat
    -no-emul-boot
    -boot-load-size 4
    -boot-info-table
  )
elif [ -f "${EXTRACT_DIR}/boot/grub/i386-pc/eltorito.img" ]; then
  XORRISO_CMD+=(
    -b boot/grub/i386-pc/eltorito.img
    -no-emul-boot
    -boot-load-size 4
    -boot-info-table
  )
fi

# Add EFI boot
if [ -f "${EXTRACT_DIR}/boot/grub/efi.img" ]; then
  XORRISO_CMD+=(
    -eltorito-alt-boot
    -e boot/grub/efi.img
    -no-emul-boot
    -isohybrid-gpt-basdat
  )
elif [ -f "${EXTRACT_DIR}/[BOOT]/2-Boot-NoEmul.img" ]; then
  XORRISO_CMD+=(
    -eltorito-alt-boot
    -e "[BOOT]/2-Boot-NoEmul.img"
    -no-emul-boot
    -isohybrid-gpt-basdat
  )
fi

XORRISO_CMD+=(
  -o "${OUTPUT_ISO}"
  "${EXTRACT_DIR}"
)

"${XORRISO_CMD[@]}"
echo "    ISO created."

###############################################################################
# Step 6 – Compute checksum
###############################################################################
echo "==> Computing SHA256 checksum …"
CHECKSUM_FILE="${OUTPUT_ISO}.sha256"
sha256sum "${OUTPUT_ISO}" | awk '{print $1}' > "${CHECKSUM_FILE}"
echo "    $(cat "${CHECKSUM_FILE}")  ${OUTPUT_ISO}"

###############################################################################
# Clean up working directory
###############################################################################
echo "==> Cleaning up …"
rm -rf "${WORK_DIR}"

echo "==> Build complete."
echo "    ISO      : ${OUTPUT_ISO}"
echo "    Checksum : ${CHECKSUM_FILE}"
