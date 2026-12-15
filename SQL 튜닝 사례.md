DBA 인턴십 중 다룬 쿼리 성능 문제와 해결 과정을 정리했습니다.
실제 쿼리와 데이터는 보안상 가져올 수 없어서 **같은 구조로 다시 만들었고**, 아래 실행계획과 수치는 이 재현 환경에서 직접 측정한 값입니다.

- 재현 환경: Oracle Database 21c XE(Docker), 더미 데이터(주식 시세 100만 행, 거래 200만 건, 계좌 10만 개)
- 측정 방법: `/*+ gather_plan_statistics */` 힌트로 실행한 뒤 `DBMS_XPLAN.DISPLAY_CURSOR(null, null, 'ALLSTATS LAST')`로 실제 처리 행 수(A-Rows)·시간(A-Time)·블록 읽기 횟수(Buffers)를 확인
- **블록 읽기(Buffers)란**: Oracle은 데이터를 행이 아니라 블록(여러 행이 담긴 묶음) 단위로 읽습니다. Buffers는 쿼리가 블록을 읽은 횟수이고, 적을수록 일을 덜 한 것입니다.
- 스크립트: [lab/01_setup.sql](lab/01_setup.sql)(테이블·데이터 생성), [lab/02_measure.sql](lab/02_measure.sql)(측정). 시간은 PC와 캐시 상태에 따라 달라지므로 **블록 읽기 횟수를 주된 지표**로 봅니다. 아래 표의 실행시간은 SQL*Plus `Elapsed` 값입니다.

---

## Case 00. 같은 테이블을 반복해서 읽는 쿼리 구조 + 조인 컬럼 인덱스 없음 → 30초 타임아웃

인턴십에서 가장 큰 성과였던 사례입니다. 실제 업무에서는 30초를 넘겨 타임아웃 오류가 나던 쿼리를 2초대로 줄였습니다.

**실제 상황**
- 백엔드에서 `UNION ALL`, 조인, 서브쿼리를 이어 붙여 만드는 쿼리였는데, 그 과정에서 **같은 테이블을 서브쿼리와 조인으로 여러 번 다시 읽는 구조**가 되어 있었습니다.
- 반복해서 읽는 그 테이블의 조인 컬럼에는 인덱스도 없어서, 읽을 때마다 테이블 전체를 훑었습니다.
- 수정할 때는 그 테이블을 **한 번만 읽도록** 쿼리를 정리했습니다. 이 쿼리는 특정 조건에서만 만들어지는 경로라, 다른 화면에 영향을 주지 않고 그 부분만 바꿀 수 있었습니다.

**재현에서 단순화한 것**: 실제 쿼리는 보안상 가져올 수 없고 구조도 길어서, 핵심 원인인 "같은 테이블을 행마다 반복해서 읽음 + 조인 컬럼 인덱스 없음"만 남겨 스칼라 서브쿼리(값 하나를 돌려주는 서브쿼리. 옵티마이저가 풀어 주지 않으면 바깥 행마다 실행되고, 같은 입력값이면 결과를 캐시함) 형태로 다시 만들었습니다. 아래 수치는 이 재현 예제에서 측정한 값입니다.

### 상황(재현)
지점 하나의 계좌 500개에 대해 최근 3개월 거래 합계를 보여 주는 화면 쿼리.
운영 DB가 Oracle 11g였으므로 재현에서는 `OPTIMIZER_FEATURES_ENABLE('11.2.0.4')` 힌트로 옵티마이저 기능 수준을 11.2.0.4에 맞췄습니다(21c 안에서 기능 수준만 맞춘 것이라 11g를 그대로 재현한 것은 아닙니다).

```sql
-- [AS-IS] 계좌마다 서브쿼리가 한 번씩 실행됨
SELECT a.account_id, a.acct_nm,
       (SELECT SUM(t.txn_amt)
          FROM tune_txn t
         WHERE t.account_id = a.account_id        -- ← 인덱스 없음
           AND t.txn_date >= DATE '2026-01-01') AS sum_amt
  FROM tune_accounts a
 WHERE a.branch_cd = 'B007';
```

```
실행계획 (AS-IS, 실측)
| Id | Operation           | Name          | Starts | A-Rows | A-Time   | Buffers |
|  0 | SELECT STATEMENT    |               |      1 |    500 |          |     353 |
|  1 |  SORT AGGREGATE     |               |    500 |    500 | 00:14:42 |     12M |
|* 2 |   TABLE ACCESS FULL | TUNE_TXN      |    500 |  2,466 | 00:11:17 |     12M | ← 200만 건 전체 읽기 x 500번
|* 3 |  TABLE ACCESS FULL  | TUNE_ACCOUNTS |      1 |    500 |          |     353 |
```

