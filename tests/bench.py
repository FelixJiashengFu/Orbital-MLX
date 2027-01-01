import json
import sys
import tempfile
import time
from pathlib import Path

from pair import App

with tempfile.TemporaryDirectory() as tmp:
    a = App(Path(tmp))
    try:
        model = Path(sys.argv[1]).resolve()
        a.call("register", path=str(model))
        a.call("bench", model=model.name)
        a.until("measured")
        a.until("state")
        result = a.state["benchmark"]
        assert result["tokens"] > 0 and result["tps"] > 0 and len(a.state["stats"]) == 4
        assert not a.state["localURL"] and not a.state["networkURL"]
        print(json.dumps(result, ensure_ascii=False), flush=True)
        a.call("bench", model=model.name)
        time.sleep(0.15)
        a.call("cancelBench")
        assert a.state["bench"] == 0
        a.call("clear")
    finally:
        a.shutdown()
