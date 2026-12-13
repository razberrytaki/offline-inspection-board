------------------------------- MODULE Retry -------------------------------
EXTENDS Naturals, Sequences

CONSTANT EnforceUnique
VARIABLES phase, rows

Attempts == 1..2
Id == "inspection"

\* 같은 UUID와 본문을 보내는 두 PUT.
Init ==
    /\ phase = <<"idle", "idle">>
    /\ rows = <<>>

SendFirst ==
    /\ phase = <<"idle", "idle">>
    /\ phase' = <<"lookup", "idle">>
    /\ UNCHANGED rows

\* 다른 탭 등이 첫 커밋 전에 같은 pending 기록을 보낼 수 있다.
Overlap ==
    /\ phase[1] \in {"lookup", "insert"}
    /\ phase[2] = "idle"
    /\ phase' = [phase EXCEPT ![2] = "lookup"]
    /\ UNCHANGED rows

Lookup(i) ==
    /\ phase[i] = "lookup"
    /\ phase' = [phase EXCEPT ![i] = IF rows = <<>> THEN "insert" ELSE "replay"]
    /\ UNCHANGED rows

\* INSERT 경합의 승패와 커밋을 한 전이로 묶는다.
\* 충돌 시 새 SELECT에서 같은 해시를 읽으므로 기존 행을 반환한다.
Commit(i) ==
    /\ phase[i] \in {"insert", "replay"}
    /\ LET created == phase[i] = "insert" /\ (~EnforceUnique \/ rows = <<>>)
       IN  /\ rows' = IF created THEN Append(rows, Id) ELSE rows
           /\ phase' = [phase EXCEPT ![i] = IF created THEN "201" ELSE "200"]

LoseCreated(i) ==
    /\ phase[i] = "201"
    /\ phase' = [phase EXCEPT ![i] = "lost"]
    /\ UNCHANGED rows

RetryAfterLoss ==
    /\ phase = <<"lost", "idle">>
    /\ phase' = <<"retried", "lookup">>
    /\ UNCHANGED rows

Deliver(i) ==
    /\ phase[i] \in {"201", "200"}
    /\ phase' = [phase EXCEPT ![i] = IF @ = "201" THEN "ack201" ELSE "ack200"]
    /\ UNCHANGED rows

Done ==
    /\ phase[1] \in {"ack201", "ack200", "lost", "retried"}
    /\ phase[2] \in {"ack201", "ack200", "lost", "idle"}
    /\ phase # <<"lost", "idle">>
    /\ UNCHANGED <<phase, rows>>

Next ==
    \/ SendFirst
    \/ Overlap
    \/ RetryAfterLoss
    \/ \E i \in Attempts : Lookup(i) \/ Commit(i) \/ LoseCreated(i) \/ Deliver(i)
    \/ Done

\* rows는 같은 UUID가 여러 번 들어갈 수 있는 시퀀스다.
NoDuplicates == Len(rows) <= 1

\* 정상 모델에서 이 명제의 반례가 유실 후 재전송의 도달 증거다.
NoRecovery == ~(phase = <<"retried", "ack200">> /\ rows = <<Id>>)
=============================================================================
