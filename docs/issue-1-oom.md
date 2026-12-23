# [Bug] Memory Leak / OOM Crash - MEMORY_LIMIT=256에서 32초 만에 MemoryGuard가 프로세스를 강제 종료

| 육하원칙 | 내용 |
|---|---|
| 누가 | `agent-app-leak`의 작업 프로세스 (PID 927, 실행 계정 `agent-admin`) |
| 언제 | 2026-12-23 10:02:44.478 시작, 10:03:16.891 종료 (UTC). 생존 시간 32.4초 |
| 어디서 | Docker 컨테이너 `m44-case-oom-before` (이미지 `ubuntu:24.04`) |
| 무엇을 | 실제 메모리(RSS)가 20.6MB에서 270.6MB까지 늘어난 뒤 예고 없이 종료됐다. 종료 코드 137 |
| 어떻게 | 약 3초마다 25MB씩 늘기만 했고, 프로그램이 센 힙이 275MB가 된 순간 MemoryGuard가 SIGKILL로 끝냈다 |
| 왜 | 다 쓴 데이터를 놓아주지 않는 메모리 누수로 추론한다. 강제 종료 자체는 보호 정책이 설계대로 동작한 결과다 |

- 심각도: 높음. 재시작해도 같은 설정이면 다시 종료된다.
- 재현율: `MEMORY_LIMIT` 256 이하로 기록한 6회 모두 같은 방식으로 종료됐다. ([evidence/repeats.txt](../evidence/repeats.txt))

## 1. Description (현상 설명)

**어떤 현상인가.** 프로그램을 실행하면 아무 요청이 없어도 메모리 사용량이 일정한 속도로 늘어납니다.
32초 뒤 `SELF-TERMINATED (Memory Limit Exceeded)` 메시지가 나오고 프로세스가 사라집니다.

**어떤 조건인가.** `MEMORY_LIMIT=256 CPU_MAX_OCCUPY=50 MULTI_THREAD_ENABLE=false`입니다.
15034 포트를 컨테이너 밖으로 열지 않았으므로(`docker run`에 `-p` 없음) 외부 요청 때문에 늘어난 것이 아닙니다.

**재현 방법.**

```bash
AGENT_KEY_VALUE='<과제 명세 표의 시험 값>' bin/lab_up.sh m44-case-oom-before <agent-app-leak 경로>
docker exec -u agent-admin m44-case-oom-before bash -lc 'cd $AGENT_HOME && bin/run_case.sh oom-before 256 50 false 180 1'
```

## 2. Evidence & Logs (증거 자료)

### 2.1 monitor.sh 관제 로그: RSS가 줄지 않고 계속 늘었다

1초 간격 기록에서 3줄마다 하나를 뽑아 막대로 그렸습니다. `#` 하나가 10MB입니다.

```text
$ awk 'NR%3==2 && /RSS/{split($7,a,/[:M]/); printf "%s %6.1fMB %s\n", substr($2,1,8), a[2], substr("############################################################", 1, a[2]/10)}' evidence/oom-before/monitor.log
10:02:46   20.6MB ##
10:02:49   45.6MB ####
10:02:52   70.6MB #######
10:02:55   95.6MB #########
10:02:58  120.6MB ############
10:03:01  145.6MB ##############
10:03:04  170.6MB #################
10:03:07  195.6MB ###################
10:03:10  220.6MB ######################
10:03:13  245.6MB ########################
10:03:16  270.6MB ###########################
```

처음, 중간, 종료 직전과 직후의 원본 줄입니다.

```text
[2026-12-23 10:02:46.781] PROCESS:agent-app-leak PID:927 CPU:0.0% MEM:0.1% RSS:20.6MB VSZ:26.0MB LIMIT_USE:8.0% THREADS:1 STATE:S LOG_IDLE:2s SYS_CPU:2.2% SYS_AVAIL:15273MB DISK:51G FIREWALL:active
[2026-12-23 10:03:01.781] PROCESS:agent-app-leak PID:927 CPU:0.0% MEM:0.9% RSS:145.6MB VSZ:151.1MB LIMIT_USE:56.8% THREADS:1 STATE:S LOG_IDLE:3s SYS_CPU:2.7% SYS_AVAIL:14596MB DISK:51G FIREWALL:active
[2026-12-23 10:03:16.781] PROCESS:agent-app-leak PID:927 CPU:0.0% MEM:1.6% RSS:270.6MB VSZ:276.1MB LIMIT_USE:105.7% THREADS:1 STATE:S LOG_IDLE:3s SYS_CPU:6.8% SYS_AVAIL:14288MB DISK:51G FIREWALL:active
[2026-12-23 10:03:17.781] PROCESS:agent-app-leak PID:927 GONE
```

