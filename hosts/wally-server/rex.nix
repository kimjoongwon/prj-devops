# Rex 터미널 서버 (https://www.superlogical.com/rex/docs/linux/installation)
# 개인(personal) 모드: Mac의 Rex 앱이 ssh://wally@wally-server(또는 Tailscale 주소)로 붙습니다.
# 부팅하면 wally의 사용자 서비스로 Rex 서버를 띄우고, 그 안에 Claude Remote Control 세션을 만듭니다.
{ lib, pkgs, rex, ... }:
let
  rexPkg = rex.packages.${pkgs.stdenv.hostPlatform.system}.default;
  # 사용자 서비스에는 기본 PATH가 거의 없어서 시스템 경로를 넣어 줍니다
  userPath = "/run/wrappers/bin:/etc/profiles/per-user/wally/bin:/run/current-system/sw/bin";

  # Rex 세션(label) 안에서 원격 조종 CLI를 띄우는 스크립트를 만듭니다.
  # 이미 연결된 세션이 있으면 그대로 두고, 연결 안 된 세션만 정리한 뒤 새로 만듭니다.
  # 작업 폴더 ~/work는 2026-12-13 사용자가 신뢰 폴더로 정했습니다(신뢰 확인이 다시 뜨면 실패로 남김).
  mkRemoteStart =
    {
      label,
      command,
      connected,
      trustPrompt,
      enablePrompt ? null,
    }:
    pkgs.writeShellApplication {
      name = "${label}-remote-start";
      runtimeInputs = [
        rexPkg
        pkgs.coreutils
        pkgs.gawk
        pkgs.gnugrep
        pkgs.getent
      ];
      text = ''
        # Rex 서버가 뜰 때까지 기다림(새 서버를 따로 띄우지 않음)
        for _ in $(seq 60); do rex --autostart=false server status >/dev/null 2>&1 && break; sleep 1; done
        # 부팅 직후 네트워크가 올라올 때까지 기다림
        for _ in $(seq 120); do getent hosts google.com >/dev/null && break; sleep 1; done

        ids=$(rex --autostart=false ls | awk 'NR>1 && $1=="${label}" {print $2}')
        for id in $ids; do
          if timeout 10 rex --autostart=false capture -s "$id" | grep -q "${connected}"; then
            echo "이미 연결된 세션이 있습니다: $id"; exit 0
          fi
          echo "연결되지 않은 세션 정리: $id"
          rex --autostart=false kill "$id"
        done

        mkdir -p "$HOME/work"
        sid=$(rex --autostart=false new ${label} --cwd "$HOME/work" --keep-open -- ${command} | sed -n 's/^session://p')
        echo "Rex 세션 생성: $sid"

        for _ in $(seq 120); do
          screen=$(timeout 10 rex --autostart=false capture -s "$sid" || true)
          if grep -q "${connected}" <<<"$screen"; then echo "원격 조종 연결됨"; exit 0; fi
          if grep -q "${trustPrompt}" <<<"$screen"; then
            echo "폴더 신뢰 확인이 떠 있습니다. Rex로 붙어서 직접 답해 주세요"; exit 1
          fi
          ${lib.optionalString (enablePrompt != null) ''
            if tail -n 3 <<<"$screen" | grep -q "${enablePrompt}"; then
              rex --autostart=false send -s "$sid" $'y\n'
            fi
          ''}
          sleep 1
        done
        echo "2분 안에 연결되지 않았습니다. rex capture -s $sid 로 화면을 확인하세요"; exit 1
      '';
    };

  remoteSessions = {
    # Claude Code Remote Control. 첫 실행의 "Enable Remote Control? (y/n)"에는 y로 답합니다(2026-12-13 사용자 동의)
    claude = mkRemoteStart {
      label = "claude";
      command = "claude remote-control --name wally-server";
      connected = "Connected";
      trustPrompt = "\\[y/N\\] *$";
      enablePrompt = "Enable Remote Control? (y/n) *$";
    };
    # Antigravity CLI 원격 조종(antigravity.google.com에서 이어받기)
    agy = mkRemoteStart {
      label = "agy";
      command = "agy --remote-control";
      connected = "Remote control on";
      trustPrompt = "trust this folder";
    };
  };

  mkRemoteService = label: start: {
    description = "Rex 세션 안에 ${label} 원격 조종 띄우기";
    wantedBy = [ "default.target" ];
    after = [ "rex-server.service" ];
    requires = [ "rex-server.service" ];
    unitConfig.ConditionUser = "wally";
    environment.PATH = lib.mkForce userPath;
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "${start}/bin/${label}-remote-start";
    };
  };
in
{
  # SSH 비대화형 셸에서도 찾을 수 있도록 시스템 PATH(/run/current-system/sw/bin)에 설치
  environment.systemPackages = [ rexPkg ];

  # 로그인하지 않아도 부팅 때 wally의 사용자 서비스가 뜨고, SSH가 끊겨도 세션이 남습니다
  users.users.wally.linger = true;

  systemd.user.services = {
    rex-server = {
    description = "Rex 개인 서버";
    wantedBy = [ "default.target" ];
    unitConfig.ConditionUser = "wally";
    environment.PATH = lib.mkForce userPath;
    serviceConfig = {
      ExecStart = "${rexPkg}/bin/rex server run";
      Restart = "on-failure";
      RestartSec = 5;
    };
    };
  }
  # 서비스 이름은 기존과 맞춰 claude-remote-control, agy-remote-control
  // lib.mapAttrs' (
    label: start: lib.nameValuePair "${label}-remote-control" (mkRemoteService label start)
  ) remoteSessions;
}
