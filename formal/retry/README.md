# 커밋 직후 응답이 끊긴 점검 PUT

같은 작성자가 유효한 원본 점검 한 건을 같은 UUID와 본문으로 최대 두 번 보낸다.
처음에는 해당 행이 없다. `rows`는 커밋된 ID를 순서대로 담아 같은 값도 두 번 기록할 수 있다.
`NoDuplicates`는 모든 도달 상태에서 그 길이가 1 이하인지 검사한다.

| 전이 | 구현과 가정 |
| --- | --- |
| `SendFirst`, `RetryAfterLoss` | `web/src/routes/+page.svelte`의 `save`가 UUID를 한 번 만든다. `web/src/lib/sync.ts`는 네트워크 오류 때 pending을 유지하고 같은 `record.id`와 `record.payload`로 PUT을 다시 보낸다. |
| `Overlap` | 두 번째 전송이 첫 커밋보다 빠를 수도 있다. Web Locks를 쓸 수 없는 여러 탭 등에서 전송이 겹치는 경우를 허용한다. |
| `Lookup`, `Commit` | `internal/inspection/store.go`의 READ COMMITTED 트랜잭션에서 `findRecord`가 행을 찾으면 동일 해시로 재처리한다. 없으면 삽입을 시도한다. `ON CONFLICT DO NOTHING`과 충돌 후 재조회, 커밋까지의 효과를 한 전이로 묶는다. |
| `LoseCreated`, `Deliver` | `internal/inspection/handler.go`는 커밋 후 생성에 201, 재처리에 200을 보낸다. `cmd/server/faults.go`처럼 201만 유실될 수 있다. 수신한 응답은 `web/src/lib/sync-outcome.ts`가 확인하는 ID와 시각이 유효하다고 가정한다. |

`EnforceUnique`는 [스키마](../../internal/db/schema.sql)의 `inspections.id PRIMARY KEY`와
`UNIQUE (root_id, revision)`이 같은 원본(`root_id = id`, `revision = 0`)의 두 번째 삽입을 막는 효과다.
[대조 설정](WithoutUnique.cfg)은 이 효과 하나만 끈다. 실제로 키 하나만 지우면 다른 키도 중복을 막는다.
순차 재전송은 첫 조회에서 이미 커밋된 행을 찾는다. 반례는 두 요청 모두 빈 결과를 읽은 뒤 각각 삽입하는 경합에서 나온다.

[재현 절차](../../.agents/skills/verify-inspection-tla/SKILL.md)에서 `Recovery.cfg`는 유실 후 재전송으로
200을 받고 한 행만 남는 경로가 존재하는지 검사한다. 모든 요청의 최종 성공, 세 번째 이후 전송,
정정·내용 충돌, DB 장애, 실제 Go 코드와 PostgreSQL의 동작 자체는 검증 범위 밖이다.
