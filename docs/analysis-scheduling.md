# [Analysis] 로그 패턴 분석을 통한 스케줄링 알고리즘 추론

**결론:** 이 보고서의 실행 환경(`ubuntu:24.04` 컨테이너)에서 관찰된 패턴은 **FCFS(먼저 온 순서대로, 비선점)** 와 일치합니다.
다만 같은 프로그램이 머신에 따라 Priority 패턴과 Round-Robin 패턴도 보였습니다. 그래서 이 결론은 이 환경의 로그에 대한 것입니다(4절).

## 1. 로그 관찰 개요

세 설정이 모두 권장 범위이면 프로그램은 `Healthy System Monitoring`을 고르고, 작업 세 개(`Thread-A`, `Thread-B`, `Thread-C`)를 등록해 실행합니다.
작업마다 20%씩 다섯 단계이고, 한 단계는 약 50ms입니다. 이 로그의 순서와 시각으로 스케줄링 기법을 거꾸로 추론했습니다.

여기서 스케줄러는 커널의 CPU 스케줄러가 아니라 **프로그램 안에서 작업 순서를 정하는 부분**입니다.
작업 이름은 `Thread-`로 시작하지만, 이 구간 내내 `monitor.sh`에 찍힌 프로세스의 스레드는 1개였습니다.

```text
2026-12-23 10:02:46,860 [INFO] [Scheduler] Starting task execution...
2026-12-23 10:02:47,616 [INFO] [Scheduler] All tasks completed.
10:02:46.862] PID:956 CPU:0.6% THREADS:1
10:02:47.262] PID:956 CPU:0.5% THREADS:1
10:02:47.562] PID:956 CPU:0.5% THREADS:1
10:02:47.662] PID:956 CPU:12.2% THREADS:3
```

## 2. 증거 자료

### 2.1 이 환경의 로그

```text
2026-12-23 10:02:46,804 [INFO] [Scheduler] Registered Tasks: ['Thread-A', 'Thread-B', 'Thread-C']
2026-12-23 10:02:46,804 [INFO] [Scheduler] Starting task execution...
2026-12-23 10:02:46,804 [INFO] [Thread-A] Task Started. Calculating... (20%)
2026-12-23 10:02:46,855 [INFO] [Thread-A] Calculating... (40%)
2026-12-23 10:02:46,905 [INFO] [Thread-A] Calculating... (60%)
2026-12-23 10:02:46,955 [INFO] [Thread-A] Calculating... (80%)
2026-12-23 10:02:47,006 [INFO] [Thread-A] Task Completed. (100%)
2026-12-23 10:02:47,056 [INFO] [Thread-B] Task Started. Calculating... (20%)
2026-12-23 10:02:47,106 [INFO] [Thread-B] Calculating... (40%)
2026-12-23 10:02:47,157 [INFO] [Thread-B] Calculating... (60%)
2026-12-23 10:02:47,207 [INFO] [Thread-B] Calculating... (80%)
2026-12-23 10:02:47,258 [INFO] [Thread-B] Task Completed. (100%)
2026-12-23 10:02:47,308 [INFO] [Thread-C] Task Started. Calculating... (20%)
2026-12-23 10:02:47,358 [INFO] [Thread-C] Calculating... (40%)
2026-12-23 10:02:47,409 [INFO] [Thread-C] Calculating... (60%)
2026-12-23 10:02:47,459 [INFO] [Thread-C] Calculating... (80%)
2026-12-23 10:02:47,509 [INFO] [Thread-C] Task Completed. (100%)
2026-12-23 10:02:47,560 [INFO] [Scheduler] All tasks completed.
```

### 2.2 실행 순서와 교체 주기

| 순서 | 작업 | 시작 | 완료 | 연속으로 실행한 단계 |
|---|---|---|---|---|
| 1 | Thread-A | 46,804 | 47,006 | 5단계 (20%에서 100%까지) |
| 2 | Thread-B | 47,056 | 47,258 | 5단계 |
| 3 | Thread-C | 47,308 | 47,509 | 5단계 |

