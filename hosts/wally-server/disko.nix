# NVMe SSD 한 개만 지우고 다시 나눕니다.
# HDD 두 개(/hdd-1 영상, /hdd-2 백업)는 여기서 다루지 않으므로 설치 중에도 건드리지 않습니다.
{
  disko.devices.disk.main = {
    type = "disk";
    # 장치 이름(sda 등)은 부팅마다 바뀔 수 있어 고유 ID로 고정합니다
    device = "/dev/disk/by-id/nvme-SHPP41-2000GM_SJD3N447811603A5Q";
    content = {
      type = "gpt";
      partitions = {
        ESP = {
          size = "1G";
          type = "EF00";
          content = {
            type = "filesystem";
            format = "vfat";
            mountpoint = "/boot";
            mountOptions = [ "umask=0077" ];
          };
        };
        root = {
          size = "100%";
          content = {
            type = "filesystem";
            format = "ext4";
            mountpoint = "/";
          };
        };
      };
    };
  };
}
