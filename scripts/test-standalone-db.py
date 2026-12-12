#!/usr/bin/env python3
"""Exercise the remote entry point with no connection to a Docker daemon."""
import os
from pathlib import Path
import subprocess
import tempfile

script = Path(__file__).with_name("standalone-db.sh").read_text()
with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    script = "\n".join('cd "$MOCK_ROOT"' if line.startswith("cd /srv/") else line
                       for line in script.splitlines())
    for name, body in {
        "hostname": 'echo "$HOST"',
        "flock": "exit 0",
        "docker": """
echo "$1" >> "$MOCK_ROOT/calls"
case "$1" in
info) echo "$SWARM" ;;
compose) echo '{"name":"test","services":{"keydb":{"image":"wrong"},"postgres":{"image":"wrong"}}}' ;;
inspect) echo '[{"Config":{"Image":"wrong","Labels":{"com.docker.compose.project":"test"}}}]' ;;
*) exit 42 ;;
esac
""",
    }.items():
        tool = root / name
        tool.write_text("#!/bin/sh\n" + body)
        tool.chmod(0o700)
    for host, swarm, calls in (("app-server-1", "inactive", []),
                               ("db-server-1", "active", ["info"]),
                               ("db-server-1", "inactive", ["info", "compose", "inspect"])):
        log = root / "calls"
        log.write_text("")
        result = subprocess.run(["bash", "-se", "--", "apply"], input=script, text=True,
                                capture_output=True, env=dict(os.environ, MOCK_ROOT=tmp,
                                PATH=tmp + ":" + os.environ["PATH"], HOST=host, SWARM=swarm))
        assert result.returncode != 0 and log.read_text().splitlines() == calls, result
print("Wrong host, active Swarm and unexpected deployment rejected before start.")
