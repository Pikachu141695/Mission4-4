# [Bug] Deadlock - MULTI_THREAD_ENABLE=true에서 두 스레드가 서로의 락을 기다리며 영구 정지

| 육하원칙 | 내용 |
|---|---|
| 누가 | `agent-app-leak`의 작업 프로세스 (PID 898, 실행 계정 `agent-admin`)와 그 안의 `Worker-Thread-1`, `Worker-Thread-2` |
| 언제 | 2026-12-23 10:02:44.494 시작, 10:02:53.734에 마지막 로그. 관찰을 끝낸 10:05:44까지 170초 동안 무응답 (UTC) |
| 어디서 | Docker 컨테이너 `m44-case-deadlock-before` (이미지 `ubuntu:24.04`) |
| 무엇을 | 프로세스는 살아 있지만 CPU 0.0%, 메모리 고정, 로그 중단 상태로 멈췄다 |
| 어떻게 | 두 스레드가 락을 하나씩 쥔 채 상대가 쥔 락을 제한 시간 없이 기다린다 |
| 왜 | 두 스레드가 락을 잡는 순서가 서로 반대다 (A→B, B→A). 순환 대기가 생겨 교착상태가 됐다 |

- 심각도: 높음. 저절로 풀리지 않고, 프로세스가 살아 있어 "죽었는지"만 보는 감시에는 걸리지 않는다.
- 재현율: `true` 10회 중 10회 정지, `false` 10회 중 0회. ([evidence/repeats.txt](../evidence/repeats.txt)의 `dl-true`, `dl-false`)

## 1. Description (현상 설명)

**어떤 현상인가.** 시작 9.2초 뒤 `WAITING for ... (Status: BLOCKED)` 두 줄을 끝으로 로그가 멈춥니다. 오류 메시지도 없고 종료되지도 않습니다. PID는 그대로 있습니다.

**어떤 조건인가.** `MEMORY_LIMIT=512 CPU_MAX_OCCUPY=50 MULTI_THREAD_ENABLE=true`입니다. 시작 점검이 `POTENTIAL DEADLOCK IN CONCURRENT MODE`라고 경고합니다.

**재현 방법.**

```bash
AGENT_KEY_VALUE='<과제 명세 표의 시험 값>' bin/lab_up.sh m44-case-deadlock-before <agent-app-leak 경로>
docker exec -u agent-admin m44-case-deadlock-before bash -lc 'cd $AGENT_HOME && bin/run_case.sh deadlock-before 512 50 true 180 1'
# 실행 중에 다른 터미널에서
docker exec -u agent-admin m44-case-deadlock-before bash -lc 'cd $AGENT_HOME && ps -ef | grep "[a]gent-app-leak"; bin/thread_state.sh -w 30'
```

## 2. Evidence & Logs (증거 자료)

아래 2.1, 2.2, 2.5는 시작 1분 뒤인 10:03:44부터 10:04:44 사이에 찍었습니다. 전체 기록은 [threads.txt](../evidence/deadlock-before/threads.txt)에 있습니다.

### 2.1 PID 존재: 프로세스는 살아 있다

```text
$ ps -ef | grep '[a]gent-app-leak'
agent-a+     876     874  0 10:02 ?        00:00:00 script -qefc ./agent-app-leak /home/agent-admin/evidence/deadlock-before/console.raw
agent-a+     877     876  0 10:02 pts/0    00:00:00 sh -c ./agent-app-leak
agent-a+     878     877  0 10:02 pts/0    00:00:00 ./agent-app-leak
agent-a+     898     878  0 10:02 pts/0    00:00:00 ./agent-app-leak
```

`./agent-app-leak`은 둘입니다. 878은 자식이 끝나기를 기다리는 부모이고, 실제로 일하는 쪽은 898입니다. 876과 877은 화면을 기록하려고 `run_case.sh`가 띄운 보조 프로세스입니다.

포트도 여전히 열려 있습니다. **포트가 열렸는지만 보는 점검은 이 장애를 정상으로 판정합니다.**

