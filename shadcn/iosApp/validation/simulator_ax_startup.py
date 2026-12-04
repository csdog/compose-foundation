"""Wait for one freshly launched simulator fixture to become readable."""

import subprocess
import time


def wait_for_initial_ax(read, matches, label):
    deadline = time.monotonic() + 30
    last = "no response"
    while (remaining := deadline - time.monotonic()) > 0:
        try:
            snapshot = read(min(5, remaining))
        except subprocess.TimeoutExpired:
            last = "AX transport timed out"
        except subprocess.CalledProcessError as error:
            last = f"AX transport exited {error.returncode}"
        else:
            if matches(snapshot):
                print(f"Initial AX ready: {label}", flush=True)
                return snapshot
            last = "AX was readable but did not identify the expected fixture"
        print(f"Waiting for initial AX: {label}: {last}", flush=True)
        time.sleep(min(0.25, max(0, deadline - time.monotonic())))
    raise AssertionError(f"Initial AX unavailable for {label}: {last}")
