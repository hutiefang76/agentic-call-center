"""Agent 评测集的确定性回归（Issue #6，CI 可跑，不依赖真实 LLM）。

- 数据集规模/ID 唯一性
- 规则路由回归（C39 依赖多轮改写，单独列出）
- 工具指标为精确集合匹配：多调也算失败
"""
import importlib.util
import json
from pathlib import Path

from agentic_call_center.services.agent.graph import classify_route

ROOT = Path(__file__).resolve().parents[2]
CASES_PATH = ROOT / "sample_data" / "agent_cases.jsonl"


def _load_module():
    """按路径加载 backend/evaluation/eval_agent.py。"""
    path = ROOT / "backend" / "evaluation" / "eval_agent.py"
    spec = importlib.util.spec_from_file_location("eval_agent_script", path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def _cases() -> list[dict]:
    return [json.loads(line) for line in CASES_PATH.read_text(encoding="utf-8").splitlines() if line.strip()]


def test_dataset_has_48_unique_cases():
    cases = _cases()
    assert len(cases) == 48
    assert len({c["id"] for c in cases}) == 48


def test_rule_router_regression():
    """规则路由回归；C39 省略主语，必须依赖多轮改写才能命中 kb_simple"""
    cases = _cases()
    mismatched = {c["id"] for c in cases if classify_route(c["query"]) != c["route"]}
    assert mismatched == {"C39"}, f"路由回归：{sorted(mismatched)}"


def test_tool_metric_is_exact_set_match():
    """多调用非期望工具必须判失败（旧的子集匹配会漏掉）"""
    module = _load_module()
    case = {"id": "X1", "type": "multi_hop", "query": "对比 A 和 B", "route": "multi_hop",
            "tools": ["compare_products"]}

    extra = [
        {"event": "tool_call", "data": {"tool": "compare_products"}},
        {"event": "tool_call", "data": {"tool": "search_knowledge_base"}},
        {"event": "done", "data": {"route": "multi_hop", "status": "ok", "answer": "A 100 [1]"}},
    ]
    result = module.evaluate_case(case, extra)
    assert result["tools_subset_ok"] is True
    assert result["tools_ok"] is False
    assert result["unexpected_tools"] == ["search_knowledge_base"]
    assert result["completion"] is False

    exact = [{"event": "tool_call", "data": {"tool": "compare_products"}},
             {"event": "done", "data": {"route": "multi_hop", "status": "ok", "answer": "A 100 [1]"}}]
    ok = module.evaluate_case(case, exact)
    assert ok["tools_ok"] is True and not ok["unexpected_tools"]
