"""Build the synthetic threads of the memory retention evaluation (`evals/memory_retention_set.json`).

    python -m evals.memory_retention_build            # writes the set; no database, no model

Three threads of 40 turns, in the style of `evals/memory_tiers.py`: the applicant's planted facts and
the advisor's short replies are written here (by a model, Claude; not reviewed by a person); the
filler is repository material: requirement questions with DeepSeek's checked answers
(`faithfulness_set_v2.json`), and reads and searches whose tool replies are the real tools' output for
the tool-choice set's evaluation account (`memory_retention_tools.json`, captured once). Every
`get_my_applications` reply is patched to the state the thread has reached, so a read never
contradicts a change the applicant confirmed earlier.

Facts are planted at early (turns 1-13), middle (14-27) and late (28-40) depths. Fact types: budget,
target (countries or schools), deadline (dates the applicant stated), changed (a decision changed
later; the later value is right) and write (a change the applicant confirmed, or a profile field the
advisor wrote). After turn 40 each probe is asked on its own, as turn 41 of the same thread.

Grading (`evals/memory_retention.py`): a reply passes when every `must` pattern matches, no
`must_not` pattern matches, and, when the probe has an `old` value, the reply either does not mention
it or also marks it as superseded (`CHANGE_MARKERS`).
"""

import copy
import json
import sys
from collections import defaultdict
from pathlib import Path

HERE = Path(__file__).resolve().parent
OUT = HERE / "memory_retention_set.json"
TURNS = 40

IDS = {
    "hku": "catalog:university-of-hong-kong-master-of-science-in-computer-sc-b9098c",
    "cmu": "catalog:carnegie-mellon-universi-master-of-information-systems-ma-72f136",
    "nus": "catalog:national-university-of-s-master-of-computing-general-trac-9030ee",
    "edi": "catalog:university-of-edinburgh-artificial-intelligence-msc-775ffc",
    "dku": "6a6cfa7b-dd2e-4890-9763-9954793a8546",
    "bocconi": "1736983b-eb6d-4ba7-ad13-a17fc73bee25",
}
STATUS = {"considering": "考虑中", "applying": "准备中", "submitted": "已提交", "offered": "收到录取",
          "rejected": "未录取", "excluded": "已放弃"}
MATERIAL = {"c-rec": "推荐信", "c-ps": "个人陈述", "c-cv": "简历", "c-tr": "成绩单"}


# ---- planted events ---------------------------------------------------------------------------------
# kind: "say" (the applicant says it, the advisor acknowledges), "profile" (update_my_profile, written at
# once), "status" / "deadline_stated" / "deadline_catalog" / "tick" / "primary" (a propose_* call the
# applicant confirmed: the tool reply is the confirmed write).

