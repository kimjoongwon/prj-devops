#!/usr/bin/env bash
# 클러스터 VM 3대를 VirtualBox에서 KVM(libvirt)으로 옮깁니다. (2026-12-13)
#
# 서버에서 root로, SSH가 끊겨도 계속되도록 systemd 작업으로 실행합니다.
#   rsync -a --delete --exclude .git ./ wally-server:/home/wally/nixos-config/
#   ssh -t wally-server 'sudo systemd-run --unit=kvm-migrate --property=StandardInput=null /run/current-system/sw/bin/bash /home/wally/nixos-config/scripts/migrate-to-kvm.sh'
#   journalctl -fu kvm-migrate
#
# 순서
#  1. 새 설정(KVM, br0 브리지)을 미리 빌드합니다. 여기까지는 서비스가 멈추지 않습니다.
#  2. VirtualBox VM을 정상 종료합니다 (prod·stg 중단 시작).
#  3. VM 디스크(vmdk·vdi)를 /var/lib/libvirt/images의 qcow2로 바꿉니다. 원본은 지우지 않습니다.
#  4. 새 설정으로 전환합니다. 네트워크가 br0로 바뀌며 SSH가 잠깐 끊깁니다.
#     공유기(192.168.0.1)에 닿지 않으면 이전 설정으로 자동으로 되돌리고 VirtualBox VM을 다시 켭니다.
#  5. k8s-vms 서비스가 KVM VM 3대를 켜고, 각 VM의 LAN 주소가 응답하는지 확인합니다.
set -euo pipefail
export PATH=/run/wrappers/bin:/run/current-system/sw/bin:${PATH:-}

CONFIG=/home/wally/nixos-config
VBOX="/home/wally/VirtualBox VMs"
IMG=/var/lib/libvirt/images
PROFILE=/nix/var/nix/profiles/system

declare -A SRC=(
  [k8s-control-plane]="$VBOX/prj-vagrant-k8s_control-plane_1737130285099_75643/debian-12.6-amd64-disk001.vmdk"
  [k8s-node-01]="$VBOX/prj-vagrant-k8s_node-01_1737130492863_42260/debian-12.6-amd64-disk001.vmdk"
  [k8s-node-02]="$VBOX/prj-vagrant-k8s_node-02_1773834207254_17475/debian-12.6-amd64-disk001-512g.vdi"
)
LAN_IPS=(192.168.0.10 192.168.0.11 192.168.0.12)

log() { echo "== $(date -u +%H:%M:%S) $*"; }

[ "$(id -u)" -eq 0 ] || { echo "root로 실행해야 합니다."; exit 1; }
for name in "${!SRC[@]}"; do
  [ -f "${SRC[$name]}" ] || { echo "VM 디스크가 없습니다: ${SRC[$name]}"; exit 1; }
done
free_gb=$(df -BG --output=avail / | tail -1 | tr -dc 0-9)
[ "$free_gb" -ge 650 ] || { echo "SSD 여유 공간이 부족합니다: ${free_gb}G (650G 이상 필요)"; exit 1; }

log "1/5 새 설정을 빌드합니다 (서비스 영향 없음)"
NEW=$(nix build --no-link --print-out-paths "path:$CONFIG#nixosConfigurations.wally-server.config.system.build.toplevel")
QEMU_IMG="$(nix build --no-link --print-out-paths "path:$CONFIG#nixosConfigurations.wally-server.pkgs.qemu-utils")/bin/qemu-img"
PREV=$(readlink -f "$PROFILE")
log "이전 설정: $PREV"
log "새 설정:   $NEW"

rollback() {
  log "!! 새 설정에서 공유기에 닿지 않습니다. 이전 설정으로 되돌립니다"
  nix-env -p "$PROFILE" --set "$PREV"
  "$PREV/bin/switch-to-configuration" switch || true
  modprobe vboxdrv && modprobe vboxnetflt && modprobe vboxnetadp || true
  systemctl start vagrant-k8s || true
  log "되돌렸습니다. VirtualBox VM을 다시 켰습니다. KVM 디스크는 $IMG 에 남아 있습니다"
  exit 1
}

log "2/5 VirtualBox VM을 정상 종료합니다 (prod·stg 중단 시작)"
systemctl stop vagrant-k8s
if [ -n "$(sudo -u wally VBoxManage list runningvms)" ]; then
  echo "아직 실행 중인 VM이 있습니다. 멈춥니다."
  sudo -u wally VBoxManage list runningvms
  exit 1
fi

log "3/5 VM 디스크를 qcow2로 바꿉니다"
mkdir -p "$IMG"
for name in k8s-control-plane k8s-node-01 k8s-node-02; do
  dst="$IMG/$name.qcow2"
  if [ -f "$dst" ]; then
    log "$name: 이미 있어서 건너뜁니다"
    continue
  fi
  log "$name: ${SRC[$name]##*/} → $dst"
  "$QEMU_IMG" convert -p -W -m 8 -O qcow2 "${SRC[$name]}" "$dst.part"
  mv "$dst.part" "$dst"
done
"$QEMU_IMG" info "$IMG"/k8s-node-02.qcow2 | grep -E "virtual size|disk size"

# VirtualBox 커널 모듈이 CPU 가상화(AMD-V)를 잡고 있으면 KVM VM이 켜지지 않으므로 내립니다
modprobe -r vboxnetflt vboxnetadp vboxdrv 2>/dev/null || true

log "4/5 새 설정으로 전환합니다 (br0 브리지, libvirt). SSH가 잠깐 끊깁니다"
nix-env -p "$PROFILE" --set "$NEW"
"$NEW/bin/switch-to-configuration" switch || log "전환 중 일부 서비스가 실패했습니다. 네트워크를 먼저 확인합니다"

ok=0
for _ in $(seq 1 30); do
  if ip -4 addr show br0 2>/dev/null | grep -q 192.168.0.97 && ping -c1 -W2 192.168.0.1 >/dev/null 2>&1; then
    ok=1
    break
  fi
  sleep 3
done
[ "$ok" -eq 1 ] || rollback
log "br0 네트워크 정상 (공유기 응답)"

log "5/5 KVM VM을 켭니다"
systemctl restart k8s-vms
virsh -c qemu:///system list --all
for ip in "${LAN_IPS[@]}"; do
  for _ in $(seq 1 60); do
    ping -c1 -W2 "$ip" >/dev/null 2>&1 && break
    sleep 5
  done
  if ping -c1 -W2 "$ip" >/dev/null 2>&1; then
    log "$ip 응답"
  else
    log "!! $ip 응답 없음 (virsh console 또는 VNC로 확인 필요)"
  fi
done
log "끝났습니다. kubectl get nodes 로 노드 상태를 확인합니다"
