"""Own one Codex process group until its request ends or the Mac host goes away."""

import os
import select
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import uuid


def supervise(command, prompt, fds):
    # The host's stdin is a liveness signal. Give the CLI a different pipe
    # so its prompt can end without losing notification of a pause or crash.
    child = subprocess.Popen(command, stdin=subprocess.PIPE, start_new_session=True, pass_fds=fds)
    try:
        deadline = time.monotonic() + 95
        os.set_blocking(child.stdin.fileno(), False)
        while child.poll() is None:
            closed, ready, _ = select.select([0], [child.stdin] if prompt else [], [], 0.1)
            if closed or time.monotonic() >= deadline:
                return 1
            if ready:
                prompt = prompt[os.write(child.stdin.fileno(), prompt[:4096]):]
                if not prompt:
                    child.stdin.close()
        return child.returncode
    finally:
        if child.poll() is None:
            try:
                os.killpg(child.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            child.wait()


def run(command):
    # One bounded packet from SkydiveProcess.send. No secrets in argv or env.
    size, length = map(int, sys.stdin.buffer.readline(32).split())
    if not (0 <= size <= 5_000_000 and 0 < length <= 102_400):
        return 1
    picture = sys.stdin.buffer.read(size)
    prompt = sys.stdin.buffer.read(length)
    if len(picture) != size or len(prompt) != length or select.select([0], [], [], 0)[0]:
        return 1
    if not picture:
        return supervise(command, prompt, ())

    # On Darwin TemporaryFile unlinks the empty file before the first write.
    # The required .jpg path only names a descriptor inherited by this CLI.
    with tempfile.TemporaryFile(dir=".") as image:
        if os.fstat(image.fileno()).st_nlink:
            return 1
        image.write(picture)
        image.seek(0)
        os.symlink("/dev/fd/" + str(image.fileno()), "window.jpg")
        return supervise(command, prompt, (image.fileno(),))


def main():
    folder = os.getcwd()
    name = os.path.basename(folder)
    if os.path.realpath(os.environ["TMPDIR"]) != folder or not name.startswith("leap-"):
        return 1
    if name != "leap-" + str(uuid.UUID(name[5:])).upper() or os.listdir(folder):
        return 1
    try:
        return run(sys.argv[1:])
    finally:
        os.chdir("/")
        shutil.rmtree(folder, ignore_errors=True)


if __name__ == "__main__":
    sys.exit(main())
