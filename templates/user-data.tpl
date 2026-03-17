#cloud-config
autoinstall:
  version: 1

  locale: en_GB.UTF-8
  keyboard:
    layout: gb

  identity:
    hostname: ${HOSTNAME}
    username: ${USERNAME}
    password: "${USER_PASSWORD_HASH}"

  ssh:
    install-server: true
    authorized-keys:
      - "${SSH_PUBLIC_KEY}"

  storage:
    layout:
      name: direct

  network:
    version: 2
    ethernets:
      id0:
        match:
          name: en*
        dhcp4: true

  package_update: true
  package_upgrade: true

  packages:
    - tailscale
    - git
    - htop
    - unattended-upgrades
    - curl

  late-commands:
    - curtin in-target --target=/target -- systemctl enable tailscaled
    - curtin in-target --target=/target -- systemctl enable ssh
    - curtin in-target --target=/target -- systemctl enable unattended-upgrades
    - |
      if [ -n "${TAILSCALE_AUTHKEY}" ]; then
        printf '%s' "${TAILSCALE_AUTHKEY}" > /target/tmp/ts-authkey
        chmod 600 /target/tmp/ts-authkey
        curtin in-target --target=/target -- bash -c 'tailscale up --authkey="$(cat /tmp/ts-authkey)" && rm -f /tmp/ts-authkey'
      fi
    - curtin in-target --target=/target -- bash -c 'echo "Provisioned by GitHub Actions on $(date -u +%Y-%m-%dT%H:%M:%SZ)" > /etc/provisioned-by-github-actions'

  user-data:
    disable_root: true
    timezone: UTC
    runcmd:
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
