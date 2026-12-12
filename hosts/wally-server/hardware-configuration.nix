# 설치할 때 nixos-anywhere의 --generate-hardware-config 옵션이 이 파일을 실제 장비 기준으로 덮어씁니다.
# 아래는 덮어쓰기 전에도 평가가 되도록 둔 기본값입니다(ASRock A520M-ITX/ac, Ryzen 5 PRO 4650G).
{ modulesPath, ... }:
{
  imports = [ (modulesPath + "/installer/scan/not-detected.nix") ];

  boot.initrd.availableKernelModules = [
    "nvme"
    "xhci_pci"
    "ahci"
    "usbhid"
    "usb_storage"
    "sd_mod"
  ];

  hardware.enableRedistributableFirmware = true;
  hardware.cpu.amd.updateMicrocode = true;

  nixpkgs.hostPlatform = "x86_64-linux";
}
