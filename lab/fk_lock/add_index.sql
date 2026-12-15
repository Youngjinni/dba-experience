-- FK 컬럼에 인덱스 만들기
@@_start.sql
set feedback on
create index lab_comment_post_idx on lab_comment(post_id);
