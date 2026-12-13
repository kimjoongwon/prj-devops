# wally-server NixOS 전환

집 서버(`wally-server`, 192.168.0.97)를 Ubuntu 24.04에서 NixOS 26.11로 바꾸는 설정과 절차입니다.
이 서버는 쿠버네티스 클러스터 VM 3대를 띄우므로 **작업 중에는 onjitda.com prod·stg와 ArgoCD·Jenkins·Harbor·OpenBao·Grafana가 모두 멈춥니다.**

## 결정 사항 (2026-12-12)

| 항목 | 결정 |
|---|---|
| 중단 | 점검 시간을 잡고 클러스터 전체를 내립니다 |
| 백업 | 비어 있던 `/hdd-2`를 ext4(라벨 `hdd-2`)로 포맷해 백업 디스크로 씁니다 |
| 설치 | nixos-anywhere로 원격 설치합니다(kexec) |
| 영상 서버 | Emby 대신 Jellyfin(같은 8096 포트) |

## 옮기는 것

| Ubuntu | NixOS (`configuration.nix`) |
|---|---|
| VirtualBox 7.0 + Vagrant, `vagrant-k8s.service` | VirtualBox 7.2 + Vagrant, 같은 이름의 systemd 서비스 |
| NFS `/export/k8s` | `services.nfs.server`, 포트 4000~4002 고정 |
| Samba `[ExternalDrive]` = `/hdd-1` | `services.samba` |
| Emby 4.8 | Jellyfin |
| cockpit(9090) | `services.cockpit` |
| SSH 22·2222, 키 로그인만 | 같음 |
| DHCP로 받은 192.168.0.97 | 고정 IP 192.168.0.97, 랜카드 이름 `enp3s0`을 MAC으로 고정 |
| 사용자 wally(uid·gid 1000, zsh) | 같음 |

옮기지 않는 것: Homebrew(`/home/linuxbrew`), snap·LXD(인스턴스 없음), 5900 포트에서 대기하던 서비스(정체 미확인).

## 디스크

- `disko.nix`는 **NVMe SSD만** 지우고 나눕니다(by-id로 고정). HDD 두 개는 건드리지 않습니다.
- `/hdd-1`(영상, NTFS)은 Ubuntu와 같은 ntfs-3g로 마운트합니다.
- 인식되지 않는 HDD 2개(SATA ata1~ata4 링크 없음)는 이 작업과 별개로 케이블·BIOS 확인이 필요합니다.

## 절차

### 0. 준비 (점검 전)

1. 맥에 Nix를 설치합니다. nixos-anywhere 실행에만 쓰고, 빌드는 서버에서 합니다(`--build-on remote`).
2. 설정이 평가되는지 확인합니다.
   ```bash
   cd hosts/wally-server
   nix flake lock
   nix eval .#nixosConfigurations.wally-server.config.system.build.toplevel.drvPath
   ```
3. nixos-anywhere가 쓸 수 있도록 서버에서 wally에 비밀번호 없는 sudo를 잠시 엽니다(설치하면 사라집니다).
   ```bash
   echo 'wally ALL=(ALL) NOPASSWD: ALL' | sudo tee /etc/sudoers.d/90-nixos-anywhere
   ```
4. `~/openbao-init-20260318.json`은 백업과 별도로 안전한 곳(OpenBao 문서 절차)에 보관해 두었는지 확인합니다.

### 1. 백업 (점검 시작, 서버에서)

```bash
sudo bash backup-before-reinstall.sh
```

`/hdd-2` 포맷 → VM 3대 정상 종료 → Emby·NFS·Samba 정지 → `/hdd-2/backup`으로 복사합니다.
`/home/wally`가 약 560G(대부분 VM 디스크)라서 HDD 속도로 1시간 안팎 걸립니다. 복원도 비슷하게 걸리므로 전체 중단은 2시간 남짓으로 잡습니다. 마지막에 원본과 백업의 용량을 비교해 보여 줍니다.

### 2. 설치 (맥에서)

```bash
cd hosts/wally-server
nix run github:nix-community/nixos-anywhere -- \
  --flake .#wally-server \
  --generate-hardware-config nixos-generate-config ./hardware-configuration.nix \
  --build-on remote \
  --target-host wally@192.168.0.97
```

kexec로 메모리에 설치 환경을 띄운 뒤 SSD를 지우고 설치합니다. 이 보드에는 원격 콘솔이 없어서 네트워크가 돌아오지 않으면 **현장에서 모니터·키보드로 확인**해야 합니다(USB 설치로 전환).
설치가 끝나면 생성된 `hardware-configuration.nix`를 커밋합니다.