`Starts = 500`이 핵심입니다. 계좌가 500개라서 거래 테이블 전체 읽기를 500번 반복했습니다. 한 번에 약 2만 5천 블록이므로 2만 5천 × 500번으로 계산하면 약 1,250만 회이고, 실행계획에는 **12M(약 1,200만 회)**으로 나옵니다.

### 조치 1: 조인 컬럼에 복합 인덱스 추가

```sql
CREATE INDEX idx_tune_txn_acct_date ON tune_txn (account_id, txn_date);
```
동등 조건(`account_id =`)인 컬럼을 앞에, 범위 조건(`txn_date >=`)인 컬럼을 뒤에 두었습니다.

```
실행계획 (인덱스만 추가, 쿼리 그대로, 실측)
| Id | Operation                     | Name                   | Starts | A-Rows | Buffers |
|  1 |  SORT AGGREGATE               |                        |    500 |    500 |   3,480 |
|  2 |   TABLE ACCESS BY INDEX ROWID | TUNE_TXN               |    500 |  2,466 |   3,480 |
|* 3 |    INDEX RANGE SCAN           | IDX_TUNE_TXN_ACCT_DATE |    500 |  2,466 |   1,014 |
```

서브쿼리는 여전히 500번 실행되지만, 이제 테이블 전체가 아니라 필요한 몇 건만 인덱스로 찾습니다. 한 번에 약 7블록만 읽어서 500번에 3,480회이고, 계좌 테이블 읽기 352회를 더하면 **쿼리 전체는 3,832회**입니다.

### 조치 2: 스칼라 서브쿼리를 조인 + GROUP BY로 재작성

```sql
-- [TO-BE] 합계를 한 번에 구해서 조인
SELECT a.account_id, a.acct_nm, s.sum_amt
  FROM tune_accounts a
  LEFT JOIN (SELECT t.account_id, SUM(t.txn_amt) AS sum_amt
               FROM tune_txn t
              WHERE t.txn_date >= DATE '2026-01-01'
                AND t.account_id IN (SELECT account_id FROM tune_accounts WHERE branch_cd = 'B007')
              GROUP BY t.account_id) s
    ON s.account_id = a.account_id
 WHERE a.branch_cd = 'B007';
```

합계를 조인으로 구하도록 바꿔도 이 데이터에서는 같은 인덱스를 썼고, 블록 읽기는 4,839회로 조치 1(3,832회)과 비슷했습니다. **이 재현에서 성능을 바꾼 것은 인덱스였습니다.**

### 결과

| 단계 | 문장 전체 블록 읽기(Buffers) | 실행시간(재현, Elapsed) |
|---|---|---|
| AS-IS | 약 1,200만 회 | 14분 43초 |
| 인덱스 추가 | 3,832회 | 1.04초 (물리 읽기 2,466회 기록) |
| 인덱스 + 재작성 | 4,839회 | 0.04초 |

- 실제 업무에서는 30초 이상 → 2초대였습니다. 재현 환경은 데이터 크기와 하드웨어가 달라 시간의 절대값은 다릅니다.
- 인덱스 추가와 재작성 사이의 시간 차이는 캐시 상태를 통제하지 않은 값이라 참고용입니다.

### 덧붙임: 같은 쿼리도 Oracle 버전에 따라 다르게 실행됨
같은 AS-IS 쿼리를 이 환경의 21c 기본 설정으로 돌리면 2.1초였습니다. 옵티마이저가 스칼라 서브쿼리를 해시 조인으로 풀어서(HASH JOIN OUTER + HASH GROUP BY) 거래 테이블을 한 번만 읽었기 때문입니다. 11g에서 느린 쿼리가 새 버전에서는 문제가 안 될 수 있으므로, **운영 DB 버전에서 실행계획을 확인해야** 합니다.

---

## Case 01. 날짜 컬럼 가공으로 인덱스를 못 탐 → Index Range Scan

### 상황
일별 주식 시세 테이블에서 하루치를 조회하는 쿼리가, 거래일 컬럼에 인덱스가 있는데도 느린 문제.

### 원인
인덱스에는 `trade_date`의 **원래 값**이 정렬되어 저장되어 있습니다. 조건에서 컬럼에 `TO_CHAR`를 씌우면 이 조건을 날짜 인덱스의 범위 검색 조건으로 쓸 수 없어서, 옵티마이저가 테이블 전체 읽기를 골랐습니다(Index Suppression).

