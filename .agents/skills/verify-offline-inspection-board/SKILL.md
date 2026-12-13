---
name: verify-offline-inspection-board
description: Verify the offline-inspection-board worker web form and supervisor board with Playwright and PostgreSQL. Use for offline saves, lost post-commit responses, application retries, corrections, and live board updates.
---

# 오프라인 현장 점검 보드 검증

저장소 루트에서 Bash를 열고 아래 절차를 실행한다. Go 버전은 `go.mod` (현재 1.27.5), Bun 버전은 `web/package.json` (현재 1.4.5)을 따른다. Node.js 24 이상, Docker, Chromium 실행에 필요한 시스템 라이브러리가 필요하다.

## Launch

별도 Bash 세션에서 아래 블록들을 순서대로 실행한다. Docker가 고른 로컬 포트에 이번 실행 전용 PostgreSQL 17 컨테이너를 띄운다. Playwright와 Go는 이 컨테이너에 각자 이름이 고유한 테스트 DB를 만들고 스키마와 데모 데이터를 초기화한다. Playwright는 빌드한 앱을 기본 `127.0.0.1:18091`과 `127.0.0.1:18092`에서 띄운다. 첫 번째 포트에만 장애 주입이 켜진다. 포트가 사용 중이면 실행 전에 `E2E_PORT`를 비어 있는 연속 두 포트의 첫 번째 값으로 지정한다.

```bash
set -euo pipefail
export OIB_EVIDENCE="$(mktemp -d "${TMPDIR:-/tmp}/oib-verification.XXXXXXXX")"
printf 'Evidence directory: %s\n' "$OIB_EVIDENCE"
git rev-parse HEAD | tee "$OIB_EVIDENCE/commit.txt"
git status --porcelain | tee "$OIB_EVIDENCE/checkout.txt"

bun install --cwd web --frozen-lockfile
bun run --cwd web playwright install chromium

oib_docker=(docker)
if ! docker info >/dev/null 2>&1; then
  oib_docker=(sudo -n docker)
fi
oib_pg="$("${oib_docker[@]}" run --rm -d -p 127.0.0.1::5432 \
  -e POSTGRES_PASSWORD=dev -e POSTGRES_DB=oib postgres:17)"
cleanup_oib_postgres() {
  "${oib_docker[@]}" logs "$oib_pg" >"$OIB_EVIDENCE/postgres.log" 2>&1 || true
  "${oib_docker[@]}" stop "$oib_pg" >/dev/null
}
trap cleanup_oib_postgres EXIT
export TEST_DATABASE_URL="postgres://postgres:dev@$("${oib_docker[@]}" port "$oib_pg" 5432/tcp)/oib?sslmode=disable"
for attempt in {1..30}; do
  if "${oib_docker[@]}" exec "$oib_pg" pg_isready -h 127.0.0.1 -U postgres -d oib; then
    break
  fi
  sleep 1
done
```

Chromium 실행에 시스템 라이브러리가 빠져 있으면 CI와 같은 `bun run --cwd web playwright install --with-deps chromium`으로 준비한다.

## Doctor

새 컨테이너 또는 DB 연결이 의심스러울 때 이 읽기 전용 조회를 실행한다. `oib|17.x|t` 형식이면 데모 DB가 준비된 상태다. 앱의 준비 상태는 Playwright가 두 서버의 `/`를 확인하고, 테스트가 직원 로그인·설비 세 대와 별도 감독자 세션의 `실시간 연결됨`을 확인하면서 검증한다.

```bash
"${oib_docker[@]}" exec -e PGPASSWORD=dev "$oib_pg" psql -X -h 127.0.0.1 -U postgres -d oib -At -v ON_ERROR_STOP=1 \
  -c "SELECT current_database(), current_setting('server_version'), NOT EXISTS (SELECT FROM pg_database WHERE datname ~ '^oib_(e2e|test)_');" \
  | tee "$OIB_EVIDENCE/doctor.txt"
```

## Drive

핵심 흐름은 [오프라인 저장과 재전송](features/offline-sync.md)에 있다. 직원으로 `P-12 냉각수 펌프`를 이상으로 저장하고 연결을 복구한다. Playwright가 응답 한 번을 잃도록 설정하는 동안 감독자 보드에는 별도 컨텍스트로 접속한다. 기존 Go 테스트도 실행해 중복 재전송 전후의 DB 행과 접수 시각을 SQL로 교차 확인한다. 다른 흐름은 [기능 목록](features/README.md)에서 고른다.

```bash
bun run --cwd web test:e2e inspection.spec.ts \
  -g '저장 직후 응답이 끊겨도 재시도한 점검 한 건만 보드에 접수된다' \
  --trace on --output "$OIB_EVIDENCE/playwright" 2>&1 | tee "$OIB_EVIDENCE/playwright.log"
go test -count=1 -run '^TestDroppedInspectionResponse$' -v ./cmd/server 2>&1 | tee "$OIB_EVIDENCE/go.log"
```

## Evidence

`$OIB_EVIDENCE/playwright`의 `offline-sync.json`을 확인한다. `trace.zip`은 `bun run --cwd web playwright show-trace <trace.zip 경로>`로 열 수 있다. 트레이스에 직원의 입력과 네트워크 기록, 감독자 보드의 화면이 남는다.

- 직원의 IndexedDB는 오프라인에서 `pending`이다. 연결을 복구하면 앱 페이지의 실제 `fetch` 호출 → `net::ERR_EMPTY_RESPONSE`로 실패 → 같은 URL과 본문으로 두 번째 `fetch` 호출 순서가 기록된다. 서버 로그는 같은 ID로 `dropped → 200`이다.
- 첫 `fetch`의 실제 실패를 앱에 전달하기 직전 읽기 전용 조회로 최초 접수를 담는다. `firstReception`과 `finalReception`의 SQL 기반 전체 행 수는 둘 다 `beforeCount + 1`이며, 대상 ID의 보드 API 행은 한 건이고 접수 시각도 같다.
- 최초 `receivedAt` 원문은 재전송 영수증, 직원 IndexedDB의 `synced`, 감독자 보드의 한 행에 있는 `time[datetime]`과 일치한다. 보드의 `reloads`는 0이다. Go 로그에 `TestDroppedInspectionResponse`의 `PASS`가 남는다.

실패하면 종료 코드, Playwright 로그와 트레이스, 생성된 JSON을 보존한다. 보고에 커밋, 실행한 시나리오, 관측값, 검증하지 않은 환경이나 경로를 포함한다.

```bash
find "$OIB_EVIDENCE/playwright" \( -name offline-sync.json -o -name trace.zip \) -type f -print
```

## Cleanup

Playwright가 두 Go 서버를 종료하고 생성한 DB를 지운다. Go 테스트도 자체 DB를 삭제한다. 아래 쿼리에서 남은 테스트 DB는 `0`이어야 한다. 컨테이너를 정리한 뒤에도 증거는 `$OIB_EVIDENCE`에 남는다. 도중에 실패해도 Bash의 `EXIT` 트랩이 이번 컨테이너를 정리한다.

```bash
"${oib_docker[@]}" exec -e PGPASSWORD=dev "$oib_pg" psql -X -h 127.0.0.1 -U postgres -d oib -At -v ON_ERROR_STOP=1 \
  -c "SELECT count(*) FROM pg_database WHERE datname ~ '^oib_(e2e|test)_';" \
  | tee "$OIB_EVIDENCE/remaining-databases.txt"
cleanup_oib_postgres
trap - EXIT
find "$OIB_EVIDENCE" -type f -print
```
