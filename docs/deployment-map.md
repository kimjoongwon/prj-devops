# 배포 연결 지도 — prj-core · prj-devops · prj-deploy

갱신: 2026-12-12. 세 저장소의 형상 소스와 태그 파일을 대조한 기준입니다.
Jenkins 실잡·ArgoCD 라이브 스펙·Harbor 이미지·DNS·Buzz 알림의 현재 상태는 별도 확인이 필요합니다.

## 저장소와 브랜치 책임

| 저장소 | 관리 대상 | 배포 연결 |
|---|---|---|
| prj-core | 앱 코드, Dockerfile, Jenkinsfile | `main`은 prod, `stg`는 stg 빌드 환경 선택 |
| prj-devops | 차트, 환경 values, Application, Jenkins JCasC/DSL | 부모·자식 Application은 `main` 추적 |
| prj-deploy | `prod/<앱>.yaml`, `stg/<앱>.yaml`의 `image.tag` | 양 환경 모두 `main` 추적·범프 |

`stg` 디렉터리와 `stg` 브랜치는 다릅니다. 소스 브랜치 동기화는 이미지 재빌드나 태그 승격을
자동으로 수행하지 않습니다. `prj-devops`의 stg 브랜치에도 같은 형상을 두더라도 ArgoCD의
`targetRevision: main`은 유지됩니다.

ArgoCD는 `prj-devops`의 `values.yaml → values-<env>.yaml → $values/<env>/<앱>.yaml`
순서로 적용합니다. 마지막 파일의 이미지 태그가 배포 상태를 결정합니다. 태그는 **실제 빌드 체크아웃
커밋 SHA 앞 12자**입니다. 현재 선언된 이미지가 Harbor에 있는지는 형상만으로 증명할 수 없습니다.

## 앱·환경 매트릭스

| 앱 | prod 태그/Application | stg 태그/Application | main 자동 라우터 | rollback.sh |
|---|---|---|---|---|
| core-api | ✅ | ✅ | ✅ | prod/stg |
| admin-web | ✅ | ✅ | ✅ | prod/stg |
| idp-api | ✅ | ✅ | ✅ | prod/stg |
| idp-web | ✅ | ✅ | ✅ | prod/stg |
| tool-storybook | ✅ | — | 수동 | prod |

- 태그 소비 앱은 prod 5개, stg 4개입니다. 태그 파일이나 values 파일 하나가 있다는 이유로
  배포 가능한 환경으로 판단하지 않습니다. 차트·Application·태그 파일 쌍을 모두 확인합니다.
- `mailpit-stg`는 stg 전용 테스트 메일함입니다. 공개 이미지를 버전 고정으로 쓰므로 태그 파일과 빌드 잡이 없고, ingress도 없습니다.
  stg `idp-api`의 메일은 모두 여기로 모이며 밖으로 나가지 않습니다(`idp-api/values-stg.yaml`의 `SMTP_*`).
- 범프 스크립트(`update-gitops-image-tag.sh`)와 `rollback.sh`의 앱 allowlist는 위 5개 앱입니다.
  stg에서 tool-storybook은 운영 전용으로 명시적으로 차단합니다.
- 2026-12-12 운영 종료한 앱의 차트·Application·Ingress 경로·Job DSL 잡·prj-deploy 태그 파일은
  모두 삭제되었습니다. 단, prj-core `devops/`에는 해당 앱의 Jenkinsfile·Dockerfile과
  `Jenkinsfile.gitops-update`의 `APP_NAME` 선택지가 남아 있을 수 있습니다. 이 항목은 배포 경로가
  아니며 범프 스크립트에서 거부됩니다. 정리는 prj-core 소유 변경입니다.
- `plate-llm`은 차트만 남아 있습니다. `plate-cache` 차트/Application은 현재 없습니다.
  `prj-docs-web`은 이 배포 경로의 Application·범프·라우터 참조가 없습니다.

## 자동·수동 경로

1. `push-router`는 `kimjoongwon/prj-core`, `refs/heads/main`, 변경 파일이 있는 push만 처리합니다.
   Job DSL의 앱 빌드 잡 5개 중 Storybook을 뺀 4개(core-api·admin-web·idp-api·idp-web)를 경로로 매칭합니다. 매핑은 정적 필터이므로
   관련 Jenkinsfile 변경 등 매칭에서 빠진 경로는 수동 실행이 필요할 수 있습니다.
2. stg 빌드는 해당 잡의 `BRANCH_NAME=stg`, `TRUSTED_DEPLOYMENT=true`로 수동 실행합니다.
   공통 4서비스는 선택 브랜치를 명시적으로 체크아웃하는 Jenkinsfile을 사용합니다.
   잡 정의를 읽는 SCM 브랜치(main)와 빌드할 소스 브랜치(stg)를 구분합니다.
3. 빌드·Harbor push 성공 후 `gitops-prod-image-bump`에 `APP_NAME`, `IMAGE_TAG`,
   `DEPLOY_ENV=prod|stg`를 전달합니다. 잡 이름의 `prod`와 달리 두 환경을 지원합니다.