2026-12-12 실제 설치 때는 kexec 직후 SSH가 끊기며 `Kexec failed`로 끝났지만, 서버는 이미 설치 환경(NixOS, root 키 접속)으로 넘어가 있었습니다. 이때는 kexec 단계를 건너뛰고 이어서 진행합니다.

```bash
nix run github:nix-community/nixos-anywhere -- \
  --flake .#wally-server \
  --phases disko,install,reboot \
  --generate-hardware-config nixos-generate-config ./hardware-configuration.nix \
  --build-on remote \
  --target-host root@192.168.0.97
```

설치 뒤 설정을 바꿀 때는 이 폴더를 서버로 복사해 서버에서 적용합니다.

```bash
rsync -a --delete --exclude .git ./ wally-server:/home/wally/nixos-config/
ssh -t wally-server 'cd ~/nixos-config && sudo nixos-rebuild switch --flake "path:$PWD#wally-server"'
```

### 3. 복원 (서버에서)

```bash
ssh wally-server
sudo bash /path/to/restore-after-reinstall.sh
```

`/home/wally`와 `/export/k8s`를 되돌리고 `vagrant-k8s` 서비스로 VM 3대를 켠 뒤 `kubectl get nodes`를 보여 줍니다.

### 4. 확인

- `kubectl get nodes` 3대 Ready, ArgoCD 앱 Synced·Healthy
- https://onjitda.com, https://stg.onjitda.com 응답
- `http://192.168.0.97:8096`에서 Jellyfin 초기 설정 → 라이브러리에 `/hdd-1` 등록
- 맥에서 `smb://192.168.0.97/ExternalDrive` 접속
- wally 비밀번호를 정한 뒤(`sudo passwd wally`) `security.sudo.wheelNeedsPassword`를 `true`로 바꾸고 반영

이후 설정 변경은 맥에서 다음처럼 반영합니다.

```bash
nixos-rebuild switch --flake .#wally-server --target-host wally@192.168.0.97 --build-host wally@192.168.0.97 --sudo
```

## 되돌리기 (설치 전에 멈출 때)

백업만 하고 설치를 취소했다면 Ubuntu에서 서비스를 다시 켭니다.

```bash
sudo systemctl start nfs-server smbd nmbd emby-server vagrant-k8s
```

설치 후 문제가 생기면 `/hdd-2/backup`에 Ubuntu 시절 `/home/wally`, `/export/k8s`, `/etc`, `/var/lib/emby`, `/root`가 그대로 남아 있습니다.

## 사진 서버 (Immich, 2026-12-13)

`immich.nix`에 있습니다. 재부팅 없이 `nixos-rebuild switch`로 적용되며 쿠버네티스 VM에는 영향이 없습니다.

| 항목 | 결정 |
|---|---|
| 방식 | NixOS `services.immich` (호스트에 직접, k8s 아님) |
| 원본 | `/hdd-2/immich` (마운트가 없으면 서비스가 켜지지 않음) |
| DB·캐시 | NVMe (`/var/lib/postgresql`, `/var/cache/immich`) |
| 외부 접속 | Tailscale. 공유기 포트는 열지 않음 |
| 백업 | 매일 03:30(UTC) `immich-backup.timer`가 `/hdd-1/immich-backup`으로 원본과 DB 덤프(`backups/`)를 복사. 썸네일·변환 영상 제외. Samba 공유에서는 이 폴더를 막음 |
| ML 메모리 | 상한 3G |

### 처음 적용 뒤 한 번만

1. 서버에서 Tailscale 로그인: `sudo tailscale up` → 나온 주소를 브라우저로 열어 로그인
2. `http://192.168.0.97:2283`에서 관리자 계정 생성
3. 관리 → 설정 → 영상 변환 → 하드웨어 가속을 VAAPI로
4. 관리 → 설정 → 스토리지 템플릿을 켜서 연/월 폴더로 정리
5. 휴대폰 Tailscale 앱 로그인 후, Immich 앱 서버 주소에 `http://wally:2283` 입력 → 백업 켜기

### 확인

```bash
systemctl status immich-server immich-machine-learning
systemctl list-timers immich-backup
sudo systemctl start immich-backup && ls /hdd-1/immich-backup
```

### 복구

`/hdd-1/immich-backup`을 `/hdd-2/immich`로 되돌린 뒤, `backups/`에 있는 가장 최근 DB 덤프로 DB를 복원합니다(Immich 문서의 백업·복원 절차).