- `RSS`는 실제로 물리 메모리에 올라와 있는 크기, `VSZ`는 예약한 주소 공간 전체의 크기입니다.
- `MEM`은 서버 전체 메모리(16GB) 대비 비율이라 270MB도 1.6%에 그칩니다. 그래서 한도 대비 비율인 `LIMIT_USE`(RSS ÷ `MEMORY_LIMIT`)를 함께 기록했습니다.
- 같은 시간 `CPU`는 1% 이하였습니다. CPU 문제가 아닙니다.

RSS가 한 번이라도 줄었는지 세어 보면 0번입니다.

```text
$ awk '/RSS/{split($7,a,/[:M]/); if (NR>1 && a[2]<prev) down++; if (NR>1 && a[2]>prev) up++; prev=a[2]} END{print "늘어난 횟수 " up+0 ", 줄어든 횟수 " down+0}' evidence/oom-before/monitor.log
늘어난 횟수 10, 줄어든 횟수 0
```

### 2.2 프로그램 실행 로그: 종료 이유를 알린 핵심 줄

```text
 [ MEMORY ] Limit: 256MB 		[ WARNING: Recommend Over 256MB ]
2026-12-23 10:02:46,808 [INFO] [MemoryWorker] Current Heap: 25MB
2026-12-23 10:02:49,814 [INFO] [MemoryWorker] Current Heap: 50MB
2026-12-23 10:02:52,819 [INFO] [MemoryWorker] Current Heap: 75MB
...
2026-12-23 10:03:13,861 [INFO] [MemoryWorker] Current Heap: 250MB
2026-12-23 10:03:16,867 [INFO] [MemoryWorker] Current Heap: 275MB
2026-12-23 10:03:16,867 [CRITICAL] [MemoryGuard] Memory limit exceeded (275MB >= 256MB) / (Recommend Over 256MB)
2026-12-23 10:03:16,868 [CRITICAL] [MemoryGuard] Self-terminating process 927 to prevent system instability.


>>> [SYSTEM] SELF-TERMINATED (Memory Limit Exceeded) <<<

Killed
```

| 핵심 로그 | 뜻 |
|---|---|
| `Memory limit exceeded (275MB >= 256MB)` | 프로그램이 센 힙 275MB가 한도 256MB 이상이 됐다 |
| `Self-terminating process 927` | 프로그램이 자기 자신(PID 927)을 끝내겠다고 알렸다 |
| `SELF-TERMINATED (Memory Limit Exceeded)` | 종료 이유가 메모리 한도 초과라고 못 박았다 |
| `Killed` | 셸이 "자식이 SIGKILL로 죽었다"고 알린 줄이다. 누가 보냈는지는 알려 주지 않는다 |

### 2.3 종료 기록

```text
case        : oom-before
settings    : MEMORY_LIMIT=256 CPU_MAX_OCCUPY=50 MULTI_THREAD_ENABLE=false
worker pid  : 927
start       : 2026-12-23 10:02:44.478
end         : 2026-12-23 10:03:16.891
lifetime    : 32.4 s
exit code   : 137 (128 + 9 = SIGKILL)
ended by    : 프로그램이 스스로 끝났다
kernel oom_kill count in this container: before=0 after=0
```

### 2.4 시스템 도구: 메모리의 어느 부분이 늘었나

실행 5초 뒤와 26초 뒤에 `ps`와 `/proc/PID/status`를 비교했습니다. 전체 기록은 [memory-map.txt](../evidence/oom-before/memory-map.txt)에 있습니다.

```text
    PID    PPID STAT NLWP %CPU %MEM   RSS    VSZ     ELAPSED COMMAND
    927     882 SN+     1  1.1  0.4 72396  77916       00:05 agent-app-leak
    927     882 SN+     1  0.3  1.5 251584 257144      00:26 agent-app-leak
```

| 항목 | 뜻 | 10:02:49 | 10:03:11 |
|---|---|---|---|
| `VmRSS` | 실제 메모리 합계 | 72,396 kB | 251,584 kB |
| `RssAnon` | 파일과 무관한 데이터(힙 등) | 60,832 kB | **240,060 kB** |
| `RssFile` | 실행 파일과 라이브러리 | 11,564 kB | 11,524 kB |
| `VmStk` | 스택 | 132 kB | 132 kB |
| `VmExe` + `VmLib` | 프로그램 코드와 라이브러리 코드 | 60 + 9,148 kB | 60 + 9,148 kB |

늘어난 것은 `RssAnon`뿐입니다. `top`에서도 이 프로세스가 메모리 1위였습니다.

```text
    PID USER      PR  NI    VIRT    RES    SHR S  %CPU  %MEM     TIME+ COMMAND
    927 agent-a+  30  10  257144 251584  11524 S   0.0   1.5   0:00.09 agent-app-leak
   1196 agent-a+  20   0    8728   5196   3100 R   0.0   0.0   0:00.00 top
```

