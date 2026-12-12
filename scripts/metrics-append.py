#!/usr/bin/env python3
"""metrics.jsonl 的唯一写入路径 — 校验一行 JSON 后追加，防口径漂移与重复行。

用法（字段权威：core/metrics.md）：
  echo '<one-line-json>' | metrics-append.py             追加到 <artifact-root>/metrics/metrics.jsonl
  echo '<one-line-json>' | metrics-append.py --file <p>  测试用：写到指定文件

两种行形态：
  task 行 — handoff 时追加（无 "stage" 字段）。
  ship 行 — PR 落地后追加（"stage": "ship"）。
两种行都自动带上 flow_version（flow-version.sh 的输出，取不到写 null），不用手填。

校验不通过：exit 1 + stderr 原因，修正 JSON 后重试。
脚本自身异常（非校验拒绝）：按 fail-open 处理——人工追加并在报告里说明。
"""

import argparse
import datetime
import json
import re
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent / "lib"))
import devflow  # noqa: E402

_ROOT = devflow.artifact_root()
DEFAULT_FILE = (_ROOT / "metrics" / "metrics.jsonl") if _ROOT else None
TIERS = {"light", "standard", "high-risk"}
TYPE_RE = re.compile(r"^(bug|feature|ux|tech-debt)-(be|fe|fs)$")
MODES = {"interactive", "直通pr", "unattended"}
VERDICTS = {"通过", "有条件通过", "阻塞"}

# 2026-08-07 复盘：字段白名单机检。上期只查必填、不拒未知键，12 行自造字段
# （stage:"handoff"、kind:"task"、code_pass1/2、team_pass2 等）从盲区钻过，复盘时
# 全要人工归类。未知键一律拒绝；确需新字段先改这里，再在 core/metrics.md 补字段说明。
TASK_KEYS = {"task", "date", "tier", "type", "oracle_red", "ui_verified",
             "review_findings", "review_valid", "rounds", "stall",
             "subagents", "quality", "timing", "notes", "worktree", "tool", "flow_version"}
# tool（dev-flow）：驱动这次任务的 Agent 工具（claude / omp / …）。模型名在 timing.model。
# executor（旧流程 GPT 执行模式的字段）dev-flow 不接受：该模式已删除（docs/status.md），
# 写了就按未知键拒绝（2026-11-08）。
SHIP_KEYS = {"stage", "task", "date", "mode", "pr", "followup_commits",
             "team_review", "notes", "flow_version"}
FLOW_VERSION_RE = re.compile(r"v\d+\.\d+(\.\d+)?\+[0-9a-f]{7,40}(-dirty)?")
SUBAGENT_NAMES = {"code", "card", "gap", "solution"}
VERDICT_AGENT_KEYS = {"verdict", "findings", "addressed", "returned"}
GAP_AGENT_KEYS = {"status", "findings", "to_user", "material", "addressed", "returned"}
TIMING_KEYS = {"session", "wall_min", "agent_min", "wait_min", "away_min",
               "subagent_min", "out_ktok", "sub_ktok", "stages", "model",
               # 2026-11-17 成本字段，由 session-cost.py 产出（API 标价折算，只作横向比较）
               "cost_usd", "stage_cost_usd", "ctx_ktok_p50",
               # 2026-12-05 阶段计时拆解，由 stage-split.py 产出：审查模型实际耗时、全量回归耗时
               "review_model_min", "suite_min",
               # 2026-12-12 token 总量（含子代理），由 session-cost.py 产出；输出仍是 out_ktok + sub_ktok
               "in_ktok", "cache_write_ktok", "cache_read_ktok"}
STAGE_NAMES = {"intake", "solution", "build", "review", "ship", "unmarked",
               # 2026-09-18 五桶：oracle / implement / verify 合成 build；旧三键仍接受，历史行与旧打点兼容
               "oracle", "implement", "verify"}  # stage-mark.sh 白名单 + 未标注桶（2026-08-22）


def fail(msg: str) -> None:
    print(f"metrics-append: {msg}", file=sys.stderr)
    sys.exit(1)


def check_date(value, field="date"):
    try:
        datetime.date.fromisoformat(value)
    except (TypeError, ValueError):
        fail(f"{field} 必须是 YYYY-MM-DD，收到 {value!r}")


