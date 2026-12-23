"""경쟁 상태(race condition)와 교착상태(deadlock)를 작은 코드로 재현하고 고치는 예제.

제공 프로그램의 소스는 볼 수 없다. 그 로그에 찍힌 자원 이름과 획득 순서를 그대로 옮겨,
"설정 변경"이 아니라 "코드 수정"으로 고치면 어떻게 되는지 확인하는 용도다.

사용법: python3 examples/race_and_deadlock.py race | deadlock | ordered | timeout
"""

import contextlib
import logging
import random
import sys
import threading
import time

logging.basicConfig(
    stream=sys.stdout, level=logging.INFO, format="%(asctime)s [%(threadName)s] %(message)s"
)
log = logging.info

NAMES = {"A": "Shared_Memory_A", "B": "Socket_Pool_B"}
LOCKS = {"A": threading.Lock(), "B": threading.Lock()}


def race():
    """같은 값을 두 스레드가 읽고 쓴다. 락이 없으면 나중에 쓴 쪽이 앞선 결과를 덮어쓴다."""
    for label, guard in (("락 없음", contextlib.nullcontext()), ("락 있음", threading.Lock())):
        box = {"count": 0}

        def add():
            for _ in range(2000):
                with guard:
                    value = box["count"]      # 1) 읽는다
                    time.sleep(0)             # 2) 이 틈에 다른 스레드로 차례가 넘어갈 수 있다
                    box["count"] = value + 1  # 3) 쓴다

        threads = [threading.Thread(target=add) for _ in range(2)]
        for t in threads:
            t.start()
        for t in threads:
            t.join()
        print(f"{label}: 기대값 4000, 실제값 {box['count']}")


def take(first, second):
    """락 두 개를 받은 순서대로 잡는다. 순서가 스레드마다 다르면 교착상태가 된다."""
    with LOCKS[first]:
        log("LOCK ACQUIRED: [%s]", NAMES[first])
        time.sleep(0.5)                       # 상대도 첫 번째 락을 잡을 시간을 준다
        log("WAITING for [%s]", NAMES[second])
        with LOCKS[second]:
            log("LOCK ACQUIRED: [%s] -> 작업 완료", NAMES[second])


def take_with_timeout(first, second):
    """두 번째 락을 정해진 시간만 기다린다. 못 잡으면 쥔 락을 놓고 처음부터 다시 한다."""
    while True:
        with LOCKS[first]:
            log("LOCK ACQUIRED: [%s]", NAMES[first])
            time.sleep(0.5)
            if LOCKS[second].acquire(timeout=1):
                log("LOCK ACQUIRED: [%s] -> 작업 완료", NAMES[second])
                LOCKS[second].release()
                return
            log("TIMEOUT: [%s] 를 1초 안에 못 잡음 -> [%s] 반납", NAMES[second], NAMES[first])
        # 둘이 똑같이 쉬면 다시 똑같이 부딪히므로(라이브락) 쉬는 시간을 다르게 한다
        time.sleep(random.uniform(0.1, 1.5))


def run_pair(work, orders):
    """스레드 두 개를 돌리고 5초 안에 끝나는지 본다."""
    threads = [
        threading.Thread(target=work, args=order, name=f"Worker-Thread-{i}", daemon=True)
        for i, order in enumerate(orders, 1)
    ]
    start = time.monotonic()
    for t in threads:
        t.start()
    for t in threads:
        t.join(timeout=max(0, 5 - (time.monotonic() - start)))
    stuck = [t.name for t in threads if t.is_alive()]
    if stuck:
        print(f"결과: 5초가 지나도 끝나지 않은 스레드 {stuck} -> 교착상태")
        return 1
    print(f"결과: {time.monotonic() - start:.1f}초 만에 모두 완료")
    return 0


def main():
    mode = sys.argv[1] if len(sys.argv) == 2 else ""
    if mode == "race":
        return race()
    if mode == "deadlock":                    # 제공 프로그램 로그와 같은 순서: A->B 와 B->A
        return run_pair(take, [("A", "B"), ("B", "A")])
    if mode == "ordered":                     # 해결 1: 모든 스레드가 같은 순서(A->B)로 잡는다
        return run_pair(take, [("A", "B"), ("A", "B")])
    if mode == "timeout":                     # 해결 2: 순서는 그대로 두고 제한 시간을 둔다
        return run_pair(take_with_timeout, [("A", "B"), ("B", "A")])
    print(__doc__)
    return 2


if __name__ == "__main__":
    sys.exit(main())