```text
$ ss -tln | grep 15034
LISTEN 0      1            0.0.0.0:15034      0.0.0.0:*
```

### 2.2 스레드별 상태: 30초 간격으로 봐도 CPU와 메모리가 그대로다

```text
$ ps -L -o pid,tid,ni,stat,wchan:20,pcpu,pmem,rss,vsz,time,etime,comm -p $PID
    PID     TID  NI STAT WCHAN                %CPU %MEM   RSS    VSZ     TIME     ELAPSED COMMAND
    898     898  10 SNl+ futex_wait            0.0  0.1 21132 174204 00:00:00       00:59 agent-app-leak
    898     975  10 SNl+ futex_wait            0.0  0.1 21132 174204 00:00:00       00:52 agent-app-leak
    898     976  10 SNl+ futex_wait            0.0  0.1 21132 174204 00:00:00       00:52 agent-app-leak
```

`top -H`는 스레드마다 한 줄씩 보여 줍니다. 30초 간격으로 두 번 찍은 화면에서 누적 CPU 시간(`TIME+`)과 메모리(`RES`)가 똑같습니다.

```text
top - 10:03:44 up 13 min,  0 user,  load average: 0.75, 0.58, 0.28
    PID USER      PR  NI    VIRT    RES    SHR S  %CPU  %MEM     TIME+ COMMAND
    898 agent-a+  30  10  174204  21132  11456 S   0.0   0.1   0:00.04 agent-app-leak
    975 agent-a+  30  10  174204  21132  11456 S   0.0   0.1   0:00.00 agent-app-leak
    976 agent-a+  30  10  174204  21132  11456 S   0.0   0.1   0:00.00 agent-app-leak
top - 10:04:14 up 13 min,  0 user,  load average: 0.80, 0.61, 0.30
    PID USER      PR  NI    VIRT    RES    SHR S  %CPU  %MEM     TIME+ COMMAND
    898 agent-a+  30  10  174204  21132  11456 S   0.0   0.1   0:00.04 agent-app-leak
    975 agent-a+  30  10  174204  21132  11456 S   0.0   0.1   0:00.00 agent-app-leak
    976 agent-a+  30  10  174204  21132  11456 S   0.0   0.1   0:00.00 agent-app-leak
```

- `STAT`의 `S`는 잠들어 있음, `N`은 낮은 우선순위, `l`은 스레드 여러 개, `+`는 터미널 앞쪽에서 실행 중이라는 뜻입니다.
- `WCHAN`은 커널 안에서 잠든 위치입니다. `futex_wait`는 락이 풀리기를 기다리는 자리입니다.

### 2.3 monitor.sh 관제 로그: 수치가 변하지 않는다

마지막 로그 이후 남은 관제 줄 169개를 종류별로 세면 한 종류뿐입니다. `GONE`은 관찰을 끝내며 프로세스를 종료한 뒤의 줄입니다.

```text
$ awk '$2 >= "10:02:55" {print $5, $7, $8, $10, $11}' evidence/deadlock-before/monitor.log | sort | uniq -c
    169 CPU:0.0% RSS:20.5MB VSZ:170.1MB THREADS:3 STATE:S
      1 GONE
```

`LOG_IDLE`은 프로그램 로그가 마지막으로 바뀐 뒤 지난 시간입니다. 170초까지 늘기만 했습니다.

```text
[2026-12-23 10:03:14.761] PROCESS:agent-app-leak PID:898 CPU:0.0% MEM:0.1% RSS:20.5MB VSZ:170.1MB LIMIT_USE:4.0% THREADS:3 STATE:S LOG_IDLE:21s
[2026-12-23 10:04:04.761] PROCESS:agent-app-leak PID:898 CPU:0.0% MEM:0.1% RSS:20.5MB VSZ:170.1MB LIMIT_USE:4.0% THREADS:3 STATE:S LOG_IDLE:71s
[2026-12-23 10:04:54.761] PROCESS:agent-app-leak PID:898 CPU:0.0% MEM:0.1% RSS:20.5MB VSZ:170.1MB LIMIT_USE:4.0% THREADS:3 STATE:S LOG_IDLE:121s
[2026-12-23 10:05:43.761] PROCESS:agent-app-leak PID:898 CPU:0.0% MEM:0.1% RSS:20.5MB VSZ:170.1MB LIMIT_USE:4.0% THREADS:3 STATE:S LOG_IDLE:170s
```

