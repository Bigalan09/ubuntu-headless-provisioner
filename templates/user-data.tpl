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
