#cloud-config

# Raspberry Pi headless provisioner – cloud-config for Ubuntu Server ARM64
# All ${...} placeholders are substituted at build time by envsubst.

hostname: ${HOSTNAME}

users:
  - name: ${USERNAME}
    gecos: Admin User
    sudo: ALL=(ALL) NOPASSWD:ALL
    groups: [sudo, adm, docker]
    shell: /bin/bash
    lock_passwd: false
    passwd: "${USER_PASSWORD_HASH}"
    ssh_authorized_keys:
      - "${SSH_PUBLIC_KEY}"

ssh_pwauth: false

package_update: true
package_upgrade: true

packages:
  - docker.io
  - docker-compose-plugin
  - tailscale
  - git
  - htop
  - unattended-upgrades
  - python3
  - python3-pip
  - curl
  - wget
  - net-tools

write_files:
  - path: /etc/systemd/system/elemental-register.service
    owner: root:root
    permissions: '0644'
    content: |
      [Unit]
      Description=Rancher Elemental Node Registration
      After=network-online.target
      Wants=network-online.target
      ConditionPathExists=/etc/rancher/elemental/config.yaml
      ConditionPathExists=!/etc/rancher/elemental/.registered

      [Service]
      Type=oneshot
      ExecStart=/bin/sh -c 'ARCH=$(uname -m); [ "$ARCH" = "x86_64" ] && ARCH=amd64 || ARCH=arm64; curl -fsSL "https://github.com/rancher/elemental-toolkit/releases/latest/download/elemental-register-linux-$ARCH" -o /usr/local/bin/elemental-register && chmod +x /usr/local/bin/elemental-register && /usr/local/bin/elemental-register /etc/rancher/elemental/config.yaml'
      ExecStartPost=/bin/touch /etc/rancher/elemental/.registered
      RemainAfterExit=yes

      [Install]
      WantedBy=multi-user.target

runcmd:
  - systemctl enable docker
  - systemctl enable tailscaled
  - systemctl enable ssh
  - systemctl enable unattended-upgrades
  - |
    if [ -n "${TAILSCALE_AUTHKEY}" ]; then
      printf '%s' "${TAILSCALE_AUTHKEY}" > /run/ts-authkey
      chmod 600 /run/ts-authkey
      tailscale up --authkey="$(cat /run/ts-authkey)" && rm -f /run/ts-authkey
    fi
  - |
    # Install K3s using the official installer (https://get.k3s.io).
    # The K3s installer verifies all binary checksums before execution.
    if [ "${KUBERNETES_ROLE}" = "server" ]; then
      curl -sfL https://get.k3s.io | K3S_TOKEN="${K3S_TOKEN}" sh -
      systemctl enable k3s
    elif [ "${KUBERNETES_ROLE}" = "agent" ]; then
      printf '%s' "${K3S_TOKEN}" > /run/k3s-token
      chmod 600 /run/k3s-token
      curl -sfL https://get.k3s.io | K3S_URL="${K3S_SERVER_URL}" K3S_TOKEN_FILE=/run/k3s-token sh -
      rm -f /run/k3s-token
      systemctl enable k3s-agent
    fi
  - |
    if [ -n "${RANCHER_REGISTRATION_URL}" ]; then
      mkdir -p /etc/rancher/elemental
      printf 'elemental:\n  registration:\n    url: "%s"\n    no-smbios: false\n' \
        "${RANCHER_REGISTRATION_URL}" > /etc/rancher/elemental/config.yaml
      chmod 600 /etc/rancher/elemental/config.yaml
      systemctl enable elemental-register
    fi
  - bash -c 'echo "Provisioned by GitHub Actions on $(date -u +%Y-%m-%dT%H:%M:%SZ)" > /etc/provisioned-by-github-actions'

disable_root: true
timezone: UTC
