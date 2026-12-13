{
  description = "집 서버(wally-server) NixOS 설정";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Rex 터미널(Superlogical). 릴리스 바이너리를 담은 공식 flake, stable 채널
    rex.url = "https://pkgs.superlogical.com/rex/nix/stable.tar.gz";
  };

  outputs =
    { nixpkgs, disko, rex, ... }:
    {
      nixosConfigurations.wally-server = nixpkgs.lib.nixosSystem {
        specialArgs = { inherit rex; };
        modules = [
          disko.nixosModules.disko
          ./disko.nix
          ./hardware-configuration.nix
          ./configuration.nix
          ./rex.nix
          ./ai-cli.nix
        ];
      };
    };
}
