# 사진 서버 (Immich)
# - 원본: /hdd-2/immich, DB(PostgreSQL)·캐시: NVMe
# - 외부 접속: Tailscale (공유기 포트는 열지 않습니다)
# - 백업: 매일 /hdd-1/immich-backup으로 사본 (Immich가 매일 만드는 DB 덤프 포함)
{ pkgs, ... }:
let
  mediaLocation = "/hdd-2/immich";
  backupLocation = "/hdd-1/immich-backup";
in
{
  services.immich = {
    enable = true;
    # LAN(192.168.0.97)과 Tailscale(100.x) 양쪽에서 받도록 모든 주소에 엽니다
    host = "0.0.0.0";
    port = 2283;
    openFirewall = true;
    inherit mediaLocation;
    # Ryzen 내장 그래픽으로 영상 변환 가속(VAAPI)을 씁니다
    accelerationDevices = [ "/dev/dri/renderD128" ];
    machine-learning.enable = true;
    # settings는 비워 둡니다(null). 값을 넣으면 웹 관리 화면의 설정이 읽기 전용이 됩니다.
  };
  # 2026-12-13 nixos-26.11(12-11·12-12 모두)에서 immich-ml이 빌드되지 않습니다.
  # 의존 패키지 pillow-jxl-plugin의 테스트 전용 의존성 openexr가 빌드 도구 버전 부족으로 실패하므로
  # 이 패키지의 테스트만 끕니다. nixpkgs를 올렸을 때 openexr가 빌드되면 이 overlay를 지웁니다.
  nixpkgs.overlays = [
    (final: prev: {
      pythonPackagesExtensions = prev.pythonPackagesExtensions ++ [
        (pyfinal: pyprev: {
          pillow-jxl-plugin = pyprev.pillow-jxl-plugin.overridePythonAttrs (_: {
            doCheck = false;
          });
        })
      ];
    })
  ];

  users.users.immich.extraGroups = [
    "video"
    "render"
  ];

  # 모듈은 mediaLocation 폴더를 만들지 않으므로 직접 만듭니다
  systemd.tmpfiles.rules = [ "d ${mediaLocation} 0700 immich immich -" ];

  # /hdd-2가 붙지 않은 채로 켜지면 빈 마운트 지점(NVMe)에 사진을 쓰게 되므로 마운트를 필수로 둡니다
  systemd.services.immich-server.unitConfig.RequiresMountsFor = [ mediaLocation ];

  # 쿠버네티스 VM 3대가 메모리 24GB를 쓰므로 ML(얼굴·검색) 메모리에 상한을 둡니다
  systemd.services.immich-machine-learning.serviceConfig.MemoryMax = "3G";

  # ── 외부 접속 (Tailscale) ─────────────────────────────
  # 적용 후 서버에서 한 번 `sudo tailscale up`으로 로그인합니다.
  # 휴대폰 앱 주소: http://wally:2283 (MagicDNS) 또는 http://<서버 100.x 주소>:2283
  services.tailscale = {
    enable = true;
    openFirewall = true;
  };

  # ── 백업 (/hdd-2 → /hdd-1) ────────────────────────────
  # 썸네일·변환 영상은 다시 만들 수 있으므로 빼고 원본과 DB 덤프(backups/)만 복사합니다.
  # --delete로 원본과 맞추지만, Immich 휴지통(30일)을 비우기 전까지는 원본이 남아 있으므로
  # 실수로 지운 사진은 그 사이에 휴지통에서 되살립니다.
  # /hdd-1은 NTFS라 소유자·권한을 옮기지 않습니다(-rt).
  systemd.services.immich-backup = {
    description = "Immich 원본과 DB 덤프를 /hdd-1로 복사";
    unitConfig.RequiresMountsFor = [
      mediaLocation
      "/hdd-1"
    ];
    serviceConfig = {
      Type = "oneshot";
      Nice = 19;
      IOSchedulingClass = "idle";
    };
    script = ''
      mkdir -p ${backupLocation}
      ${pkgs.rsync}/bin/rsync -rt --delete \
        --exclude /thumbs/ \
        --exclude /encoded-video/ \
        ${mediaLocation}/ ${backupLocation}/
    '';
  };
  # Immich의 DB 덤프(기본 매일 02:00, 서버 시간대 UTC) 뒤에 돌립니다
  systemd.timers.immich-backup = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "*-*-* 03:30:00";
      Persistent = true;
    };
  };

  # /hdd-1은 Samba 게스트 공유([ExternalDrive])라서 사본 폴더는 공유에서 막습니다
  services.samba.settings.ExternalDrive."veto files" = "/immich-backup/";
}
