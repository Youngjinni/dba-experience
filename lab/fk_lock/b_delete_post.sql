-- [B 창] 댓글이 하나도 없는 900번 글을 지움 (A가 고치는 댓글과 관계없는 글)
@@_start.sql
set feedback on timing on
prompt B: 900번 글을 지웁니다. 바로 끝나는지, 멈춰 있는지 보세요.
delete from lab_post where post_id=900;
rollback;
