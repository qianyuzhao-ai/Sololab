"""Run Swift tests without acquiring the installed app's Chrome lock."""
import os
from pathlib import Path
from subprocess import run
import sys
from tempfile import TemporaryDirectory


root = Path(__file__).resolve().parent.parent
with TemporaryDirectory(prefix="sololab-swift-tests-") as folder:
    home = Path(folder).resolve()
    package = home / ".local/share/sololab/browser/1.17.0"
    source = package / "node_modules/chrome-devtools-mcp/out/Default/gen/src"
    source.mkdir(parents=True)
    entry = package / "node_modules/.bin/chrome-devtools-mcp"
    entry.parent.mkdir()

    # Only the mock ACP adapter should run. Provide enough of the installation
    # for the production preflight to pass, fail if anything starts the service.
    launcher = package / "chrome-devtools-mcp"
    launcher.write_text('#!/bin/sh\ntouch "$HOME/unexpected-mcp"\nexit 1\n')
    launcher.chmod(0o700)
    entry.symlink_to(launcher)
    (package / "node-path").write_text(str(launcher))
    (source / "sololab-page-id.mjs").write_bytes((root / "scripts/browser-page-id.mjs").read_bytes())
    (source / "McpContext.js").write_text("import { pageIds } from './sololab-page-id.mjs';\n")
    env = dict(os.environ, HOME=str(home), CFFIXED_USER_HOME=str(home), SOLOLAB_TEST_BROWSER_HOME=str(home))
    result = run(["swift", "test", "--package-path", str(root / "app"), *sys.argv[1:]], env=env)
    if (home / "unexpected-mcp").exists():
        sys.exit("模拟 ACP 测试意外启动了浏览器服务。")
    if (package.parent / "owner").exists() and (package.parent / "owner").read_bytes():
        sys.exit("测试结束时仍有未释放的浏览器进程组。")
    sys.exit(result.returncode)