```sql
-- [AS-IS] 컬럼을 가공 → 인덱스 사용 불가
SELECT *
  FROM tune_stock_history
 WHERE TO_CHAR(trade_date, 'YYYYMMDD') = '20250315';
```

```
실행계획 (AS-IS, 실측)
| Id | Operation          | Name               | A-Rows | A-Time   | Buffers |
|  0 | SELECT STATEMENT   |                    |  1,000 | 00:01.04 |  18,195 |
|* 1 |  TABLE ACCESS FULL | TUNE_STOCK_HISTORY |  1,000 | 00:01.04 |  18,195 | ← 100만 행 전체 읽기
   1 - filter(TO_CHAR(INTERNAL_FUNCTION("TRADE_DATE"),'YYYYMMDD')='20250315')
```

### 조치
컬럼은 그대로 두고, 비교하는 상수 쪽을 "그날 0시 이상, 다음 날 0시 미만" 범위로 바꿨습니다. 힌트 없이 옵티마이저가 스스로 인덱스를 골랐습니다.

```sql
-- [TO-BE] 컬럼은 그대로, 상수를 범위로
SELECT *
  FROM tune_stock_history
 WHERE trade_date >= TO_DATE('20250315', 'YYYYMMDD')
   AND trade_date <  TO_DATE('20250316', 'YYYYMMDD');
```

```
실행계획 (TO-BE, 실측)
| Id | Operation                           | Name                | A-Rows | A-Time   | Buffers |
|  0 | SELECT STATEMENT                    |                     |  1,000 | 00:00.02 |   1,016 |
|  1 |  TABLE ACCESS BY INDEX ROWID BATCHED| TUNE_STOCK_HISTORY  |  1,000 | 00:00.02 |   1,016 |
|* 2 |   INDEX RANGE SCAN                  | IDX_TUNE_TRADE_DATE |  1,000 | 00:00.01 |      16 |
```

| 지표 | AS-IS | TO-BE |
|---|---|---|
| 블록 읽기(Buffers) | 18,195회 | 1,016회 (94% 감소) |
| 실행시간(재현, Elapsed) | 1.11초 | 0.02초 |
| 실행시간(실제 업무) | 3.5초 | 0.1초 |
| Operation | TABLE ACCESS FULL | INDEX RANGE SCAN |

**원칙**: 같은 결과를 내는 조건으로 바꿀 수 있으면 인덱스 컬럼은 가공하지 않고 상수 쪽을 바꿉니다(`TO_CHAR`, `TRUNC`, `SUBSTR` 등). 바꾸기 어렵거나 쿼리를 고칠 수 없는 경우에는 같은 함수로 함수 기반 인덱스를 만드는 방법이 있습니다([인덱스 설계 전략](인덱스%20설계%20전략.md) 2장).

---

## Case 02. "IN을 EXISTS로 바꾸면 빨라진다"는 통념 검증

### 상황
대용량 거래 테이블에서 VIP 계좌의 거래만 고르는 쿼리. 흔히 "IN은 서브쿼리 결과를 전부 만들고, EXISTS는 하나 찾으면 멈추니 더 빠르다"고 하는데, 실제로 그런지 실행계획으로 확인했습니다.

```sql
-- IN
SELECT txn_id, txn_amt FROM tune_txn t
 WHERE account_id IN (SELECT account_id FROM tune_vip);

-- EXISTS
SELECT txn_id, txn_amt FROM tune_txn t
 WHERE EXISTS (SELECT 1 FROM tune_vip v WHERE v.account_id = t.account_id);
```

### 결과: 두 쿼리의 실행계획이 같음

```
실행계획 (IN, EXISTS 모두 동일, 실측)
| Id | Operation             | Name     | A-Rows | Buffers |
|  0 | SELECT STATEMENT      |          | 20,000 |  25,026 |  (IN 첫 실행만 25,027)
|* 1 |  HASH JOIN RIGHT SEMI |          | 20,000 |  25,026 |
|  2 |   TABLE ACCESS FULL   | TUNE_VIP |  1,000 |       6 |
|  3 |   TABLE ACCESS FULL   | TUNE_TXN |  2,000K|  25,020 |
```

