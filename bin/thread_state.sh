#!/bin/bash
# thread_state.sh - 스레드마다 상태, 대기 지점, 누적 카운터를 두 번 재서 "살아 있지만 진행이 없는지" 판정한다.
#
# 사용법: thread_state.sh [-w 두 측정 사이 초] [-p PID]
# 종료 코드: 0 진행 중 / 1 진행 없음 / 2 대상이 없음
# 대상과 같은 계정으로 실행한다. 다른 계정이면 커널이 wchan과 syscall을 보여 주지 않는다.
#
# 읽는 값 (모두 /proc/PID/task/TID 아래)
#   status    State, voluntary/nonvoluntary_ctxt_switches  CPU를 받았다가 내려놓은 횟수. 한 번이라도 실행되면 늘어난다.
#   schedstat 첫 번째 값                                    CPU에서 실제로 돈 시간(나노초)
#   wchan                                                   커널 안에서 잠들어 있는 함수 이름
#   syscall                                                 멈춰 있는 시스템 콜 번호와 인자
set -u
export LC_ALL=C
WAIT=10 PID=""
while getopts "w:p:" opt; do
    case $opt in
        w) WAIT=$OPTARG ;;
        p) PID=$OPTARG ;;
        *) sed -n '2,6p' "$0" | cut -c3-; exit 2 ;;
    esac
done
[ -n "$PID" ] || PID=$("$(dirname "$0")/monitor.sh" -w) || exit 2
[ -d "/proc/$PID/task" ] || { echo "[ERROR] PID $PID 가 없다" >&2; exit 2; }

counters() { awk '/ctxt_switches/ {n += $2} END {printf "%d", n}' "$1/status"; }
cpu_us()   { awk '{printf "%d", $1 / 1000}' "$1/schedstat"; }

declare -A sw cpu
for t in /proc/"$PID"/task/*; do
    sw[${t##*/}]=$(counters "$t")
    cpu[${t##*/}]=$(cpu_us "$t")
done
first=$(date '+%F %T')
sleep "$WAIT"

echo "PID $PID  1차 $first  2차 $(date '+%F %T')  간격 ${WAIT}초"
printf '%-7s %-5s %-20s %-10s %-16s %-8s %-18s %s\n' TID STATE WCHAN SYSCALL FUTEX_ADDR TIMEOUT "CTXSW(1st->2nd)" "CPU_us(1st->2nd)"
moved=0
for t in /proc/"$PID"/task/*; do
    tid=${t##*/}
    state=$(awk '/^State:/ {print $2}' "$t/status")
    read -r nr a1 _ _ a4 _ < "$t/syscall"
    addr=- limit=-
    case $nr in                          # x86-64 시스템 콜 번호
        202) nr=futex; addr=$a1          # futex(주소, 동작, 값, 제한 시간, ...): 락을 기다릴 때 쓴다
             [ "$a4" = 0x0 ] && limit=none || limit=set ;;
        230) nr=nanosleep ;;             # 정해진 시간만 쉬는 중
    esac
    sw2=$(counters "$t") cpu2=$(cpu_us "$t")
    printf '%-7s %-5s %-20s %-10s %-16s %-8s %-18s %s\n' "$tid" "$state" "$(cat "$t/wchan")" "$nr" "$addr" "$limit" \
        "${sw[$tid]:-0}->$sw2" "${cpu[$tid]:-0}->$cpu2"
    { [ "${sw[$tid]:-0}" != "$sw2" ] || [ "${cpu[$tid]:-0}" != "$cpu2" ]; } && moved=1
done
if [ $moved -eq 1 ]; then
    echo "판정: 진행 중. ${WAIT}초 사이에 CPU를 받은 스레드가 있다."
    exit 0
fi
echo "판정: 진행 없음. ${WAIT}초 동안 어느 스레드도 CPU를 받지 않았다."
exit 1
