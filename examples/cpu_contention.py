"""CPU를 많이 쓰는 이웃 프로세스가 다른 작업을 얼마나 늦추는지 재는 예제.

코어 하나에 측정 작업과 부하 프로세스를 함께 묶어 두고, 같은 계산에 걸린 시간을 비교한다.
  걸린 시간  시작부터 끝까지 벽시계 시간
  CPU 시간   그중 실제로 CPU에서 돈 시간
  대기 시간  실행할 준비는 됐지만 차례를 기다린 시간 (/proc/self/schedstat 두 번째 값)

사용법: python3 examples/cpu_contention.py [코어 번호]
"""

import multiprocessing
import os
import sys
import time

LOOPS = 6_000_000


def hog(core, nice):
    """쉬지 않고 도는 부하 프로세스."""
    os.sched_setaffinity(0, {core})
    os.nice(nice)
    while True:
        pass


def wait_ns():
    with open("/proc/self/schedstat") as f:
        return int(f.read().split()[1])


def measure(core, hogs, nice):
    procs = [multiprocessing.Process(target=hog, args=(core, nice), daemon=True) for _ in range(hogs)]
    for p in procs:
        p.start()
    time.sleep(0.3)                           # 부하 프로세스가 자리를 잡을 시간
    wall, cpu, waited = time.perf_counter(), time.process_time(), wait_ns()
    total = 0
    for i in range(LOOPS):
        total += i
    result = (
        time.perf_counter() - wall,
        time.process_time() - cpu,
        (wait_ns() - waited) / 1e9,
    )
    for p in procs:
        p.terminate()
        p.join()
    return result


def main():
    core = int(sys.argv[1]) if len(sys.argv) > 1 else 0
    os.sched_setaffinity(0, {core})
    print(f"코어 {core}번 하나에 묶어서 측정 (같은 계산 {LOOPS:,}회)")
    for label, hogs, nice in (
        ("부하 없음", 0, 0),
        ("부하 1개", 1, 0),
        ("부하 3개", 3, 0),
        ("부하 3개, nice=10", 3, 10),
    ):
        wall, cpu, waited = measure(core, hogs, nice)
        print(f"걸린 시간 {wall:5.2f}초  CPU 시간 {cpu:4.2f}초  대기 시간 {waited:5.2f}초  <- {label}")


if __name__ == "__main__":
    main()
