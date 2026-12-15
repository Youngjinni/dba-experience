-- 실험 준비: 게시글(부모) 1,000건, 댓글(자식) 10만 건. 댓글은 1~500번 글에만 있음
-- 다시 실행하면 처음 상태(FK 있음, FK 컬럼 인덱스 없음)로 돌아감
set echo off feedback off verify off
whenever sqlerror exit failure rollback
alter session set container=XEPDB1;
declare n number;
begin
  select count(*) into n from dba_users where username='FKLAB';
  if n=0 then execute immediate 'create user fklab no authentication quota unlimited on users default tablespace users'; end if;
end;
/
alter session set current_schema=FKLAB;
begin
  for t in (select table_name from dba_tables where owner='FKLAB' and table_name in ('LAB_COMMENT','LAB_POST') order by table_name) loop
    execute immediate 'drop table fklab.'||t.table_name||' purge';
  end loop;
end;
/
create table lab_post (post_id number constraint lab_post_pk primary key, title varchar2(50));
create table lab_comment (
  comment_id number constraint lab_comment_pk primary key,
  post_id    number not null constraint lab_comment_fk references lab_post(post_id),
  content    varchar2(100));
insert into lab_post select level, '글 '||level from dual connect by level<=1000;
insert into lab_comment select level, mod(level,500)+1, '댓글 '||level from dual connect by level<=100000;
commit;
select (select count(*) from lab_post) posts, (select count(*) from lab_comment) comments,
       (select count(*) from dba_ind_columns where table_owner='FKLAB' and table_name='LAB_COMMENT'
          and column_name='POST_ID' and column_position=1) fk_index from dual;
prompt 준비 끝 (fk_index 가 0이면 FK 컬럼에 인덱스가 없는 상태)
