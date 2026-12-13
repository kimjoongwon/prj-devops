# AI 코딩 CLI: Claude Code, Gemini CLI (nixpkgs 버전을 따라감)
# 로그인은 각자 처음 실행할 때 브라우저 인증으로 합니다(키는 이 저장소에 두지 않음)
{ lib, pkgs, ... }:
{
  # claude-code는 unfree 라이선스라 이 패키지만 허용합니다
  nixpkgs.config.allowUnfreePredicate = pkg: builtins.elem (lib.getName pkg) [ "claude-code" ];

  environment.systemPackages = with pkgs; [
    claude-code
    gemini-cli
  ];
}
