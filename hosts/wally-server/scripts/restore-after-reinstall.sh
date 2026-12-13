#!/usr/bin/env bash
# NixOS 설치가 끝난 뒤 wally-server에서 실행합니다.
#   sudo bash restore-after-reinstall.sh
#
# /hdd-2/backup에 있는 데이터를 SSD로 되돌리고 클러스터 VM을 켭니다.
set -euo pipefail
# systemd-run 등으로 실행하면 NixOS에서는 PATH가 비어 있으므로 시스템 경로를 직접 잡습니다
export PATH=/run/wrappers/bin:/run/current-system/sw/bin:${PATH:-}

SRC=/hdd-2/backup

if [[ $EUID -ne 0 ]]; then
  echo "root 권한이 필요합니다: sudo bash $0" >&2
  exit 1
fi
[[ -f $SRC/BACKUP_DONE_AT ]] || { echo "$SRC에 완료된 백업이 없습니다." >&2; exit 1; }
echo "백업 시각: $(cat "$SRC/BACKUP_DONE_AT")"

# uid·gid가 Ubuntu와 같아야 파일 소유자가 그대로 맞습니다
[[ $(id -u wally) == 1000 && $(id -g wally) == 1000 ]] || { echo "wally의 uid/gid가 1000이 아닙니다." >&2; exit 1; }

systemctl stop vagrant-k8s.service nfs-server.service || true

echo "되돌리기: /home/wally"
rsync -aHAX --numeric-ids --info=progress2 "$SRC/home/wally/" /home/wally/
echo "되돌리기: /export/k8s"
rsync -aHAX --numeric-ids --info=progress2 "$SRC/export/k8s/" /export/k8s/

# VirtualBox가 7.0 → 7.2로 바뀌었으므로 VM 등록 상태를 확인합니다
echo
echo "== VirtualBox VM 목록"
sudo -u wally VBoxManage list vms

systemctl start nfs-server.service
echo "VM 3대를 켭니다 (최대 15분)..."
systemctl start vagrant-k8s.service
systemctl --no-pager status vagrant-k8s.service | head -5

echo
echo "== 쿠버네티스 노드"
sudo -u wally kubectl get nodes -o wide || echo "kubectl 확인 실패: VM 부팅이 끝난 뒤 다시 확인하세요."
