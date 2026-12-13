---
name: verify-inspection-tla
description: 오프라인 점검 PUT의 재시도 ID, 커밋 후 응답 유실, 동시 삽입 제약을 변경하거나 검토할 때 TLA+와 TLC로 중복 저장 여부와 복구 경로를 확인한다.
---

[모델과 구현 대응표](../../../formal/retry/README.md)를 현재 코드와 대조한다.
특히 재시도 때 ID와 본문이 유지되는지, 충돌 뒤 재조회하는지, 두 유일성 규칙이 계속 적용되는지 확인한다.

저장소 루트에서 Java와 공식 v1.7.4 JAR로 실행한다. 이미 있다면 `TLA2TOOLS`에 해당 경로를 지정하고 마지막 명령만 실행한다.

```bash
export TLA2TOOLS="$(mktemp -d)/tla2tools.jar"
curl -fsSL https://github.com/tlaplus/tlaplus/releases/download/v1.7.4/tla2tools.jar -o "$TLA2TOOLS"
formal/retry/check.sh
```

스크립트는 SHA-256을 확인하고 임시 디렉터리에서 TLC를 실행한다. 아래 세 결과가 모두 맞아야 종료 코드가 0이다.

- `Retry`는 `NoDuplicates` 위반 없이 탐색을 끝낸다.
- `Recovery`는 `NoRecovery`의 반례를 찾는다. 201 유실 → 재전송 → 200 수신 순서와 마지막 `rows` 한 건을 확인한다.
- `WithoutUnique`는 `NoDuplicates`의 반례를 찾는다. 두 요청이 모두 삽입을 결정한 뒤 같은 ID가 두 번 커밋되는지 확인한다.

정상 탐색의 생성 상태 수와 고유 상태 수를 구분해 기록한다. 반례 탐색은 위반을 발견하면 멈춘다.