앞서 더 길게 돌린 관찰에서는 끊길 때까지 `LOG_IDLE:662s`였습니다. ([long-run-monitor.log](../evidence/deadlock-before/long-run-monitor.log))

### 2.4 마지막 로그 지점

```text
2026-12-23 10:02:51,731 [INFO] [Worker-Thread-1] Process Started. Attempting to lock [Shared_Memory_A]...
2026-12-23 10:02:51,731 [INFO] [AgentWorker][Worker-Thread-2] Process Started. Attempting to lock [Socket_Pool_B]...
2026-12-23 10:02:51,731 [INFO] [AgentWorker][Worker-Thread-1] LOCK ACQUIRED: [Shared_Memory_A]. (Holding...)
2026-12-23 10:02:51,732 [INFO] [AgentWorker] Waiting for worker threads to complete transactions...
2026-12-23 10:02:51,732 [INFO] [AgentWorker][Worker-Thread-2] LOCK ACQUIRED: [Socket_Pool_B]. (Holding...)
2026-12-23 10:02:51,733 [INFO] [AgentWorker][Worker-Thread-1] Processing critical data in Memory A...
2026-12-23 10:02:51,733 [INFO] [AgentWorker][Worker-Thread-2] Establishing network connections in Pool B...
2026-12-23 10:02:53,733 [INFO] [AgentWorker][Worker-Thread-1] Need resource [Socket_Pool_B] to finish job.
2026-12-23 10:02:53,733 [INFO] [AgentWorker][Worker-Thread-2] Need resource [Shared_Memory_A] to write logs.
2026-12-23 10:02:53,734 [INFO] [AgentWorker][Worker-Thread-1] WAITING for [Socket_Pool_B]... (Status: BLOCKED)
2026-12-23 10:02:53,734 [INFO] [AgentWorker][Worker-Thread-2] WAITING for [Shared_Memory_A]... (Status: BLOCKED)
```

### 2.5 스레드 대기 지점과 진행 여부

[bin/thread_state.sh](../bin/thread_state.sh)는 `/proc`에서 스레드별 대기 지점과 누적 카운터를 30초 간격으로 두 번 읽습니다.

```text
$ bin/thread_state.sh -w 30
PID 898  1차 2026-12-23 10:04:14  2차 2026-12-23 10:04:44  간격 30초
TID     STATE WCHAN                SYSCALL    FUTEX_ADDR       TIMEOUT  CTXSW(1st->2nd)    CPU_us(1st->2nd)
898     S     __futex_wait         futex      0x7f49e4000b70   none     42->42             50803->50803
975     S     __futex_wait         futex      0x21be5b80       none     15->15             1513->1513
976     S     __futex_wait         futex      0x21bccc80       none     22->22             1145->1145
판정: 진행 없음. 30초 동안 어느 스레드도 CPU를 받지 않았다.
```

- 세 스레드 모두 `futex` 시스템 콜 안에서 잠들어 있고 `TIMEOUT`이 `none`입니다. 기다리다 포기하는 시간이 없습니다.
- `CTXSW`는 CPU를 받았다가 내려놓은 횟수입니다. 30초 동안 하나도 늘지 않았습니다. 한 번도 실행되지 않았다는 뜻입니다.
- 두 작업 스레드(975, 976)의 `FUTEX_ADDR`이 다릅니다. 서로 다른 락을 기다립니다.

### 2.6 화면

같은 설정으로 따로 실행해 마지막 로그 30초 뒤에 찍었습니다.