- 순서를 글자로 줄이면 `AAAAABBBBBCCCCC`입니다. 교체는 2번뿐이고, 교체 주기는 약 252ms(한 작업이 끝날 때까지)입니다.
- 같은 환경에서 되풀이한 43회도 모두 이 순서였습니다. ([order-runs.txt](../evidence/scheduling/order-runs.txt))

## 3. 패턴 분석 및 결론

기법마다 로그가 어떻게 찍혀야 하는지 먼저 정하고 실제와 비교했습니다.

| 기법 | 예상되는 로그 | 실제와 비교 |
|---|---|---|
| Round-Robin | 끝나기 전에 다른 작업이 끼어든다. `AABBCC...`처럼 교대로 나온다 | 불일치. A가 100%가 된 뒤에야 B가 시작했고, `Preempted`나 `Resumed` 기록이 없다 |
| Priority | 등록 순서와 다르게, 우선순위가 높은 작업부터 나온다 | 근거 없음. 실행 순서가 등록 순서와 같다 |
| FCFS | 등록 순서대로 하나씩 끝까지 실행한다 | **일치.** 등록 순서 `['Thread-A', 'Thread-B', 'Thread-C']`와 실행 순서가 같다 |

**최종 결론: FCFS로 추론합니다.** 끼어들기가 없으므로 비선점이고, 순서는 등록 순서 그대로입니다.

이 로그만으로는 "우선순위가 A > B > C인 Priority"를 완전히 배제할 수 없습니다. 두 기법의 로그가 똑같이 나오기 때문입니다.
그래도 FCFS로 본 이유는 4절에 있습니다. 같은 작업에 우선순위가 적용된 것으로 보이는 환경에서는 순서가 B, C, A였습니다.

## 4. 비교 실험: 같은 프로그램이 보인 세 가지 패턴

도구를 미리 설치한 다른 이미지에서는 순서가 B, C, A로 나왔습니다. 조건을 하나씩 바꿔 원인을 좁혔습니다.

1. 두 이미지의 컨테이너에서 같은 시각에 실행해도 순서가 달랐습니다. 시간 때문이 아닙니다.
2. 컨테이너 이름과 메모리 한도를 바꿔도 순서는 그대로였습니다.
3. 같은 컨테이너에서 `/etc/machine-id`(설치된 리눅스마다 다른 고유 번호) 파일만 바꾸자 순서가 바뀌었습니다. 값이 같으면 5회 모두 같은 패턴이었습니다.

세 단계의 실행 기록은 [order-runs.txt](../evidence/scheduling/order-runs.txt)에 있습니다.

관찰한 사실은 여기까지입니다. 프로그램이 이 값을 어떻게 쓰는지는 확인하지 않았습니다.

아래는 컨테이너 하나에서 이 파일만 바꿔 얻은 로그 세 개와 메인 실행 로그를 [examples/scheduling_patterns.py](../examples/scheduling_patterns.py)로 비교한 결과입니다.

```text
$ python3 examples/scheduling_patterns.py evidence/scheduling/*.log evidence/oom-after/console.log
기법별 예상 (등록 순서 A, B, C)
  AAAAABBBBBCCCCC  교체 2회  FCFS
  AABBCCAABBCCABC  교체 8회  Round-Robin (2단계씩)
  BBBBBCCCCCAAAAA  교체 2회  Priority (B > C > A)
실제 로그 4개
  AAAAABBBBBCCCCC  2개  일치: FCFS  평균 첫 응답 252ms  평균 완료 454ms
  BBBBBCCCCCAAAAA  1개  일치: Priority (B > C > A)  평균 첫 응답 252ms  평균 완료 453ms
  AABBCCAABBCCABC  1개  일치: Round-Robin (2단계씩)  평균 첫 응답 151ms  평균 완료 957ms
```

Round-Robin 패턴에서는 앞의 두 패턴에 없던 `Preempted`(차례를 빼앗김)와 `Resumed`(이어서 실행)가 나옵니다.

