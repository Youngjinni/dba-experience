-- [확인 창] 누가 누구 때문에 기다리는지 (결과가 없으면 지금 테이블 락을 기다리는 세션이 없는 것)
@@_start.sql
set feedback on
column event format a22
column wants format a14
column on_table format a12
column sql_text format a44
select s.sid, s.blocking_session blocked_by, s.event,
       decode(mod(s.p1,16), 3,'3 수정용(RX)', 4,'4 공유(S)', 5,'5 공유+수정', mod(s.p1,16)) wants,
       o.object_name on_table, s.seconds_in_wait sec, substr(q.sql_text,1,40) sql_text
  from v$session s
  left join v$sql q on q.sql_id=s.sql_id and q.child_number=s.sql_child_number
  left join dba_objects o on o.object_id=s.p2
 where s.state = 'WAITING' and s.event = 'enq: TM - contention' order by s.seconds_in_wait desc;