![위는 WAITING과 BLOCKED로 끝난 프로그램 로그, 아래는 세 스레드가 모두 futex_wait 상태이고 CPU 0.0%인 ps와 top 결과](images/deadlock.png)

## 3. Root Cause Analysis (원인 분석)

### 3.1 로그로 증명하기

1. `Worker-Thread-1`이 `Shared_Memory_A`를 잡고 놓지 않았습니다. (`LOCK ACQUIRED: [Shared_Memory_A]. (Holding...)`)
2. `Worker-Thread-2`가 `Socket_Pool_B`를 잡고 놓지 않았습니다. (`LOCK ACQUIRED: [Socket_Pool_B]. (Holding...)`)
3. `Worker-Thread-1`은 일을 끝내려면 `Socket_Pool_B`가 필요해 기다립니다. 그 락은 2번에서 `Worker-Thread-2`가 쥐고 있습니다.
4. `Worker-Thread-2`는 `Shared_Memory_A`가 필요해 기다립니다. 그 락은 1번에서 `Worker-Thread-1`이 쥐고 있습니다.
5. 3번이 풀리려면 `Worker-Thread-2`가 끝나야 하고, 4번이 풀리려면 `Worker-Thread-1`이 끝나야 합니다. 서로가 서로의 조건이므로 둘 다 영원히 끝나지 않습니다.

```text
Worker-Thread-1 ──기다림──> Socket_Pool_B ──쥔 쪽──> Worker-Thread-2
      ^                                                    │
      └────쥔 쪽──── Shared_Memory_A <────기다림───────────┘
```

기다림 화살표를 따라가면 처음으로 돌아옵니다. 이 고리가 순환 대기입니다. 주 스레드(898)는 두 스레드가 끝나기를 기다리느라 함께 멈췄습니다(`Waiting for worker threads to complete transactions...`).

### 3.2 교착상태 4대 조건과 로그 대조

네 조건이 **모두** 성립해야 교착상태가 됩니다. 하나라도 깨면 생기지 않습니다.

| 조건 | 뜻 | 이 로그에서 확인되는 근거 | 구분 |
|---|---|---|---|
| 상호 배제 | 자원을 한 번에 한 스레드만 쓴다 | `CAUTION: Strict resource locking is enabled.`, 상대가 쥔 락을 요청하자 `BLOCKED`가 됐다 | 관찰 |
| 점유 대기 | 하나를 쥔 채 다른 것을 기다린다 | `LOCK ACQUIRED: [Shared_Memory_A]. (Holding...)` 뒤에 반납 기록 없이 `WAITING for [Socket_Pool_B]` | 관찰 |
| 비선점 | 남이 쥔 자원을 강제로 빼앗지 못한다 | 170초 동안 강제 회수나 시간 초과 로그가 없고, `futex` 대기의 `TIMEOUT`이 `none`이다 | 추론 |
| 순환 대기 | 기다림이 고리를 이룬다 | T1은 A를 쥐고 B를, T2는 B를 쥐고 A를 기다린다 (`WAITING` 두 줄) | 관찰 |

식사하는 철학자 문제와 같은 구조입니다. 철학자(스레드)가 모두 왼쪽 포크(첫 번째 락)를 집은 채 오른쪽 포크(두 번째 락)를 기다리면 아무도 먹지 못합니다.

### 3.3 느린 것이 아니라 멈춘 것이라는 근거

`futex_wait`만으로는 교착상태라고 할 수 없습니다. 정상 실행에서도 주 스레드는 같은 자리에서 잠들어 있습니다. 차이는 **진행 여부**입니다. 정상 실행(`false`)을 같은 방법으로 잰 결과입니다.

```text
PID 899  1차 2026-12-23 10:04:14  2차 2026-12-23 10:04:44  간격 30초
TID     STATE WCHAN                SYSCALL    FUTEX_ADDR       TIMEOUT  CTXSW(1st->2nd)    CPU_us(1st->2nd)
899     S     __futex_wait         futex      0x7f5ffc000b70   none     39->39             54439->54439
952     S     hrtimer_nanosleep    nanosleep  -                -        41->56             178920->235268
953     S     hrtimer_nanosleep    nanosleep  -                -        104->134           806040->1025792
판정: 진행 중. 30초 사이에 CPU를 받은 스레드가 있다.
```