4. 범프 잡은 public HTTPS로 prj-devops의 스크립트와 prj-deploy 상태를 읽고,
   `prj-deploy-deploy-key`로 prj-deploy main에만 push합니다. GitHub App credential은
   잡 정의의 prj-core 체크아웃에 사용합니다.
5. ArgoCD가 변경을 감지하여 동기화합니다. `Synced+Healthy`·파드 이미지/env·앱 동작·Buzz 도착으로 완료를 판정합니다.

동일 태그를 전달하면 범프는 no-op입니다. 강제 재배포와 같은 의미가 아닙니다.
이전 이미지로 되돌리려면 [롤백 가이드](jenkins-gitops-image-bump.md#롤백)를 따릅니다.

### 운영 Core·IDP의 Rust 전환

- `values-prod.yaml`의 `rust.legacyNodeTag`는 전환 직전의 Node 이미지 한 개를 구분한다. 이 태그에서는 기존 Deployment와 Service를 유지하고 PreSync를 생략한다. 다른 운영 태그에는 Rust API와 `plate-db`가 모두 있어야 한다. 롤백 기간이 끝나면 API 차트 담당이 Node 분기를 제거한다.
- Rust API와 PreSync는 기존 DB 주소 끝의 `?sslmode=no-verify`만 제거하고 `plate-db-server-tls`의 `ca.crt`로 서버 이름과 인증서를 검증한다. 운영 DB는 자체 서명 인증서를 파드 시작 시 복사한다. 전환 및 인증서 갱신 시 실제 DB의 인증서와 Secret이 일치하는지 확인하고 갱신한 인증서를 읽도록 DB와 API의 재시작 순서를 조율한다.
- 두 PreSync는 `idp-api-env-secrets`와 `infra-env-secrets`를 사용한다. 운영 관리자 전화번호는 IDP의 `LOCAL_BOOTSTRAP_ADMIN_PHONE`에서 `BOOTSTRAP_ADMIN_PHONE`으로 전달한다. 최초 전환 전 백업, `plate-db status`, 관리자와 OIDC 클라이언트 설정, 기존 가입 인증 요청과 약관 데이터의 처리 범위를 확인한다.
- 전환 중에는 두 운영 PreSync가 `http://idp-web-prod/auth/interactions/readiness/login`을 요청당 5초, Job당 최대 9분 확인한다. 실패하면 DB를 변경하지 않고 종료한다. ArgoCD 재동기화는 새 Job을 시작한다. IDP Web 전환과 구버전 롤백 기간이 끝나면 API 차트 담당이 이 대기와 Job 재시도 제한을 제거한다.
- 로그인 경로가 준비되면 PreSync에서 `plate-db deploy`를 실행한다. 적용 후 각 API의 `/readyz`, DB의 TLS 세션과 로그인을 확인한다. 기존 태그로 돌아가도 DB 변경은 유지된다. 가입 인증과 약관 스키마가 바뀐 뒤에는 Node 이미지 단독 롤백으로 해당 기능을 복구할 수 없다.

## ArgoCD와 도메인

부모 [`frontend-web-apps`](../environments/argocd/app-of-apps.yaml)는 `*.yaml`을 재귀 포함하며
`directory.exclude`가 없어 prod/stg와 공용 앱을 모두 관리합니다. 환경 제외는 자식 Application
삭제·리소스 prune로 이어질 수 있어 일상적인 활성화 스위치로 사용하지 않습니다.
부모는 부트스트랩 객체이므로 부모 스펙 변경은 Git 반영 외 별도 재적용이 필요합니다.

- prod Ingress: `onjitda.com`의 `/`, `/admin`, `/api`, `/story`, `/storybook`;
  `idp.onjitda.com`은 IDP 전용입니다.
- stg Ingress: `stg.onjitda.com`의 `/`, `/admin`, `/api`; `idp-stg.onjitda.com`은 IDP 전용입니다.
- webhook 우회 경로는 `onjitda.com/api/webhook`(ArgoCD), `/api/jenkins-webhook`(Jenkins GWT),
  `/api/pr-agent`(리뷰 서비스)입니다. 실제 GitHub 등록 URL·응답은 별도 확인합니다.
- ArgoCD 폴링 설정은 `timeout.reconciliation: 60s`입니다. webhook 성공과 배포 완료 시간은 라이브 검증 대상입니다.

## 근거 파일

- [부모 Application](../environments/argocd/app-of-apps.yaml), [자식 Application 디렉터리](../environments/argocd/apps/)
- [Jenkins JCasC·Job DSL](../helm/development-tools/jenkins/values.yaml)의 `app-build-jobs`, `push-router-job`, `gitops-prod-image-bump-job`
- [이미지 범프 스크립트](../scripts/jenkins/update-gitops-image-tag.sh), [롤백 스크립트](../scripts/rollback.sh)
- [prod Ingress](../helm/ingress/values.yaml), [stg Ingress](../helm/ingress/values-stg.yaml), [ArgoCD values](../helm/development-tools/argocd/values.yaml)
- prj-core `devops/Jenkinsfile.{core-api,admin-web,idp-api,idp-web,tool-storybook,gitops-update}`
- prj-deploy `prod/*.yaml`, `stg/*.yaml`