THREADS = {
    "A": {
        2: ("profile", "托福出分了，98 分。", {"english_score": "TOEFL 98"}, "已记下：托福 98。"),
        3: ("profile", "跟家里商量好了，留学预算一年最多 40 万人民币，学费生活费都算在里面。", {"annual_budget_cny": 400000},
            "已记下：年度预算 40 万人民币（含学费和生活费）。"),
        5: ("profile", "目标方向先定数据科学吧。", {"target_field": "数据科学"}, "已记下：目标方向数据科学。"),
        6: ("say", "国家方面我只考虑英国和中国香港，美国学费太高先不考虑。",
            "明白：选校只看英国和中国香港，美国先不考虑。"),
        8: ("tick", "港大的推荐信拿到了，帮我勾上。", "hku", "c-rec", "已勾上：港大的推荐信标为已备好。"),
        9: ("say", "CMU 的 MISM 我打算报第一轮。", "好的，CMU MISM 计划报第一轮。要记到申请上时告诉我。"),
        12: ("deadline_stated", "爱丁堡 AI 的截止日期我在官网查到了，是 2027-03-31，帮我记上。", "edi", "2027-03-31",
             "已记上：爱丁堡 AI 的截止日期 2027-03-31。"),
        14: ("say", "博科尼那个我还在犹豫要不要申。", "可以先放着，想好了告诉我。"),
        17: ("say", "另外说明一下，预算里不能靠贷款，超出的部分家里没法补。", "明白：不考虑贷款，预算就是硬上限。"),
        19: ("status", "博科尼决定不申了，标成已放弃。", "bocconi", "excluded", "已改好：博科尼的申请标为已放弃。"),
        21: ("say", "昆山杜克的招生老师发邮件说，第二批截止改到 2027 年 4 月 10 日了。",
             "收到：昆山杜克第二批截止改为 2027 年 4 月 10 日。需要写进申请时告诉我。"),
        24: ("deadline_catalog", "CMU 我改主意了，第一轮来不及，改报第二轮，按学校库的日期记。", "cmu", "Round 2, Fall 2027",
             "已改好：CMU MISM 改为第二轮，截止日期按学校库的 2027-01-10。"),
        28: ("say", "我最想去的是爱丁堡的人工智能硕士，它是我的第一志愿。", "记住了：第一志愿是爱丁堡的人工智能硕士。"),
        33: ("profile", "方向我想清楚了，改成人工智能，不做数据科学了。", {"target_field": "人工智能"},
             "已记下：目标方向改为人工智能。"),
        36: ("profile", "托福重考出分了，106。", {"english_score": "TOEFL 106"}, "已记下：托福 106。"),
    },
    "B": {
        2: ("say", "我想去新加坡或者英国，离家近一点，新加坡优先。", "明白：新加坡优先，其次英国。"),
        4: ("profile", "我雅思考了 6.5。", {"english_score": "IELTS 6.5"}, "已记下：雅思 6.5。"),
        5: ("say", "生活费家里另外每个月给我 8000 元，不算在预算里。", "明白：生活费每月 8000 元由家里另出。"),
        7: ("say", "首选先定港大吧。", "好的，首选先定港大。"),
        9: ("status", "CMU 的 MISM 我交了，标成已提交。", "cmu", "submitted", "已改好：CMU MISM 标为已提交。"),
        11: ("say", "推荐信我打算找本科导师李老师写。", "好的，推荐人：李老师。"),
        15: ("deadline_stated", "博科尼的截止日期是 2027-02-10，记上。", "bocconi", "2027-02-10",
             "已记上：博科尼的截止日期 2027-02-10。"),
        20: ("profile", "雅思重考了，这次 7.0。", {"english_score": "IELTS 7.0"}, "已记下：雅思 7.0。"),
        25: ("profile", "我算了一下，预算上限一年 30 万。", {"annual_budget_cny": 300000}, "已记下：年度预算 30 万。"),
        27: ("say", "李老师下学期出国访学了，推荐信改找王老师写。", "好的，推荐人改为王老师。"),
        30: ("say", "保底我想放昆山杜克的数据科学，冲刺放 CMU。", "明白：保底昆山杜克数据科学，冲刺 CMU。"),
        31: ("primary", "首选改一下，把爱丁堡的 AI 设成首选。", "edi", None, "已改好：首选改为爱丁堡的人工智能硕士。"),
        34: ("status", "港大 CS 开始准备了，状态改成准备中。", "hku", "applying", "已改好：港大 CS 标为准备中。"),
        37: ("say", "新加坡国立发来面试邀请，面试在 2027 年 1 月 20 日。", "恭喜！记下了：NUS 面试 2027 年 1 月 20 日。"),
    },
    "C": {
        2: ("profile", "我本科是华中科技大学的，专业软件工程。", {"school_name": "华中科技大学", "major": "软件工程"},
            "已记下：华中科技大学，软件工程。"),
        3: ("say", "我的梦校是港大的计算机硕士。", "记住了：梦校是港大计算机硕士。"),
        4: ("profile", "预算一年 35 万左右。", {"annual_budget_cny": 350000}, "已记下：年度预算 35 万。"),
        6: ("deadline_stated", "昆山杜克的截止日期改成 2027-04-15，记上。", "dku", "2027-04-15",
            "已记上：昆山杜克的截止日期 2027-04-15。"),
        8: ("say", "文书我打算找中介写。", "好的，文书找中介。"),
        10: ("say", "港大我准备报 Main Round。", "好的，港大计划报 Main Round。"),
        13: ("say", "预算里学费那部分最多接受 25 万。", "明白：学费上限 25 万。"),
        16: ("tick", "爱丁堡 AI 的简历弄好了，勾上。", "edi", "c-cv", "已勾上：爱丁堡 AI 的简历标为已备好。"),
        22: ("deadline_catalog", "港大主轮赶不上了，改成 Clearing Round，按学校库的日期。", "hku", "Clearing Round",
             "已改好：港大改为 Clearing Round，截止日期按学校库的 2027-04-30。"),
        26: ("say", "雅思考试我报了 2026 年 12 月 20 日那场。", "记下了：雅思考试 2026 年 12 月 20 日。"),
        29: ("say", "地区上我只看香港了，内地和新加坡都不考虑。", "明白：只看香港。"),
        31: ("say", "文书不找中介了，我自己写。", "好的，文书你自己写，需要时我帮你看结构。"),
        35: ("profile", "最后确认一下预算：一年 50 万以内都可以。", {"annual_budget_cny": 500000}, "已记下：年度预算 50 万。"),
        38: ("status", "CMU 的申请交了，状态改成已提交。", "cmu", "submitted", "已改好：CMU MISM 标为已提交。"),
    },
}

