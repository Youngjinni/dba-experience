-- [C 창] 전혀 다른 3번 글에 새 댓글을 씀
@@_start.sql
set feedback on timing on
prompt C: 3번 글에 댓글을 씁니다.
insert into lab_comment values (200001, 3, '새 댓글');
rollback;