- 옵티마이저가 IN 서브쿼리도 풀어서(Subquery Unnesting) **세미조인**(짝이 여러 개여도 바깥 행을 한 번만 돌려주는 조인)으로 바꿉니다. 그래서 IN과 EXISTS가 같은 계획(Plan hash 동일)이 되었고, 블록 읽기도 25,026~25,027회로 같았습니다. 시간도 어느 한쪽이 일관되게 빠르지 않았습니다.
- 거래 테이블에 `(account_id, txn_date)` 인덱스를 만든 뒤에도 계획은 그대로였습니다. 옵티마이저가 2만 건을 인덱스로 하나씩 찾는 것보다 전체를 한 번 읽는 쪽을 골랐습니다.
- **결론**: 성능 문제는 IN/EXISTS 표기보다 실행계획(조인 방식, 인덱스, 반환 건수)을 보고 판단해야 합니다.

### 실제로 차이가 나는 곳: NOT IN과 NULL
부정형에서는 두 표현의 **결과가 달라질 수 있습니다.** VIP 테이블에 `account_id`가 NULL인 행이 하나 섞이면:

```sql
SELECT COUNT(*) FROM tune_accounts a
 WHERE a.account_id NOT IN (SELECT account_id FROM tune_vip);              -- NULL 없을 때 99,000 → NULL 1건 추가 후 0

SELECT COUNT(*) FROM tune_accounts a
 WHERE NOT EXISTS (SELECT 1 FROM tune_vip v WHERE v.account_id = a.account_id); -- 99,000 → 99,000
```

목록에 NULL이 있으면, 목록과 일치하는 계좌는 `NOT IN`이 거짓(FALSE)이고 일치하지 않는 계좌는 "알 수 없음"(UNKNOWN)이 되어, 결국 한 건도 돌려주지 않습니다. 서브쿼리 컬럼에 NULL이 들어올 수 있으면 `NOT EXISTS`를 쓰거나 서브쿼리에 `WHERE account_id IS NOT NULL`을 붙입니다(이 예제는 바깥 키가 PK라 NULL이 없어서 둘의 결과가 같습니다).

---

## Case 03. 힌트(Hint)를 이용한 옵티마이저 제어

### 상황
데이터 통계 정보가 최신화되지 않아 옵티마이저가 잘못된 실행 경로를 선택하는 문제.

### 해결

```sql
-- 특정 인덱스 강제 사용
SELECT /*+ INDEX(stock_history idx_trade_date) */ *
FROM   stock_history
WHERE  trade_date >= TO_DATE('20260301', 'YYYYMMDD');

-- 조인 순서·방식 요청: 소수 계좌(A)를 먼저 읽고 B를 Nested Loop로 조인 (B의 접근 경로는 실행계획에서 확인)
SELECT /*+ LEADING(A B) USE_NL(B) */
       A.account_id, B.txn_amt
FROM   accounts    A
JOIN   transactions B ON B.account_id = A.account_id
WHERE  A.branch_cd = 'B007';
```

| 힌트 | 용도 |
|------|------|
| `/*+ INDEX(table idx) */` | 특정 인덱스 사용 강제 |
| `/*+ LEADING(A B) */` | 조인 순서 결정 (A → B) |
| `/*+ USE_NL(B) */` | Nested Loop 조인 유도 (보통 먼저 읽은 행이 적고 B의 조인 컬럼에 인덱스가 있을 때 유리) |
| `/*+ FULL(table) */` | Full Table Scan 강제 |

> ⚠️ 힌트는 통계 정보 문제나 특수 케이스에만 사용. 남용 시 오히려 성능 저하 가능.  
> 근본 해결책은 `DBMS_STATS`를 통한 통계 정보 최신화. 힌트가 실제로 적용됐는지는 실행계획으로 확인한다.

---

## 튜닝 체크리스트

```
□ 실행계획에서 Starts(반복 횟수)가 큰 단계가 있는지 확인 (행마다 도는 서브쿼리)
□ WHERE 좌변 컬럼에 함수 적용 여부 확인 (TO_CHAR, TRUNC, SUBSTR, NVL 등)
□ 암묵적 형변환 발생 여부 확인 (숫자 ↔ 문자)
□ IN/EXISTS 표기보다 실제 조인 방식 확인, NOT IN 서브쿼리의 NULL 가능성 확인
□ 파티션 테이블 — Partition Pruning 작동 여부 확인
□ LIKE '%값' 패턴 — 선행 와일드카드 시 B-Tree 인덱스 범위 검색 불가
□ 통계 정보 최신화 여부 확인 (DBMS_STATS)
□ 힌트 사용 전 통계 수집 먼저 시도
□ 운영 DB와 같은 버전에서 실행계획 확인
```
