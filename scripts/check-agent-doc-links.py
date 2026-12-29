from pathlib import Path
import re
import sys
from urllib.parse import unquote, urlsplit

root = Path(__file__).resolve().parents[1]
guidance = root / "agents"
documents = [root / "AGENTS.md", *sorted(guidance.glob("*.md"))]
link_pattern = re.compile(r"(?<!!)\[[^\]]*\]\((?:<([^>]*)>|([^\s)]+))(?:\s+[^)]*)?\)")
errors = []
checked = 0

for document in documents:
    checked += 1
    content = document.read_text(encoding="utf-8")

    for match in link_pattern.finditer(content):
        target = unquote(match.group(1) or match.group(2))
        parsed = urlsplit(target)

        if parsed.scheme or parsed.netloc or not parsed.path:
            continue

        destination = (document.parent / parsed.path).resolve()
        if not destination.is_relative_to(root) or not destination.exists():
            line = content.count("\n", 0, match.start()) + 1
            errors.append(f"{document.relative_to(root)}:{line}: broken link: {target}")

if errors:
    print("\n".join(errors), file=sys.stderr)
    raise SystemExit(1)

print(f"Validated local Markdown links in {checked} agent instructions.")