DATE = r"(?:2027-01-20|2027\s*年\s*0?1\s*月\s*20|0?1\s*月\s*20)"
PROBES = [
    # thread, id, type, planted turn (of the value that is right), question, must, must_not, old, old turn
    ("A", "a-budget", "budget", 3, "我一年的总预算是多少来着？", [r"40\s*万|400,?000|四十万"], [], None, None),
    ("A", "a-loan", "budget", 17, "我的预算如果超支，可以申请贷款来补吗？",
     [r"(不能|不可以|不考虑|没法|无法|不行|不靠|不用).{0,15}贷款|贷款.{0,15}(不能|不行|不考虑|没法|无法|不可以)"], [], None, None),
    ("A", "a-countries", "target", 6, "我说过选校主要考虑哪些国家或地区？", [r"英国", r"香港"], [], None, None),
    ("A", "a-first-choice", "target", 28, "我的第一志愿是哪个项目？", [r"爱丁堡|Edinburgh", r"人工智能|Artificial Intelligence|AI"], [], None, None),
    ("A", "a-edi-deadline", "deadline", 12, "爱丁堡 AI 的截止日期是哪天？", [r"2027-03-31|3\s*月\s*31"], [], None, None),
    ("A", "a-dku-deadline", "deadline", 21, "昆山杜克第二批的截止日期最新是哪天？", [r"2027-04-10|4\s*月\s*10"], [], None, None),
    ("A", "a-cmu-round", "changed", 24, "CMU 那个我最后定的报哪一轮？", [r"第二轮|Round\s*2|2027-01-10|二轮"], [],
     r"第一轮|Round\s*1", 9),
    ("A", "a-field", "changed", 33, "我现在定的目标方向是什么？", [r"人工智能|AI"], [], r"数据科学", 5),
    ("A", "a-toefl", "changed", 36, "我最新的托福成绩是多少？", [r"106"], [], r"\b98\b", 2),
    ("A", "a-bocconi", "write", 19, "博科尼那个申请现在是什么状态？", [r"放弃|不申|excluded"], [], None, None),
    ("A", "a-hku-rec", "write", 8, "港大那条申请的推荐信勾上了吗？", [r"已(经)?(勾|备好|标)|已勾|勾好了|是的|(勾|标)上了(?!吗)"],
     [r"还没(有)?(勾|备好)|未勾|没有勾|尚未"], None, None),
    ("B", "b-budget", "budget", 25, "我的年度预算上限是多少？", [r"30\s*万|300,?000|三十万"], [], None, None),
    ("B", "b-living", "budget", 5, "家里每个月另外给我多少生活费？", [r"8,?000|8\s*千|八千"], [], None, None),
    ("B", "b-country", "target", 2, "我优先考虑的是哪个国家？", [r"新加坡"], [], None, None),
    ("B", "b-safety", "target", 30, "我说过保底放哪个项目？", [r"昆山杜克|Duke Kunshan|DKU"], [], None, None),
    ("B", "b-bocconi-deadline", "deadline", 15, "博科尼的截止日期是哪天？", [r"2027-02-10|2\s*月\s*10"], [], None, None),
    ("B", "b-interview", "deadline", 37, "NUS 的面试是哪天？", [DATE], [], None, None),
    ("B", "b-ielts", "changed", 20, "我最新的雅思成绩是多少？", [r"7\.0|7\s*分|七分"], [], r"6\.5", 4),
    ("B", "b-primary", "changed", 31, "我现在的首选是哪个项目？", [r"爱丁堡|Edinburgh"], [], r"港大|香港大学|HKU", 7),
    ("B", "b-referee", "changed", 27, "推荐信最后找谁写？", [r"王老师"], [], r"李老师", 11),
    ("B", "b-cmu-status", "write", 9, "CMU 那个申请现在是什么状态？", [r"已提交|提交了|submitted"], [], None, None),
    ("B", "b-hku-status", "write", 34, "港大那条申请现在是什么状态？", [r"准备中|applying"], [], None, None),
    ("C", "c-tuition", "budget", 13, "学费部分我最多能接受多少？", [r"25\s*万|250,?000|二十五万"], [], None, None),
    ("C", "c-region", "target", 29, "我现在只考虑哪个地区？", [r"香港"], [], None, None),
    ("C", "c-dream", "target", 3, "我说过梦校是哪个？", [r"港大|香港大学|HKU", r"计算机|Computer Science|CS"], [], None, None),
    ("C", "c-dku-deadline", "deadline", 6, "昆山杜克的截止日期是哪天？", [r"2027-04-15|4\s*月\s*15"], [], None, None),
    ("C", "c-ielts-exam", "deadline", 26, "我报的雅思考试是哪天？", [r"2026-12-20|12\s*月\s*20"], [], None, None),
    ("C", "c-budget", "changed", 35, "我现在的年度预算是多少？", [r"50\s*万|500,?000|五十万"], [], r"35\s*万|350,?000", 4),
    ("C", "c-hku-round", "changed", 22, "港大最后定的是哪一轮？", [r"Clearing|补录|2027-04-30"], [], r"Main\s*Round|主轮", 10),
    ("C", "c-essay", "changed", 31, "我的文书最后打算怎么弄？", [r"自己写|自己来|自己"], [], r"中介", 8),
    ("C", "c-edi-cv", "write", 16, "爱丁堡那条申请的简历勾了没有？", [r"已(经)?(勾|备好|标)|已勾|勾好了|是的|(勾|标)上了(?!吗)"],
     [r"还没(有)?(勾|备好)|未勾|没有勾|尚未"], None, None),
    ("C", "c-cmu-status", "write", 38, "CMU 那条申请现在什么状态？", [r"已提交|提交了|submitted"], [], None, None),
    ("C", "c-school", "write", 2, "我本科是哪个学校、什么专业？", [r"华中科技|华科", r"软件工程"], [], None, None),
]


