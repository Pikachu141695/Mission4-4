#!/bin/bash
# memory_pressure.sh - 누수 프로세스가 커지는 동안 같은 서버의 다른 작업이 겪는 변화를 1초마다 잰다.
#
# "다른 작업"은 100MB 파일을 처음부터 끝까지 읽는 일로 대신한다. 한 번 읽은 파일은 커널이 남는 메모리(파일 캐시)에
# 보관하므로 평소에는 디스크에 가지 않고 끝난다. 누수가 그 메모리를 가져가면 매번 디스크에서 다시 읽어야 한다.
#
# 사용법: 메모리를 제한한 컨테이너(docker run --memory 200m)에서 agent-app-leak을 실행해 둔 채로
#         같은 계정으로 실행한다. 대상이 사라지면 끝난다.
set -u
export LC_ALL=C
FILE=/tmp/neighbor.dat
PID=$("$AGENT_HOME/bin/monitor.sh" -w) || exit 1

# 컨테이너의 메모리 장부(cgroup)는 버전에 따라 파일과 항목 이름이 다르다
if [ -r /sys/fs/cgroup/memory.stat ]; then                # cgroup v2
    STAT=/sys/fs/cgroup/memory.stat MAX=/sys/fs/cgroup/memory.max EVENTS=/sys/fs/cgroup/memory.events
    ANON=anon CACHE=file
elif [ -r /sys/fs/cgroup/memory/memory.stat ]; then       # cgroup v1
    STAT=/sys/fs/cgroup/memory/memory.stat MAX=/sys/fs/cgroup/memory/memory.limit_in_bytes
    EVENTS=/sys/fs/cgroup/memory/memory.oom_control ANON=rss CACHE=cache
else
    echo "[ERROR] 컨테이너의 메모리 기록을 읽을 수 없다" >&2; exit 2
fi
mb() { awk -v key="$1" '$1 == key {printf "%d", $2 / 1048576}' "$STAT"; }

[ -e $FILE ] || head -c 100M /dev/urandom > $FILE
cat $FILE > /dev/null                                     # 한 번 읽어 캐시에 올려 둔다
echo "컨테이너 메모리 상한 $(( $(cat "$MAX") / 1048576 ))MB, 읽는 파일 100MB, 누수 프로세스 PID $PID"
printf '%-9s %16s %16s %18s\n' TIME "process mem(MB)" "file cache(MB)" "read 100MB(ms)"
while kill -0 "$PID" 2>/dev/null; do
    t0=${EPOCHREALTIME/./}
    cat $FILE > /dev/null
    t1=${EPOCHREALTIME/./}
    printf '%(%T)T  %16s %16s %18s\n' -1 "$(mb $ANON)" "$(mb $CACHE)" $(( (t1 - t0) / 1000 ))
    sleep 1
done
echo "PID $PID 가 사라졌다. 커널 OOM Killer가 이 컨테이너에서 프로세스를 죽인 횟수: $(awk '$1 == "oom_kill" {print $2}' "$EVENTS")"
