#!/bin/bash
set -e

export DEBIAN_FRONTEND=noninteractive
apt-get update -y
apt-get install -y \
    software-properties-common \
    git \
    python3 \
    python3-pip \
    sshpass \
    jq \
    awscli

# Ansible + dependencies for both Linux and Windows targets
add-apt-repository --yes --update ppa:ansible/ansible
apt-get install -y ansible

pip3 install \
    pywinrm \
    boto3 \
    botocore \
    requests-credssp

# Ansible config — disable host key checking for lab use, enable pipelining for speed
mkdir -p /etc/ansible
cat > /etc/ansible/ansible.cfg <<EOF
[defaults]
host_key_checking   = False
retry_files_enabled = False
stdout_callback     = yaml
interpreter_python  = auto_silent

[ssh_connection]
pipelining = True
EOF

# Workspace for playbooks and inventory
mkdir -p /opt/superrange
chown ubuntu:ubuntu /opt/superrange

echo "Ansible controller ready." > /etc/motd
ansible --version >> /etc/motd
