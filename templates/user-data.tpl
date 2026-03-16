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

  late-commands:
    - curtin in-target --target=/target -- systemctl enable docker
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
