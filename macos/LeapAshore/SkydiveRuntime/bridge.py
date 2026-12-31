"""One private, newline-delimited pipe connection for one MiniSkydive run."""

import asyncio
import contextlib
import json
import os
import sys

from leap_skydive import API_MODELS, run_task, unique_object

PROTOCOL = 1
UPSTREAM = "534249bbfd4bccb3e56d906384c21806aca17037"
MAX_LINE = 16 * 1024 * 1024
REPLIES = {
    "ack": {"ok"},
    "frame": {"jpeg", "width", "height"},
    "prediction": {"text"},
}


class Channel:
    def __init__(self, reader, writer):
        self.reader = reader
        self.writer = writer
        self.run_id = None
        self.brief = ""
        self.draft_saved = False
        self.sequence = 0
        self.pending = None
        self.closed = False

    def require_live(self):
        if self.closed or self.reader.at_eof() or self.writer.is_closing():
            raise EOFError

    def send(self, kind, **fields):
        self.require_live()
        msg = {"type": kind, **fields}
        if self.run_id is not None:
            msg["run_id"] = self.run_id
        self.writer.write(json.dumps(msg, ensure_ascii=False).encode() + b"\n")

    async def read(self):
        line = await self.reader.readline()
        if not line.endswith(b"\n"):
            raise EOFError
        return unique_object(line.decode("utf-8"))

    async def listen(self):
        # Monitor stdin even during a paid request. EOF cancels the active task.
        try:
            while True:
                reply = await self.read()
                if self.pending is None or self.pending.done():
                    raise ValueError("unsolicited reply")
                self.pending.set_result(reply)
        finally:
            self.closed = True

    async def request(self, kind, expected, **fields):
        if self.pending is not None:
            raise RuntimeError("overlapping requests")
        self.sequence += 1
        self.pending = asyncio.get_running_loop().create_future()
        try:
            self.send(kind, id=self.sequence, **fields)
            reply = await asyncio.wait_for(self.pending, 100 if kind == "vision" else 30)
            self.require_live()
            if (reply.get("type") != expected or reply.get("run_id") != self.run_id
                    or type(reply.get("id")) is not int or reply["id"] != self.sequence
                    or set(reply) != {"type", "run_id", "id"} | REPLIES[expected]):
                raise ValueError("mismatched reply")
            return reply
        finally:
            self.pending = None

    async def serve(self):
        self.send("ready", protocol=PROTOCOL, upstream=UPSTREAM)
        start = await asyncio.wait_for(self.read(), 30)
        run_id = start.get("run_id")
        if not isinstance(run_id, str) or not 1 <= len(run_id) <= 128 or not run_id.isprintable():
            raise ValueError("missing run identifier")
        self.run_id = run_id
        read_only = start.get("read_only", False)
        desktop = start.get("desktop", False)
        verify_saved_draft = start.get("verify_saved_draft", False)
        if (start.get("type") != "start" or type(start.get("protocol")) is not int
                or start["protocol"] != PROTOCOL or type(read_only) is not bool
                or type(desktop) is not bool
                or type(verify_saved_draft) is not bool or (verify_saved_draft and not read_only)
                or set(start) - {"type", "protocol", "run_id", "goal", "model", "api_key", "read_only",
                                 "authorized_instructions", "verify_saved_draft", "desktop"}):
            self.send("result", status="failed", message="MiniSkydive 协议版本不兼容。")
            return
        goal, model, key = start.get("goal"), start.get("model"), start.pop("api_key", "")
        if not isinstance(goal, str) or not goal.strip() or len(goal) > 20000:
            self.send("result", status="failed", message="请提供有效的任务说明。")
            return
        instructions = start.get("authorized_instructions", [])
        if (not isinstance(instructions, list)
                or any(not isinstance(s, str) or not s.strip() for s in instructions)
                or sum(map(len, instructions)) > 20000 or any(s not in goal for s in instructions)):
            self.send("result", status="failed", message="任务授权与说明不一致，请重新核对。")
            return
        if not (model == "codex" and key == "" or
                model in API_MODELS and isinstance(key, str) and 1 <= len(key) <= 4096 and
                key.isascii() and key.isprintable() and " " not in key):
            self.send("result", status="failed", message="请重新选择视觉模型并检查个人 API 配置。")
            return

        def prevent_side_effects(event, _args):
            if event in {"subprocess.Popen", "os.system", "os.exec", "os.posix_spawn", "os.fork",
                         "socket.bind"} or (model == "codex" and event == "socket.connect"):
                raise PermissionError("unsupported operation")

        sys.addaudithook(prevent_side_effects)
        monitor = asyncio.create_task(self.listen())
        task = asyncio.create_task(run_task(self, goal, model, key, read_only, instructions, verify_saved_draft,
                                            desktop_mode=desktop))
        try:
            done, _ = await asyncio.wait([task, monitor], return_when=asyncio.FIRST_COMPLETED)
            if monitor in done:
                return
            status, message = task.result()
            extras = {"brief": self.brief} if status == "completed" and self.brief else {}
            if status == "completed" and self.draft_saved:
                extras["draft_saved"] = True
            self.send("result", status=status, message=message, **extras)
        finally:
            monitor.cancel()
            task.cancel()
            await asyncio.gather(monitor, task, return_exceptions=True)


async def main(stdout):
    loop = asyncio.get_running_loop()
    reader = asyncio.StreamReader(limit=MAX_LINE)
    incoming, _ = await loop.connect_read_pipe(lambda: asyncio.StreamReaderProtocol(reader), sys.stdin.buffer)

    class Output(asyncio.Protocol):
        def connection_lost(self, exc):
            # Losing the reply path must stop the request path too.
            incoming.close()

    outgoing, _ = await loop.connect_write_pipe(Output, stdout)
    channel = Channel(reader, outgoing)
    try:
        await channel.serve()
    except (EOFError, BrokenPipeError):
        pass
    except Exception:
        if not channel.closed:
            channel.send("result", status="paused", message="本机连接或运行异常，请先核对上一步。")
    finally:
        incoming.close()
        outgoing.close()


if __name__ == "__main__":
    # Upstream prints diagnostics to stdout. The private pipe must carry only
    # validated messages, never diagnostic text or provider response bodies.
    output = sys.stdout.buffer
    with open(os.devnull, "w") as sink, contextlib.redirect_stdout(sink), contextlib.redirect_stderr(sink):
        asyncio.run(main(output))