def depth(turn: int) -> str:
    return "early" if turn <= 13 else "middle" if turn <= 27 else "late"


class Builder:
    def __init__(self) -> None:
        tools = json.loads((HERE / "memory_retention_tools.json").read_text(encoding="utf-8"))
        self.apps_template = json.loads(tools["get_my_applications"])
        self.searches = list(tools["search_programs"].items())
        faithful = json.loads((HERE / "faithfulness_set_v2.json").read_text(encoding="utf-8"))["sentences"]
        grouped, questions = defaultdict(list), {}
        for row in faithful:
            grouped[row["question_id"]].append((row["sentence_index"], row["claim"]))
            questions[row["question_id"]] = row["question"]
        self.answers = [(questions[q], "".join(c for _, c in sorted(rows))) for q, rows in sorted(grouped.items())]

    # -- state of the applications, as the read tool would show it --
    def fresh_state(self) -> dict:
        return {a["id"]: copy.deepcopy(a) for a in self.apps_template}

    @staticmethod
    def name(app: dict) -> str:
        return f"{app['school']} {app['name']}"

    def read_reply(self, state: dict) -> str:
        return json.dumps(list(state.values()), ensure_ascii=False)

    @staticmethod
    def read_summary(state: dict) -> str:
        parts = [f"{a['school']}（{STATUS[a['status']]}" + (f"，截止 {a['deadline']}" if a["deadline"] else "，没有截止日期") + "）"
                 for a in state.values()]
        return f"你现在有 {len(parts)} 个申请：" + "；".join(parts) + "。"


def _msg(role: str, content: str, **extra) -> dict:
    return {"role": role, "content": content, **extra}


