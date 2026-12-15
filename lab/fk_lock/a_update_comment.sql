-- [A 창] 2번 글의 댓글 하나를 고치고 커밋하지 않음
@@_start.sql
set feedback on
update lab_comment set content='수정 중' where comment_id=1;
prompt A: 아직 커밋하지 않았습니다. 이 창은 그대로 두세요. 끝낼 때 rollback; 을 입력합니다.
