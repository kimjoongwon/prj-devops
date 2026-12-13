# AI 코딩 CLI: Claude Code, Antigravity CLI(실행 이름 agy) — nixpkgs 버전을 따라감
# Gemini CLI는 무료·Google AI Pro/Ultra 사용자용으로 Antigravity CLI에 대체되어 넣지 않습니다
# 로그인은 각자 처음 실행할 때 브라우저 인증으로 합니다(키는 이 저장소에 두지 않음)
{ lib, pkgs, ... }:
{
  # 둘 다 unfree 라이선스라 이 패키지들만 허용합니다
  nixpkgs.config.allowUnfreePredicate =
    pkg:
    builtins.elem (lib.getName pkg) [
      "claude-code"
      "antigravity-cli"
    ];

  environment.systemPackages = with pkgs; [
    claude-code
    antigravity-cli
  ];
}
