"""Maintainer tool. Rebuild the public model manifest. No tokens, no weights."""

import json
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

catalog = [
    (
        "Qwen3.6-35B-A3B-4bit",
        "35B · 混合专家",
        "混合专家",
        "代码审查、长文推理和图表对照",
        True,
    ),
    ("Qwen3.5-9B-4bit", "9B · 图文", "日用", "中英对照、截图、课程笔记", True),
    ("Qwen3.8-27B-4bit", "27B · 图文", "推理", "复杂问题与多篇论文复核", True),
    (
        "Qwen3-Coder-30B-A3B-Instruct-4bit",
        "30B · 代码",
        "编程",
        "代码解释、生成测试与重构草案",
        False,
    ),
    ("Qwen3-4B-4bit", "4B · 文本", "轻量", "改写、摘要与短代码", False),
    ("Qwen3.5-0.8B-4bit", "0.8B · 图文", "入门", "先用小模型检查图像与网络路径", True),
    ("Qwen3-0.6B-4bit", "0.6B · 文本", "测试", "验证安装、传输与流式输出", False),
]


def fetch(row):
    id, spec, tag, purpose, vision = row
    data = json.load(
        urllib.request.urlopen(
            "https://huggingface.co/api/models/mlx-community/" + id + "?blobs=true",
            timeout=25,
        )
    )
    files = []
    for item in data["siblings"]:
        name = item["rfilename"]
        if (
            "/" in name
            or name.startswith(".")
            or not name.endswith((".json", ".safetensors", ".jinja", ".txt", ".model", ".md"))
        ):
            continue
        files.append(
            dict(
                name=name,
                size=item["size"],
                sha256=item.get("lfs", {}).get("sha256"),
                blob=item["blobId"],
            )
        )
    assert any(f["name"].endswith(".safetensors") and f["sha256"] for f in files)
    return dict(
        id=id,
        spec=spec,
        tag=tag,
        purpose=purpose,
        vision=vision,
        revision=data["sha"],
        files=files,
        size=sum(x["size"] for x in files),
    )


if __name__ == "__main__":
    with ThreadPoolExecutor(4) as pool:
        doc = list(pool.map(fetch, catalog))
    Path("engine/catalog.json").write_text(json.dumps(doc, ensure_ascii=False, indent=2) + "\n")