정상 실행의 작업 스레드는 `nanosleep`(정해진 시간만 쉼)에 있고 `CTXSW`가 41→56, 104→134로 늘었습니다. 교착상태에서는 세 스레드 모두 그대로였습니다.

확인하지 못한 것도 있습니다. 로그에 스레드 번호(TID)가 없어 975와 976 중 어느 쪽이 `Worker-Thread-1`인지는 모릅니다. 결론에는 영향이 없습니다.

### 3.4 관련 OS 동작 원리

락을 못 잡은 스레드는 CPU를 쓰며 반복해서 확인하지 않습니다. `futex` 시스템 콜로 커널에 "이 락이 풀리면 깨워 달라"고 맡기고 잠듭니다.
잠든 스레드는 실행 대기열에 없으므로 CPU를 전혀 쓰지 않습니다. 그래서 교착상태는 CPU나 메모리 경보로는 잡히지 않고, "살아 있는데 진행이 없음"으로 찾아야 합니다.

## 4. Workaround & Verification (조치 및 검증)

### 4.1 조치

`MULTI_THREAD_ENABLE`을 `true`에서 `false`로 바꿔 다시 실행했습니다.
이미 멈춘 프로세스는 SIGTERM으로 끝냈습니다. 종료 처리는 커널이 하므로 스레드가 모두 잠들어 있어도 끝납니다(종료 코드 143).

### 4.2 Before & After

| 항목 | Before (`true`) | After (`false`) |
|---|---|---|
| 교착상태 | 발생 (반복 10회 중 10회) | 없음 (반복 10회 중 0회) |
| 마지막 로그 이후 시간 | 170초 (계속 증가) | 0~2초 (계속 갱신) |
| CPU | 169줄 모두 0.0% | 최대 5.5% (1초 간격) |
| RSS | 20.5MB에서 고정 | 20.5~520.8MB로 변함 |
| 30초 동안의 `CTXSW` | 15→15, 22→22 | 41→56, 104→134 |
| `agent_app.log` 줄 수 | 15줄에서 멈춤 | 계속 늘어 148줄 |

After의 관제 로그입니다. CPU와 메모리가 계속 변하고 `LOG_IDLE`이 다시 0으로 돌아옵니다.

```text
[2026-12-23 10:03:24.745] PROCESS:agent-app-leak PID:899 CPU:3.6% MEM:2.1% RSS:345.8MB VSZ:495.1MB LIMIT_USE:67.5% THREADS:3 STATE:S LOG_IDLE:0s
[2026-12-23 10:04:04.745] PROCESS:agent-app-leak PID:899 CPU:0.5% MEM:0.9% RSS:145.7MB VSZ:298.1MB LIMIT_USE:28.4% THREADS:3 STATE:S LOG_IDLE:0s
[2026-12-23 10:04:44.745] PROCESS:agent-app-leak PID:899 CPU:0.0% MEM:2.9% RSS:470.7MB VSZ:682.1MB LIMIT_USE:91.9% THREADS:3 STATE:S LOG_IDLE:0s
[2026-12-23 10:05:24.745] PROCESS:agent-app-leak PID:899 CPU:0.0% MEM:1.5% RSS:245.7MB VSZ:426.1MB LIMIT_USE:48.0% THREADS:3 STATE:S LOG_IDLE:2s
```

### 4.3 왜 임시 조치이고, 근본 해결은 무엇인가

`false`는 락 순서를 고친 것이 아니라 **락 두 개를 잡는 작업을 아예 실행하지 않는 것**입니다. After 로그에는 `LOCK`이나 `AgentWorker` 줄이 하나도 없습니다.
그 작업이 필요한 서비스라면 기능을 끈 셈입니다.