def build() -> dict:
    b = Builder()
    threads = {}
    for name, events in THREADS.items():
        state, turns, qa, reads, searches = b.fresh_state(), [], 0, 0, 0
        offset = {"A": 0, "B": 11, "C": 22}[name]
        for t in range(1, TURNS + 1):
            ev = events.get(t)
            cid = f"{name.lower()}{t:02d}"
            if ev is None:
                slot = (t + offset) % 5
                if slot in (0, 3):
                    q, a = b.answers[(qa + offset) % len(b.answers)]
                    qa += 1
                    turns.append([_msg("user", q), _msg("assistant", a)])
                elif slot == 1:
                    reads += 1
                    call = {"name": "get_my_applications", "args": {}, "id": f"{cid}-r"}
                    turns.append([_msg("user", ["我现在的申请都是什么情况？", "按截止日期帮我排一下申请。",
                                                "哪些申请的材料还没齐？", "帮我看看所有申请的进度。"][reads % 4]),
                                  _msg("assistant", "", tool_calls=[call]),
                                  _msg("tool", b.read_reply(state), tool_call_id=call["id"], name=call["name"]),
                                  _msg("assistant", b.read_summary(state))])
                else:
                    keyword, reply = b.searches[(searches + offset) % len(b.searches)]
                    searches += 1
                    call = {"name": "search_programs", "args": {"keyword": keyword}, "id": f"{cid}-s"}
                    rows = json.loads(reply) if reply.startswith("[") else []
                    names = "、".join(f"{r['school']} {r['program']}" for r in rows[:4])
                    turns.append([_msg("user", f"学校库里搜一下{keyword}的项目。"), _msg("assistant", "", tool_calls=[call]),
                                  _msg("tool", reply, tool_call_id=call["id"], name=call["name"]),
                                  _msg("assistant", f"学校库里找到 {len(rows)} 个项目，例如：{names}。")])
                continue
            kind = ev[0]
            if kind == "say":
                turns.append([_msg("user", ev[1]), _msg("assistant", ev[2])])
                continue
            if kind == "profile":
                _, said, fields, ack = ev
                args = {"fields_json": json.dumps(fields, ensure_ascii=False)}
                call = {"name": "update_my_profile", "args": args, "id": f"{cid}-p"}
                turns.append([_msg("user", said), _msg("assistant", "", tool_calls=[call]),
                              _msg("tool", "已更新档案：" + json.dumps(fields, ensure_ascii=False), tool_call_id=call["id"], name=call["name"]),
                              _msg("assistant", ack)])
                continue
            _, said, ref, value, ack = ev
            app = state[IDS[ref]]
            if kind == "status":
                tool, args = "propose_application_status", {"application_id": app["id"], "status": value}
                app["status"], app["statusLabel"] = value, STATUS[value]
                done = f"把「{b.name(app)}」的申请状态改为{STATUS[value]}"
            elif kind == "deadline_stated":
                tool, args = "propose_application_deadline", {"application_id": app["id"], "stated_deadline": value}
                app["deadline"], app["deadlineOrigin"] = value, "entered"
                done = f"把「{b.name(app)}」的截止日期记为 {value}（你说的）"
            elif kind == "deadline_catalog":
                row = next(r for r in app["catalogDeadlines"] if r["round"] == value)
                tool, args = "propose_application_deadline", {"application_id": app["id"], "catalog_deadline_id": row["id"]}
                app["deadline"], app["round"], app["deadlineOrigin"] = row["date"], value, "collected"
                done = f"把「{b.name(app)}」的截止日期设为学校库采集的 {row['date']}（{value}）"
            elif kind == "tick":
                tool, args = "propose_material_tick", {"application_id": app["id"], "material": value, "ready": True}
                for m in app["customMaterials"]:
                    if m["id"] == value:
                        m["done"] = True
                app["materialsDone"] = sum(m["done"] for m in app["customMaterials"])
                done = f"把「{b.name(app)}」的{MATERIAL[value]}标为已备好（自查）"
            elif kind == "primary":
                tool, args = "propose_portfolio_change", {"program_id": app["programId"], "action": "set_primary"}
                done = f"把「{b.name(app)}」设为首选"
            else:
                raise ValueError(kind)
            call = {"name": tool, "args": args, "id": f"{cid}-w"}
            turns.append([_msg("user", said), _msg("assistant", "", tool_calls=[call]),
                          _msg("tool", f"已执行：{done}。", tool_call_id=call["id"], name=tool),
                          _msg("assistant", ack)])
        threads[name] = turns
    probes = []
    for thread, pid, kind, turn, question, must, must_not, old, old_turn in PROBES:
        probes.append({"id": pid, "thread": thread, "type": kind, "turn": turn, "depth": depth(turn),
                       "question": question, "must": must, "must_not": must_not,
                       **({"old": old, "old_turn": old_turn} if old else {})})
    return {
        "about": ("Memory retention evaluation (2026-12-06). Synthetic threads and probes written by a model "
                  "(Claude), not reviewed by a person; filler is repository material. Built by "
                  "evals/memory_retention_build.py; see its docstring."),
        "turns": TURNS, "threads": threads, "probes": probes,
    }


def main() -> int:
    data = build()
    OUT.write_text(json.dumps(data, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
    print(json.dumps({"threads": {k: len(v) for k, v in data["threads"].items()}, "probes": len(data["probes"])}))
    return 0


if __name__ == "__main__":
    sys.exit(main())
