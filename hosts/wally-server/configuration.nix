# 집 서버(wally-server) NixOS 설정
# Ubuntu 24.04에서 운영하던 상태(2026-12-12 조사)를 옮깁니다.
# - 쿠버네티스 클러스터 VM 3대(VirtualBox + Vagrant, ~/prj-vagrant-k8s)
# - 클러스터용 NFS(/export/k8s), Samba 공유(/hdd-1)
# - 영상 서버: Emby 대신 Jellyfin(같은 8096 포트)
{
  config,
  lib,
  pkgs,
  ...
}:
let
  # 맥북 SSH 공개키 (Ubuntu 시절 ~/.ssh/authorized_keys와 같음)
  wallyKeys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFMSk6+jJhYiUvO0N4yTbGWpWrkU7/vpLI7xFBWFdTsv wallykim-macbook"
  ];
  lanMac = "9c:6b:00:80:4c:a0";
in
{
  # ── 부팅 ──────────────────────────────────────────────
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;
  boot.supportedFilesystems = [ "ntfs" ];
  # 커널 6.12부터 KVM이 모듈 로드 시점에 AMD-V를 차지해서 VirtualBox VM이 켜지지 않습니다.
  # KVM은 쓰지 않으므로 미리 잡지 않게 합니다.
  boot.kernelParams = [ "kvm.enable_virt_at_load=0" ];

  # ── 네트워크 ──────────────────────────────────────────
  networking.hostName = "wally";
  networking.useDHCP = false;
  networking.useNetworkd = true;
  # VM이 "enp3s0"에 브리지로 붙어 있어서(Vagrantfile, VM 설정) 이름을 MAC 기준으로 고정합니다
  systemd.network.links."10-lan" = {
    matchConfig.PermanentMACAddress = lanMac;
    linkConfig.Name = "enp3s0";
  };
  # IP가 바뀌면 원격으로 다시 찾을 수 없으므로 DHCP 대신 고정 IP를 씁니다
  systemd.network.networks."10-lan" = {
    matchConfig.Name = "enp3s0";
    address = [ "192.168.0.97/24" ];
    gateway = [ "192.168.0.1" ];
    dns = [
      "168.126.63.1"
      "168.126.63.2"
    ];
    linkConfig.RequiredForOnline = "routable";
  };

  networking.firewall = {
    enable = true;
    allowedTCPPorts = [
      22
      2222
      # NFS (rpcbind, nfsd, 아래에서 고정한 statd·lockd·mountd)
      111
      2049
      4000
      4001
      4002
    ];
    allowedUDPPorts = [
      111
      2049
      4000
      4001
      4002
    ];
  };

  time.timeZone = "Etc/UTC";
  i18n.defaultLocale = "en_US.UTF-8";

  # ── 사용자 ────────────────────────────────────────────
  # Ubuntu와 같은 uid·gid(1000)를 써야 백업에서 되돌린 파일의 소유자가 그대로 맞습니다
  users.groups.wally.gid = 1000;
  users.users.wally = {
    isNormalUser = true;
    uid = 1000;
    group = "wally";
    extraGroups = [
      "wheel"
      "vboxusers"
    ];
    shell = pkgs.zsh;
    openssh.authorizedKeys.keys = wallyKeys;
  };
  programs.zsh.enable = true;
  # 설치 직후 wally에는 비밀번호가 없어서, 비밀번호를 요구하면 root 권한을 쓸 방법이 없습니다.
  # SSH는 키 로그인만 허용하므로 비밀번호 없는 sudo로 시작합니다. 비밀번호를 정한 뒤 true로 바꾸세요.
  security.sudo.wheelNeedsPassword = false;

  services.openssh = {
    enable = true;
    ports = [
      22
      2222
    ];
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      PermitRootLogin = "no";
    };
  };

  # ── 쿠버네티스 클러스터 VM (VirtualBox + Vagrant) ─────
  virtualisation.virtualbox.host.enable = true;
  nixpkgs.config.allowUnfreePredicate = pkg: builtins.elem (lib.getName pkg) [ "vagrant" ];

  # Ubuntu의 vagrant-k8s.service를 옮긴 것: 부팅 시 VM 3대를 켜고, 종료 시 정상 종료합니다
  systemd.services.vagrant-k8s = {
    description = "prj-vagrant-k8s 클러스터 VM 자동 시작";
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    wantedBy = [ "multi-user.target" ];
    # 백업을 되돌리기 전에는 Vagrantfile이 없으므로 건너뜁니다
    unitConfig.ConditionPathExists = "/home/wally/prj-vagrant-k8s/Vagrantfile";
    path = [
      pkgs.vagrant
      pkgs.openssh
      pkgs.curl # vagrant가 box 갱신 확인에 사용
      # 시스템에 설치된 VirtualBox(하드닝 래퍼와 짝이 맞는 빌드)를 써야 VM이 켜집니다
      "/run/current-system/sw"
      "/run/wrappers"
    ];
    environment.HOME = "/home/wally";
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      User = "wally";
      Group = "wally";
      WorkingDirectory = "/home/wally/prj-vagrant-k8s";
      # 프로비저닝 스크립트는 다시 돌리지 않고 VM만 켭니다
      ExecStart = "${pkgs.vagrant}/bin/vagrant up --no-provision";
      ExecStop = "${pkgs.vagrant}/bin/vagrant halt";
      TimeoutStartSec = "15min";
      TimeoutStopSec = "10min";
    };
  };

  # ── 클러스터 저장소 (NFS) ─────────────────────────────
  services.nfs.server = {
    enable = true;
    exports = ''
      /export/k8s *(rw,sync,no_subtree_check,no_root_squash)
    '';
    # 방화벽을 열 수 있도록 무작위 포트 대신 고정합니다
    statdPort = 4000;
    lockdPort = 4001;
    mountdPort = 4002;
  };
  systemd.tmpfiles.rules = [ "d /export/k8s 0755 root root -" ];

  # ── 데이터 디스크 ─────────────────────────────────────
  # 영상 디스크. Ubuntu와 같은 ntfs-3g로 마운트해서 권한(모두 읽기·쓰기)을 그대로 둡니다.
  fileSystems."/hdd-1" = {
    device = "/dev/disk/by-uuid/403EA9D83EA9C76E";
    fsType = "ntfs-3g";
    options = [
      "rw"
      "nofail"
      "x-systemd.device-timeout=10s"
    ];
  };
  # 백업 디스크. 설치 전 backup-before-reinstall.sh가 ext4(라벨 hdd-2)로 포맷합니다.
  fileSystems."/hdd-2" = {
    device = "/dev/disk/by-label/hdd-2";
    fsType = "ext4";
    options = [
      "nofail"
      "x-systemd.device-timeout=10s"
    ];
  };

  swapDevices = [
    {
      device = "/var/lib/swapfile";
      size = 8 * 1024;
    }
  ];

  # ── 파일 공유 (Samba) ─────────────────────────────────
  services.samba = {
    enable = true;
    openFirewall = true;
    settings = {
      global = {
        "map to guest" = "Bad User";
        "server role" = "standalone server";
      };
      ExternalDrive = {
        path = "/hdd-1";
        browseable = "yes";
        "read only" = "no";
        "guest ok" = "yes";
        "create mask" = "0755";
      };
    };
  };

  # ── 영상 서버 (Jellyfin) ──────────────────────────────
  # Emby와 같은 8096 포트입니다. 라이브러리(/hdd-1)는 설치 후 웹 화면에서 등록합니다.
  services.jellyfin = {
    enable = true;
    openFirewall = true;
  };
  # Ryzen 내장 그래픽으로 트랜스코딩 가속을 쓸 수 있게 합니다
  hardware.graphics.enable = true;
  users.users.jellyfin.extraGroups = [
    "video"
    "render"
  ];

  # ── 서버 관리 웹 화면 (Ubuntu의 cockpit, 9090) ────────
  services.cockpit = {
    enable = true;
    openFirewall = true;
  };

  # ── 기본 도구 ─────────────────────────────────────────
  environment.systemPackages = with pkgs; [
    vagrant
    kubectl
    git
    vim
    curl
    htop
    rsync
    ntfs3g
  ];

  nix.settings = {
    experimental-features = [
      "nix-command"
      "flakes"
    ];
    trusted-users = [
      "root"
      "wally"
    ];
  };
  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 30d";
  };

  system.stateVersion = "26.11";
}
