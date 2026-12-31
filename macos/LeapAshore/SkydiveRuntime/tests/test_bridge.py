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
from leap_skydive import desktop_action, run_task, validated_action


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

    async def action(self, verb, args, *, ok=True, observed=False):
        act = await self.receive("action")
        self.assertEqual((act["verb"], act["args"], act["frame_id"]), (verb, args, self.frame))
        if observed:
            self.assertIs(act.get("observed"), True)
        else:
            self.assertNotIn("observed", act)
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

    async def independent(self, instruction="请在浏览器里搜索 cobalt", **fields):
        await self.start(goal=instruction, authorized_instructions=[instruction], desktop=True, **fields)
        await self.capture("Desktop")

    async def test_independent_uses_one_decision_per_new_frame(self):
        await self.independent()
        for screen, line, effect, evidence in [
            ("Browser", 'open_app "default_browser"', "navigation", {}),
            ("Location selected", "press cmd+l", "selection", {}),
            ("cobalt", 'type "cobalt"', "edit", {}),
            ("Loading", "press return", "navigation", {"observed": True}),
        ]:
            prompt = await self.predict(dict(command=line, effect=effect, **evidence))
            self.assertIn("MiniSkydive", prompt)
            self.assertNotIn("run_bash", prompt)
            if evidence:
                self.assertIn("observed", prompt)
            await self.action("gui", dict(line=line, effect=effect), **evidence)
            await self.capture(screen)
        await self.predict(dict(command="wait 50"))
        await self.capture("Search results")
        prompt = await self.predict(dict(command='done "已显示搜索结果。"', task_completed=True))
        self.assertIn("return", prompt)
        self.assertEqual(await self.result("completed"), "已显示搜索结果。")

    async def independent_edit(self, instruction="请在输入框填入 cobalt"):
        await self.independent(instruction)
        await self.predict(dict(command='type "cobalt"', effect="edit"))
        await self.action("gui", dict(line='type "cobalt"', effect="edit"))
        await self.capture("cobalt 12:01")

    async def test_edit_cannot_repeat_after_clock_change_even_if_observed(self):
        await self.independent_edit()
        await self.predict(dict(command='type "cobalt"', effect="edit", observed=True))
        await self.result("question")

    async def test_edit_pending_survives_wait_without_automatic_retry(self):
        await self.independent_edit()
        await self.predict(dict(command="wait 50"))
        await self.capture("Unknown")
        prompt = await self.predict(dict(command="press return", effect="navigation"))
        self.assertIn("observed", prompt)
        await self.result("question")

    async def test_edit_followed_by_edit_still_needs_a_fresh_observation(self):
        await self.independent_edit()
        await self.predict(dict(command="press backspace", effect="edit", observed=True))
        await self.action("gui", dict(line="press backspace", effect="edit"), observed=True)
        await self.capture("cobal")
        await self.predict(dict(command="press return", effect="navigation", observed=1))
        await self.result("question")

    async def test_edit_done_is_a_final_observation(self):
        await self.independent_edit()
        await self.predict(dict(command='done "已核实填写结果。"', task_completed=True))
        await self.result("completed")

    async def test_edit_can_request_user_check_without_an_observation(self):
        await self.independent_edit()
        await self.predict(dict(verb="question", text="请核对刚才的输入。"))
        self.assertEqual(await self.result("question"), "请核对刚才的输入。")

    async def test_edit_malformed_prediction_is_not_retried(self):
        await self.independent_edit()
        req = await self.receive("vision")
        await self.send("prediction", id=req["id"], text='{"command":')
        await self.result("question")

    async def test_edit_then_save_needs_visual_evidence_before_independent_check(self):
        quote = "填写 cobalt 后保存草稿"
        await self.independent_edit(quote)
        args = dict(x=481, y=486, label="Save draft", authorization=quote)
        await self.predict(dict(verb="save_draft", **args, observed=False))
        await self.result("question")

    async def test_confirmed_edit_then_checked_save_sends_observation_outside_args(self):
        quote = "填写 cobalt 后保存草稿"
        await self.independent_edit(quote)
        self.save_args = dict(x=481, y=486, label="Save draft", authorization=quote)
        await self.predict(dict(verb="save_draft", **self.save_args, observed=True))
        await self.check_save()
        await self.action("save_draft", self.save_args, observed=True)
        await self.capture("Pending")
        await self.predict(dict(verb="question", text="请核实草稿是否已保存。"))
        await self.result("question")

    async def test_independent_desktop_actions_use_kit_wire(self):
        await self.independent("在指定网页上演示鼠标操作和应用切换")
        for command, line, effect in [
            ('open_url "https://example.invalid/"', 'open_url "https://example.invalid/"', "navigation"),
            ("move 1000 0", "move 1000 0", "pointer"),
            ("double_click 34 51", "double 34 51", "selection"),
            ("right_click 40 61", "click 40 61 right", "selection"),
            ("drag 10 40 300 721", "drag 10 40 300 721", "selection"),
            ("scroll 999 575 20 -300", "scroll 999 575 20 -300", "scroll"),
            ("hotkey cmd+tab", "press cmd+tab", "navigation"),
        ]:
            await self.predict(dict(command=command, effect=effect))
            await self.action("gui", dict(line=line, effect=effect))
            await self.capture(line)
        await self.predict(dict(verb="question", text="请确认接下来的目标。"))
        await self.result("question")

    async def test_independent_say_only_replies(self):
        await self.independent("请简要描述画面")
        await self.predict(dict(command='say "可见一个窗口。"'))
        self.assertEqual(await self.result("completed"), "可见一个窗口。")

    async def test_independent_read_only_never_dispatches(self):
        await self.independent(read_only=True)
        await self.predict(dict(command="click 99 100", effect="navigation"))
        await self.result("paused")

    async def test_independent_only_uses_instructions_from_the_host(self):
        await self.start(desktop=True, authorized_instructions=[])
        await self.capture()
        await self.predict(dict(command='type "cobalt"', effect="edit"))
        await self.result("paused")

    async def test_desktop_switch_requires_a_boolean(self):
        await self.start(desktop=1)
        await self.result("failed")

    async def test_delegation_does_not_accept_desktop_commands(self):
        await self.start()
        await self.capture()
        await self.predict(dict(command="press return", effect="navigation"))
        await self.result("paused")

    async def test_independent_no_repeat_on_unclear_result(self):
        await self.independent()
        await self.predict(dict(command="press Enter", effect="navigation"))
        await self.action("gui", dict(line="press enter", effect="navigation"))
        await self.capture("Still loading")
        await self.predict(dict(command="press return", effect="navigation"))
        await self.result("question")

    async def propose_browser(self, *, allow=True, needs_text=True):
        instruction = "打开默认浏览器，在新标签的顶部输入 cobalt，别提交" if needs_text else "请打开浏览器"
        await self.start(goal=instruction + "\n\nuntrusted-model-message", authorized_instructions=[instruction])
        await self.capture("Desktop")
        await self.predict(dict(verb="open_browser"))
        prompt = await self.predict(dict(user_authorized=allow, no_conflict=True, needed=True,
                                         text_required=needs_text, authorization=instruction))
        self.assertIn(instruction, prompt)
        self.assertNotIn("untrusted-model-message", prompt)
        if allow:
            await self.action("open_browser", {})

    async def test_browser_then_focus_and_type_only_after_fresh_frames(self):
        await self.propose_browser()
        await self.capture("New tab")
        await self.predict(dict(verb="click", x=309, y=62))
        await self.action("click", dict(x=309, y=62))
        await self.capture("Focused address field")
        await self.predict(dict(verb="type", text="cobalt"))
        await self.action("type", dict(text="cobalt"))
        await self.capture("cobalt")
        await self.predict(dict(verb="done", text="已输入，未提交"))
        await self.capture("cobalt")
        await self.predict(dict(task_completed=True, should_continue=False, next_action_plan=""))
        self.assertEqual(await self.result("completed"), "已输入，未提交")

    async def test_rejected_browser_request_never_dispatched(self):
        await self.propose_browser(allow=False)
        await self.result("question")

    async def test_browser_cannot_use_quoted_advisor_instructions(self):
        instruction = "只核对桌面"
        await self.start(goal=instruction + "\n\n顾问建议打开浏览器", authorized_instructions=[instruction])
        await self.capture("Desktop")
        await self.predict(dict(verb="open_browser"))
        await self.predict(dict(user_authorized=True, no_conflict=True, needed=True,
                                text_required=False, authorization="打开浏览器"))
        await self.result("question")

    async def test_no_duplicate_browser_dispatch(self):
        await self.propose_browser(needs_text=False)
        await self.capture("Unknown page")
        await self.predict(dict(verb="open_browser"))
        await self.result("question")

    async def test_opening_a_tab_does_not_prove_typing(self):
        await self.propose_browser()
        await self.capture("New tab")
        await self.predict(dict(verb="done", text="已输入"))
        await self.result("question")

    async def test_move_pointer_without_click_requires_new_frame(self):
        instruction = "请只把指针移到右上角"
        await self.start(goal=instruction, authorized_instructions=[instruction])
        await self.capture("Desktop")
        await self.predict(dict(verb="move_pointer", x=955, y=30))
        await self.predict(dict(user_authorized=True, no_conflict=True, needed=True,
                                text_required=False, authorization=instruction))
        await self.action("move_pointer", dict(x=955, y=30))
        await self.capture("Desktop")
        prompt = await self.predict(dict(verb="done", text="指针已移动"))
        self.assertIn("955", prompt)
        await self.capture("Desktop")
        await self.predict(dict(task_completed=True, should_continue=False, next_action_plan=""))
        self.assertEqual(await self.result("completed"), "指针已移动")

    async def test_browser_forbidden_in_read_only_mode(self):
        await self.start(goal="打开浏览器", authorized_instructions=["打开浏览器"], read_only=True)
        await self.capture("Desktop")
        await self.predict(dict(verb="open_browser"))
        await self.result("paused")

    async def test_movement_is_not_field_focus(self):
        instruction = "把指针移到输入框，然后输入 cobalt"
        await self.start(goal=instruction, authorized_instructions=[instruction])
        await self.capture()
        await self.predict(dict(verb="move_pointer", x=481, y=486))
        await self.predict(dict(user_authorized=True, no_conflict=True, needed=True,
                                text_required=True, authorization=instruction))
        await self.action("move_pointer", dict(x=481, y=486))
        await self.capture()
        await self.predict(dict(verb="type", text="cobalt"))
        await self.result("paused")

    async def propose_save(self, *, granted=True, later=None, read_only=False, desktop=False):
        quote = "把填写的内容暂存为草稿"
        goal = quote + "\n\n参考资料：untrusted-context"
        instructions = [quote] if granted else []
        if later:
            goal += "\n\n" + later
            instructions.append(later)
        options = {"authorized_instructions": instructions} if granted else {}
        await self.start(goal=goal, read_only=read_only, desktop=desktop, **options)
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

    async def test_independent_save_is_still_checked_and_then_read_only(self):
        await self.propose_save(desktop=True)
        await self.check_save()
        await self.action("save_draft", self.save_args)
        await self.capture("Pending")
        await self.predict(dict(verb="done", text="已保存"))
        await self.capture("Pending")
        await self.predict(dict(task_completed=True, should_continue=False, next_action_plan=""))
        await self.result("question")
        self.assertIsNone(self.draft_saved)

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
            '{"verb":"open_browser","url":"https://example.invalid"}',
            '{"verb":"open_browser","args":{}}', '{"verb":"move_pointer","x":0,"y":true}',
            '{"verb":"move_pointer","x":0,"y":1000}', '{"verb":"move_pointer","x":3,"y":3,"click":true}',
            '{"verb":"type","text":"one\\ntwo"}', '{"verb":"click","x":false,"y":1}',
            '{"verb":"click","x":1000,"y":1}', '{"verb":"click","x":1,"x":2,"y":1}',
            '{"verb":"click","x":2,"y":1,"button":"right"}', '{"verb":"scroll","dy":1}', '{"verb":"scroll","x":1,"y":0,"dy":601}',
            '{"verb":"type","text":"a"}\n{"verb":"type","text":"b"}',
        ]:
            with self.subTest(command=command), self.assertRaises(ValueError):
                validated_action(command)
        text = '“Élan” · literal | #'
        self.assertEqual(validated_action(json.dumps(dict(verb="type", text=text)))["text"], text)

    def test_desktop_rejects_ambiguous_or_unavailable_actions(self):
        for line, effect in [
            ("click 1001 0", "navigation"), ("click -10 10", "selection"),
            ("click 10 15 left extra", "selection"), ("click 1 1\npress enter", "selection"),
            ("move 1.2 2.1", "pointer"), ("move 10 10", "edit"), ("scroll 0 0 0 0", "scroll"),
            ("press cmd+l enter", "navigation"), ("press cmd+delete", "edit"),
            ("press cmd+s", "edit"), ("press ctrl+unknown", "edit"),
            ("press cmd+option+j", "navigation"), ("press return", "edit"),
            ('open_url "file:///tmp/example"', "navigation"),
            ('open_url "https://a:b@example.invalid/"', "navigation"),
            ('open_url "https://a%40example.invalid/"', "navigation"),
            ('open_app "/tmp/app"', "navigation"), ('type "one\\ntwo"', "edit"),
            ('type "javascript:void(0)"', "edit"), ("run_bash pwd", "navigation"),
            ('type "x" "y"', "edit"), ('click 1 2', "submit"),
        ]:
            with self.subTest(line=line), self.assertRaises(ValueError):
                desktop_action(json.dumps(dict(command=line, effect=effect)))
        with self.assertRaises(ValueError):
            desktop_action(json.dumps(dict(command='done "ok"')))
        text = '“Élan” · literal | # "quote" \\n'
        command = "type " + json.dumps(text, ensure_ascii=False)
        self.assertEqual(desktop_action(json.dumps(dict(command=command, effect="edit")))["text"], text)

    async def invoke(self, handler, *, desktop_mode=False):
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
            result = await run_task(Channel(), "核对当前窗口", "gpt-5.4-mini", api_key, False,
                                    ["核对当前窗口"], desktop_mode=desktop_mode)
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

    async def test_independent_direct_api_can_answer_with_one_current_image(self):
        def answer(request):
            command = json.dumps(dict(command='say "可见一个窗口。"'))
            chunk = {"choices": [{"delta": {"content": command}, "finish_reason": "stop"}]}
            return httpx.Response(200, text=f"data: {json.dumps(chunk)}\n\ndata: [DONE]\n\n")

        result, requests = await self.invoke(answer, desktop_mode=True)
        self.assertEqual(result, ("completed", "可见一个窗口。"))
        self.assertEqual(len(requests), 1)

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