### 2.5 화면

위는 프로그램 화면, 아래는 `monitor.sh`를 2초 간격으로 함께 띄운 화면입니다. 같은 설정으로 따로 실행해 PID는 137입니다.

![MEMORY_LIMIT=256 실행: 위는 MemoryGuard 종료 로그와 exit code 137, 아래는 RSS가 45.7MB에서 270.7MB로 늘어나는 monitor.sh 기록](images/oom.png)

## 3. Root Cause Analysis (원인 분석)

### 3.1 관찰한 사실

1. RSS는 약 3초마다 25MB씩 늘었고 줄어든 적이 없습니다.
2. 늘어난 양은 로그의 `Current Heap`과 같습니다. 힙 250MB일 때 RSS는 270.6MB이고, 차이 20.6MB는 시작할 때부터 있던 몫입니다.
3. 스택과 코드는 그대로이고 `RssAnon`만 커졌습니다.
4. 종료 직전에 MemoryGuard가 이유와 PID를 로그로 남겼습니다.
5. 커널 OOM Killer의 동작 횟수는 `before=0 after=0`이고, 종료 직전 서버의 여유 메모리(`SYS_AVAIL`)는 14,288MB였습니다.

### 3.2 추론

- **원인은 메모리 누수로 판단합니다.** 요청이 없는데 시간에 비례해 늘고, 256MB 이하에서는 죽을 때까지 줄지 않으므로, 다 쓴 데이터를 목록이나 캐시가 계속 붙잡고 있는 형태로 봅니다.
  `MEMORY_LIMIT=512` 실행이 이를 뒷받침합니다. `Memory Cache Flushed` 로그 뒤에 RSS가 520.7MB에서 20.7MB로 돌아왔습니다. 놓기만 하면 회수되는 메모리였다는 뜻입니다. 다만 이 동작은 한도까지 채우고 비우는 캐시와도 일치합니다. 가르는 기준은 [README의 누수와 캐시 비교](../README.md#누수인가-원래-커지는-캐시인가)에 있습니다.
- **종료시킨 쪽은 커널이 아니라 프로그램 자신입니다.** 사실 4와 5가 근거입니다. 커널이 죽인 경우와의 비교는 [README 1-3](../README.md#1-3-프로그램의-memoryguard와-커널-oom-killer-구별하기)에 있습니다.
- **MemoryGuard는 RSS가 아니라 스스로 센 힙 크기를 봅니다.** RSS는 이미 270.6MB(한도의 105.7%)인데도 3초 동안 살아 있었고, 힙이 275MB로 기록된 순간 종료됐습니다.
- **확인하지 못한 것:** 소스 코드를 볼 수 없으므로 어떤 자료구조가 데이터를 붙잡는지는 알 수 없습니다.

### 3.3 관련 OS 동작 원리

프로세스가 메모리를 요청하면 커널은 먼저 주소만 내줍니다. 이때는 VSZ만 늘어납니다.
프로그램이 그 주소에 처음 값을 쓰면 페이지 폴트가 일어나고, 그제야 커널이 물리 메모리 한 칸(페이지, 4KB)을 붙입니다. 이때 RSS가 늘어납니다.
커널은 그 페이지의 내용이 아직 필요한지 알 수 없습니다. 프로그램이 반납하거나 끝나기 전까지는 회수하지 못하므로, 누수는 프로세스가 끝날 때까지 쌓입니다.

SIGKILL(9번 시그널)은 받는 쪽이 막거나 처리할 수 없는 강제 종료입니다. 종료 코드 137은 128 + 9입니다.

## 4. Workaround & Verification (조치 및 검증)

### 4.1 조치

`MEMORY_LIMIT`을 256에서 512로 올렸습니다. 프로그램의 시작 점검이 `WARNING: Recommend Over 256MB`라고 알려 주었고, 허용 범위의 최댓값이 512입니다.

### 4.2 Before & After

| 항목 | Before (`MEMORY_LIMIT=256`) | After (`MEMORY_LIMIT=512`) |
|---|---|---|
| 생존 시간 | 32.4초 | 179.7초 이상 (관찰을 끝내려고 중지) |
| 끝난 방식 | MemoryGuard가 강제 종료 | `run_case.sh`가 관찰 종료 후 SIGTERM |
| 종료 코드 | 137 (SIGKILL) | 143 (SIGTERM) |
| 최대 RSS | 270.6MB | 520.7MB |
| `SELF-TERMINATED` 로그 | 있음 | 없음 |
| 캐시 정리 로그 | 0회 | 2회 (10:03:47, 10:04:52) |

After의 RSS는 톱니 모양입니다. 9줄마다 하나를 뽑았습니다.

```text
$ awk 'NR%9==2 && /RSS/{split($7,a,/[:M]/); printf "%s %6.1fMB %s\n", substr($2,1,8), a[2], substr("############################################################", 1, a[2]/10)}' evidence/oom-after/monitor.log
10:02:46   20.6MB ##
10:02:55   95.7MB #########
10:03:04  170.7MB #################
10:03:13  245.7MB ########################
10:03:22  320.8MB ################################
10:03:31  395.7MB #######################################
10:03:40  470.7MB ###############################################
10:03:49   20.7MB ##
10:03:58   95.7MB #########
10:04:07  170.7MB #################
10:04:16  245.7MB ########################
10:04:25  320.7MB ################################
10:04:34  395.7MB #######################################
10:04:43  445.7MB ############################################
10:04:52  520.7MB ####################################################
10:05:01   70.8MB #######
10:05:10  145.8MB ##############
10:05:19  220.8MB ######################
10:05:28  295.8MB #############################
10:05:37  370.8MB #####################################
```

RSS가 뚝 떨어진 시각에 프로그램이 남긴 로그입니다.

```text
2026-12-23 10:03:47,684 [WARNING] [MemoryWorker] Memory Usage Reached Limit (525MB). Starting cleanup...
2026-12-23 10:03:47,694 [INFO] [System] Memory Cache Flushed. Process Stabilized.

>>> [SYSTEM] MEMORY RECOVERED (Cache Cleared) <<<
```

더 길게 돌린 관찰도 있습니다([long-run.txt](../evidence/oom-after/long-run.txt)). 호스트가 재시작되어 마무리 기록은 없지만, 끊길 때까지 671초 동안 살아 있었고 캐시 정리는 10회였습니다.

### 4.3 한도를 바꿔 가며 잰 생존 시간

나머지 설정은 `CPU_MAX_OCCUPY=50 MULTI_THREAD_ENABLE=false`로 같습니다.

| `MEMORY_LIMIT` | 50 | 100 | 150 | 200 | 256 | 257 | 300 | 400 | 512 |
|---|---|---|---|---|---|---|---|---|---|
| 생존(초) | 5.2 | 11.3 | 17.4 | 23.4 | 32.4 | 179.6+ | 179.4+ | 179.3+ | 179.7+ |
| 최대 RSS(MB) | 45.4 | 95.3 | 145.3 | 195.3 | 270.6 | 270.5 | 295.6 | 395.7 | 520.7 |
| 끝난 방식 | 강제 종료 | 강제 종료 | 강제 종료 | 강제 종료 | 강제 종료 | 관찰 종료 | 관찰 종료 | 관찰 종료 | 관찰 종료 |

- **256 이하:** 한도를 50MB 올릴 때마다 약 6초 더 삽니다. 누수 속도(3초에 25MB)와 같습니다. 죽는 시점만 미뤄집니다.
- **257 이상:** 한도에 닿으면 종료하지 않고 캐시를 비웁니다. 256과 257은 겨우 1MB 차이이고 최대 RSS도 270MB로 같습니다. 살아남은 이유는 메모리가 넉넉해서가 아니라 **정리하는 코드가 실행돼서**입니다.

### 4.4 왜 임시 조치이고, 근본 해결은 무엇인가

설정을 바꿔도 메모리가 쌓이는 동작은 그대로입니다. After에서도 비운 직후부터 다시 늘고, 최대 사용량은 270.6MB에서 520.7MB로 오히려 커졌습니다.
같은 서버의 다른 프로그램이 쓸 메모리는 그만큼 줄어듭니다.

근본 해결은 코드에서 보관량에 상한을 두는 것입니다.

```python
store = []                             # 누수: 다시 쓰지 않을 결과도 계속 가리킨다
store = collections.deque(maxlen=4)    # 수정: 최근 4개만 남기고 가장 오래된 것부터 놓아준다
```

[examples/leak_fix.py](../examples/leak_fix.py)로 두 방식을 비교한 결과입니다. 요청 하나가 5MB를 만듭니다.

```text
요청 수   leak RSS  bounded RSS
     0      0.1MB        0.0MB
     4     20.0MB       20.0MB
     8     39.9MB       24.9MB
    16     79.9MB       24.9MB
    32    154.9MB       24.9MB
```

추가 제안은 세 가지입니다.

1. 캐시 정리를 257MB 이상 설정에서만이 아니라 모든 설정에서 실행합니다.
2. 한도의 80%에서 경고 로그를 남기고 정리를 시작합니다. 지금은 예고 없이 100%에서 바로 종료합니다.
3. 종료가 필요하면 SIGKILL 대신 진행 중인 작업을 저장하고 스스로 끝나는 경로를 둡니다.