```text
2026-12-23 10:10:28,816 [INFO] [Scheduler] Starting task execution...
2026-12-23 10:10:28,816 [INFO] [Thread-A] Task Started. Calculating... (20%)
2026-12-23 10:10:28,866 [INFO] [Thread-A] Calculating... (40%)
2026-12-23 10:10:28,917 [INFO] [Thread-A] Preempted. Progress saved at (40%)
2026-12-23 10:10:28,967 [INFO] [Thread-B] Task Started. Calculating... (20%)
2026-12-23 10:10:29,017 [INFO] [Thread-B] Calculating... (40%)
2026-12-23 10:10:29,068 [INFO] [Thread-B] Preempted. Progress saved at (40%)
2026-12-23 10:10:29,118 [INFO] [Thread-C] Task Started. Calculating... (20%)
2026-12-23 10:10:29,168 [INFO] [Thread-C] Calculating... (40%)
2026-12-23 10:10:29,219 [INFO] [Thread-C] Preempted. Progress saved at (40%)
2026-12-23 10:10:29,269 [INFO] [Thread-A] Resumed. Calculating... (60%)
```

두 단계(20%씩 두 번)를 하고 나면 끝나지 않았어도 다음 작업으로 넘어갑니다. 한 번에 쓰는 시간 할당량(타임 퀀텀)이 두 단계, 약 100ms라는 뜻입니다.

## 5. 장단점 및 적합한 아키텍처

수치는 위 로그에서 잰 값입니다. 첫 응답은 작업이 시작되기까지 기다린 시간, 완료는 작업이 끝난 시각이고 모두 세 작업의 평균입니다.

| 기법 | 평균 첫 응답 | 평균 완료 | 교체 | 전체 소요 |
|---|---|---|---|---|
| FCFS | 252ms | 454ms | 2회 | 756ms |
| Priority | 252ms | 453ms | 2회 | 755ms |
| Round-Robin | 151ms | 957ms | 8회 | 1,057ms |

Round-Robin은 첫 응답이 40% 빠르지만 평균 완료는 약 두 배 늦습니다. 교체할 때마다 비용이 들고(전체 301ms 증가), 모두 조금씩 진행되다가 마지막에 몰려 끝나기 때문입니다.

| 기법 | 장점 | 단점 | 어울리는 서비스 |
|---|---|---|---|
| FCFS | 단순하다. 교체 비용이 거의 없다. 순서를 예측할 수 있다 | 긴 작업이 앞에 있으면 뒤가 모두 기다린다(호위 효과) | 처리량이 중요한 배치 서버: 야간 정산, 로그 변환, 메시지 큐 소비자 |
| Round-Robin | 모두에게 빨리 첫 응답을 준다. 한 작업이 독점하지 못한다 | 교체 비용이 든다. 할당량이 너무 짧으면 교체만 하고, 너무 길면 FCFS와 같아진다 | 응답 시간이 중요한 서비스: 웹 서버, 여러 사용자가 쓰는 대화형 서버 |
| Priority | 급한 일을 먼저 처리한다 | 낮은 우선순위가 계속 밀릴 수 있다(기아). 오래 기다린 작업의 순위를 올리는 에이징이 필요하다 | 급한 일이 정해진 서비스: 장애 알림, 결제 승인, 실시간 제어 |

**이 프로그램에 적용해 보면:** 작업 세 개의 길이가 같고 사용자가 기다리지 않는 백그라운드 점검이므로 FCFS가 알맞습니다.
같은 스케줄러로 웹 요청을 처리한다면 긴 요청 하나가 뒤의 요청을 모두 막으므로 Round-Robin이 낫습니다.

## 6. 추론의 한계

- 작업 세 개의 길이가 모두 같아, 짧은 작업을 먼저 하는 SJF는 이 로그로 가려낼 수 없습니다.
- 작업이 한꺼번에 등록됩니다. 실행 도중 새 작업이 들어올 때의 동작은 보지 못했습니다.
- 소스를 볼 수 없으므로 "FCFS로 구현됐다"가 아니라 "관찰한 로그가 FCFS와 일치한다"까지만 말할 수 있습니다.
- 다른 머신에서 실행하면 4절처럼 다른 패턴이 나올 수 있습니다. 그때도 3절의 표로 같은 방식의 추론을 할 수 있습니다.
