-- 재현용 테이블과 더미 데이터 생성 (Oracle 21c XE에서 확인)
-- 실행: 일반 사용자로 접속해 @01_setup.sql
set echo off feedback on timing on
whenever sqlerror continue
drop table tune_stock_history purge;
drop table tune_txn purge;
drop table tune_accounts purge;
drop table tune_vip purge;
whenever sqlerror exit failure

-- 주식 일별 시세: 종목 1,000개 x 거래일 1,000일 = 100만 행
create table tune_stock_history (
  stock_code  varchar2(6) not null,
  trade_date  date        not null,
  close_price number      not null,
  volume      number      not null,
  filler      varchar2(100)
) nologging;
insert /*+ append */ into tune_stock_history
select lpad(c.n,6,'0'), date '2023-01-02' + d.n - 1,
       10000 + mod(c.n*d.n, 50000), mod(c.n*7+d.n*13, 1000000), rpad('x',100,'x')
from (select level n from dual connect by level <= 1000) c,
     (select level n from dual connect by level <= 1000) d;
commit;
create index idx_tune_trade_date on tune_stock_history(trade_date);

-- 계좌 10만 개, 지점 200개(지점당 500개)
create table tune_accounts (
  account_id number primary key,
  branch_cd  varchar2(4) not null,
  acct_nm    varchar2(30) not null
) nologging;
insert /*+ append */ into tune_accounts
select level, 'B'||lpad(mod(level,200),3,'0'), 'ACCT'||level from dual connect by level <= 100000;
commit;
create index idx_tune_acct_branch on tune_accounts(branch_cd);

-- 거래 내역 200만 건(계좌 조인 컬럼 account_id에는 처음에 인덱스 없음)
create table tune_txn (
  txn_id     number primary key,
  account_id number,
  txn_date   date   not null,
  txn_amt    number not null,
  filler     varchar2(60)
) nologging;
insert /*+ append */ into tune_txn
select n, mod(n*7919, 100000) + 1, date '2026-03-31' - mod(n, 365),
       1000 + mod(n*31, 100000), rpad('t',60,'t')
from (select (a.n-1)*2000 + b.n n
      from (select level n from dual connect by level <= 1000) a,
           (select level n from dual connect by level <= 2000) b);
commit;

-- VIP 계좌 1,000개
create table tune_vip (account_id number) nologging;
insert into tune_vip select level*100 from dual connect by level <= 1000;
commit;

exec dbms_stats.gather_table_stats(user,'TUNE_STOCK_HISTORY')
exec dbms_stats.gather_table_stats(user,'TUNE_ACCOUNTS')
exec dbms_stats.gather_table_stats(user,'TUNE_TXN')
exec dbms_stats.gather_table_stats(user,'TUNE_VIP')
select table_name, num_rows, blocks from user_tables where table_name like 'TUNE%' order by 1;
