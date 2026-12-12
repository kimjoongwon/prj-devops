#!/usr/bin/env bash
# NixOS 설치 직전에 Ubuntu(wally-server)에서 실행합니다.
#   sudo bash backup-before-reinstall.sh
#
# 하는 일
#   1. /hdd-2(빈 NTFS)를 ext4(라벨 hdd-2)로 포맷하고 다시 마운트합니다.
#   2. VM 3대를 정상 종료하고 Emby·NFS를 멈춥니다. (이 시점부터 prod·stg 중단)
#   3. SSD의 지킬 데이터를 /hdd-2/backup으로 복사하고 용량을 비교합니다.
# 서비스는 다시 켜지 않습니다. 설치를 취소하면 README의 "되돌리기"를 따르세요.
set -euo pipefail

HDD2_PART=/dev/disk/by-id/ata-WDC_WD40EFZX-68AWUN0_WD-WX52DB1ASPLN-part1
DEST=/hdd-2/backup

if [[ $EUID -ne 0 ]]; then
  echo "root 권한이 필요합니다: sudo bash $0" >&2
  exit 1
fi

# ── 1. /hdd-2 포맷 ────────────────────────────────────
current_fs=$(blkid -o value -s TYPE "$HDD2_PART" || true)
if [[ $current_fs != ext4 ]]; then
  # 비어 있는지 확인합니다 (Windows가 남긴 시스템 폴더만 허용)
  if mountpoint -q /hdd-2; then
    leftover=$(find /hdd-2 -mindepth 1 -maxdepth 1 \
      ! -name '$RECYCLE.BIN' ! -name 'System Volume Information' | head -5)
    if [[ -n $leftover ]]; then
      echo "/hdd-2가 비어 있지 않습니다. 포맷을 멈춥니다:" >&2
      echo "$leftover" >&2
      exit 1
    fi
  fi
  echo "다음 파티션을 ext4로 포맷합니다. 안의 데이터는 모두 지워집니다."
  lsblk -o NAME,SIZE,FSTYPE,MOUNTPOINTS,MODEL "$HDD2_PART"
  read -r -p "계속하려면 FORMAT 을 입력하세요: " answer
  [[ $answer == FORMAT ]] || { echo "취소했습니다."; exit 1; }

  umount /hdd-2 2>/dev/null || true
  mkfs.ext4 -F -L hdd-2 "$HDD2_PART"
  # fstab의 예전 NTFS 줄을 새 라벨 기준으로 바꿉니다
  cp /etc/fstab /etc/fstab.before-hdd2-format
  sed -i 's|^UUID=7CD0B2D9D0B2993A .*|LABEL=hdd-2 /hdd-2 ext4 nofail 0 2|' /etc/fstab
  systemctl daemon-reload
fi
mountpoint -q /hdd-2 || mount /hdd-2
[[ $(findmnt -n -o FSTYPE /hdd-2) == ext4 ]] || { echo "/hdd-2가 ext4로 마운트되지 않았습니다." >&2; exit 1; }

# ── 2. 서비스 정지 ─────────────────────────────────────
echo "VM 3대를 정상 종료합니다 (prod·stg 중단 시작)..."
systemctl stop vagrant-k8s.service
if sudo -u wally VBoxManage list runningvms | grep -q .; then
  echo "아직 켜져 있는 VM이 있습니다. 확인 후 다시 실행하세요:" >&2
  sudo -u wally VBoxManage list runningvms >&2
  exit 1
fi
systemctl stop emby-server.service nfs-server.service smbd.service nmbd.service || true

# ── 3. 복사 ───────────────────────────────────────────
mkdir -p "$DEST"
copy() {
  local src=$1
  echo "복사: $src"
  mkdir -p "$DEST$(dirname "$src")"
  rsync -aHAX --numeric-ids --info=progress2 "$src" "$DEST$(dirname "$src")/"
}
copy /home/wally          # VM 디스크(VirtualBox VMs), Vagrant 상태, 프로젝트, openbao-init 파일
copy /export/k8s          # 클러스터 NFS 데이터
copy /etc                 # 참고용(설정 원본)
copy /var/lib/emby        # 참고용(Jellyfin으로 바꾸므로 되돌리지 않음)
copy /root

# 참고 정보
dpkg --get-selections > "$DEST/dpkg-selections.txt"
sudo -u wally VBoxManage list vms > "$DEST/vbox-vms.txt"
lsblk -o NAME,SIZE,FSTYPE,UUID,LABEL,MOUNTPOINTS > "$DEST/lsblk.txt"
date -u +%FT%TZ > "$DEST/BACKUP_DONE_AT"

# ── 확인 ──────────────────────────────────────────────
echo
echo "== 용량 비교 (원본 / 백업)"
for p in /home/wally /export/k8s; do
  printf '%-14s %s / %s\n' "$p" "$(du -sb "$p" | cut -f1)" "$(du -sb "$DEST$p" | cut -f1)"
done
sync
echo
echo "백업이 끝났습니다: $DEST"
echo "다음 단계: README의 '설치' 절차를 맥에서 실행하세요."