def require_int(obj: dict, key: str, where: str = ""):
    if not isinstance(obj.get(key), int):
        fail(f"{where}{key} 必须是整数")


def stamp_flow_version(rec: dict) -> None:
    """没给就补当前版本；给了（开工后 dev-flow 又更新过、补记旧任务）就只校验格式。"""
    if "flow_version" not in rec:
        try:
            r = subprocess.run(["bash", str(Path(__file__).resolve().parent / "flow-version.sh")],
                               capture_output=True, text=True, timeout=10)
            rec["flow_version"] = r.stdout.strip() or None
        except (OSError, subprocess.SubprocessError):
            rec["flow_version"] = None  # 版本取不到不能挡住记账
    v = rec["flow_version"]
    if v is not None and not (isinstance(v, str) and FLOW_VERSION_RE.fullmatch(v)):
        fail(f"flow_version 必须是 null 或 v0.1+fe986c2 这样的格式（可带 -dirty），收到 {v!r}；一般不用填，脚本自动写")


def validate_task(rec: dict) -> None:
    if "stage" in rec:
        fail('task 行不带 stage 键（ship 行才是 "stage": "ship"）；handoff 记录直接省略该键')
    unknown = sorted(set(rec) - TASK_KEYS)
    # 2026-11-17：文档原说「项目审查记 team_review」没写在哪一行，handoff 时
    # 写进任务行被拒，只好借 subagents.code 记。它只属于 ship 行；条数照样计入本行 review_findings。
    if "team_review" in unknown:
        fail("team_review 只写在 ship 行（PR 建好后追加）；任务行里项目审查的条数计入 review_findings / review_valid，不另设键")
    if unknown:
        fail(f"task 行未知字段 {unknown}（字段说明见 core/metrics.md）")
    for k in ("task", "date", "tier", "type"):
        if not isinstance(rec.get(k), str) or not rec[k]:
            fail(f"缺少字符串字段 {k}")
    check_date(rec["date"])
    if rec["tier"] not in TIERS:
        fail(f"tier 必须是 {sorted(TIERS)} 之一（小写），收到 {rec['tier']!r}")
    if not TYPE_RE.match(rec["type"]):
        fail(f"type 必须是 <bug|feature|ux|tech-debt>-<be|fe|fs>，收到 {rec['type']!r}")
    if not isinstance(rec.get("oracle_red"), bool):
        fail("oracle_red 必须是布尔")
    if not (isinstance(rec.get("ui_verified"), bool) or rec.get("ui_verified") == "partial"):
        fail('ui_verified 必须是布尔或 "partial"')
    for k in ("review_findings", "review_valid", "rounds"):
        require_int(rec, k)
    if "stall" not in rec:
        fail("缺少 stall（无卡壳写 null）")
    stall = rec["stall"]
    if stall is not None and not (
        isinstance(stall, dict)
        and isinstance(stall.get("stage"), str)
        and isinstance(stall.get("minutes"), int)
    ):
        fail('stall 必须是 null 或 {"stage": str, "minutes": int}')
    subs = rec.get("subagents")
    if subs is not None:
        if not isinstance(subs, dict):
            fail("subagents 必须是对象")
        unknown = sorted(set(subs) - SUBAGENT_NAMES)
        if unknown:
            fail(f"subagents 未知键 {unknown}（只允许 code/card/gap/solution；多轮不拆键，轮次写进 notes）")
        for name, agent in subs.items():
            if not isinstance(agent, dict):
                fail(f"subagents.{name} 必须是对象")
            allowed = GAP_AGENT_KEYS if name == "gap" else VERDICT_AGENT_KEYS
            extra = sorted(set(agent) - allowed)
            if extra:
                fail(f"subagents.{name} 未知键 {extra}")
        gap = subs.get("gap")
        if gap is not None:
            for k in ("findings", "to_user", "material", "addressed"):
                require_int(gap, k, "subagents.gap.")

    timing = rec.get("timing")
    if timing is not None:
        if not isinstance(timing, dict):
            fail("timing 必须是对象")
        extra = sorted(set(timing) - TIMING_KEYS)
        if extra:
            fail(f"timing 未知键 {extra}")
        # session 和其它量一样，取不到写 null（2026-12-01 第 1 期复盘：文档说都可为 null，脚本却拒收）。
        if timing.get("session") is not None and not (
            isinstance(timing["session"], str) and timing["session"]
        ):
            fail("timing.session 必须是非空字符串（会话标识）；取不到写 null")
        # dev-flow: every measurement is optional and may be null ("unknown"). Different
        # tools expose different numbers; an unmeasured value must never be faked as 0.
        for key in ("wall_min", "agent_min", "wait_min", "away_min",
                    "subagent_min", "out_ktok", "sub_ktok", "ctx_ktok_p50",
                    "review_model_min", "suite_min",
                    "in_ktok", "cache_write_ktok", "cache_read_ktok"):
            if timing.get(key) is None:
                continue
            # 42.0 这类整数值的小数按整数收（2026-11-29 两次被拒）；42.5 仍拒。
            v = timing[key]
            if isinstance(v, float) and v.is_integer():
                timing[key] = int(v)
            require_int(timing, key, "timing.")
            if timing[key] < 0:
                fail(f"timing.{key} 不能为负数")
        if "model" in timing and not (
            isinstance(timing["model"], str) and timing["model"]
        ):
            fail("timing.model 必须是非空字符串")
        def is_usd(v):
            return isinstance(v, (int, float)) and not isinstance(v, bool) and v >= 0
        if timing.get("cost_usd") is not None and not is_usd(timing["cost_usd"]):
            fail("timing.cost_usd 必须是非负数（量不到写 null）")
        stage_cost = timing.get("stage_cost_usd")
        if stage_cost is not None:
            if not isinstance(stage_cost, dict):
                fail("timing.stage_cost_usd 必须是对象（由 session-cost.py 计算）")
            bad = sorted(set(stage_cost) - STAGE_NAMES)
            if bad:
                fail(f"timing.stage_cost_usd 未知阶段 {bad}")
            for k, v in stage_cost.items():
                if not is_usd(v):
                    fail(f"timing.stage_cost_usd.{k} 必须是非负数")
        stages = timing.get("stages")
        if stages is not None:
            if not isinstance(stages, dict):
                fail("timing.stages 必须是对象（由 stage-marks.log 计算）")
            bad = sorted(set(stages) - STAGE_NAMES)
            if bad:
                fail(f"timing.stages 未知阶段 {bad}（白名单: {sorted(STAGE_NAMES)}）")
            for k, v in stages.items():
                if not isinstance(v, int) or isinstance(v, bool) or v < 0:
                    fail(f"timing.stages.{k} 必须是非负整数分钟")
        if timing.get("agent_min") is not None and timing.get("wall_min") is not None and timing["agent_min"] > timing["wall_min"]:
            fail("timing.agent_min 不能大于 wall_min")
        if timing.get("subagent_min") is not None and timing.get("agent_min") is not None and timing["subagent_min"] > timing["agent_min"]:
            fail("timing.subagent_min 不能大于 agent_min（它是 agent_min 的子集）")

    quality = rec.get("quality")
    if not isinstance(quality, dict):
        fail("缺少 quality 对象")
    for dimension in ("concept_abstraction", "public_boundary"):
        item = quality.get(dimension)
        where = f"quality.{dimension}."
        if not isinstance(item, dict):
            fail(f"{where[:-1]} 必须是对象")
        if not isinstance(item.get("applicable"), bool):
            fail(f"{where}applicable 必须是布尔")
        for key in ("findings", "addressed"):
            require_int(item, key, where)
            if item[key] < 0:
                fail(f"{where}{key} 不能为负数")
        if item["addressed"] > item["findings"]:
            fail(f"{where}addressed 不能大于 findings")
        if not item["applicable"] and (item["findings"] or item["addressed"]):
            fail(f"{where}applicable=false 时 findings/addressed 必须为 0")


