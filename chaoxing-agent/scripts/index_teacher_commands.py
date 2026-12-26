"""Regenerate the portable action-to-CLI index from the bundled CLI."""
import json
import runpy
from pathlib import Path

scripts = Path(__file__).resolve().parents[2] / "skills" / "chaoxing-teacher" / "scripts"
runner = runpy.run_path(str(scripts / "chaoxing_teacher.py"))
index = runner["_build_adapter_index"](runner["_catalog_context"]())
(scripts / "command_adapters.json").write_text(
    json.dumps(index, ensure_ascii=False, sort_keys=True, separators=(",", ":")) + "\n",
    encoding="utf-8",
)
