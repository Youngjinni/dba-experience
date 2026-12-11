-- 사례별 실행계획·수치 측정 (Oracle 21c XE에서 확인)
-- 실행: SYSDBA 접속을 전제로 작성함(V$ 뷰 조회 권한이 있는 일반 사용자도 가능). 접속한 뒤
--       define U=<01_setup.sql을 실행한 사용자> 를 먼저 입력하고 @02_measure.sql
-- 주의: 중간에 tune_txn 인덱스를 만들므로 다시 측정하려면 01_setup.sql부터 다시 실행
set echo on feedback only timing on linesize 200 pagesize 200 trimspool on
alter session set container=XEPDB1;
alter session set current_schema=&&U;
set feedback on
-- 행 수 확인 (캐시 상태는 통제하지 않음)
select count(*) from tune_stock_history;
select count(*) from tune_txn;
select count(*) from tune_accounts;
set feedback only

prompt ===== C01-A: TO_CHAR 가공
select /*+ gather_plan_statistics */ * from tune_stock_history where to_char(trade_date,'YYYYMMDD') = '20250315';
set feedback off
select * from table(dbms_xplan.display_cursor(null,null,'ALLSTATS LAST'));
set feedback only
prompt ===== C01-B: 범위 조건(힌트 없음)
select /*+ gather_plan_statistics */ * from tune_stock_history
 where trade_date >= to_date('20250315','YYYYMMDD') and trade_date < to_date('20250316','YYYYMMDD');
set feedback off
select * from table(dbms_xplan.display_cursor(null,null,'ALLSTATS LAST'));
set feedback only

prompt ===== C02-A: IN (인덱스 없음)
select /*+ gather_plan_statistics */ txn_id, txn_amt from tune_txn t where account_id in (select account_id from tune_vip);
set feedback off
select * from table(dbms_xplan.display_cursor(null,null,'ALLSTATS LAST'));
set feedback only
prompt ===== C02-B: EXISTS (인덱스 없음)
select /*+ gather_plan_statistics */ txn_id, txn_amt from tune_txn t where exists (select 1 from tune_vip v where v.account_id = t.account_id);
set feedback off
select * from table(dbms_xplan.display_cursor(null,null,'ALLSTATS LAST'));
set feedback only

prompt ===== C00-A: 스칼라 서브쿼리 + 조인 컬럼 인덱스 없음, 11g 옵티마이저 흉내
select /*+ gather_plan_statistics optimizer_features_enable('11.2.0.4') */ a.account_id, a.acct_nm,
       (select sum(t.txn_amt) from tune_txn t where t.account_id = a.account_id and t.txn_date >= date '2026-01-01') sum_amt
  from tune_accounts a where a.branch_cd = 'B007';
set feedback off
select * from table(dbms_xplan.display_cursor(null,null,'ALLSTATS LAST'));
set feedback only
prompt ===== C00-A2: 같은 쿼리, 21c 기본 옵티마이저
select /*+ gather_plan_statistics */ a.account_id, a.acct_nm,
       (select sum(t.txn_amt) from tune_txn t where t.account_id = a.account_id and t.txn_date >= date '2026-01-01') sum_amt
  from tune_accounts a where a.branch_cd = 'B007';
set feedback off
select * from table(dbms_xplan.display_cursor(null,null,'ALLSTATS LAST'));
set feedback only

create index idx_tune_txn_acct_date on tune_txn(account_id, txn_date);
exec dbms_stats.gather_index_stats('&&U','IDX_TUNE_TXN_ACCT_DATE')

prompt ===== C00-B: 인덱스만 추가(쿼리 그대로), 11g
select /*+ gather_plan_statistics optimizer_features_enable('11.2.0.4') */ a.account_id, a.acct_nm,
       (select sum(t.txn_amt) from tune_txn t where t.account_id = a.account_id and t.txn_date >= date '2026-01-01') sum_amt
  from tune_accounts a where a.branch_cd = 'B007';
set feedback off
select * from table(dbms_xplan.display_cursor(null,null,'ALLSTATS LAST'));
set feedback only
prompt ===== C00-C: 인덱스 + 조인/GROUP BY 재작성, 11g
select /*+ gather_plan_statistics optimizer_features_enable('11.2.0.4') */ a.account_id, a.acct_nm, s.sum_amt
  from tune_accounts a
  left join (select t.account_id, sum(t.txn_amt) sum_amt
               from tune_txn t
              where t.txn_date >= date '2026-01-01'
                and t.account_id in (select account_id from tune_accounts where branch_cd = 'B007')
              group by t.account_id) s
    on s.account_id = a.account_id
 where a.branch_cd = 'B007';
set feedback off
select * from table(dbms_xplan.display_cursor(null,null,'ALLSTATS LAST'));
set feedback only

prompt ===== C02-C: IN (인덱스 있음)
select /*+ gather_plan_statistics */ txn_id, txn_amt from tune_txn t where account_id in (select account_id from tune_vip);
set feedback off
select * from table(dbms_xplan.display_cursor(null,null,'ALLSTATS LAST'));
set feedback only
prompt ===== C02-D: EXISTS (인덱스 있음)
select /*+ gather_plan_statistics */ txn_id, txn_amt from tune_txn t where exists (select 1 from tune_vip v where v.account_id = t.account_id);
set feedback off
select * from table(dbms_xplan.display_cursor(null,null,'ALLSTATS LAST'));
set feedback only

prompt ===== C02-E: NOT IN / NOT EXISTS 와 NULL
set feedback on
select count(*) not_in_cnt from tune_accounts a where a.account_id not in (select account_id from tune_vip);
select count(*) not_exists_cnt from tune_accounts a where not exists (select 1 from tune_vip v where v.account_id = a.account_id);
insert into tune_vip values (null);
select count(*) not_in_cnt_with_null from tune_accounts a where a.account_id not in (select account_id from tune_vip);
select count(*) not_exists_cnt_with_null from tune_accounts a where not exists (select 1 from tune_vip v where v.account_id = a.account_id);
rollback;
exit
