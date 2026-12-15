# 개인 실습 01. FK를 걸 때는 FK 컬럼 인덱스도 함께 만든다

> 인턴십 업무가 아니라 개인 실습입니다. Docker의 Oracle 21c XE(21.3)에서 측정했고, 다른 버전에서는 확인하지 않았습니다.

## 왜 해 봤나

[MLWEB](https://github.com/Youngjinni/MLWEB)을 만들 때 부모 행을 지우면 자식 테이블이 잠긴다는 이유로 FK를 걸지 않았습니다. 그 락이 FK 컬럼에 인덱스가 없을 때의 문제인지, 인덱스를 만들면 해결되는지 직접 확인했습니다.

## 실험

게시글 1,000건(부모)과 댓글 10만 건(자식)을 FK로 연결했습니다. Oracle은 PK에는 인덱스를 자동으로 만들지만(쓸 수 있는 인덱스가 있으면 그것을 사용) **FK 컬럼에는 만들지 않습니다.** 그래서 처음에는 댓글의 `post_id`에 인덱스가 없습니다.

세 작업은 서로 다른 글을 다룹니다.

| 세션 | 작업 |
|---|---|
| A | 2번 글의 댓글을 수정하고 커밋하지 않음. 약 14초에 롤백 |
| B | 약 4초에, 댓글이 없는 900번 글을 삭제 |
| C | 약 6초에, 3번 글에 새 댓글 추가 |

## 결과 (각 3회)

| FK 인덱스 | 실행한 세션 | B 게시글 삭제 | C 댓글 추가 |
|---|---|---|---|
| 없음 | B만 | 0.01초 이내 | - |
| 없음 | A + C | - | 0.01초 이내 |
| **없음** | **A + B + C** | **9.59~9.73초** | **7.58~7.63초** |
| 있음 | A + B + C | 0.01초 이내 | 0.01초 이내 |

- B 혼자일 때는 인덱스가 없어도 바로 끝났습니다. 느린 쿼리가 아니라, 한 사람이 커밋하기 전에 다른 사람이 들어왔을 때 생기는 **동시성 문제**입니다.
- B가 없으면 A와 C는 서로 기다리지 않았습니다. B가 끼어들면서 C까지 멈췄습니다.

멈춰 있는 동안 조회한 결과입니다(`watch.sql`). A는 288, B는 280, C는 58번 세션입니다.

```
SID  BLOCKED_BY  EVENT                 WANTS         ON_TABLE     SQL_TEXT
280         288  enq: TM - contention  4 공유(S)     LAB_COMMENT  delete from lab_post where post_id=900
 58         280  enq: TM - contention  3 수정용(RX)  LAB_COMMENT  insert into lab_comment values (200001, ...
```

인덱스를 만든 뒤에는 같은 시점에 기다리는 세션이 없었습니다.

## 왜 이렇게 되나

1. 게시글을 지울 때 Oracle은 남은 댓글이 있는지 확인합니다. FK 컬럼에 인덱스가 없으면 이때 댓글 **테이블에 공유 락**을 요청합니다.
2. 이 락은 댓글을 수정 중인 A와 함께 잡을 수 없어서 B가 기다립니다.
3. 뒤에 온 C는 B 뒤에 줄을 섭니다. 관계없는 글에 댓글을 쓰는 사용자까지 멈춥니다.
4. 인덱스가 있으면 해당 글의 댓글만 찾아 확인할 수 있어서 이 공유 락이 필요 없습니다.

## 결론

- 앞으로 FK를 걸 때는 **FK 컬럼 인덱스도 함께 만들겠습니다.** 특히 부모 행을 지우거나 부모 키를 바꾸는 테이블은 먼저 확인하겠습니다.
- FK를 빼면 이 락은 피하지만, 부모 없는 데이터(고아 데이터)를 DB가 막아 주지 못합니다. FK와 인덱스를 함께 두면 데이터를 지키면서 이번 같은 대기를 피할 수 있습니다.
- 인덱스도 INSERT·UPDATE·DELETE 때 관리 비용이 듭니다. 부모를 지우거나 키를 바꾸는 일이 없고 조인에도 쓰지 않는다면 꼭 필요한지 따져 봅니다.

## 다시 해 보기

스크립트는 [lab/fk_lock](lab/fk_lock)에 있습니다. 이 저장소 폴더에서 PowerShell로 실험용 컨테이너를 만듭니다(처음 한 번만).

```powershell
docker run -d --name fk-lock-lab -e ORACLE_RANDOM_PASSWORD=yes -e NLS_LANG=AMERICAN_AMERICA.AL32UTF8 -v "${PWD}/lab/fk_lock:/lab:ro" gvenzl/oracle-xe:21-slim
```

`docker logs -f fk-lock-lab`에 `DATABASE IS READY TO USE!`가 나오면 Ctrl+C로 나온 뒤, 창 4개에서 각각 접속합니다.

```powershell
docker exec -it -w /lab fk-lock-lab sqlplus / as sysdba
```

1. 확인 창: `@00_setup.sql`
2. A 창: `@a_update_comment.sql` (커밋하지 않은 채로 둠)
3. B 창: `@b_delete_post.sql`, C 창: `@c_insert_comment.sql` → 둘 다 멈춤
4. 확인 창: `@watch.sql` → 누가 누구를 기다리는지 확인
5. A 창: `rollback;` → B와 C가 풀림
6. 확인 창: `@add_index.sql` 실행 뒤 2~5번을 반복하면 멈추지 않음

손으로 실행하면 기다리는 시간은 A를 언제 롤백하는지에 따라 달라집니다.
