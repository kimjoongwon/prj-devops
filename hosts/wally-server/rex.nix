# Rex 터미널 서버 (https://www.superlogical.com/rex/docs/linux/installation)
# 개인(personal) 모드: Mac의 Rex 앱이 ssh://wally@wally-server 로 붙으면
# wally 계정으로 서버가 자동으로 뜹니다. 별도 시스템 서비스는 두지 않습니다.
{ pkgs, rex, ... }:
{
  # SSH 비대화형 셸에서도 찾을 수 있도록 시스템 PATH(/run/current-system/sw/bin)에 설치
  environment.systemPackages = [ rex.packages.${pkgs.stdenv.hostPlatform.system}.default ];

  # 로그아웃(SSH 연결 끊김) 뒤에도 wally의 사용자 프로세스를 남겨 Rex 세션이 유지되게 합니다
  users.users.wally.linger = true;
}
