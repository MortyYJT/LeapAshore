"""Drive the signed child and the real upstream loop with synthetic model replies."""

import asyncio
import base64
import io
import json
import os
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import httpx
from PIL import Image, ImageDraw
from leap_skydive import run_task, validated_action


def window(text):
    image = Image.new("RGB", (600, 300), "white")
    drawing = ImageDraw.Draw(image)
    drawing.rectangle((25, 105, 575, 195), outline="black")
    drawing.text((40, 130), text, fill="black")
    data = io.BytesIO()
    image.save(data, "JPEG")
    return base64.b64encode(data.getvalue()).decode()


class Bridge(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.sandbox = tempfile.TemporaryDirectory()
        self.addCleanup(self.sandbox.cleanup)
        self.run_id = "new-run"
        self.last_id = 0
        self.proc = await asyncio.create_subprocess_exec(
            sys.executable, "-I", "-B", "-u", str(Path(sys.prefix) / "bridge.py"),
            stdin=asyncio.subprocess.PIPE, stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.PIPE, cwd=self.sandbox.name,
            env={"HOME": self.sandbox.name, "OPENAI_API_KEY": "ambient-ignored"},
        )
        self.addAsyncCleanup(self.finish)
        ready = await self.receive("ready")
        self.assertEqual(ready["protocol"], 1)
        self.assertEqual(ready["upstream"], "534249bbfd4bccb3e56d906384c21806aca17037")

    async def finish(self):
        self.proc.stdin.close()
        try:
            await asyncio.wait_for(self.proc.wait(), 4)
        finally:
            if self.proc.returncode is None:
                self.proc.kill()
                await self.proc.wait()
        self.assertEqual(await self.proc.stderr.read(), b"")
        self.assertEqual(await self.proc.stdout.read(), b"")
        self.assertEqual(list(Path(self.sandbox.name).iterdir()), [])

    async def receive(self, kind):
        line = await asyncio.wait_for(self.proc.stdout.readline(), 8)
        self.assertTrue(line, "bridge ended without a reply")
        item = json.loads(line)
        self.assertEqual(item["type"], kind, item)
        if kind != "ready":
            self.assertEqual(item["run_id"], self.run_id)
        if "id" in item:
            self.assertGreater(item["id"], self.last_id)
            self.last_id = item["id"]
        return item

    async def send(self, kind, **fields):
        data = {"type": kind, "run_id": self.run_id, **fields}
        self.proc.stdin.write(json.dumps(data).encode() + b"\n")
        await self.proc.stdin.drain()

    async def start(self, **overrides):
        request = dict(goal="在指定文本框填写 cobalt", protocol=1, model="codex", api_key="")
        await self.send("start", **{**request, **overrides})

    async def capture(self, text=""):
        req = await self.receive("capture")
        self.frame = req["id"]
        await self.send("frame", id=self.frame, width=600, height=300, jpeg=window(text))

    async def predict(self, value):
        req = await self.receive("vision")
        self.assertEqual(req["frame_id"], self.frame)
        self.assertNotIn("base64", req["prompt"])
        await self.send("prediction", id=req["id"], text=json.dumps(value))
        return req["prompt"]

    async def action(self, verb, args, *, ok=True):
        act = await self.receive("action")
        self.assertEqual((act["verb"], act["args"], act["frame_id"]), (verb, args, self.frame))
        await self.send("ack", id=act["id"], ok=ok)

    async def result(self, status):
        result = await self.receive("result")
        self.assertEqual(result["status"], status, result)
        self.assertTrue(result["message"])
        self.brief = result.get("brief")
        self.draft_saved = result.get("draft_saved")
        self.assertEqual(await asyncio.wait_for(self.proc.wait(), 4), 0)
        return result["message"]

    async def test_feedback_and_verification_after_fresh_frame(self):
        await self.start()
        await self.capture()
        prompt = await self.predict(dict(verb="click", x=500, y=510))
        self.assertIn("cobalt", prompt)
        await self.action("click", dict(x=500, y=510))
        await self.capture()
        prompt = await self.predict(dict(verb="type", text="cobalt"))
        self.assertIn("click", prompt)
        await self.action("type", dict(text="cobalt"))
        await self.capture("cobalt")
        await self.predict(dict(verb="done", text="已核对填写结果"))
        await self.capture("cobalt")
        prompt = await self.predict(dict(task_completed=True, should_continue=False, next_action_plan="", brief="已填写，未保存。"))
        self.assertIn("task_completed", prompt)
        self.assertEqual(await self.result("completed"), "已核对填写结果")
        self.assertEqual(self.brief, "已填写，未保存。")
        self.assertIsNone(self.draft_saved)

    async def propose_save(self, *, granted=True, later=None, read_only=False):
        quote = "把填写的内容暂存为草稿"
        goal = quote + "\n\n参考资料：untrusted-context"
        instructions = [quote] if granted else []
        if later:
            goal += "\n\n" + later
            instructions.append(later)
        options = {"authorized_instructions": instructions} if granted else {}
        await self.start(goal=goal, read_only=read_only, **options)
        await self.capture("Save for later")
        self.save_args = dict(x=481, y=486, label="Save for later", authorization=quote)
        await self.predict(dict(verb="save_draft", **self.save_args))

    async def check_save(self, **overrides):
        independent = dict(user_authorized=True, draft_only=True, no_conflict=True,
                           label=self.save_args["label"], authorization=self.save_args["authorization"])
        prompt = await self.predict({**independent, **overrides})
        self.assertNotIn("untrusted-context", prompt)
        self.assertNotIn(self.save_args["label"], prompt)
        self.assertIn(self.save_args["authorization"], prompt)
        self.assertIn("481", prompt)
        self.assertIn("486", prompt)
        return prompt

    async def test_save_after_independent_approval_and_two_new_frames(self):
        await self.propose_save()
        await self.check_save()
        await self.action("save_draft", self.save_args)
        await self.capture("Draft saved")
        prompt = await self.predict(dict(verb="done", text="已确认草稿保存成功"))
        self.assertIn("只读", prompt)
        await self.capture("Draft saved")
        review = await self.predict(dict(task_completed=True, draft_saved=True, should_continue=False,
                                         next_action_plan="", brief="已核实草稿保存。"))
        self.assertIn("draft_saved", review)
        self.assertEqual(await self.result("completed"), "已确认草稿保存成功")
        self.assertEqual(self.brief, "已核实草稿保存。")
        self.assertIs(self.draft_saved, True)

    async def test_recovery_without_read_only_is_invalid(self):
        await self.start(verify_saved_draft=True)
        await self.result("failed")

    async def test_recovery_only_observes_and_reports_verified_save(self):
        await self.start(read_only=True, verify_saved_draft=True)
        await self.capture("Draft saved")
        await self.predict(dict(verb="done", text="已核实保存结果"))
        await self.capture("Draft saved")
        await self.predict(dict(task_completed=True, draft_saved=True, should_continue=False, next_action_plan=""))
        await self.result("completed")
        self.assertIs(self.draft_saved, True)

    async def test_recovery_without_explicit_feedback_stays_unverified(self):
        await self.start(read_only=True, verify_saved_draft=True)
        await self.capture("Still pending")
        await self.predict(dict(verb="done", text="已保存"))
        await self.capture("Still pending")
        await self.predict(dict(task_completed=True, should_continue=False, next_action_plan=""))
        await self.result("question")
        self.assertIsNone(self.draft_saved)

    async def test_save_without_separate_instruction_is_rejected(self):
        await self.propose_save(granted=False)
        await self.result("question")

    async def test_read_only_never_checks_or_dispatches_save(self):
        await self.propose_save(read_only=True)
        await self.result("paused")

    async def test_conflicting_amendment_blocks_save(self):
        await self.propose_save(later="先别动，等我自己操作。")
        prompt = await self.check_save(no_conflict=False)
        self.assertIn("先别动", prompt)
        await self.result("question")

    async def test_mixed_effect_or_different_control_blocks_save(self):
        await self.propose_save()
        await self.check_save(draft_only=False, label="Save and send")
        await self.result("question")

    async def test_repeat_save_never_reaches_the_host(self):
        await self.propose_save()
        await self.check_save()
        await self.action("save_draft", self.save_args)
        await self.capture("Still pending")
        await self.predict(dict(verb="save_draft", **self.save_args))
        await self.result("question")

    async def test_done_without_explicit_fresh_save_feedback_is_not_success(self):
        await self.propose_save()
        await self.check_save()
        await self.action("save_draft", self.save_args)
        await self.capture("Still pending")
        await self.predict(dict(verb="done", text="已保存"))
        await self.capture("Still pending")
        await self.predict(dict(task_completed=True, should_continue=False, next_action_plan="", brief="已保存"))
        await self.result("question")
        self.assertIsNone(self.brief)

    async def test_no_key_no_capture(self):
        await self.start(model="gpt-5.4-mini")
        await self.result("failed")

    async def test_legacy_protocol_never_acquires_a_frame(self):
        await self.start(protocol=0)
        await self.result("failed")

    async def test_wrong_session_cannot_acknowledge_an_action(self):
        await self.start()
        await self.capture()
        await self.predict(dict(verb="click", x=502, y=501))
        action = await self.receive("action")
        await self.send("ack", id=action["id"], ok=True, run_id="prior-run")
        await self.result("paused")

    async def test_read_only_even_when_a_model_proposes_writing(self):
        await self.start(read_only=True)
        await self.capture()
        await self.predict(dict(verb="click", x=500, y=500))
        await self.result("paused")

    async def test_negative_final_review_revokes_the_provisional_summary(self):
        await self.start()
        await self.capture("cobalt")
        await self.predict(dict(verb="done", text="unverified-detail"))
        await self.capture("changed")
        await self.predict(dict(task_completed=False, should_continue=False, next_action_plan=""))
        self.assertNotIn("unverified-detail", await self.result("paused"))

    async def test_question_is_terminal_until_user_replies(self):
        await self.start()
        await self.capture()
        await self.predict(dict(verb="question", text="请指定填写位置。"))
        self.assertEqual(await self.result("question"), "请指定填写位置。")

    async def test_rejected_action_ends_without_another_frame(self):
        await self.start()
        await self.capture()
        await self.predict(dict(verb="scroll", x=420, y=310, dy=-250))
        await self.action("scroll", dict(x=420, y=310, dy=-250), ok=False)
        await self.result("paused")

    async def test_untrusted_key_command_never_dispatched(self):
        await self.start()
        await self.capture()
        await self.predict(dict(verb="press", key="return"))
        await self.result("paused")

    async def test_no_rerun_after_bad_frame(self):
        await self.start()
        await self.capture()
        await self.predict(dict(verb="click", x=300, y=300))
        await self.action("click", dict(x=300, y=300))
        cap = await self.receive("capture")
        await self.send("frame", id=cap["id"], width=600, height=300, jpeg="not-a-frame")
        await self.result("paused")

    async def test_parent_eof_while_awaiting_prediction(self):
        await self.start()
        await self.capture()
        await self.receive("vision")
        self.proc.stdin.close()
        await asyncio.wait_for(self.proc.wait(), 3)


class VisionContract(unittest.IsolatedAsyncioTestCase):
    """No network. Inspect the direct-API request at the HTTP transport boundary."""

    def test_commands_are_atomic_and_preserve_literal_text(self):
        for command in [
            '{"verb":"type","text":"one\\ntwo"}', '{"verb":"click","x":false,"y":1}',
            '{"verb":"click","x":1000,"y":1}', '{"verb":"click","x":1,"x":2,"y":1}',
            '{"verb":"click","x":2,"y":1,"button":"right"}', '{"verb":"scroll","dy":1}', '{"verb":"scroll","x":1,"y":0,"dy":601}',
            '{"verb":"type","text":"a"}\n{"verb":"type","text":"b"}',
        ]:
            with self.subTest(command=command), self.assertRaises(ValueError):
                validated_action(command)
        text = '“Élan” · literal | #'
        self.assertEqual(validated_action(json.dumps(dict(verb="type", text=text)))["text"], text)

    async def invoke(self, handler):
        api_key = "synthetic-test-only"
        requests, frames, dispatched = [], [], []

        class Channel:
            def require_live(self):
                pass

            async def request(self, kind, expected, **fields):
                if kind == "capture":
                    frames.append(window(str(len(frames))))
                    return dict(id=len(frames), width=600, height=300, jpeg=frames[-1])
                dispatched.append((kind, fields))
                raise ValueError("unexpected dispatch")

        def answer(request):
            requests.append((request, frames[-1]))
            return handler(request)

        make_client = httpx.AsyncClient

        def isolated(**kwargs):
            return make_client(transport=httpx.MockTransport(answer), **kwargs)

        with patch.dict(os.environ, {}, clear=True), patch("leap_skydive.httpx.AsyncClient", isolated):
            result = await run_task(Channel(), "核对当前窗口", "gpt-5.4-mini", api_key, False)
        self.assertFalse(dispatched)
        for req, frame in requests:
            self.assertEqual(str(req.url), "https://api.openai.com/v1/chat/completions")
            self.assertEqual(req.headers["Authorization"], "Bearer " + api_key)
            self.assertNotIn(api_key.encode(), req.content)
            body = json.loads(req.content)
            self.assertEqual(body["model"], "gpt-5.4-mini")
            self.assertIs(body["store"], False)
            self.assertEqual(req.content.count(b"data:image/jpeg;base64,"), 1)
            self.assertIn(frame.encode(), req.content)
        return result, requests

    async def test_only_the_current_frame_goes_to_the_selected_api(self):
        def answer(request):
            if json.loads(request.content)["stream"]:
                command = json.dumps(dict(verb="done", text="已核对"))
                chunk = {"choices": [{"delta": {"content": command}, "finish_reason": "stop"}]}
                return httpx.Response(200, text=f"data: {json.dumps(chunk)}\n\ndata: [DONE]\n\n")
            decision = json.dumps(dict(task_completed=True, should_continue=False, next_action_plan=""))
            return httpx.Response(200, json={"choices": [{"message": {"content": decision}, "finish_reason": "stop"}]})

        result, requests = await self.invoke(answer)
        self.assertEqual(result, ("completed", "已核对"))
        self.assertEqual(len(requests), 2)
        self.assertNotEqual(requests[0][1], requests[1][1])

    async def test_failures_do_not_retry_redirect_leak_or_dispatch(self):
        def timeout(request):
            raise httpx.ReadTimeout("private-response")

        partial = {"choices": [{"delta": {"content": '{"verb":"click","x":100,"y":200}'}, "finish_reason": None}]}
        for answer in (
            timeout,
            lambda req: httpx.Response(429, text="private-response"),
            lambda req: httpx.Response(302, headers={"Location": "https://other.invalid/"}),
            lambda req: httpx.Response(200, text=f"data: {json.dumps(partial)}\n\n"),
        ):
            with self.subTest(answer=answer):
                result, requests = await self.invoke(answer)
                self.assertEqual(result[0], "paused")
                self.assertNotIn("private-response", result[1])
                self.assertEqual(len(requests), 1)

    async def test_cancellation_interrupts_in_flight_vision(self):
        entered, closed = asyncio.Event(), asyncio.Event()
        attempts = 0

        async def stalled(request):
            nonlocal attempts
            attempts += 1
            entered.set()
            try:
                await asyncio.Future()
            finally:
                closed.set()

        task = asyncio.create_task(self.invoke(stalled))
        try:
            await asyncio.wait_for(entered.wait(), 2)
        finally:
            task.cancel()
        with self.assertRaises(asyncio.CancelledError):
            await asyncio.wait_for(task, 2)
        self.assertTrue(closed.is_set())
        self.assertEqual(attempts, 1)


if __name__ == "__main__":
    unittest.main()