근본 해결은 네 조건 중 하나를 코드에서 깨는 것입니다. 로그에 나온 락 순서를 그대로 옮긴 [examples/race_and_deadlock.py](../examples/race_and_deadlock.py)로 비교했습니다.

**재현: 순서가 반대(A→B, B→A)**

```text
$ python3 examples/race_and_deadlock.py deadlock
2026-12-23 10:09:21,263 [Worker-Thread-1] LOCK ACQUIRED: [Shared_Memory_A]
2026-12-23 10:09:21,264 [Worker-Thread-2] LOCK ACQUIRED: [Socket_Pool_B]
2026-12-23 10:09:21,764 [Worker-Thread-1] WAITING for [Socket_Pool_B]
2026-12-23 10:09:21,764 [Worker-Thread-2] WAITING for [Shared_Memory_A]
결과: 5초가 지나도 끝나지 않은 스레드 ['Worker-Thread-1', 'Worker-Thread-2'] -> 교착상태
```

**해결 1: 모든 스레드가 같은 순서(A→B)로 잡는다. 순환 대기를 깬다.**

```text
$ python3 examples/race_and_deadlock.py ordered
2026-12-23 10:09:26,287 [Worker-Thread-1] LOCK ACQUIRED: [Shared_Memory_A]
2026-12-23 10:09:26,788 [Worker-Thread-1] WAITING for [Socket_Pool_B]
2026-12-23 10:09:26,788 [Worker-Thread-1] LOCK ACQUIRED: [Socket_Pool_B] -> 작업 완료
2026-12-23 10:09:26,788 [Worker-Thread-2] LOCK ACQUIRED: [Shared_Memory_A]
2026-12-23 10:09:27,289 [Worker-Thread-2] WAITING for [Socket_Pool_B]
2026-12-23 10:09:27,289 [Worker-Thread-2] LOCK ACQUIRED: [Socket_Pool_B] -> 작업 완료
결과: 1.0초 만에 모두 완료
```

**해결 2: 두 번째 락에 제한 시간을 두고, 못 잡으면 쥔 락을 놓는다. 점유 대기를 깬다.**

```text
$ python3 examples/race_and_deadlock.py timeout
2026-12-23 10:09:27,314 [Worker-Thread-1] LOCK ACQUIRED: [Shared_Memory_A]
2026-12-23 10:09:27,314 [Worker-Thread-2] LOCK ACQUIRED: [Socket_Pool_B]
2026-12-23 10:09:28,814 [Worker-Thread-1] TIMEOUT: [Socket_Pool_B] 를 1초 안에 못 잡음 -> [Shared_Memory_A] 반납
2026-12-23 10:09:28,815 [Worker-Thread-2] TIMEOUT: [Shared_Memory_A] 를 1초 안에 못 잡음 -> [Socket_Pool_B] 반납
2026-12-23 10:09:29,044 [Worker-Thread-2] LOCK ACQUIRED: [Socket_Pool_B]
2026-12-23 10:09:29,544 [Worker-Thread-2] LOCK ACQUIRED: [Shared_Memory_A] -> 작업 완료
2026-12-23 10:09:29,671 [Worker-Thread-1] LOCK ACQUIRED: [Shared_Memory_A]
2026-12-23 10:09:30,171 [Worker-Thread-1] LOCK ACQUIRED: [Socket_Pool_B] -> 작업 완료
결과: 2.9초 만에 모두 완료
```

해결 1을 먼저 권합니다. 규칙 하나로 교착상태가 아예 생기지 않고 재시도 비용도 없습니다. 해결 2는 락 순서를 통일할 수 없을 때(외부 라이브러리의 락 등) 씁니다. 재시도하면서 서로 계속 양보하는 라이브락을 피하려고 쉬는 시간을 다르게 둡니다.

감시도 바꿔야 합니다. PID와 포트 확인에 더해 "로그나 처리 건수가 N초 이상 그대로면 경보"를 추가합니다. `LOG_IDLE`이 그 역할을 합니다.
