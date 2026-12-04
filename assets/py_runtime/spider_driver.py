# -*- coding: utf-8 -*-
"""DS Python 运行时（独立进程）的蜘蛛驱动。

由鸿蒙影视的 DsPythonRuntime 经 RuntimeExecPlugin 拉起：
stdin 读一份 JSON 作业 {"spider": "<蜘蛛 .py 绝对路径>",
"requests": [ {<handle 请求>}, ... ]}，把每条请求交给同目录的
py_spider_host.handle（与内置 Chaquopy 引擎同一套蜘蛛协议），
结果以一行 JSON {"results": [...]} 打到 stdout。作业本身坏了
回 {"error": "..."} 且退出码 0——跑没跑通由 results 里每条的
ok 字段说话，进程层失败（解释器起不来等）才走非零退出。
"""
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))


MARKER = "__DS_PY_RESULT__"


def emit(payload):
    # 蜘蛛代码自己可能往 stdout 打字，结果必须带标记单独成行，
    # 调用方按标记取最后一行，杂音不污染协议。
    print(MARKER + json.dumps(payload, ensure_ascii=False), flush=True)


def main():
    raw = sys.stdin.read()
    try:
        job = json.loads(raw) if raw.strip() else {}
    except Exception as error:  # noqa: BLE001
        emit({"error": "作业不是合法 JSON：%s" % error})
        return
    spider = str(job.get("spider") or "")
    requests = job.get("requests") or []
    if not spider:
        emit({"error": "作业缺 spider 路径"})
        return
    import py_spider_host

    results = []
    for request in requests:
        if not isinstance(request, dict):
            results.append(json.dumps({"ok": False, "error": "请求格式不正确"}))
            continue
        results.append(
            py_spider_host.handle(spider, json.dumps(request, ensure_ascii=False))
        )
    emit({"results": results})


if __name__ == "__main__":
    main()
