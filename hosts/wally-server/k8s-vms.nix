# 쿠버네티스 클러스터 VM 3대 (KVM + libvirt)
# 2026-12-13 VirtualBox에서 옮겼습니다. VM 디스크는 VirtualBox 디스크(vmdk·vdi)를 qcow2로 바꾼 것이라
# VM 안(Debian 12, 쿠버네티스 1.30, 데이터)은 그대로입니다. 바꾸는 절차는 scripts/migrate-to-kvm.sh.
#
# VM 안 네트워크는 VirtualBox 때와 같은 모양을 유지합니다(VM의 설정 파일을 고치지 않기 위해서).
# - eth0: 인터넷용 NAT (VirtualBox NAT 대신 libvirt NAT 네트워크 k8s-nat, 10.0.2.0/24, 게이트웨이 10.0.2.2)
# - eth1: 공유기 LAN에 브리지(br0)로 붙은 고정 IP 192.168.0.10~12 (쿠버네티스·Calico가 쓰는 주소)
#   MAC도 VirtualBox 때 값을 그대로 씁니다.
{ pkgs, lib, ... }:
let
  imageDir = "/var/lib/libvirt/images";

  vms = [
    {
      name = "k8s-control-plane";
      uuid = "a5067267-21a5-48ba-9018-46183efee845";
      memoryMiB = 6144;
      vcpus = 2;
      natMac = "52:54:00:00:02:10";
      lanMac = "08:00:27:12:4e:f4";
    }
    {
      name = "k8s-node-01";
      uuid = "005147c3-b2f6-4250-8171-6b133594c724";
      memoryMiB = 6144;
      vcpus = 2;
      natMac = "52:54:00:00:02:11";
      lanMac = "08:00:27:6c:66:10";
    }
    {
      # 빌드 노드: Jenkins + buildkitd + plate-prod 상주
      name = "k8s-node-02";
      uuid = "da47ec85-a1b8-4a8a-ba1b-25c173cd59f5";
      memoryMiB = 12288;
      vcpus = 4;
      natMac = "52:54:00:00:02:12";
      lanMac = "08:00:27:43:90:ff";
    }
  ];

  natNetworkXml = pkgs.writeText "k8s-nat.xml" ''
    <network>
      <name>k8s-nat</name>
      <forward mode='nat'/>
      <bridge name='virbr1' stp='on' delay='0'/>
      <ip address='10.0.2.2' netmask='255.255.255.0'>
        <dhcp>
          <range start='10.0.2.15' end='10.0.2.30'/>
        </dhcp>
      </ip>
    </network>
  '';

  # uuid를 고정해야 설정을 다시 적용할 때 virsh define이 같은 VM으로 갱신합니다(없으면 "already exists" 오류).
  # VM 디스크는 VirtualBox 때처럼 sda로 보이게 virtio-scsi에 붙입니다.
  # discard=unmap이라 VM 안에서 지운 공간이 qcow2 파일에서도 줄어듭니다(Debian의 fstrim.timer가 주 1회 정리).
  domainXml =
    vm:
    pkgs.writeText "${vm.name}.xml" ''
      <domain type='kvm'>
        <name>${vm.name}</name>
        <uuid>${vm.uuid}</uuid>
        <memory unit='MiB'>${toString vm.memoryMiB}</memory>
        <vcpu placement='static'>${toString vm.vcpus}</vcpu>
        <os>
          <type arch='x86_64' machine='q35'>hvm</type>
          <boot dev='hd'/>
        </os>
        <features>
          <acpi/>
          <apic/>
        </features>
        <cpu mode='host-passthrough' check='none' migratable='on'/>
        <clock offset='utc'/>
        <on_poweroff>destroy</on_poweroff>
        <on_reboot>restart</on_reboot>
        <on_crash>restart</on_crash>
        <devices>
          <emulator>/run/libvirt/nix-emulators/qemu-system-x86_64</emulator>
          <controller type='scsi' index='0' model='virtio-scsi'/>
          <disk type='file' device='disk'>
            <driver name='qemu' type='qcow2' cache='none' io='native' discard='unmap'/>
            <source file='${imageDir}/${vm.name}.qcow2'/>
            <target dev='sda' bus='scsi'/>
          </disk>
          <interface type='network'>
            <source network='k8s-nat'/>
            <mac address='${vm.natMac}'/>
            <model type='virtio'/>
          </interface>
          <interface type='bridge'>
            <source bridge='br0'/>
            <mac address='${vm.lanMac}'/>
            <model type='virtio'/>
          </interface>
          <serial type='pty'/>
          <console type='pty'/>
          <graphics type='vnc' port='-1' autoport='yes' listen='127.0.0.1'/>
          <rng model='virtio'>
            <backend model='random'>/dev/urandom</backend>
          </rng>
        </devices>
      </domain>
    '';

  virsh = "${pkgs.libvirt}/bin/virsh -c qemu:///system";
in
{
  virtualisation.libvirtd = {
    enable = true;
    qemu.package = pkgs.qemu_kvm;
    # 부팅 때 켜는 일은 아래 k8s-vms 서비스가 하고, 서버를 끌 때는 libvirt가 VM을 정상 종료합니다
    onBoot = "ignore";
    onShutdown = "shutdown";
    shutdownTimeout = 300;
  };
  users.users.wally.extraGroups = [ "libvirtd" ];

  # VM용 NAT 네트워크에서 DHCP·DNS를 받을 수 있게 합니다
  networking.firewall.trustedInterfaces = [ "virbr1" ];

  # VM 정의를 이 설정과 맞추고 꺼져 있는 VM을 켭니다.
  # 끄는 동작(ExecStop)이 없어서 설정을 다시 적용해도 실행 중인 VM은 멈추지 않습니다.
  systemd.services.k8s-vms = {
    description = "쿠버네티스 클러스터 VM(KVM) 정의와 자동 시작";
    after = [
      "libvirtd.service"
      "network-online.target"
    ];
    requires = [ "libvirtd.service" ];
    wants = [ "network-online.target" ];
    wantedBy = [ "multi-user.target" ];
    # 디스크를 바꾸기 전(scripts/migrate-to-kvm.sh 실행 전)에는 아무것도 하지 않습니다
    unitConfig.ConditionPathExists = map (vm: "${imageDir}/${vm.name}.qcow2") vms;
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      set -eu
      if ! ${virsh} net-info k8s-nat >/dev/null 2>&1; then
        ${virsh} net-define ${natNetworkXml}
      fi
      ${virsh} net-autostart k8s-nat
      if [ "$(${virsh} net-info k8s-nat | ${pkgs.gawk}/bin/awk '/^Active:/ {print $2}')" != "yes" ]; then
        ${virsh} net-start k8s-nat
      fi
    ''
    + lib.concatMapStrings (vm: ''
      ${virsh} define ${domainXml vm}
      if [ "$(${virsh} domstate ${vm.name})" != "running" ]; then
        ${virsh} start ${vm.name}
      fi
    '') vms;
  };
}