def validate_ship(rec: dict) -> None:
    unknown = sorted(set(rec) - SHIP_KEYS)
    if unknown:
        fail(f"ship 行未知字段 {unknown}（如 team_pass2 应写作 team_review；字段说明见 core/metrics.md）")
    for k in ("task", "date"):
        if not isinstance(rec.get(k), str) or not rec[k]:
            fail(f"缺少字符串字段 {k}")
    check_date(rec["date"])
    if rec.get("mode") not in MODES:
        fail(f"mode 必须是 {sorted(MODES)} 之一")
    if not isinstance(rec.get("pr"), str) or "/pull/" not in rec["pr"]:
        fail("pr 必须是 PR url")
    if "followup_commits" not in rec:
        fail("ship 行缺 followup_commits（没有 follow-up 就写 0）")
    if not isinstance(rec["followup_commits"], int):
        fail("followup_commits 必须是整数")
    if "team_review" not in rec:
        fail("ship 行缺 team_review（项目审查未取得结论或项目未声明时写 null 并在 notes 说明原因）")
    tr = rec["team_review"]
    if tr is None:
        if not isinstance(rec.get("notes"), str) or not rec["notes"]:
            fail("team_review 为 null 时 notes 必须解释原因")
    else:
        if not isinstance(tr, dict) or tr.get("verdict") not in VERDICTS:
            fail(f"team_review.verdict 必须是 {sorted(VERDICTS)} 之一")
        extra = sorted(set(tr) - {"verdict", "findings", "addressed"})
        if extra:
            fail(f"team_review 未知键 {extra}")
        for k in ("findings", "addressed"):
            require_int(tr, k, "team_review.")


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--file", type=Path, default=DEFAULT_FILE)
    ap.add_argument("--allow-same-session", action="store_true",
                    help="一个会话确实交付多个任务时放行重复的 timing.session（notes 里必须说明）")
    args = ap.parse_args()

    raw = sys.stdin.read().strip()
    if not raw:
        fail("stdin 为空：用管道传入一行 JSON")
    try:
        rec = json.loads(raw)
    except json.JSONDecodeError as e:
        fail(f"JSON 解析失败：{e}")
    if not isinstance(rec, dict):
        fail("必须是单个 JSON 对象")

    if args.file is None:
        fail("项目配置里没有 DEVFLOW_ARTIFACT_ROOT，不知道度量写到哪；用 --file 指定或补配置")
    args.file.parent.mkdir(parents=True, exist_ok=True)

    shape = "ship" if rec.get("stage") == "ship" else "task"
    (validate_ship if shape == "ship" else validate_task)(rec)
    stamp_flow_version(rec)

    existing = []
    if args.file.exists():
        for line in args.file.read_text(encoding="utf-8").splitlines():
            if not line.strip():
                continue
            try:
                existing.append(json.loads(line))
            except json.JSONDecodeError:
                continue  # 老格式/坏行不阻塞追加，只影响去重
    for old in existing:
        if (
            shape == "task"
            and old.get("stage") != "ship"
            and old.get("task") == rec["task"]
            and old.get("date") == rec["date"]
        ):
            fail(
                f"重复：task={rec['task']} date={rec['date']} 已有记录。"
                "同一张卡的多个任务请用 <ID>-<slug> 区分 task 键。"
            )
        if (
            shape == "ship"
            and old.get("stage") == "ship"
            and old.get("task") == rec["task"]
            and old.get("pr") == rec.get("pr")
        ):
            fail(f"重复：该任务的 ship 行已存在（pr={rec.get('pr')}）")
        if (
            shape == "task"
            and not args.allow_same_session
            and old.get("stage") != "ship"
            and (rec.get("timing") or {}).get("session")
            and (old.get("timing") or {}).get("session") == rec["timing"]["session"]
        ):
            fail(
                f"timing.session={rec['timing']['session']} 已有 task 行（task={old.get('task')}）。"
                "多半是 timing 量到了别的会话（例如 session-cost.py 传错了 --session；2026-08-07 复盘的污染形态）；"
                "确为一个会话交付多任务时，在 notes 说明并加 --allow-same-session。"
            )

    with args.file.open("a", encoding="utf-8") as f:
        f.write(json.dumps(rec, ensure_ascii=False) + "\n")
    print(f"已追加 {shape} 行 → {args.file}（flow_version: {rec['flow_version'] or 'null'}）")


if __name__ == "__main__":
    main()
