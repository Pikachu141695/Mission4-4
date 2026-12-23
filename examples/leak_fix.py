"""메모리 누수와 정상적인 증가를 비교하는 예제.

요청 하나를 처리할 때마다 5MB 결과를 만들어 보관한다.
  leak    보관 목록에서 아무것도 빼지 않는다. 다시 쓰지 않을 데이터도 목록이 가리키고 있어 회수되지 않는다.
  bounded 최근 4개만 남긴다. deque(maxlen=4)가 가장 오래된 것을 버리면 메모리가 회수된다.

사용법: python3 examples/leak_fix.py
"""

import collections
import mmap


def memory_mb():
    """커널이 보는 이 프로세스의 RSS와 VSZ(MB)."""
    with open("/proc/self/status") as f:
        fields = dict(line.split(":", 1) for line in f)
    return [int(fields[name].split()[0]) / 1024 for name in ("VmRSS", "VmSize")]


def handle_requests(store, count):
    for _ in range(count):
        store.append(bytearray(5 * 1024 * 1024))


def main():
    print(f"{'요청 수':>4} {'leak RSS':>10} {'bounded RSS':>12}")
    for count in (0, 4, 8, 16, 32):
        row = []
        for store in ([], collections.deque(maxlen=4)):
            before = memory_mb()[0]
            handle_requests(store, count)
            row.append(memory_mb()[0] - before)
            store.clear()                     # 다음 측정에 영향을 주지 않게 비운다
        print(f"{count:>6} {row[0]:>8.1f}MB {row[1]:>10.1f}MB")

    # RSS와 VSZ의 차이: 예약만 하고 쓰지 않은 메모리는 VSZ에만 잡힌다
    rss0, vsz0 = memory_mb()
    area = mmap.mmap(-1, 200 * 1024 * 1024)   # 200MB 주소 공간을 예약한다
    rss1, vsz1 = memory_mb()
    for offset in range(0, 50 * 1024 * 1024, mmap.PAGESIZE):
        area[offset] = 1                      # 그중 앞쪽 50MB만 실제로 쓴다
    rss2, vsz2 = memory_mb()
    print(f"\n200MB 예약 직후    VSZ +{vsz1 - vsz0:.1f}MB  RSS +{rss1 - rss0:.1f}MB")
    print(f"50MB만 쓴 뒤       VSZ +{vsz2 - vsz0:.1f}MB  RSS +{rss2 - rss0:.1f}MB")


if __name__ == "__main__":
    main()
