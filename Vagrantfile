# -*- mode: ruby -*-
# vi: set ft=ruby :

# Local portal test VM — simulates the WireGuard/portal server without AWS.
# Requires: vagrant-vmware-desktop plugin  (vagrant plugin install vagrant-vmware-desktop)
# Fallback:  VirtualBox also works if you omit the provider flag.
#
# Usage:
#   vagrant up --provider vmware_desktop
#   vagrant up                          # VirtualBox fallback
#
# Portal available at:
#   https://localhost:8443/studentlogin  (student)
#   https://localhost:8443/bossman       (admin — nginx basic auth, then Flask)
#   WireGuard endpoint: 127.0.0.1:51820
#
# Default credentials (set via env vars before `vagrant up` to override):
#   ADMIN_PASSWORD  — default: Admin1234!
#   NUM_STUDENTS    — default: 3

NUM_STUDENTS = ENV.fetch("NUM_STUDENTS", "3")
ADMIN_PASSWORD = ENV.fetch("ADMIN_PASSWORD", "Admin1234!")

Vagrant.configure("2") do |config|
  config.vm.box = "bento/ubuntu-22.04"
  config.vm.hostname = "portal"

  # Port forwards — avoids private_network adapter issues with VMware plugin
  config.vm.network "forwarded_port", guest: 443,   host: 8443,  protocol: "tcp"
  config.vm.network "forwarded_port", guest: 80,    host: 8080,  protocol: "tcp"
  config.vm.network "forwarded_port", guest: 51820, host: 51820, protocol: "udp"

  config.vm.boot_timeout = 300
  config.ssh.keep_alive = true
  config.ssh.connect_timeout = 30

  config.vm.provider "vmware_desktop" do |v|
    v.vmx["memsize"]  = "1024"
    v.vmx["numvcpus"] = "2"
    v.gui = true   # set false once provisioning works
  end

  config.vm.provider "virtualbox" do |vb|
    vb.memory = "1024"
    vb.cpus   = 2
    vb.gui    = false
  end

  # Mount portal source and scripts into the VM
  config.vm.synced_folder "portal",  "/vagrant-portal"
  config.vm.synced_folder "scripts", "/vagrant-scripts"

  config.vm.provision "shell",
    path: "scripts/vagrant-provision.sh",
    env: {
      "NUM_STUDENTS"   => NUM_STUDENTS,
      "ADMIN_PASSWORD" => ADMIN_PASSWORD,
    }
end
